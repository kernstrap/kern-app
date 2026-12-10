import SwiftUI
import UIKit
import StrandDesign
import StrandAnalytics
import StrandTraining

// LOCAL PATCH 198 (not upstream): the set logger in Kern's Soft look. One exercise at a time: last time's
// sets beside this session's, the weight and the reps of the set being logged on steppers, one large "Set N
// done" that ticks it and starts the rest, the rest with −15 s, +15 s and Skip, what comes next, and the
// heart rate from the strap in a ring.
//
// It is a face on the running session, nothing more: every change goes through `NativeWorkoutSessionModel`
// (toggleSet, adjustWeight, adjustReps, adjustTimer, skipRest, finish, discard), the same calls the original
// logger makes, so the rest timer, the strap's buzzes, the Lock Screen and the saved workout behave as
// before. Everything the original logger offers beyond this (adding or swapping exercises, warm-ups, notes,
// set effort, supersets, the plate calculator) stays one tap away in it, under "All sets and options".
//
// LOCAL PATCH 215: not any more. A ⋯ on each exercise (rest, note, warm-ups, a set more, plate calculator,
// superset, order, history, added weight, skip, change, remove) and a menu on each set's number (its kind and
// technique, effort, typed values, copy down, duplicate, remove) carry what that page offered, with the same
// model calls; the session's ⋯ adds a routine, the workout's note and pause. The original logger
// (`NativeWorkoutLoggerView`) is no longer opened on the iPhone. Left behind on purpose: its layouts and its
// exercise pictures, which this page replaces by design.

struct KernSetLoggerView: View {
    @ObservedObject var model: NativeWorkoutSessionModel
    let exercises: [TrainingExercise]
    let performance: TrainingPerformanceHistory

    @EnvironmentObject private var session: ActiveSessionController
    @EnvironmentObject private var profile: ProfileStore
    @Environment(\.scenePhase) private var scenePhase

    /// The exercise picked by hand; nil follows the next open set.
    @State private var picked: Int?
    /// The set being edited by hand in the shown exercise; nil is its first open set.
    @State private var pickedSet: UUID?
    // LOCAL PATCH 215: the original logger's options, from this page's own menus and sheets.
    @State private var replacing: UUID?
    @State private var plateFor: KernLoggerPlate?
    @State private var restFor: KernLoggerExercise?
    @State private var noteFor: KernLoggerExercise?
    @State private var historyFor: KernLoggerExercise?
    @State private var effortFor: KernLoggerSet?
    @State private var typing: KernLoggerTyping?
    @State private var typedText = ""
    @State private var writingWorkoutNote = false
    @State private var addingRoutine = false
    @AppStorage(TrainingPreferences.effortKey) private var effortRaw = TrainingEffortPreference.rpe.rawValue
    /// LOCAL PATCH 203: the exercise library, straight from this page.
    @State private var addingExercise = false
    @State private var finishing = false
    @State private var confirmingPartial = false
    @State private var confirmingDiscard = false
    @State private var sessionRpe: Double?
    @AppStorage("workoutKeepScreenOn") private var keepScreenOn = false
    @AppStorage(TrainingPreferences.hapticsKey) private var hapticsEnabled = true

    private var byId: [String: TrainingExercise] { Dictionary(exercises.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }) }

    private var shownIndex: Int {
        let count = model.draft.exercises.count
        if let picked, picked < count { return picked }
        return NativeWorkoutEngine.nextOpenSet(in: model.draft)?.exercise ?? min(model.activeExerciseIndex, max(0, count - 1))
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    head
                    if model.draft.exercises.isEmpty {
                        // LOCAL PATCH 203: a freestyle session starts empty; the first exercise is one tap
                        // away here instead of behind the menu.
                        StatementCard(lifted: true) {
                            Text("No exercises yet").font(.kern(.title3, .semibold))
                            Text("Pick the first one; add more as you go.").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                                .padding(.top, 2)
                            Button { addingExercise = true } label: { Label("Add an exercise", systemImage: "plus") }
                                .buttonStyle(KernButtonStyle(tint: Statement.text))
                                .padding(.top, 12)
                        }
                    } else {
                        exerciseCard(shownIndex)
                        if let timer = model.activeTimer { restCard(timer) }
                        upNext
                        addExerciseButton
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            if !model.draft.exercises.isEmpty { doneButton }
        }
        .background(KernGround(strength: 0.7).ignoresSafeArea())
        .foregroundStyle(Statement.text)
        .sheet(isPresented: $finishing) { finishSheet }
        .sheet(isPresented: $addingExercise, onDismiss: { replacing = nil }) { exercisePicker }
        .modifier(KernLoggerSheets(model: model, exercises: exercises, performance: performance,
                                   plateFor: $plateFor, restFor: $restFor, noteFor: $noteFor, historyFor: $historyFor,
                                   effortFor: $effortFor, writingWorkoutNote: $writingWorkoutNote,
                                   addingRoutine: $addingRoutine))
        .alert(typing?.title ?? "", isPresented: Binding(get: { typing != nil }, set: { if !$0 { typing = nil } })) {
            TextField(typing?.prompt ?? "", text: $typedText).keyboardType(typing?.decimal == true ? .decimalPad : .numberPad)
            Button("Set") { commitTyping() }
            Button("Cancel", role: .cancel) { typing = nil }
        }
        .confirmationDialog("Some sets are not ticked", isPresented: $confirmingPartial, titleVisibility: .visible) {
            Button("Save the ticked sets") { finishing = true }
            Button("Keep logging", role: .cancel) {}
        } message: {
            Text("Only ticked sets are saved.")
        }
        .confirmationDialog("Discard this workout?", isPresented: $confirmingDiscard, titleVisibility: .visible) {
            Button("Discard workout", role: .destructive) {
                Task { if await model.discard() { session.strengthDiscarded() } }
            }
            Button("Keep logging", role: .cancel) {}
        } message: {
            Text("Every set logged in this session is deleted and nothing is added to your history.")
        }
        .alert("Workout", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(model.errorMessage ?? "") }
        // As the original logger: the watch's finish saves at once, the session follows the app's state, the
        // rest notice shows no banner over this screen, and the strap's heart rate streams while it is open.
        .onChange(of: model.watchFinishRequested) { _, requested in if requested { finishNow() } }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.appReturnedToForeground() }
            else if phase == .background { model.appMovedToBackground() }
        }
        .task(id: runningRestEnd) {
            guard let end = runningRestEnd else { return }
            let wait = Date(timeIntervalSince1970: TimeInterval(end)).timeIntervalSinceNow
            guard wait > 0 else { return }
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            guard !Task.isCancelled, hapticsEnabled, TrainingPreferences.timerFeedbackEnabled else { return }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
        .onAppear {
            TrainingRestNotification.loggerOnScreen = true
            if !model.isRetrospective { session.startLiveHeartRate() }   // LOCAL PATCH 215: a past workout has none
            UIApplication.shared.isIdleTimerDisabled = keepScreenOn
        }
        .onDisappear {
            TrainingRestNotification.loggerOnScreen = false
            if !model.isRetrospective { session.stopLiveHeartRate() }   // LOCAL PATCH 215
            UIApplication.shared.isIdleTimerDisabled = false
        }
        #if DEBUG
        .task {
            // `--demo-logger` (Debug): two sets of the first exercise ticked, so the rest runs in the shot.
            guard WorkoutLoggerDemo.isOn, model.completedSetCount == 0, let first = model.draft.exercises.first else { return }
            for index in 0..<min(2, first.sets.count) { model.toggleSet(exerciseIndex: 0, setIndex: index) }
        }
        #endif
    }

    /// The end of a rest that is counting down; nil while none runs or it is paused.
    private var runningRestEnd: Int? {
        guard let timer = model.activeTimer, timer.pausedRemainingSeconds == nil else { return nil }
        return timer.endsAtTs
    }

    // MARK: Top

    private var topBar: some View {
        HStack(spacing: 10) {
            round("chevron.down", "Minimise") { session.minimize() }
            Spacer()
            Button { requestFinish() } label: {
                Text("Finish").font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.good)
                    .padding(.horizontal, 16).frame(height: 36)
                    .background(Statement.good.opacity(0.16), in: Capsule())
            }
            .buttonStyle(.kernPlain)
            Menu {
                // LOCAL PATCH 215: the session's own options, in place of the original logger.
                Button { addingExercise = true } label: { Label("Add exercise", systemImage: "plus") }
                if !session.context.plan.routines.isEmpty {
                    Button { addingRoutine = true } label: { Label("Add a routine", systemImage: "list.bullet.rectangle") }
                }
                Button { writingWorkoutNote = true } label: {
                    Label(model.draft.note == nil ? "Workout note" : "Edit workout note", systemImage: "note.text")
                }
                if !model.isRetrospective {
                    Button { model.toggleWorkoutPause() } label: {
                        if model.draft.state == .active {
                            Label("Pause workout", systemImage: "pause")
                        } else {
                            Label("Resume workout", systemImage: "play")
                        }
                    }
                }
                Divider()
                Button(role: .destructive) { confirmingDiscard = true } label: { Label("Discard workout", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis").font(.kern(size: 15, .semibold))
                    .frame(width: 36, height: 36)
                    .background(Statement.surface, in: Circle())
            }
            .accessibilityLabel("More")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private func round(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.kern(size: 15, .semibold))
                .frame(width: 36, height: 36)
                .background(Statement.surface, in: Circle())
        }
        .buttonStyle(.kernPlain)
        .accessibilityLabel(label)
    }

    private var head: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                if model.isRetrospective {
                    // LOCAL PATCH 215: a workout entered after the fact (it opened the original logger until now):
                    // its day and start in place of a running clock, and no heart rate.
                    Text("\(model.draft.title) · \(Date(timeIntervalSince1970: TimeInterval(model.draft.startedAt)).formatted(date: .abbreviated, time: .shortened))")
                        .font(.kern(.footnote, .semibold)).foregroundStyle(Statement.dim)
                        .lineLimit(1)
                } else {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text("\(model.draft.title) · \(KernWorkoutUnits.clock(TimeInterval(model.activeSeconds(now: Int(context.date.timeIntervalSince1970)))))")
                            .font(.kern(.footnote, .semibold)).monospacedDigit().foregroundStyle(Statement.dim)
                            .lineLimit(1)
                    }
                }
                Text(model.draft.exercises.isEmpty ? "Freestyle"
                     : "Exercise \(shownIndex + 1) of \(model.draft.exercises.count)")
                    .font(.kern(size: 22, .semibold)).tracking(-0.3)
                Text("\(model.completedSetCount) of \(model.totalSetCount) sets").font(.kern(.caption)).foregroundStyle(Statement.dim)
                    .monospacedDigit()
            }
            Spacer(minLength: 8)
            if !model.isRetrospective { heartRing }   // LOCAL PATCH 215
        }
        .padding(.top, 4)
    }

    // LOCAL PATCH (Kern 1.1.5): the ring is a view of its own, so the heart rate redraws it and not the logger.
    private var heartRing: some View { KernSetLoggerHeartRing() }

    // MARK: The exercise

    private func mode(_ entry: NativeWorkoutExercise) -> TrainingMeasurementMode {
        byId[entry.exerciseId]?.mode ?? .weightReps
    }

    private func title(_ entry: NativeWorkoutExercise) -> String {
        byId[entry.exerciseId]?.title ?? entry.exerciseId
    }

    private static func weighted(_ mode: TrainingMeasurementMode) -> Bool {
        switch mode {
        case .weightReps, .weightedBodyweight, .assistedBodyweight, .weightDuration, .distanceWeight: true
        default: false
        }
    }

    private static func timed(_ mode: TrainingMeasurementMode) -> Bool {
        mode == .duration || mode == .distanceDuration || mode == .weightDuration
    }

    /// The set being logged in an exercise: the one picked by hand, else its first open set.
    private func editingSet(_ index: Int) -> Int? {
        let sets = model.draft.exercises[index].sets
        if let pickedSet, let found = sets.firstIndex(where: { $0.id == pickedSet }) { return found }
        return sets.firstIndex { !$0.isCompleted }
    }

    private func exerciseCard(_ index: Int) -> some View {
        let entry = model.draft.exercises[index]
        let m = mode(entry)
        let last = performance.latest(for: entry.exerciseId)
        let editing = editingSet(index)
        return StatementCard(lifted: true) {
            HStack(alignment: .firstTextBaseline) {
                Text(title(entry)).font(.kern(size: 22, .semibold)).tracking(-0.4).lineLimit(2)
                Spacer(minLength: 8)
                step("chevron.left", "Previous exercise", enabled: index > 0) { show(index - 1) }
                step("chevron.right", "Next exercise", enabled: index < model.draft.exercises.count - 1) { show(index + 1) }
                exerciseMenu(index, entry, mode: m)   // LOCAL PATCH 215
            }
            Text(lastLine(last, mode: m, exerciseId: entry.exerciseId)).font(.kern(.caption)).foregroundStyle(Statement.dim)
                .padding(.top, 1)
            exerciseNotes(index, entry)   // LOCAL PATCH 215
            // The columns.
            HStack(spacing: 8) {
                Text("").frame(width: 22)
                Text("Previous").frame(maxWidth: .infinity, alignment: .leading)
                if Self.weighted(m) { Text(TrainingPreferences.weightUnit.symbol).frame(width: 60, alignment: .leading) }
                Text(Self.timed(m) && !m.recordsRepetitions ? "Time" : "Reps").frame(width: 44, alignment: .leading)
                if effortShown { Text(effortPreference == .rir ? "RIR" : "RPE").frame(width: 34) }   // LOCAL PATCH 215
                Text("").frame(width: 30)
            }
            .font(.kern(.caption, .medium)).foregroundStyle(Statement.dim)
            .padding(.top, 12).padding(.bottom, 6)
            ForEach(Array(entry.sets.enumerated()), id: \.element.id) { setIndex, set in
                StatementRule()
                setRow(index, setIndex, set, mode: m, previous: last?.sets.indices.contains(setIndex) == true ? last?.sets[setIndex] : nil,
                       editing: editing == setIndex)
            }
            if let editing, !entry.sets[editing].isCompleted {
                steppers(index, editing, entry.sets[editing], mode: m, unilateral: byId[entry.exerciseId]?.isUnilateral == true)
                    .padding(.top, 10)
            }
        }
    }

    private func show(_ index: Int) {
        pickedSet = nil
        withAnimation(.snappy(duration: 0.25)) { picked = index }
    }

    private func step(_ symbol: String, _ label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(enabled ? Statement.body : Statement.faint)
                .frame(width: 32, height: 32)
                .background(Color.white.opacity(0.06), in: Circle())
        }
        .buttonStyle(.kernPlain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    private func lastLine(_ last: TrainingPerformanceHistory.Entry?, mode: TrainingMeasurementMode, exerciseId: String) -> String {
        guard let last else { return "First time logging this one" }
        let work = last.workingSets
        var text = "Last time "
        if Self.weighted(mode), let kg = work.compactMap(\.weightKg).max(), kg > 0 {
            text += TrainingPreferences.formattedWeight(kg) + " × "
        }
        text += work.map { set in set.completedReps.map(String.init) ?? set.durationS.map { "\($0) s" } ?? "–" }
            .joined(separator: ", ")
        if let best = performance.records(for: exerciseId, mode: mode).heaviestSetKg {
            text += " · best " + TrainingPreferences.formattedWeight(best)
        }
        return text
    }

    private func setRow(_ exerciseIndex: Int, _ setIndex: Int, _ set: NativeWorkoutSet, mode: TrainingMeasurementMode,
                        previous: TrainingPerformanceHistory.PerformedSet?, editing: Bool) -> some View {
        // LOCAL PATCH 215: the set's number opens its menu (kind, technique, effort, typed values, copy, remove).
        return HStack(spacing: 8) {
            setMenu(exerciseIndex, setIndex, set, mode: mode)
            Text(previousText(previous, mode: mode)).font(.kern(.footnote)).monospacedDigit().foregroundStyle(Statement.dim)
                .frame(maxWidth: .infinity, alignment: .leading)
            if Self.weighted(mode) {
                Text(set.weightKg.map { TrainingPreferences.displayWeight($0).formatted(.number.precision(.fractionLength(0...2))) } ?? "–")
                    .font(.kern(.subheadline, editing ? .semibold : .regular)).monospacedDigit()
                    .frame(width: 60, alignment: .leading)
            }
            Text(valueText(set, mode: mode)).font(.kern(.subheadline, editing ? .semibold : .regular)).monospacedDigit()
                .frame(width: 44, alignment: .leading)
            if effortShown {   // LOCAL PATCH 215
                Button { effortFor = KernLoggerSet(exerciseIndex: exerciseIndex, setIndex: setIndex, title: setTitle(exerciseIndex, setIndex)) } label: {
                    Text(set.effort.map(KernEffortColor.text) ?? "–")
                        .font(.kern(.caption, .bold)).monospacedDigit()
                        .foregroundStyle(set.effort == nil ? Statement.faint : Statement.text)
                        .frame(width: 34, height: 26)
                        .background((set.effort.map(KernEffortColor.color) ?? Color.white).opacity(set.effort == nil ? 0.05 : 0.28),
                                    in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.kernPlain)
                .accessibilityLabel(effortPreference == .rir ? "Reps in reserve" : "Effort")
            }
            Button {
                StrandHaptic.selection.play()
                model.toggleSet(exerciseIndex: exerciseIndex, setIndex: setIndex)
                pickedSet = nil
            } label: {
                ZStack {
                    if set.isCompleted {
                        Circle().fill(Statement.good)
                        Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy)).foregroundStyle(Statement.ground)
                    } else {
                        Circle().strokeBorder(Statement.faint, lineWidth: 1.5)
                    }
                }
                .frame(width: 26, height: 26)
                .frame(width: 30, height: 40)
                .contentShape(Rectangle())
            }
            .buttonStyle(.kernPlain)
            .accessibilityLabel(set.isCompleted ? "Set \(setIndex + 1) done, tap to undo" : "Tick set \(setIndex + 1)")
        }
        .foregroundStyle(set.isCompleted ? Statement.dim : Statement.text)
        .padding(.vertical, 2)
        .padding(.horizontal, 6)
        .background(editing && !set.isCompleted ? Statement.energy.opacity(0.10) : .clear,
                    in: RoundedRectangle(cornerRadius: KernRadius.small, style: .continuous))
        .padding(.horizontal, -6)
        .contentShape(Rectangle())
        .onTapGesture { if !set.isCompleted { pickedSet = set.id } }
    }

    private func previousText(_ set: TrainingPerformanceHistory.PerformedSet?, mode: TrainingMeasurementMode) -> String {
        guard let set else { return "–" }
        var parts: [String] = []
        if Self.weighted(mode), let kg = set.weightKg, kg > 0 {
            parts.append(TrainingPreferences.displayWeight(kg).formatted(.number.precision(.fractionLength(0...2))))
        }
        if let reps = set.completedReps { parts.append("\(reps)") } else if let s = set.durationS { parts.append("\(s) s") }
        return parts.isEmpty ? "–" : parts.joined(separator: " × ")
    }

    private func valueText(_ set: NativeWorkoutSet, mode: TrainingMeasurementMode) -> String {
        if mode.recordsRepetitions {
            if let left = set.leftReps, let right = set.rightReps, set.reps == nil { return "\(left)/\(right)" }
            return set.reps.map(String.init) ?? "–"
        }
        if let s = set.durationS ?? set.targetDurationS { return "\(s) s" }
        return "–"
    }

    @ViewBuilder
    private func steppers(_ exerciseIndex: Int, _ setIndex: Int, _ set: NativeWorkoutSet, mode: TrainingMeasurementMode,
                          unilateral: Bool) -> some View {
        let entry = model.draft.exercises[exerciseIndex]
        let weightStep = TrainingPreferences.weightStep(for: byId[entry.exerciseId]?.equipmentIds ?? [])
        HStack(spacing: 10) {
            if Self.weighted(mode) {
                stepper(TrainingPreferences.weightUnit.symbol,
                        // LOCAL PATCH 224: an empty set shows the weight the stepper will start from.
                        (set.weightKg ?? NativeWorkoutEngine.carriedWeight(before: setIndex, in: entry.sets))
                            .map { TrainingPreferences.displayWeight($0).formatted(.number.precision(.fractionLength(0...2))) } ?? "0",
                        minus: { model.adjustWeight(exerciseIndex: exerciseIndex, setIndex: setIndex, by: -weightStep) },
                        plus: { model.adjustWeight(exerciseIndex: exerciseIndex, setIndex: setIndex, by: weightStep) })
            }
            if mode.recordsRepetitions {
                stepper("Reps", valueText(set, mode: mode),
                        minus: { reps(exerciseIndex, setIndex, -1, unilateral: unilateral) },
                        plus: { reps(exerciseIndex, setIndex, 1, unilateral: unilateral) })
            } else if Self.timed(mode) {
                stepper("Seconds", "\(set.durationS ?? set.targetDurationS ?? 0)",
                        minus: { model.adjustDuration(exerciseIndex: exerciseIndex, setIndex: setIndex, by: -5) },
                        plus: { model.adjustDuration(exerciseIndex: exerciseIndex, setIndex: setIndex, by: 5) })
            }
            // LOCAL PATCH 215: distance, as the original logger steps it.
            if mode == .distanceWeight || mode == .distanceDuration {
                stepper("Metres", set.distanceM.map { "\(Int($0.rounded()))" } ?? "0",
                        minus: { model.adjustDistance(exerciseIndex: exerciseIndex, setIndex: setIndex, by: -10) },
                        plus: { model.adjustDistance(exerciseIndex: exerciseIndex, setIndex: setIndex, by: 10) })
            }
        }
        // LOCAL PATCH 215: a held set counts itself down, as in the original logger.
        if Self.timed(mode), model.activeTimer?.kind != .timedSet {
            Button { model.startTimedSet(exerciseIndex: exerciseIndex, setIndex: setIndex) } label: {
                Label("Start the timer", systemImage: "timer")
            }
            .buttonStyle(KernButtonStyle(kind: .secondary, tint: Statement.good, compact: true))
            .padding(.top, 8)
        }
    }

    private func reps(_ exerciseIndex: Int, _ setIndex: Int, _ delta: Int, unilateral: Bool) {
        let set = model.draft.exercises[exerciseIndex].sets[setIndex]
        if unilateral, set.reps == nil, set.leftReps != nil || set.rightReps != nil {
            model.adjustSideReps(exerciseIndex: exerciseIndex, setIndex: setIndex, left: true, by: delta)
            model.adjustSideReps(exerciseIndex: exerciseIndex, setIndex: setIndex, left: false, by: delta)
        } else {
            model.adjustReps(exerciseIndex: exerciseIndex, setIndex: setIndex, by: delta)
        }
    }

    private func stepper(_ label: String, _ value: String, minus: @escaping () -> Void, plus: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.kern(.caption)).foregroundStyle(Statement.dim)
            HStack(spacing: 0) {
                Button(action: minus) {
                    Image(systemName: "minus").font(.system(size: 14, weight: .semibold)).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.kernPlain)
                .accessibilityLabel("Less")
                Text(value).font(.kern(size: 20, .semibold)).monospacedDigit().frame(maxWidth: .infinity)
                    .lineLimit(1).minimumScaleFactor(0.7)
                Button(action: plus) {
                    Image(systemName: "plus").font(.system(size: 14, weight: .semibold)).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.kernPlain)
                .accessibilityLabel("More")
            }
            .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous))
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(label) \(value)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: plus()
            case .decrement: minus()
            @unknown default: break
            }
        }
    }

    // MARK: Rest

    private func restCard(_ timer: WorkoutTimerState) -> some View {
        StatementCard {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let now = Int(context.date.timeIntervalSince1970)
                let total = max(1, timer.endsAtTs - timer.startedAtTs)
                let left = timer.pausedRemainingSeconds ?? max(0, timer.endsAtTs - now)
                VStack(alignment: .leading, spacing: 0) {
                    KernEyebrow(text: timer.kind == .timedSet ? "Holding" : "Rest",
                                trailing: "\(KernWorkoutUnits.clock(TimeInterval(left))) left of \(KernWorkoutUnits.clock(TimeInterval(total)))",
                                icon: "timer", tint: Statement.good)
                    KernBar(fraction: Double(left) / Double(total), color: Statement.good, height: 8).padding(.top, 10)
                }
            }
            HStack(spacing: 8) {
                if timer.kind == .timedSet {
                    chip("Done") { model.finishTimedSet() }
                } else {
                    chip("−15 s") { model.adjustTimer(by: -15) }
                    chip("+15 s") { model.adjustTimer(by: 15) }
                    chip("Skip") { model.skipRest() }
                }
            }
            .padding(.top, 12)
        }
    }

    private func chip(_ text: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text).font(.kern(.subheadline, .semibold)).monospacedDigit()
                .frame(maxWidth: .infinity, minHeight: 42)
                .background(Color.white.opacity(0.08), in: Capsule())
        }
        .buttonStyle(.kernPlain)
    }

    // MARK: Next

    @ViewBuilder private var upNext: some View {
        let start = shownIndex + 1
        let rest = Array(model.draft.exercises.enumerated()).dropFirst(start)
        if !rest.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(rest.enumerated()), id: \.element.element.id) { offset, item in
                        Button { show(item.offset) } label: {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(offset == 0 ? "Next" : "Then").font(.kern(.caption2)).foregroundStyle(Statement.dim)
                                Text("\(title(item.element)) \(sets(item.element))").font(.kern(.footnote)).lineLimit(1)
                            }
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous))
                        }
                        .buttonStyle(.kernPlain)
                    }
                }
            }
            .scrollClipDisabled()
        }
    }

    /// LOCAL PATCH 203: another exercise, at any point of the session.
    private var addExerciseButton: some View {
        Button { addingExercise = true } label: {
            Label("Add exercise", systemImage: "plus").font(.kern(.footnote, .semibold))
                .padding(.horizontal, 14).frame(height: 36)
                .background(Color.white.opacity(0.05), in: Capsule())
        }
        .buttonStyle(.kernPlain)
        .foregroundStyle(Statement.energy)
    }

    /// The same library and the same `addExercise` the original logger uses; the page then shows the new
    /// exercise. LOCAL PATCH 217: Kern's library.
    private var exercisePicker: some View {
        NavigationStack {
            KernExerciseLibrary(
                exercises: session.context.exercises.isEmpty ? exercises : session.context.exercises,
                performance: performance,
                mode: replacing == nil ? .addToWorkout : .replace,   // LOCAL PATCH 215: Change exercise too
                onPick: { exercise in
                    if let replacing {
                        model.replaceExercise(replacing, with: exercise)
                        self.replacing = nil
                    } else {
                        model.addExercise(exercise)
                        picked = model.draft.exercises.count - 1
                    }
                    pickedSet = nil
                    addingExercise = false
                },
                onSave: { exercise in Task { await session.saveExercise(exercise) } })
        }
    }

    private func sets(_ entry: NativeWorkoutExercise) -> String {
        let open = entry.sets.filter { !$0.isCompleted }
        guard let first = open.first ?? entry.sets.first else { return "" }
        let count = open.isEmpty ? entry.sets.count : open.count
        if let reps = first.reps { return "\(count) × \(reps)" }
        return "\(count) sets"
    }

    // MARK: Done

    private var doneButton: some View {
        let index = shownIndex
        let editing = model.draft.exercises.indices.contains(index) ? editingSet(index) : nil
        return VStack(spacing: 0) {
            if let editing {
                Button {
                    if hapticsEnabled { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
                    model.toggleSet(exerciseIndex: index, setIndex: editing)
                    pickedSet = nil
                    // The next open set may be in another exercise; follow it.
                    picked = nil
                } label: {
                    Text(doneTitle(index, editing))
                }
                .buttonStyle(KernButtonStyle(tint: Statement.text))
            } else if index < model.draft.exercises.count - 1 {
                Button { show(index + 1) } label: { Text("Next exercise") }
                    .buttonStyle(KernButtonStyle(tint: Statement.text))
            } else {
                Button { requestFinish() } label: { Text("Finish workout") }
                    .buttonStyle(KernButtonStyle(tint: Statement.good))
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 8)
    }

    private func doneTitle(_ index: Int, _ setIndex: Int) -> String {
        let set = model.draft.exercises[index].sets[setIndex]
        if set.phase == .warmup { return "Warm-up done" }
        return "Set \(setIndex + 1) done"
    }

    // MARK: Finish

    private func requestFinish() {
        let validation = NativeWorkoutEngine.completionValidation(for: model.draft)
        if validation.state == .partial { confirmingPartial = true } else { finishing = true }
    }

    private func finishNow() {
        Task {
            if let workout = await model.finish() { session.strengthFinished(workout) }
        }
    }

    /// The session rating before it is saved, as the original logger asks it (`SessionEffortPicker`).
    private var finishSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Finish session").font(.kern(size: 24, .medium)).tracking(-0.4).padding(.top, 22)
            Text("\(model.completedSetCount) sets · \(TrainingPreferences.formattedVolume(model.completedVolumeKg)) lifted")
                .font(.kern(.subheadline)).foregroundStyle(Statement.dim).monospacedDigit()
            StatementCard {
                KernEyebrow(text: "How hard was the whole session?", trailing: "1 to 10")
                KernSessionEffortPicker(value: $sessionRpe).padding(.top, 10)   // LOCAL PATCH 215
                Text("One number for the whole session, so a leg day can be compared with a run.")
                    .font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 6)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button {
                model.sessionRPE = sessionRpe
                finishing = false
                finishNow()
            } label: { Text("Save session") }
            .buttonStyle(KernButtonStyle(tint: Statement.good))
        }
        .padding(.horizontal, 16).padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Statement.ground.ignoresSafeArea())
        .foregroundStyle(Statement.text)
        .presentationDetents([.height(420)])
        .presentationDragIndicator(.visible)
    }
}

// MARK: - LOCAL PATCH 215: everything the original logger offered, from this page's menus

extension KernSetLoggerView {
    fileprivate var effortPreference: TrainingEffortPreference { TrainingEffortPreference(rawValue: effortRaw) ?? .rpe }
    /// The effort column shows when Settings › Training asks for set effort at all.
    fileprivate var effortShown: Bool { effortPreference != .off }

    private func weightStep(_ entry: NativeWorkoutExercise) -> Double {
        TrainingPreferences.weightStep(for: entry.equipmentSnapshot?.equipmentIds ?? byId[entry.exerciseId]?.equipmentIds ?? [])
    }

    /// The exercise's ⋯: its rest and note, more sets, the plate calculator, superset and order, its history,
    /// added weight, skipping, changing and removing it. The same model calls as the original logger's menu.
    fileprivate func exerciseMenu(_ index: Int, _ entry: NativeWorkoutExercise, mode: TrainingMeasurementMode) -> some View {
        let name = title(entry)
        let ref = KernLoggerExercise(id: entry.id, exerciseId: entry.exerciseId, title: name)
        let count = model.draft.exercises.count
        return Menu {
            Button { restFor = ref } label: {
                Label("Rest: \(entry.restSeconds == 0 ? "off" : KernTrainingUnits.rest(entry.restSeconds))", systemImage: "timer")
            }
            Button { noteFor = ref } label: {
                Label(entry.note == nil ? "Add a note" : "Edit the note", systemImage: "square.and.pencil")
            }
            Button { model.addWarmup(to: entry.id, mode: mode, incrementKg: weightStep(entry)) } label: {
                Label("Add warm-up sets", systemImage: "flame")
            }
            Button { model.addSet(to: entry.id) } label: { Label("Add a set", systemImage: "plus") }
            if mode == .weightReps {
                Button { plateFor = KernLoggerPlate(kg: entry.sets.first { $0.phase == .work }?.weightKg ?? 60) } label: {
                    Label("Plate calculator", systemImage: "circle.grid.2x1")
                }
            }
            Divider()
            if index + 1 < count {
                Button { model.supersetWithNext(exerciseIndex: index) } label: { Label("Superset with the next", systemImage: "link") }
            }
            if let group = entry.supersetId {
                Button { model.dissolveSuperset(group) } label: { Label("End the superset", systemImage: "link.badge.plus") }
            }
            Button {
                model.moveExercise(entry.id, by: -1)
                picked = index - 1
            } label: { Label("Move up", systemImage: "arrow.up") }
            .disabled(index == 0)
            Button {
                model.moveExercise(entry.id, by: 1)
                picked = index + 1
            } label: { Label("Move down", systemImage: "arrow.down") }
            .disabled(index + 1 >= count)
            Divider()
            Button { historyFor = ref } label: { Label("History", systemImage: "clock.arrow.circlepath") }
            // A movement the catalogue calls bodyweight can still carry a plate (issue #43).
            if mode == .bodyweightReps || mode == .repetitions {
                let on = model.recordsAddedWeight(exerciseIndex: index)
                Button { model.setRecordsAddedWeight(exerciseIndex: index, !on) } label: {
                    Label(on ? "Stop recording added weight" : "Record added weight", systemImage: "scalemass")
                }
            }
            if entry.sets.contains(where: { !$0.isCompleted }) {
                Button {
                    model.skipExercise(entry.id)
                    picked = nil
                    pickedSet = nil
                } label: { Label("Skip the sets left", systemImage: "forward.end") }
            }
            Button {
                replacing = entry.id
                addingExercise = true
            } label: { Label("Change exercise", systemImage: "arrow.left.arrow.right") }
            Button(role: .destructive) {
                model.removeExercise(entry.id)
                picked = nil
                pickedSet = nil
            } label: { Label("Remove exercise", systemImage: "trash") }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Statement.body)
                .frame(width: 32, height: 32)
                .background(Color.white.opacity(0.06), in: Circle())
        }
        .accessibilityLabel("Options for \(name)")
    }

    /// The exercise's superset partner, its note and why its prescription moved, under its last line.
    @ViewBuilder fileprivate func exerciseNotes(_ index: Int, _ entry: NativeWorkoutExercise) -> some View {
        let partners = entry.supersetId.map { group in
            model.draft.exercises.filter { $0.supersetId == group && $0.id != entry.id }.map { title($0) }
        } ?? []
        if !partners.isEmpty {
            Label("Superset with \(partners.joined(separator: ", "))", systemImage: "link")
                .font(.kern(.caption, .medium)).foregroundStyle(Statement.vitals).padding(.top, 4)
        }
        if let note = entry.note {
            Button { noteFor = KernLoggerExercise(id: entry.id, exerciseId: entry.exerciseId, title: title(entry)) } label: {
                Label(note, systemImage: "note.text").font(.kern(.caption)).foregroundStyle(Statement.body)
                    .multilineTextAlignment(.leading).lineLimit(3)
            }
            .buttonStyle(.kernPlain)
            .padding(.top, 4)
        }
        if let reason = entry.progressionReason, let short = ProgressionReasonText.short(reason) {
            Label(ProgressionReasonText.text(reason) ?? short, systemImage: ProgressionReasonText.symbol(reason))
                .font(.kern(.caption)).foregroundStyle(Statement.energy).padding(.top, 4)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// "W", "1", "D", "RP", "A", "F", as the original logger numbers its sets.
    private func setLabel(_ set: NativeWorkoutSet, number: Int?) -> String {
        if set.phase == .warmup { return "W" }
        if set.parentSetId != nil { return set.intensifier == .restPause ? "RP" : "D" }
        switch set.intensifier {
        case .none: return number.map(String.init) ?? "–"
        case .dropSet: return "D"
        case .restPause: return "RP"
        case .amrap: return "A"
        case .failure: return "F"
        }
    }

    fileprivate func setTitle(_ exerciseIndex: Int, _ setIndex: Int) -> String {
        let entry = model.draft.exercises[exerciseIndex]
        let set = entry.sets[setIndex]
        let number = NativeWorkoutEngine.workingSetNumber(of: setIndex, in: entry.sets)
        return "\(title(entry)), " + (set.phase == .warmup ? "warm-up" : "set \(number.map(String.init) ?? setLabel(set, number: nil))")
    }

    /// A set's number as its menu: what kind of set it is, its effort, typed values, copy, duplicate, remove.
    fileprivate func setMenu(_ exerciseIndex: Int, _ setIndex: Int, _ set: NativeWorkoutSet, mode: TrainingMeasurementMode) -> some View {
        let entry = model.draft.exercises[exerciseIndex]
        let label = setLabel(set, number: NativeWorkoutEngine.workingSetNumber(of: setIndex, in: entry.sets))
        let plainSet = set.intensifier == .none && set.parentSetId == nil
        return Menu {
            Button { model.setKind(exerciseIndex: exerciseIndex, setIndex: setIndex, phase: .work, intensifier: .none) } label: {
                Label("Working set", systemImage: set.phase == .work && set.intensifier == .none ? "checkmark" : "circle")
            }
            Button { model.setKind(exerciseIndex: exerciseIndex, setIndex: setIndex, phase: .warmup, intensifier: .none) } label: {
                Label("Warm-up", systemImage: set.phase == .warmup ? "checkmark" : "flame")
            }
            Button { model.setKind(exerciseIndex: exerciseIndex, setIndex: setIndex, phase: .work, intensifier: .amrap) } label: {
                Label("As many as possible", systemImage: set.intensifier == .amrap ? "checkmark" : "infinity")
            }
            Button { model.setKind(exerciseIndex: exerciseIndex, setIndex: setIndex, phase: .work, intensifier: .failure) } label: {
                Label("To failure", systemImage: set.intensifier == .failure ? "checkmark" : "bolt")
            }
            if set.phase == .work && set.parentSetId == nil {
                Button { model.addTechniqueSegment(exerciseIndex: exerciseIndex, setIndex: setIndex, intensifier: .dropSet) } label: {
                    Label("Add a drop set", systemImage: "arrow.down.right")
                }
                Button { model.addTechniqueSegment(exerciseIndex: exerciseIndex, setIndex: setIndex, intensifier: .restPause) } label: {
                    Label("Add a rest-pause", systemImage: "pause.circle")
                }
            }
            Divider()
            Button {
                effortFor = KernLoggerSet(exerciseIndex: exerciseIndex, setIndex: setIndex, title: setTitle(exerciseIndex, setIndex))
            } label: {
                Label(set.effort.map { "Effort \(KernEffortColor.text($0))" } ?? "Rate the effort", systemImage: "gauge.medium")
            }
            if Self.weighted(mode) {
                Button { startTyping(.weight, exerciseIndex, setIndex) } label: { Label("Type the weight", systemImage: "keyboard") }
            }
            if mode.recordsRepetitions {
                Button { startTyping(.reps, exerciseIndex, setIndex) } label: { Label("Type the reps", systemImage: "keyboard") }
            }
            if Self.timed(mode) {
                Button { startTyping(.seconds, exerciseIndex, setIndex) } label: { Label("Type the time", systemImage: "keyboard") }
            }
            if mode == .distanceWeight || mode == .distanceDuration {
                Button { startTyping(.distance, exerciseIndex, setIndex) } label: { Label("Type the distance", systemImage: "keyboard") }
            }
            Divider()
            Button { model.copySetDown(exerciseIndex: exerciseIndex, setIndex: setIndex) } label: {
                Label("Copy to the sets below", systemImage: "arrow.down.to.line")
            }
            .disabled(!model.canCopySetDown(exerciseIndex: exerciseIndex, setIndex: setIndex))
            Button { model.duplicateSet(exerciseIndex: exerciseIndex, setIndex: setIndex) } label: {
                Label("Duplicate set", systemImage: "plus.square.on.square")
            }
            Button(role: .destructive) {
                pickedSet = nil
                model.removeSet(exerciseIndex: exerciseIndex, setIndex: setIndex)
            } label: { Label("Remove this set", systemImage: "trash") }
            .disabled(!model.canRemoveSet(exerciseIndex: exerciseIndex, setIndex: setIndex))
        } label: {
            Text(label).font(.kern(.footnote, .semibold))
                .foregroundStyle(set.phase == .warmup ? KernSoft.amber : plainSet ? Statement.dim : Statement.energy)
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(width: 22, height: 34, alignment: .leading)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Set \(label) options")
    }

    private func startTyping(_ field: KernLoggerTyping.Field, _ exerciseIndex: Int, _ setIndex: Int) {
        let set = model.draft.exercises[exerciseIndex].sets[setIndex]
        let unit = TrainingPreferences.weightUnit
        let current: String
        switch field {
        case .weight:
            // LOCAL PATCH 225: open on the weight the stepper shows, which is the carried one when the set has none.
            let shown = set.weightKg ?? NativeWorkoutEngine.carriedWeight(before: setIndex, in: model.draft.exercises[exerciseIndex].sets)
            current = shown.map { TrainingPreferences.displayWeight($0, unit: unit).formatted(.number.precision(.fractionLength(0...2)).grouping(.never)) } ?? ""
        case .reps: current = set.reps.map(String.init) ?? ""
        case .seconds: current = (set.durationS ?? set.targetDurationS).map(String.init) ?? ""
        case .distance: current = set.distanceM.map { "\(Int($0.rounded()))" } ?? ""
        }
        typedText = current
        pickedSet = set.id
        typing = KernLoggerTyping(exerciseIndex: exerciseIndex, setIndex: setIndex, field: field)
    }

    fileprivate func commitTyping() {
        guard let request = typing else { return }
        typing = nil
        let e = request.exerciseIndex
        let s = request.setIndex
        guard model.draft.exercises.indices.contains(e), model.draft.exercises[e].sets.indices.contains(s) else { return }
        let value = Double(typedText.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces))
        switch request.field {
        case .weight:
            model.setWeight(exerciseIndex: e, setIndex: s,
                            kg: value.map { TrainingPreferences.kilograms(fromDisplay: $0, unit: TrainingPreferences.weightUnit) })
        case .reps:
            model.setReps(exerciseIndex: e, setIndex: s, reps: value.map { Int($0.rounded()) })
        case .seconds:
            guard let value else { return }
            let old = model.draft.exercises[e].sets[s].durationS ?? 0
            model.adjustDuration(exerciseIndex: e, setIndex: s, by: Int(value.rounded()) - old)
        case .distance:
            model.setDistance(exerciseIndex: e, setIndex: s, meters: value)
        }
    }
}

/// An exercise of the running session a sheet is about.
struct KernLoggerExercise: Identifiable {
    let id: UUID
    let exerciseId: String
    let title: String
}

/// A set of the running session a sheet is about.
struct KernLoggerSet: Identifiable {
    let exerciseIndex: Int
    let setIndex: Int
    let title: String
    var id: String { "\(exerciseIndex)-\(setIndex)" }
}

/// The weight the plate calculator opens on.
struct KernLoggerPlate: Identifiable {
    let id = UUID()
    let kg: Double
}

/// A value typed in place of the steppers.
struct KernLoggerTyping: Identifiable {
    enum Field { case weight, reps, seconds, distance }
    let exerciseIndex: Int
    let setIndex: Int
    let field: Field
    var id: String { "\(exerciseIndex)-\(setIndex)-\(field)" }

    var title: String {
        switch field {
        case .weight: return "Weight (\(TrainingPreferences.weightUnit.symbol))"
        case .reps: return "Reps"
        case .seconds: return "Seconds"
        case .distance: return "Metres"
        }
    }
    var prompt: String { "0" }
    var decimal: Bool { field == .weight || field == .distance }
}

/// The logger's sheets, apart so the page's own chain stays short enough for the type checker.
struct KernLoggerSheets: ViewModifier {
    @ObservedObject var model: NativeWorkoutSessionModel
    let exercises: [TrainingExercise]
    let performance: TrainingPerformanceHistory
    @Binding var plateFor: KernLoggerPlate?
    @Binding var restFor: KernLoggerExercise?
    @Binding var noteFor: KernLoggerExercise?
    @Binding var historyFor: KernLoggerExercise?
    @Binding var effortFor: KernLoggerSet?
    @Binding var writingWorkoutNote: Bool
    @Binding var addingRoutine: Bool
    @EnvironmentObject private var session: ActiveSessionController
    @AppStorage(TrainingPreferences.effortKey) private var effortRaw = TrainingEffortPreference.rpe.rawValue

    private func exercise(_ id: UUID) -> NativeWorkoutExercise? { model.draft.exercises.first { $0.id == id } }

    private func set(_ ref: KernLoggerSet) -> NativeWorkoutSet? {
        guard model.draft.exercises.indices.contains(ref.exerciseIndex),
              model.draft.exercises[ref.exerciseIndex].sets.indices.contains(ref.setIndex) else { return nil }
        return model.draft.exercises[ref.exerciseIndex].sets[ref.setIndex]
    }

    private var preferredScale: TrainingEffortScale { effortRaw == TrainingEffortPreference.rir.rawValue ? .rir : .rpe }

    func body(content: Content) -> some View {
        content
            .sheet(item: $plateFor) { KernPlateCalculator(targetKg: $0.kg) }
            .sheet(item: $restFor) { ref in
                KernRestSheet(title: ref.title, seconds: exercise(ref.id)?.restSeconds ?? 90) { model.setRestSeconds(ref.id, $0) }
            }
            .sheet(item: $noteFor) { ref in
                KernNoteSheet(title: ref.title, prompt: "Seat height, grip, how it felt", note: exercise(ref.id)?.note ?? "") {
                    model.setExerciseNote(ref.id, $0)
                }
            }
            .sheet(item: $historyFor) { ref in historySheet(ref) }
            .sheet(item: $effortFor) { ref in effortSheet(ref) }
            .sheet(isPresented: $writingWorkoutNote) {
                KernNoteSheet(title: "Workout note", prompt: "How it went, what to change next time", note: model.draft.note ?? "") {
                    model.setWorkoutNote($0)
                }
            }
            .sheet(isPresented: $addingRoutine) { routinePicker }
    }

    private func historySheet(_ ref: KernLoggerExercise) -> some View {
        let mode = exercises.first { $0.id == ref.exerciseId }?.mode ?? .weightReps
        return KernExerciseHistorySheet(title: ref.title, mode: mode,
                                        entries: Array(performance.entries(for: ref.exerciseId).reversed()),
                                        records: performance.records(for: ref.exerciseId, mode: mode))
    }

    private func effortSheet(_ ref: KernLoggerSet) -> some View {
        let current = set(ref)?.effort
        let scale = current?.scale ?? preferredScale
        return KernEffortSheet(scale: scale, current: current, title: ref.title) { value in
            if let value {
                model.setEffort(exerciseIndex: ref.exerciseIndex, setIndex: ref.setIndex, scale: scale, value: value)
            } else {
                model.clearEffort(exerciseIndex: ref.exerciseIndex, setIndex: ref.setIndex)
            }
        }
    }

    /// Another routine into the running session, as the original logger's "Add routine".
    private var routinePicker: some View {
        KernSheetPage(title: "Add a routine", subtitle: "Its exercises join this session") {
            StatementCard {
                ForEach(Array(session.context.plan.routines.enumerated()), id: \.element.id) { index, routine in
                    if index > 0 { StatementRule() }
                    Button {
                        model.addRoutine(routine, context: session.context)
                        addingRoutine = false
                    } label: {
                        KernRow(label: routine.title, detail: "\(routine.exercises.count) exercises", stacked: true) {
                            Image(systemName: "plus").font(.system(size: 13, weight: .semibold)).foregroundStyle(Statement.energy)
                        }
                    }
                    .buttonStyle(.kernPlain)
                }
            }
        }
    }
}

/// LOCAL PATCH (Kern 1.1.5): the logger's heart rate ring. Only this watches the smoothed heart rate.
private struct KernSetLoggerHeartRing: View {
    @StateObject private var heart = KernWatched.modelValue { $0.bpm }
    @EnvironmentObject private var profile: ProfileStore

    private var bpm: Int? {
        #if DEBUG
        if WorkoutLoggerDemo.isOn { return 142 }
        #endif
        return heart.object.bpm
    }

    var body: some View {
        let max = Double(profile.hrZoneSet.zones.last?.upper ?? 190)
        KernRing(fraction: bpm.map { Double($0) / max }, colors: KernSoft.heart, diameter: 64, lineWidth: 6) {
                VStack(spacing: 0) {
                    Text(bpm.map(String.init) ?? "–").font(.kern(size: 16, .semibold)).monospacedDigit()
                    Image(systemName: "heart.fill").font(.system(size: 8)).foregroundStyle(Statement.heart)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(bpm.map { "Heart rate \($0)" } ?? "No heart rate")
    }
}
