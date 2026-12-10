import SwiftUI
import Charts
import StrandDesign
import StrandAnalytics
import StrandCore
import StrandTraining

// LOCAL PATCH 217 (not upstream): an exercise's page, the editor for an exercise of the wearer's own and the
// ExerciseDB source, as Kern pages. They replace the original library's `TrainingExerciseDetailView`,
// `TrainingCustomExerciseEditor` and `ExerciseDBSourceView` (Strand/Screens/TrainingExerciseLibraryView.swift, kept
// for the Mac app) with the same stores and calls. New: the history as a chart (estimated 1RM, heaviest set, sets
// per session), every session one tap away, and editing or deleting an exercise the wearer made.

// MARK: - The exercise's page

struct KernExerciseDetail: View {
    @Environment(\.dismiss) private var dismiss
    let performance: TrainingPerformanceHistory
    let isFavorite: Bool
    var actionTitle: String = String(localized: "Add to workout")
    /// The library's quick action (add, swap), or nil where the page only shows the exercise.
    let onAction: ((TrainingExercise) -> Void)?
    let onToggleFavorite: () -> Void
    var onSave: ((TrainingExercise) -> Void)?
    var onDelete: ((TrainingExercise) async -> Bool)?

    @State private var exercise: TrainingExercise
    @State private var metric = 0
    @State private var editing = false
    @State private var showingHistory = false
    @State private var confirmingDelete = false
    @State private var message: String?
    @ObservedObject private var media = ExerciseMediaStore.shared
    @AppStorage(TrainingPreferences.weightUnitKey) private var weightUnitRaw = TrainingWeightUnit.kilograms.rawValue

    init(exercise: TrainingExercise, performance: TrainingPerformanceHistory, isFavorite: Bool,
         actionTitle: String = String(localized: "Add to workout"), onAction: ((TrainingExercise) -> Void)?,
         onToggleFavorite: @escaping () -> Void, onSave: ((TrainingExercise) -> Void)? = nil,
         onDelete: ((TrainingExercise) async -> Bool)? = nil) {
        _exercise = State(initialValue: exercise)
        self.performance = performance
        self.isFavorite = isFavorite
        self.actionTitle = actionTitle
        self.onAction = onAction
        self.onToggleFavorite = onToggleFavorite
        self.onSave = onSave
        self.onDelete = onDelete
    }

    private var unit: TrainingWeightUnit { TrainingWeightUnit(rawValue: weightUnitRaw) ?? .kilograms }
    private var records: TrainingPerformanceHistory.Records { performance.records(for: exercise.id, mode: exercise.mode) }
    private var entries: [TrainingPerformanceHistory.Entry] { performance.entries(for: exercise.id) }
    private var isOwn: Bool { exercise.source == .user }

    var body: some View {
        let info = TrainingLibraryPreparation.Info(exercise)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                StatementHeader(title: exercise.title, subtitle: KernExerciseText.mode(exercise.mode)) {
                    Button(action: onToggleFavorite) {
                        Image(systemName: isFavorite ? "star.fill" : "star")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(isFavorite ? KernSoft.amber : Statement.dim)
                            .frame(width: 40, height: 40)
                            .background(Color.white.opacity(0.07), in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.kernPlain)
                    .accessibilityLabel("Favorite")
                    .accessibilityAddTraits(isFavorite ? .isSelected : [])
                }
                pictureCard(info)
                if exercise.mediaId != nil, ExerciseMediaRegistry.shared.media(for: exercise) == nil {
                    KernExerciseMediaCard(dismissible: false)
                }
                if records.sessionCount > 0 { recordTiles }
                historyCard
                howToCard
                factsCard(info)
                if isOwn, onSave != nil || onDelete != nil { ownCard }
            }
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, onAction == nil ? 48 : 110)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .kernEditorLook(String(localized: "Exercise"))
        .safeAreaInset(edge: .bottom) {
            if let onAction {
                Button { onAction(exercise) } label: {
                    Label(actionTitle, systemImage: "plus")
                }
                .buttonStyle(KernButtonStyle(tint: Statement.energy))
                .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 8)
                .background(Statement.ground.ignoresSafeArea())
            }
        }
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        .sheet(isPresented: $editing) {
            NavigationStack {
                KernCustomExerciseEditor(existing: exercise, locked: records.sessionCount > 0) { updated in
                    onSave?(updated)
                    exercise = updated
                    editing = false
                }
            }
            .presentationBackground(Statement.ground)
        }
        .sheet(isPresented: $showingHistory) {
            KernExerciseHistorySheet(title: exercise.title, mode: exercise.mode, entries: entries.reversed(), records: records)
        }
        .confirmationDialog("Delete this exercise?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete exercise", role: .destructive) { delete() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("It goes from the library. An exercise a workout or routine uses stays.")
        }
        .alert("Exercise", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(message ?? "") }
    }

    // MARK: The picture

    private func pictureCard(_ info: TrainingLibraryPreparation.Info) -> some View {
        StatementCard(lifted: true) {
            if let item = ExerciseMediaRegistry.shared.media(for: exercise) {
                ExerciseMediaView(media: item, minHeight: 170, maxHeight: 300)
                Text(ExerciseMediaStore.Provider.displayCredit)
                    .font(.kern(.caption2)).foregroundStyle(Statement.faint).padding(.top, 8)
            } else {
                TrainingMusclePicture(values: TrainingMusclePicture.values(for: exercise), showsBack: true, height: 220)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
            }
            HStack(spacing: 14) {
                legend(TrainingMuscleMapAppearance.accent, String(localized: "Main target"))
                if !info.secondary.isEmpty { legend(TrainingMuscleMapAppearance.accent.opacity(0.45), String(localized: "Also works")) }
                Spacer(minLength: 0)
            }
            .padding(.top, 10)
        }
    }

    private func legend(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).font(.kern(.caption)).foregroundStyle(Statement.dim)
        }
    }

    // MARK: Records and history

    private var recordTiles: some View {
        KernTileRow {
            KernTile(label: String(localized: "Sessions"), icon: "calendar", tint: Statement.energy,
                     value: records.sessionCount.formatted(),
                     note: records.lastPerformedTs.map {
                         String(localized: "Last \(Date(timeIntervalSince1970: TimeInterval($0)).formatted(.dateTime.day().month(.abbreviated)))")
                     }, size: 24)
            if let best = records.bestEstimatedOneRepMaxKg {
                KernTile(label: String(localized: "Best 1RM"), icon: "chart.line.uptrend.xyaxis", tint: Statement.energy,
                         value: TrainingPreferences.formattedWeight(best, unit: unit), note: String(localized: "Estimated"),
                         size: 24)
            } else if let heaviest = records.heaviestSetKg {
                KernTile(label: String(localized: "Heaviest"), icon: "scalemass", tint: Statement.energy,
                         value: TrainingPreferences.formattedWeight(heaviest, unit: unit),
                         note: String(localized: "One set"), size: 24)
            }
        }
    }

    private struct Point: Identifiable {
        let id: Int
        let date: Date
        let value: Double
    }

    /// The views of the history this exercise has: an estimated 1RM only for weight and repetitions, a heaviest
    /// set only where a weight is logged, sets always.
    private var metrics: [(label: String, kind: Int)] {
        var out: [(String, Int)] = []
        if exercise.mode == .weightReps { out.append((String(localized: "Est. 1RM"), 0)) }
        if entries.contains(where: { $0.workingSets.contains { ($0.weightKg ?? 0) > 0 } }) {
            out.append((String(localized: "Heaviest"), 1))
        }
        out.append((String(localized: "Sets"), 2))
        return out.map { (label: $0.0, kind: $0.1) }
    }

    private func points(_ kind: Int) -> [Point] {
        entries.enumerated().compactMap { index, entry -> Point? in
            let date = Date(timeIntervalSince1970: TimeInterval(entry.startTs))
            let value: Double?
            switch kind {
            case 0: value = entry.workingSets.compactMap(Self.estimatedOneRepMax).max()
            case 1: value = entry.workingSets.compactMap(\.weightKg).filter { $0 > 0 }.max()
            default: value = Double(entry.workingSets.count)
            }
            guard let value else { return nil }
            return Point(id: index, date: date,
                         value: kind == 2 ? value : TrainingPreferences.displayWeight(value, unit: unit))
        }
    }

    /// Epley with the logged effort, as the records use (`TrainingPerformanceHistory`).
    private static func estimatedOneRepMax(_ set: TrainingPerformanceHistory.PerformedSet) -> Double? {
        guard let weight = set.weightKg, weight > 0, let reps = set.completedReps else { return nil }
        guard let effort = set.effort else { return OneRepMax.epley(weightKg: weight, reps: reps) }
        let rir = effort.scale == .rir ? effort.value : 10 - effort.value
        return OneRepMax.epley(weightKg: weight, reps: reps, rir: rir) ?? OneRepMax.epley(weightKg: weight, reps: reps)
    }

    private var historyCard: some View {
        let options = metrics
        let index = min(metric, options.count - 1)
        let kind = options[max(0, index)].kind
        let shown = points(kind)
        let recent = Array(entries.reversed().prefix(4))
        return StatementCard {
            HStack(alignment: .center) {
                KernEyebrow(text: String(localized: "Your history"), icon: "clock.arrow.circlepath", tint: Statement.energy)
                if entries.count >= 2, options.count > 1 {
                    KernSegment(labels: options.map { $0.label }, selection: $metric)
                        .fixedSize()
                }
            }
            if entries.isEmpty {
                Text("No sessions with this exercise yet. Once you log one, its records and history appear here.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
            } else {
                if shown.count >= 2 { chart(shown, kind: kind).padding(.top, 12) }
                VStack(spacing: 0) {
                    ForEach(Array(recent.enumerated()), id: \.offset) { offset, entry in
                        if offset > 0 { StatementRule() }
                        KernRow(label: Date(timeIntervalSince1970: TimeInterval(entry.startTs))
                                    .formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)),
                                detail: entry.isNative ? nil : String(localized: "Imported")) {
                            Text(KernExerciseText.summary(entry, unit: unit)).font(.kern(.subheadline, .semibold))
                                .monospacedDigit().lineLimit(1)
                        }
                    }
                }
                .padding(.top, 6)
                Button {
                    showingHistory = true
                } label: {
                    Text(entries.count == 1 ? String(localized: "The session, set by set")
                                            : String(localized: "All \(entries.count) sessions, set by set"))
                }
                .buttonStyle(KernButtonStyle(kind: .secondary, tint: Statement.energy, compact: true))
                .padding(.top, 8)
                if kind == 0, records.bestEstimatedOneRepMaxKg != nil {
                    Text("The estimated one-rep maximum is a projection from your logged sets, not a lift you performed.")
                        .font(.kern(.caption)).foregroundStyle(Statement.dim)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 10)
                }
            }
        }
    }

    private func chart(_ points: [Point], kind: Int) -> some View {
        let values = points.map(\.value)
        let low = kind == 2 ? 0 : ((values.min() ?? 0) * 0.94).rounded(.down)
        let high = kind == 2 ? max(4, (values.max() ?? 0) + 1) : ((values.max() ?? 1) * 1.04).rounded(.up)
        return Chart(points) { point in
            if kind == 2 {
                BarMark(x: .value("Day", point.date, unit: .day), y: .value("Sets", point.value), width: .fixed(8))
                    .foregroundStyle(Statement.energy)
                    .cornerRadius(4)
            } else {
                LineMark(x: .value("Day", point.date, unit: .day), y: .value("Weight", point.value))
                    .foregroundStyle(Statement.energy)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.monotone)
                PointMark(x: .value("Day", point.date, unit: .day), y: .value("Weight", point.value))
                    .foregroundStyle(Statement.energy)
                    .symbolSize(22)
            }
        }
        .chartYScale(domain: low...max(high, low + 1))
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisValueLabel(format: .dateTime.day().month(.abbreviated)).foregroundStyle(Statement.dim)
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                AxisGridLine().foregroundStyle(Statement.rule)
                AxisValueLabel().foregroundStyle(Statement.dim)
            }
        }
        .frame(height: 140)
        .accessibilityLabel(kind == 0 ? "Estimated one-rep maximum per session"
                            : kind == 1 ? "Heaviest set per session" : "Working sets per session")
    }

    // MARK: How it is done, and what it is

    private var howToCard: some View {
        StatementCard {
            KernEyebrow(text: String(localized: "How to do it"), icon: "list.number", tint: Statement.accent)
            if exercise.instructions.isEmpty {
                Text("Instructions are not available for this exercise yet. You can still use it for logging.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(exercise.instructions.enumerated()), id: \.offset) { index, instruction in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text("\(index + 1)").font(.kern(.caption, .bold)).monospacedDigit()
                                .foregroundStyle(Statement.accent)
                                .frame(width: 22, height: 22)
                                .background(Statement.accent.opacity(0.16), in: Circle())
                                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 6 }
                            Text(instruction).font(.kern(.subheadline)).foregroundStyle(Statement.text)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(.top, 10)
            }
        }
    }

    private func factsCard(_ info: TrainingLibraryPreparation.Info) -> some View {
        StatementCard {
            KernEyebrow(text: String(localized: "About it"), icon: "info.circle", tint: Statement.vitals)
            VStack(spacing: 0) {
                fact(String(localized: "Main muscle"),
                     info.primary.isEmpty ? TrainingDisplayNames.muscle(nil)
                                          : info.primary.map { TrainingDisplayNames.muscle($0) }.joined(separator: ", "))
                if !info.secondary.isEmpty {
                    StatementRule()
                    fact(String(localized: "Also works"), info.secondary.map { TrainingDisplayNames.muscle($0) }.joined(separator: ", "))
                }
                StatementRule()
                fact(String(localized: "Equipment"), exercise.equipmentIds.isEmpty
                     ? String(localized: "No equipment")
                     : exercise.equipmentIds.map(TrainingDisplayNames.equipment).joined(separator: ", "))
                StatementRule()
                fact(String(localized: "Tracked as"), KernExerciseText.mode(exercise.mode))
                if exercise.isUnilateral {
                    StatementRule()
                    fact(String(localized: "Sides"), String(localized: "Left and right separately"))
                }
                StatementRule()
                fact(String(localized: "Source"), sourceTitle)
            }
            .padding(.top, 4)
            Text(sourceExplanation).font(.kern(.caption)).foregroundStyle(Statement.dim)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
            if let attribution = exercise.attribution, !attribution.isEmpty {
                Text(attribution).font(.kern(.caption2)).foregroundStyle(Statement.faint)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }
        }
    }

    private func fact(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label).font(.kern(.subheadline)).foregroundStyle(Statement.dim)
            Spacer(minLength: 8)
            Text(value).font(.kern(.subheadline, .semibold)).multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 9)
        .accessibilityElement(children: .combine)
    }

    private var sourceTitle: String {
        switch exercise.source {
        case .noop: return "Kern"
        case .user: return String(localized: "Created by you")
        case .exerciseDB: return "ExerciseDB"
        case .imported: return String(localized: "Imported")
        }
    }

    private var sourceExplanation: String {
        switch exercise.source {
        case .noop: return String(localized: "Included in the offline starter library.")
        case .user: return String(localized: "Stored locally with your training data.")
        case .exerciseDB: return String(localized: "Provider content is shown only under the provider's applicable rights.")
        case .imported: return String(localized: "Imported metadata keeps its original source reference.")
        }
    }

    // MARK: The wearer's own exercise

    private var ownCard: some View {
        StatementCard {
            KernEyebrow(text: String(localized: "Your exercise"), icon: "person.crop.circle", tint: Statement.accent)
            HStack(spacing: 10) {
                if onSave != nil {
                    Button { editing = true } label: { Label("Edit", systemImage: "pencil") }
                        .buttonStyle(KernButtonStyle(kind: .secondary, tint: Statement.text, compact: true))
                }
                if onDelete != nil {
                    Button(role: .destructive) { confirmingDelete = true } label: { Label("Delete", systemImage: "trash") }
                        .buttonStyle(KernButtonStyle(kind: .secondary, tint: Statement.heart, compact: true))
                }
            }
            .padding(.top, 10)
        }
    }

    private func delete() {
        guard let onDelete else { return }
        let value = exercise
        Task {
            if await onDelete(value) {
                dismiss()
            } else {
                message = String(localized: "A workout or routine uses this exercise, so it stays in the library.")
            }
        }
    }
}

// MARK: - The editor

/// A new exercise of the wearer's own, or one of theirs changed. A new one is made exactly as the original editor
/// made it (`TrainingLibraryPreparation.customExercise`); an edit keeps the exercise's id, so its logged sets stay
/// with it, and its tracking is fixed once a session has been logged (`locked`).
struct KernCustomExerciseEditor: View {
    @Environment(\.dismiss) private var dismiss
    let existing: TrainingExercise?
    let locked: Bool
    let onSave: (TrainingExercise) -> Void
    @State private var name: String
    @State private var mode: TrainingMeasurementMode
    @State private var primaryMuscle: String
    @State private var equipment: String
    @State private var instruction: String
    @State private var unilateral: Bool

    init(existing: TrainingExercise?, locked: Bool, onSave: @escaping (TrainingExercise) -> Void) {
        self.existing = existing
        self.locked = locked
        self.onSave = onSave
        _name = State(initialValue: existing?.title ?? "")
        _mode = State(initialValue: existing?.mode ?? .weightReps)
        _primaryMuscle = State(initialValue: existing?.primaryMuscleId ?? "chest")
        _equipment = State(initialValue: existing?.equipmentIds
            .map { $0.replacingOccurrences(of: "-", with: " ") }.joined(separator: ", ") ?? "")
        _instruction = State(initialValue: existing?.instructions.joined(separator: "\n") ?? "")
        _unilateral = State(initialValue: existing?.isUnilateral ?? false)
    }

    private var canSave: Bool { !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        KernEditorPage(title: existing == nil ? String(localized: "New exercise") : String(localized: "Edit exercise"),
                       subtitle: String(localized: "Kept on this iPhone, for routines and free workouts")) {
            StatementCard(lifted: true) {
                HStack(alignment: .center, spacing: 14) {
                    TrainingMusclePicture(values: [primaryMuscle: 1], height: 84)
                        .frame(width: 70, height: 90)
                        .background(Statement.raised, in: RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous))
                    KernTextRow(label: String(localized: "Name"), prompt: String(localized: "Exercise name"),
                                text: $name, large: true)
                }
            }
            StatementCard {
                if locked {
                    KernRow(label: String(localized: "Tracked as"),
                            detail: String(localized: "Fixed once a session is logged"), stacked: true,
                            value: KernExerciseText.mode(mode))
                } else {
                    KernPickRow(label: String(localized: "Tracked as"),
                                options: TrainingMeasurementMode.allCases.map { ($0, KernExerciseText.mode($0)) },
                                selection: $mode)
                }
                StatementRule()
                KernSettingsToggle(title: String(localized: "Left and right separately"), isOn: $unilateral)
            }
            StatementCard {
                KernPickRow(label: String(localized: "Main muscle"),
                            options: TrainingMuscleCatalog.all.map { ($0.id, TrainingDisplayNames.muscle($0.id)) },
                            selection: $primaryMuscle)
                StatementRule()
                KernTextRow(label: String(localized: "Equipment"), prompt: String(localized: "Optional, for example Dumbbell"),
                            text: $equipment)
            }
            StatementCard {
                KernTextRow(label: String(localized: "How to do it"),
                            prompt: String(localized: "One clear instruction, optional"),
                            text: $instruction, multiline: true)
            }
            KernSettingsNote(text: String(localized: "Custom exercises stay on this device and can be used in routines and freestyle workouts."))
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { save() }.fontWeight(.semibold).disabled(!canSave)
            }
        }
    }

    private func save() {
        guard var exercise = existing else {
            guard let made = TrainingLibraryPreparation.customExercise(title: name, mode: mode, primary: primaryMuscle,
                    equipment: equipment, instruction: instruction, unilateral: unilateral) else { return }
            onSave(made)
            return
        }
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        exercise.title = title
        if !locked { exercise.mode = mode }
        exercise.primaryMuscleId = primaryMuscle
        exercise.isUnilateral = unilateral
        // The same spelling a new exercise's equipment gets, one per comma.
        exercise.equipmentIds = equipment.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { $0.lowercased().replacingOccurrences(of: " ", with: "-") }
        exercise.instructions = instruction.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        onSave(exercise)
    }
}

// MARK: - The ExerciseDB source

/// Exercises from a provider the wearer has access to: their endpoint, header and key, one page read, the ones
/// chosen stored. The same calls and the same key store as the original source page.
struct KernExerciseDBSource: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var repo: Repository
    let onImport: ([TrainingExercise]) -> Void
    @AppStorage("training.exerciseDB.endpoint") private var endpoint = ExerciseDBProviderClient.defaultEndpoint
    @AppStorage("training.exerciseDB.header") private var headerName = ExerciseDBProviderClient.defaultHeader
    @State private var key = ""
    @State private var results: [TrainingExercise] = []
    @State private var selected = Set<String>()
    @State private var loading = false
    @State private var errorMessage: String?
    @State private var hasStoredKey = false

    var body: some View {
        KernEditorPage(title: "ExerciseDB", subtitle: String(localized: "Exercises from a provider you have access to")) {
            StatementCard {
                KernEyebrow(text: String(localized: "Personal provider access"), icon: "key", tint: Statement.accent)
                field(String(localized: "HTTPS exercise endpoint")) {
                    TextField(String(localized: "https://…"), text: $endpoint)
                }
                StatementRule()
                field(String(localized: "API key header")) {
                    TextField(String(localized: "Header name"), text: $headerName)
                }
                StatementRule()
                field(String(localized: "API key")) {
                    SecureField(hasStoredKey ? String(localized: "Stored key: enter to replace")
                                             : String(localized: "API key, if required"), text: $key)
                }
                VStack(spacing: 8) {
                    Button {
                        Task { await load() }
                    } label: {
                        if loading { ProgressView().tint(Statement.ground) } else { Label("Load exercises", systemImage: "arrow.down.circle") }
                    }
                    .buttonStyle(KernButtonStyle())
                    .disabled(loading || !endpoint.lowercased().hasPrefix("https://"))
                    if hasStoredKey {
                        Button("Remove stored key", role: .destructive) {
                            ExerciseDBCredentials.clear(); hasStoredKey = false; key = ""; results = []; selected = []
                        }
                        .buttonStyle(KernButtonStyle(kind: .secondary, tint: Statement.heart, compact: true))
                    }
                }
                .padding(.top, 10)
            }
            KernSettingsNote(text: String(localized: "A key is stored securely on this device and used only for the endpoint you choose. Kern reads one page and sends no workout or health data."))
            if let errorMessage {
                StatementCard {
                    Label(errorMessage, systemImage: "exclamationmark.triangle")
                        .font(.kern(.footnote)).foregroundStyle(Statement.heart)
                }
            }
            if !results.isEmpty {
                StatementCard {
                    HStack {
                        KernEyebrow(text: String(localized: "Preview"), trailing: String(localized: "\(selected.count) of \(results.count)"),
                                    icon: "checklist", tint: Statement.energy)
                    }
                    Button(selected.count == results.count ? String(localized: "Clear selection") : String(localized: "Select all")) {
                        selected = selected.count == results.count ? [] : Set(results.map(\.id))
                    }
                    .font(.kern(.footnote, .semibold)).foregroundStyle(Statement.energy)
                    .buttonStyle(.kernPlain).padding(.top, 8)
                    ForEach(results) { exercise in
                        StatementRule().padding(.top, 4)
                        KernSettingsToggle(title: exercise.title,
                                           detail: exercise.primaryMuscleId.map(TrainingDisplayNames.muscle)
                                               ?? String(localized: "Muscle not mapped"),
                                           isOn: Binding(get: { selected.contains(exercise.id) }, set: { enabled in
                                               if enabled { selected.insert(exercise.id) } else { selected.remove(exercise.id) }
                                           }))
                    }
                }
                KernSettingsNote(text: String(localized: "Only selected exercise definitions are stored. Workout rows retain the exercise id, not instructions or media files."))
            }
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Add selected") { onImport(results.filter { selected.contains($0.id) }) }
                    .fontWeight(.semibold)
                    .disabled(selected.isEmpty)
            }
        }
        .onAppear { hasStoredKey = ExerciseDBCredentials.read() != nil }
        .onChange(of: endpoint) { _, _ in results = []; selected = [] }
        .onChange(of: headerName) { _, _ in results = []; selected = [] }
        .onChange(of: key) { _, _ in results = []; selected = [] }
    }

    private func field<F: View>(_ label: String, @ViewBuilder _ input: () -> F) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.kern(.caption)).foregroundStyle(Statement.dim)
            input()
                .font(.kern(.body))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .disabled(loading)
        }
        .padding(.vertical, 8)
    }

    @MainActor private func load() async {
        loading = true; errorMessage = nil; results = []; selected = []
        let supplied = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if !supplied.isEmpty {
            guard ExerciseDBCredentials.save(supplied) else {
                loading = false; errorMessage = String(localized: "The API key could not be saved securely.")
                return
            }
            hasStoredKey = true
        }
        do {
            let values = try await ExerciseDBProviderClient.fetch(
                endpoint: endpoint, key: supplied.isEmpty ? ExerciseDBCredentials.read() : supplied,
                headerName: headerName)
            let existing = await repo.nativeTrainingExercises()
            results = try ExerciseDBProviderClient.keepingMeasurementIdentity(values, existing: existing)
            selected = Set(results.map(\.id))
        } catch {
            errorMessage = String(localized: "The provider could not be reached or returned an unsupported response.")
        }
        loading = false
    }
}
