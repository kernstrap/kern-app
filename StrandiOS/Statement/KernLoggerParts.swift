import SwiftUI
import StrandDesign
import StrandTraining

// LOCAL PATCH 215 (not upstream): the sheets the set logger opens from its ⋯ menus, as Kern sheets: the plate
// calculator, one set's effort, the whole session's rating, an exercise's history, its rest and its note, and
// the workout's note. Until patch 214 these lived only in the original logger (`NativeWorkoutLoggerView`) behind
// "All sets and options"; Kern's logger now offers everything that page did, so nothing opens it any more.

// MARK: - A sheet's frame

/// A small sheet of Kern's: its title, the content, and Done or Cancel in its bar.
struct KernSheetPage<Content: View>: View {
    let title: String
    var subtitle: String = ""
    @ViewBuilder var content: () -> Content

    var body: some View {
        NavigationStack {
            KernEditorPage(title: title, subtitle: subtitle, content: content)
        }
        .presentationDragIndicator(.visible)
        .presentationBackground(Statement.ground)
    }
}

// MARK: - Effort

/// The colour of an effort level on Kern's own ramp, hardest first, so the badge reads at a glance.
enum KernEffortColor {
    private static let ramp: [Color] = [Statement.heart, KernSoft.effort[1], Statement.energy, KernSoft.amber, Statement.good, Statement.vitals]

    static func level(_ index: Int) -> Color { ramp[max(0, min(ramp.count - 1, index))] }

    static func color(_ rating: TrainingEffortRating) -> Color { level(EffortChoice.level(for: rating)) }

    /// A session rating, 1 to 10: the harder, the warmer.
    static func session(_ value: Int) -> Color {
        switch value {
        case ...3: return Statement.good
        case 4...6: return KernSoft.amber
        case 7...8: return Statement.energy
        default: return Statement.heart
        }
    }

    /// "8", "8.5", "R2".
    static func text(_ rating: TrainingEffortRating) -> String {
        (rating.scale == .rir ? "R" : "") + rating.value.formatted(.number.precision(.fractionLength(0...1)))
    }
}

/// "How hard was that set?": the six described levels, an exact value, or no rating. Replaces `EffortPickerSheet`.
struct KernEffortSheet: View {
    let scale: TrainingEffortScale
    let current: TrainingEffortRating?
    let title: String
    let onPick: (Double?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var exact: Double

    init(scale: TrainingEffortScale, current: TrainingEffortRating?, title: String, onPick: @escaping (Double?) -> Void) {
        self.scale = scale
        self.current = current
        self.title = title
        self.onPick = onPick
        _exact = State(initialValue: current?.value ?? (scale == .rir ? 2 : 8))
    }

    var body: some View {
        KernSheetPage(title: "How hard was it?", subtitle: title) {
            StatementCard {
                ForEach(Array(EffortChoice.choices(for: scale).enumerated()), id: \.element.id) { index, choice in
                    if index > 0 { StatementRule() }
                    Button {
                        onPick(choice.value)
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            badge(choice.value, color: KernEffortColor.level(index), on: current?.value == choice.value)
                            Text(choice.title).font(.kern(.subheadline)).foregroundStyle(Statement.text)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 7)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.kernPlain)
                }
            }
            StatementCard {
                KernStepRow(label: scale == .rir ? "Reps in reserve" : "RPE",
                            value: exact.formatted(.number.precision(.fractionLength(0...1))),
                            canLess: exact > (scale == .rpe ? 1 : 0), canMore: exact < 10,
                            less: { exact = max(scale == .rpe ? 1 : 0, exact - 0.5) },
                            more: { exact = min(10, exact + 0.5) })
                Button("Use this value") {
                    onPick(exact)
                    dismiss()
                }
                .buttonStyle(KernButtonStyle(kind: .secondary, tint: Statement.text, compact: true))
                .padding(.top, 6)
            }
            if current != nil {
                Button {
                    onPick(nil)
                    dismiss()
                } label: {
                    Text("No rating").font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.dim)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.kernPlain)
            }
        }
        .presentationDetents([.large])
    }

    private func badge(_ value: Double, color: Color, on: Bool) -> some View {
        Text((scale == .rir ? "R" : "") + value.formatted(.number.precision(.fractionLength(0...1))))
            .font(.kern(.subheadline, .bold)).monospacedDigit()
            .foregroundStyle(Statement.text)
            .frame(width: 46, height: 34)
            .background(color.opacity(on ? 0.5 : 0.24), in: RoundedRectangle(cornerRadius: KernRadius.small, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: KernRadius.small, style: .continuous).strokeBorder(color, lineWidth: on ? 2 : 1))
    }
}

/// The whole session's rating, 1 to 10, as badges to tap; tapping the chosen one again clears it. Replaces
/// `SessionEffortPicker` on the iPhone.
struct KernSessionEffortPicker: View {
    @Binding var value: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                ForEach(1...10, id: \.self) { step in
                    let on = value == Double(step)
                    let color = KernEffortColor.session(step)
                    Button { value = on ? nil : Double(step) } label: {
                        Text("\(step)").font(.kern(.subheadline, .bold)).monospacedDigit()
                            .foregroundStyle(on ? Statement.ground : Statement.text)
                            .frame(maxWidth: .infinity, minHeight: 40)
                            .background(on ? color : color.opacity(0.16),
                                        in: RoundedRectangle(cornerRadius: KernRadius.small, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.kernPlain)
                    .accessibilityLabel("\(step) of 10")
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            HStack {
                Text("Easy")
                Spacer()
                Text("All out")
            }
            .font(.kern(.caption)).foregroundStyle(Statement.dim)
        }
    }
}

// MARK: - Rest and notes

/// The rest after each set of one exercise, from now on: quick picks and a fine step.
struct KernRestSheet: View {
    let title: String
    let seconds: Int
    let onPick: (Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var value: Int

    private static let picks = [0, 60, 90, 120, 150, 180, 240, 300]

    init(title: String, seconds: Int, onPick: @escaping (Int) -> Void) {
        self.title = title
        self.seconds = seconds
        self.onPick = onPick
        _value = State(initialValue: seconds)
    }

    var body: some View {
        KernSheetPage(title: "Rest", subtitle: title) {
            StatementCard {
                Text(value == 0 ? "Off" : KernTrainingUnits.rest(value))
                    .font(.kern(size: 40, .semibold)).monospacedDigit().frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                KernFlow(spacing: 6) {
                    ForEach(Self.picks, id: \.self) { pick in
                        Button { value = pick } label: {
                            KernFocusChip(title: pick == 0 ? "Off" : KernTrainingUnits.rest(pick), on: value == pick, tint: Statement.good)
                        }
                        .buttonStyle(.kernPlain)
                    }
                }
                .padding(.top, 6)
                StatementRule().padding(.top, 10)
                KernStepRow(label: "Shorter or longer", value: "15 s", canLess: value > 0, canMore: value < 600,
                            less: { value = max(0, value - 15) }, more: { value = min(600, value + 15) })
            }
            KernSettingsNote(text: "A rest already running keeps its end; the next set uses the new length.")
            Button("Done") {
                onPick(value)
                dismiss()
            }
            .buttonStyle(KernButtonStyle(tint: Statement.text))
        }
        .presentationDetents([.height(520), .large])
    }
}

/// A note, written on a sheet of its own so the sets keep their room.
struct KernNoteSheet: View {
    let title: String
    let prompt: String
    let note: String
    let onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @FocusState private var focused: Bool

    init(title: String, prompt: String, note: String, onSave: @escaping (String) -> Void) {
        self.title = title
        self.prompt = prompt
        self.note = note
        self.onSave = onSave
        _text = State(initialValue: note)
    }

    var body: some View {
        KernSheetPage(title: title) {
            StatementCard {
                TextField(prompt, text: $text, axis: .vertical)
                    .lineLimit(3...10).font(.kern(.body)).focused($focused)
                    .padding(.vertical, 6)
            }
            Button("Save note") {
                onSave(text)
                dismiss()
            }
            .buttonStyle(KernButtonStyle(tint: Statement.text))
        }
        .presentationDetents([.medium, .large])
        .onAppear { focused = true }
    }
}

// MARK: - An exercise's history

/// Every earlier session of one exercise, newest first, each set with its effort. Replaces the original logger's
/// history sheet.
struct KernExerciseHistorySheet: View {
    let title: String
    let mode: TrainingMeasurementMode
    let entries: [TrainingPerformanceHistory.Entry]
    var records: TrainingPerformanceHistory.Records? = nil

    var body: some View {
        KernSheetPage(title: title, subtitle: entries.isEmpty ? "Not done before" : (entries.count == 1 ? "1 session" : "\(entries.count) sessions")) {
            if let records, records.sessionCount > 0 {
                KernTileRow {
                    KernTile(label: "Heaviest", icon: "scalemass", tint: Statement.energy,
                             value: records.heaviestSetKg.map { TrainingPreferences.formattedWeight($0) } ?? "–", size: 22)
                    KernTile(label: "Best 1RM", icon: "chart.line.uptrend.xyaxis", tint: Statement.energy,
                             value: records.bestEstimatedOneRepMaxKg.map { TrainingPreferences.formattedWeight($0) } ?? "–", size: 22)
                }
            }
            if entries.isEmpty {
                StatementCard {
                    Text("No earlier sessions of this exercise yet.").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                }
            }
            ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
                StatementCard {
                    KernEyebrow(text: Date(timeIntervalSince1970: TimeInterval(entry.startTs))
                                    .formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year()),
                                trailing: entry.isNative ? nil : "Imported")
                    VStack(spacing: 0) {
                        ForEach(Array(entry.sets.enumerated()), id: \.offset) { index, set in
                            if index > 0 { StatementRule() }
                            KernRow(label: set.isWarmup ? "Warm-up" : "Set \(entry.sets.prefix(index + 1).filter { !$0.isWarmup }.count)",
                                    detail: set.effort.map(KernEffortColor.text)) {
                                Text(KernLoggerText.performed(set, mode: mode)).font(.kern(.subheadline, .semibold)).monospacedDigit()
                                    .foregroundStyle(set.isWarmup ? Statement.dim : Statement.text)
                            }
                        }
                    }
                    .padding(.top, 4)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// How the logger writes a set.
enum KernLoggerText {
    static func performed(_ set: TrainingPerformanceHistory.PerformedSet, mode: TrainingMeasurementMode) -> String {
        var parts: [String] = []
        if let kg = set.weightKg, kg > 0 { parts.append(TrainingPreferences.formattedWeight(kg)) }
        if let left = set.leftReps, let right = set.rightReps, set.reps == nil {
            parts.append("\(left)/\(right)")
        } else if let reps = set.reps {
            parts.append("\(reps)")
        }
        if let seconds = set.durationS { parts.append("\(seconds) s") }
        if let meters = set.distanceM, meters > 0 { parts.append("\(Int(meters.rounded())) m") }
        return parts.isEmpty ? "–" : parts.joined(separator: " × ")
    }
}

// MARK: - The plate calculator

/// What goes on each side of the bar for a weight: the plates drawn, what can be reached, the bar and the
/// plates the wearer has, and saved setups. Stored under the original calculator's keys, so its setups carry
/// over. Replaces `TrainingPlateCalculatorView`.
struct KernPlateCalculator: View {
    @Environment(\.dismiss) private var dismiss
    @State private var targetKg: Double
    @State private var profileName = ""
    @AppStorage("training.plateCalculator.barKg") private var barKg = 20.0
    @AppStorage("training.plateCalculator.available") private var availableRaw = "25,20,15,10,5,2.5,1.25"
    @AppStorage("training.plateCalculator.profiles") private var profilesRaw = "[]"
    @AppStorage("training.plateCalculator.selectedProfile") private var selectedProfileId = ""
    @AppStorage(TrainingPreferences.weightUnitKey) private var weightUnitRaw = TrainingWeightUnit.kilograms.rawValue
    @AppStorage("training.plateCalculator.barLbKg") private var imperialBarKg = 45 / UnitFormatter.poundsPerKilogram
    @AppStorage(TrainingPreferences.imperialPlatePairsKey) private var imperialAvailableRaw = TrainingPreferences.defaultImperialPlatePairsKg
    @AppStorage("training.plateCalculator.profilesLb") private var imperialProfilesRaw = "[]"
    @AppStorage("training.plateCalculator.selectedProfileLb") private var imperialSelectedProfileId = ""

    /// A saved setup, in the same shape the original calculator stores.
    private struct Profile: Codable, Identifiable {
        var id: UUID
        var name: String
        var barKg: Double
        var platesKg: [Double]
    }

    init(targetKg: Double) { _targetKg = State(initialValue: max(0, targetKg)) }

    private var unit: TrainingWeightUnit { TrainingWeightUnit(rawValue: weightUnitRaw) ?? .kilograms }
    private var pounds: Bool { unit == .pounds }
    private var activeBarKg: Double { pounds ? imperialBarKg : barKg }
    private var activeAvailableRaw: String { pounds ? imperialAvailableRaw : availableRaw }
    private var activeProfilesRaw: String { pounds ? imperialProfilesRaw : profilesRaw }
    private var activeSelected: String { pounds ? imperialSelectedProfileId : selectedProfileId }
    private var step: Double { pounds ? 5 / UnitFormatter.poundsPerKilogram : 2.5 }

    private var standardPlates: [Double] {
        pounds ? [55.0, 45, 35, 25, 10, 5, 2.5].map { $0 / UnitFormatter.poundsPerKilogram } : [25.0, 20, 15, 10, 5, 2.5, 1.25, 1, 0.5]
    }
    private var available: [Double] {
        activeAvailableRaw.split(separator: ",").compactMap { Double($0) }.filter { $0 > 0 }.sorted(by: >)
    }
    private var loading: PlateLoading? {
        PlateCalculator.loading(totalKg: targetKg, barKg: activeBarKg, availablePairsKg: available)
    }

    var body: some View {
        KernSheetPage(title: "Plate calculator") {
            StatementCard(lifted: true) {
                HStack(spacing: 10) {
                    KernStepButton(symbol: "minus", label: "Lighter", enabled: targetKg > 0) { targetKg = max(0, targetKg - step) }
                    VStack(spacing: 2) {
                        Text(TrainingPreferences.formattedWeight(targetKg, unit: unit))
                            .font(.kern(size: 40, .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                        if let loading, abs(loading.achievableTotalKg - targetKg) > 0.001 {
                            Text("Reachable \(TrainingPreferences.formattedWeight(loading.achievableTotalKg, unit: unit))")
                                .font(.kern(.caption)).foregroundStyle(KernSoft.amber)
                        } else {
                            Text("The plates on each side").font(.kern(.caption)).foregroundStyle(Statement.dim)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    KernStepButton(symbol: "plus", label: "Heavier") { targetKg += step }
                }
                plates.padding(.top, 14)
            }
            StatementCard {
                HStack {
                    Text("Bar").font(.kern(.subheadline))
                    Spacer(minLength: 8)
                    KernNumberBox(value: Binding(get: { TrainingPreferences.displayWeight(activeBarKg, unit: unit) },
                                                 set: { if let v = $0 { setBar(TrainingPreferences.kilograms(fromDisplay: v, unit: unit)) } }),
                                  width: 70)
                    Text(unit.symbol).font(.kern(.caption)).foregroundStyle(Statement.dim)
                }
                .padding(.vertical, 6)
                StatementRule()
                Text("Plates you have, in pairs").font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 8)
                KernFlow(spacing: 6) {
                    ForEach(standardPlates, id: \.self) { plate in
                        let on = available.contains { abs($0 - plate) < 0.001 }
                        Button { setPlate(plate, enabled: !on) } label: {
                            KernFocusChip(title: TrainingPreferences.formattedWeight(plate, unit: unit), on: on, tint: Statement.energy)
                        }
                        .buttonStyle(.kernPlain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(.top, 6).padding(.bottom, 4)
            }
            StatementCard {
                KernEyebrow(text: "Saved setups", icon: "tray.full", tint: Statement.energy)
                ForEach(profiles) { profile in
                    StatementRule().padding(.top, 6)
                    HStack {
                        Button { load(profile) } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(profile.name).font(.kern(.subheadline, .semibold))
                                    Text("\(profile.platesKg.count) plate sizes · \(TrainingPreferences.formattedWeight(profile.barKg, unit: unit)) bar")
                                        .font(.kern(.caption)).foregroundStyle(Statement.dim)
                                }
                                Spacer(minLength: 8)
                                if activeSelected == profile.id.uuidString {
                                    Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Statement.good)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.kernPlain)
                        Button { delete(profile) } label: {
                            Image(systemName: "trash").font(.system(size: 12, weight: .semibold)).foregroundStyle(Statement.dim)
                                .frame(width: 36, height: 36).contentShape(Rectangle())
                        }
                        .buttonStyle(.kernPlain)
                        .accessibilityLabel("Delete \(profile.name)")
                    }
                    .padding(.vertical, 4)
                }
                StatementRule().padding(.top, 6)
                HStack(spacing: 8) {
                    TextField("Name, for example Home gym", text: $profileName).font(.kern(.subheadline))
                    Button("Save") { saveProfile() }
                        .font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.energy)
                        .buttonStyle(.kernPlain)
                        .disabled(profileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(.vertical, 10)
            }
        }
        .presentationDetents([.large])
    }

    @ViewBuilder private var plates: some View {
        if let loading {
            if loading.platesPerSideKg.isEmpty {
                Text("The bar on its own").font(.kern(.subheadline)).foregroundStyle(Statement.dim).frame(maxWidth: .infinity)
            } else {
                HStack(alignment: .center, spacing: 4) {
                    Capsule().fill(Statement.dim).frame(width: 28, height: 8)
                    ForEach(Array(loading.platesPerSideKg.enumerated()), id: \.offset) { _, plate in
                        let big = plate >= 20
                        let mid = plate >= 10
                        Text(TrainingPreferences.displayWeight(plate, unit: unit).formatted(.number.precision(.fractionLength(0...2))))
                            .font(.kern(.caption, .bold)).monospacedDigit().foregroundStyle(Statement.ground)
                            .frame(width: big ? 40 : mid ? 34 : 28, height: big ? 86 : mid ? 70 : 52)
                            .background(big ? Statement.energy : mid ? KernSoft.amber : Statement.good,
                                        in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(loading.platesPerSideKg.map { TrainingPreferences.formattedWeight($0, unit: unit) }.joined(separator: ", ") + " each side")
            }
            if loading.remainderKg > 0.001 {
                Text("\(TrainingPreferences.formattedWeight(loading.remainderKg, unit: unit)) cannot be loaded with these plates.")
                    .font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 8)
            }
        } else {
            Text("The weight must be at least the bar.").font(.kern(.footnote)).foregroundStyle(Statement.dim)
        }
    }

    // MARK: Changes

    private func setBar(_ value: Double) { if pounds { imperialBarKg = value } else { barKg = value } }
    private func setAvailable(_ value: String) { if pounds { imperialAvailableRaw = value } else { availableRaw = value } }
    private func setProfiles(_ value: String) { if pounds { imperialProfilesRaw = value } else { profilesRaw = value } }
    private func setSelected(_ value: String) { if pounds { imperialSelectedProfileId = value } else { selectedProfileId = value } }

    private func setPlate(_ plate: Double, enabled: Bool) {
        var values = available.filter { abs($0 - plate) > 0.001 }
        if enabled { values.append(plate) }
        setAvailable(values.sorted(by: >).map { String($0) }.joined(separator: ","))
    }

    private var profiles: [Profile] {
        guard let data = activeProfilesRaw.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([Profile].self, from: data) else { return [] }
        return decoded.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func store(_ values: [Profile]) {
        if let data = try? JSONEncoder().encode(values), let text = String(data: data, encoding: .utf8) { setProfiles(text) }
    }

    private func load(_ profile: Profile) {
        setBar(profile.barKg)
        setAvailable(profile.platesKg.sorted(by: >).map { String($0) }.joined(separator: ","))
        setSelected(profile.id.uuidString)
        profileName = profile.name
    }

    private func saveProfile() {
        let name = profileName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        var values = profiles
        if let index = values.firstIndex(where: { $0.name.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) {
            values[index].name = name
            values[index].barKg = activeBarKg
            values[index].platesKg = available
            setSelected(values[index].id.uuidString)
        } else {
            let profile = Profile(id: UUID(), name: name, barKg: activeBarKg, platesKg: available)
            values.append(profile)
            setSelected(profile.id.uuidString)
        }
        store(values)
    }

    private func delete(_ profile: Profile) {
        store(profiles.filter { $0.id != profile.id })
        if activeSelected == profile.id.uuidString { setSelected("") }
    }
}
