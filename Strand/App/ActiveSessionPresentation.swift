import SwiftUI
#if os(iOS)
import UIKit
#endif
import StrandDesign
import StrandTraining
import StrandCore

/// Presents the one active session wherever it was started from: the full-screen logger or live
/// workout, the start choice, the collision and forgotten-session questions, and the summary.
/// Applied once to the app shell (`RootTabView` on iOS, `RootView` on macOS).
struct ActiveSessionPresentation: ViewModifier {
    @EnvironmentObject private var session: ActiveSessionController
    @EnvironmentObject private var app: AppModel
    #if os(iOS)
    /// LOCAL PATCH 203: whether the full-screen session is really on screen.
    @State private var screenShown = false
    /// LOCAL PATCH 224: a watcher is checking that the asked-for cover came.
    @State private var coverWatching = false
    #endif

    func body(content: Content) -> some View {
        content
            #if os(iOS)
            .fullScreenCover(isPresented: $session.isPresented, onDismiss: session.continueQueuedWorkout) {
                ActiveSessionScreen()
                    .onAppear { screenShown = true }
                    .onDisappear { screenShown = false }
            }
            // LOCAL PATCH 203: iOS drops a cover asked for while another sheet is still up, yet `isPresented`
            // stays true, which also hides the running-workout bar: a session ran with nothing in the app
            // showing it (7 Dec 2026). A cover not on screen 1.5 s after it was asked for counts as minimized.
            // LOCAL PATCH 224: one watcher per request, never restarted by its own re-ask. Patch 221 re-asked from a
            // `.task(id: isPresented)`, which its own re-ask restarted, so it flipped the cover every second and
            // neither the logger nor the bar showed. Now: wait for the cover; if it has not come, ask once more (the
            // sheet that started it is gone by then); if that lands nowhere either, minimize so the running-workout
            // bar shows. Other code may also re-ask (the + sheet hook in RootTabView); the watcher only looks at
            // whether the cover is on screen.
            .onChange(of: session.isPresented) { _, presented in
                guard presented, !screenShown, !coverWatching else { return }
                coverWatching = true
                Task { @MainActor in
                    defer { coverWatching = false }
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    guard session.isPresented, !screenShown else { return }
                    session.isPresented = false
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    guard !screenShown, session.hasLiveSession || session.strength != nil else { return }
                    session.isPresented = true
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    if session.isPresented, !screenShown { session.minimize() }
                }
            }
            #else
            .sheet(isPresented: $session.isPresented, onDismiss: session.continueQueuedWorkout) {
                ActiveSessionScreen().frame(minWidth: 620, minHeight: 720)
            }
            #endif
            #if DEBUG
            // Screenshot QA of the live logger: `--demo-logger` opens it on the first saved routine.
            .task {
                let args = ProcessInfo.processInfo.arguments
                // LOCAL PATCH 203: `--demo-freestyle` opens an empty freestyle session instead.
                guard args.contains("--demo-logger") || args.contains("--demo-freestyle") else { return }
                await session.loadContextIfNeeded()
                await session.startStrength(routines: args.contains("--demo-freestyle") ? []
                                            : Array(session.context.plan.routines.prefix(1)))
                if args.contains("--demo-minimized") {
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    session.minimize()
                }
            }
            #endif
            .sheet(isPresented: $session.isChoosingStrengthStart) { StrengthStartSheet() }
            .sheet(item: $session.completedWorkout) { workout in
                StrengthWorkoutSummaryView(workout: workout, exercises: session.context.exercises,
                                           performance: session.context.performance,
                                           routines: session.context.plan.routines,
                                           onRoutinesSaved: session.routinesChanged)
            }
            .confirmationDialog(
                Text("A workout is already running"),
                isPresented: Binding(get: { session.pendingStart != nil },
                                     set: { if !$0 { session.pendingStart = nil } }),
                titleVisibility: .visible,
                presenting: session.pendingStart
            ) { pending in
                Button("Return to \(pending.runningTitle)") {
                    Task { await session.resolvePendingStart(pending, .returnToRunning) }
                }
                Button("Finish it and start") {
                    Task { await session.resolvePendingStart(pending, .finishAndStart) }
                }
                Button("Discard it and start", role: .destructive) {
                    Task { await session.resolvePendingStart(pending, .discardAndStart) }
                }
                Button("Cancel", role: .cancel) { session.pendingStart = nil }
            } message: { _ in
                Text("Only one workout can run at a time.")
            }
            .alert(
                Text("Unfinished workout"),
                isPresented: Binding(get: { session.staleDraft != nil },
                                     set: { if !$0 { session.staleDraft = nil } }),
                presenting: session.staleDraft
            ) { draft in
                Button("Save") { Task { await session.resolveStaleDraft(draft, .save) } }
                Button("Resume") { Task { await session.resolveStaleDraft(draft, .resume) } }
                Button("Discard", role: .destructive) { Task { await session.resolveStaleDraft(draft, .discard) } }
            } message: { draft in
                let started = Date(timeIntervalSince1970: TimeInterval(draft.startedAt))
                Text("\(draft.title) from \(started.formatted(date: .abbreviated, time: .shortened)) was never finished. Saving ends it at its last logged change.")
            }
            .alert(Text("Keep tracking in the background"), isPresented: $session.showsHealthBackgroundHint) {
                #if os(iOS)
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                #endif
                Button("Not now", role: .cancel) {}
            } message: {
                Text("Your workout is recording. Allowing Kern to share workouts with Apple Health lets iOS treat it as a running workout while you use other apps.")
            }
            .alert(Text("Workout"),
                   isPresented: Binding(get: { session.errorMessage != nil },
                                        set: { if !$0 { session.errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(session.errorMessage ?? "") }
    }
}

extension View {
    func activeSessionPresentation() -> some View { modifier(ActiveSessionPresentation()) }
}

/// The full-screen content for the running session.
private struct ActiveSessionScreen: View {
    @EnvironmentObject private var session: ActiveSessionController
    @EnvironmentObject private var app: AppModel

    var body: some View {
        if let strength = session.strength {
            #if os(iOS)
            // LOCAL PATCH 198: a live session is logged on Kern's set logger (`KernSetLogger.swift`).
            // LOCAL PATCH 215: a session entered after the fact too; the original logger is no longer opened here.
            KernSetLoggerView(model: strength, exercises: session.context.exercises,
                              performance: session.context.performance)
            #else
            NativeWorkoutLoggerView(model: strength, exercises: session.context.exercises,
                                    performance: session.context.performance)
            #endif
        } else if let completion = app.workoutCompletion {
            #if os(iOS)
            // LOCAL PATCH 91: Kern's summary and live screens (`KernWorkout.swift`).
            KernWorkoutSummaryView(completion: completion) { session.completeCardioSummary() }
            #else
            WorkoutCompletionView(completion: completion) {
                session.completeCardioSummary()
            }
            #endif
        } else if app.activeWorkout != nil {
            #if os(iOS)
            KernWorkoutLiveView(model: app, onClose: { session.minimize() })
                .environmentObject(app.live)
            #else
            LiveWorkoutView(onClose: { session.minimize() })
                .environmentObject(app.live)
            #endif
        } else {
            Color.clear.onAppear { session.minimize() }
        }
    }
}

/// Freestyle or a routine. Shared by every entry that starts strength without its own plan choice.
struct StrengthStartSheet: View {
    @EnvironmentObject private var session: ActiveSessionController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        Task { await session.startStrength(routines: []) }
                    } label: {
                        Label("Freestyle workout", systemImage: "play.fill")
                            .font(StrandFont.headline)
                    }
                } footer: {
                    Text("Add exercises as you go.")
                }
                Section("Routines") {
                    if !session.contextLoaded {
                        HStack { ProgressView(); Text("Loading routines") }
                            .foregroundStyle(StrandPalette.textSecondary)
                    } else if session.context.plan.routines.isEmpty {
                        Text("No routines yet. Create one in the Training tab.")
                            .foregroundStyle(StrandPalette.textSecondary)
                    } else {
                        ForEach(orderedRoutines, id: \.id) { routine in
                            Button {
                                Task { await session.startStrength(routines: [routine]) }
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(routine.title).font(StrandFont.headline)
                                            .foregroundStyle(StrandPalette.textPrimary)
                                        Text("\(routine.exercises.count) exercises")
                                            .font(StrandFont.caption)
                                            .foregroundStyle(StrandPalette.textSecondary)
                                    }
                                    Spacer()
                                    if todayIds.contains(routine.id) {
                                        Text("Today").font(StrandFont.caption.weight(.semibold))
                                            .foregroundStyle(StrandPalette.accent)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(Text("Strength workout"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .task { await session.loadContextIfNeeded() }
    }

    private var todayIds: Set<UUID> {
        let date = Date()
        let weekday = TrainingHubModel.weekday(date)
        return Set(session.context.plan.routines(day: TrainingHubModel.dayString(date), weekday: weekday).map(\.id))
    }

    /// Today's scheduled routines first, then the rest in plan order.
    private var orderedRoutines: [TrainingRoutine] {
        let today = todayIds
        return session.context.plan.routines.filter { today.contains($0.id) }
            + session.context.plan.routines.filter { !today.contains($0.id) }
    }
}

/// The minimized running session: a bar above the tab bar on every tab.
struct ActiveSessionMiniBar: View {
    @EnvironmentObject private var session: ActiveSessionController
    @EnvironmentObject private var app: AppModel

    var body: some View {
        if let completion = app.workoutCompletion, !session.isPresented {
            Button(action: session.present) {
                HStack {
                    Image(systemName: completion.status == .saved ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    Text(completion.status == .saved ? "Workout summary" : "Not saved yet")
                        .font(StrandFont.headline)
                    Spacer()
                    Image(systemName: "chevron.right")
                }
                .foregroundStyle(StrandPalette.accent)
                .padding(NoopMetrics.space3)
                .frame(minHeight: 44)
                .contentShape(Rectangle())   // LOCAL PATCH 195: the gap between the words takes the tap too
            }
            .buttonStyle(.plain)
        } else if session.hasLiveSession, !session.isPresented {
            if let strength = session.strength {
                StrengthMiniBarContent(model: strength, onOpen: session.present)
            } else {
                Button(action: session.present) {
                    // LOCAL PATCH 195: a plain button takes taps only where something is drawn, so the middle
                    // of the bar (the gap between the sport and the clock) did nothing once the bar stood on
                    // Kern's tab bar instead of in the system's accessory. Seen in the simulator.
                    CardioMiniBarContent()
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(Text("Opens the running workout"))
            }
        }
    }
}

private struct StrengthMiniBarContent: View {
    @ObservedObject var model: NativeWorkoutSessionModel
    let onOpen: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let now = Int(context.date.timeIntervalSince1970)
            HStack(spacing: NoopMetrics.space2) {
                Button(action: onOpen) {
                    HStack(spacing: NoopMetrics.space2) {
                        Image(systemName: "dumbbell.fill").foregroundStyle(StrandPalette.accent)
                        if let timer = runningRest(now: now) {
                            let remaining = WorkoutTimerCoordinator.remaining(timer, now: now)
                            VStack(alignment: .leading, spacing: NoopMetrics.space1) {
                                Text("Rest")
                                    .font(StrandFont.caption)
                                    .foregroundStyle(StrandPalette.textSecondary)
                                Text(ActiveSessionMiniBar.clock(remaining))
                                    .font(StrandFont.headline.monospacedDigit())
                            }
                        } else {
                            VStack(alignment: .leading, spacing: NoopMetrics.space1) {
                                Text(model.draft.title)
                                    .font(StrandFont.subhead.weight(.semibold))
                                    .lineLimit(1)
                                Text("\(completed) / \(total) sets")
                                    .font(StrandFont.caption)
                                    .foregroundStyle(StrandPalette.textSecondary)
                            }
                        }
                        Spacer(minLength: NoopMetrics.space2)
                        if model.draft.state != .active {
                            Text("Paused").font(StrandFont.caption.weight(.semibold))
                                .foregroundStyle(StrandPalette.statusWarningForeground)
                        }
                        if runningRest(now: now) == nil {
                            Text(ActiveSessionMiniBar.clock(activeSeconds(now: now)))
                                .font(StrandFont.headline.monospacedDigit())
                        }
                        Image(systemName: "chevron.up").foregroundStyle(StrandPalette.textTertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .accessibilityHint(Text("Opens the running workout"))

                if runningRest(now: now) != nil {
                    Button("Skip") { model.skipRest() }
                        .buttonStyle(.noopProminent).tint(StrandPalette.accent)
                }
            }
            .padding(.horizontal, NoopMetrics.space3)
            .padding(.vertical, NoopMetrics.space2)
        }
    }

    /// The rest still running. A finished one has nothing left to count or skip, so the bar goes back to the session.
    private func runningRest(now: Int) -> WorkoutTimerState? {
        guard model.draft.state == .active, let timer = model.draft.timer, timer.kind != .timedSet,
              WorkoutTimerCoordinator.remaining(timer, now: now) > 0 else { return nil }
        return timer
    }

    private var completed: Int { model.draft.exercises.flatMap(\.sets).filter(\.isCompleted).count }
    private var total: Int { model.draft.exercises.flatMap(\.sets).count }

    private func activeSeconds(now: Int) -> Int {
        let pauses = (model.draft.pauseIntervals ?? []).map { ($0.startedAtTs, $0.endedAtTs ?? now) }
        return StrengthSessionHeartRate.activeSeconds(start: model.draft.startedAt, end: now, pauses: pauses)
    }
}

private struct CardioMiniBarContent: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            HStack(spacing: NoopMetrics.space2) {
                Image(systemName: sportSymbol(app.activeWorkout?.sport ?? ""))
                    .foregroundStyle(StrandPalette.accent)
                // LOCAL PATCH 195: the workout's own name ("Indoor Walk"), as its screen and its saved row have
                // it; the bar said "Walking" under a screen titled "Indoor Walk".
                Text(KernWorkoutTitle.title(sport: app.activeWorkout?.sport ?? "", gps: app.activeWorkoutUsesGPS))
                    .font(StrandFont.subhead.weight(.semibold)).lineLimit(1)
                Spacer()
                if app.activeWorkout?.isPaused == true {
                    Text("Paused").font(StrandFont.caption.weight(.semibold))
                        .foregroundStyle(StrandPalette.statusWarningForeground)
                }
                if let workout = app.activeWorkout {
                    Text(ActiveSessionMiniBar.clock(Int(workout.elapsed(at: context.date))))
                        .font(StrandFont.headline.monospacedDigit())
                }
                Image(systemName: "chevron.up").foregroundStyle(StrandPalette.textTertiary)
            }
            .padding(.horizontal, NoopMetrics.space3)
            .padding(.vertical, NoopMetrics.space2)
        }
    }
}

extension ActiveSessionMiniBar {
    static func clock(_ seconds: Int) -> String {
        let s = max(0, seconds)
        return s >= 3_600
            ? String(format: "%d:%02d:%02d", s / 3_600, (s % 3_600) / 60, s % 60)
            : String(format: "%d:%02d", s / 60, s % 60)
    }
}

#if os(iOS)
private struct ActiveSessionMiniBarHost: ViewModifier {
    @EnvironmentObject private var session: ActiveSessionController
    @EnvironmentObject private var router: NavRouter
    /// The optional goals week bar (goals plan §2a). Off by default; on iOS 26.1+ it shares the tab bar's
    /// one bottom accessory with the workout bar, which always wins while a session runs.
    @AppStorage(GoalsWeekAccessory.enabledKey) private var goalsBar = false
    @ObservedObject private var tracking = GoalTrackingStore.shared

    /// LOCAL PATCH 195: off in Kern's shell, which hides the system tab bar this accessory hangs on and shows
    /// the running workout above its own bar (`KernSessionBar`). The optional goals week bar goes with it there.
    var enabled = true

    func body(content: Content) -> some View {
        let visible = enabled && session.hasLiveSession && !session.isPresented
        let goalsVisible = enabled && goalsBar && !visible
            && tracking.periodSnapshots.contains { $0.goal.status == .active && $0.goal.period == .week }
        if #available(iOS 26.1, *) {
            content.tabViewBottomAccessory(isEnabled: visible || goalsVisible) {
                if visible { ActiveSessionMiniBar() } else { GoalsWeekAccessory { router.openGoals() } }
            }
        } else {
            content.overlay(alignment: .bottom) {
                if visible {
                    ActiveSessionMiniBar()
                        .background(StrandPalette.surfaceRaised, in: Capsule())
                        .overlay(Capsule().noopRestingRim())
                        .padding(.horizontal, NoopMetrics.screenPadding)
                        .padding(.bottom, 58)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
    }
}

extension View {
    func activeSessionMiniBar(enabled: Bool = true) -> some View { modifier(ActiveSessionMiniBarHost(enabled: enabled)) }
}
#endif
