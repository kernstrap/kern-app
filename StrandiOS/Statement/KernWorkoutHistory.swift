import SwiftUI
import Charts
import StrandAnalytics
import StrandCore
import StrandDesign
import StrandTraining
import WhoopStore

// LOCAL PATCH 208 (not upstream): every workout in one place.
//
// Before this the app had six workout lists (the Workouts page's 90 days, Energy's day card, Home, Me, the
// original Training page's "Recent" and the Strength page's "All sessions"), two detail pages (Kern's, which
// showed no sets, and the original `StrengthSessionDetailView`) and four ways to add a past workout. Here:
//
//  - `KernWorkoutHistoryView`: this week against last on top (strength volume, cardio minutes, all workouts),
//    links to the Strength, Cardio and Training load analyses, then ONE list, newest first and grouped by
//    week, of the strap's, detected, imported and hand-logged workouts together with the lifting sessions,
//    filtered All · Strength · Cardio.
//  - `KernWorkoutDetailPage`: one detail page. A workout with sets behind it (a session logged in Kern, Hevy
//    or an import) shows them, exercise by exercise with the best set, beside the strap's heart rate and
//    zones; any other workout opens Kern's own page (`KernWorkoutDetailView`) or a recording's summary.
//  - `KernAddPastWorkoutSheet`: "Add a past workout" asks first: strength with sets (the retrospective
//    session the original Training page started, `ActiveSessionController.startRetrospective`) or another
//    activity (`KernPastWorkoutSheet`, scored from the strap).
//
// A lifting session and the strap's workout row of the same time are one entry: the session is matched to
// the row the training-session fusion gave it (`ResolvedStrengthSession.canonicalRow`) or, failing that, to
// a strength row covering most of it (the same 0.8 overlap `StrengthHistoryReader` uses); other strength
// rows over the same span are the same session recorded twice and are left out.

// MARK: - One entry

struct KernHistoryItem: Identifiable {
    let row: WorkoutRow
    let recording: CompletedWorkoutRecording?
    /// The sets behind the workout, when there are any.
    let session: ResolvedStrengthSession?
    let templates: [String: HevyExerciseTemplate]
    /// A lifting session no workout row stands behind (an import before its envelope was built). Its row is
    /// made up for the list, so nothing offers to delete it.
    let rowless: Bool

    var id: String { session.map { "s|\($0.id)" } ?? "\(row.startTs)|\(row.sport)|\(row.source)" }
    @MainActor var isStrength: Bool { session != nil || ActiveSessionController.isStrengthSport(row.sport) }
    var minutes: Double { (row.durationS ?? Double(row.endTs - row.startTs)) / 60 }
    var summary: StrengthSessionSummary? {
        session.map { StrengthSession.summarize($0.workout, templates: templates) }
    }
}

@MainActor
enum KernWorkoutHistory {
    /// The workouts of the last `days` days with the lifting sessions merged in, newest first.
    static func load(repo: Repository, days: Int) async -> [KernHistoryItem] {
        let from = Calendar.current.date(byAdding: .day, value: -(days - 1), to: Date()) ?? Date()
        async let rows = KernDayWorkouts.load(repo: repo, from: from, days: days)
        async let history = repo.resolvedStrengthHistory(days: days + 1)
        let fromTs = Int(Calendar.current.startOfDay(for: from).timeIntervalSince1970)
        let resolved = await history
        return merge(rows: await rows, sessions: resolved.sessions.filter { $0.startTs >= fromTs },
                     templates: resolved.templates)
    }

    /// The pure part of `load`: each session onto its row, duplicates out, sessions without a row kept.
    static func merge(rows: [KernDayWorkout], sessions: [ResolvedStrengthSession],
                      templates: [String: HevyExerciseTemplate]) -> [KernHistoryItem] {
        var sessionAt: [Int: ResolvedStrengthSession] = [:]
        var dropped = Set<Int>()
        var orphans: [ResolvedStrengthSession] = []
        for session in sessions {
            let free = rows.indices.filter { sessionAt[$0] == nil && !dropped.contains($0) }
            var index = session.canonicalRow.flatMap { canonical in free.first { same(rows[$0].row, canonical) } }
            if index == nil {
                index = free.filter { mayHoldSets(rows[$0].row) && overlap(session, rows[$0].row) > 0.8 }
                    .max { overlap(session, rows[$0].row) < overlap(session, rows[$1].row) }
            }
            guard let index else { orphans.append(session); continue }
            sessionAt[index] = session
            for other in free where other != index && ActiveSessionController.isStrengthSport(rows[other].row.sport)
                && overlap(session, rows[other].row) > 0.8 {
                dropped.insert(other)
            }
        }
        var out: [KernHistoryItem] = rows.indices.filter { !dropped.contains($0) }.map { index in
            KernHistoryItem(row: rows[index].row, recording: rows[index].recording, session: sessionAt[index],
                            templates: templates, rowless: false)
        }
        for session in orphans {
            let row = WorkoutRow(startTs: session.startTs, endTs: max(session.endTs, session.startTs + 60),
                                 sport: "Strength Training", source: "lifting",
                                 durationS: session.durationS > 0 ? session.durationS : nil, energyKcal: nil,
                                 avgHr: nil, maxHr: nil, strain: nil, distanceM: nil, zonesJSON: nil, notes: nil,
                                 steps: nil)
            out.append(KernHistoryItem(row: row, recording: nil, session: session, templates: templates, rowless: true))
        }
        return out.sorted { $0.row.startTs > $1.row.startTs }
    }

    /// The lifting session behind one workout row, for a detail page opened from a list that has no sessions.
    static func session(for row: WorkoutRow, repo: Repository)
        async -> (session: ResolvedStrengthSession, templates: [String: HevyExerciseTemplate])? {
        let age = max(0, Int(Date().timeIntervalSince1970) - row.startTs) / 86_400
        let history = await repo.resolvedStrengthHistory(days: age + 2)
        let match = history.sessions.first { $0.canonicalRow.map { same($0, row) } ?? false }
            ?? history.sessions.filter { overlap($0, row) > 0.8 }.max { overlap($0, row) < overlap($1, row) }
        return match.map { ($0, history.templates) }
    }

    /// A row that can stand for a lifting session: a strength sport, or a session logged in Kern or imported.
    static func mayHoldSets(_ row: WorkoutRow) -> Bool {
        if ActiveSessionController.isStrengthSport(row.sport) || row.source.hasPrefix("native-training") { return true }
        switch WorkoutSource.classify(row.source) {
        case .hevy, .lifting: return true
        default: return false
        }
    }

    static func same(_ a: WorkoutRow, _ b: WorkoutRow) -> Bool {
        a.startTs == b.startTs && a.sport == b.sport && a.source == b.source
    }

    /// The share of the shorter of the two spans that they have in common.
    static func overlap(_ session: ResolvedStrengthSession, _ row: WorkoutRow) -> Double {
        let end = max(session.endTs, session.startTs + 60)
        let shared = max(0, min(end, row.endTs) - max(session.startTs, row.startTs))
        let shorter = max(1, min(end - session.startTs, row.endTs - row.startTs))
        return Double(shared) / Double(shorter)
    }
}

// MARK: - This week against last

struct KernHistoryWeek: Equatable {
    var strengthKg = 0.0
    var strengthSets = 0
    var strengthSessions = 0
    var cardioMinutes = 0.0
    var cardioSessions = 0
    var workouts = 0
    var minutes = 0.0

    @MainActor static func of(_ items: [KernHistoryItem], from: Date, to: Date) -> Self {
        var week = Self()
        let lo = Int(from.timeIntervalSince1970), hi = Int(to.timeIntervalSince1970)
        for item in items where item.row.startTs >= lo && item.row.startTs < hi {
            week.workouts += 1
            week.minutes += item.minutes
            if item.isStrength {
                week.strengthSessions += 1
                if let summary = item.summary {
                    week.strengthKg += summary.volumeLoadKg
                    week.strengthSets += summary.workingSetCount
                }
            } else {
                week.cardioSessions += 1
                week.cardioMinutes += item.minutes
            }
        }
        return week
    }
}

// MARK: - The page

struct KernWorkoutHistoryView: View {
    @EnvironmentObject private var repo: Repository
    // LOCAL PATCH 267: not the whole app model, which publishes several times a second (`KernWorkoutWatch`).
    @ObservedObject private var model = KernWorkoutWatch.shared
    @EnvironmentObject private var session: ActiveSessionController
    @Environment(\.statementEmbedded) private var embedded
    @AppStorage(TrainingPreferences.weightUnitKey) private var weightUnitRaw = TrainingWeightUnit.kilograms.rawValue

    @State private var items: [KernHistoryItem] = []
    @State private var loaded = false
    @State private var days = 120
    /// LOCAL PATCH 267: the data the list was last read for.
    @MainActor private static var readFor: String?
    @State private var filter = 0
    @State private var open: KernHistoryItem?
    @State private var showAdd = false
    @State private var debugDone = false

    private static var calendar: Calendar { TrainingPreferences.weekCalendar }
    private var unit: TrainingWeightUnit { TrainingWeightUnit(rawValue: weightUnitRaw) ?? .kilograms }

    private var shown: [KernHistoryItem] {
        switch filter {
        case 1: return items.filter(\.isStrength)
        case 2: return items.filter { !$0.isStrength }
        default: return items
        }
    }

    private var thisWeekStart: Date {
        Self.calendar.dateInterval(of: .weekOfYear, for: Date())?.start ?? Calendar.current.startOfDay(for: Date())
    }

    private var weeks: [(start: Date, items: [KernHistoryItem])] {
        var out: [(start: Date, items: [KernHistoryItem])] = []
        for item in shown {
            let date = Date(timeIntervalSince1970: TimeInterval(item.row.startTs))
            let start = Self.calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? date
            if out.last?.start == start { out[out.count - 1].items.append(item) } else { out.append((start, [item])) }
        }
        return out
    }

    var body: some View {
        StatementScreen {
            StatementHeader(title: "History", subtitle: loaded ? "\(items.count) workouts in \(days) days" : "") {
                Button { showAdd = true } label: {
                    Label("Add", systemImage: "plus")
                        .font(.kern(.footnote, .semibold)).padding(.horizontal, 14).frame(height: 34)
                        .background(Color.white.opacity(0.08), in: Capsule())
                }
                .buttonStyle(.kernPlain)
                .accessibilityLabel("Add a past workout")
            }
            // LOCAL PATCH 262: the week's card keeps its room while the workouts load, so nothing under it jumps when
            // it fills in.
            if loaded { weekCard } else { StatementCard { Color.clear.frame(height: 104) } }
            KernMoreList {
                // LOCAL PATCH 212: the analyses as Kern pages, not the original screens.
                KernPageLink("history-strength") { KernStrengthPage() } label: {
                    KernMoreRow(icon: "dumbbell.fill", color: Statement.energy, title: "Strength",
                                detail: "Records, progress, muscles and balance")
                }
                KernPageLink("history-cardio") { KernCardioPage() } label: {
                    KernMoreRow(icon: "figure.run", color: Statement.heart, title: "Cardio",
                                detail: "Pace, distance, zones and cardio load")
                }
                KernPageLink("history-load") { KernTrainingLoadPage() } label: {
                    KernMoreRow(icon: "gauge.with.dots.needle.67percent", color: Statement.vitals, title: "Training load",
                                detail: "Strength and cardio against your own usual")
                }
                Button { showAdd = true } label: {
                    KernMoreRow(icon: "clock.arrow.circlepath", color: Statement.energy, title: "Add a past workout",
                                detail: "Sets you lifted, or any activity the strap saw")
                }
            }
            .buttonStyle(.kernPlain)
            KernSegment(labels: ["All", "Strength", "Cardio"], selection: $filter, fill: true)
            if !loaded {
                HealthSkeleton()
            } else if shown.isEmpty {
                StatementCard {
                    Text(items.isEmpty ? "No workouts yet" : "None in these \(days) days").font(.kern(.body))
                    Text("A workout you start, one you add afterwards, a lifting session or one Kern finds in what the strap recorded shows up here.")
                        .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.top, 2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                ForEach(weeks, id: \.start) { week in
                    StatementSectionLabel(text: weekTitle(week.start))
                    StatementCard {
                        ForEach(Array(week.items.enumerated()), id: \.element.id) { index, item in
                            if index > 0 { StatementRule() }
                            Button { open = item } label: { KernHistoryRow(item: item, unit: unit) }
                                .buttonStyle(.kernPlain)
                        }
                    }
                }
            }
            if loaded {
                Button { days += 180; Task { await load() } } label: {
                    Text("Show earlier workouts")
                }
                .buttonStyle(KernButtonStyle(kind: .secondary, tint: Statement.energy))
                .padding(.top, 4)
            }
        }
        .modifier(KernHistoryTitle(embedded: embedded))
        .refreshable { await repo.refresh(); await load() }
        .task(id: "\(repo.refreshSeq)|\(repo.workoutsRevision)|\(model.lastStart)|\(session.routinesRevision)|\(session.hasLiveSession)") {
            #if DEBUG
            await KernTrainingDemo.seedIfRequested(repo: repo)
            await KernTrainingDemo.seedLastWeekIfRequested(repo: repo)
            #endif
            // LOCAL PATCH 267: read once per change of data, not on every visit to the tab.
            let key = "\(repo.refreshSeq)|\(repo.workoutsRevision)|\(model.lastStart)|\(session.routinesRevision)|\(session.hasLiveSession)|\(days)"
            if Self.readFor == key, loaded { return }
            await load()
            if !Task.isCancelled { Self.readFor = key }
        }
        .onAppear { model.bind() }
        .sheet(item: $open) { item in
            KernWorkoutDetailSheet(item: item) { open = nil; Task { await load() } }
        }
        .sheet(isPresented: $showAdd) { KernAddPastWorkoutSheet(day: Date()) { Task { await load() } } }
    }

    // MARK: This week against last

    private var weekCard: some View {
        let now = thisWeekStart
        let last = Self.calendar.date(byAdding: .day, value: -7, to: now) ?? now
        let next = Self.calendar.date(byAdding: .day, value: 7, to: now) ?? now
        let a = KernHistoryWeek.of(items, from: now, to: next)
        let b = KernHistoryWeek.of(items, from: last, to: now)
        // The arrow compares like with like: this week so far against last week up to the same moment, so a
        // Monday morning does not read as a week down on a whole one.
        let sameTime = KernHistoryWeek.of(items, from: last, to: Date().addingTimeInterval(-7 * 86_400))
        let kg = a.strengthKg > 0 || b.strengthKg > 0
        return StatementCard {
            KernEyebrow(text: "This week against last", icon: "calendar", tint: Statement.energy)
            Text(TrainingPreferences.weekStart == .sunday ? "Sunday to Saturday, workouts only." : "Monday to Sunday, workouts only.")
                .font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 6).padding(.bottom, 4)
            compare(label: "Strength", dot: Statement.energy,
                    now: kg ? weight(a.strengthKg) : "\(a.strengthSessions)",
                    then: kg ? weight(b.strengthKg) : "\(b.strengthSessions)",
                    detail: kg ? "\(a.strengthSets) sets, \(b.strengthSets) last week" : "sessions",
                    up: change(kg ? a.strengthKg : Double(a.strengthSessions),
                               kg ? sameTime.strengthKg : Double(sameTime.strengthSessions)))
            StatementRule()
            compare(label: "Cardio", dot: Statement.heart,
                    now: Statement.duration(minutes: a.cardioMinutes), then: Statement.duration(minutes: b.cardioMinutes),
                    detail: "\(a.cardioSessions) sessions, \(b.cardioSessions) last week",
                    up: change(a.cardioMinutes, sameTime.cardioMinutes))
            StatementRule()
            compare(label: "All workouts", dot: Statement.vitals,
                    now: Statement.duration(minutes: a.minutes), then: Statement.duration(minutes: b.minutes),
                    detail: "\(a.workouts) workouts, \(b.workouts) last week",
                    up: change(a.minutes, sameTime.minutes))
        }
    }

    private func compare(label: String, dot: Color, now: String, then: String, detail: String, up: Int?) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Circle().fill(dot).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(.kern(.subheadline))
                Text(detail).font(.kern(.caption)).foregroundStyle(Statement.dim).lineLimit(1)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 1) {
                HStack(spacing: 4) {
                    if let up {
                        Image(systemName: up > 0 ? "arrow.up" : up < 0 ? "arrow.down" : "equal")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(up == 0 ? Statement.dim : up > 0 ? Statement.good : Statement.energy)
                            .accessibilityHidden(true)
                    }
                    Text(now).font(.kern(.subheadline, .semibold)).monospacedDigit()
                }
                Text("last week \(then)").font(.kern(.caption)).foregroundStyle(Statement.dim).monospacedDigit()
            }
        }
        .padding(.vertical, 9)
        .accessibilityElement(children: .combine)
    }

    /// Up, down or level against last week by the same time, a tenth either way counted as level; nil when
    /// neither has anything yet.
    private func change(_ now: Double, _ then: Double) -> Int? {
        guard then > 0 else { return now > 0 ? 1 : nil }
        let ratio = now / then
        return ratio > 1.1 ? 1 : ratio < 0.9 ? -1 : 0
    }

    private func weight(_ kg: Double) -> String {
        let value = TrainingPreferences.displayWeight(kg, unit: unit)
        return "\(Int(value.rounded()).formatted(.number)) \(unit.symbol)"
    }

    private func weekTitle(_ start: Date) -> String {
        if start == thisWeekStart { return "This week" }
        if let last = Self.calendar.date(byAdding: .day, value: -7, to: thisWeekStart), start == last { return "Last week" }
        let end = Self.calendar.date(byAdding: .day, value: 6, to: start) ?? start
        let year = Calendar.current.component(.year, from: start) != Calendar.current.component(.year, from: Date())
        let format: Date.FormatStyle = year ? .dateTime.day().month(.abbreviated).year() : .dateTime.day().month(.abbreviated)
        return "\(start.formatted(.dateTime.day().month(.abbreviated))) – \(end.formatted(format))"
    }

    private func load() async {
        let found = await KernWorkoutHistory.load(repo: repo, days: days)
        guard !Task.isCancelled else { return }
        items = found
        loaded = true
        #if DEBUG
        debugOpen(found)
        #endif
    }

    #if DEBUG
    /// Debug builds, for simulator shots: `-kernHistoryFilter 1` starts on Strength, `-kernHistoryOpen strength`
    /// (or `other`) opens the first such workout, `-kernHistoryAdd YES` opens "Add a past workout".
    private func debugOpen(_ items: [KernHistoryItem]) {
        let defaults = UserDefaults.standard
        guard !debugDone else { return }
        debugDone = true
        filter = defaults.integer(forKey: "kernHistoryFilter")
        let pick: KernHistoryItem?
        switch defaults.string(forKey: "kernHistoryOpen") {
        case "strength": pick = items.first { $0.session != nil }
        case "other": pick = items.first { !$0.isStrength }
        default: pick = nil
        }
        let add = defaults.bool(forKey: "kernHistoryAdd")
        Task {
            // After the page's own cover has finished coming up, or the sheet is refused.
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if let pick { open = pick }
            if add { showAdd = true }
        }
    }
    #endif
}

/// The page's own title only when it is a page; inside the Workouts page's tab, that page keeps its own.
private struct KernHistoryTitle: ViewModifier {
    let embedded: Bool
    func body(content: Content) -> some View {
        if embedded { content } else { content.kernPage("History") }
    }
}

/// One entry of the list: a lifting session by its name with its sets, any other workout as everywhere else.
struct KernHistoryRow: View {
    let item: KernHistoryItem
    let unit: TrainingWeightUnit

    var body: some View {
        // LOCAL PATCH 264: one row for every workout (`KernWorkoutListRow`); a lifting session keeps its own name
        // and says its sets.
        if let session = item.session {
            KernWorkoutListRow(item: KernDayWorkout(row: item.row, recording: item.recording), showsDay: true, datesDay: true,
                               title: session.workout.title.isEmpty ? nil : session.workout.title,
                               extra: "\(session.workingSetCount) sets")
        } else {
            KernWorkoutListRow(item: KernDayWorkout(row: item.row, recording: item.recording), showsDay: true, datesDay: true)
        }
    }

    private func weight(_ kg: Double) -> String {
        let value = TrainingPreferences.displayWeight(kg, unit: unit)
        return "\(Int(value.rounded()).formatted(.number)) \(unit.symbol)"
    }
}

// MARK: - The one detail page

/// What a tapped workout opens, whichever list it was tapped in: a recording's summary for a workout Kern
/// recorded with a route, otherwise `KernWorkoutDetailPage`.
struct KernWorkoutDetailSheet: View {
    let item: KernHistoryItem
    let onClose: () -> Void

    var body: some View {
        if let recording = item.recording, item.session == nil, !KernWorkoutHistory.mayHoldSets(item.row) {
            KernWorkoutSummaryView(completion: WorkoutCompletion(recording: recording, status: .saved),
                                   fromHistory: true, onDone: onClose)
        } else {
            NavigationStack { KernWorkoutDetailPage(item: item) }
        }
    }
}

/// One workout. With sets behind it: the overview, what was lifted, heart rate and zones. Without: Kern's own
/// workout page (`KernWorkoutDetailView`), or the summary of a recording.
struct KernWorkoutDetailPage: View {
    let item: KernHistoryItem

    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    // LOCAL PATCH (Kern 1.1.5): read, not watched. It publishes with every heartbeat and nothing here shows that (KernWatch).
    private var model: AppModel { KernWatched.model }
    @Environment(\.dismiss) private var dismiss
    @AppStorage(TrainingPreferences.weightUnitKey) private var weightUnitRaw = TrainingWeightUnit.kilograms.rawValue

    @State private var found: (session: ResolvedStrengthSession, templates: [String: HevyExerciseTemplate])?
    @State private var looked = false
    @State private var hr: [HRBucket] = []
    @State private var zones: [Double]?
    @State private var confirmDelete = false

    init(item: KernHistoryItem) {
        self.item = item
        if let session = item.session { _found = State(initialValue: (session, item.templates)) }
        _looked = State(initialValue: item.session != nil || !KernWorkoutHistory.mayHoldSets(item.row))
    }

    private var row: WorkoutRow { item.row }
    private var unit: TrainingWeightUnit { TrainingWeightUnit(rawValue: weightUnitRaw) ?? .kilograms }

    var body: some View {
        Group {
            if let found {
                strengthPage(StrengthDetail.breakdown(found.session.workout, templates: found.templates),
                             source: found.session.workout.source)
            } else if !looked {
                ScrollView { HealthSkeleton().padding(16) }
                    .background(Statement.ground.ignoresSafeArea())
            } else if let recording = item.recording {
                KernWorkoutSummaryView(completion: WorkoutCompletion(recording: recording, status: .saved),
                                       fromHistory: true) { dismiss() }
            } else {
                KernWorkoutDetailView(row: row)
            }
        }
        .task {
            guard !looked else { return }
            found = await KernWorkoutHistory.session(for: row, repo: repo)
            looked = true
        }
    }

    // MARK: With sets

    private func strengthPage(_ breakdown: StrengthSessionBreakdown, source: StrengthDataSource) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                KernWorkoutOverview(row: row, title: breakdown.title.isEmpty ? KernWorkoutTitle.title(row: row, gps: false) : breakdown.title,
                                    sourceName: sourceName(source), avgHr: avgHr, maxHr: maxHr)
                KernTileRow {
                    KernTile(label: "Working sets", icon: "dumbbell", tint: Statement.energy,
                             value: "\(breakdown.summary.workingSetCount)", unit: "",
                             note: "\(breakdown.summary.totalReps) reps · \(breakdown.exercises.count) exercises")
                    KernTile(label: "Volume", icon: "scalemass", tint: Statement.energy,
                             value: breakdown.summary.volumeLoadKg > 0 ? whole(breakdown.summary.volumeLoadKg) : "–",
                             unit: breakdown.summary.volumeLoadKg > 0 ? unit.symbol : "",
                             note: breakdown.summary.heaviestSetKg.map { "Heaviest set \(weight($0))" } ?? "Weight × reps")
                }
                StatementSectionLabel(text: "What you did")
                ForEach(Array(breakdown.groups.enumerated()), id: \.offset) { _, group in
                    StatementCard {
                        if group.count > 1 {
                            KernEyebrow(text: "Superset", icon: "arrow.triangle.2.circlepath", tint: Statement.energy)
                                .padding(.bottom, 8)
                        }
                        ForEach(Array(group.enumerated()), id: \.offset) { index, block in
                            if index > 0 { StatementRule().padding(.vertical, 10) }
                            exercise(block)
                        }
                    }
                }
                if let notes = breakdown.notes, !notes.isEmpty {
                    StatementCard {
                        KernEyebrow(text: "Notes").padding(.bottom, 6)
                        Text(notes).font(.kern(.subheadline)).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if hr.count > 1 { heartCard }
                if let zones, zones.reduce(0, +) > 0 { zonesCard(zones) }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 30)
            .foregroundStyle(Statement.text)
        }
        .background(Statement.ground.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            if deletable {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Button(role: .destructive) { confirmDelete = true } label: { Label("Delete", systemImage: "trash") }
                    } label: { Image(systemName: "ellipsis.circle") }
                    .accessibilityLabel("More")
                }
            }
        }
        .alert("Delete this workout?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) {
                Task {
                    await repo.deleteWorkout(row)
                    dismiss()   // LOCAL PATCH 224: close at once; the list reloads on `workoutsRevision`
                    await model.intelligence.analyzeRecent(allowDayReuse: false)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Its sets go with it. The heart rate stays in your day.") }
        .task { await loadHeart() }
    }

    /// A session logged in Kern, or one added by hand. Imports stay as their app has them.
    private var deletable: Bool {
        !item.rowless && (row.source.hasPrefix("native-training") || WorkoutSource.classify(row.source).isWearerLogged)
    }

    private func exercise(_ block: StrengthExerciseBlock) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(block.title).font(.kern(.body, .semibold)).fixedSize(horizontal: false, vertical: true)
                    if let muscle = block.primaryMuscle {
                        Text(StrengthView.groupLabel(muscle)).font(.kern(.caption)).foregroundStyle(Statement.dim)
                    }
                }
                Spacer(minLength: 8)
                if let best = best(block) {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(best.value).font(.kern(.subheadline, .semibold)).monospacedDigit()
                        Text(best.label).font(.kern(.caption)).foregroundStyle(Statement.dim)
                    }
                }
            }
            VStack(spacing: 2) {
                ForEach(block.sets, id: \.index) { line in setRow(line, in: block) }
            }
        }
    }

    /// The best set: the heaviest, with its estimated one-rep max when there is one.
    private func best(_ block: StrengthExerciseBlock) -> (value: String, label: String)? {
        if let top = block.topSetKg {
            let reps = block.sets.filter { $0.isWorking && $0.weightKg == top }.compactMap(\.reps).max()
            let label = block.bestE1RMKg.map { "best · ≈\(Int(TrainingPreferences.displayWeight($0, unit: unit).rounded())) 1RM" } ?? "best set"
            return ("\(signed(top, block.kind))\(reps.map { " × \($0)" } ?? "")", label)
        }
        return block.workingSetCount > 0 ? ("\(block.workingSetCount)", "sets") : nil
    }

    private func setRow(_ line: StrengthSetLine, in block: StrengthExerciseBlock) -> some View {
        let number = block.sets.filter { $0.isWorking && $0.index <= line.index }.count
        return HStack(spacing: 10) {
            Text(line.isWorking ? "\(number)" : "W")
                .font(.kern(.caption, .semibold)).monospacedDigit()
                .foregroundStyle(line.isWorking ? Statement.text : Statement.dim)
                .frame(width: 24, height: 22)
                .background(line.isWorking ? Statement.raised : Color.clear,
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            Text(load(line, kind: block.kind)).font(.kern(.subheadline)).monospacedDigit().lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 4)
            if let rpe = line.rpe {
                Text("RPE \(rpe.formatted(.number.precision(.fractionLength(0...1))))")
                    .font(.kern(.caption, .semibold)).foregroundStyle(Statement.energy)
            }
            if line.type == .dropset || line.type == .failure {
                Text(line.type == .dropset ? "drop" : "failure").font(.kern(.caption)).foregroundStyle(Statement.energy)
            }
            if let estimate = line.e1rmKg, line.isWorking {
                Text("≈\(Int(TrainingPreferences.displayWeight(estimate, unit: unit).rounded()))")
                    .font(.kern(.caption)).monospacedDigit().foregroundStyle(Statement.dim)
                    .accessibilityLabel("estimated one-rep max \(Int(TrainingPreferences.displayWeight(estimate, unit: unit).rounded())) \(unit.symbol)")
            }
        }
        .padding(.vertical, 2)
        .opacity(line.isWorking ? 1 : 0.55)
        .accessibilityElement(children: .combine)
    }

    private func load(_ line: StrengthSetLine, kind: StrengthMovementKind) -> String {
        var parts: [String] = []
        if let kg = line.weightKg, kg > 0 {
            parts.append(signed(kg, kind))
        } else if kind.carriesBodyweight, let load = line.bodyweightLoadKg {
            parts.append("\(weight(load)) bodyweight")
        } else if kind.carriesBodyweight {
            parts.append("Bodyweight")
        }
        if let reps = line.reps { parts.append("× \(reps)") }
        if let seconds = line.durationS, seconds > 0 {
            parts.append(seconds >= 60 ? Statement.duration(minutes: seconds / 60) : "\(Int(seconds)) s")
        }
        if let meters = line.distanceM, meters > 0 { parts.append("\(Int(meters)) m") }
        return parts.isEmpty ? "–" : parts.joined(separator: " ")
    }

    private func signed(_ kg: Double, _ kind: StrengthMovementKind) -> String {
        switch kind {
        case .assistedBodyweight: return "−\(weight(kg))"
        case .bodyweightReps, .weightedBodyweight: return "+\(weight(kg))"
        default: return weight(kg)
        }
    }

    private func weight(_ kg: Double) -> String { TrainingPreferences.formattedWeight(kg, unit: unit) }

    private func whole(_ kg: Double) -> String {
        Int(TrainingPreferences.displayWeight(kg, unit: unit).rounded()).formatted(.number)
    }

    private func sourceName(_ source: StrengthDataSource) -> String {
        switch source {
        case .noopNative: return "logged in Kern"
        case .hevyAPI, .hevyCSV: return "Hevy"
        case .strong: return "Strong"
        case .fitNotes: return "FitNotes"
        case .liftosaur: return "Liftosaur"
        case .imported: return "imported"
        case .manual: return "logged by you"
        }
    }

    // MARK: Heart

    private var avgHr: Int? {
        row.avgHr ?? (hr.isEmpty ? nil : Int((hr.map(\.bpm).reduce(0, +) / Double(hr.count)).rounded()))
    }
    private var maxHr: Int? { row.maxHr ?? hr.map(\.maxBpm).max().map { Int($0.rounded()) } }

    private func loadHeart() async {
        hr = await repo.workoutHrBuckets(from: row.startTs, to: row.endTs, source: row.source)
        if let pct = WorkoutZones.percents(row.zonesJSON), item.minutes > 0 {
            zones = pct.map { item.minutes * $0 / 100 }
        } else {
            zones = await repo.workoutZoneMinutes(from: row.startTs, to: row.endTs, zoneSet: profile.hrZoneSet,
                                                  source: row.source)
        }
    }

    private var heartCard: some View {
        StatementCard {
            KernEyebrow(text: "Heart rate", trailing: avgHr.map { "average \($0) bpm" }).padding(.bottom, 8)
            Chart(Array(hr.enumerated()), id: \.offset) { _, bucket in
                LineMark(x: .value("Time", Date(timeIntervalSince1970: TimeInterval(bucket.ts))),
                         y: .value("bpm", bucket.bpm))
                    .foregroundStyle(Statement.heart)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.monotone)
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisValueLabel(format: .dateTime.hour().minute()).foregroundStyle(Statement.dim)
                }
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                    AxisGridLine().foregroundStyle(Statement.rule)
                    AxisValueLabel().foregroundStyle(Statement.dim)
                }
            }
            .frame(height: 140)
        }
    }

    private static let zoneColors: [Color] = Array(Statement.zoneColors.dropFirst())

    private func zonesCard(_ minutes: [Double]) -> some View {
        let total = max(minutes.reduce(0, +), 0.0001)
        return StatementCard {
            KernEyebrow(text: "Zones").padding(.bottom, 8)
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(0..<minutes.count, id: \.self) { i in
                        Rectangle().fill(Self.zoneColors[min(i, 4)])
                            .frame(width: max(0, geo.size.width * minutes[i] / total - 2))
                    }
                }
            }
            .frame(height: 10)
            .clipShape(Capsule())
            .padding(.bottom, 4)
            ForEach(Array(minutes.enumerated()).reversed(), id: \.offset) { i, value in
                KernRow(label: "Zone \(i + 1)", dot: Self.zoneColors[min(i, 4)],
                        value: "\(Int(value.rounded())) min · \(Int((value / total * 100).rounded())) %")
            }
        }
    }
}

extension KernWorkoutDetailPage {
    /// A workout from a list that carries no lifting sessions (Energy, Me, Home); its sets are looked up.
    init(row: WorkoutRow, recording: CompletedWorkoutRecording? = nil) {
        self.init(item: KernHistoryItem(row: row, recording: recording, session: nil, templates: [:], rowless: false))
    }
}

// MARK: - Add a past workout

/// The one "Add a past workout": strength with its sets, or any other activity scored from the strap.
struct KernAddPastWorkoutSheet: View {
    var day: Date = Date()
    var onSaved: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var other = false

    var body: some View {
        if other {
            KernPastWorkoutSheet(day: day, onSaved: onSaved)
        } else {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("What was it?").font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 4)
                        KernMoreList {
                            NavigationLink {
                                KernPastStrengthForm(day: day) { dismiss() }
                            } label: {
                                KernMoreRow(icon: "dumbbell.fill", color: Statement.energy, title: "Strength, with sets",
                                            detail: "Pick the routine and log what you lifted")
                            }
                            Button { withAnimation(.easeOut(duration: 0.2)) { other = true } } label: {
                                KernMoreRow(icon: "figure.walk", color: Statement.heart, title: "Another activity",
                                            detail: "A walk, run, ride or game, scored from the strap")
                            }
                        }
                        .buttonStyle(.kernPlain)
                    }
                    .padding(.horizontal, 16).padding(.top, 8)
                    .foregroundStyle(Statement.text)
                }
                .background(Statement.ground.ignoresSafeArea())
                .navigationTitle("Add a past workout")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            }
        }
    }
}

/// When it was, which routines and which tracker; the sets are then logged in the strength logger as a
/// session in the past (`ActiveSessionController.startRetrospective`, as the original Training page did).
struct KernPastStrengthForm: View {
    let close: () -> Void

    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var session: ActiveSessionController

    @State private var start: Date
    @State private var minutes = 60
    @State private var routines: [TrainingRoutine] = []
    @State private var trackers: [SessionTrackerAttribution] = []
    @State private var picked = Set<UUID>()
    @State private var trackerId: String?
    @State private var loaded = false

    init(day: Date, close: @escaping () -> Void) {
        self.close = close
        let calendar = Calendar.current
        let base = calendar.isDateInToday(day) ? (calendar.date(byAdding: .day, value: -1, to: day) ?? day) : day
        _start = State(initialValue: min(Date(), calendar.date(bySettingHour: 18, minute: 0, second: 0, of: base) ?? base))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                StatementSectionLabel(text: "When")
                StatementCard {
                    DatePicker("Start", selection: $start, in: ...Date()).padding(.vertical, 4)
                    StatementRule()
                    Stepper(value: $minutes, in: 5...300, step: 5) {
                        HStack {
                            Text("Length")
                            Spacer()
                            Text(Statement.duration(minutes: Double(minutes))).monospacedDigit().foregroundStyle(Statement.dim)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .font(.kern(.body))
                .tint(Statement.energy)

                StatementSectionLabel(text: "Routines")
                StatementCard {
                    if !loaded {
                        Text("…").foregroundStyle(Statement.dim)
                    } else if routines.isEmpty {
                        Text("No routines yet. The logger opens empty and you add the exercises.")
                            .font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                    } else {
                        ForEach(Array(routines.enumerated()), id: \.element.id) { index, routine in
                            if index > 0 { StatementRule() }
                            Button {
                                if picked.contains(routine.id) { picked.remove(routine.id) } else { picked.insert(routine.id) }
                            } label: {
                                KernRow(label: routine.title, detail: "\(routine.exercises.count) exercises") {
                                    Image(systemName: picked.contains(routine.id) ? "checkmark.circle.fill" : "circle")
                                        .font(.kern(.body)).foregroundStyle(picked.contains(routine.id) ? Statement.energy : Statement.faint)
                                }
                            }
                            .buttonStyle(.kernPlain)
                            .accessibilityAddTraits(picked.contains(routine.id) ? .isSelected : [])
                        }
                    }
                }

                if !trackers.isEmpty {
                    StatementSectionLabel(text: "Worn for it")
                    StatementCard {
                        Picker("Tracker", selection: $trackerId) {
                            Text("No tracker").tag(String?.none)
                            ForEach(trackers, id: \.trackerId) { tracker in
                                Text(StrapDisplayName.clean(tracker.model ?? tracker.manufacturer ?? "Tracker")).tag(tracker.trackerId)
                            }
                        }
                        .font(.kern(.body))
                        .tint(Statement.energy)
                        Text("Only the device worn for this session. Kern does not average trackers.")
                            .font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 4)
                    }
                }

                Text("Next, the logger opens with the routines' sets, dated to this time. Tick what you did and finish.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 4)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 100)
            .foregroundStyle(Statement.text)
        }
        .background(Statement.ground.ignoresSafeArea())
        .navigationTitle("Strength, in the past")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            Button(action: open) { Text("Log the sets") }
                .buttonStyle(KernButtonStyle(tint: Statement.energy))
                .disabled(!loaded)
                .padding(.horizontal, 16).padding(.bottom, 8)
        }
        .task {
            async let plan = repo.nativeTrainingPlan(weekStartsOn: TrainingPreferences.weekStart)
            async let found = repo.nativeTrainingTrackers()
            routines = await plan.routines
            trackers = await found
            loaded = true
        }
    }

    private func open() {
        let chosen = routines.filter { picked.contains($0.id) }
        let tracker = trackers.first { $0.trackerId == trackerId }
        let start = start, seconds = minutes * 60, session = session
        close()
        Task {
            try? await Task.sleep(nanoseconds: 450_000_000)
            await session.startRetrospective(routines: chosen, tracker: tracker, date: start, durationS: seconds)
        }
    }
}

// MARK: - A found activity, from anywhere

/// LOCAL PATCH 208: a notification about a found activity, "Other kind…" on the prompt and "Answer" in the
/// inbox open Kern's past-workout sheet on that span (scored from the strap) instead of the original
/// `ManualWorkoutSheet`; saving confirms the suggestion under the origin it was opened from.
struct KernActivitySuggestionSheetHost: ViewModifier {
    @ObservedObject private var center = ActivitySuggestionCenter.shared
    let repo: Repository

    func body(content: Content) -> some View {
        content
            .sheet(item: $center.openRequest) { request in
                KernPastWorkoutSheet(suggestion: request.suggestion,
                                     sport: ActivitySuggestionCenter.prefill(request.suggestion).sport,
                                     origin: request.origin) { Task { await repo.refresh() } }
            }
            .task { center.attach(repo) }
    }
}

extension View {
    func kernActivitySuggestionSheetHost(_ repo: Repository) -> some View {
        modifier(KernActivitySuggestionSheetHost(repo: repo))
    }
}

#if DEBUG
/// LOCAL PATCH 208: the History page for `-kernPage KernWorkoutHistoryView`, drawn at `-kernShotZoom` so one shot
/// holds the whole page.
struct KernWorkoutHistoryDebugPage: View {
    var body: some View {
        let zoom = UserDefaults.standard.double(forKey: "kernShotZoom")
        if zoom > 0.1 && zoom < 1 {
            GeometryReader { proxy in
                KernWorkoutHistoryView().frame(width: proxy.size.width / zoom, height: proxy.size.height / zoom)
                    .scaleEffect(zoom, anchor: .topLeading)
            }
        } else {
            KernWorkoutHistoryView()
        }
    }
}
#endif
