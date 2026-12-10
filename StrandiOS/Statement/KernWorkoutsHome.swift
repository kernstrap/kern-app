import SwiftUI
import StrandDesign
import StrandTraining
import WhoopStore
import UniformTypeIdentifiers

// LOCAL PATCH 207 (not upstream): the Workouts page is the one home for training. Four tabs on one page:
//
// - Today: Start, today's routine, the week strip, Zone 2, sets and strength load, the last two workouts.
// - Plan: the week (patch 206) inline, then the block, the plans, the routines and everything the original
//   Training page (`TrainingHubView`) and its Add sheet offered: change one day, the week in detail, build a
//   whole plan, ready-made plans, a routine from a template, imports (Hevy, OpenGym, plan file, FitNotes or
//   Strong), share and PDF. LOCAL PATCH 215: the editors these open are Kern pages too (KernTrainingEditors.swift,
//   KernPlanEditors.swift); the original ones stay for the Mac app.
// - Exercises: the exercise library as the tab's page, with creating and importing exercises.
// - History: every workout, `KernWorkoutHistoryView` (patch 207's history job).
//
// Training settings, equipment, offline media and guided training sit in the ⋯ beside Start. Kern's own Plan
// page and the link to the original Training page are gone; nothing in Kern opens `TrainingHubView` any more.

/// The page's four tabs.
/// LOCAL PATCH 256: the page is Strain now. Energy is the top of Today, and Goals, which hung off an Energy
/// row and Settings, is a tab of its own.
enum KernWorkoutsTab: Int, CaseIterable {
    case today, plan, exercises, history, goals

    var title: String {
        switch self {
        case .today: return "Activity"   // LOCAL PATCH 262: it follows the day picked, so not "Today"
        case .plan: return "Plan"
        case .exercises: return "Exercises"
        case .history: return "History"
        case .goals: return "Goals"
        }
    }

    /// LOCAL PATCH 259: the tab's part in the section bar and the search (`KernParts.strain`).
    /// LOCAL PATCH 262: by the case, so links to "today" still land on Activity.
    var partId: String { String(describing: self) }

    /// Today, or in Debug builds the tab `-kernWorkoutsTab plan|exercises|history` names, for screenshots.
    static var first: KernWorkoutsTab {
        #if DEBUG
        if let raw = UserDefaults.standard.string(forKey: "kernWorkoutsTab"),
           let tab = allCases.first(where: { $0.partId == raw.lowercased() || $0.title.lowercased() == raw.lowercased() }) { return tab }
        #endif
        return .today
    }
}

/// A Settings page opened from the ⋯ menu where the stack has no path to push it on.
private struct KernWorkoutsSettingsSheet: Identifiable {
    let route: KernSettingsRoute
    var id: String { "\(route)" }
}

/// The Workouts page: a row in Browse and a page the bar can hold.
struct KernWorkoutsView: View {
    @EnvironmentObject private var repo: Repository
    // LOCAL PATCH 267: not the whole app model, which publishes several times a second (`KernWorkoutWatch`).
    @ObservedObject private var model = KernWorkoutWatch.shared
    @EnvironmentObject private var session: ActiveSessionController
    @Environment(\.kernPush) private var push

    @State private var tab = KernWorkoutsTab.first
    @ObservedObject private var partAnchor = KernPartAnchor.shared   // LOCAL PATCH 259
    @State private var items: [KernDayWorkout] = []
    @State private var loaded = false
    @State private var loadedFor: String?   // LOCAL PATCH 267
    @State private var open: KernDayWorkout?
    @State private var showStart = false
    @State private var settingsSheet: KernWorkoutsSettingsSheet?
    @StateObject private var training = TrainingHubModel()
    @AppStorage(LiveSessionPrefs.betaKey) private var guidedTraining = true

    /// The workouts read for the week strip, today's card and the last two.
    static let days = 90

    private var running: Bool { model.active != nil || session.hasLiveSession }

    var body: some View {
        Group {
            if tab == .exercises { exercisesPage } else { scrollingPage }
        }
        .kernPage("Strain")   // LOCAL PATCH 256
        .onAppear { model.bind(); takeAnchor() }
        .onChange(of: partAnchor.pending) { _, _ in takeAnchor() }
        .task(id: "\(repo.refreshSeq)|\(repo.workoutsRevision)|\(model.lastStart)") {
            // LOCAL PATCH 267: 90 days of workouts are read once per change of data, not on every visit.
            let key = "\(repo.refreshSeq)|\(repo.workoutsRevision)|\(model.lastStart)"
            if loadedFor == key, loaded { return }
            await load()
            if !Task.isCancelled { loadedFor = key }
        }
        // The plan, read again when a session ends or a routine is saved.
        .task(id: "\(session.routinesRevision)|\(session.hasLiveSession)") {
            #if DEBUG
            await KernTrainingDemo.seedIfRequested(repo: repo)
            await KernTrainingDemo.seedLastWeekIfRequested(repo: repo)
            #endif
            await training.load(repo: repo, session: session, force: true)
        }
        .kernWorkoutSheet($open)
        .sheet(isPresented: $showStart) { KernWorkoutStartSheet() }
        .sheet(item: $settingsSheet) { sheet in
            NavigationStack {
                sheet.route.page
                    .kernSettingsDestinations()
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { settingsSheet = nil } } }
            }
        }
    }

    /// LOCAL PATCH 261: the next tab or the one before, none past either end.
    private func stepTab(_ step: Int) {
        let all = KernWorkoutsTab.allCases.map { $0 }
        guard let at = all.firstIndex(of: tab), all.indices.contains(at + step) else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        withAnimation(.smooth(duration: 0.3)) { tab = all[at + step] }
    }

    /// LOCAL PATCH 256: the tab a link asked for.
    private func takeAnchor() {
        guard let asked = partAnchor.pending, asked.page == .strain else { return }
        tab = KernWorkoutsTab.allCases.first { $0.partId == asked.id } ?? .today
        partAnchor.pending = nil
    }

    // MARK: The head

    /// LOCAL PATCH 259: the top bar every main page has (battery, day, alarm, Settings), with Start and the ⋯ on
    /// the title's line, and the section bar in place of the segment of tabs ("not my style").
    private var topBar: some View {
        KernNightTopBar(title: "Strain", accessory: AnyView(
            HStack(spacing: 8) {
                Button {
                    if running { session.present() } else { showStart = true }
                } label: {
                    Label(running ? "Back" : "Start", systemImage: running ? "arrow.uturn.left" : "plus")
                        .font(.kern(.footnote, .semibold)).padding(.horizontal, 14).frame(height: 34)
                        .background(Color.white.opacity(0.08), in: Capsule())
                }
                .buttonStyle(.kernPlain)
                .accessibilityLabel(running ? "Back to your workout" : "Start a workout")
                moreMenu
            }))
    }

    private var sectionBar: some View {
        KernSectionBar(page: .strain, shown: Binding(get: { tab.partId }, set: { id in
            if let id, let picked = KernWorkoutsTab.allCases.first(where: { $0.partId == id }) { tab = picked }
        }))
    }

    /// Training's own settings, next to the thing they set.
    private var moreMenu: some View {
        Menu {
            Button { openSettings(.trainingSettings) } label: {
                Label("Training settings", systemImage: "slider.horizontal.3")
            }
            Button { openSettings(.original(.equipment)) } label: {
                Label("Your equipment", systemImage: "dumbbell")
            }
            Button { openSettings(.original(.exerciseMedia)) } label: {
                Label("Offline exercise media", systemImage: "photo.on.rectangle")
            }
            Divider()
            Toggle(isOn: $guidedTraining) { Label("Guided training", systemImage: "figure.run.circle") }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Statement.text)
                .frame(width: 34, height: 34)
                .background(Color.white.opacity(0.08), in: Circle())
                .contentShape(Circle())
        }
        .accessibilityLabel("Training settings and more")
    }

    private func openSettings(_ route: KernSettingsRoute) {
        if let push { push(route) } else { settingsSheet = KernWorkoutsSettingsSheet(route: route) }
    }

    // MARK: Pages

    private var scrollingPage: some View {
        ScrollView {
            // LOCAL PATCH 266: 16 between the title and the bar, as on Health and Sleep.
            LazyVStack(alignment: .leading, spacing: 16, pinnedViews: [.sectionHeaders]) {
                topBar
                Section {
                    VStack(alignment: .leading, spacing: 14) { tabContent }
                        .padding(.horizontal, 16)
                        .frame(maxWidth: .infinity, alignment: .leading)

                } header: {
                    sectionBar
                }
            }
            .padding(.top, 4)
            .padding(.bottom, 96)   // clears the floating tab bar at the end of the page
        }
        .kernScrollsToTop()
        .forgeDemoScrollAnchor()   // Debug only: `--demo-anchor 1` opens the page at its end, for screenshots
        // LOCAL PATCH 261, 263: a sideways swipe anywhere on the page moves to the next tab.
        .kernPageSwipe { step in stepTab(step) }
        .background(KernGround(strength: 0.7).ignoresSafeArea())
        .foregroundStyle(Statement.text)
        .refreshable { await repo.refresh(); await load() }
    }

    @ViewBuilder private var tabContent: some View {
            switch tab {
            case .today: todayTab
            case .plan:
                // LOCAL PATCH 262: the training cards were under the day's activity; they are the plan's.
                trainingCards
                KernWorkoutsPlanTab(model: training)
            case .history:
                // Job B's page, shown inside this one: its own scroll view and title give way to the page's.
                KernWorkoutHistoryView().environment(\.statementEmbedded, true)
            case .exercises: EmptyView()
            case .goals:
                // LOCAL PATCH 256: the goals home, drawn as this tab (it registers its own pages).
                // LOCAL PATCH 264: the streaks and badges first, goals as a core part.
                KernStreaksSection()
                KernRingGoalsPage().environment(\.statementEmbedded, true).environment(\.kernInStrain, true)
            }
    }

    /// The library is a list of its own, built as it scrolls, so it is its own page with this page's head on top.
    /// LOCAL PATCH 217: Kern's library (`KernExerciseLibrary`) in place of the original's; its search bar stays at
    /// the top while the head scrolls away. Deleting an exercise of one's own is offered only while no workout runs.
    private var exercisesPage: some View {
        KernExerciseLibrary(
            exercises: training.exercises,
            performance: training.performanceHistory,
            onAddToWorkout: session.strength.map { strength in { exercise in strength.addExercise(exercise) } },
            onSave: { exercise in Task { await training.saveExercise(exercise, repo: repo) } },
            onDelete: running ? nil : { exercise in await training.deleteExercise(exercise, repo: repo) },
            embedded: true,
            // LOCAL PATCH 262: the same spacing as the other tabs, so the head does not jump when switching to it.
            head: AnyView(VStack(alignment: .leading, spacing: 16) { topBar; sectionBar }.foregroundStyle(Statement.text)))
        .kernScrollsToTop()
        .kernPageSwipe { step in stepTab(step) }   // LOCAL PATCH 263: Exercises swipes too
    }

    // MARK: Today

    @ViewBuilder private var todayTab: some View {
        // LOCAL PATCH 256: the day's Strain and energy first (the Energy page, drawn as a part of this one).
        // LOCAL PATCH 262: only the day picked, with its workouts; training went to Plan, past workouts are
        // History's.
        StatementEnergyView().environment(\.statementEmbedded, true).environment(\.kernInStrain, true)
    }

    /// LOCAL PATCH 262: today's session, the week against the plan and the training figures, at the top of Plan.
    @ViewBuilder private var trainingCards: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Training").font(.kern(size: 19, .semibold)).tracking(-0.3).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            // LOCAL PATCH 259: the plan's line, which stood under the page's old title.
            if let line = KernTrainingWeek.planLine(training) {
                Text(line).font(.kern(.footnote)).foregroundStyle(Statement.dim).lineLimit(1)
            }
        }
        .padding(.horizontal, 4).padding(.top, 8)
        KernTodayPlanCard(model: training, workouts: items) { showStart = true }
        KernPlanWeekCard(plan: training.plan, workouts: items)
        KernTrainingTiles(model: training)
    }

    private func load() async {
        let from = Calendar.current.date(byAdding: .day, value: -(Self.days - 1), to: Date()) ?? Date()
        let found = await KernDayWorkouts.load(repo: repo, from: from, days: Self.days)
        if !Task.isCancelled { items = found; loaded = true }
    }
}

// MARK: - Plan

/// The Plan tab: the week first, then the block, the plans, the routines, and every way to make, change,
/// bring in or hand out a plan. The editors are the original app's sheets with the same model calls as its
/// Training page; the entries are Kern's.
struct KernWorkoutsPlanTab: View {
    @ObservedObject var model: TrainingHubModel
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var session: ActiveSessionController

    @State private var editingDay: KernPlanDay?
    @State private var editingWeek = false
    @State private var editingRoutine: RoutineEditorRequest?
    @State private var editingProgram: TrainingProgram?
    @State private var previewRoutine: TrainingRoutine?
    @State private var openProgram: OpenedProgram?
    @State private var building = false
    @State private var templates = false
    @State private var starters = false
    @State private var importing = false
    @State private var importKind = KernPlanImport.planFile

    struct KernPlanDay: Identifiable {
        let date: Date
        var id: TimeInterval { date.timeIntervalSinceReferenceDate }
    }

    private var program: TrainingProgram? { model.activeStrengthProgram }

    /// Followed plans first, then the resting ones by name, as the original page lists them.
    private var programs: [TrainingProgram] {
        model.programs.sorted {
            $0.isActive == $1.isActive
                ? $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
                : $0.isActive
        }
    }

    var body: some View {
        // One view, so the sheets below hang off it once and not off each card.
        VStack(alignment: .leading, spacing: 14) { content }
            .modifier(KernPlanEditSheets(model: model, editingDay: $editingDay, editingWeek: $editingWeek,
                                         editingRoutine: $editingRoutine, editingProgram: $editingProgram,
                                         previewRoutine: $previewRoutine))
            .modifier(KernPlanMakeSheets(model: model, openProgram: $openProgram, building: $building,
                                         templates: $templates, starters: $starters))
            .modifier(KernPlanImportSheets(model: model, importing: $importing, kind: importKind))
    }

    @ViewBuilder private var content: some View {
        KernTrainingWeekView(model: model, embedded: true)
        if let program, let block = program.block { blockCard(program, block) }
        plansCard
        routinesCard
        StatementSectionLabel(text: "Change and build")
        KernMoreList {
            Menu {
                ForEach(0..<7, id: \.self) { ahead in
                    let date = Calendar.current.date(byAdding: .day, value: ahead, to: Calendar.current.startOfDay(for: Date())) ?? Date()
                    Button(ahead == 0 ? "Today" : ahead == 1 ? "Tomorrow" : date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))) {
                        editingDay = KernPlanDay(date: date)
                    }
                }
            } label: {
                KernMoreRow(icon: "calendar.badge.clock", color: Statement.energy, title: "Change one day",
                            detail: "Another routine, or rest, for that day only")
            }
            Button { editingWeek = true } label: {
                KernMoreRow(icon: "calendar", color: Statement.energy, title: "The week in detail",
                            detail: "Several routines on a day, any routine on any day")
            }
            Button { building = true } label: {
                KernMoreRow(icon: "wand.and.stars", color: Statement.energy, title: "Build a whole plan",
                            detail: "Days a week, time, experience and equipment")
            }
            Button { templates = true } label: {
                KernMoreRow(icon: "square.grid.2x2", color: Statement.energy, title: "Ready-made plans",
                            detail: "Known programmes, filled with your exercises")
            }
        }
        .buttonStyle(.kernPlain)
        .tint(Statement.text)
        StatementSectionLabel(text: "Bring in and share")
        KernMoreList {
            Button { Task { await model.prepareHevyImport(repo: repo) } } label: {
                KernMoreRow(icon: "list.bullet.rectangle", color: Statement.accent, title: "Hevy routines",
                            detail: model.loadingHevyRoutines ? "Loading…" : "From the Hevy account set up in Sources")
            }
            .disabled(model.loadingHevyRoutines)
            importRow(.openGym, icon: "doc.badge.arrow.up", title: "OpenGym plan", detail: "A plan exported from OpenGym")
            importRow(.planFile, icon: "square.and.arrow.down", title: "Plan file", detail: "A plan shared from Kern or NOOP")
            importRow(.history, icon: "clock.arrow.circlepath", title: "FitNotes or Strong history",
                      detail: "Past sessions from a CSV export")
            Button(action: exportPlan) {
                KernMoreRow(icon: "square.and.arrow.up", color: Statement.accent, title: "Share the plan",
                            detail: "As a file another phone can bring in")
            }
            Button(action: exportPlanPDF) {
                KernMoreRow(icon: "doc.richtext", color: Statement.accent, title: "Plan as PDF",
                            detail: "Every routine with its sets, to print")
            }
        }
        .buttonStyle(.kernPlain)
    }

    private func importRow(_ kind: KernPlanImport, icon: String, title: String, detail: String) -> some View {
        Button {
            importKind = kind
            importing = true
        } label: {
            KernMoreRow(icon: icon, color: Statement.accent, title: title, detail: detail)
        }
    }

    // MARK: The block

    private func blockCard(_ program: TrainingProgram, _ block: TrainingProgramBlock) -> some View {
        let state = TrainingBlockState.resolve(block: block, today: Repository.localDayKey(Date()))
        let deloads = (1...max(1, block.weeks)).filter { TrainingBlockState.isDeloadWeek($0, block: block) }
        let trailing: String = {
            guard let state else { return "\(block.weeks) weeks, starts when the plan does" }
            if state.isFinished { return "finished" }
            var text = "week \(state.week) of \(state.weeks)"
            if state.isDeload { text += ", a lighter week" }
            else if let next = deloads.first(where: { $0 > state.week }) { text += ", lighter in week \(next)" }
            return text
        }()
        return KernPageLink("training-program-\(program.id)") {
            KernProgramPage(program: program, model: model)   // LOCAL PATCH 215
        } label: {
            StatementCard {
                KernEyebrow(text: "Block", trailing: trailing, icon: "chart.bar", tint: Statement.energy)
                HStack(alignment: .bottom, spacing: 4) {
                    ForEach(1...max(1, block.weeks), id: \.self) { week in
                        let deload = TrainingBlockState.isDeloadWeek(week, block: block)
                        let height = deload ? 0.45 : 0.5 + 0.5 * Double(week) / Double(max(1, block.weeks))
                        let current = state?.week == week && state?.isFinished == false
                        let past = (state?.week ?? 0) > week || state?.isFinished == true
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(past ? Statement.energy : current ? Statement.energy.opacity(0.6) : Statement.raised)
                            .frame(height: 46 * height)
                            .frame(maxWidth: .infinity)
                    }
                }
                .frame(height: 46, alignment: .bottom)
                .padding(.top, 12).padding(.bottom, 8)
                .accessibilityHidden(true)
                Text(Self.progressionLine(block)).font(.kern(.caption)).foregroundStyle(Statement.dim)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .buttonStyle(.kernPlain)
    }

    static func progressionLine(_ block: TrainingProgramBlock) -> String {
        let lighter = "A lighter week keeps \(Int((block.deloadFactor * 100).rounded())) % of the load."
        switch block.progression {
        case .none: return "Weights move as your logged sets earn it. " + lighter
        case .weeklyLoad: return "Each week adds one weight step to the working sets. " + lighter
        case .weeklyVolume: return "Each week adds one working set. " + lighter
        }
    }

    // MARK: Plans

    private var plansCard: some View {
        StatementCard {
            HStack(alignment: .firstTextBaseline) {
                KernEyebrow(text: "Plans", icon: "square.stack", tint: Statement.energy)
                Menu {
                    Button("Build a plan") { building = true }
                    Button("Ready-made plans") { templates = true }
                    Button("Empty plan") { editingProgram = TrainingProgram(title: "") }
                } label: {
                    Label("New", systemImage: "plus").font(.kern(.footnote, .semibold)).foregroundStyle(Statement.energy)
                        .kernReach()
                }
            }
            VStack(spacing: 0) {
                if programs.isEmpty {
                    Text("No plan yet. Tap a focus on a day above, or build one.")
                        .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
                }
                ForEach(Array(programs.enumerated()), id: \.element.id) { index, item in
                    if index > 0 { StatementRule().padding(.leading, 46) }
                    KernPageLink("training-program-\(item.id)") {
                        KernProgramPage(program: item, model: model)   // LOCAL PATCH 215
                    } label: { planRow(item) }
                    .buttonStyle(.kernPlain)
                }
            }
            .padding(.top, 6)
        }
    }

    private func planRow(_ item: TrainingProgram) -> some View {
        HStack(spacing: 12) {
            Image(systemName: item.isActive ? "checkmark" : "pause")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(item.isActive ? Statement.energy : Statement.dim)
                .frame(width: 34, height: 34)
                .background(item.isActive ? Statement.energy.opacity(0.16) : Statement.raised,
                            in: RoundedRectangle(cornerRadius: KernRadius.small, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(item.displayName).font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.text)
                Text(planDetail(item)).font(.kern(.caption)).foregroundStyle(Statement.dim).lineLimit(1)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Statement.faint)
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func planDetail(_ item: TrainingProgram) -> String {
        var parts = [item.isActive ? "Following" : "Resting"]
        let days = item.schedule.values.filter { !$0.isEmpty }.count
        if days > 0 { parts.append(days == 1 ? "1 day a week" : "\(days) days a week") }
        if let state = TrainingBlockState.resolve(block: item.block, today: Repository.localDayKey(Date())) {
            parts.append(state.isFinished ? "block finished" : "week \(state.week) of \(state.weeks)")
        } else if let block = item.block {
            parts.append("\(block.weeks) week block")
        }
        return parts.joined(separator: " · ")
    }

    // MARK: Routines

    private var routinesCard: some View {
        StatementCard {
            KernEyebrow(text: "Routines", trailing: "\(model.plan.routines.count)", icon: "list.bullet", tint: Statement.energy)
            VStack(spacing: 0) {
                ForEach(model.plan.routines) { item in
                    routineRow(item)
                    StatementRule().padding(.leading, 46)
                }
                HStack(spacing: 18) {
                    Button { editingRoutine = .new(in: program?.id) } label: {
                        Label("New routine", systemImage: "plus")
                    }
                    Button { starters = true } label: {
                        Label("From a template", systemImage: "doc.on.doc")
                    }
                    Spacer(minLength: 0)
                }
                .font(.kern(.subheadline, .semibold))
                .foregroundStyle(Statement.energy)
                .buttonStyle(.kernPlain)
                .frame(minHeight: 44)
            }
            .padding(.top, 6)
        }
    }

    private func routineRow(_ item: TrainingRoutine) -> some View {
        HStack(spacing: 12) {
            Button { editingRoutine = .existing(item) } label: {
                HStack(spacing: 12) {
                    Image(systemName: "dumbbell").font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Statement.body)
                        .frame(width: 34, height: 34)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: KernRadius.small, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.title.isEmpty ? "Untitled" : item.title).font(.kern(.subheadline, .semibold))
                            .foregroundStyle(Statement.text)
                        Text(routineDetail(item)).font(.kern(.caption)).foregroundStyle(Statement.dim).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                }
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.kernPlain)
            .accessibilityHint("Edit the routine")
            Menu {
                Button { session.requestStrength(routines: [item]) } label: { Label("Start", systemImage: "play.fill") }
                Button { previewRoutine = item } label: { Label("Preview", systemImage: "eye") }
                Button { editingRoutine = .existing(item) } label: { Label("Edit", systemImage: "slider.horizontal.3") }
                Button { Task { await model.duplicateRoutine(item, repo: repo) } } label: {
                    Label("Duplicate", systemImage: "plus.square.on.square")
                }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Statement.dim)
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Routine options")
        }
    }

    private func routineDetail(_ item: TrainingRoutine) -> String {
        var parts = [item.exercises.count == 1 ? "1 exercise" : "\(item.exercises.count) exercises"]
        let minutes = SessionEstimate.minutes(item)
        if minutes > 0 { parts.append("about \(minutes) min") }
        let days = TrainingWeekday.allCases.filter { model.weekdays(of: item).contains($0) }
        if !days.isEmpty { parts.append(days.map { KernWeekPlan.date($0).formatted(.dateTime.weekday(.abbreviated)) }.joined(separator: ", ")) }
        return parts.joined(separator: " · ")
    }

    // MARK: Sharing

    private func exportPlan() {
        guard let data = try? model.planArchiveData(), let text = String(data: data, encoding: .utf8) else {
            model.errorMessage = String(localized: "The training plan could not be shared.")
            return
        }
        FileExport.exportText(text, suggestedName: FileExport.timestampedName("noop-training-plan", ext: "json"))
    }

    private func exportPlanPDF() {
        let page = TrainingPlanPDFPage(plan: model.plan, exercises: model.exercises,
                                       generatedOn: Date().formatted(date: .long, time: .omitted))
        TrendsReportRenderer.exportPDF(page: page,
                                       suggestedName: FileExport.timestampedName("noop-training-plan", ext: "pdf"))
    }
}

/// The files the Plan tab brings in: one picker, its types by what was asked for.
enum KernPlanImport {
    case planFile, openGym, history

    var types: [UTType] {
        switch self {
        case .planFile, .openGym: return [.json]
        case .history: return [.commaSeparatedText, .plainText]
        }
    }
}

// MARK: - The Plan tab's sheets
//
// In three groups, as the original page holds them: one chain with all of them is more than the type checker
// takes.

/// One day, the week, a routine, a plan's settings, a routine's preview.
private struct KernPlanEditSheets: ViewModifier {
    @ObservedObject var model: TrainingHubModel
    @Binding var editingDay: KernWorkoutsPlanTab.KernPlanDay?
    @Binding var editingWeek: Bool
    @Binding var editingRoutine: RoutineEditorRequest?
    @Binding var editingProgram: TrainingProgram?
    @Binding var previewRoutine: TrainingRoutine?
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var session: ActiveSessionController

    func body(content: Content) -> some View {
        content
            .sheet(item: $editingDay) { selection in
                NavigationStack {
                    KernDayEditor(date: selection.date, plan: model.plan,   // LOCAL PATCH 215
                        onSave: { override in Task { await model.saveOverride(override, repo: repo) } },
                        onReset: { day in Task { await model.clearOverride(day: day, repo: repo) } })
                }
                .environmentObject(repo)
            }
            .sheet(isPresented: $editingWeek) {
                // The week belongs to ONE plan: the one being followed.
                let program = model.activeStrengthProgram
                NavigationStack {
                    KernScheduleEditor(program: program,   // LOCAL PATCH 215
                                       routines: model.plan.routines.filter { $0.programId == program?.id }) { schedule in
                        Task { await model.saveSchedule(schedule, programId: program?.id, repo: repo) }
                    }
                }
                .environmentObject(repo)
            }
            .sheet(item: $editingRoutine) { request in
                NavigationStack {
                    KernRoutineEditor(routine: request.routine, isNew: request.isNew,   // LOCAL PATCH 215
                        weekdays: request.isNew ? [] : model.weekdays(of: request.routine),
                        exercises: model.exercises,
                        programTitle: model.program(request.routine.programId)?.title,
                        performance: model.performanceHistory,
                        onSave: { updated, weekdays in Task { await model.saveRoutine(updated, weekdays: weekdays, repo: repo) } },
                        onDelete: { id in Task { await model.deleteRoutine(id, repo: repo) } })
                }
                .environmentObject(repo)
            }
            .sheet(item: $editingProgram) { program in
                NavigationStack {
                    KernProgramEditor(program: program) { updated in   // LOCAL PATCH 215
                        Task { await model.saveProgram(updated, repo: repo) }
                    }
                }
                .environmentObject(repo)
            }
            .sheet(item: $previewRoutine) { routine in
                NavigationStack {
                    KernRoutinePreview(routine: routine, exercises: model.exerciseById,   // LOCAL PATCH 215
                        weekdays: RoutineEditing.weekdays(of: routine.id, in: model.plan.schedule)) {
                        previewRoutine = nil
                        session.requestStrength(routines: [routine])
                    }
                }
            }
    }
}

/// Building a plan, the ready-made ones, the plan a builder saved, a routine from a template.
private struct KernPlanMakeSheets: ViewModifier {
    @ObservedObject var model: TrainingHubModel
    @Binding var openProgram: OpenedProgram?
    @Binding var building: Bool
    @Binding var templates: Bool
    @Binding var starters: Bool
    @EnvironmentObject private var repo: Repository

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $building) {
                NavigationStack {
                    KernPlanBuilder(model: model) { saved in openProgram = OpenedProgram(id: saved.id) }   // LOCAL PATCH 215
                }
                .environmentObject(repo)
            }
            .sheet(isPresented: $templates) {
                NavigationStack {
                    KernTemplateList(model: model) { saved in openProgram = OpenedProgram(id: saved.id) }   // LOCAL PATCH 215
                }
                .environmentObject(repo)
            }
            .sheet(item: $openProgram) { opened in
                NavigationStack {
                    if let program = model.program(opened.id) {
                        KernProgramPage(program: program, model: model, presentedAsSheet: true)   // LOCAL PATCH 215
                    }
                }
                .environmentObject(repo)
            }
            .sheet(isPresented: $starters) {
                KernStarterRoutinesSheet(model: model)
            }
    }
}

/// The file picker, the two import previews, the Hevy wait and the model's errors.
private struct KernPlanImportSheets: ViewModifier {
    @ObservedObject var model: TrainingHubModel
    @Binding var importing: Bool
    let kind: KernPlanImport
    @EnvironmentObject private var repo: Repository

    func body(content: Content) -> some View {
        content
            .fileImporter(isPresented: $importing, allowedContentTypes: kind.types) { result in
                let kind = self.kind
                consume(result) { data in
                    switch kind {
                    case .planFile: await model.importPlan(data, repo: repo)
                    case .openGym: model.prepareOpenGymImport(data)
                    case .history: model.prepareHistoryImport(data)
                    }
                }
            }
            .sheet(item: $model.historyImportPreview) { preview in
                KernHistoryImportPreview(preview: preview,   // LOCAL PATCH 215
                    onCancel: { model.historyImportPreview = nil },
                    onImport: { Task { await model.confirmHistoryImport(repo: repo) } })
            }
            .sheet(item: $model.routineImportPreview) { preview in
                KernRoutineImportPreview(preview: preview, exercises: model.exerciseById,   // LOCAL PATCH 215
                    onCancel: { model.routineImportPreview = nil },
                    onImport: { selected, schedule in
                        Task { await model.confirmRoutineImport(selected, includingSchedule: schedule, repo: repo) }
                    })
            }
            .alert("Training", isPresented: Binding(get: { model.errorMessage != nil },
                                                    set: { if !$0 { model.errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(model.errorMessage ?? "") }
    }

    private func consume(_ result: Result<URL, Error>, action: @escaping (Data) async -> Void) {
        guard case .success(let url) = result else {
            model.errorMessage = String(localized: "The selected file could not be opened.")
            return
        }
        Task {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else {
                model.errorMessage = String(localized: "The selected file could not be opened.")
                return
            }
            await action(data)
        }
    }
}

/// The starter routines, one tap adds one to the plan being followed (the original Training page's "A routine
/// from a template").
private struct KernStarterRoutinesSheet: View {
    @ObservedObject var model: TrainingHubModel
    @EnvironmentObject private var repo: Repository
    @Environment(\.dismiss) private var dismiss
    @State private var adding = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(TrainingStarterCatalog.starterRoutines()) { routine in
                        Button {
                            adding = true
                            Task {
                                await model.addStarter(routine, repo: repo)
                                dismiss()
                            }
                        } label: {
                            StatementCard {
                                Text(routine.title).font(.kern(.body, .semibold)).foregroundStyle(Statement.text)
                                Text(routine.exercises.compactMap { model.exerciseById[$0.exerciseId]?.title }.joined(separator: " · "))
                                    .font(.kern(.caption)).foregroundStyle(Statement.dim).lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                    .padding(.top, 2)
                            }
                        }
                        .buttonStyle(.kernPlain)
                        .disabled(adding)
                    }
                    Text("A template becomes a routine of your own, to change as you like. It stays on this phone.")
                        .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 4)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 40)
            }
            .background(Statement.ground.ignoresSafeArea())
            .foregroundStyle(Statement.text)
            .navigationTitle("Routine from a template")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}
