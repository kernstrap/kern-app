import SwiftUI
import Charts
import StrandDesign
import StrandAnalytics
import StrandCore
import WhoopStore

// LOCAL PATCH: the Statement screen layer.

/// Energy: active kcal first, the hours it came from, the sum to the day's total, and recent days.
struct StatementEnergyView: View {
    @Environment(\.kernInStrain) var inStrain   // LOCAL PATCH 256
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    @Environment(\.sleepPresentationStore) private var sceneSleepStore

    struct DayRow: Identifiable {
        let id: String
        let label: String
        let kcal: Double
        let source: String
    }

    @State private var day = StatementDay()
    @Environment(\.statementSeedDay) private var seedDay
    @ObservedObject private var selection = HealthDate.shared
    @State private var recent: [DayRow] = []
    @State private var how: StatementHow?
    @State private var timeline: [EnergyTimelinePoint] = []
    @State private var appleAverage: Double?
    @State private var appleDays = 0
    // LOCAL PATCH 91: start a workout from here, or get back to the running one.
    @EnvironmentObject private var session: ActiveSessionController
    // LOCAL PATCH 267: not the whole app model, which publishes several times a second (`KernWorkoutWatch`).
    @ObservedObject private var model = KernWorkoutWatch.shared
    @State private var showWorkoutStart = false
    /// LOCAL PATCH 267: what was read last, and when.
    @State private var loadedFor: String?
    @State private var loadedAt = Date.distantPast
    @State private var workoutsFor: String?
    /// LOCAL PATCH 120: a workout added afterwards from the strap's data.
    @State private var showPastWorkout = false
    /// LOCAL PATCH 92: the day's workouts (shared since patch 95, `KernDayWorkouts`).
    typealias DayWorkout = KernDayWorkout
    @State private var dayWorkouts: [DayWorkout] = []
    @State private var openWorkout: DayWorkout?
    /// LOCAL PATCH 180: the night look's one chart, by hour or as the running total.
    @State private var runningChart = false
    /// LOCAL PATCH 191: the Exercise and Stand tiles open the ring goals.
    @State private var showRingGoals = false
    /// LOCAL PATCH 185: Effort under the ring, in the wearer's own scale.
    @AppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = EffortScale.hundred.rawValue

    var body: some View {
        StatementScreen {
          nightLayout   // LOCAL PATCH 180
        }
        .onAppear { model.bind(); if !day.loaded, let seedDay { day = seedDay } }
        .refreshable { await repo.refresh(); await load() }
        .task(id: "\(repo.refreshSeq)|\(selection.key)") {   // LOCAL PATCH 236: timed, for the lag hunt
            KernHangWatch.page = "Energy \(selection.key)"
            // LOCAL PATCH 267: a tab switch back within a minute keeps what is on screen, as Home, Sleep and Health do.
            let key = "\(repo.refreshSeq)|\(selection.key)"
            if loadedFor == key, day.loaded, Date().timeIntervalSince(loadedAt) < 60 { return }
            await KernHangWatch.timed("Energy load \(selection.key)") { await load() }
            guard !Task.isCancelled else { return }
            loadedFor = key
            loadedAt = Date()
        }
        .sheet(item: $how) { StatementHowSheet(how: $0) }
        .sheet(isPresented: $showWorkoutStart) { KernWorkoutStartSheet() }
        .sheet(isPresented: $showRingGoals) { KernRingGoalsSheet() }
        .sheet(isPresented: $showPastWorkout) {
            // LOCAL PATCH 210: the one add-a-past-workout sheet (strength with sets, or another activity).
            KernAddPastWorkoutSheet(day: selection.day ?? Date()) { Task { await loadWorkouts() } }
        }
        .kernWorkoutSheet($openWorkout)
        .task(id: "\(repo.refreshSeq)|\(repo.workoutsRevision)|\(selection.key)|\(model.lastStart)") {
            let key = "\(repo.refreshSeq)|\(repo.workoutsRevision)|\(selection.key)|\(model.lastStart)"
            if workoutsFor == key { return }   // LOCAL PATCH 267: same data, read already
            await loadWorkouts()
            if !Task.isCancelled { workoutsFor = key }
        }
    }

    private func workoutRow(_ item: DayWorkout) -> some View {
        KernWorkoutListRow(item: item)
    }

    private func loadWorkouts() async {
        let found = await KernDayWorkouts.load(repo: repo, from: selection.day ?? Date())
        if !Task.isCancelled { dayWorkouts = found }   // LOCAL PATCH 181
    }

    /// LOCAL PATCH 91: "Start workout", or the running workout's clock with a way back to it.
    @ViewBuilder private var workoutButton: some View {
        if let workout = model.active {
            Button { session.present() } label: {
                HStack(spacing: 10) {
                    Image(systemName: workout.isPaused ? "pause.fill" : WorkoutTypeIconography.systemSymbolName(for: workout.sport))
                        .font(.kern(size: 16, .semibold))
                        .foregroundStyle(.black)
                        .frame(width: 34, height: 34)
                        .background(Statement.energy, in: Circle())
                    VStack(alignment: .leading, spacing: 1) {
                        Text(KernWorkoutTitle.title(sport: workout.sport, gps: model.activeUsesGPS))
                            .font(.kern(.body, .semibold))
                        Text(workout.isPaused ? "Paused" : "In progress").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                    }
                    Spacer()
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(KernWorkoutUnits.clock(workout.elapsed(at: context.date)))
                            .font(.kern(.title3, .semibold)).monospacedDigit()
                            .foregroundStyle(workout.isPaused ? Statement.dim : Statement.energy)
                    }
                }
                .padding(12)
                .background(Statement.surface, in: RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous))   // LOCAL PATCH 184: shared size
            }
            .buttonStyle(.kernPlain)
        } else {
            Button { showWorkoutStart = true } label: {
                Label("Start workout", systemImage: "figure.walk")
                    .font(.kern(.body, .semibold))
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .foregroundStyle(Statement.energy)
                    .background(Statement.energy.opacity(0.16), in: RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous))   // LOCAL PATCH 184: shared size
            }
            .buttonStyle(.kernPlain)
        }
        // LOCAL PATCH 120: or log one afterwards, from what the strap recorded.
        Button { showPastWorkout = true } label: {
            Label("Add a past workout", systemImage: "clock.arrow.circlepath")
                .font(.kern(.subheadline, .semibold))
                .frame(maxWidth: .infinity, minHeight: 40)
                .foregroundStyle(Statement.energy)
        }
        .buttonStyle(.kernPlain)
    }

    private func showActive() {
        Task { how = await StatementHowBuilder.activeEnergy(day, repo: repo) }
    }

    /// The basal formula chosen in the Energy plan, named under the Resting figure.
    private var restingFormula: String {
        StatementHowBuilder.formulaName(EnergyPlanStore.formulaLog.current)
    }

    /// The app's own forecast needs seven full strap days. Until then: today so far, resting for the
    /// hours left, and the active energy a usual day still has ahead of it. The usual day is the average of the recent days shown below.
    private var roughPace: Double? {
        guard day.isToday, day.energySummary?.projectedTotalBurn == nil,
              let active = day.active, let resting = day.resting,
              let bmr = day.energySummary?.estimatedBMR24h else { return nil }
        let left = min(1, max(0, 1 - day.nowHour / 24))
        let others = recent.filter { $0.label != "Today" }.map(\.kcal)
        let usual = others.isEmpty ? active : others.reduce(0, +) / Double(others.count)
        let activeLeft = max(usual * left, usual - active)
        return active + resting + bmr * left + activeLeft
    }

    private var pace: Double? { day.energySummary?.projectedTotalBurn ?? roughPace }

    private var paceNote: String {
        if let range = day.energySummary?.projectedRangeKcal {
            return "Likely \(Statement.whole(range.lowerBound)) to \(Statement.whole(range.upperBound)) by midnight"
        }
        return roughPace == nil ? "No forecast yet today" : "Rough, from your usual day"
    }

    private var strapRows: [DayRow] { recent.filter { $0.source.hasPrefix("Strap") && $0.label != "Today" } }

    private var strapAverage: Double? {
        let rows = strapRows
        return rows.isEmpty ? nil : rows.map(\.kcal).reduce(0, +) / Double(rows.count)
    }

    /// Resting and active energy stacked as they add up through the day.
    private var cumulativeChart: some View {
        Chart {
            // Each band is a series of its own: without one, Charts joins every mark into a single area
            // and the bands came out as grey hatching.
            ForEach(Array(timeline.enumerated()), id: \.offset) { _, point in
                let hour = day.hour(of: point.timestamp), burned = point.basalKcal + point.activeKcal
                AreaMark(x: .value("Time", hour), yStart: .value("kcal", 0), yEnd: .value("kcal", point.basalKcal),
                         series: .value("Part", "Resting"))
                    .foregroundStyle(Statement.energyIdle)
                AreaMark(x: .value("Time", hour), yStart: .value("kcal", point.basalKcal), yEnd: .value("kcal", burned),
                         series: .value("Part", "Active"))
                    .foregroundStyle(Statement.energy)
            }
        }
        .chartXScale(domain: 0...24)
        // LOCAL PATCH 191: no scale of its own; `KernHourAxis` stands under both of the card's charts.
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .frame(height: 96)
        .accessibilityLabel("Energy burned through the day")
    }

    private var weekChart: some View {
        Chart {
            ForEach(recent.reversed()) { row in
                BarMark(x: .value("Day", row.label), y: .value("kcal", row.kcal), width: .ratio(0.62))
                    .foregroundStyle(Statement.energy.opacity(row.source.hasPrefix("Strap") ? 1 : 0.35))
                    .cornerRadius(4)
                    .annotation(position: .top, spacing: 3) {
                        Text(Statement.whole(row.kcal)).font(.kern(.caption2)).monospacedDigit().foregroundStyle(Statement.dim)
                    }
            }
        }
        .chartYAxis(.hidden)
        .chartXAxis {
            AxisMarks { _ in AxisValueLabel().foregroundStyle(Statement.dim) }
        }
        .frame(height: 140)
        .accessibilityLabel("Active energy over the last seven days")
    }

    private func load() async {
        // LOCAL PATCH 181: a load overtaken by a newer one (another day picked meanwhile) is dropped.
        let loadedDay = await StatementDay.load(repo: repo, profile: profile,
                                                sleepStore: sceneSleepStore ?? repo.sleepPresentation, previous: day,
                                                date: selection.day)
        guard !Task.isCancelled else { return }
        day = loadedDay
        let calendar = Calendar.current
        let daysBack = max(0, calendar.dateComponents([.day], from: day.dayStart, to: calendar.startOfDay(for: Date())).day ?? 0)
        let summaries = await repo.energySummaries(days: 7 + daysBack, profile: Repository.analyticsProfile(profile))
        let apple = await repo.exploreSeries(key: "active_kcal", source: MetricResolver.appleHealthSource, days: 7 + daysBack)
        let appleByDay = Dictionary(apple.map { ($0.day, $0.value) }, uniquingKeysWith: { _, last in last })
        var rows: [DayRow] = []
        for back in 0..<7 {
            guard let date = calendar.date(byAdding: .day, value: -back, to: day.dayStart) else { continue }
            let key = Repository.localDayKey(date)
            let label = back == 0 && day.isToday ? "Today" : date.formatted(.dateTime.weekday(.abbreviated).day())
            if let summary = summaries.last(where: { $0.day == key }), let kcal = summary.activeBurnedSoFar {
                let source = StatementDay.sourceName(summary.source)
                rows.append(DayRow(id: key, label: label, kcal: kcal, source: back == 0 && day.isToday ? "\(source), so far" : source))
            } else if let kcal = appleByDay[key] {
                rows.append(DayRow(id: key, label: label, kcal: kcal, source: "Apple Health"))
            }
        }
        recent = rows
        timeline = await repo.todayEnergyTimeline(profile: Repository.analyticsProfile(profile),
                                                  now: day.isToday ? Date() : day.now)
        // Apple-only figures for days the strap did not cover, as a sense of scale.
        let strapDays = Set(summaries.filter { $0.rawWhoopTotalKcal != nil }.map(\.day))
        let older = await repo.series(key: "active_kcal", source: MetricResolver.appleHealthSource, days: 60)
            .filter { !strapDays.contains($0.day) && $0.value > 100 }
        appleDays = older.count
        appleAverage = older.count >= 5 ? older.map(\.value).reduce(0, +) / Double(older.count) : nil
    }
}

// MARK: - LOCAL PATCH 180: the night look's Energy page

extension StatementEnergyView {
    /// LOCAL PATCH 191: the page on Heart's skeleton: head, the day's one chart under a heading, figures as
    /// tiles, cards with the same heading and rows, a short list. Move is the head's ring and nowhere else;
    /// Exercise and Stand are tiles in place of the three-ring card.
    @ViewBuilder var nightLayout: some View {
        StatementHeader(title: "Energy", subtitle: Statement.longDay(day.now))
        if inStrain { strainHead } else { softHead }   // LOCAL PATCH 185; 264: Strain's own head
        if model.active != nil { workoutButton }
        if selection.day.map(Calendar.current.isDateInToday) ?? true {
            KernFoundActivitiesCard { Task { await loadWorkouts() } }
        }
        dayCard
        if let rings = day.rings { ringTiles(rings) }
        // LOCAL PATCH 256: on Strain, the workouts and the week are the Training cards under this, Goals is a tab.
        // LOCAL PATCH 262: the day's workouts are back on Strain's Activity; the week is Plan's.
        workoutsCard
        if !inStrain { KernWeekTrainingCard() }
        trendTiles
        KernMoreList {
            NavigationLink {
                KernSubPage(title: "How it adds up", subtitle: Statement.longDay(day.now)) { nightSum }
            } label: {
                KernMoreRow(icon: "plus.forwardslash.minus", color: Statement.energy, title: "How it adds up",
                            detail: "Active, resting, sources")
            }
            // LOCAL PATCH 209: the day's goals have their home here, the step goal among them.
            if !inStrain {
            Button { showRingGoals = true } label: {
                KernMoreRow(icon: "target", color: Statement.energy, title: "Goals", detail: "Each day, week and month, and further off")   // LOCAL PATCH 214
            }
            }
            NavigationLink(value: KernSettingsRoute.energyPlan) {
                KernMoreRow(icon: "slider.horizontal.3", color: Statement.energy, title: "Energy plan")
            }
        }
        .buttonStyle(.kernPlain)
    }

    /// The last hour of the shown day that has begun.
    private var throughHour: Int { min(23, Int(day.nowHour)) }

    /// The active energy hour by hour, or resting and active as they add up.
    private var dayCard: some View {
        let total = runningChart && timeline.count > 1
        let peak = day.hourly.prefix(throughHour + 1).enumerated().max { $0.element < $1.element }
        return StatementCard {
            HStack(spacing: 8) {
                KernEyebrow(text: "Through the day", icon: "flame", tint: Statement.energy)
                if timeline.count > 1 {
                    KernSegment(labels: ["Hour", "Total"],
                                selection: Binding(get: { runningChart ? 1 : 0 }, set: { runningChart = $0 == 1 }))
                }
            }
            Group {
                if total {
                    cumulativeChart
                } else {
                    KernDraw { drawn in KernHourBars(values: day.hourly, through: throughHour, drawn: drawn) }
                        .frame(height: 96)
                        .accessibilityElement()
                        .accessibilityLabel("Active energy by hour")
                }
            }
            .padding(.top, 12)
            KernHourAxis().padding(.top, 4)
            if total {
                Text("Resting underneath, active on top").font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 8)
            } else if let peak, peak.element >= 1 {
                Text("Most in the hour from \(String(format: "%02d", peak.offset)):00, \(Statement.whole(peak.element)) kcal")
                    .font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 8)
            }
        }
    }

    /// Exercise minutes and stand hours against their goals. A tap opens the goals.
    private func ringTiles(_ rings: ActivityRings.Result) -> some View {
        Button { showRingGoals = true } label: {
            KernTileRow {
                KernTile(label: "Exercise", icon: "stopwatch", tint: KernRingGoals.exerciseColor, value: "\(rings.exerciseMinutes)",
                         unit: "of \(rings.goals.exerciseMinutes) min", note: "Minutes at \(rings.exerciseBpm) bpm or more") {
                    KernBar(fraction: rings.exerciseFraction, color: KernRingGoals.exerciseColor).padding(.vertical, 6)
                }
                KernTile(label: "Stand", icon: "figure.stand", tint: KernRingGoals.standColor, value: "\(rings.standHours)",
                         unit: "of \(rings.goals.standHours) h", note: "Hours you were on your feet") {
                    HStack(spacing: 2) {
                        ForEach(0..<24, id: \.self) { hour in
                            RoundedRectangle(cornerRadius: 2)
                                .fill(rings.stoodInHour[hour] ? KernRingGoals.standColor
                                      : Statement.raised.opacity(hour <= throughHour ? 1 : 0.4))
                                .frame(height: 6)
                        }
                    }
                    .padding(.vertical, 6)
                    .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(.kernPlain)
        .accessibilityHint("Changes the goals")
    }

    private var workoutsCard: some View {
        let count = dayWorkouts.count
        let note = count == 0 ? (day.isToday ? "none yet" : "none that day") : "\(count) \(day.isToday ? "today" : "that day")"
        return StatementCard {
            KernEyebrow(text: "Workouts", trailing: note, icon: "figure.walk", tint: Statement.energy)
            ForEach(Array(dayWorkouts.enumerated()), id: \.element.id) { index, item in
                if index > 0 { StatementRule() }
                Button { openWorkout = item } label: { workoutRow(item) }
                    .buttonStyle(.kernPlain)
                    .padding(.top, index == 0 ? 4 : 0)
            }
            // While one runs, the banner above carries it and "Add a past workout".
            if model.active == nil {
                HStack(spacing: 10) {
                    nightButton("Start", "figure.walk") { showWorkoutStart = true }
                    nightButton("Add a past one", "clock.arrow.circlepath") { showPastWorkout = true }
                }
                .padding(.top, count == 0 ? 12 : 6)
            }
        }
    }

    /// Steps over the week, and the active energy of the recent full days; the second opens those days.
    private var trendTiles: some View {
        let steps = KernSoft.week(repo.days, endingOn: day.dayStart, shown: day.steps.map(Double.init)) { $0.steps.map(Double.init) }
        // LOCAL PATCH 202: the average is of full days, as the active-energy tile beside it. Today's count so far
        // was one of its seven days, so at 08:00 a few hundred steps pulled the "7-day average" down.
        let fullSteps = day.isToday
            ? KernSoft.week(repo.days, endingOn: Calendar.current.date(byAdding: .day, value: -1, to: day.dayStart) ?? day.dayStart,
                            shown: nil) { $0.steps.map(Double.init) }
            : steps
        let stepsNote = KernSoft.weekAverage(fullSteps).map { "\(fullSteps.count)-day average \($0.formatted(.number))" }
            // LOCAL PATCH (Kern 1.1.7): "From On-device" read as jargon; say where the count comes from.
            ?? day.stepsSource.map { $0 == String(localized: "On-device") ? String(localized: "Counted from your strap")
                                                                     : String(localized: "From \($0)") }
            ?? "No count yet"
        let full = strapRows
        return KernTileRow {
            // LOCAL PATCH 196: today's figure carries Live Steps until history covers them.
            KernStepsFigure(day: day) { shown in
                KernTile(label: "Steps", icon: "shoeprints.fill", tint: Statement.energy,
                         value: shown.map { $0.formatted(.number) } ?? "–", note: stepsNote) {
                    KernSpark(values: steps, color: Statement.energy).frame(height: 34)
                }
            }
            NavigationLink {
                KernSubPage(title: "Recent days", subtitle: "Active energy") { nightRecent }
            } label: {
                KernTile(label: "Active, recent", icon: "flame", tint: Statement.heart, opens: true,
                         value: Statement.whole(strapAverage), unit: "kcal",
                         note: full.isEmpty ? "No full strap day yet" : "Average of \(full.count) full \(full.count == 1 ? "day" : "days")") {
                    KernSpark(values: full.reversed().map(\.kcal), color: Statement.heart).frame(height: 34)
                }
            }
            .buttonStyle(.kernPlain)
        }
    }

    /// LOCAL PATCH 185: the Soft look's head. Active energy in a ring against the Move goal, then the total (a
    /// tap explains it), resting and Effort.
    /// LOCAL PATCH 264: on Strain the head is two rings in one, Strain outside and active energy against the move
    /// goal inside, with the day's Strain in the middle and the calories under it.
    private var strainHead: some View {
        let goal = day.rings?.goals.moveKcal
        let effort = day.effort.map { ForgeToday.effortText($0, scale: UnitPrefs.resolveEffortScale(effortScaleRaw)) } ?? "–"
        return StatementCard {
            VStack(spacing: 14) {
                KernDraw { drawn in
                    ZStack {
                        KernRing(fraction: day.effort.map { min(1, $0 / 100) * Double(drawn) },
                                 colors: KernSoft.effort, diameter: 178, lineWidth: 14, glow: true) { EmptyView() }
                        KernRing(fraction: goal.flatMap { goal in day.active.map { min(1, $0 / max(goal, 1)) * Double(drawn) } },
                                 colors: [KernRingGoals.moveColor.opacity(0.55), KernRingGoals.moveColor.opacity(0.75)],
                                 diameter: 140, lineWidth: 10) {
                            VStack(spacing: 0) {
                                Text(effort).font(.kern(size: 44, .semibold)).tracking(-1).monospacedDigit()
                                    .lineLimit(1).minimumScaleFactor(0.6)
                                Text("Strain").font(.kern(.footnote)).foregroundStyle(Statement.body)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Strain \(effort), \(Statement.whole(day.active)) active kilocalories")
                HStack(alignment: .top, spacing: 0) {
                    KernStat(label: "Active", value: goal.map { "\(Statement.whole(day.active)) of \(Statement.whole($0))" }
                             ?? "\(Statement.whole(day.active)) kcal")
                    Button { how = StatementHowBuilder.totalEnergy(day) } label: {
                        KernStat(label: day.isToday ? "Total so far" : "Total", value: "\(Statement.whole(day.total)) kcal", opens: true)
                    }
                    .buttonStyle(.kernPlain)
                    KernStat(label: "Steps", value: day.steps.map { $0.formatted(.number) } ?? "–")
                }
                KernStreakLine(kind: .move)   // LOCAL PATCH 264
            }
            .padding(.vertical, 4)
        }
    }

    private var softHead: some View {
        let goal = day.rings?.goals.moveKcal
        let effort = day.effort.map { ForgeToday.effortText($0, scale: UnitPrefs.resolveEffortScale(effortScaleRaw)) } ?? "–"
        return StatementCard {
            VStack(spacing: 14) {
                KernDraw { drawn in
                    KernRing(fraction: goal.flatMap { goal in day.active.map { min(1, $0 / max(goal, 1)) * Double(drawn) } },
                             colors: KernSoft.effort, glow: true) {
                        VStack(spacing: 0) {
                            Text(Statement.whole(day.active)).font(.kern(size: 46, .semibold)).tracking(-1).monospacedDigit()
                                .lineLimit(1).minimumScaleFactor(0.6)
                            Text(goal.map { "of \(Statement.whole($0)) kcal active" } ?? "kcal active")
                                .font(.kern(.footnote)).foregroundStyle(Statement.body)
                                .lineLimit(1).minimumScaleFactor(0.7)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
                HStack(alignment: .top, spacing: 0) {
                    Button { how = StatementHowBuilder.totalEnergy(day) } label: {
                        KernStat(label: day.isToday ? "Total so far" : "Total", value: "\(Statement.whole(day.total)) kcal", opens: true)
                    }
                    .buttonStyle(.kernPlain)
                    KernStat(label: "Resting", value: "\(Statement.whole(day.resting)) kcal")
                    KernStat(label: "Strain", value: effort)
                }
                if day.isToday, let pace {
                    Text("On pace for \(Statement.whole(pace)) kcal today").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func nightButton(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(.kern(.subheadline, .medium))
                .frame(maxWidth: .infinity, minHeight: 42)
                .foregroundStyle(Statement.energy)
                .background(Statement.energy.opacity(0.14), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(.kernPlain)
    }

    @ViewBuilder private var nightRecent: some View {
        if recent.count > 1 {
            StatementCard {
                StatementCardTitle(title: "Last 7 days, active", note: "bright: strap · dim: another device")
                weekChart
            }
        }
        if let appleAverage {
            StatementCard {
                StatementRow(label: "Before the strap", detail: "Average of \(appleDays) Apple Health days. A different device, shown for scale only.",
                             value: Statement.whole(appleAverage), unit: "kcal")
            }
        }
        if !recent.isEmpty {
            StatementCard {
                let peak = max(recent.map(\.kcal).max() ?? 1, 1)
                ForEach(Array(recent.enumerated()), id: \.element.id) { index, row in
                    if index > 0 { StatementRule() }
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(row.label).font(.kern(.body))
                            Text(row.source).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        }
                        Spacer(minLength: 8)
                        Capsule().fill(Statement.energy.opacity(row.source.hasPrefix("Strap") ? 1 : 0.4))
                            .frame(width: max(4, 96 * row.kcal / peak), height: 6)
                            .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 5 }
                        Text(Statement.whole(row.kcal)).font(.kern(.body, .medium)).monospacedDigit()
                            .frame(minWidth: 44, alignment: .trailing)
                    }
                    .padding(.vertical, 10)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    @ViewBuilder private var nightSum: some View {
        StatementCard {
            StatementRow(label: "Active", value: Statement.whole(day.active), dot: Statement.energy, onInfo: { showActive() })
            StatementRule()
            StatementRow(label: "Resting", detail: restingFormula, value: Statement.whole(day.resting), dot: Statement.energyIdle,
                         onInfo: { Task { how = await StatementHowBuilder.restingEnergy(day, repo: repo) } })
            StatementRule(sum: true)
            StatementRow(label: "Total so far", detail: day.energySource, value: Statement.whole(day.total),
                         unit: "kcal", strong: true, onInfo: { how = StatementHowBuilder.totalEnergy(day) })
            if day.isToday {
                StatementRule()
                StatementRow(label: "On pace for", detail: paceNote, value: Statement.whole(pace), unit: "kcal")
            }
        }
        Text("Active prices walking and workouts by pace and heart rate, and awake time a little above rest. Resting is your basal rate from height, weight and age.")
            .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 4)
    }
}
