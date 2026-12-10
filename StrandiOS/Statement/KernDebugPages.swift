import SwiftUI
import StrandTraining   // LOCAL PATCH 215

// LOCAL PATCH 180: Debug builds only. `-kernPage KernAboutView` opens that page over the app, so a simulator
// screenshot can show any page without tapping through. Release builds compile none of this.

#if DEBUG
struct KernDebugPage: ViewModifier {
    @State private var name: String? = UserDefaults.standard.string(forKey: "kernPage")

    func body(content: Content) -> some View {
        content.fullScreenCover(isPresented: Binding(get: { name != nil }, set: { if !$0 { name = nil } })) {
            // LOCAL PATCH 193: the pages' own rows open here as they do in the app.
            NavigationStack {
                page.navigationDestination(for: MoreDestination.self) { $0.destination }
                    .tabRouteDestinations()
                    .kernSettingsDestinations()
            }
        }
    }

    @ViewBuilder private var page: some View {
        switch name ?? "" {
        case "KernAboutView": KernAboutView()
        case "KernAppleHealthOptionsView": KernAppleHealthOptionsView()
        case "KernBackupView": KernBackupView()
        case "KernBatteryView": KernBatteryView()
        case "KernBodyClockView": KernBodyClockView()
        case "KernBodyView": KernBodyView()
        case "KernWeighInSheet": KernWeighInSheet(draft: KernWeighInDraft(seedKg: 74.2))   // LOCAL PATCH 213
        case "HealthBrowseView": HealthBrowseView(onProfile: {})   // LOCAL PATCH 213
        case "KernStrapLimitsPage": KernSettingsRoute.original(.strapLimits).page   // LOCAL PATCH 213: an original page in Kern's ground
        case "KernAboutOriginal": KernSettingsRoute.originalSettings(title: "About", sections: [.about]).page   // LOCAL PATCH 213
        case "KernCalculationsView": KernCalculationsView()
        case "KernConnectionView": KernConnectionView()
        case "KernConsoleView": KernConsoleView()
        case "KernDataSourcesView": KernDataSourcesView()
        case "KernDevicesView": KernDevicesView()
        case "KernDiagnosticsView": KernDiagnosticsView()
        case "KernEnergyPlanView": KernEnergyPlanView()
        case "KernExperimentSetupView": KernExperimentSetupView()
        case "KernGoalsView": KernGoalsView()
        case "KernGuidesView": KernGuidesView()
        case "KernHeartSettleView": KernHeartSettleView()
        case "KernNoticedView": KernNoticedView()
        case "KernNotificationsView": KernNotificationsView()
        case "KernProfileView": KernProfileView()
        case "KernRecordingView": KernRecordingView()
        case "KernRepairScoresView": KernRepairScoresView()
        case "KernSourcesView": KernDataSourcesView()   // LOCAL PATCH 209: one Sources page
        case "KernStepsSharingView": KernStepsSharingView()
        case "KernSleepSharingView": KernSleepSharingView()   // LOCAL PATCH 235
        case "KernSleepShareConsent": KernSleepShareConsent {}   // LOCAL PATCH 235
        case "KernStorageView": KernStorageView()
        case "KernStrapExperimentsView": KernStrapExperimentsView()
        case "KernSyncView": KernSyncView()
        case "KernTapsView": KernTapsView()
        case "KernTestCentreView": KernTestCentreView()
        case "KernTrainingSettingsView": KernTrainingSettingsView()
        case "KernUnitsView": KernUnitsView()
        case "KernWorkoutStartSheet": KernWorkoutStartSheet()
        case "HealthMetricsView": HealthMetricsView()
        case "HealthTrendsView": HealthTrendsView().kernPage("Trends")   // LOCAL PATCH 186: no longer a tab
        case "StatementVitalsView": StatementVitalsView()
        case "StatementHeartView": StatementHeartView()   // LOCAL PATCH 190: as opened from Browse
        case "StatementHealthStatusView": StatementHealthStatusView()
        case "HealthAlarmEditor": HealthAlarmEditor()
        case "EcgReadingsScreen": KernEcgPage()   // LOCAL PATCH 184
        // LOCAL PATCH 209: the one-home pages.
        case "KernBackupSettingsView": KernBackupSettingsView()
        case "KernAlarmSettingsView": KernAlarmSettingsView()
        case "KernRingGoalsPage": KernRingGoalsPage()
        case "KernSleepTrackingSettingsView": KernSleepTrackingSettingsView()
        case "KernSiriView": KernSiriView()
        case "KernExperimentsSettingsView": KernExperimentsSettingsView()
        case "KernHelpSettingsView": KernHelpSettingsView()
        case "StatementSleepView": StatementSleepView()
        case "HealthTopicScreenSleep": HealthTopicScreen(topic: .sleep)   // LOCAL PATCH 250: the Sleep tab as the bar opens it
        case "StatementEnergyView": StatementEnergyView()
        // LOCAL PATCH 198: the training pages, and the strength Live Activity drawn in the app.
        case "KernStrengthActivityPreview": KernStrengthActivityPreview()
        case "KernCardioStartView":
            KernCardioStartView(choice: .init(sport: "Running", gps: true, symbol: "figure.run")) { _ in }
        // LOCAL PATCH 207: the Workouts page as Browse opens it (its tab by `-kernWorkoutsTab plan`).
        case "KernWorkoutsView": KernWorkoutsView()
        // LOCAL PATCH 206: the week, Monday, and Monday with its second exercise's sheet open.
        case "KernTrainingWeekView": KernRoutinesDebugPage(kind: .week)
        case "KernTrainingDayView": KernRoutinesDebugPage(kind: .day)
        case "KernExerciseSheet": KernRoutinesDebugPage(kind: .sheet)
        case "KernWorkoutHistoryView": KernWorkoutHistoryDebugPage()   // LOCAL PATCH 208
        // LOCAL PATCH 212: the History tab's analyses as Kern pages.
        case "KernStrengthPage": KernStrengthPage()
        case "KernCardioPage": KernCardioPage()
        case "KernTrainingLoadPage": KernTrainingLoadPage()
        // LOCAL PATCH 212, 215: the training editors (Kern's own since 215), with the demo plan.
        case "RoutineEditorView", "KernRoutineEditor": KernTrainingEditorDebugPage(kind: .routine)
        case "TrainingProgramDetailView", "KernProgramPage": KernTrainingEditorDebugPage(kind: .program)
        case "TrainingPlanBuilderView", "KernPlanBuilder": KernTrainingEditorDebugPage(kind: .builder)
        case "TrainingTemplateListView", "KernTemplateList": KernTrainingEditorDebugPage(kind: .templates)
        case "TrainingScheduleEditorView", "KernScheduleEditor": KernTrainingEditorDebugPage(kind: .week)
        case "KernSetTableEditor": KernTrainingEditorDebugPage(kind: .sets)   // LOCAL PATCH 215
        case "KernProgramEditor": KernTrainingEditorDebugPage(kind: .programEditor)   // LOCAL PATCH 215
        case "KernDayEditor": KernTrainingEditorDebugPage(kind: .day)   // LOCAL PATCH 215
        case "KernRoutinePreview": KernTrainingEditorDebugPage(kind: .preview)   // LOCAL PATCH 215
        case "KernSetLogger": KernTrainingEditorDebugPage(kind: .logger)   // LOCAL PATCH 215: add --demo-logger
        case "KernPlateCalculator": KernPlateCalculator(targetKg: 102.5)   // LOCAL PATCH 215
        case "KernEffortSheet": KernEffortSheet(scale: .rpe, current: nil, title: "Bench press, set 2") { _ in }   // LOCAL PATCH 215
        case "KernRestSheet": KernRestSheet(title: "Bench press", seconds: 120) { _ in }   // LOCAL PATCH 215
        case "KernNoteSheet": KernNoteSheet(title: "Workout note", prompt: "How did it go?", note: "") { _ in }   // LOCAL PATCH 215
        case "KernEquipmentPage": KernEquipmentPage()   // LOCAL PATCH 215
        case "KernStrengthSharingView": KernStrengthSharingView()   // LOCAL PATCH 227
        case "KernSetupFlow": KernSetupFlow(onFinished: {})   // LOCAL PATCH 230: `-kernSetupStage`, `-kernBackupScreen`
        case "KernBackupSetup": KernBackupSetup(step: 3, onDone: {})   // LOCAL PATCH 230
        case "KernBackupOfferSheet": KernBackupOfferSheet(onClose: {})   // LOCAL PATCH 230
        case "KernExerciseMediaPage": KernExerciseMediaPage()   // LOCAL PATCH 215
        case "KernCardioPlanEditor": KernCardioPlanEditor(gpsEnabled: true)   // LOCAL PATCH 215
        // LOCAL PATCH 217: the exercise library and its pages, over the demo plan (`-kernDemoTraining YES`).
        case "KernExerciseLibrary": KernExerciseLibraryDebugPage(kind: .browse)
        case "KernExerciseLibraryPicker": KernExerciseLibraryDebugPage(kind: .picker)
        case "KernExerciseFilters": KernExerciseLibraryDebugPage(kind: .filters)
        case "KernMuscleFinder": KernExerciseLibraryDebugPage(kind: .muscles)
        case "KernExerciseDetail": KernExerciseLibraryDebugPage(kind: .detail)
        case "KernExerciseDetailOwn": KernExerciseLibraryDebugPage(kind: .own)
        case "KernCustomExerciseEditor": KernExerciseLibraryDebugPage(kind: .editor)
        case "KernExerciseDBSource": KernExerciseDBSource { _ in }
        // LOCAL PATCH 214: the goals home, the journal and its analysis, the + sheet.
        // LOCAL PATCH 219: the last original screens as Kern pages.
        case "KernMomentumPage": KernMomentumPage()
        case "KernComparePage": KernComparePage()
        case "KernSettingsSearchPage": KernSettingsSearchPage(seed: "buzz")
        case "KernIntervalTimer": IntervalTimerView(kernLook: true)
        case "KernYourModel": KernHowScoresPage(initialPart: 1)
        case "KernGoalsHome": KernRingGoalsPage()
        case "KernJournalView": KernJournalView()
        case "KernJournalAnalysis": KernInsightsView()   // LOCAL PATCH 216
        // LOCAL PATCH 216: the original screens rebuilt as Kern pages.
        case "KernPeriodGoalDetailView":
            if let id = PeriodGoalStore.shared.goals.first?.id { KernPeriodGoalDetailView(goalId: id) } else { Text("No weekly goal") }
        case "KernLongTermGoalPage":
            if let id = CoachGoalStore.shared.activeGoals.first?.id { KernLongTermGoalPage(goalId: id) } else { Text("No long-term goal") }
        case "KernJourneyView":
            if let id = CoachGoalStore.shared.activeGoals.first?.id { KernJourneyView(goalId: id) } else { Text("No long-term goal") }
        case "KernPeriodGoalsListView": KernPeriodGoalsListView(period: .week)
        case "KernGoalsArchiveView": KernGoalsArchiveView()
        case "KernGoalsReviewScreen": KernGoalsReviewScreen()
        case "KernGoalBadgesView": KernGoalBadgesView()
        case "KernCoachGoalJourneyView": KernCoachGoalJourneyView()
        case "KernGoalsIntroSheet": KernGoalsIntroSheet()
        case "KernPeriodGoalSetupView": KernPeriodGoalSetupView(initialPeriod: .week)
        case "KernGoalActionEditorView": KernGoalActionEditorView(editingId: nil, onSave: {})
        case "KernLongTermGoalSetupView": KernLongTermGoalSetupView(onDone: {})
        case "KernBreathingView": KernBreathingView()
        case "KernLabBookView": KernLabBookView()
        case "KernAgeLessScreen": KernAgeLessScreen()
        case "KernRhythmAgeDetailView": KernRhythmAgeDetailView()
        case "KernRhythmHost": KernRhythmHost()
        case "KernCoachView": KernCoachView()
        case "KernScoringGuideView": KernScoringGuideView(onClose: {})
        case "KernHowScoresPage": KernHowScoresPage()
        case "KernHowNoopWorksView": KernHowNoopWorksView(onClose: {})
        case "KernNoopLimitationsView": KernNoopLimitationsView()
        case "KernAcknowledgementsView": KernAcknowledgementsView(onClose: {})
        case "KernWhatsNewView": KernWhatsNewView(onClose: {})
        case "KernDiagnosticsSheet": KernDiagnosticsSheet(onClose: {})
        case "KernAppleWatchAboutView": KernAppleWatchAboutView(onStartSetup: {})
        case "KernAppleWatchSetupView": KernAppleWatchSetupView(onClose: {})
        case "KernUpdatesAndSourceView": KernUpdatesAndSourceView()
        case "KernXiaomiBandView": KernXiaomiBandView()
        case "KernFusedRecordHost": KernFusedRecordHost()
        case "KernAddDeviceWizard": KernAddDeviceDebugHost()
        case "KernAddSheet": KernAddSheet(onStartWorkout: {}, onPastWorkout: {}, onWeighIn: {}, onJournal: {})
        // LOCAL PATCH 218: the last original screens outside training, rebuilt as Kern pages.
        case "KernInsightsHubView": KernInsightsHubView()
        case "KernCoachGoalEditorView": KernCoachGoalEditorView(isOnboarding: false)
        case "KernCoachGoalEditorViewEdit":
            if let id = CoachGoalStore.shared.activeGoals.first?.id { KernCoachGoalEditorView(isOnboarding: false, editingGoalId: id) } else { Text("No long-term goal") }
        case "KernCoachGoalOnboardingFlow": KernCoachGoalOnboardingFlow()
        case "KernCoachHistoryView": KernCoachHistoryView()
        case "KernCoachPlanView": KernCoachPlanView()
        case "KernCoachFirstUseSheet": KernCoachFirstUseSheet(onAcknowledge: {})
        case "KernCoachInfoView": KernCoachInfoView()
        case "KernHevyRoutineReviewView": KernHevyRoutineReviewView(proposalId: HevyRoutineProposalStore.shared.pending.first?.id ?? UUID())
        case "KernHevyWorkoutReviewView": KernHevyWorkoutReviewView(proposalId: UUID(), onDone: {})
        case "KernCoachChartDetail":
            KernCoachChartDetail(artifact: CoachChartArtifact(title: "HRV", values: (0..<14).map { CoachChartSnapshot.Point(date: Date().addingTimeInterval(Double($0 - 14) * 86_400), value: 50 + Double($0 % 5) * 4) }, valueRange: 40...80, kind: .hrv))
        case "KernCoachIdentityEditor": KernCoachIdentityEditor()
        case "KernModelSearchSheet": KernModelSearchSheet(models: ["openai/gpt-4o", "anthropic/claude-sonnet-4", "google/gemini-2.5-pro"], selection: .constant("openai/gpt-4o"))
        case "KernCoachSettingsView": CoachSettingsView(usesHostNavigation: true, kernLook: true)
        case "KernIntakeEntrySheet": KernIntakeEntrySheet { _ in false }
        case "KernHRZoneEditorSheet": KernHRZoneEditorSheet(onClose: {})
        case "KernStepsCalibrationSheet": KernStepsCalibrationDebugHost()
        default: Text("No page \(name ?? "")")
        }
    }

    static let all = ["KernAboutView", "KernAppleHealthOptionsView", "KernBackupView", "KernBatteryView", "KernBodyClockView", "KernBodyView", "KernCalculationsView", "KernConnectionView", "KernConsoleView", "KernDataSourcesView", "KernDevicesView", "KernDiagnosticsView", "KernEnergyPlanView", "KernExperimentSetupView", "KernGoalsView", "KernGuidesView", "KernHeartSettleView", "KernNoticedView", "KernNotificationsView", "KernProfileView", "KernRecordingView", "KernRepairScoresView", "KernSourcesView", "KernStepsSharingView", "KernStorageView", "KernStrapExperimentsView", "KernSyncView", "KernTapsView", "KernTestCentreView", "KernTrainingSettingsView", "KernUnitsView", "KernWorkoutStartSheet", "HealthMetricsView", "StatementVitalsView", "StatementSettingsView", "HealthAlarmEditor", "EcgReadingsScreen"]
}
/// LOCAL PATCH 218: the steps calibration sheet needs the repository from the environment.
struct KernStepsCalibrationDebugHost: View {
    @EnvironmentObject private var repo: Repository
    var body: some View { KernStepsCalibrationSheet(repo: repo, onClose: {}) }
}
/// LOCAL PATCH 216: the add-device wizard needs the live state from the environment.
struct KernAddDeviceDebugHost: View {
    @EnvironmentObject private var live: LiveState
    var body: some View { KernAddDeviceWizard(live: live, onClose: {}) }
}

/// LOCAL PATCH 198: the strength banner and the opened Dynamic Island as the widget draws them, over a plain
/// Lock Screen, with a rest running. Only a picture: the system draws the real one.
struct KernStrengthActivityPreview: View {
    private let workout: NOOPActivityAttributes.Workout = {
        var w = NOOPActivityAttributes.Workout(kind: .strength, title: "Upper B",
                                               elapsedAnchor: Date().addingTimeInterval(-24 * 60 - 55),
                                               pausedElapsedSeconds: nil, zone: nil, distanceM: nil, paceSecPerKm: nil,
                                               setsDone: 2, setsTotal: 22,
                                               restEndsAt: Date().addingTimeInterval(72),
                                               restStartedAt: Date().addingTimeInterval(-78),
                                               strengthSessionId: UUID().uuidString,
                                               nextSet: .init(id: UUID().uuidString, exercise: "Bench press", label: "Set 3",
                                                              heading: "Up next", target: "82.5 kg × 6", canComplete: true))
        w.symbol = "dumbbell.fill"
        return w
    }()

    var body: some View {
        VStack(spacing: 0) {
            Text(Date().formatted(.dateTime.weekday(.wide).day().month(.wide)))
                .font(.system(size: 17, weight: .semibold)).foregroundStyle(.white.opacity(0.8)).padding(.top, 40)
            Text(Date().formatted(.dateTime.hour().minute())).font(.system(size: 84, weight: .semibold)).foregroundStyle(.white)
            Spacer()
            KernStrengthBanner(workout: workout, bpm: 128)
                .padding(16)
                .background(KernActivityColor.ground, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .environment(\.colorScheme, .dark)
            Text("Dynamic Island, opened").font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 18)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label { Text(KernStrengthIslandParts.setLine(workout)) } icon: { Image(systemName: "dumbbell.fill") }
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(KernActivityColor.energy)
                    Spacer()
                    Label("128", systemImage: "heart.fill").font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(KernActivityColor.heart)
                }
                Text("82.5 kg × 6").font(.system(size: 13)).foregroundStyle(KernActivityColor.dim)
                KernStrengthRest(end: workout.restEndsAt ?? Date(), start: workout.restStartedAt)
                KernStrengthButtons(workout: workout, height: 36)
            }
            .padding(18)
            .background(Color.black, in: RoundedRectangle(cornerRadius: 40, style: .continuous))
            .environment(\.colorScheme, .dark)
            .padding(.bottom, 30)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LinearGradient(colors: [Color(KernNight.lifted), Color(KernNight.ground)], startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea())
    }
}

// LOCAL PATCH 207: the Plan page's debug host went with the page (its contents are the Workouts page's Plan tab).

/// LOCAL PATCH 206: the routine pages with their own model, the demo plan (`-kernDemoTraining YES`) and last
/// week's sessions saved first.
struct KernRoutinesDebugPage: View {
    enum Kind { case week, day, sheet }
    let kind: Kind
    @StateObject private var model = TrainingHubModel()
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var session: ActiveSessionController

    var body: some View {
        Group {
            switch kind {
            case .week: KernTrainingWeekView(model: model)
            case .day: KernTrainingDayView(model: model, weekday: .monday)
            case .sheet: KernTrainingDayView(model: model, weekday: .monday, opensExercise: 1)
            }
        }
        .task {
            await KernTrainingDemo.seedIfRequested(repo: repo)
            await KernTrainingDemo.seedLastWeekIfRequested(repo: repo)
            await model.load(repo: repo, session: session, force: true)
        }
    }
}
/// LOCAL PATCH 212: a training editor as the Plan tab opens it, over the demo plan. LOCAL PATCH 215: Kern's own
/// editors (the originals are no longer opened on the iPhone), and the logger over a started demo session.
struct KernTrainingEditorDebugPage: View {
    enum Kind { case routine, program, builder, templates, week, sets, programEditor, day, preview, logger }
    let kind: Kind
    @StateObject private var model = TrainingHubModel()
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var session: ActiveSessionController
    @State private var loaded = false
    @State private var entry: RoutineExercise?

    var body: some View {
        Group {
            if !loaded {
                Color.clear
            } else {
                switch kind {
                case .routine:
                    if let routine = model.plan.routines.first {
                        KernRoutineEditor(routine: routine, isNew: false, weekdays: model.weekdays(of: routine),
                                          exercises: model.exercises,
                                          programTitle: model.program(routine.programId)?.title,
                                          performance: model.performanceHistory,
                                          onSave: { _, _ in }, onDelete: { _ in })
                    }
                case .program:
                    if let program = model.activeStrengthProgram ?? model.programs.first {
                        KernProgramPage(program: program, model: model)
                    }
                case .builder: KernPlanBuilder(model: model)
                case .templates: KernTemplateList(model: model)
                case .week:
                    let program = model.activeStrengthProgram
                    KernScheduleEditor(program: program,
                                       routines: model.plan.routines.filter { $0.programId == program?.id }) { _ in }
                case .sets:
                    if entry != nil {
                        KernSetTableEditor(entry: Binding(get: { entry! }, set: { entry = $0 }),
                                           exercise: entry.flatMap { model.exerciseById[$0.exerciseId] })
                    }
                case .programEditor:
                    if let program = model.activeStrengthProgram ?? model.programs.first {
                        KernProgramEditor(program: program) { _ in }
                    }
                case .day:
                    KernDayEditor(date: Date(), plan: model.plan, onSave: { _ in }, onReset: { _ in })
                case .preview:
                    if let routine = model.plan.routines.first {
                        KernRoutinePreview(routine: routine, exercises: model.exerciseById,
                                           weekdays: model.weekdays(of: routine)) {}
                    }
                case .logger:
                    if let strength = session.strength {
                        KernSetLoggerView(model: strength, exercises: session.context.exercises,
                                          performance: session.context.performance)
                    }
                }
            }
        }
        .task {
            await KernTrainingDemo.seedIfRequested(repo: repo)
            await model.load(repo: repo, session: session, force: true)
            entry = model.plan.routines.first?.exercises.first
            loaded = true
            if kind == .logger, let routine = model.plan.routines.first {
                await session.startStrength(routines: [routine])
            }
        }
    }
}

/// LOCAL PATCH 217: the exercise library as the Workouts page shows it, as an "Add exercise" picker, its filter
/// sheet, "Find by muscle" with chest chosen, an exercise with last week's sessions, an exercise of the wearer's
/// own, and the editor for it. With `-kernDemoTraining YES` the demo plan, last week and one own exercise are saved
/// first.
struct KernExerciseLibraryDebugPage: View {
    enum Kind { case browse, picker, filters, muscles, detail, own, editor }
    let kind: Kind
    @StateObject private var model = TrainingHubModel()
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var session: ActiveSessionController
    @State private var loaded = false
    @State private var region: TrainingBodyRegion? = .chest
    @State private var muscle: String?
    @State private var measurement: TrainingMeasurementMode?
    @State private var equipment = "barbell"
    @State private var favoritesOnly = false

    static let ownId = "user:kern-demo-landmine"

    var body: some View {
        Group {
            if !loaded {
                Color.clear
            } else {
                switch kind {
                case .browse:
                    KernExerciseLibrary(exercises: model.exercises, performance: model.performanceHistory,
                                        onSave: { _ in }, onDelete: { _ in false })
                case .picker:
                    KernExerciseLibrary(exercises: model.exercises, performance: model.performanceHistory,
                                        mode: .addToWorkout, onPick: { _ in }, onSave: { _ in })
                case .filters:
                    KernExerciseFilters(region: $region, muscle: $muscle, measurement: $measurement,
                                        equipment: $equipment, favoritesOnly: $favoritesOnly,
                                        equipmentOptions: Array(Set(model.exercises.flatMap(\.equipmentIds)
                                            .map(TrainingDisplayNames.canonicalEquipment))).sorted(),
                                        hasFavorites: true, hasOwnEquipment: true, matching: 42)
                case .muscles:
                    KernMuscleFinder(exercises: model.exercises, mode: .browse, favorites: [], onPick: nil,
                                     onOpen: { _ in }, start: .chest)
                case .detail, .own:
                    if let exercise = shownExercise {
                        KernExerciseDetail(exercise: exercise, performance: model.performanceHistory, isFavorite: kind == .detail,
                                           onAction: kind == .detail ? { _ in } : nil, onToggleFavorite: {},
                                           onSave: { _ in }, onDelete: { _ in false })
                    }
                case .editor:
                    if let exercise = model.exercises.first(where: { $0.id == Self.ownId }) {
                        KernCustomExerciseEditor(existing: exercise, locked: false) { _ in }
                    }
                }
            }
        }
        .task {
            await KernTrainingDemo.seedIfRequested(repo: repo)
            await KernTrainingDemo.seedLastWeekIfRequested(repo: repo)
            if KernTrainingDemo.requested {
                try? await repo.saveNativeTrainingExercise(TrainingExercise(
                    id: Self.ownId, title: "Landmine press", mode: .weightReps, primaryMuscleId: "chest",
                    secondaryMuscleIds: ["front_delts", "triceps"], equipmentIds: ["landmine"],
                    instructions: ["Hold the end of the bar at the shoulder.", "Press up and forward until the arm is long."],
                    source: .user))
            }
            await model.load(repo: repo, session: session, force: true)
            loaded = true
        }
    }

    /// The first exercise of the demo plan (it has last week's sessions), or the wearer's own one.
    private var shownExercise: TrainingExercise? {
        if kind == .own { return model.exercises.first { $0.id == Self.ownId } }
        let id = model.plan.routines.first?.exercises.first?.exerciseId
        return model.exercises.first { $0.id == id } ?? model.exercises.first
    }
}
#endif

extension View {
    @ViewBuilder func kernDebugPage() -> some View {
        #if DEBUG
        modifier(KernDebugPage())
        #else
        self
        #endif
    }
}
