import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandTraining
import WhoopStore

// LOCAL PATCH 198 (not upstream): the training pages in Kern's Soft look. The Workouts tab gets this week's
// plan, today's routine with its Start, Zone 2 minutes and the week's sets; the Plan page shows the week,
// the block and the routines. Nothing here plans or scores anything: the plan, the block and the routines
// are the original app's (`TrainingHubModel`, `TrainingPlan`, `TrainingBlockState`, `SessionEstimate`), and
// the editors are still the original sheets.

/// The week as the training pages count it: Monday to Sunday, today's routines from the plan.
@MainActor
enum KernTrainingWeek {
    static var calendar: Calendar {
        var c = Calendar.current
        c.firstWeekday = 2   // Monday, as `KernWeekTrainingCard`
        return c
    }

    /// Monday to Sunday of the week holding `date`.
    static func days(of date: Date = Date()) -> [Date] {
        guard let start = calendar.dateInterval(of: .weekOfYear, for: date)?.start else { return [] }
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    /// The routines the plan holds for a day: its own change for that day first, then its weekday.
    static func routines(_ plan: TrainingPlan, on date: Date) -> [TrainingRoutine] {
        plan.routines(day: TrainingHubModel.dayString(date), weekday: TrainingHubModel.weekday(date))
    }

    /// "4 × 6 · 82.5 kg" for one exercise of a routine: its working sets, their reps and the first weight.
    static func prescription(_ entry: RoutineExercise) -> String {
        let work = entry.sets.filter { $0.phase == .work }
        let sets = work.isEmpty ? entry.sets : work
        guard let first = sets.first else { return "" }
        var text = "\(sets.count)"
        if let low = first.repsMin {
            let high = first.repsMax ?? low
            text += " × " + (high > low ? "\(low)–\(high)" : "\(low)")
        } else if let seconds = first.targetDurationS {
            text += " × \(seconds) s"
        } else {
            text += sets.count == 1 ? " set" : " sets"
        }
        if let kg = first.targetWeightKg, kg > 0 { text += " · " + TrainingPreferences.formattedWeight(kg) }
        return text
    }

    /// Working sets in a routine, for the week's planned total.
    static func workSets(_ routine: TrainingRoutine) -> Int {
        routine.exercises.reduce(0) { $0 + $1.sets.filter { $0.phase == .work }.count }
    }

    /// Working sets ticked in the sessions saved this week.
    static func workSetsDone(_ workouts: [NativeWorkout], week: [Date]) -> Int {
        guard let first = week.first, let end = calendar.date(byAdding: .day, value: 7, to: first) else { return 0 }
        let from = Int(first.timeIntervalSince1970), to = Int(end.timeIntervalSince1970)
        return workouts.filter { $0.startedAt >= from && $0.startedAt < to }
            .reduce(0) { total, workout in
                total + workout.exercises.reduce(0) { $0 + $1.sets.filter { $0.isCompleted && $0.phase == .work }.count }
            }
    }

    /// LOCAL PATCH 207: kilograms lifted in completed working sets this week so far, against the same days of
    /// last week (Monday up to this weekday). Reps × weight; a set without a weight counts nothing.
    static func strengthLoad(_ workouts: [NativeWorkout], today: Date = Date())
        -> (value: String, detail: String, change: Double?) {
        let week = days(of: today)
        guard let monday = week.first,
              let lastMonday = calendar.date(byAdding: .day, value: -7, to: monday),
              let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: today)),
              let lastTomorrow = calendar.date(byAdding: .day, value: -7, to: tomorrow)
        else { return ("–", "No week to compare", nil) }
        func volume(_ from: Date, _ to: Date) -> Double {
            let a = Int(from.timeIntervalSince1970), b = Int(to.timeIntervalSince1970)
            var total = 0.0
            for workout in workouts where workout.startedAt >= a && workout.startedAt < b {
                for exercise in workout.exercises {
                    for set in exercise.sets where set.isCompleted && set.phase == .work {
                        let kg: Double = set.weightKg ?? 0
                        let reps: Double = Double(set.reps ?? 0)
                        total += kg * reps
                    }
                }
            }
            return total
        }
        let now = volume(monday, tomorrow), before = volume(lastMonday, lastTomorrow)
        let lifted = now > 0 ? "\(TrainingPreferences.formattedWeight(now.rounded())) lifted" : "Nothing lifted yet"
        guard before > 0 else { return (now > 0 ? "new" : "–", lifted + " · nothing last week", nil) }
        // Nothing yet this week is no fall: the week has not started its lifting.
        guard now > 0 else {
            return ("–", "Nothing lifted yet · \(TrainingPreferences.formattedWeight(before.rounded())) by now last week", nil)
        }
        let change = (now - before) / before
        let percent = Int((change * 100).rounded())
        let value = percent == 0 ? "same" : percent > 0 ? "up \(percent) %" : "down \(-percent) %"
        return (value, lifted + " · same days last week", change)
    }

    /// "Bench press, row, overhead press" from a routine's first three exercises.
    static func summary(_ routine: TrainingRoutine, titles: [String: TrainingExercise]) -> String {
        let names = routine.exercises.prefix(3).compactMap { titles[$0.exerciseId]?.title }
        let count = routine.exercises.count
        let head = names.joined(separator: ", ")
        if head.isEmpty { return count == 1 ? "1 exercise" : "\(count) exercises" }
        return count > names.count ? "\(head) · \(count) exercises" : head
    }

    /// The plan being followed and where it is in its block, for the line under a page's title.
    static func planLine(_ model: TrainingHubModel, today: Date = Date()) -> String? {
        guard let program = model.activeStrengthProgram else { return nil }
        if let state = TrainingBlockState.resolve(block: program.block, today: Repository.localDayKey(today)) {
            return state.isFinished ? "\(program.title) · block finished"
                : "Week \(state.week) of \(state.weeks) · \(program.title)"
        }
        return program.title
    }
}

// MARK: - The week strip

/// Monday to Sunday: a tick for a day with a workout, the plan's colour for a day still to come, a grey dot
/// for a rest day. Today stands out.
struct KernPlanWeekCard: View {
    let plan: TrainingPlan
    /// Workouts of the last weeks, any kind, from the Workouts page's list.
    let workouts: [KernDayWorkout]

    var body: some View {
        let calendar = KernTrainingWeek.calendar
        let week = KernTrainingWeek.days()
        let today = calendar.startOfDay(for: Date())
        let doneDays = Set(workouts.map { calendar.startOfDay(for: Date(timeIntervalSince1970: TimeInterval($0.row.startTs))) })
        let planned = week.filter { !KernTrainingWeek.routines(plan, on: $0).isEmpty }
        let done = week.filter { doneDays.contains($0) }
        StatementCard {
            KernEyebrow(text: "This week", trailing: planned.isEmpty
                        ? (done.count == 1 ? "1 workout" : "\(done.count) workouts")
                        : "\(done.count) of \(planned.count) done",
                        icon: "calendar", tint: Statement.energy)
            HStack(spacing: 4) {
                ForEach(week, id: \.self) { day in
                    cell(day, isToday: day == today, done: doneDays.contains(day),
                         planned: !KernTrainingWeek.routines(plan, on: day).isEmpty, past: day < today)
                }
            }
            .padding(.top, 10)
            HStack(spacing: 12) {
                legend(Statement.good, "Done")
                legend(Statement.energy, "Strength planned")
                legend(Statement.raised, "Rest")
            }
            .padding(.top, 9)
        }
    }

    private func cell(_ day: Date, isToday: Bool, done: Bool, planned: Bool, past: Bool) -> some View {
        VStack(spacing: 2) {
            Text(day.formatted(.dateTime.weekday(.narrow))).font(.kern(.caption2)).foregroundStyle(Statement.dim)
            Text(day.formatted(.dateTime.day())).font(.kern(.caption, .semibold)).monospacedDigit()
                .foregroundStyle(isToday ? Statement.text : Statement.body)
                .padding(.bottom, 4)
            if done {
                Image(systemName: "checkmark").font(.system(size: 8, weight: .heavy))
                    .foregroundStyle(Statement.ground)
                    .frame(width: 15, height: 15)
                    .background(Statement.good, in: Circle())
            } else {
                Circle().fill(planned && !past ? Statement.energy : Statement.raised)
                    .frame(width: 8, height: 8)
                    .frame(width: 15, height: 15)
            }
        }
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity)
        .background(Color.white.opacity(isToday ? 0.10 : 0.03), in: RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Statement.longDay(day) + (done ? ", done" : planned ? (past ? ", planned, missed" : ", planned") : ", rest"))
        .accessibilityAddTraits(isToday ? .isSelected : [])
    }

    private func legend(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).font(.kern(.caption)).foregroundStyle(Statement.dim)
        }
    }
}

// MARK: - Today

/// The one lifted card on the Workouts page: what the plan holds for today and its Start.
struct KernTodayPlanCard: View {
    @ObservedObject var model: TrainingHubModel
    let workouts: [KernDayWorkout]
    let onOther: () -> Void

    @EnvironmentObject private var session: ActiveSessionController
    @EnvironmentObject private var repo: Repository
    // LOCAL PATCH (Kern 1.1.5): redraws when what it shows changes, not with every heartbeat (KernWatch).
    @StateObject private var appWatch = KernWatched.modelValue { $0.activeWorkout != nil }
    private var app: AppModel { appWatch.object }

    private var today: [TrainingRoutine] { KernTrainingWeek.routines(model.plan, on: Date()) }

    private var doneToday: Bool {
        let start = Calendar.current.startOfDay(for: Date())
        return workouts.contains { Date(timeIntervalSince1970: TimeInterval($0.row.startTs)) >= start }
    }

    private var charge: Double? {
        let key = Repository.logicalDayKey(Date())
        return ChargeDisplay.resolve(days: repo.days, displayDay: repo.today ?? repo.days.last(where: { $0.day == key }),
                                     selectedDayKey: key, isToday: true).pct
    }

    var body: some View {
        StatementCard(lifted: true) {
            KernEyebrow(text: "Today", trailing: charge.map { "Charge \(Int($0.rounded())) · \(KernChargePlan.advice(charge: $0))" })
            if !model.loaded {
                RoundedRectangle(cornerRadius: KernRadius.small).fill(Statement.raised).frame(height: 120).padding(.top, 10)
            } else if today.isEmpty {
                restDay
            } else {
                planned
            }
        }
    }

    @ViewBuilder private var planned: some View {
        let title = today.map(\.title).joined(separator: " + ")
        let exercises = today.flatMap(\.exercises)
        let minutes = today.reduce(0) { $0 + SessionEstimate.minutes($1) }
        let titles = model.exerciseById
        Text(title).font(.kern(size: 21, .semibold)).tracking(-0.3).padding(.top, 8)
            .lineLimit(2)
        Text(detailLine(exercises: exercises.count, minutes: minutes))
            .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.top, 2).padding(.bottom, 6)
        ForEach(Array(exercises.prefix(4).enumerated()), id: \.element.id) { index, entry in
            if index > 0 { StatementRule() }
            KernRow(label: titles[entry.exerciseId]?.title ?? entry.exerciseId) {
                Text(KernTrainingWeek.prescription(entry)).font(.kern(.footnote)).monospacedDigit()
                    .foregroundStyle(Statement.dim)
            }
        }
        if exercises.count > 4 {
            Text("and \(exercises.count - 4) more").font(.kern(.caption)).foregroundStyle(Statement.dim)
        }
        if app.activeWorkout != nil || session.hasLiveSession {
            Button { session.present() } label: { Label("Back to your workout", systemImage: "arrow.uturn.left") }
                .buttonStyle(KernButtonStyle(tint: Statement.text))
                .padding(.top, 10)
        } else if exercises.isEmpty {
            // LOCAL PATCH 206: a cardio day from the week page holds no lifts; its Start is the workout sheet.
            Button(action: onOther) { Text("Start \(title)") }
                .buttonStyle(KernButtonStyle(tint: Statement.text))
                .padding(.top, 10)
        } else {
            Button { session.requestStrength(routines: today) } label: {
                Text(doneToday ? "Start \(title) again" : "Start \(title)")
            }
            .buttonStyle(KernButtonStyle(tint: Statement.text))
            .padding(.top, 10)
        }
    }

    @ViewBuilder private var restDay: some View {
        Text(doneToday ? "Done for today" : "Nothing planned").font(.kern(size: 21, .semibold)).tracking(-0.3).padding(.top, 8)
        Text(nextLine).font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.top, 2)
            .fixedSize(horizontal: false, vertical: true)
        Button(action: onOther) { Text("Start a workout") }
            .buttonStyle(KernButtonStyle(kind: .secondary, tint: Statement.energy))
            .padding(.top, 12)
    }

    private var nextLine: String {
        let calendar = Calendar.current
        for ahead in 1...7 {
            guard let day = calendar.date(byAdding: .day, value: ahead, to: Date()) else { continue }
            let routines = KernTrainingWeek.routines(model.plan, on: day)
            if !routines.isEmpty {
                let when = ahead == 1 ? "tomorrow" : "on " + day.formatted(.dateTime.weekday(.wide))
                return "Next: \(routines.map(\.title).joined(separator: " + ")) \(when)."
            }
        }
        return model.plan.routines.isEmpty ? "No routines yet. The Plan tab makes one or builds a week."   // LOCAL PATCH 207
            : "No day in the plan's week has a routine."
    }

    private func detailLine(exercises: Int, minutes: Int) -> String {
        var parts = [exercises == 1 ? "1 exercise" : "\(exercises) exercises"]
        if minutes > 0 { parts.append("about \(minutes) min") }
        let ids = Set(today.map(\.id))
        if let last = model.workouts.filter({ !Set($0.routineIds).isDisjoint(with: ids) }).map(\.startedAt).max() {
            let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(last))),
                                                       to: Calendar.current.startOfDay(for: Date())).day ?? 0
            parts.append(days == 0 ? "last time today" : days == 1 ? "last time yesterday" : "last time \(days) days ago")
        }
        return parts.joined(separator: " · ")
    }
}

// MARK: - The two tiles

/// Zone 2 minutes this week against the weekly target (`KernWeeklyTraining`, as the Energy card), and the
/// working sets logged this week against the sets the plan's week holds.
struct KernTrainingTiles: View {
    @ObservedObject var model: TrainingHubModel
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    @State private var zone2: Double?

    var body: some View {
        let week = KernTrainingWeek.days()
        let planned = model.plan.schedule.values.reduce(0) { total, ids in
            total + ids.compactMap { id in model.plan.routines.first { $0.id == id } }.reduce(0) { $0 + KernTrainingWeek.workSets($1) }
        }
        let done = KernTrainingWeek.workSetsDone(model.workouts, week: week)
        let load = KernTrainingWeek.strengthLoad(model.workouts)   // LOCAL PATCH 207
        KernTileRow {
            KernTile(label: "Zone 2", icon: "heart", tint: Statement.vitals,
                     value: zone2.map { "\(Int($0))" } ?? "–", unit: "/ \(Int(KernWeeklyTraining.zone2Target)) min",
                     note: "Every minute the strap saw") {
                KernBar(fraction: (zone2 ?? 0) / KernWeeklyTraining.zone2Target, color: Statement.vitals).padding(.vertical, 4)
            }
            KernTile(label: "Sets this week", icon: "dumbbell", tint: Statement.energy,
                     value: "\(done)", unit: planned > 0 ? "/ \(planned)" : "",
                     note: planned > 0 ? "Working sets the plan holds" : "Working sets logged") {
                KernBar(fraction: planned > 0 ? Double(done) / Double(planned) : (done > 0 ? 1 : 0),
                        color: Statement.energy).padding(.vertical, 4)
            }
        }
        // LOCAL PATCH 207: the lifted load against the same days of last week, as one line under the tiles.
        StatementCard {
            KernRow(label: "Strength load", detail: load.detail, stacked: true) {
                Text(load.value).font(.kern(.subheadline, .semibold)).monospacedDigit()
                    .foregroundStyle(load.change.map { $0 >= 0 ? Statement.good : Statement.body } ?? Statement.dim)
            }
            .padding(.vertical, -6)
        }
        .task(id: repo.refreshSeq) { await loadZone2() }
    }

    /// The same minutes the Energy page's training card counts.
    private func loadZone2() async {
        guard let start = KernTrainingWeek.days().first else { return }
        let buckets = await repo.hrBuckets(from: Int(start.timeIntervalSince1970), to: Int(Date().timeIntervalSince1970),
                                           bucketSeconds: 60)
        let week = KernWeeklyTraining.week(minutes: buckets.map { ($0.ts, $0.bpm) }, zones: profile.hrZoneSet) {
            Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval($0)))
        }
        if !Task.isCancelled { zone2 = week.zone2 }
    }
}

// MARK: - The plan page

// LOCAL PATCH 207: Kern's own Plan page (`KernTrainingPlanView`) is gone. The week, the block, the plans, the
// routines and every builder and import are on the Workouts page's Plan tab (KernWorkoutsHome.swift).

// MARK: - Debug: a plan to photograph

#if DEBUG
/// `-kernDemoTraining YES` (Debug builds): when the plan followed has no routines, saves an Upper / Lower plan with a six-week
/// block in its third week, four routines on Monday, Tuesday, Thursday and Friday, and sessions on the
/// planned days of this week before today. Only for simulator screenshots.
enum KernTrainingDemo {
    static var requested: Bool { UserDefaults.standard.bool(forKey: "kernDemoTraining") }

    @MainActor
    static func seedIfRequested(repo: Repository) async {
        guard requested else { return }
        await repo.prepareNativeTraining()
        // The store keeps an empty plan of its own; only a plan with routines counts as one to keep.
        guard await repo.nativeTrainingPlan().routines.isEmpty else { return }
        let started = Calendar.current.date(byAdding: .day, value: -15, to: Date()) ?? Date()
        let programId = UUID()
        func ex(_ id: String, _ sets: Int, _ reps: Int, _ kg: Double?, rest: Int = 150) -> RoutineExercise {
            RoutineExercise(exerciseId: "noop:\(id)",
                            sets: (0..<sets).map { _ in RoutineSetPlan(targetWeightKg: kg, repsMin: reps, repsMax: reps) },
                            restSeconds: rest)
        }
        let upperA = TrainingRoutine(title: "Upper A", exercises: [
            ex("barbell-bench-press", 4, 6, 80), ex("barbell-row", 4, 8, 70), ex("overhead-press", 3, 8, 45),
            ex("lat-pulldown", 3, 10, 60), ex("lateral-raise", 3, 12, 10, rest: 90), ex("barbell-curl", 3, 10, 30, rest: 90),
        ], programId: programId)
        let lowerA = TrainingRoutine(title: "Lower A", exercises: [
            ex("back-squat", 4, 5, 110, rest: 180), ex("romanian-deadlift", 3, 8, 90), ex("bulgarian-split-squat", 3, 10, 20),
            ex("leg-curl", 3, 12, 45, rest: 90), ex("calf-raise", 3, 12, 60, rest: 60),
        ], programId: programId)
        let upperB = TrainingRoutine(title: "Upper B", exercises: [
            ex("barbell-bench-press", 4, 6, 82.5), ex("pull-up", 4, 8, nil), ex("overhead-press", 3, 8, 47.5),
            ex("seated-cable-row", 3, 10, 65), ex("incline-dumbbell-press", 3, 10, 26), ex("face-pull", 3, 15, 20, rest: 60),
        ], programId: programId)
        let lowerB = TrainingRoutine(title: "Lower B", exercises: [
            ex("deadlift", 3, 5, 140, rest: 180), ex("front-squat", 3, 6, 80), ex("hip-thrust", 3, 10, 100),
            ex("leg-extension", 3, 12, 50, rest: 90),
        ], programId: programId)
        let schedule: [TrainingWeekday: [UUID]] = [.monday: [upperA.id], .tuesday: [lowerA.id],
                                                   .thursday: [upperB.id], .friday: [lowerB.id]]
        let program = TrainingProgram(id: programId, title: "Upper / Lower", kind: .strength,
                                      block: TrainingProgramBlock(weeks: 6, deloadInFinalWeek: true, progression: .weeklyLoad,
                                                                  startedOn: Repository.localDayKey(started)),
                                      schedule: schedule, isActive: true)
        do {
            try await repo.saveNativeTrainingPlan(program, routines: [upperA, lowerA, upperB, lowerB])
            try? await repo.activateNativeTrainingProgram(programId, now: started)
            // A block activated today starts today; put its start back to two weeks ago.
            if var saved = await repo.nativeTrainingPrograms().first(where: { $0.id == programId }) {
                saved.block?.startedOn = Repository.localDayKey(started)
                try? await repo.saveNativeTrainingProgram(saved)
            }
        } catch {
            NSLog("KernTrainingDemo: plan not saved: \(error)")
            return
        }
        let today = Calendar.current.startOfDay(for: Date())
        for day in KernTrainingWeek.days() where day < today {
            guard let routine = [upperA, lowerA, upperB, lowerB].first(where: { schedule[TrainingHubModel.weekday(day)]?.contains($0.id) == true })
            else { continue }
            let start = Int(day.timeIntervalSince1970) + 18 * 3600
            let exercises = routine.exercises.map { entry in
                NativeWorkoutExercise(exerciseId: entry.exerciseId, routineId: routine.id,
                                      sets: entry.sets.enumerated().map { index, plan in
                                          NativeWorkoutSet(index: index, weightKg: plan.targetWeightKg, reps: plan.repsMin, isCompleted: true)
                                      }, restSeconds: entry.restSeconds)
            }
            let workout = NativeWorkout(id: UUID(), title: routine.title, startedAt: start, endedAt: start + 55 * 60,
                                        plannedDay: TrainingHubModel.dayString(day), routineIds: [routine.id],
                                        exercises: exercises, tracker: nil)
            try? await repo.finishNativeWorkout(workout)
        }
    }

    /// LOCAL PATCH 206: last week's sessions of the plan's routines, a little lighter than planned, so the
    /// day page has a "Last:" line to show on a Monday. Only when nothing was logged before this week.
    @MainActor
    static func seedLastWeekIfRequested(repo: Repository) async {
        guard requested, let monday = KernTrainingWeek.days().first else { return }
        let plan = await repo.nativeTrainingPlan()
        guard !plan.routines.isEmpty,
              !(await repo.nativeWorkouts()).contains(where: { $0.startedAt < Int(monday.timeIntervalSince1970) })
        else { return }
        let lastWeek = KernTrainingWeek.days(of: monday.addingTimeInterval(-3 * 86400))
        for day in lastWeek {
            guard let routine = plan.routines.first(where: { plan.schedule[TrainingHubModel.weekday(day)]?.contains($0.id) == true })
            else { continue }
            let start = Int(day.timeIntervalSince1970) + 18 * 3600
            let exercises = routine.exercises.map { entry in
                NativeWorkoutExercise(exerciseId: entry.exerciseId, routineId: routine.id,
                                      sets: entry.sets.enumerated().map { index, plan in
                                          NativeWorkoutSet(index: index, weightKg: plan.targetWeightKg.map { $0 - 2.5 },
                                                           reps: plan.repsMin.map { $0 - (index == entry.sets.count - 1 ? 1 : 0) },
                                                           isCompleted: true)
                                      }, restSeconds: entry.restSeconds)
            }
            let workout = NativeWorkout(id: UUID(), title: routine.title, startedAt: start, endedAt: start + 55 * 60,
                                        plannedDay: TrainingHubModel.dayString(day), routineIds: [routine.id],
                                        exercises: exercises, tracker: nil)
            try? await repo.finishNativeWorkout(workout)
        }
    }
}
#endif
