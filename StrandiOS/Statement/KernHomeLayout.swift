import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandCore

// LOCAL PATCH (Kern 1.1.0): Home your way. Home is drawn from one saved list: the sections it shows, in order, and
// the tiles in "Your tiles". Home (`KernNightSummary`, which is also the editor in its edit mode) and its skeleton
// (`KernHomeSkeleton`) read that list, so the page that loads is the page that was set up. The three gauges stay
// at the top of every Home.

/// One part of Home under the gauges.
enum KernHomeSection: String, CaseIterable, Identifiable {
    // LOCAL PATCH (Kern 1.1.2): actions and rings.
    case streaks, coach, actions, tiles, rings, training, stressEnergy, vitals, sleep, heart
    case goals, journal, weight, load

    var id: String { rawValue }

    var title: String {
        switch self {
        case .streaks: return String(localized: "Streaks")
        case .coach: return String(localized: "Coach line")
        case .tiles: return String(localized: "Your tiles")
        case .actions: return String(localized: "Quick actions")
        case .rings: return String(localized: "Rings")
        case .training: return String(localized: "Training")
        case .stressEnergy: return String(localized: "Stress & Energy")
        case .vitals: return String(localized: "Vitals")
        case .sleep: return String(localized: "Sleep")
        case .heart: return String(localized: "Heart")
        case .goals: return String(localized: "Goals")
        case .journal: return String(localized: "Last night's journal")
        case .weight: return String(localized: "Weight")
        case .load: return String(localized: "Training load")
        }
    }

    var detail: String {
        switch self {
        case .streaks: return String(localized: "Only on days a streak is running")
        case .coach: return String(localized: "Today in one sentence")
        case .tiles: return String(localized: "Single figures you pick")
        case .actions: return String(localized: "Buttons you pick: workout, breathe, weigh in…")
        case .rings: return String(localized: "Move, Exercise and Stand")
        case .training: return String(localized: "Today's target, plan and workouts")
        case .stressEnergy: return String(localized: "Stress by hour and calories")
        case .vitals: return String(localized: "Last night's vitals")
        case .sleep: return String(localized: "Last night and tonight's bedtime")
        case .heart: return String(localized: "Your pulse through the day")
        case .goals: return String(localized: "This week's goals and how they are going")
        case .journal: return String(localized: "Your answers, on days you logged them")
        case .weight: return String(localized: "Latest weigh-in and the last 30 days")
        case .load: return String(localized: "Strength and cardio against your usual")
        }
    }

    var symbol: String {
        switch self {
        case .streaks: return "flame.fill"
        case .coach: return "text.bubble.fill"
        case .tiles: return "square.grid.2x2.fill"
        case .actions: return "bolt.circle.fill"
        case .rings: return "circle.circle"
        case .training: return "figure.run"
        case .stressEnergy: return "brain.head.profile"
        case .vitals: return "waveform.path.ecg"
        case .sleep: return "moon.fill"
        case .heart: return "heart.fill"
        case .goals: return "flag.checkered"
        case .journal: return "book.closed.fill"
        case .weight: return "scalemass.fill"
        case .load: return "chart.bar.fill"
        }
    }

    /// LOCAL PATCH (Kern 1.1.2): sections with a second, smaller version, and the names of the two versions on
    /// the switch edit mode shows under the section's name.
    var hasCompact: Bool { self == .sleep || self == .heart || self == .vitals }
    var versionNames: [String] {
        self == .vitals ? [String(localized: "All"), String(localized: "Top three")]
                        : [String(localized: "Full"), String(localized: "Compact")]
    }

    var tint: Color {
        switch self {
        case .streaks, .training: return Statement.energy
        case .coach: return Statement.good
        case .tiles, .actions: return Statement.accent
        case .rings: return KernRingGoals.exerciseColor
        case .stressEnergy, .vitals: return Statement.vitals
        case .sleep: return Statement.sleep
        case .heart: return Statement.heart
        case .goals: return Statement.good
        case .journal: return KernSoft.amber
        case .weight: return Statement.vitals
        case .load: return Statement.energy
        }
    }
}

/// One figure in "Your tiles". Every tile reads what Home has already loaded for the day (or the strap's live
/// state), so a tile never loads on its own and never changes size once Home is shown.
enum KernHomeTile: String, CaseIterable, Identifiable {
    case steps, calories, heartNow, hrv, restingHr, spo2, breathing, skinTemp, asleep, battery, nextAlarm
    case exercise, stand, wakeUps, restingKcal, stepGoal, sleepDebt, weight

    var id: String { rawValue }

    var title: String {
        switch self {
        case .steps: return String(localized: "Steps")
        case .calories: return String(localized: "Calories")
        case .heartNow: return String(localized: "Heart rate")
        case .hrv: return String(localized: "HRV")
        case .restingHr: return String(localized: "Resting HR")
        case .spo2: return String(localized: "Blood oxygen")
        case .breathing: return String(localized: "Breathing")
        case .skinTemp: return String(localized: "Skin temp")
        case .asleep: return String(localized: "Time asleep")
        case .battery: return String(localized: "Strap battery")
        case .nextAlarm: return String(localized: "Next alarm")
        case .exercise: return String(localized: "Exercise")
        case .stand: return String(localized: "Stand")
        case .wakeUps: return String(localized: "Wake-ups")
        case .restingKcal: return String(localized: "Resting kcal")
        case .stepGoal: return String(localized: "Step goal")
        case .sleepDebt: return String(localized: "Sleep debt")
        case .weight: return String(localized: "Weight")
        }
    }

    var symbol: String {
        switch self {
        case .steps: return "figure.walk"
        case .calories: return "flame.fill"
        case .heartNow: return "heart.fill"
        case .hrv: return "waveform.path.ecg"
        case .restingHr: return "heart.text.square.fill"
        case .spo2: return "drop.fill"
        case .breathing: return "lungs.fill"
        case .skinTemp: return "thermometer.medium"
        case .asleep: return "bed.double.fill"
        case .battery: return "battery.75percent"
        case .nextAlarm: return "alarm.fill"
        case .exercise: return "stopwatch.fill"
        case .stand: return "figure.stand"
        case .wakeUps: return "eye.fill"
        case .restingKcal: return "flame"
        case .stepGoal: return "target"
        case .sleepDebt: return "hourglass"
        case .weight: return "scalemass.fill"
        }
    }

    var tint: Color {
        switch self {
        case .steps, .battery: return Statement.good
        case .calories: return Statement.energy
        case .heartNow, .restingHr: return Statement.heart
        case .hrv, .spo2, .breathing: return Statement.vitals
        case .skinTemp: return KernSoft.amber
        case .asleep, .nextAlarm, .wakeUps, .sleepDebt: return Statement.sleep
        case .exercise: return KernRingGoals.exerciseColor
        case .stand: return KernRingGoals.standColor
        case .restingKcal: return Statement.energy
        case .stepGoal: return Statement.good
        case .weight: return Statement.vitals
        }
    }

    /// The page a tap opens; nil for tiles that have no page of their own on Home's tabs.
    var topic: HealthTopic? {
        switch self {
        case .steps, .calories: return .energy
        case .heartNow, .restingHr: return .heart
        case .hrv, .spo2, .breathing, .skinTemp: return .vitals
        case .asleep, .wakeUps, .sleepDebt: return .sleep
        case .exercise, .stand, .restingKcal, .stepGoal: return .energy
        case .weight: return .health
        case .battery, .nextAlarm: return nil
        }
    }

    /// LOCAL PATCH (Kern 1.1.2): tiles with a day to draw, which can also sit across both columns with a small
    /// chart of the day.
    var canBeWide: Bool { self == .steps || self == .calories || self == .heartNow }

    /// The `BodyVitalReading.key` a vitals tile shows.
    var vitalKey: String? {
        switch self {
        case .hrv: return "hrv"
        case .restingHr: return "rhr"
        case .spo2: return "spo2"
        case .breathing: return "resp"
        case .skinTemp: return "skin"
        default: return nil
        }
    }
}

/// The saved layout. Stored as comma lists of raw values; an unknown value (a tile from a later version, then
/// rolled back) is skipped, and a section a later version adds is not in anyone's saved list, so it never shows
/// up on a Home by itself. An empty list is a choice too ("only the gauges").
enum KernHomeLayout {
    static let sectionsKey = "kern.home.sections"
    static let tilesKey = "kern.home.tiles"
    /// The Home Kern had before it could be changed, so nobody's Home changes on the update.
    static let usualSections: [KernHomeSection] = [.streaks, .coach, .training, .stressEnergy, .vitals, .sleep, .heart]
    static let usualTiles: [KernHomeTile] = [.steps, .calories, .hrv, .restingHr]
    static let mostTiles = 8
    /// LOCAL PATCH (Kern 1.1.2): the rest of the page, each on unless turned off.
    static let weatherLineKey = "kern.home.weatherLine"
    static let weekStripKey = "kern.home.weekStrip"
    static let syncLineKey = "kern.home.syncLine"
    /// The quick actions' buttons, in order (item 3).
    static let actionsKey = "kern.home.actions"
    static let usualActions: [KernHomeAction] = [.workout, .breathe, .weighIn, .journal, .alarm]
    static var usualActionsRaw: String { raw(usualActions) }
    static let mostActions = 5
    static func actions(_ raw: String) -> [KernHomeAction] { decode(raw) }
    /// LOCAL PATCH (Kern 1.1.2): the tiles drawn wide (item 5) and the sections drawn compact (item 6). Kept apart
    /// from the lists above, so a build without them reads the layout as it always did.
    static let wideTilesKey = "kern.home.wideTiles"
    /// LOCAL PATCH (Kern 1.1.2): the gauges (item 7), the layout kept before a ready-made one was picked (item 8)
    /// and compact Home (item 9).
    static let gaugesKey = "kern.home.gauges"
    static let gaugesShownKey = "kern.home.gaugesShown"
    static let fourthGaugeKey = "kern.home.fourthGauge"
    static let yoursKey = "kern.home.yours"
    static let compactModeKey = "kern.home.compactMode"
    static let usualGauges: [KernHomeGauge] = [.strain, .charge, .sleep]
    static var usualGaugesRaw: String { raw(usualGauges) }
    /// Always all three, in the saved order; one missing from the list goes back at its end.
    static func gauges(_ raw: String) -> [KernHomeGauge] {
        let saved: [KernHomeGauge] = decode(raw)
        return saved + KernHomeGauge.allCases.filter { !saved.contains($0) }
    }
    static let compactKey = "kern.home.compact"
    static func wide(_ raw: String) -> Set<KernHomeTile> { Set(decode(raw).filter(\.canBeWide)) }
    static func compact(_ raw: String) -> Set<KernHomeSection> {
        Set((decode(raw) as [KernHomeSection]).filter(\.hasCompact))
    }

    /// The rows "Your tiles" draws: a wide tile on a row of its own, the others two to a row in order, so a small
    /// tile just before a wide one keeps its row to itself. Home, the skeleton and edit mode all use this.
    static func rows(_ tiles: [KernHomeTile], wide: Set<KernHomeTile>) -> [[KernHomeTile]] {
        var rows: [[KernHomeTile]] = []
        var pending: [KernHomeTile] = []
        for tile in tiles {
            if wide.contains(tile) {
                if !pending.isEmpty { rows.append(pending); pending = [] }
                rows.append([tile])
            } else {
                pending.append(tile)
                if pending.count == 2 { rows.append(pending); pending = [] }
            }
        }
        if !pending.isEmpty { rows.append(pending) }
        return rows
    }

    static var usualSectionsRaw: String { raw(usualSections) }
    static var usualTilesRaw: String { raw(usualTiles) }

    static func sections(_ raw: String) -> [KernHomeSection] { decode(raw) }
    static func tiles(_ raw: String) -> [KernHomeTile] { decode(raw) }

    static func raw<T: RawRepresentable>(_ items: [T]) -> String where T.RawValue == String {
        items.map(\.rawValue).joined(separator: ",")
    }

    private static func decode<T: RawRepresentable & Hashable>(_ raw: String) -> [T] where T.RawValue == String {
        var seen = Set<T>()
        var out: [T] = []
        for part in raw.split(separator: ",") {
            if let item = T(rawValue: String(part)), seen.insert(item).inserted { out.append(item) }
        }
        return out
    }
}

// MARK: - Gauges

/// Kern's three scores at the top of Home. They can be moved and hidden together, not one by one.
enum KernHomeGauge: String, CaseIterable, Identifiable {
    case strain, charge, sleep
    var id: String { rawValue }
    var title: String {
        switch self {
        case .strain: return String(localized: "Strain")
        case .charge: return String(localized: "Charge")
        case .sleep: return String(localized: "Sleep")
        }
    }
}

/// The optional fourth gauge: a goal for the day.
enum KernHomeFourthGauge: String, CaseIterable, Identifiable {
    case none, stepGoal, move, exercise
    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: return String(localized: "None")
        case .stepGoal: return String(localized: "Step goal")
        case .move: return String(localized: "Move goal (active kcal)")
        case .exercise: return String(localized: "Exercise minutes")
        }
    }
}

/// LOCAL PATCH (Kern 1.1.2): sizes Home draws at, normal or compact. Text keeps the wearer's size either way;
/// only the gauges, the tiles and the gaps shrink. Home, edit mode and the skeleton all read these, so the
/// skeleton stays the shape of the page.
struct KernHomeMetrics {
    let compact: Bool

    var gap: CGFloat { compact ? 8 : 12 }
    var tileHeight: CGFloat { compact ? 74 : 88 }
    var wideHeight: CGFloat { compact ? 88 : 104 }
    var tilePadding: CGFloat { compact ? 7 : 10 }
    func gaugeDiameter(count: Int) -> CGFloat { count >= 4 ? (compact ? 60 : 72) : (compact ? 72 : 92) }
    func gaugeLine(count: Int) -> CGFloat { gaugeDiameter(count: count) < 80 ? 8 : 9 }
    var gaugeTop: CGFloat { compact ? 10 : 16 }
    var gaugeBottom: CGFloat { compact ? 10 : 14 }
    /// The label and word under each gauge.
    static let gaugeLabels: CGFloat = 40
}

private struct KernHomeCompactKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// Compact Home is on (`KernHomeLayout.compactModeKey`).
    var kernHomeCompact: Bool {
        get { self[KernHomeCompactKey.self] }
        set { self[KernHomeCompactKey.self] = newValue }
    }
}

// MARK: - Ready-made layouts

/// Home's sections and tiles with their sizes, as one value: what a ready-made layout sets and what "Yours" keeps.
struct KernHomeSnapshot: Equatable {
    var sections: [KernHomeSection]
    var tiles: [KernHomeTile]
    var wide: Set<KernHomeTile> = []
    var compact: Set<KernHomeSection> = []

    /// Stored as the four comma lists joined by "|".
    var stored: String {
        [KernHomeLayout.raw(sections), KernHomeLayout.raw(tiles),
         KernHomeLayout.raw(KernHomeTile.allCases.filter { wide.contains($0) }),
         KernHomeLayout.raw(KernHomeSection.allCases.filter { compact.contains($0) })].joined(separator: "|")
    }

    init(sections: [KernHomeSection], tiles: [KernHomeTile], wide: Set<KernHomeTile> = [], compact: Set<KernHomeSection> = []) {
        self.sections = sections
        self.tiles = tiles
        self.wide = wide
        self.compact = compact
    }

    init?(stored: String) {
        let parts = stored.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 4 else { return nil }
        self.init(sections: KernHomeLayout.sections(parts[0]), tiles: KernHomeLayout.tiles(parts[1]),
                  wide: KernHomeLayout.wide(parts[2]), compact: KernHomeLayout.compact(parts[3]))
    }
}

/// A layout to start from. Picking one replaces the sections and tiles; everything can still be changed after.
enum KernHomePreset: String, CaseIterable, Identifiable {
    case kern, minimal, training, sleep, everything
    var id: String { rawValue }

    var title: String {
        switch self {
        case .kern: return String(localized: "Kern's Home")
        case .minimal: return String(localized: "Minimal")
        case .training: return String(localized: "Training first")
        case .sleep: return String(localized: "Sleep first")
        case .everything: return String(localized: "Everything")
        }
    }

    var detail: String {
        switch self {
        case .kern: return String(localized: "Home as Kern ships it")
        case .minimal: return String(localized: "The gauges and six tiles")
        case .training: return String(localized: "Training, rings and quick actions at the top")
        case .sleep: return String(localized: "Sleep, vitals and heart at the top")
        case .everything: return String(localized: "Every section")
        }
    }

    var snapshot: KernHomeSnapshot {
        switch self {
        case .kern:
            return KernHomeSnapshot(sections: KernHomeLayout.usualSections, tiles: KernHomeLayout.usualTiles)
        case .minimal:
            return KernHomeSnapshot(sections: [.tiles], tiles: [.steps, .calories, .hrv, .restingHr, .asleep, .heartNow])
        case .training:
            return KernHomeSnapshot(sections: [.coach, .training, .rings, .actions, .tiles, .stressEnergy, .sleep],
                                    tiles: [.calories, .heartNow, .exercise, .restingHr])
        case .sleep:
            return KernHomeSnapshot(sections: [.coach, .sleep, .vitals, .heart, .tiles, .training],
                                    tiles: [.asleep, .sleepDebt, .wakeUps, .hrv])
        case .everything:
            return KernHomeSnapshot(sections: KernHomeSection.allCases, tiles: KernHomeLayout.usualTiles)
        }
    }

    static func matching(_ snapshot: KernHomeSnapshot) -> KernHomePreset? {
        allCases.first { $0.snapshot == snapshot }
    }
}

// MARK: - Saved layouts

/// Everything a saved layout holds: sections and tiles with their sizes (`KernHomeSnapshot`), the gauges and the
/// fourth one, Compact Home and the quick actions. Not the weather sky, week strip or sync line: those are how Kern
/// looks, not a layout, so switching layouts leaves them as set.
struct KernHomeFull: Codable, Equatable {
    var layout: String
    var gauges: String
    var gaugesShown: Bool
    var fourth: String
    var compactMode: Bool
    var actions: String

    var snapshot: KernHomeSnapshot? { KernHomeSnapshot(stored: layout) }

    /// Each value written the way it is read back, so two equal Homes compare equal however they were stored.
    var normalized: KernHomeFull {
        var out = self
        if let snapshot { out.layout = snapshot.stored }
        out.gauges = KernHomeLayout.raw(KernHomeLayout.gauges(gauges))
        out.fourth = (KernHomeFourthGauge(rawValue: fourth) ?? KernHomeFourthGauge.none).rawValue
        out.actions = KernHomeLayout.raw(KernHomeLayout.actions(actions))
        return out
    }

    func same(as other: KernHomeFull) -> Bool { normalized == other.normalized }

    /// "7 sections · 8 tiles · 4 gauges", with "compact" for Compact Home.
    var summary: String {
        guard let snapshot else { return "" }
        var parts: [String] = []
        let sections = snapshot.sections.count
        parts.append(sections == 1 ? String(localized: "1 section") : String(localized: "\(sections) sections"))
        if snapshot.sections.contains(.tiles) {
            let tiles = snapshot.tiles.count
            parts.append(tiles == 1 ? String(localized: "1 tile") : String(localized: "\(tiles) tiles"))
        }
        if gaugesShown {
            let four = (KernHomeFourthGauge(rawValue: fourth) ?? KernHomeFourthGauge.none) != KernHomeFourthGauge.none
            parts.append(four ? String(localized: "4 gauges") : String(localized: "3 gauges"))
        } else {
            parts.append(String(localized: "no gauges"))
        }
        if compactMode { parts.append(String(localized: "compact")) }
        return parts.joined(separator: " · ")
    }

    static func decode(_ json: String) -> KernHomeFull? {
        guard !json.isEmpty, let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(KernHomeFull.self, from: data)
    }

    var json: String {
        (try? JSONEncoder().encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }
}

/// A layout saved under a name.
struct KernSavedLayout: Codable, Identifiable, Equatable {
    var id: UUID
    var name: String
    var full: KernHomeFull
}

/// The saved layouts, newest last, as JSON under one key.
enum KernSavedLayouts {
    static let key = "kern.home.saved"
    /// "Yours" with everything a saved layout holds; `KernHomeLayout.yoursKey` keeps only the snapshot (sections and tiles).
    static let yoursKey = "kern.home.yoursFull"
    static let most = 10

    static func list(_ json: String) -> [KernSavedLayout] {
        guard !json.isEmpty, let data = json.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([KernSavedLayout].self, from: data)) ?? []
    }

    static func json(_ list: [KernSavedLayout]) -> String {
        (try? JSONEncoder().encode(list)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    static func matching(_ full: KernHomeFull, in list: [KernSavedLayout]) -> KernSavedLayout? {
        list.first { $0.full.same(as: full) }
    }

    /// The name offered for a new layout: "Layout 3", the first number not taken.
    static func suggestedName(_ list: [KernSavedLayout]) -> String {
        let taken = Set(list.map(\.name))
        var number = list.count + 1
        while taken.contains(String(localized: "Layout \(number)")) { number += 1 }
        return String(localized: "Layout \(number)")
    }

    /// A name trimmed, never empty, at most 30 characters.
    static func clean(_ name: String, fallback: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return String((trimmed.isEmpty ? fallback : trimmed).prefix(30))
    }
}

/// "Start from a layout": your saved layouts, then Kern's ready-made ones and "Yours", each with its sections as
/// small symbols in order. Saved layouts can be renamed, updated to Home as it is now, or deleted (asked first).
struct KernHomePresetPicker: View {
    let current: KernHomeSnapshot
    let currentFull: KernHomeFull
    let yours: KernHomeFull?
    let apply: (KernHomeSnapshot) -> Void
    let applyFull: (KernHomeFull) -> Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage(KernSavedLayouts.key) private var savedJSON = ""
    @State private var saving = false
    @State private var renaming: KernSavedLayout?
    @State private var renameText = ""
    @State private var deleting: KernSavedLayout?

    private var saved: [KernSavedLayout] { KernSavedLayouts.list(savedJSON) }

    var body: some View {
        NavigationStack {
            StatementScreen {
                StatementHeader(title: "Start from a layout", subtitle: "Replaces what Home shows")
                StatementSectionLabel(text: "Your layouts")
                VStack(spacing: 10) {
                    ForEach(saved) { layout in savedRow(layout) }
                    saveButton
                }
                StatementSectionLabel(text: "Kern's layouts")
                VStack(spacing: 10) {
                    ForEach(KernHomePreset.allCases) { preset in
                        row(preset.title, preset.detail, preset.snapshot, on: preset.snapshot == current) {
                            apply(preset.snapshot)
                        }
                    }
                    if let yours, let snapshot = yours.snapshot, KernHomePreset.matching(snapshot) == nil,
                       KernSavedLayouts.matching(yours, in: saved) == nil {
                        row(String(localized: "Yours"), String(localized: "Your layout from before the last pick"), snapshot,
                            on: yours.same(as: currentFull)) { applyFull(yours) }
                    }
                }
                KernSettingsNote(text: "Picking a layout keeps the one you had as \"Yours\", so trying one is never a loss. A layout keeps the sections, tiles, gauges, Compact Home and quick actions; the weather sky, week strip and sync line stay as set.")
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.foregroundStyle(Statement.accent)
                }
            }
            .toolbarBackground(.hidden, for: .navigationBar)
            .sheet(isPresented: $saving) {
                KernSaveLayoutSheet(suggested: KernSavedLayouts.suggestedName(saved)) { name in
                    var list = saved
                    guard list.count < KernSavedLayouts.most else { return }
                    list.append(KernSavedLayout(id: UUID(), name: name, full: currentFull.normalized))
                    savedJSON = KernSavedLayouts.json(list)
                }
            }
            .alert("Rename layout", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Name", text: $renameText)
                Button("Cancel", role: .cancel) { renaming = nil }
                Button("Rename") {
                    if let target = renaming {
                        savedJSON = KernSavedLayouts.json(saved.map { layout in
                            var layout = layout
                            if layout.id == target.id { layout.name = KernSavedLayouts.clean(renameText, fallback: target.name) }
                            return layout
                        })
                    }
                    renaming = nil
                }
            }
            .confirmationDialog(deleting.map { "Delete \"\($0.name)\"?" } ?? "",
                                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                titleVisibility: .visible) {
                Button("Delete layout", role: .destructive) {
                    if let target = deleting { savedJSON = KernSavedLayouts.json(saved.filter { $0.id != target.id }) }
                    deleting = nil
                }
                Button("Cancel", role: .cancel) { deleting = nil }
            } message: {
                Text("Home stays as it is now.")
            }
        }
        .environment(\.colorScheme, .dark)
        .environment(\.statementEmbedded, false)
        .tint(Statement.accent)
        .presentationDragIndicator(.visible)
    }

    @ViewBuilder
    private var saveButton: some View {
        if saved.count < KernSavedLayouts.most {
            Button { saving = true } label: {
                HStack(spacing: 10) {
                    Image(systemName: "plus.circle.fill").font(.system(size: 18))
                    Text("Save this layout").font(.kern(.subheadline, .semibold))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Statement.accent)
                .padding(.horizontal, 14).frame(minHeight: 52)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .overlay(RoundedRectangle(cornerRadius: KernRadius.card, style: .continuous)
                    .strokeBorder(Statement.accent.opacity(0.45), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
            }
            .buttonStyle(.kernPlain)
            .accessibilityHint("Saves Home as it is now under a name")
        } else {
            Text("Ten layouts saved. Delete one to save another.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
        }
    }

    private func savedRow(_ layout: KernSavedLayout) -> some View {
        let on = layout.full.same(as: currentFull)
        return ZStack(alignment: .topTrailing) {
            row(layout.name, layout.full.summary, layout.full.snapshot ?? current, on: on, trailingRoom: true) {
                applyFull(layout.full)
            }
            Menu {
                Button { renameText = layout.name; renaming = layout } label: { Label("Rename", systemImage: "pencil") }
                Button {
                    savedJSON = KernSavedLayouts.json(saved.map { item in
                        var item = item
                        if item.id == layout.id { item.full = currentFull.normalized }
                        return item
                    })
                } label: { Label("Update to Home now", systemImage: "arrow.triangle.2.circlepath") }
                .disabled(on)
                Button(role: .destructive) { deleting = layout } label: { Label("Delete", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold)).foregroundStyle(Statement.dim)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .padding(.top, 4).padding(.trailing, 4)
            .accessibilityLabel("More for \(layout.name)")
        }
    }

    private func sectionNames(_ snapshot: KernHomeSnapshot) -> String {
        snapshot.sections.map(\.title).joined(separator: ", ")
    }

    private func row(_ title: String, _ detail: String, _ snapshot: KernHomeSnapshot, on: Bool, trailingRoom: Bool = false,
                     action: @escaping () -> Void) -> some View {
        Button {
            action()
            dismiss()
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.kern(.body, .semibold)).foregroundStyle(Statement.text).lineLimit(1)
                        Text(detail).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    if on {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 18)).foregroundStyle(Statement.good)
                    }
                    if trailingRoom { Color.clear.frame(width: 36, height: 1) }
                }
                // LOCAL PATCH (Kern 1.1.2): wrap the symbols. Everything has fourteen sections, and one
                // row of them was wider than the screen and stretched the whole sheet off its left edge.
                KernChipFlow(spacing: 6) {
                    ForEach(snapshot.sections) { section in
                        Image(systemName: section.symbol).font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(section.tint)
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(Statement.raised))
                    }
                    if snapshot.sections.isEmpty {
                        Text("Only the gauges").font(.kern(.caption)).foregroundStyle(Statement.dim)
                    }
                }
                .accessibilityHidden(true)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .kernPane(cornerRadius: KernRadius.card)
            .overlay(RoundedRectangle(cornerRadius: KernRadius.card, style: .continuous)
                .strokeBorder(on ? Statement.good : .clear, lineWidth: 2))
        }
        .buttonStyle(.kernPlain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title). \(detail). \(sectionNames(snapshot))")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// "Save this layout": a name and what a layout keeps.
struct KernSaveLayoutSheet: View {
    let suggested: String
    let save: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @FocusState private var focused: Bool

    private static let kept = [
        String(localized: "Sections and their order"),
        String(localized: "Tiles, small or wide"),
        String(localized: "Full or compact cards"),
        String(localized: "Gauges and the fourth one"),
        String(localized: "Compact Home"),
        String(localized: "Quick action buttons"),
    ]

    var body: some View {
        NavigationStack {
            StatementScreen {
                StatementHeader(title: "Save this layout", subtitle: "Home as it is now")
                TextField(suggested, text: $name)
                    .font(.kern(.body))
                    .focused($focused)
                    .submitLabel(.done)
                    .onSubmit(commit)
                    .padding(.horizontal, 14).frame(minHeight: 50)
                    .kernPane(cornerRadius: KernRadius.card)
                    .accessibilityLabel("Name")
                StatementSectionLabel(text: "A layout keeps")
                StatementCard {
                    ForEach(Array(Self.kept.enumerated()), id: \.offset) { index, item in
                        if index > 0 { StatementRule() }
                        HStack {
                            Text(item).font(.kern(.subheadline))
                            Spacer(minLength: 8)
                            Image(systemName: "checkmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(Statement.good)
                        }
                        .padding(.vertical, 3)
                    }
                    StatementRule()
                    Text("Weather sky, week strip and sync line stay as set")
                        .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.vertical, 3)
                }
                Button(action: commit) {
                    Text("Save").font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.surface)
                        .frame(maxWidth: .infinity).frame(minHeight: 48)
                        .background(Capsule().fill(Statement.good))
                        .contentShape(Capsule())
                }
                .buttonStyle(.kernPlain)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.foregroundStyle(Statement.accent)
                }
            }
            .toolbarBackground(.hidden, for: .navigationBar)
        }
        .environment(\.colorScheme, .dark)
        .environment(\.statementEmbedded, false)
        .tint(Statement.accent)
        .presentationDragIndicator(.visible)
        .onAppear { focused = true }
    }

    private func commit() {
        save(KernSavedLayouts.clean(name, fallback: suggested))
        dismiss()
    }
}

// MARK: - Edit mode

/// LOCAL PATCH (Kern 1.1.1): Edit Home happens on Home itself. Each real card gets arrows and a cross, the sections
/// not on Home wait under them as dimmed previews of the real card, and the card just added is outlined in green for
/// a moment. Settings › App › Home screen opens this same mode.
@MainActor
final class KernHomeEdit: ObservableObject {
    static let shared = KernHomeEdit()

    @Published private(set) var on = false
    /// The section just added, outlined for a moment.
    @Published private(set) var fresh: KernHomeSection?
    /// Counts the requests from Settings, so the tab shell closes Settings and shows Home.
    @Published private(set) var fromSettings = 0

    static let motion = Animation.timingCurve(0.22, 1, 0.36, 1, duration: 0.24)

    func begin(fromSettings settings: Bool = false) {
        HealthDate.shared.set(Date())
        withAnimation(Self.motion) { on = true }
        if settings { fromSettings += 1 }
    }

    func end() {
        withAnimation(Self.motion) { on = false; fresh = nil }
    }

    func mark(_ section: KernHomeSection) {
        fresh = section
        Task {
            try? await Task.sleep(for: .milliseconds(1600))
            if fresh == section { withAnimation(.easeOut(duration: 0.4)) { fresh = nil } }
        }
    }
}

/// Settings › App › Home screen (and the search's "Home screen" and "Weather sky"): closes Settings and puts Home
/// in edit mode, so there is one editor and it is Home.
struct KernHomeEditHandoff: View {
    var body: some View {
        StatementScreen {
            StatementHeader(title: "Home screen", subtitle: "Opening Home to edit")
        }
        .kernPage("Home screen")
        .onAppear { KernHomeEdit.shared.begin(fromSettings: true) }
    }
}

// MARK: - Tiles on Home

/// "Your tiles": two columns of fixed-height tiles, from the day Home already holds. In edit mode each tile gets a
/// cross and arrows, and a dashed tile opens the picker.
struct KernHomeTiles: View {
    let day: StatementDay
    let tiles: [KernHomeTile]
    let open: (HealthTopic) -> Void
    let edit: () -> Void
    var editing = false
    /// Tonight's sleep need (the sleep debt tile) and the latest weight (the weight tile), as Home read them.
    var need: KernSleepNeed.Breakdown? = nil
    var weight: KernHomeWeight? = nil

    // LOCAL PATCH (Kern 1.1.5): redraws when what it shows changes, not with every heartbeat (KernWatch).
    @StateObject private var liveWatch = KernWatched.live { [$0.charging, $0.kernBatteryLevel] }
    private var live: LiveState { liveWatch.object }
    // LOCAL PATCH (Kern 1.1.5): read, not watched. It publishes with every heartbeat and nothing here shows that (KernWatch).
    private var model: AppModel { KernWatched.model }
    @EnvironmentObject private var behavior: BehaviorStore
    @AppStorage(DashboardMomentum.Keys.stepGoal) private var stepGoal = 0
    @AppStorage(KernHomeLayout.tilesKey) private var tilesRaw = KernHomeLayout.usualTilesRaw
    @AppStorage(KernHomeLayout.wideTilesKey) private var wideRaw = ""
    @State private var picking = false

    @Environment(\.kernHomeCompact) private var compactMode
    private var metrics: KernHomeMetrics { KernHomeMetrics(compact: compactMode) }
    static let spacing: CGFloat = 8

    private var wide: Set<KernHomeTile> { KernHomeLayout.wide(wideRaw) }

    var body: some View {
        VStack(spacing: 0) {
            if tiles.isEmpty {
                Button { if editing { picking = true } else { edit() } } label: { addTile(String(localized: "Add a tile")) }
                    .buttonStyle(.kernPlain)
            } else {
                let alarm = self.alarm
                let wide = self.wide
                let rows = KernHomeLayout.rows(tiles, wide: wide)
                let canAdd = editing && tiles.count < KernHomeLayout.mostTiles
                // The dashed "Add a tile" takes the free half of the last row, or a row of its own.
                let addInLastRow = canAdd && rows.last.map { $0.count == 1 && !wide.contains($0[0]) } == true
                VStack(spacing: Self.spacing) {
                    ForEach(Array(rows.enumerated()), id: \.element.first?.id) { rowIndex, row in
                        if row.count == 1, wide.contains(row[0]) {
                            tileCell(row[0], alarm: alarm, isWide: true)
                        } else {
                            HStack(spacing: Self.spacing) {
                                ForEach(row) { tile in tileCell(tile, alarm: alarm, isWide: false) }
                                if row.count == 1 {
                                    if addInLastRow && rowIndex == rows.count - 1 {
                                        Button { picking = true } label: { addTile(String(localized: "Add a tile")) }
                                            .buttonStyle(.kernPlain)
                                    } else {
                                        Color.clear.frame(maxWidth: .infinity).frame(height: metrics.tileHeight)
                                    }
                                }
                            }
                        }
                    }
                    if canAdd && !addInLastRow {
                        HStack(spacing: Self.spacing) {
                            Button { picking = true } label: { addTile(String(localized: "Add a tile")) }
                                .buttonStyle(.kernPlain)
                            Color.clear.frame(maxWidth: .infinity).frame(height: metrics.tileHeight)
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $picking) {
            let alarm = self.alarm
            KernHomeTilePicker(raw: $tilesRaw,
                               readings: Dictionary(uniqueKeysWithValues: KernHomeTile.allCases.map { ($0, reading($0, alarm: alarm)) }))
        }
    }

    @ViewBuilder
    private func tileCell(_ tile: KernHomeTile, alarm: Date?, isWide: Bool) -> some View {
        let reading = reading(tile, alarm: alarm)
        let index = tiles.firstIndex(of: tile) ?? 0
        if editing {
            editableTile(tile, reading: reading, at: index, isWide: isWide)
        } else if let topic = tile.topic {
            Button { if KernSwipe.tapAllowed { open(topic) } } label: { view(tile, reading: reading, isWide: isWide) }
                .buttonStyle(.kernPlain)
        } else {
            view(tile, reading: reading, isWide: isWide)
        }
    }

    @ViewBuilder
    private func view(_ tile: KernHomeTile, reading: Reading, isWide: Bool, roomForControls: Bool = false) -> some View {
        if isWide {
            KernHomeWideTileView(tile: tile, reading: reading, day: day, roomForControls: roomForControls)
        } else {
            KernHomeTileView(tile: tile, reading: reading, roomForControls: roomForControls)
        }
    }

    private var alarm: Date? {
        day.isToday ? KernNightAlarmHero.nextFire(model: model, behavior: behavior, now: day.now) : nil
    }

    private func reading(_ tile: KernHomeTile, alarm: Date?) -> Reading {
        Self.reading(tile, day: day, battery: live.kernBatteryLevel, charging: live.charging == true, alarm: alarm, stepGoal: stepGoal,
                     need: need, weight: weight)
    }

    private func addTile(_ title: String) -> some View {
        Label(title, systemImage: "plus")
            .font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.dim)
            .frame(maxWidth: .infinity).frame(height: metrics.tileHeight)
            .background(RoundedRectangle(cornerRadius: KernRadius.small, style: .continuous)
                .strokeBorder(Statement.dim.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
            .contentShape(Rectangle())
    }

    private func editableTile(_ tile: KernHomeTile, reading: Reading, at index: Int, isWide: Bool) -> some View {
        view(tile, reading: reading, isWide: isWide, roomForControls: true)
            .overlay(alignment: .topTrailing) {
                Button { setTiles(tiles.filter { $0 != tile }) } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .heavy)).foregroundStyle(Statement.text)
                        .frame(width: 22, height: 22).background(Circle().fill(Statement.heart))
                        .frame(width: 36, height: 36).contentShape(Rectangle())
                }
                .buttonStyle(.kernPlain)
                .offset(x: 9, y: -9)
                .accessibilityLabel("Remove the \(tile.title) tile")
            }
            .overlay(alignment: .bottomTrailing) {
                HStack(spacing: 0) {
                    arrow("chevron.left", "Move \(tile.title) earlier", on: index > 0) { move(index, by: -1) }
                    arrow("chevron.right", "Move \(tile.title) later", on: index < tiles.count - 1) { move(index, by: 1) }
                }
                .padding(4)
            }
    }

    private func arrow(_ symbol: String, _ label: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .bold))
                .foregroundStyle(on ? Statement.text : Statement.faint)
                .frame(width: 26, height: 26).background(Circle().fill(Statement.raised))
                .frame(width: 32, height: 32).contentShape(Rectangle())
        }
        .buttonStyle(.kernPlain)
        .disabled(!on)
        .accessibilityLabel(label)
    }

    private func move(_ index: Int, by step: Int) {
        var next = tiles
        next.swapAt(index, index + step)
        setTiles(next)
    }

    private func setTiles(_ next: [KernHomeTile]) {
        withAnimation(KernHomeEdit.motion) {
            tilesRaw = KernHomeLayout.raw(next)
            // A tile taken off forgets its size, so adding it again brings it back small.
            wideRaw = KernHomeLayout.raw(KernHomeTile.allCases.filter { wide.contains($0) && next.contains($0) })
        }
    }

    struct Reading: Equatable {
        var value: String
        var caption: String
        /// Green in range, amber outside it, none when there is no range to compare with.
        var band: VitalBands.Band? = nil
    }

    /// What a tile shows for `day`. Pure, so the editor's preview and Home draw the same thing.
    @MainActor
    static func reading(_ tile: KernHomeTile, day: StatementDay, battery: Double?, charging: Bool, alarm: Date?,
                        stepGoal: Int, need: KernSleepNeed.Breakdown? = nil, weight: KernHomeWeight? = nil) -> Reading {
        let when = day.isToday ? String(localized: "today") : String(localized: "that day")
        switch tile {
        case .steps:
            guard let steps = day.steps else { return Reading(value: "–", caption: String(localized: "No steps yet")) }
            return Reading(value: steps.formatted(), caption: stepGoal > 0 ? String(localized: "of \(stepGoal.formatted())") : when)
        case .calories:
            guard let total = day.total else { return Reading(value: "–", caption: String(localized: "No figures yet")) }
            let active = day.active.map { String(localized: "\(Statement.whole($0)) active") } ?? when
            return Reading(value: Statement.whole(total), caption: String(localized: "kcal · \(active)"))
        case .heartNow:
            guard let bpm = day.latestHr else { return Reading(value: "–", caption: String(localized: "No heart rate yet")) }
            return Reading(value: "\(bpm)", caption: day.isToday ? String(localized: "bpm, latest") : String(localized: "bpm, last that day"))
        case .hrv, .restingHr, .spo2, .breathing, .skinTemp:
            guard let key = tile.vitalKey, let vital = day.vitals.first(where: { $0.key == key }), let value = vital.value else {
                return Reading(value: "–", caption: String(localized: "Not measured"))
            }
            let band = vital.banding.band
            let word: String
            switch band {
            case .inRange: word = String(localized: "usual")
            case .outOfRange: word = String(localized: "unusual")
            case .noData: word = String(localized: "no range yet")
            }
            return Reading(value: vital.format(value), caption: "\(vital.unit) · \(word)", band: band == .noData ? nil : band)
        case .asleep:
            guard let night = day.night else { return Reading(value: "–", caption: String(localized: "No night yet")) }
            return Reading(value: Statement.duration(minutes: Double(night.stages.asleep)),
                           caption: day.isToday ? String(localized: "last night") : String(localized: "that night"))
        case .battery:
            guard let level = battery else { return Reading(value: "–", caption: String(localized: "Not read yet")) }
            return Reading(value: "\(Int(level.rounded())) %", caption: charging ? String(localized: "charging") : String(localized: "left on the strap"))
        case .nextAlarm:
            guard day.isToday else { return Reading(value: "–", caption: String(localized: "Shown on today")) }
            guard let alarm else { return Reading(value: String(localized: "Off"), caption: String(localized: "no alarm set")) }
            return Reading(value: Statement.clock(alarm), caption: NextStrapAlarm.shortLabel(for: alarm, now: day.now))
        case .exercise:
            guard let rings = day.rings else { return Reading(value: "–", caption: String(localized: "No heart rate yet")) }
            return Reading(value: String(localized: "\(rings.exerciseMinutes) min"),
                           caption: String(localized: "of \(rings.goals.exerciseMinutes) \(when)"))
        case .stand:
            guard let rings = day.rings else { return Reading(value: "–", caption: String(localized: "No steps yet")) }
            return Reading(value: String(localized: "\(rings.standHours) h"),
                           caption: String(localized: "of \(rings.goals.standHours) hours"))
        case .wakeUps:
            guard let night = day.night else { return Reading(value: "–", caption: String(localized: "No night yet")) }
            return Reading(value: "\(KernSleepScore.wakeUps(night))",
                           caption: day.isToday ? String(localized: "last night") : String(localized: "that night"))
        case .restingKcal:
            guard let resting = day.resting else { return Reading(value: "–", caption: String(localized: "No figures yet")) }
            return Reading(value: Statement.whole(resting), caption: String(localized: "kcal · burned at rest"))
        case .stepGoal:
            guard stepGoal > 0 else { return Reading(value: "–", caption: String(localized: "No step goal set")) }
            guard let steps = day.steps else { return Reading(value: "0 %", caption: String(localized: "of \(stepGoal.formatted()) steps")) }
            let percent = Int((Double(steps) / Double(stepGoal) * 100).rounded())
            return Reading(value: "\(percent) %", caption: "\(steps.formatted()) / \(stepGoal.formatted())")
        case .sleepDebt:
            guard day.isToday else { return Reading(value: "–", caption: String(localized: "Shown on today")) }
            guard let need else { return Reading(value: "–", caption: String(localized: "Not worked out yet")) }
            guard need.debtMin >= 1 else { return Reading(value: String(localized: "None"), caption: String(localized: "nothing to catch up")) }
            return Reading(value: Statement.duration(minutes: need.debtMin), caption: String(localized: "to catch up tonight"))
        case .weight:
            guard let weight else { return Reading(value: "–", caption: String(localized: "No weigh-in yet")) }
            let system = UnitSystem(rawValue: UserDefaults.standard.string(forKey: UnitPrefs.systemKey) ?? "") ?? .metric
            let caption: String
            if let change = weight.change30, abs(change) >= 0.05 {
                let text = UnitFormatter.massFromKilograms(abs(change), system: system)
                caption = change < 0 ? String(localized: "−\(text) in 30 days") : String(localized: "+\(text) in 30 days")
            } else {
                caption = weight.change30 == nil ? String(localized: "latest weigh-in") : String(localized: "steady for 30 days")
            }
            return Reading(value: UnitFormatter.massFromKilograms(weight.kg, system: system), caption: caption)
        }
    }
}

/// One tile: its name and dot, the figure, the caption. Always `KernHomeMetrics.tileHeight` tall.
struct KernHomeTileView: View {
    let tile: KernHomeTile
    let reading: KernHomeTiles.Reading
    /// Edit mode: keeps the band dot and the caption clear of the cross and arrows laid over the tile.
    var roomForControls = false
    @Environment(\.kernHomeCompact) private var compactMode

    var body: some View {
        let metrics = KernHomeMetrics(compact: compactMode)
        return VStack(alignment: .leading, spacing: compactMode ? 2 : 4) {
            HStack(spacing: 6) {
                Image(systemName: tile.symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(tile.tint)
                Text(tile.title).font(.kern(.caption, .semibold)).foregroundStyle(Statement.dim).lineLimit(1)
                Spacer(minLength: 4)
                if let band = reading.band, !roomForControls {
                    Circle().fill(band == .inRange ? Statement.good : KernSoft.amber).frame(width: 7, height: 7)
                }
            }
            Spacer(minLength: 0)
            Text(reading.value).font(.kern(size: 22, .semibold)).tracking(-0.4).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
            Text(reading.caption).font(.kern(.caption2)).foregroundStyle(Statement.dim).lineLimit(1).minimumScaleFactor(0.8)
                .padding(.trailing, roomForControls ? 62 : 0)
        }
        .padding(.horizontal, 12).padding(.vertical, metrics.tilePadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: metrics.tileHeight)
        .contentShape(Rectangle())
        .kernPane(cornerRadius: KernRadius.small)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(tile.title), \(reading.value), \(reading.caption)")
    }
}

// MARK: - Wide tiles

/// A tile across both columns: its name and figure on one line, a small chart of the day under them (steps or
/// active calories by hour, or the pulse), then the caption. Always `KernHomeMetrics.wideHeight` tall.
struct KernHomeWideTileView: View {
    let tile: KernHomeTile
    let reading: KernHomeTiles.Reading
    let day: StatementDay
    var roomForControls = false
    @Environment(\.kernHomeCompact) private var compactMode

    var body: some View {
        let metrics = KernHomeMetrics(compact: compactMode)
        return VStack(alignment: .leading, spacing: compactMode ? 4 : 6) {
            HStack(spacing: 6) {
                Image(systemName: tile.symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(tile.tint)
                Text(tile.title).font(.kern(.caption, .semibold)).foregroundStyle(Statement.dim).lineLimit(1)
                Spacer(minLength: 8)
                Text(reading.value).font(.kern(size: 18, .semibold)).tracking(-0.3).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .padding(.trailing, roomForControls ? 22 : 0)
            }
            chart.frame(maxWidth: .infinity, maxHeight: .infinity)
            Text(caption).font(.kern(.caption2)).foregroundStyle(Statement.dim).lineLimit(1).minimumScaleFactor(0.8)
                .padding(.trailing, roomForControls ? 62 : 0)
        }
        .padding(.horizontal, 12).padding(.vertical, metrics.tilePadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: metrics.wideHeight)
        .contentShape(Rectangle())
        .kernPane(cornerRadius: KernRadius.small)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(tile.title), \(reading.value), \(caption)")
    }

    @ViewBuilder
    private var chart: some View {
        switch tile {
        case .heartNow:
            KernPulseCurve(buckets: day.hr, dayStart: day.dayStart, drawn: 1, color: Statement.heart)
        case .calories:
            KernHourBars(values: day.hourly, through: through, colors: [Statement.energy.opacity(0.55), Statement.energy])
        default:
            KernHourBars(values: day.stepsHourly.map(Double.init), through: through, colors: [Statement.good.opacity(0.55), Statement.good])
        }
    }

    /// The last hour that has begun (`KernHourBars`, the Energy page's bars).
    private var through: Int { day.isToday ? Int(day.nowHour.rounded(.down)) : 23 }

    private var caption: String {
        if tile == .heartNow, let low = day.hrLow, let high = day.hrHigh {
            return day.isToday ? String(localized: "\(low)–\(high) bpm today") : String(localized: "\(low)–\(high) bpm that day")
        }
        return reading.caption
    }
}

// MARK: - Compact cards

/// The one-line version of Sleep and Heart: a figure with a word beside it, and a detail at the trailing edge.
/// Always `KernHomeCompact.height` tall, so the skeleton holds its place exactly.
struct KernHomeCompact: View {
    static let height: CGFloat = 60

    let symbol: String
    let tint: Color
    let value: String
    let word: String
    let detail: String?

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(tint)
            Text(value).font(.kern(size: 20, .semibold)).tracking(-0.3).monospacedDigit().lineLimit(1)
                .layoutPriority(2)
            Text(word).font(.kern(.footnote, .medium)).foregroundStyle(Statement.dim).lineLimit(1)
                .layoutPriority(1)
            Spacer(minLength: 6)
            if let detail {
                Text(detail).font(.kern(.caption)).foregroundStyle(Statement.dim).lineLimit(1).minimumScaleFactor(0.8)
            }
            Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Statement.faint)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: Self.height)
        .contentShape(Rectangle())
        .kernPane(cornerRadius: KernRadius.card)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([value, word, detail].compactMap { $0 }.joined(separator: ", "))
    }
}

// MARK: - Skeleton

/// Home while it loads, in the saved layout: the gauges, then a grey block per section, in order, at about the
/// height that section draws, so the page that fades in over it lands where the grey was. It fades in only after
/// a moment, so a quick load never shows it at all.
struct KernHomeSkeleton: View {
    let sections: [KernHomeSection]
    let tiles: [KernHomeTile]
    var wide: Set<KernHomeTile> = []
    var compact: Set<KernHomeSection> = []
    let isToday: Bool
    /// LOCAL PATCH (Kern 1.1.2): the gauges as Home draws them (item 7).
    var gaugesShown = true
    var gaugeCount = 3
    /// LOCAL PATCH (Kern 1.1.2): the weekly goals the Goals card will list (item 11).
    var goalCount = 0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.kernHomeCompact) private var compactMode
    @State private var shown = false

    private var metrics: KernHomeMetrics { KernHomeMetrics(compact: compactMode) }

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.gap) {
            if isToday { bar(width: 170, height: 14).padding(.horizontal, 4) }
            if gaugesShown {
                HStack(spacing: 0) {
                    ForEach(0..<gaugeCount, id: \.self) { _ in
                        KernRing(fraction: nil, colors: [Statement.raised], diameter: metrics.gaugeDiameter(count: gaugeCount),
                                 lineWidth: metrics.gaugeLine(count: gaugeCount)) { EmptyView() }
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, 6).padding(.top, metrics.gaugeTop)
                .padding(.bottom, metrics.gaugeBottom + KernHomeMetrics.gaugeLabels)
                .background(RoundedRectangle(cornerRadius: KernRadius.card, style: .continuous).fill(Statement.surface))
            }
            ForEach(sections) { section in part(section) }
        }
        .opacity(shown ? 1 : 0)
        .onAppear {
            if reduceMotion { shown = true } else { withAnimation(.easeIn(duration: 0.25).delay(0.3)) { shown = true } }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading")
    }

    @ViewBuilder
    private func part(_ section: KernHomeSection) -> some View {
        switch section {
        case .streaks:
            EmptyView()   // shown only on days a streak runs; no grey promise of one
        case .coach:
            if isToday { block(height: 92) }
        case .tiles:
            title
            let rows = KernHomeLayout.rows(tiles, wide: wide)
            if rows.isEmpty { block(height: metrics.tileHeight, radius: KernRadius.small) }   // the one "Add a tile"
            VStack(spacing: KernHomeTiles.spacing) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    if row.count == 1, wide.contains(row[0]) {
                        block(height: metrics.wideHeight, radius: KernRadius.small)
                    } else {
                        HStack(spacing: KernHomeTiles.spacing) {
                            block(height: metrics.tileHeight, radius: KernRadius.small)
                            if row.count == 2 {
                                block(height: metrics.tileHeight, radius: KernRadius.small)
                            } else {
                                Color.clear.frame(maxWidth: .infinity).frame(height: metrics.tileHeight)
                            }
                        }
                    }
                }
            }
        case .actions:
            title
            block(height: KernHomeActions.height)
        case .rings:
            title
            block(height: KernHomeRings.height)
        case .training:
            title
            block(height: isToday ? 196 : 110)
        case .stressEnergy:
            title
            block(height: 150)
            block(height: 76)
        case .vitals:
            title
            HStack(spacing: 8) {
                ForEach(0..<3, id: \.self) { _ in block(height: 84, radius: KernRadius.small) }
            }
            block(height: 40, radius: KernRadius.small)
        case .sleep:
            title
            block(height: compact.contains(.sleep) ? KernHomeCompact.height : (isToday ? 232 : 160))
        case .heart:
            title
            block(height: compact.contains(.heart) ? KernHomeCompact.height : 140)
        case .goals:
            if isToday {
                title
                block(height: KernHomeGoals.height(count: goalCount))
            }
        case .journal:
            EmptyView()   // shown only on days with answers; no grey promise of one
        case .weight:
            title
            block(height: KernHomeWeightCard.height)
        case .load:
            if isToday {
                title
                block(height: KernHomeLoadCard.height)
            }
        }
    }

    private var title: some View { bar(width: 110, height: 16).padding(.horizontal, 4).padding(.top, 10) }

    private func bar(width: CGFloat, height: CGFloat) -> some View {
        Capsule().fill(Statement.surface).frame(width: width, height: height)
    }

    private func block(height: CGFloat, radius: CGFloat = KernRadius.card) -> some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Statement.surface)
            .frame(maxWidth: .infinity).frame(height: height)
    }
}

// MARK: - Tile picker

/// Pick the tiles: every tile once, drawn as it would sit on Home with today's figure, tap to add or remove, at
/// most `KernHomeLayout.mostTiles`.
struct KernHomeTilePicker: View {
    @Binding var raw: String
    var readings: [KernHomeTile: KernHomeTiles.Reading] = [:]
    @Environment(\.dismiss) private var dismiss
    @AppStorage(KernHomeLayout.wideTilesKey) private var wideRaw = ""

    private var chosen: [KernHomeTile] { KernHomeLayout.tiles(raw) }
    private var full: Bool { chosen.count >= KernHomeLayout.mostTiles }

    var body: some View {
        NavigationStack {
            StatementScreen {
                StatementHeader(title: "Your tiles", subtitle: "\(chosen.count) of \(KernHomeLayout.mostTiles) on Home")
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 2), spacing: 10) {
                    ForEach(KernHomeTile.allCases) { tile in
                        let on = chosen.contains(tile)
                        Button { toggle(tile) } label: {
                            KernHomeTileView(tile: tile, reading: readings[tile] ?? KernHomeTiles.Reading(value: "–", caption: ""))
                                .overlay(RoundedRectangle(cornerRadius: KernRadius.small, style: .continuous)
                                    .strokeBorder(on ? Statement.good : Statement.dim.opacity(0.3),
                                                  style: StrokeStyle(lineWidth: on ? 2 : 1.2, dash: on ? [] : [5, 4])))
                                .overlay(alignment: .topTrailing) {
                                    Image(systemName: on ? "checkmark" : "plus").font(.system(size: 10, weight: .heavy))
                                        .foregroundStyle(Statement.surface)
                                        .frame(width: 22, height: 22)
                                        .background(Circle().fill(on ? Statement.good : Statement.dim))
                                        .offset(x: 7, y: -7)
                                }
                                .opacity(on ? 1 : (full ? 0.3 : 0.6))
                        }
                        .buttonStyle(.kernPlain)
                        .disabled(!on && full)
                        .accessibilityLabel(on ? "Remove \(tile.title)" : "Add \(tile.title)")
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(.top, 4)
                KernSettingsNote(text: full ? "Home holds eight tiles. Take one off to add another."
                                            : "Each tile shows a figure Kern already has, here with today's value. Nothing new is measured.")
                // LOCAL PATCH (Kern 1.1.2): Small or Wide for the chosen tiles that have a day to draw (item 5).
                let sizable = chosen.filter(\.canBeWide)
                if !sizable.isEmpty {
                    Text("Size").font(.kern(size: 19, .semibold)).tracking(-0.3).padding(.horizontal, 4).padding(.top, 12)
                        .accessibilityAddTraits(.isHeader)
                    VStack(spacing: 0) {
                        ForEach(Array(sizable.enumerated()), id: \.element.id) { index, tile in
                            if index > 0 { StatementRule() }
                            HStack(spacing: 10) {
                                Image(systemName: tile.symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(tile.tint)
                                    .frame(width: 20)
                                Text(tile.title).font(.kern(.subheadline, .medium))
                                Spacer(minLength: 8)
                                KernSegment(labels: [String(localized: "Small"), String(localized: "Wide")],
                                            selection: sizeBinding(tile))
                                    .fixedSize()
                                    .accessibilityLabel("\(tile.title) size")
                            }
                            .padding(.horizontal, 16).padding(.vertical, 8)
                        }
                    }
                    .kernPane(cornerRadius: KernRadius.card)
                    KernSettingsNote(text: "A wide tile goes across both columns with a small chart of the day.")
                }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.foregroundStyle(Statement.accent)
                }
            }
            .toolbarBackground(.hidden, for: .navigationBar)
        }
        .environment(\.colorScheme, .dark)
        .environment(\.statementEmbedded, false)
        .tint(Statement.accent)
        .presentationDragIndicator(.visible)
    }

    private func toggle(_ tile: KernHomeTile) {
        var next = chosen
        if let index = next.firstIndex(of: tile) { next.remove(at: index) } else if !full { next.append(tile) }
        withAnimation(.timingCurve(0.22, 1, 0.36, 1, duration: 0.2)) {
            raw = KernHomeLayout.raw(next)
            if !next.contains(tile) { setWide(tile, false) }
        }
    }

    private func sizeBinding(_ tile: KernHomeTile) -> Binding<Int> {
        Binding(get: { KernHomeLayout.wide(wideRaw).contains(tile) ? 1 : 0 },
                set: { value in withAnimation(KernHomeEdit.motion) { setWide(tile, value == 1) } })
    }

    private func setWide(_ tile: KernHomeTile, _ on: Bool) {
        var wide = KernHomeLayout.wide(wideRaw)
        if on { wide.insert(tile) } else { wide.remove(tile) }
        wideRaw = KernHomeLayout.raw(KernHomeTile.allCases.filter { wide.contains($0) })
    }
}

// MARK: - Weight tile (LOCAL PATCH, Kern 1.1.2)

/// The latest weight and how it moved over about 30 days, read for the weight tile only while it is on Home.
struct KernHomeWeight: Equatable {
    let kg: Double
    /// Kilograms gained (+) or lost (−) since the weigh-in nearest 30 days before the latest; nil without one
    /// at least three weeks older.
    let change30: Double?
    /// LOCAL PATCH (Kern 1.1.2): the weigh-ins of the 30 days up to the latest, oldest first (the Weight section).
    var recent: [Double] = []
    /// LOCAL PATCH (Kern 1.1.2): the day of the latest weigh-in.
    var date: Date? = nil

    static func load(repo: Repository) async -> KernHomeWeight? {
        let points = await repo.weightSeries(days: 120).sorted { $0.day < $1.day }
        guard let latest = points.last, let latestDate = WeightSeries.date(forDay: latest.day) else { return nil }
        let target = latestDate.addingTimeInterval(-30 * 86_400)
        let older = points.filter { point in
            guard let date = WeightSeries.date(forDay: point.day) else { return false }
            return date <= latestDate.addingTimeInterval(-21 * 86_400)
        }
        let base = older.min { a, b in
            abs((WeightSeries.date(forDay: a.day) ?? target).timeIntervalSince(target))
                < abs((WeightSeries.date(forDay: b.day) ?? target).timeIntervalSince(target))
        }
        let recent = points.filter { point in
            guard let date = WeightSeries.date(forDay: point.day) else { return false }
            return date >= latestDate.addingTimeInterval(-30 * 86_400)
        }.map(\.value)
        return KernHomeWeight(kg: latest.value, change30: base.map { latest.value - $0.value }, recent: recent,
                              date: latestDate)
    }
}

// MARK: - Quick actions

/// One button of Home's quick actions.
enum KernHomeAction: String, CaseIterable, Identifiable {
    case workout, breathe, weighIn, journal, alarm, pastWorkout, log

    var id: String { rawValue }

    var title: String {
        switch self {
        case .workout: return String(localized: "Workout")
        case .breathe: return String(localized: "Breathe")
        case .weighIn: return String(localized: "Weigh in")
        case .journal: return String(localized: "Journal")
        case .alarm: return String(localized: "Alarm")
        case .pastWorkout: return String(localized: "Past workout")
        case .log: return String(localized: "Log")
        }
    }

    /// The longer name, in the picker.
    var detail: String {
        switch self {
        case .workout: return String(localized: "Start a workout")
        case .breathe: return String(localized: "A breathing session")
        case .weighIn: return String(localized: "Log your weight")
        case .journal: return String(localized: "Answer today's journal")
        case .alarm: return String(localized: "Set the strap alarm")
        case .pastWorkout: return String(localized: "Add a workout that already happened")
        case .log: return String(localized: "The Add sheet: workout, weight or journal")
        }
    }

    var symbol: String {
        switch self {
        case .workout: return "play.fill"
        case .breathe: return "wind"
        case .weighIn: return "scalemass.fill"
        case .journal: return "square.and.pencil"
        case .alarm: return "alarm.fill"
        case .pastWorkout: return "clock.arrow.circlepath"
        case .log: return "plus"
        }
    }

    var tint: Color {
        switch self {
        case .workout, .pastWorkout: return Statement.energy
        case .breathe: return Statement.vitals
        case .weighIn: return Statement.good
        case .journal, .alarm: return Statement.sleep
        case .log: return Statement.accent
        }
    }
}

private struct KernHomeActionKey: EnvironmentKey {
    static let defaultValue: ((KernHomeAction) -> Void)? = nil
}

extension EnvironmentValues {
    /// Runs a quick action; set by the tab shell, which owns the sheets they open.
    var kernHomeAction: ((KernHomeAction) -> Void)? {
        get { self[KernHomeActionKey.self] }
        set { self[KernHomeActionKey.self] = newValue }
    }
}

/// Home's row of quick actions. In edit mode a tap opens the picker instead.
struct KernHomeActions: View {
    var editing = false

    @AppStorage(KernHomeLayout.actionsKey) private var actionsRaw = KernHomeLayout.usualActionsRaw
    @Environment(\.kernHomeAction) private var run
    @Environment(\.kernPush) private var push
    @State private var picking = false
    @State private var alarm = false

    static let height: CGFloat = 96

    private var actions: [KernHomeAction] { KernHomeLayout.actions(actionsRaw) }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 4) {
                if actions.isEmpty {
                    Text("No buttons yet").font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                        .frame(maxWidth: .infinity)
                }
                ForEach(actions) { action in
                    Button { tap(action) } label: { button(action) }
                        .buttonStyle(.kernPlain)
                        .accessibilityLabel(action.detail)
                }
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity)
            .frame(height: Self.height)
            .kernPane()
            if editing {
                Button { picking = true } label: {
                    Label("Choose buttons", systemImage: "slider.horizontal.3")
                        .font(.kern(.footnote, .semibold)).foregroundStyle(Statement.accent)
                        .padding(.horizontal, 14).frame(minHeight: 34)
                        .background(Capsule().fill(Statement.accent.opacity(0.14)))
                }
                .buttonStyle(.kernPlain)
            }
        }
        .sheet(isPresented: $picking) { KernHomeActionPicker(raw: $actionsRaw) }
        .sheet(isPresented: $alarm) { HealthAlarmEditor() }
    }

    private func button(_ action: KernHomeAction) -> some View {
        VStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 15, style: .continuous).fill(action.tint.opacity(0.18))
                .frame(width: 48, height: 48)
                .overlay(Image(systemName: action.symbol).font(.system(size: 18, weight: .semibold)).foregroundStyle(action.tint))
            Text(action.title).font(.kern(.caption2, .semibold)).foregroundStyle(Statement.body)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }

    private func tap(_ action: KernHomeAction) {
        guard KernSwipe.tapAllowed else { return }
        if editing { picking = true; return }
        if action == .alarm {
            if let push { push(KernSettingsRoute.alarm) } else { alarm = true }
        } else {
            run?(action)
        }
    }
}

/// Pick the quick actions: tap to add or take off, at most `KernHomeLayout.mostActions`, in the order picked.
struct KernHomeActionPicker: View {
    @Binding var raw: String
    @Environment(\.dismiss) private var dismiss

    private var chosen: [KernHomeAction] { KernHomeLayout.actions(raw) }
    private var full: Bool { chosen.count >= KernHomeLayout.mostActions }

    var body: some View {
        NavigationStack {
            StatementScreen {
                StatementHeader(title: "Quick actions", subtitle: "\(chosen.count) of \(KernHomeLayout.mostActions) on Home")
                StatementCard {
                    ForEach(Array(KernHomeAction.allCases.enumerated()), id: \.element.id) { index, action in
                        if index > 0 { StatementRule() }
                        let on = chosen.contains(action)
                        Button { toggle(action) } label: {
                            HStack(spacing: 12) {
                                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(action.tint.opacity(0.18))
                                    .frame(width: 34, height: 34)
                                    .overlay(Image(systemName: action.symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(action.tint))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(action.title).font(.kern(.body)).foregroundStyle(Statement.text)
                                    Text(action.detail).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                                }
                                Spacer(minLength: 8)
                                Image(systemName: on ? "checkmark.circle.fill" : "plus.circle")
                                    .font(.kern(.title3)).foregroundStyle(on ? Statement.good : Statement.dim)
                            }
                            .padding(.vertical, 8)
                            .opacity(!on && full ? 0.4 : 1)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.kernPlain)
                        .disabled(!on && full)
                        .accessibilityLabel(on ? "Remove \(action.title)" : "Add \(action.title)")
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                KernSettingsNote(text: full ? "Home holds five buttons. Take one off to add another."
                                            : "The buttons show in the order you pick them.")
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.foregroundStyle(Statement.accent)
                }
            }
            .toolbarBackground(.hidden, for: .navigationBar)
        }
        .environment(\.colorScheme, .dark)
        .environment(\.statementEmbedded, false)
        .tint(Statement.accent)
        .presentationDragIndicator(.visible)
    }

    private func toggle(_ action: KernHomeAction) {
        var next = chosen
        if let index = next.firstIndex(of: action) { next.remove(at: index) } else if !full { next.append(action) }
        withAnimation(.timingCurve(0.22, 1, 0.36, 1, duration: 0.2)) { raw = KernHomeLayout.raw(next) }
    }
}

// MARK: - Rings

/// Move, Exercise and Stand side by side, from the rings the day already holds.
struct KernHomeRings: View {
    let rings: ActivityRings.Result?
    var drawn: CGFloat = 1

    static let height: CGFloat = 150

    var body: some View {
        HStack(spacing: 0) {
            ring(String(localized: "Move"), rings.map { $0.moveFraction }, rings.map { Statement.whole($0.moveKcal) },
                 rings.map { String(localized: "of \(Statement.whole($0.goals.moveKcal)) kcal") }, KernRingGoals.moveColor)
            ring(String(localized: "Exercise"), rings.map { $0.exerciseFraction }, rings.map { "\($0.exerciseMinutes)" },
                 rings.map { String(localized: "of \($0.goals.exerciseMinutes) min") }, KernRingGoals.exerciseColor)
            ring(String(localized: "Stand"), rings.map { $0.standFraction }, rings.map { "\($0.standHours)" },
                 rings.map { String(localized: "of \($0.goals.standHours) h") }, KernRingGoals.standColor)
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity)
        .frame(height: Self.height)
        .kernPane()
    }

    private func ring(_ label: String, _ fraction: Double?, _ value: String?, _ goal: String?, _ color: Color) -> some View {
        VStack(spacing: 6) {
            KernRing(fraction: fraction.map { min(1, max(0, $0)) * Double(drawn) }, colors: [color], diameter: 76, lineWidth: 8) {
                Text(value ?? "–").font(.kern(size: 17, .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
            }
            VStack(spacing: 0) {
                Text(label).font(.kern(.caption, .semibold)).foregroundStyle(Statement.text)
                Text(goal ?? String(localized: "no data yet")).font(.kern(.caption2)).foregroundStyle(Statement.dim)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label), \(value ?? "no data"), \(goal ?? "")")
    }
}
