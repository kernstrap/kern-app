import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandCore
import WhoopStore
import StrandTraining

// LOCAL PATCH 179: Today and the tab heads in the night look. Three gauges, the day's note lifted above the
// rest, last night, then energy and heart. The data and the rules are the Summary's (`KernSummaryPage`);
// only the layout is new.

/// The head of every tab root in the night look: the title with the day beside it, and the buttons.
struct KernNightTopBar: View {
    let title: String
    /// Set on a topic page shown inside Today: a way back to the Today page instead of the title.
    var back: (() -> Void)? = nil
    /// LOCAL PATCH 250: a button at the end of the title's line (Sleep's ⋯), instead of a line of its own.
    var accessory: AnyView? = nil

    @ObservedObject private var selection = HealthDate.shared
    @Environment(\.kernOpenSettings) private var openSettings   // LOCAL PATCH 246
    @State private var picking = false

    var body: some View {
        // LOCAL PATCH 247: the battery left, a big ‹ TODAY › switcher in the middle, the alarm and Settings right;
        // the page's name, except Home's, on a line of its own below.
        VStack(alignment: .leading, spacing: 4) {
            // LOCAL PATCH (Kern 1.1.8): the example data's pill above the bar, on every page that has this bar. As an
            // inset on the tab view or the tab's stack it lay over the bar: these pages do not move for an inset.
            KernExampleInset().padding(.leading, back == nil ? -14 : -6).padding(.trailing, -8)
            ZStack {
                HStack(spacing: 0) {
                    if let back {
                        Button(action: back) {
                            Image(systemName: "chevron.left").font(.kern(.body, .semibold))
                                .frame(width: 34, height: 34)
                                .background(Circle().fill(Color.white.opacity(0.08)))
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.kernPlain)
                        .accessibilityLabel("Back to Home")   // LOCAL PATCH 197
                    }
                    HealthStrapBattery()
                    KernSyncButton()   // LOCAL PATCH 277
                    Spacer(minLength: 4)
                    KernLiveIndicator()   // LOCAL PATCH (Kern 1.1.3)
                    HealthAlarmButton()
                    if let openSettings {
                        Button(action: openSettings) {
                            Image(systemName: "gearshape").font(.kern(.body)).foregroundStyle(Statement.dim)
                                .frame(width: 36, height: 44)
                        }
                        .accessibilityLabel("Settings")
                    }
                }
                KernDaySwitcher(picking: $picking)
            }
            if title != "Home" {
                HStack(alignment: .center, spacing: 8) {
                    Text(title).font(.kern(size: 26, .semibold)).tracking(-0.5)
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    accessory
                }
                .padding(.leading, 10).padding(.top, 2)
            }
        }
        .padding(.leading, back == nil ? 14 : 6).padding(.trailing, 8)
        .sheet(isPresented: $picking) { HealthDatePicker(initial: selection.shown) }
    }

    private var shortDay: String { Self.short(selection.shown) }

    private func dayLabel(_ text: String) -> some View {
        HStack(spacing: 4) {
            Text(text).font(.kern(.subheadline, .medium)).lineLimit(1)
            Image(systemName: "chevron.down").font(.kern(.caption2, .bold))
        }
        .fixedSize()
    }

    static func short(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }
}

/// LOCAL PATCH 247: the day as WHOOP shows it: ‹ TODAY › in a pill. The arrows step a day (the right one only
/// before today), the word opens the calendar; a swipe on the page still changes the day.
struct KernDaySwitcher: View {
    @Binding var picking: Bool
    @ObservedObject private var selection = HealthDate.shared

    private var word: String {
        let calendar = Calendar.current
        if selection.isToday { return String(localized: "Today").uppercased() }
        if calendar.isDateInYesterday(selection.shown) { return String(localized: "Yesterday").uppercased() }
        return selection.shown.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)).uppercased()
    }

    var body: some View {
        HStack(spacing: 0) {
            arrow("chevron.left", enabled: true) { selection.step(-1, entersFromTrailing: false) }
                .accessibilityLabel("Day before")
            Button { picking = true } label: {
                Text(word).font(.kern(.footnote, .bold)).tracking(1.4).lineLimit(1).fixedSize()
                    .foregroundStyle(Statement.text)
                    .padding(.horizontal, 16).frame(height: 34)
                    .background(Capsule().fill(Color.white.opacity(0.12)))
                    .contentShape(Capsule())
            }
            .buttonStyle(.kernPlain)
            .accessibilityLabel(Statement.longDay(selection.shown))
            .accessibilityHint("Choose another day")
            arrow("chevron.right", enabled: !selection.isToday) { selection.step(1, entersFromTrailing: true) }
                .accessibilityLabel("Day after")
        }
        .padding(3)
        .background(Capsule().fill(Color.white.opacity(0.07)))
        .animation(.easeOut(duration: 0.2), value: word)
    }

    private func arrow(_ symbol: String, enabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.kern(.subheadline, .bold))
                .foregroundStyle(enabled ? Statement.text : Statement.dim.opacity(0.4))
                .frame(width: 36, height: 34).contentShape(Rectangle())
        }
        .buttonStyle(.kernPlain)
        .disabled(!enabled)
    }
}

/// Today's page in the night look.
struct KernNightSummary: View {
    let day: StatementDay
    let open: (HealthTopic) -> Void
    /// LOCAL PATCH 242: the + of "Your day" (the sheet the tab bar's + opened) and the Training card's Start.
    var onAdd: () -> Void = {}
    var onStartWorkout: () -> Void = {}

    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    @Environment(\.sleepPresentationStore) private var sceneSleepStore
    @Environment(\.dashboardAppModel) private var appModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var session: ActiveSessionController   // LOCAL PATCH 242: the Training card's Back
    @ObservedObject private var sleepScore = KernSleepScore.shared
    @AppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = EffortScale.hundred.rawValue

    @State private var drawn: CGFloat = 0
    @State private var need: KernSleepNeed.Breakdown?
    @State private var workouts: [KernDayWorkout] = []
    @State private var openWorkout: KernDayWorkout?
    /// LOCAL PATCH 242: today's routines from the plan being followed (the plan alone, not the whole hub).
    @State private var planned: [TrainingRoutine] = []
    @State private var sleepFor: Int?   // LOCAL PATCH 267: the data last read for
    @State private var workoutsFor: String?
    // LOCAL PATCH (Kern 1.1.3): the Strain target's mode and its ways to get there (`KernStrainTarget`).
    @AppStorage(ForgeToday.strainTargetModeKey) private var strainModeRaw = KernStrainTarget.Mode.formula.rawValue
    @AppStorage(ForgeToday.strainWaysKey) private var strainWaysOn = true
    @State private var strainActivities: [KernStrainTarget.Activity] = []
    /// LOCAL PATCH 242: the rings draw in on the first Home of a launch, not again on every change of day
    /// (each day is a new page, `HealthTodayView.pageSeq`).
    private static var drewOnce = false

    // LOCAL PATCH (Kern 1.1.0): Home your way (KernHomeLayout.swift). The sections and tiles come from the saved
    // layout, and the page is shown only once what its sections read has come in (or after a short wait), with
    // the layout's own skeleton until then, so nothing appears, vanishes or pushes the page down while it loads.
    @AppStorage(KernHomeLayout.sectionsKey) private var sectionsRaw = KernHomeLayout.usualSectionsRaw
    @AppStorage(KernHomeLayout.tilesKey) private var tilesRaw = KernHomeLayout.usualTilesRaw
    @ObservedObject private var streaks = KernStreaks.shared
    @State private var ready = false
    /// LOCAL PATCH (Kern 1.1.1): Home is its own editor (`KernHomeEdit`).
    @ObservedObject private var edit = KernHomeEdit.shared
    @AppStorage(KernSkyWeather.enabledKey) private var skyOn = true
    // LOCAL PATCH (Kern 1.1.2): the rest of the page and the weight tile (item 1).
    @AppStorage(KernHomeLayout.weatherLineKey) private var weatherLineOn = true
    @AppStorage(KernHomeLayout.weekStripKey) private var weekStripOn = true
    @AppStorage(KernHomeLayout.syncLineKey) private var syncLineOn = true
    // LOCAL PATCH (Kern 1.1.2): wide tiles and compact cards.
    @AppStorage(KernHomeLayout.wideTilesKey) private var wideRaw = ""
    @AppStorage(KernHomeLayout.compactKey) private var compactRaw = ""
    // LOCAL PATCH (Kern 1.1.2): gauges, ready-made layouts and compact Home.
    @AppStorage(KernHomeLayout.gaugesKey) private var gaugesRaw = KernHomeLayout.usualGaugesRaw
    @AppStorage(KernHomeLayout.gaugesShownKey) private var gaugesShown = true
    @AppStorage(KernHomeLayout.fourthGaugeKey) private var fourthRaw = KernHomeFourthGauge.none.rawValue
    @AppStorage(KernHomeLayout.yoursKey) private var yoursRaw = ""
    @AppStorage(KernHomeLayout.compactModeKey) private var compactMode = false
    // LOCAL PATCH (Kern 1.1.2): saved layouts (item 12) hold the quick actions too, and "Yours" keeps everything.
    @AppStorage(KernHomeLayout.actionsKey) private var actionsRaw = KernHomeLayout.usualActionsRaw
    @AppStorage(KernSavedLayouts.key) private var savedJSON = ""
    @AppStorage(KernSavedLayouts.yoursKey) private var yoursFullJSON = ""
    @AppStorage(DashboardMomentum.Keys.stepGoal) private var stepGoal = 0
    @State private var pickingLayout = false
    // LOCAL PATCH (Kern 1.1.2): Evening Home and the four new sections.
    @AppStorage(KernEveningHome.enabledKey) private var eveningOn = false
    @AppStorage(KernEveningHome.hourKey) private var eveningHour = KernEveningHome.usualHour
    /// The clock Evening Home reads, moved on at each change of window (and on a return to the app).
    @State private var eveningClock = Date()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.kernPush) private var push
    @ObservedObject private var goalTracking = GoalTrackingStore.shared
    @State private var journal: KernHomeJournal?
    @State private var journalFor: String?
    @State private var journalRevision = 0
    @State private var loadReading: KernHomeLoad?
    @State private var loadFor: Int?
    private static var journalCache: (key: String, journal: KernHomeJournal)?
    private static var loadCache: (seq: Int, load: KernHomeLoad)?
    @State private var weight: KernHomeWeight?
    @State private var weightFor: Int?
    private static var weightCache: (seq: Int, weight: KernHomeWeight?)?
    /// The workouts and plan read for a day, by the same key as the read, so a day shown again (or the day
    /// before the one just read, fetched ahead for a swipe back) opens complete instead of growing a card.
    private static var workoutCache: [String: (workouts: [KernDayWorkout], planned: [TrainingRoutine])] = [:]
    /// Tonight's sleep need as last read, by the data change it was read for.
    private static var needCache: (seq: Int, need: KernSleepNeed.Breakdown?)?
    /// The longest Home waits for its reads before it shows what it has.
    private static let readyWait: Duration = .milliseconds(1500)

    private var sections: [KernHomeSection] { KernHomeLayout.sections(sectionsRaw) }
    private var tiles: [KernHomeTile] { KernHomeLayout.tiles(tilesRaw) }
    private var compact: Set<KernHomeSection> { KernHomeLayout.compact(compactRaw) }

    /// Evening Home is in force: today's page, from the picked hour until 4:00, and not while editing (edit mode
    /// edits the usual order).
    private var evening: Bool {
        eveningOn && day.isToday && !edit.on && KernEveningHome.isEvening(eveningClock, startHour: eveningHour)
    }

    /// The sections Home draws now: the saved order, or Sleep first in the evening.
    private var shownSections: [KernHomeSection] { evening ? KernEveningHome.order(sections) : sections }

    /// The weight reading is wanted while the tile or section is on Home, and in edit mode for their previews.
    private var needsWeight: Bool {
        edit.on || (tiles.contains(.weight) && sections.contains(.tiles)) || sections.contains(.weight)
    }
    private var journalKey: String { "\(repo.refreshSeq)|\(journalRevision)|\(Repository.localDayKey(day.dayStart))" }

    private var skeleton: KernHomeSkeleton {
        KernHomeSkeleton(sections: shownSections, tiles: tiles, wide: KernHomeLayout.wide(wideRaw), compact: compact,
                         isToday: day.isToday, gaugesShown: gaugesShown, gaugeCount: gaugeCount,
                         goalCount: KernHomeGoals.weekly(goalTracking).count)
    }

    private var metrics: KernHomeMetrics { KernHomeMetrics(compact: compactMode) }
    private var gaugeOrder: [KernHomeGauge] { KernHomeLayout.gauges(gaugesRaw) }
    private var fourth: KernHomeFourthGauge { KernHomeFourthGauge(rawValue: fourthRaw) ?? .none }
    private var gaugeCount: Int { fourth == .none ? 3 : 4 }

    private var snapshot: KernHomeSnapshot {
        KernHomeSnapshot(sections: sections, tiles: tiles, wide: KernHomeLayout.wide(wideRaw), compact: compact)
    }

    /// Everything a saved layout holds, as Home is now.
    private var full: KernHomeFull {
        KernHomeFull(layout: snapshot.stored, gauges: gaugesRaw, gaugesShown: gaugesShown, fourth: fourthRaw,
                     compactMode: compactMode, actions: actionsRaw)
    }

    /// "Yours": the full one, else the snapshot-only one an earlier test build kept, with the rest as Home has it now.
    private var yoursFull: KernHomeFull? {
        if let stored = KernHomeFull.decode(yoursFullJSON) { return stored }
        guard KernHomeSnapshot(stored: yoursRaw) != nil else { return nil }
        var old = full
        old.layout = yoursRaw
        return old
    }

    /// Keeps Home as it is now as "Yours" before something replaces it, unless it is a ready-made or saved layout
    /// (those can be picked again), so a layout of one's own is never lost to a try.
    private func keepAsYours(before next: KernHomeFull) {
        let current = full
        guard !current.same(as: next), KernHomePreset.matching(snapshot) == nil,
              KernSavedLayouts.matching(current, in: KernSavedLayouts.list(savedJSON)) == nil else { return }
        yoursFullJSON = current.normalized.json
        yoursRaw = snapshot.stored
    }

    /// Puts a saved layout (or "Yours") on Home: everything it holds.
    private func applyFull(_ next: KernHomeFull) {
        guard let layout = next.snapshot else { return }
        keepAsYours(before: next)
        applyLayout(layout, keep: false)
        withAnimation(KernHomeEdit.motion) {
            gaugesRaw = KernHomeLayout.raw(KernHomeLayout.gauges(next.gauges))
            gaugesShown = next.gaugesShown
            fourthRaw = (KernHomeFourthGauge(rawValue: next.fourth) ?? KernHomeFourthGauge.none).rawValue
            compactMode = next.compactMode
            actionsRaw = KernHomeLayout.raw(KernHomeLayout.actions(next.actions))
        }
    }

    /// Puts a ready-made layout on Home: its sections and tiles with their sizes. The rest stays as it is.
    private func applyLayout(_ next: KernHomeSnapshot, keep: Bool = true) {
        if keep {
            var after = full
            after.layout = next.stored
            keepAsYours(before: after)
        }
        withAnimation(KernHomeEdit.motion) {
            sectionsRaw = KernHomeLayout.raw(next.sections)
            tilesRaw = KernHomeLayout.raw(next.tiles)
            wideRaw = KernHomeLayout.raw(KernHomeTile.allCases.filter { next.wide.contains($0) })
            compactRaw = KernHomeLayout.raw(KernHomeSection.allCases.filter { next.compact.contains($0) })
        }
    }

    private func workoutKey(_ dayStart: Date) -> String {
        "\(repo.refreshSeq)|\(dayStart.timeIntervalSince1970)|\(appModel?.lastWorkout?.startTs ?? 0)"
    }

    /// Whether everything the shown sections read has arrived for this page.
    private var contentReady: Bool {
        guard day.loaded else { return false }
        let shown = Set(shownSections)
        if (shown.contains(.training) || shown.contains(.coach)) && workoutsFor == nil { return false }
        if day.isToday && (shown.contains(.sleep) || shown.contains(.coach)) && sleepFor == nil { return false }
        if day.isToday && shown.contains(.streaks) && !streaks.loaded { return false }
        if needsWeight && weightFor == nil { return false }
        if shown.contains(.journal) && journalFor != journalKey { return false }
        if day.isToday && shown.contains(.load) && loadFor == nil { return false }
        if day.isToday && shown.contains(.goals) && goalTracking.lastUpdated == nil { return false }
        if shown.contains(.tiles) {
            if day.isToday && tiles.contains(.sleepDebt) && sleepFor == nil { return false }
        }
        return true
    }

    private var showing: Bool { ready || contentReady }

    var body: some View {
        Group {
            if day.loaded {
                ZStack(alignment: .top) {
                    content
                        .opacity(showing ? 1 : 0)
                        .allowsHitTesting(showing)
                        .accessibilityHidden(!showing)
                    if !showing {
                        skeleton.transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: 0.25), value: showing)
            } else {
                skeleton.transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.25), value: day.loaded)
        .environment(\.kernHomeCompact, compactMode)
        .onChange(of: contentReady) { _, now in if now { ready = true } }
        .onChange(of: showing) { _, now in if now { drawIn() } }
        .task {
            // Never wait for ever: a slow read shows the page without it rather than a grey page.
            try? await Task.sleep(for: Self.readyWait)
            if !Task.isCancelled { ready = true }
        }
    }

    /// LOCAL PATCH 242, 247: the sync line and the three gauges with Effort first, then the sections in the
    /// order the layout keeps them.
    private var content: some View {
        VStack(alignment: .leading, spacing: metrics.gap) {
            if edit.on {
                editBar
                layoutButton
            } else if day.isToday && syncLineOn {
                KernSyncLine().padding(.horizontal, 4)
            }
            if edit.on {
                editGauges
            } else if gaugesShown {
                gauges
            }
            if edit.on {
                if sections.isEmpty {
                    Text("Only the gauges. Add a card from the list below.")
                        .font(.kern(.subheadline)).foregroundStyle(Statement.dim).padding(.horizontal, 4).padding(.top, 8)
                }
                ForEach(Array(sections.enumerated()), id: \.element.id) { index, section in
                    editSection(section, at: index)
                }
                addList
                lookAndDone
            } else {
                ForEach(shownSections) { section in sectionView(section) }
                editHome
            }
        }
        .onAppear {
            applyCaches()
            if showing { drawIn() }
        }
        // LOCAL PATCH 267: read once per change of data, not again on every return to Home.
        .task(id: repo.refreshSeq) {
            if sleepFor == repo.refreshSeq { return }
            await loadSleep()
            if !Task.isCancelled {
                Self.needCache = (repo.refreshSeq, need)
                sleepFor = repo.refreshSeq
            }
        }
        // LOCAL PATCH (Kern 1.1.3): the recent workouts the Strain target's suggestions are made from.
        .task(id: repo.refreshSeq) {
            guard day.isToday, strainWaysOn else { return }
            if let hit = KernStrainActivities.cached(seq: repo.refreshSeq) { strainActivities = hit; return }
            let loaded = await KernStrainActivities.load(repo: repo)
            if !Task.isCancelled { strainActivities = loaded }
        }
        .task(id: workoutKey(day.dayStart)) {
            let key = workoutKey(day.dayStart)
            if workoutsFor == key { return }
            let loaded = await KernDayWorkouts.load(repo: repo, from: day.dayStart)
            let plan = await repo.nativeTrainingPlan()
            guard !Task.isCancelled else { return }
            let routines = TrainingHubModel.routines(in: plan, on: day.dayStart)
            Self.workoutCache[key] = (loaded, routines)
            workouts = loaded
            planned = routines
            workoutsFor = key
            // The day before, ready for a swipe back.
            if let before = Calendar.current.date(byAdding: .day, value: -1, to: day.dayStart) {
                let beforeKey = workoutKey(before)
                if Self.workoutCache[beforeKey] == nil {
                    let earlier = await KernDayWorkouts.load(repo: repo, from: before)
                    if !Task.isCancelled {
                        Self.workoutCache[beforeKey] = (earlier, TrainingHubModel.routines(in: plan, on: before))
                    }
                }
            }
            if Self.workoutCache.count > 40 { Self.workoutCache = Self.workoutCache.filter { $0.key.hasPrefix("\(repo.refreshSeq)|") } }
        }
        // LOCAL PATCH (Kern 1.1.2): the weight tile's reading, only while it or the Weight section is on Home.
        .task(id: "\(repo.refreshSeq)|\(needsWeight)") {
            guard needsWeight else { return }
            if weightFor == repo.refreshSeq { return }
            let read = await KernHomeWeight.load(repo: repo)
            guard !Task.isCancelled else { return }
            Self.weightCache = (repo.refreshSeq, read)
            weight = read
            weightFor = repo.refreshSeq
        }
        // LOCAL PATCH (Kern 1.1.2): the journal and training load sections' reads, only while they are on Home.
        .task(id: "\(journalKey)|\(sections.contains(.journal) || edit.on)") {
            guard sections.contains(.journal) || edit.on else { return }
            let key = journalKey
            if journalFor == key { return }
            let read = await KernHomeJournal.load(repo: repo, dayKey: Repository.localDayKey(day.dayStart))
            guard !Task.isCancelled else { return }
            Self.journalCache = (key, read)
            journal = read
            journalFor = key
        }
        .task(id: "\(repo.refreshSeq)|\((sections.contains(.load) || edit.on) && day.isToday)") {
            guard (sections.contains(.load) || edit.on) && day.isToday else { return }
            if loadFor == repo.refreshSeq { return }
            let read = await KernHomeLoad.load(repo: repo)
            guard !Task.isCancelled else { return }
            Self.loadCache = (repo.refreshSeq, read)
            loadReading = read
            loadFor = repo.refreshSeq
        }
        // Evening Home: move the clock on when the window opens or closes, and on a return to the app.
        .task(id: "\(eveningOn)|\(eveningHour)|\(eveningClock.timeIntervalSince1970)") {
            guard eveningOn else { return }
            let next = KernEveningHome.nextChange(after: eveningClock, startHour: eveningHour)
            let wait = max(1, next.timeIntervalSinceNow + 1)
            try? await Task.sleep(for: .seconds(wait))
            if !Task.isCancelled { withAnimation(KernHomeEdit.motion) { eveningClock = Date() } }
        }
        .onChange(of: scenePhase) { _, phase in if phase == .active { eveningClock = Date() } }
        .onReceive(NotificationCenter.default.publisher(for: .kernJournalChanged)) { _ in journalRevision += 1 }
        .kernWorkoutSheet($openWorkout)
        .sheet(isPresented: $pickingLayout) {
            KernHomePresetPicker(current: snapshot, currentFull: full, yours: yoursFull,
                                 apply: { applyLayout($0) }, applyFull: { applyFull($0) })
        }
    }

    /// What was read for this day and this data before, put in place before the reads run again.
    private func applyCaches() {
        if workoutsFor == nil, let cached = Self.workoutCache[workoutKey(day.dayStart)] {
            workouts = cached.workouts
            planned = cached.planned
            workoutsFor = workoutKey(day.dayStart)
        }
        if weightFor == nil, let cached = Self.weightCache, cached.seq == repo.refreshSeq {
            weight = cached.weight
            weightFor = cached.seq
        }
        if journalFor == nil, let cached = Self.journalCache, cached.key == journalKey {
            journal = cached.journal
            journalFor = cached.key
        }
        if loadFor == nil, let cached = Self.loadCache, cached.seq == repo.refreshSeq {
            loadReading = cached.load
            loadFor = cached.seq
        }
        if sleepFor == nil, let cached = Self.needCache, cached.seq == repo.refreshSeq {
            need = cached.need
            sleepFor = cached.seq
        }
    }

    private func drawIn() {
        if reduceMotion || Self.drewOnce { drawn = 1 } else { withAnimation(.easeOut(duration: 1.2)) { drawn = 1 } }
        Self.drewOnce = true
    }

    private func editLayout() { edit.begin() }

    /// How a section's cards are drawn: on Home, in edit mode (with the tiles' own controls), or as the dimmed
    /// preview of a section not on Home.
    private enum Look { case home, editing, preview }

    @ViewBuilder
    private func sectionView(_ section: KernHomeSection) -> some View {
        switch section {
        case .streaks, .coach: EmptyView()
        case .tiles: sectionTitle("Your tiles", trailing: "Edit") { editLayout() }
        case .vitals: sectionTitle("Vitals", trailing: "›") { open(.vitals) }
        case .rings: sectionTitle(section.title, trailing: "›") { open(.energy) }
        case .sleep where evening: eveningTitle
        case .training, .stressEnergy, .sleep, .heart, .actions: sectionTitle(section.title)
        // LOCAL PATCH (Kern 1.1.2): today-only sections, and the journal only on a day with answers.
        case .goals, .load: if day.isToday { sectionTitle(section.title) }
        case .journal: if journal.map({ !$0.isEmpty }) == true { sectionTitle(section.title) }
        case .weight: sectionTitle(section.title, trailing: "›") { push?(TabRoute.weight) }
        }
        sectionBody(section, .home)
    }

    @ViewBuilder
    private func sectionBody(_ section: KernHomeSection, _ look: Look) -> some View {
        switch section {
        case .streaks:
            // LOCAL PATCH 264: a streak under way, only today's page and only when there is one.
            if look != .home && (!day.isToday || streaks.highlights.isEmpty) {
                editNote(day.isToday ? "No streak is running today. A running streak shows here." : "Streaks show on today's Home.")
            } else if day.isToday {
                KernHomeStreaks()
            }
        case .coach:
            if let coach = coachLine { coachCard(coach) }
            else if look != .home { editNote("Kern's line for the day shows here once the day has a target.") }
        case .tiles:
            KernHomeTiles(day: day, tiles: tiles, open: { open($0) }, edit: editLayout, editing: look == .editing,
                          need: need, weight: weight)
        case .actions:
            KernHomeActions(editing: look == .editing)
        case .rings:
            Button { if KernSwipe.tapAllowed { open(.energy) } } label: { KernHomeRings(rings: day.rings, drawn: drawn) }
                .buttonStyle(.kernPlain)
        case .training:
            trainingCard
        case .stressEnergy:
            KernStressStrip(now: day.now, isToday: day.isToday)
            energyCard
        case .vitals:
            if shownVitals.isEmpty {
                // Kept in its place on a day without vitals, so the sections under it do not move up.
                StatementCard {
                    Text(day.isToday ? "No vitals from last night yet." : "No vitals on record that day.")
                        .font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                }
            } else {
                vitalsTiles(topThree: compact.contains(.vitals))
                vitalsVerdict
            }
        case .sleep:
            if compact.contains(.sleep) { compactSleep } else { sleepCard }
        case .heart:
            if compact.contains(.heart) { compactPulse } else { pulseCard }
        case .goals:
            if day.isToday { KernHomeGoals() }
            else if look != .home { editNote("This week's goals show on today's Home.") }
        case .journal:
            if let journal, !journal.isEmpty { KernHomeJournalCard(journal: journal, isToday: day.isToday) }
            else if look != .home {
                editNote(day.isToday ? "Nothing logged for last night yet." : "Nothing logged that day.")
            }
        case .weight:
            KernHomeWeightCard(weight: weight)
        case .load:
            if day.isToday { KernHomeLoadCard(load: loadReading) }
            else if look != .home { editNote("Training load shows on today's Home.") }
        }
    }

    // MARK: Edit mode (LOCAL PATCH, Kern 1.1.1)

    private var hiddenSections: [KernHomeSection] { KernHomeSection.allCases.filter { !sections.contains($0) } }
    private var isUsualLayout: Bool {
        sections == KernHomeLayout.usualSections && tiles == KernHomeLayout.usualTiles
            && KernHomeLayout.wide(wideRaw).isEmpty && compact.isEmpty
            && gaugeOrder == KernHomeLayout.usualGauges && gaugesShown && fourth == .none
    }

    private func setSections(_ next: [KernHomeSection]) {
        withAnimation(KernHomeEdit.motion) { sectionsRaw = KernHomeLayout.raw(next) }
    }

    private var editBar: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Edit Home").font(.kern(size: 22, .semibold)).tracking(-0.4).accessibilityAddTraits(.isHeader)
                Text("Move or take off a card. Add one from the bottom.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            doneButton(wide: false)
        }
        .padding(.horizontal, 4)
    }

    private func doneButton(wide: Bool) -> some View {
        Button { edit.end() } label: {
            Text("Done").font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.surface)
                .padding(.horizontal, 20).frame(minHeight: wide ? 48 : 38)
                .frame(maxWidth: wide ? .infinity : nil)
                .background(Capsule().fill(Statement.good))
                .contentShape(Capsule())
        }
        .buttonStyle(.kernPlain)
    }

    /// LOCAL PATCH (Kern 1.1.2): "Start from a layout" at the top of edit mode.
    /// LOCAL PATCH (Kern 1.1.2): "Now: Weekdays" while Home matches a saved layout, else the ready-made one.
    private var layoutNow: String {
        if let saved = KernSavedLayouts.matching(full, in: KernSavedLayouts.list(savedJSON)) {
            return String(localized: "Now: \(saved.name)")
        }
        if let preset = KernHomePreset.matching(snapshot) { return String(localized: "Now: \(preset.title)") }
        return String(localized: "Now: your own")
    }

    private var layoutButton: some View {
        Button { pickingLayout = true } label: {
            HStack(spacing: 10) {
                Image(systemName: "square.stack.3d.up.fill").font(.system(size: 14, weight: .semibold))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Start from a layout").font(.kern(.subheadline, .semibold))
                    Text(layoutNow).lineLimit(1)
                        .font(.kern(.caption)).foregroundStyle(Statement.dim)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Statement.faint)
            }
            .foregroundStyle(Statement.accent)
            .padding(.horizontal, 14).frame(minHeight: 52)
            .background(Statement.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.kernPlain)
    }

    /// LOCAL PATCH (Kern 1.1.2): the gauges in edit mode: Show | Hide for all three, arrows under each to move
    /// it, and the fourth goal gauge to pick.
    private var editGauges: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("Gauges").font(.kern(size: 19, .semibold)).tracking(-0.3).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                KernSegment(labels: [String(localized: "Show"), String(localized: "Hide")],
                            selection: Binding(get: { gaugesShown ? 0 : 1 },
                                               set: { value in withAnimation(KernHomeEdit.motion) { gaugesShown = value == 0 } }))
                    .fixedSize()
                    .accessibilityLabel("Gauges")
            }
            .padding(.horizontal, 4).padding(.top, 8)
            VStack(spacing: 10) {
                gauges
                    .allowsHitTesting(false)
                    .opacity(gaugesShown ? 1 : 0.35)
                if gaugesShown {
                    HStack(spacing: 0) {
                        ForEach(Array(gaugeOrder.enumerated()), id: \.element.id) { index, kind in
                            HStack(spacing: 0) {
                                editButton("chevron.left", "Move \(kind.title) earlier", on: index > 0) { moveGauge(index, by: -1) }
                                editButton("chevron.right", "Move \(kind.title) later", on: index < gaugeOrder.count - 1) {
                                    moveGauge(index, by: 1)
                                }
                            }
                            .frame(maxWidth: .infinity)
                        }
                        if fourth != .none {
                            editButton("xmark", "Take the fourth gauge off", on: true, remove: true) {
                                withAnimation(KernHomeEdit.motion) { fourthRaw = KernHomeFourthGauge.none.rawValue }
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                    .padding(.horizontal, 6)
                    StatementCard {
                        Text("FOURTH GAUGE").font(.kern(.caption2, .semibold)).tracking(1).foregroundStyle(Statement.dim)
                        ForEach(KernHomeFourthGauge.allCases) { option in
                            Button {
                                withAnimation(KernHomeEdit.motion) { fourthRaw = option.rawValue }
                            } label: {
                                HStack {
                                    Text(option.title).font(.kern(.subheadline, fourth == option ? .semibold : .regular))
                                        .foregroundStyle(Statement.text)
                                    Spacer(minLength: 8)
                                    if fourth == option {
                                        Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(Statement.good)
                                    }
                                }
                                .frame(minHeight: 36)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.kernPlain)
                            .accessibilityAddTraits(fourth == option ? .isSelected : [])
                        }
                    }
                    Text("Strain, Charge and Sleep move together or hide together: they are Kern's three scores.")
                        .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 4)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Hidden on Home. Tap Show to bring them back.")
                        .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 4)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: KernRadius.card + 6, style: .continuous)
                    .strokeBorder(Statement.dim.opacity(0.35), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
                    .padding(-6)
                    .allowsHitTesting(false)
            )
        }
    }

    private func moveGauge(_ index: Int, by step: Int) {
        var next = gaugeOrder
        next.swapAt(index, index + step)
        withAnimation(KernHomeEdit.motion) { gaugesRaw = KernHomeLayout.raw(next) }
    }

    /// A section on Home in edit mode: its name with up, down and off, over its real cards in a dashed frame
    /// (green for a moment when it was just added).
    private func editSection(_ section: KernHomeSection, at index: Int) -> some View {
        let fresh = edit.fresh == section
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 2) {
                Text(section.title).font(.kern(size: 19, .semibold)).tracking(-0.3).lineLimit(1).minimumScaleFactor(0.8)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                editButton("chevron.up", "Move \(section.title) up", on: index > 0) {
                    var next = sections; next.swapAt(index, index - 1); setSections(next)
                }
                editButton("chevron.down", "Move \(section.title) down", on: index < sections.count - 1) {
                    var next = sections; next.swapAt(index, index + 1); setSections(next)
                }
                editButton("xmark", "Take \(section.title) off Home", on: true, remove: true) {
                    setSections(sections.filter { $0 != section })
                }
            }
            .padding(.horizontal, 4).padding(.top, 8)
            if section.hasCompact {
                // LOCAL PATCH (Kern 1.1.2): Full | Compact (All | Top three for Vitals), item 6.
                KernSegment(labels: section.versionNames, selection: versionBinding(section))
                    .fixedSize()
                    .padding(.horizontal, 4).padding(.top, -6)
                    .accessibilityLabel("\(section.title) version")
            }
            VStack(alignment: .leading, spacing: 12) { sectionBody(section, .editing) }
                .allowsHitTesting(section == .tiles || section == .actions)
                .overlay(
                    RoundedRectangle(cornerRadius: KernRadius.card + 6, style: .continuous)
                        .strokeBorder(fresh ? Statement.good : Statement.dim.opacity(0.35),
                                      style: StrokeStyle(lineWidth: fresh ? 2 : 1.2, dash: fresh ? [] : [5, 4]))
                        .padding(-6)
                        .allowsHitTesting(false)
                )
        }
    }

    private func versionBinding(_ section: KernHomeSection) -> Binding<Int> {
        Binding(get: { compact.contains(section) ? 1 : 0 },
                set: { value in
                    var next = compact
                    if value == 1 { next.insert(section) } else { next.remove(section) }
                    withAnimation(KernHomeEdit.motion) {
                        compactRaw = KernHomeLayout.raw(KernHomeSection.allCases.filter { next.contains($0) })
                    }
                })
    }

    private func editButton(_ symbol: String, _ label: String, on: Bool, remove: Bool = false,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .bold))
                .foregroundStyle(remove ? Statement.text : (on ? Statement.text : Statement.faint))
                .frame(width: 30, height: 30)
                .background(Circle().fill(remove ? Statement.heart : Statement.raised))
                .frame(width: 40, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.kernPlain)
        .disabled(!on)
        .accessibilityLabel(label)
    }

    /// The sections not on Home, each drawn as it would be, dimmed, under its name and a green plus.
    @ViewBuilder
    private var addList: some View {
        if !hiddenSections.isEmpty {
            sectionTitle("Add to Home")
            ForEach(hiddenSections) { section in
                Button {
                    setSections(sections + [section])
                    edit.mark(section)
                } label: {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 12) {
                            Image(systemName: "plus").font(.system(size: 13, weight: .heavy)).foregroundStyle(Statement.surface)
                                .frame(width: 28, height: 28).background(Circle().fill(Statement.good))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(section.title).font(.kern(.body, .semibold)).foregroundStyle(Statement.text)
                                Text(section.detail).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 4)
                        }
                        VStack(alignment: .leading, spacing: 12) { sectionBody(section, .preview) }
                            .opacity(0.5)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: KernRadius.card + 4, style: .continuous)
                        .strokeBorder(Statement.dim.opacity(0.35), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4])))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.kernPlain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Add \(section.title) to Home")
                .accessibilityHint(section.detail)
            }
        }
    }

    /// Under the cards: the weather sky, the way back to Kern's own Home, and Done.
    @ViewBuilder
    private var lookAndDone: some View {
        sectionTitle("Look")
        StatementCard {
            KernSettingsToggle(title: "Weather sky",
                               detail: "The sky behind Home shows the weather where you are. Your place is read once a day, to about a kilometre, and sent to Open-Meteo.",
                               isOn: $skyOn)
            if skyOn {
                StatementRule()
                KernSettingsToggle(title: "Weather line", detail: "The temperature and sky in words, under the top bar", isOn: $weatherLineOn)
            }
            StatementRule()
            KernSettingsToggle(title: "Week strip", detail: "The seven days with their Charge. Swiping between days works without it.",
                               isOn: $weekStripOn)
            StatementRule()
            KernSettingsToggle(title: "Sync line", detail: "\"Up to date\" and when the strap last synced", isOn: $syncLineOn)
            StatementRule()
            // LOCAL PATCH (Kern 1.1.2): item 9.
            KernSettingsToggle(title: "Compact Home", detail: "Smaller gauges, shorter tiles and less space between cards. Text keeps your size.",
                               isOn: Binding(get: { compactMode }, set: { on in withAnimation(KernHomeEdit.motion) { compactMode = on } }))
            StatementRule()
            // LOCAL PATCH (Kern 1.1.2): item 10.
            KernSettingsToggle(title: "Evening Home",
                               detail: "From the hour below until 4:00, Sleep comes first on today's Home.",
                               isOn: $eveningOn)
            if eveningOn {
                HStack {
                    Text("From").font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                    Spacer(minLength: 8)
                    KernSegment(labels: KernEveningHome.hours.map { "\($0)" },
                                selection: Binding(get: { KernEveningHome.hours.firstIndex(of: eveningHour) ?? 2 },
                                                   set: { eveningHour = KernEveningHome.hours[$0] }))
                        .fixedSize()
                        .accessibilityLabel("Evening Home starts at")
                }
                .padding(.vertical, 4)
            }
        }
        if !isUsualLayout {
            Button {
                withAnimation(KernHomeEdit.motion) {
                    sectionsRaw = KernHomeLayout.usualSectionsRaw
                    tilesRaw = KernHomeLayout.usualTilesRaw
                    wideRaw = ""
                    compactRaw = ""
                    gaugesRaw = KernHomeLayout.usualGaugesRaw
                    gaugesShown = true
                    fourthRaw = KernHomeFourthGauge.none.rawValue
                }
            } label: {
                Text("Back to Kern's Home")
                    .font(.kern(.subheadline, .semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(Statement.accent)
                    .background(Statement.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous))
            }
            .buttonStyle(.kernPlain)
            .padding(.top, 4)
        }
        doneButton(wide: true).padding(.top, 4)
    }

    private func editNote(_ text: String) -> some View {
        StatementCard {
            Text(text).font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var editHome: some View {
        Button(action: editLayout) {
            Label("Edit Home", systemImage: "slider.horizontal.3")
                .font(.kern(.footnote, .semibold)).foregroundStyle(Statement.dim)
                .padding(.horizontal, 14).frame(minHeight: 36)
                .background(Capsule().fill(Statement.raised.opacity(0.6)))
                .contentShape(Capsule())
        }
        .buttonStyle(.kernPlain)
        .frame(maxWidth: .infinity)
        .padding(.top, 6)
        .accessibilityHint("Choose what Home shows and in which order")
    }

    // MARK: Gauges

    private var sleepOpen: Bool { day.isToday && day.nightOpen && day.night != nil }

    private var effortText: String {
        guard let effort = day.effort else { return "–" }
        let scale = UnitPrefs.resolveEffortScale(effortScaleRaw)
        return String(format: scale == .whoop ? "%.1f" : "%.0f", locale: .current, UnitFormatter.effortValue(effort, scale: scale))
    }

    /// The night's band in the sleep score's own words, only while the ring shows that score.
    private var sleepWord: String? {
        guard let night = day.night, let rest = day.rest else { return nil }
        if sleepOpen { return "Not final yet" }
        let result = sleepScore.result(for: night)
        return result.total == Int(rest.rounded()) ? result.band : nil
    }

    /// Where the day's Effort stands against the target Charge set, as the Charge page words it.
    private var effortWord: String? {
        guard let effort = day.effort, day.chargeCaption == nil,
              let target = ForgeToday.effortTargetStored(charge: day.charge) else { return nil }
        switch ForgeToday.position(effortStored: effort, target: target) {
        case .below: return "Under target"
        case .inside: return "On target"
        case .above: return "Over target"
        }
    }

    private var gauges: some View {
        // LOCAL PATCH 242: Effort first, the day's focus; it opens Energy, where the day's effort is drawn.
        // LOCAL PATCH (Kern 1.1.2): in the saved order, with the fourth goal gauge when one is picked (item 7).
        HStack(alignment: .top, spacing: 0) {
            ForEach(gaugeOrder) { kind in score(kind) }
            if fourth != .none { goalGauge }
        }
        .padding(.horizontal, 6).padding(.top, metrics.gaugeTop).padding(.bottom, metrics.gaugeBottom)
        .kernPane()
    }

    @ViewBuilder
    private func score(_ kind: KernHomeGauge) -> some View {
        switch kind {
        case .strain:
            gauge("Strain", "flame", day.effort, effortText, KernSoft.effort, effortWord, .energy)
        case .charge:
            gauge("Charge", "bolt", todayCharge, todayCharge.map { String(Int($0.rounded())) } ?? "–", KernSoft.charge,
                  todayCharge.map(KernSoft.chargeWord) ?? chargeWaiting, .charge, glow: true)
        case .sleep:
            gauge(sleepOpen ? "Sleep so far" : "Sleep", "moon", day.rest, day.rest.map { String(Int($0.rounded())) } ?? "–",
                  KernSoft.sleep.map { $0.opacity(sleepOpen ? 0.5 : 1) }, sleepWord, .sleep)
        }
    }

    /// The fourth gauge: today's steps, Move or Exercise against its goal, as a percentage of the ring (0 to 100).
    @ViewBuilder
    private var goalGauge: some View {
        switch fourth {
        case .none:
            EmptyView()
        case .stepGoal:
            let steps = day.steps ?? 0
            gauge("Steps", "figure.walk", stepGoal > 0 ? min(100, Double(steps) / Double(stepGoal) * 100) : nil,
                  day.steps.map(Self.shortCount) ?? "–", [Statement.good.opacity(0.6), Statement.good],
                  stepGoal > 0 ? "of \(Self.shortCount(stepGoal))" : "No goal set", .energy)
        case .move:
            let rings = day.rings
            gauge("Move", "flame.fill", rings.map { min(100, $0.moveFraction * 100) },
                  rings.map { String(Int($0.moveKcal.rounded())) } ?? "–",
                  [KernRingGoals.moveColor.opacity(0.6), KernRingGoals.moveColor],
                  rings.map { "of \(Int($0.goals.moveKcal.rounded())) kcal" }, .energy)
        case .exercise:
            let rings = day.rings
            gauge("Exercise", "stopwatch.fill", rings.map { min(100, $0.exerciseFraction * 100) },
                  rings.map { "\($0.exerciseMinutes)" } ?? "–",
                  [KernRingGoals.exerciseColor.opacity(0.6), KernRingGoals.exerciseColor],
                  rings.map { "of \($0.goals.exerciseMinutes) min" }, .energy)
        }
    }

    /// 6,412 → "6.4k" on a gauge, where four figures do not fit.
    static func shortCount(_ count: Int) -> String {
        count < 1000 ? "\(count)" : (Double(count) / 1000).formatted(.number.precision(.fractionLength(count < 10_000 ? 1 : 0))) + "k"
    }

    /// LOCAL PATCH 249: today's gauge shows only today's own Charge. Before tonight's sleep is scored the store
    /// carries the last night's figure (with its "Night into …" caption, which the gauge has no room for), and
    /// a number with no date under TODAY reads as today's. The Charge page still shows that night with its date.
    private var todayCharge: Double? { day.isToday && day.chargeCaption != nil ? nil : day.charge }
    private var chargeWaiting: String? { day.isToday && day.charge != nil ? "No sleep yet" : nil }

    private func gauge(_ label: String, _ icon: String, _ value: Double?, _ text: String, _ colors: [Color],
                       _ word: String?, _ topic: HealthTopic, glow: Bool = false) -> some View {
        Button { if KernSwipe.tapAllowed { open(topic) } } label: {
            VStack(spacing: 3) {
                KernGauge(fraction: value.map { $0 / 100 * Double(drawn) }, value: text, color: colors[0], colors: colors,
                          diameter: metrics.gaugeDiameter(count: gaugeCount), lineWidth: metrics.gaugeLine(count: gaugeCount),
                          glow: glow)
                    .padding(.bottom, 5)
                HStack(spacing: 4) {
                    Image(systemName: icon).font(.system(size: 11, weight: .semibold)).foregroundStyle(colors[0])
                    Text(label).font(.kern(.footnote, .semibold)).foregroundStyle(Statement.text)
                }
                .lineLimit(1).minimumScaleFactor(0.8)
                Text(word ?? " ").font(.kern(.caption)).foregroundStyle(Statement.dim).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.kernPlain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) \(text)" + (word.map { ", \($0)" } ?? ""))
        .accessibilityHint("Opens \(topic.title)")
    }

    // MARK: Training (LOCAL PATCH 242)

    /// Today's Effort target, while today's Charge is its own (not carried, not calibrating).
    private var effortTarget: ClosedRange<Double>? {
        guard day.isToday, day.chargeCaption == nil else { return nil }
        return ForgeToday.effortTargetStored(charge: day.charge)
    }

    /// LOCAL PATCH (Kern 1.1.3): whether today's target is the wearer's own (`KernStrainTarget`).
    private var personalTarget: Bool {
        _ = strainModeRaw   // re-read when the mode changes
        guard day.isToday, day.chargeCaption == nil else { return false }
        return ForgeToday.strainTarget(charge: day.charge)?.personal != nil
    }

    /// LOCAL PATCH (Kern 1.1.3): ways to reach today's target, while below it.
    private var strainWays: [KernStrainTarget.Way] {
        guard strainWaysOn, day.isToday, let target = effortTarget else { return [] }
        return KernStrainTarget.ways(current: day.effort ?? 0, targetLow: target.lowerBound, recent: strainActivities)
    }

    private var trainingHeadline: String {
        if day.isToday, day.chargeCaption == nil, let charge = day.charge {
            let advice = KernChargePlan.advice(charge: charge)
            return advice.prefix(1).uppercased() + advice.dropFirst()
        }
        if day.isToday { return "Your training today" }
        return workouts.isEmpty ? "No workouts that day" : "Training that day"
    }

    /// Where today's Effort stands against the target, in words. Nothing without both.
    private var effortLine: String? {
        guard let target = effortTarget, let effort = day.effort else { return nil }
        let scale = UnitPrefs.resolveEffortScale(effortScaleRaw)
        switch ForgeToday.position(effortStored: effort, target: target) {
        case .below:
            let gap = UnitFormatter.effortValue(target.lowerBound - effort, scale: scale)
            let text = scale == .whoop ? String(format: "%.1f", gap) : String(Int(gap.rounded(.up)))
            return "\(text) to go to reach your target"
        case .inside: return "In your target. More is optional today"
        case .above: return "Past your target. Anything more adds to tomorrow's need"
        }
    }

    private var running: Bool { appModel?.activeWorkout != nil || session.hasLiveSession }

    private var trainingCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center) {
                Text(day.isToday ? "Today" : "That day").font(.kern(.footnote, .semibold)).foregroundStyle(Statement.dim)   // LOCAL PATCH 247: the section above names it
                Spacer(minLength: 8)
                if day.isToday {
                    Button(action: onAdd) {
                        Image(systemName: "plus").font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Statement.ground)
                            .frame(width: 28, height: 28)
                            .background(Statement.text, in: Circle())
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.kernPlain)
                    .padding(.vertical, -8).padding(.trailing, -8)
                    .accessibilityLabel("Add a workout, weight or journal")
                }
            }
            if coachLine == nil || !sections.contains(.coach) {   // LOCAL PATCH 247: today's headline went up into the coaching line (LOCAL PATCH: unless the coach line is off Home)
                Text(trainingHeadline).font(.kern(size: 21, .semibold)).tracking(-0.3).lineLimit(2)
            }
            if let target = effortTarget {
                KernEffortTargetBar(effort: day.effort, target: target, drawn: drawn)
                    .frame(height: 10)
                    .padding(.top, 2)
                HStack(alignment: .firstTextBaseline) {
                    Text("Strain \(effortText)").font(.kern(.footnote, .semibold)).monospacedDigit()
                    Spacer(minLength: 8)
                    let text = ForgeToday.targetText(target, scale: UnitPrefs.resolveEffortScale(effortScaleRaw))
                    // LOCAL PATCH (Kern 1.1.3): a personal target says so.
                    if personalTarget { KernPersonalTag() }
                    Text("\(personalTarget ? "your target" : "target") \(text.low) – \(text.high)").font(.kern(.footnote)).monospacedDigit()
                        .foregroundStyle(Statement.dim)
                }
                if let effortLine {
                    Text(effortLine).font(.kern(.subheadline)).foregroundStyle(Statement.body)
                        .fixedSize(horizontal: false, vertical: true)
                }
                // LOCAL PATCH (Kern 1.1.3): ways to get there, from the wearer's own recent workouts.
                if !strainWays.isEmpty {
                    StatementRule()
                    KernStrainWays(ways: strainWays, scale: UnitPrefs.resolveEffortScale(effortScaleRaw),
                                   why: push.map { p in { p(KernSettingsRoute.strainTargetWhy) } })
                }
            }
            if day.isToday, !planned.isEmpty {
                let title = planned.map(\.title).joined(separator: " + ")
                let minutes = planned.reduce(0) { $0 + SessionEstimate.minutes($1) }
                StatementRule()
                KernRow(label: "Planned", detail: title) {
                    Text("\(minutes) min").font(.kern(.footnote)).monospacedDigit().foregroundStyle(Statement.dim)
                }
            }
            if !workouts.isEmpty {
                StatementRule()
                ForEach(Array(workouts.prefix(3).enumerated()), id: \.element.id) { index, item in
                    if index > 0 { StatementRule() }
                    Button { openWorkout = item } label: { KernWorkoutListRow(item: item, dim: Statement.dim) }
                        .buttonStyle(.kernPlain)
                }
                if workouts.count > 3 {
                    Text("and \(workouts.count - 3) more on Workouts").font(.kern(.caption)).foregroundStyle(Statement.dim)
                }
            } else if !day.isToday {
                Text("No workouts recorded that day.").font(.kern(.subheadline)).foregroundStyle(Statement.dim)
            }
            if day.isToday {
                Button {
                    if running { session.present() } else { onStartWorkout() }
                } label: {
                    Label(running ? "Back to your workout" : (planned.isEmpty ? "Start a workout" : "Start \(planned[0].title)"),
                          systemImage: running ? "arrow.uturn.left" : "play.fill")
                }
                .buttonStyle(KernButtonStyle(tint: Statement.energy))
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .kernPane(cornerRadius: KernRadius.card)
    }

    // MARK: Coaching, sections, energy, vitals, heart (LOCAL PATCH 247)

    /// Today in one sentence: Charge's advice, the Strain target and what is planned, and tonight's bedtime.
    /// The target and the bedtime are the same values the Training and Sleep cards show (`effortTarget`,
    /// `bedtime`), read through the same properties. Nil for an earlier day or without today's own Charge.
    private var coachLine: (head: String, rest: String)? {
        guard let target = effortTarget else { return nil }
        let text = ForgeToday.targetText(target, scale: UnitPrefs.resolveEffortScale(effortScaleRaw))
        var rest = "Reach a Strain of \(text.low) to \(text.high)"
        if !planned.isEmpty { rest += " with \(planned.map(\.title).joined(separator: " + "))" }
        let owed = need.map(\.debtMin).flatMap { $0 >= 15 ? Statement.duration(minutes: $0) : nil }
        if let plan = bedtime {
            rest += ", then aim for bed by \(Statement.clock(plan.bedtime))" + (owed.map { " (\($0) of sleep owed)" } ?? "") + "."
        } else {
            rest += "." + (owed.map { " You owe \($0) of sleep." } ?? "")
        }
        return (trainingHeadline, rest)
    }

    private func coachCard(_ line: (head: String, rest: String)) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("TODAY").font(.kern(.caption2, .bold)).tracking(1.2).foregroundStyle(Statement.good)
            (Text(line.head + ". ").font(.kern(.body, .semibold)) + Text(line.rest).font(.kern(.body)).foregroundColor(Statement.body))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: KernRadius.card, style: .continuous)
                .fill(LinearGradient(colors: [Statement.good.opacity(0.16), Statement.energy.opacity(0.10)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
        )
        .overlay(RoundedRectangle(cornerRadius: KernRadius.card, style: .continuous).stroke(Color.white.opacity(0.06), lineWidth: 1))
        .accessibilityElement(children: .combine)
    }

    /// LOCAL PATCH (Kern 1.1.2): Sleep's heading while Evening Home is in force, saying so (item 10).
    private var eveningTitle: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Sleep").font(.kern(size: 19, .semibold)).tracking(-0.3).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            Label("Evening layout · from \(String(format: "%02d:00", eveningHour))", systemImage: "moon.stars.fill")
                .font(.kern(.caption, .medium)).foregroundStyle(Statement.sleep).labelStyle(.titleAndIcon)
        }
        .padding(.horizontal, 4).padding(.top, 8)
    }

    private func sectionTitle(_ text: String, trailing: String? = nil, action: (() -> Void)? = nil) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(text).font(.kern(size: 19, .semibold)).tracking(-0.3).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let trailing, let action {
                Button(action: action) { Text(trailing).font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.dim) }
                    .buttonStyle(.kernPlain)
            }
        }
        .padding(.horizontal, 4).padding(.top, 8)
    }

    private var energyCard: some View {
        let goal = day.rings?.goals.moveKcal
        let fraction = goal.flatMap { goal in day.active.map { min(1, max(0, $0 / max(goal, 1))) } }
        return Button { if KernSwipe.tapAllowed { open(.energy) } } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Image(systemName: "bolt.fill").font(.system(size: 15, weight: .bold)).foregroundStyle(Statement.good)
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Statement.raised)
                            if let fraction, fraction > 0 {
                                Capsule().fill(LinearGradient(colors: KernSoft.charge, startPoint: .leading, endPoint: .trailing))
                                    .frame(width: max(8, proxy.size.width * CGFloat(fraction) * drawn))
                            }
                        }
                    }
                    .frame(height: 10)
                    Text(day.total.map { "\(Statement.whole($0)) kcal" } ?? "– kcal").font(.kern(.subheadline, .semibold)).monospacedDigit()
                }
                Text(energyDetail).font(.kern(.footnote)).foregroundStyle(Statement.dim).lineLimit(1).minimumScaleFactor(0.8)
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .kernPane(cornerRadius: KernRadius.card)
        }
        .buttonStyle(.kernPlain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Energy, \(Statement.whole(day.total)) kilocalories, \(energyDetail)")
        .accessibilityHint("Opens Energy")
    }

    private var energyDetail: String {
        var parts: [String] = []
        if let active = day.active { parts.append("\(Statement.whole(active)) active") }
        if let resting = day.resting { parts.append("\(Statement.whole(resting)) resting") }
        if let goal = day.rings?.goals.moveKcal { parts.append("Move goal \(Statement.whole(goal))") }
        return parts.isEmpty ? "No energy figures yet" : parts.joined(separator: " · ")
    }

    /// The vitals with a reading, in the Vitals page's order (raw sensor counts left out).
    private var shownVitals: [BodyVitalReading] {
        day.vitals.filter { $0.value != nil && !$0.key.hasPrefix("spo2raw") && !$0.key.hasPrefix("spo2_") }
    }

    /// LOCAL PATCH (Kern 1.1.2): "Top three" draws the first three across the card, without the scroll.
    @ViewBuilder
    private func vitalsTiles(topThree: Bool) -> some View {
        if topThree {
            HStack(spacing: 8) {
                ForEach(shownVitals.prefix(3)) { reading in
                    Button { if KernSwipe.tapAllowed { open(.vitals) } } label: { vitalTile(reading, width: nil) }
                        .buttonStyle(.kernPlain)
                }
            }
        } else {
            vitalsScroll
        }
    }

    private var vitalsScroll: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(shownVitals) { reading in
                    Button { if KernSwipe.tapAllowed { open(.vitals) } } label: { vitalTile(reading) }
                        .buttonStyle(.kernPlain)
                }
            }
            .padding(.horizontal, 2)
        }
        .scrollClipDisabled()
    }

    private func vitalTile(_ reading: BodyVitalReading, width: CGFloat? = 112) -> some View {
        let tint: Color = reading.banding.band == .inRange ? Statement.good
            : reading.banding.band == .outOfRange ? KernSoft.amber : Statement.faint
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(reading.label).font(.kern(.caption, .semibold)).foregroundStyle(Statement.dim).lineLimit(1)
                Spacer(minLength: 4)
                Circle().fill(tint).frame(width: 7, height: 7)
            }
            Text(reading.value.map(reading.format) ?? "–").font(.kern(size: 22, .semibold)).tracking(-0.4).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(reading.unit).font(.kern(.caption2)).foregroundStyle(Statement.dim).lineLimit(1)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(width: width, alignment: .leading)
        .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
        .kernPane(cornerRadius: KernRadius.small)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(reading.label) \(reading.value.map(reading.format) ?? "none") \(reading.unit)"
                            + (reading.banding.band == .outOfRange ? ", outside your normal range" : ""))
    }

    private var vitalsVerdict: some View {
        let outside = shownVitals.filter { $0.banding.band == .outOfRange }
        let ok = outside.isEmpty
        return HStack(spacing: 8) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
            Text(ok ? "All vitals are within your normal range."
                    : "Outside your normal range: \(outside.map(\.label).joined(separator: ", ")).")
                .font(.kern(.footnote, .medium)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .foregroundStyle(ok ? Statement.good : KernSoft.amber)
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: KernRadius.small, style: .continuous)
            .fill((ok ? Statement.good : KernSoft.amber).opacity(0.10)))
    }

    private var pulseCard: some View {
        Button { if KernSwipe.tapAllowed { open(.heart) } } label: {
            VStack(alignment: .leading, spacing: 6) {
                KernEyebrow(text: day.isToday ? "Pulse today" : "Pulse", trailing: pulseDetail, icon: "heart.fill", tint: Statement.heart)
                KernPulseCurve(buckets: day.hr, dayStart: day.dayStart, drawn: drawn, color: Statement.heart)
                    .frame(height: 64)
                StatementDayAxis()
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .kernPane(cornerRadius: KernRadius.card)
        }
        .buttonStyle(.kernPlain)
        .accessibilityHint("Opens Heart")
    }

    /// LOCAL PATCH (Kern 1.1.2): Heart in one line.
    private var compactPulse: some View {
        Button { if KernSwipe.tapAllowed { open(.heart) } } label: {
            KernHomeCompact(symbol: "heart.fill", tint: Statement.heart,
                            value: day.latestHr.map { "\($0) bpm" } ?? "–",
                            word: day.latestHr == nil ? (day.isToday ? "No pulse yet" : "No pulse on record")
                                                     : (day.isToday ? "latest" : "last that day"),
                            detail: pulseDetail)
        }
        .buttonStyle(.kernPlain)
        .accessibilityHint("Opens Heart")
    }

    private var pulseDetail: String? {
        var parts: [String] = []
        if let resting = day.restingHr { parts.append("resting \(resting)") }
        if let low = day.hrLow, let high = day.hrHigh { parts.append("\(low)–\(high) bpm") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    // MARK: Sleep (LOCAL PATCH 242: last night and tonight in one card)

    /// The bedtime the Summary's Tonight card gave, moved earlier after low mornings.
    private var bedtime: KernBedtime.Plan? {
        guard day.isToday, let needMinutes = need?.totalMin else { return nil }
        let minutes = sleepScore.bedtimes.suffix(13).map { KernSleepScore.minutesOfDay($0.onset) }
        let average = minutes.count >= 3 ? AppleStyleSleepScore.circularMean(minutes) : nil
        return KernBedtime.applyingCharge(
            KernBedtime.upcoming(model: appModel, needMinutes: needMinutes, averageBedtimeMinutes: average),
            charges: KernBedtime.recentCharges(repo.days)).first
    }

    private var nightWord: String {
        if day.night == nil { return day.isToday ? "No night yet" : "No night on record" }
        if sleepOpen { return "Night not final yet" }
        guard let rest = day.rest else { return "Night recorded" }
        return rest >= 85 ? "Great night" : rest >= 70 ? "Good night" : rest >= 55 ? "Fair night" : "Rough night"
    }

    private var tonightMeta: String? {
        var meta: [String] = []
        if let plan = bedtime, plan.earlierForCharge > 0 { meta.append("\(plan.earlierForCharge) min earlier, Charge has been low") }
        if let debt = need?.debtMin { meta.append(debt < 1 ? "No sleep owed" : "\(Statement.duration(minutes: debt)) owed") }
        return meta.isEmpty ? nil : meta.joined(separator: " · ")
    }

    private var sleepCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { if KernSwipe.tapAllowed { open(.sleep) } } label: {
                VStack(alignment: .leading, spacing: 8) {
                    KernEyebrow(text: day.isToday ? "Sleep · last night" : "Sleep · the night", trailing: nightSpan.map { $0 + " ›" },
                                icon: "moon", tint: Statement.sleep)
                    if let night = day.night {
                        HStack(alignment: .firstTextBaseline) {
                            KernFigure(parts: KernFigure.duration(minutes: night.stages.asleep), size: 30)
                            Spacer(minLength: 8)
                            Text(nightWord).font(.kern(.footnote, .semibold)).foregroundStyle(Statement.dim)
                        }
                        KernMiniNight(night: night).padding(.top, 4)
                    } else {
                        Text(day.isToday ? "No night recorded yet." : "No night on record.")
                            .font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                    }
                }
                .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, day.isToday ? 12 : 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.kernPlain)
            .accessibilityHint("Opens Sleep")
            if day.isToday {
                StatementRule().padding(.horizontal, 16)
                KernTonightRow(bedtime: bedtime.map { Statement.clock($0.bedtime) },
                               need: need.map { Statement.duration(minutes: $0.totalMin) },
                               meta: tonightMeta)
            }
        }
        .kernPane(cornerRadius: KernRadius.card)
    }

    /// LOCAL PATCH (Kern 1.1.2): Sleep in one line, with tonight's bedtime on today.
    private var compactSleep: some View {
        Button { if KernSwipe.tapAllowed { open(.sleep) } } label: {
            KernHomeCompact(symbol: "moon.fill", tint: Statement.sleep,
                            value: day.night.map { Statement.duration(minutes: Double($0.stages.asleep)) } ?? "–",
                            word: nightWord,
                            detail: day.isToday ? bedtime.map { "Bed \(Statement.clock($0.bedtime)) tonight" } : nightSpan)
        }
        .buttonStyle(.kernPlain)
        .accessibilityHint("Opens Sleep")
    }

    private var nightSpan: String? {
        guard let night = day.night else { return nil }
        let slept = night.realSegments ?? night.intervals
        let end = slept.last.map { night.onsetDate.addingTimeInterval($0.end) }
            ?? Date(timeIntervalSince1970: TimeInterval(night.session.endTs))
        return "\(Statement.clock(night.onsetDate)) – \(Statement.clock(end))"
    }

    private func loadSleep() async {
        await sleepScore.refresh()
        // LOCAL PATCH 242: today's Effort as this page already read it, so the raw heart rate is not read twice.
        need = await KernNeed.tonight(repo: repo, profile: profile, sleepStore: sceneSleepStore ?? repo.sleepPresentation,
                                      effort: day.isToday ? .some(day.effort) : .none)
    }
}

/// LOCAL PATCH 242: Effort against today's target on one bar: the target shaded, today's Effort filled.
struct KernEffortTargetBar: View {
    let effort: Double?
    let target: ClosedRange<Double>
    var drawn: CGFloat = 1

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let x = { (v: Double) in CGFloat(min(100, max(0, v)) / 100) * w }
            ZStack(alignment: .leading) {
                Capsule().fill(Statement.raised)
                Capsule().fill(Statement.energy.opacity(0.28))
                    .frame(width: max(4, x(target.upperBound) - x(target.lowerBound)))
                    .offset(x: x(target.lowerBound))
                if let effort, effort > 0 {
                    Capsule().fill(LinearGradient(colors: KernSoft.effort, startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(6, x(effort) * drawn))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// LOCAL PATCH 242: tonight's bed and the next alarm, under last night. The alarm half opens the Alarm page (it
/// left the top bar); its time comes from `KernNightAlarmHero.nextFire`, the Alarm page's own resolver.
struct KernTonightRow: View {
    let bedtime: String?
    let need: String?
    let meta: String?

    // LOCAL PATCH (Kern 1.1.5): read, not watched. It publishes with every heartbeat and nothing here shows that (KernWatch).
    private var model: AppModel { KernWatched.model }
    @EnvironmentObject private var behavior: BehaviorStore
    @Environment(\.kernPush) private var push
    @State private var editing = false
    @AppStorage(AlarmActions.onceAtKey) private var onceAtWatch = 0
    @AppStorage("windDown.perDayWakeMinutes") private var overridesWatch: Data?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("TONIGHT").font(.kern(.caption2, .semibold)).tracking(1).foregroundStyle(Statement.dim)
                Text(bedtime.map { "In bed by \($0)" } ?? "Bedtime not known yet").font(.kern(.body, .semibold))
                if let need { Text("for \(need)").font(.kern(.caption)).foregroundStyle(Statement.dim) }
                if let meta { Text(meta).font(.kern(.caption)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button { if let push { push(KernSettingsRoute.alarm) } else { editing = true } } label: {
                TimelineView(.periodic(from: .now, by: 60)) { tick in
                    let _ = (onceAtWatch, overridesWatch)
                    let fire = KernNightAlarmHero.nextFire(model: model, behavior: behavior, now: tick.date)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("ALARM").font(.kern(.caption2, .semibold)).tracking(1).foregroundStyle(Statement.dim)
                        Text(fire.map { Statement.clock($0) } ?? "Off").font(.kern(.body, .semibold)).monospacedDigit()
                            .foregroundStyle(fire == nil ? Statement.dim : Statement.text)
                        Text(fire.map { NextStrapAlarm.shortLabel(for: $0, now: tick.date) } ?? "Tap to set")
                            .font(.kern(.caption)).foregroundStyle(Statement.dim)
                    }
                }
                .frame(minWidth: 88, minHeight: 44, alignment: .trailing)
                .contentShape(Rectangle())
            }
            .buttonStyle(.kernPlain)
            .accessibilityHint("Opens the alarm")
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .sheet(isPresented: $editing) { HealthAlarmEditor() }
    }
}

/// LOCAL PATCH 242: whether the strap's data is current, as one line on Home. Its own leaf with its own minute
/// tick, so the strap's live updates redraw this line and not the page.
struct KernSyncLine: View {
    // LOCAL PATCH (Kern 1.1.5): redraws when what it shows changes, not with every heartbeat (KernWatch).
    @StateObject private var liveWatch = KernWatched.live { [$0.connected, $0.backfilling, $0.historyPendingSync, $0.lastSyncError, $0.lastSyncedAt] }
    private var live: LiveState { liveWatch.object }
    /// LOCAL PATCH (Kern 1.1.4): notices not yet seen, shown as "2 new ›" at the end of this line. Nothing new,
    /// nothing shown.
    @State private var unseen = 0

    var body: some View {
        HStack(spacing: 8) {
            TimelineView(.periodic(from: .now, by: 60)) { tick in
                let state = Self.state(live: live, now: tick.date)
                HStack(spacing: 7) {
                    Circle().fill(state.color).frame(width: 7, height: 7)
                    Text(state.title).font(.kern(.footnote, .semibold)).foregroundStyle(Statement.text)
                    if let detail = state.detail {
                        Text("· \(detail)").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                    }
                }
                .lineLimit(1).minimumScaleFactor(0.85)
                .accessibilityElement(children: .combine)
            }
            Spacer(minLength: 0)
            if unseen > 0 {
                KernPageLink("noticed") { KernNoticedView() } label: {
                    Text(unseen > 9 ? "9+ new ›" : "\(unseen) new ›")
                        .font(.kern(.footnote, .semibold)).foregroundStyle(Statement.accent)
                        .padding(.horizontal, 9).padding(.vertical, 3)
                        .background(Statement.accent.opacity(0.18), in: Capsule())
                }
                .buttonStyle(.kernPlain)
                .accessibilityLabel("\(unseen) new in Noticed")
                .transition(.opacity)
            }
        }
        .task { await loadUnseen() }
        .onReceive(NotificationCenter.default.publisher(for: .kernNoticedChanged)) { _ in
            Task { await loadUnseen() }
        }
    }

    private func loadUnseen() async {
        let seen = UserDefaults.standard.integer(forKey: KernNoticed.seenKey)
        let count = await KernNoticed.recent().filter { $0.ts > seen }.count
        if count != unseen { withAnimation(.easeOut(duration: 0.2)) { unseen = count } }
    }

    struct State { let title: String; let detail: String?; let color: Color }
    /// LOCAL PATCH (Kern 1.1.3): how recent a sync reads as "Up to date".
    static let upToDateSeconds: TimeInterval = 10 * 60

    static func state(live: LiveState, now: Date) -> State {
        let last = live.lastSyncedAt.map { Date(timeIntervalSince1970: $0) }
        let at = last.map { "synced \(Statement.clock($0))" }
        // LOCAL PATCH (Kern 1.1.3): a running offload says so, and "Up to date" means the last 10 minutes, not
        // 30.
        // LOCAL PATCH (Kern 1.1.9): a strap that answered the last history requests with nothing says so, instead
        // of "Syncing" for as long as it stays silent.
        if live.connected, live.historySyncExperimental, live.syncChunksThisSession == 0 {
            return State(title: "Strap not answering", detail: at, color: Statement.heart)
        }
        if live.backfilling || live.historyPendingSync, live.connected {
            return State(title: "Syncing", detail: at, color: Statement.energy)
        }
        if live.lastSyncError != nil { return State(title: "Not synced", detail: at, color: Statement.heart) }
        if let last, now.timeIntervalSince(last) < Self.upToDateSeconds {
            return State(title: "Up to date", detail: at, color: Statement.good)
        }
        if !live.connected { return State(title: "Strap not connected", detail: at, color: Statement.dim) }
        // LOCAL PATCH (Kern 1.1.3): with Low-power sync on, a connected strap whose last sync is older than half an
        // hour is the switch doing its job, not a strap that went missing. Opening Kern syncs at once, and the line
        // turns to "Syncing" and then "Up to date".
        if UserDefaults.standard.bool(forKey: LowPowerSyncPrefs.storageKey) {
            return State(title: "Low-power sync", detail: at, color: Statement.dim)
        }
        return State(title: "Waiting for the strap", detail: at, color: Statement.energy)
    }
}

/// The night as a small hypnogram: four lanes (awake on top, deep at the bottom) with faint guides, each
/// stretch a rounded block exactly as wide as its time, and a line at every hand-over that blends from one
/// stage's colour into the next. Under it, each stage's share of the night.
struct KernMiniNight: View {
    let night: Night

    nonisolated private static let lanes: [SleepStage] = [.awake, .rem, .light, .deep]

    /// Neighbouring stretches of one stage joined, so a hand-over is only drawn where the stage changes.
    private var runs: [SleepInterval] {
        var out: [SleepInterval] = []
        for span in (night.realSegments ?? night.intervals).sorted(by: { $0.start < $1.start }) where span.end > span.start {
            if let last = out.last, last.stage == span.stage, span.start - last.end < 1 {
                out[out.count - 1] = SleepInterval(stage: last.stage, start: last.start, end: span.end)
            } else {
                out.append(span)
            }
        }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            chart.frame(height: 76)
            legend
        }
    }

    private var chart: some View {
        let runs = self.runs
        let colors = Dictionary(uniqueKeysWithValues: Self.lanes.map { ($0, Statement.stage($0)) })
        return Canvas { context, size in
            guard let first = runs.first, let last = runs.last else { return }
            let start = first.start, total = max(60, last.end - start)
            let lane = size.height / CGFloat(Self.lanes.count)
            let block = lane * 0.56
            func x(_ t: Double) -> CGFloat { size.width * CGFloat((t - start) / total) }
            func centre(_ stage: SleepStage) -> CGFloat {
                CGFloat(Self.lanes.firstIndex(of: stage) ?? 0) * lane + lane / 2
            }
            // Lane guides.
            for index in Self.lanes.indices {
                var guide = Path()
                let y = CGFloat(index) * lane + lane / 2
                guide.move(to: CGPoint(x: 0, y: y))
                guide.addLine(to: CGPoint(x: size.width, y: y))
                context.stroke(guide, with: .color(.white.opacity(0.05)), style: StrokeStyle(lineWidth: 1, dash: [2, 4]))
            }
            // Hand-overs first, so the blocks sit on top of them.
            for (a, b) in zip(runs, runs.dropFirst()) {
                let at = x(b.start)
                let y1 = centre(a.stage), y2 = centre(b.stage)
                var join = Path()
                join.move(to: CGPoint(x: at, y: y1))
                join.addLine(to: CGPoint(x: at, y: y2))
                context.stroke(join, with: .linearGradient(
                    Gradient(colors: [colors[a.stage, default: .gray].opacity(0.75), colors[b.stage, default: .gray].opacity(0.75)]),
                    startPoint: CGPoint(x: at, y: y1), endPoint: CGPoint(x: at, y: y2)), lineWidth: 1.5)
            }
            for run in runs {
                let left = x(run.start), right = x(run.end)
                let width = max(3, right - left)
                let rect = CGRect(x: right - left < 3 ? (left + right) / 2 - 1.5 : left,
                                  y: centre(run.stage) - block / 2, width: width, height: block)
                let shape = Path(roundedRect: rect, cornerRadius: min(4, width / 2), style: .continuous)
                let color = colors[run.stage, default: .gray]
                context.fill(shape, with: .linearGradient(Gradient(colors: [color, color.opacity(0.78)]),
                                                         startPoint: CGPoint(x: rect.midX, y: rect.minY),
                                                         endPoint: CGPoint(x: rect.midX, y: rect.maxY)))
            }
        }
        .accessibilityHidden(true)
    }

    private var legend: some View {
        let stages = night.stages
        let items: [(SleepStage, Double)] = [(.deep, stages.deep), (.rem, stages.rem), (.light, stages.light), (.awake, stages.awake)]
        return HStack(spacing: 0) {
            ForEach(items, id: \.0) { stage, minutes in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Circle().fill(Statement.stage(stage)).frame(width: 6, height: 6)
                        Text(Statement.stageName(stage)).font(.kern(.caption2, .medium))   // LOCAL PATCH 185: ordinary case
                            .foregroundStyle(Statement.dim)
                    }
                    Text(Statement.duration(minutes: minutes)).font(.kern(.footnote)).monospacedDigit()
                        .foregroundStyle(Statement.text)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// The one plain sentence under a topic's figure, centred.
struct KernNightLede: View {
    let text: String
    var body: some View {
        Text(text).font(.kern(.footnote)).foregroundStyle(Statement.dim)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 12)
    }
}

/// A red heart in the top bar of every page while the strap streams live, either from the Heart page's ring (30
/// minutes at most) or from Recording's "Also stream it live"; tapping it says which, and turns it off.
struct KernLiveIndicator: View {
    // LOCAL PATCH (Kern 1.1.5): read, not watched. It publishes with every heartbeat and nothing here shows that (KernWatch).
    private var model: AppModel { KernWatched.model }
    // LOCAL PATCH (Kern 1.1.5): redraws when what it shows changes, not with every heartbeat (KernWatch).
    @StateObject private var liveWatch = KernWatched.live { [$0.connected] }
    private var live: LiveState { liveWatch.object }
    @ObservedObject private var mode = LiveHeartMode.shared
    @AppStorage(PuffinExperiment.keepRealtimeForDataKey) private var keepStreaming = false
    @State private var asking = false
    /// Re-read once a minute, so the night window and the minutes left stay current.
    @State private var tick = Date()

    private var streaming: Bool {
        _ = tick   // re-read with the minute
        return keepStreaming && model.ble.continuousStreamWantedNow
    }
    private var shown: Bool { mode.on || streaming }

    var body: some View {
        Group {
            if shown {
                Button { asking = true } label: {
                    Image(systemName: "heart.fill").font(.kern(.subheadline, .semibold))
                        .foregroundStyle(Statement.heart)
                        .symbolEffect(.pulse, options: .repeating)
                        .frame(width: 32, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.kernPlain)
                .accessibilityLabel("Live heart rate is on")
                .accessibilityHint("Shows how to turn it off")
                .confirmationDialog(title, isPresented: $asking, titleVisibility: .visible) {
                    if mode.on {
                        Button("Stop live heart rate", role: .destructive) { mode.stop(model: model) }
                    }
                    if streaming {
                        Button("Turn off \"Also stream it live\"", role: .destructive) {
                            keepStreaming = false
                            model.ble.setKeepRealtimeForData(false)
                        }
                    }
                    Button("Keep it on", role: .cancel) { }
                } message: {
                    Text(message)
                }
            }
        }
        .onReceive(Timer.publish(every: 60, on: .main, in: .common).autoconnect()) { tick = $0 }
    }

    private var title: String {
        guard live.connected, let hr = live.heartRate, hr > 0 else { return "Live heart rate is on" }
        return "Live heart rate is on · \(hr) bpm"
    }

    private var message: String {
        var lines: [String] = []
        if mode.on {
            let left = mode.endsAt.map { max(1, Int(($0.timeIntervalSince(tick)) / 60)) }
            lines.append("Started from the Heart page" + (left.map { "; it stops by itself in \($0) min." } ?? "."))
        }
        if streaming {
            lines.append("\"Also stream it live\" is on in Settings › Recording. It costs strap battery for as long as it streams.")
        }
        return lines.joined(separator: "\n\n")
    }
}
