import SwiftUI
import StrandAnalytics
import StrandCore
import WhoopStore

// LOCAL PATCH 213 (not upstream): weigh-ins on the Body page. Logging a weight was the original app's Weight page
// (`WeightDetailView`), reached from Profile; Body showed the same weights without a way to add one. Body is the
// one home of weight now: the card lists the weigh-ins, a tap edits one logged in Kern, and "Log a weigh-in"
// opens the sheet, which the + beside the tab bar opens too. The same stored rows and calls as the original page
// (`Repository.logWeight`, `updateWeight`, `deleteWeight`, then `reconcileProfileWeight`); Apple Health's rows are
// shown and left alone, as there.

/// The weigh-ins card on Body: the newest few, a button to log one, and the rest behind "Show all".
struct KernWeighInsCard: View {
    /// Body reloads its chart after a change.
    var onChange: () async -> Void = {}

    @EnvironmentObject private var repo: Repository
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    private var unitSystem: UnitSystem { UnitSystem(rawValue: unitSystemRaw) ?? .metric }

    @State private var entries: [WeightEntry] = []
    @State private var editing: KernWeighInDraft?
    @State private var showsAll = false

    private static let shortList = 5

    var body: some View {
        StatementCard {
            KernEyebrow(text: "Weigh-ins", trailing: entries.isEmpty ? nil : "\(entries.count) this year",
                        icon: "scalemass", tint: Statement.accent)
                .padding(.bottom, 4)
            Button { editing = KernWeighInDraft(seedKg: entries.first?.value) } label: {
                HStack(spacing: 10) {
                    Image(systemName: "plus.circle.fill").font(.system(size: 20)).foregroundStyle(Statement.accent)
                    Text("Log a weigh-in").font(.kern(.body, .semibold))
                    Spacer(minLength: 8)
                }
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.kernPlain)
            ForEach(shown) { entry in
                StatementRule()
                row(entry)
            }
            if entries.count > Self.shortList {
                StatementRule()
                Button { withAnimation(.easeOut(duration: 0.2)) { showsAll.toggle() } } label: {
                    Text(showsAll ? "Show fewer" : "Show all \(entries.count)")
                        .font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.kernPlain)
            }
        }
        .sheet(item: $editing) { draft in
            KernWeighInSheet(draft: draft) {
                await reload()
                await onChange()
            }
        }
        .task(id: repo.refreshSeq) { await reload() }
    }

    private var shown: [WeightEntry] { showsAll ? entries : Array(entries.prefix(Self.shortList)) }

    private func row(_ entry: WeightEntry) -> some View {
        Button { if entry.isEditable { editing = KernWeighInDraft(entry: entry) } } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.takenAt.map { WeightDetailView.weighInDate($0, time: true) }
                         ?? WeightSeries.date(forDay: entry.day).map { WeightDetailView.weighInDate($0, time: false) }
                         ?? entry.day)
                        .font(.kern(.body))
                    Text([entry.source == .manual ? "Logged in Kern" : "Apple Health", entry.note]
                            .compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " · "))
                        .font(.kern(.footnote)).foregroundStyle(Statement.dim).lineLimit(2)
                }
                Spacer(minLength: 8)
                Text(UnitFormatter.massFromKilograms(entry.value, system: unitSystem))
                    .font(.kern(.body, .semibold)).monospacedDigit()
                if entry.isEditable {
                    Image(systemName: "chevron.right").font(.kern(.footnote, .semibold)).foregroundStyle(Statement.dim)
                }
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.kernPlain)
        .disabled(!entry.isEditable)
        .accessibilityElement(children: .combine)
    }

    private func reload() async {
        entries = await repo.weightEntries(days: 365)
    }
}

/// What the sheet edits: a new weigh-in or one logged in Kern.
struct KernWeighInDraft: Identifiable {
    let id: String
    let kg: Double?
    let at: Date
    let note: String?
    let isExisting: Bool

    init(seedKg: Double?) {
        id = UUID().uuidString; kg = seedKg; at = Date(); note = nil; isExisting = false
    }

    init(entry: WeightEntry) {
        id = entry.id; kg = entry.value
        at = entry.takenAt ?? WeightSeries.date(forDay: entry.day) ?? Date()
        note = entry.note; isExisting = true
    }
}

/// A weight, when it was taken and a note: the number is the sheet.
struct KernWeighInSheet: View {
    let draft: KernWeighInDraft
    var onSaved: () async -> Void = {}

    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    private var unitSystem: UnitSystem { UnitSystem(rawValue: unitSystemRaw) ?? .metric }

    @State private var text = ""
    @State private var at = Date()
    @State private var note = ""
    @State private var saving = false
    @State private var askDelete = false
    @FocusState private var numberFocused: Bool

    /// The typed value in kilograms, nil when it is not a weight the trend would keep. A comma counts as the
    /// decimal mark, as on the original page.
    private var parsedKg: Double? {
        let normalised = text.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
        guard let entered = Double(normalised), entered > 0 else { return nil }
        let kg = unitSystem == .imperial ? entered / UnitFormatter.poundsPerKilogram : entered
        return GoalMeasure.isPlausible(kg, cfg: GoalMeasure.weightTrend) ? kg : nil
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        TextField("0", text: $text)
                            .font(.kern(size: 56, .semibold)).monospacedDigit()
                            .multilineTextAlignment(.trailing)
                            .keyboardType(.decimalPad)
                            .focused($numberFocused)
                            .fixedSize()
                        Text(UnitFormatter.massUnit(unitSystem)).font(.kern(.title3)).foregroundStyle(Statement.dim)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 18)
                    if !text.isEmpty && parsedKg == nil {
                        KernSettingsNote(text: "Enter a weight between \(Int(GoalMeasure.weightTrend.minVal)) and \(Int(GoalMeasure.weightTrend.maxVal)) kg.",
                                         color: Statement.heart)
                    }
                    StatementCard {
                        DatePicker("When", selection: $at, in: ...Date()).font(.kern(.body)).padding(.vertical, 4)
                        StatementRule()
                        TextField("Note", text: $note, axis: .vertical).font(.kern(.body))
                            .frame(minHeight: 44)
                    }
                    if draft.isExisting {
                        StatementCard {
                            Button { askDelete = true } label: {
                                Text("Delete weigh-in").font(.kern(.body)).foregroundStyle(Statement.heart)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.kernPlain)
                        }
                    }
                    KernSettingsNote(text: "Kern keeps your profile's weight on the newest weigh-in and writes it to Apple Health when that is on.")
                }
                .padding(.horizontal, 16).padding(.top, 8)
                .foregroundStyle(Statement.text)
            }
            .tint(Statement.accent)
            .background(Statement.ground.ignoresSafeArea())
            .navigationTitle(draft.isExisting ? "Edit weigh-in" : "Log weight")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }.disabled(parsedKg == nil || saving)
                }
            }
        }
        .preferredColorScheme(.dark)
        .presentationDragIndicator(.visible)
        .alert("Delete this weigh-in?", isPresented: $askDelete) {
            Button("Delete", role: .destructive) { Task { await delete() } }
            Button("Cancel", role: .cancel) {}
        }
        .onAppear {
            if let kg = draft.kg ?? (profile.weightKg > 0 ? profile.weightKg : nil) {
                let shown = unitSystem == .imperial ? UnitFormatter.kgToPounds(kg) : kg
                text = UnitFormatter.localizedMark(String(format: "%.1f", shown))
            }
            at = draft.at
            note = draft.note ?? ""
            numberFocused = !draft.isExisting
        }
    }

    private func save() async {
        guard let kg = parsedKg else { return }
        saving = true
        let words = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if draft.isExisting {
            _ = await repo.updateWeight(id: draft.id, kg: kg, at: at, note: words.isEmpty ? nil : words)
        } else {
            _ = await repo.logWeight(kg: kg, at: at, note: words.isEmpty ? nil : words)
        }
        await repo.reconcileProfileWeight(profile)
        await onSaved()
        dismiss()
    }

    private func delete() async {
        saving = true
        _ = await repo.deleteWeight(id: draft.id)
        await repo.reconcileProfileWeight(profile)
        await onSaved()
        dismiss()
    }
}
