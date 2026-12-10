import SwiftUI
import StrandDesign
import StrandTraining

// LOCAL PATCH 206 (not upstream): setting up training in three screens. The week is one row per day with
// focus chips, one tap sets a day and Kern fills it (`PlanBuilder.dayEntries`, the same templates the plan
// builder uses); a day is its routine as one list; one exercise is one sheet with every number on it.
// Everything is stored where it always was: the plan being followed, its routines and its week
// (`TrainingHubModel`). Notes, supersets, progression and the muscle picture stay one level down, in the
// original routine editor.

/// The week as this page edits it: the plan being followed, a routine per day.
@MainActor
enum KernWeekPlan {
    /// What a newly focused day is filled with: the builder's answers for someone past their first
    /// months, with the wearer's own equipment and weight step.
    static var request: PlanRequest {
        PlanRequest(equipment: TrainingPreferences.availableEquipment, experience: .intermediate,
                    emphasis: .balanced, minutesPerSession: 60,
                    weightStepKg: TrainingPreferences.weightStep(for: ["barbell"]))
    }

    /// The routine the followed plan holds for a weekday, its first when there are several.
    static func routine(_ model: TrainingHubModel, on weekday: TrainingWeekday) -> TrainingRoutine? {
        guard let program = model.activeStrengthProgram else { return nil }
        return (program.schedule[weekday] ?? []).lazy
            .compactMap { id in model.plan.routines.first { $0.id == id } }.first
    }

    /// The focuses a day shows: what its routine's title names. A routine named otherwise shows none.
    static func focuses(of routine: TrainingRoutine?) -> [TrainingDayFocus] {
        routine.map { PlanBuilder.focuses(inTitle: $0.title) } ?? []
    }

    /// The chip's word: "Full" fits a chip, the routine is titled "Full body".
    static func chip(_ focus: TrainingDayFocus) -> String { focus == .full ? "Full" : focus.title }

    /// "Chest · back · shoulders · arms" from what the routine trains, the most worked first. Legs are named
    /// by muscle, since a lower day is all legs.
    static func muscles(_ routine: TrainingRoutine, titles: [String: TrainingExercise]) -> String? {
        let values = TrainingMuscleProjection.routine(routine, exercises: titles)
        var names: [String] = []
        for (id, _) in values.sorted(by: { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }) {
            let region = TrainingBodyRegion.forMuscle(id)
            let name: String
            switch region {
            case .legs, .other: name = TrainingDisplayNames.muscle(id).lowercased()
            default: name = region.rawValue
            }
            if !names.contains(name) { names.append(name) }
            if names.count == 4 { break }
        }
        guard let first = names.first else { return nil }
        names[0] = first.prefix(1).uppercased() + first.dropFirst()
        return names.joined(separator: " · ")
    }

    /// "80 kg × 6, 6, 5" for the last time an exercise was done; nil when it never was.
    static func last(_ entry: TrainingPerformanceHistory.Entry?) -> String? {
        guard let sets = entry?.workingSets.filter({ !$0.isSegment }), !sets.isEmpty else { return nil }
        let reps = sets.compactMap(\.completedReps)
        let weight = sets.compactMap(\.weightKg).filter { $0 > 0 }.max()
        if !reps.isEmpty {
            let list = reps.map(String.init).joined(separator: ", ")
            return weight.map { "\(TrainingPreferences.formattedWeight($0)) × \(list)" } ?? "\(list) reps"
        }
        let seconds = sets.compactMap(\.durationS)
        if !seconds.isEmpty { return seconds.map { "\($0) s" }.joined(separator: ", ") }
        return sets.count == 1 ? "1 set" : "\(sets.count) sets"
    }

    /// The plan being followed, made when there is none yet so a first tap has somewhere to go.
    static func program(_ model: TrainingHubModel, repo: Repository) async -> TrainingProgram? {
        if let program = model.activeStrengthProgram { return program }
        let program = TrainingProgram(title: "My week", kind: .strength)
        guard await model.saveBuiltPlan(program, routines: [], activate: true, repo: repo) else { return nil }
        return model.activeStrengthProgram
    }

    /// Sets a weekday to `focuses`; none is a rest day.
    ///
    /// A day whose routine is its own and is named by focus is changed in place: the exercises of a
    /// focus taken away go, a focus added brings its own, everything the wearer changed stays. A day
    /// sharing its routine with another day, or holding a routine named otherwise, gets a routine of its
    /// own, so changing Monday never changes Thursday. A rest day only loses its place in the week; the
    /// routine stays in the plan and is taken up again when the same focus is picked.
    static func set(_ weekday: TrainingWeekday, to focuses: [TrainingDayFocus],
                    model: TrainingHubModel, repo: Repository) async {
        guard let program = await program(model, repo: repo) else { return }
        var schedule = program.schedule
        let routines = model.plan.routines.filter { $0.programId == program.id }
        let current = (schedule[weekday] ?? []).lazy.compactMap { id in routines.first { $0.id == id } }.first
        if focuses.isEmpty {
            guard !(schedule[weekday] ?? []).isEmpty else { return }
            schedule[weekday] = nil
            await model.saveSchedule(schedule, programId: program.id, repo: repo)
            return
        }
        let title = PlanBuilder.title(for: focuses)
        let request = self.request
        if let current {
            let had = PlanBuilder.focuses(inTitle: current.title)
            let shared = schedule.contains { $0.key != weekday && $0.value.contains(current.id) }
            if !had.isEmpty, !shared {
                var updated = current
                updated.exercises = PlanBuilder.dayEntries(removing: had.filter { !focuses.contains($0) },
                                                           remaining: focuses, from: updated.exercises,
                                                           exercises: model.exercises)
                updated.exercises = PlanBuilder.dayEntries(focuses: focuses.filter { !had.contains($0) }
                                                               + (updated.exercises.isEmpty ? focuses : []),
                                                           request: request, exercises: model.exercises,
                                                           existing: updated.exercises)
                updated.title = title
                updated.updatedAt = Int(Date().timeIntervalSince1970)
                await model.saveRoutine(updated, repo: repo)
                if schedule[weekday] != [updated.id] {
                    schedule[weekday] = [updated.id]
                    await model.saveSchedule(schedule, programId: program.id, repo: repo)
                }
                return
            }
        }
        let scheduled = Set(schedule.values.flatMap { $0 })
        let routine: TrainingRoutine
        if let spare = routines.first(where: { !scheduled.contains($0.id) && $0.title == title }) {
            routine = spare
        } else {
            routine = TrainingRoutine(
                title: title,
                exercises: PlanBuilder.dayEntries(focuses: focuses, request: request, exercises: model.exercises),
                defaultProgression: ProgressionConfiguration(policy: .doubleProgression,
                                                             weightIncrementKg: request.weightStepKg),
                programId: program.id)
            await model.saveRoutine(routine, repo: repo)
        }
        schedule[weekday] = [routine.id]
        await model.saveSchedule(schedule, programId: program.id, repo: repo)
    }

    /// A weekday's date in this week, Monday first.
    static func date(_ weekday: TrainingWeekday) -> Date {
        let days = KernTrainingWeek.days()
        return days.indices.contains(weekday.rawValue - 1) ? days[weekday.rawValue - 1] : Date()
    }
}

/// Chips side by side, wrapping onto the next line when the row is full.
struct KernFlow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = place(subviews, width: proposal.width ?? .infinity)
        let width = frames.map(\.maxX).max() ?? 0
        let height = frames.map(\.maxY).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (frame, view) in zip(place(subviews, width: bounds.width), subviews) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                       proposal: ProposedViewSize(frame.size))
        }
    }

    private func place(_ subviews: Subviews, width: CGFloat) -> [CGRect] {
        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += line + spacing
                line = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            line = max(line, size.height)
        }
        return frames
    }
}

/// One chip of the week: a focus or Rest, on or off.
struct KernFocusChip: View {   // LOCAL PATCH 214: also the schedule editor's (was private)
    let title: String
    let on: Bool
    var tint: Color = Statement.energy
    var neutral = false

    var body: some View {
        Text(title)
            .font(.kern(.footnote, on ? .semibold : .medium))
            .foregroundStyle(on ? (neutral ? Statement.text : tint) : Statement.dim)
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(on ? (neutral ? Color.white.opacity(0.12) : tint.opacity(0.22)) : Color.white.opacity(0.06),
                        in: Capsule())
            .contentShape(Capsule())
    }
}

/// LOCAL PATCH 214: a day of "The week in detail" (`TrainingScheduleEditorView`): its name, what is on it, and a
/// chip per routine of the plan, any number of them on.
struct KernScheduleDayRow: View {
    let title: Text
    let routines: [TrainingRoutine]
    let selected: [UUID]
    let toggle: (UUID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                title.font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.text)
                Spacer(minLength: 8)
                Text(selected.isEmpty ? "Rest" : selected.count == 1 ? "1 routine" : "\(selected.count) routines")
                    .font(.kern(.caption)).foregroundStyle(Statement.dim)
            }
            KernFlow {
                ForEach(routines) { routine in
                    let on = selected.contains(routine.id)
                    Button { toggle(routine.id) } label: {
                        KernFocusChip(title: routine.title, on: on, tint: Statement.accent)
                    }
                    .buttonStyle(.kernPlain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
        .padding(.vertical, 6)
    }
}

// MARK: - The week

/// One row per weekday: the day, its focus chips, a line of what it trains. A tap on a chip sets the day;
/// the day's name opens it.
struct KernTrainingWeekView: View {
    @ObservedObject var model: TrainingHubModel
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var session: ActiveSessionController
    /// LOCAL PATCH 207: the week as the first part of the Workouts page's Plan tab: the card and its hint only,
    /// in the page around it. Without it, a page of its own (Debug shots).
    var embedded = false

    /// What a tap asked for, shown until the plan read back says the same.
    @State private var pending: [TrainingWeekday: [TrainingDayFocus]] = [:]
    @State private var queue: Task<Void, Never>?
    @State private var expanded: Set<TrainingWeekday> = []

    var body: some View {
        // LOCAL PATCH 207: the "Block, routines and plans" row and its page are gone; everything it held is on
        // the Plan tab under this card.
        if embedded {
            VStack(alignment: .leading, spacing: 14) { week }
        } else {
            StatementScreen {
                StatementHeader(title: "Your week", subtitle: subtitle)
                week
            }
            .kernPage("Your week")
            .task { await model.load(repo: repo, session: session) }
        }
    }

    @ViewBuilder private var week: some View {
        let titles = model.exerciseById
        let shown = Dictionary(uniqueKeysWithValues: TrainingWeekday.allCases.map { ($0, focuses($0)) })
        // The week's own split decides the chips each row offers: push, pull and legs for a week that uses
        // them, upper, lower and full body otherwise. Every chip is one tap further, under the last one.
        let ppl = shown.values.contains { !$0.filter { [.push, .pull, .legs].contains($0) }.isEmpty }
        let family: [TrainingDayFocus] = ppl ? [.push, .pull, .legs] : [.upper, .lower, .full]
        StatementCard {
            ForEach(TrainingWeekday.allCases, id: \.self) { weekday in
                if weekday != .monday { StatementRule() }
                dayRow(weekday, focuses: shown[weekday] ?? [], family: family, titles: titles)
            }
        }
        Text("Tap a day's name to see or change its exercises")
            .font(.kern(.caption)).foregroundStyle(Statement.dim)
            .frame(maxWidth: .infinity)
    }

    private func focuses(_ weekday: TrainingWeekday) -> [TrainingDayFocus] {
        pending[weekday] ?? KernWeekPlan.focuses(of: KernWeekPlan.routine(model, on: weekday))
    }

    private var subtitle: String {
        let routines = TrainingWeekday.allCases.compactMap { KernWeekPlan.routine(model, on: $0) }
        let strength = routines.filter { !$0.exercises.isEmpty }
        guard !routines.isEmpty else { return model.loaded ? "Every day is a rest day" : "" }
        let days = routines.count == 1 ? "1 training day" : "\(routines.count) training days"
        guard !strength.isEmpty else { return days }
        let minutes = strength.reduce(0) { $0 + SessionEstimate.minutes($1) } / strength.count
        return "\(days) · about \(minutes) min each"
    }

    private func dayRow(_ weekday: TrainingWeekday, focuses: [TrainingDayFocus], family: [TrainingDayFocus],
                        titles: [String: TrainingExercise]) -> some View {
        let date = KernWeekPlan.date(weekday)
        let routine = KernWeekPlan.routine(model, on: weekday)
        let isToday = Calendar.current.isDateInToday(date)
        let rest = pending[weekday].map { $0.isEmpty } ?? (routine == nil)
        let all = expanded.contains(weekday)
        let offered = TrainingDayFocus.allCases.filter {
            all || family.contains($0) || $0 == .cardio || focuses.contains($0)
        }
        return HStack(alignment: .top, spacing: 10) {
            dayName(weekday, date: date, isToday: isToday, opens: routine != nil && pending[weekday] == nil)
            VStack(alignment: .leading, spacing: 5) {
                KernFlow(spacing: 5) {
                    ForEach(offered, id: \.self) { focus in
                        Button { tap(weekday, focus: focus, current: focuses) } label: {
                            KernFocusChip(title: KernWeekPlan.chip(focus), on: focuses.contains(focus),
                                          tint: focus == .cardio ? Statement.vitals : Statement.energy)
                        }
                        .buttonStyle(.kernPlain)
                        .accessibilityAddTraits(focuses.contains(focus) ? .isSelected : [])
                    }
                    Button { tap(weekday, focus: nil, current: focuses) } label: {
                        KernFocusChip(title: "Rest", on: rest, neutral: true)
                    }
                    .buttonStyle(.kernPlain)
                    .accessibilityAddTraits(rest ? .isSelected : [])
                    if offered.count < TrainingDayFocus.allCases.count {
                        Button { expanded.insert(weekday) } label: {
                            Image(systemName: "ellipsis").font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Statement.dim)
                                .frame(width: 30, height: 30)
                                .background(Color.white.opacity(0.06), in: Capsule())
                        }
                        .buttonStyle(.kernPlain)
                        .accessibilityLabel("More focuses")
                    }
                }
                if let line = line(routine, focuses: focuses, pending: pending[weekday] != nil, titles: titles) {
                    Text(line).font(.kern(.caption)).foregroundStyle(Statement.dim).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 10)
    }

    @ViewBuilder private func dayName(_ weekday: TrainingWeekday, date: Date, isToday: Bool, opens: Bool) -> some View {
        let label = VStack(alignment: .leading, spacing: 1) {
            Text(date.formatted(.dateTime.weekday(.abbreviated)))
                .font(.kern(.subheadline, .semibold))
                .foregroundStyle(isToday ? Statement.energy : Statement.text)
            Text(date.formatted(.dateTime.day().month(.abbreviated)))
                .font(.kern(.caption2)).foregroundStyle(Statement.dim)
        }
        .frame(width: 42, alignment: .leading)
        .padding(.top, 4)
        .contentShape(Rectangle())
        if opens {
            KernPageLink("training-day-\(weekday.rawValue)") {
                KernTrainingDayView(model: model, weekday: weekday)
            } label: { label }
            .buttonStyle(.kernPlain)
            .accessibilityLabel("Open \(Statement.longDay(date))")
        } else {
            label
        }
    }

    /// What the day trains, under its chips.
    private func line(_ routine: TrainingRoutine?, focuses: [TrainingDayFocus], pending: Bool,
                      titles: [String: TrainingExercise]) -> String? {
        if pending { return focuses.isEmpty ? nil : "Filling the day…" }
        guard let routine else { return nil }
        if routine.exercises.isEmpty {
            return focuses == [.cardio] ? "Zone 2 or intervals, started as a workout" : "No exercises yet"
        }
        let muscles = KernWeekPlan.muscles(routine, titles: titles)
        let count = routine.exercises.count == 1 ? "1 exercise" : "\(routine.exercises.count) exercises"
        if focuses.isEmpty { return [routine.title, muscles ?? count].joined(separator: " · ") }
        return muscles ?? count
    }

    /// A focus chip adds or takes away that focus; Rest (nil) clears the day; a focus on a rest day starts it.
    private func tap(_ weekday: TrainingWeekday, focus: TrainingDayFocus?, current: [TrainingDayFocus]) {
        var next: [TrainingDayFocus]
        if let focus {
            next = current.contains(focus) ? current.filter { $0 != focus } : current + [focus]
            next = TrainingDayFocus.allCases.filter(next.contains)
        } else {
            next = []
        }
        // A routine named otherwise shows no chips but is not a rest day; Rest on it still clears it.
        guard next != current || (focus == nil && KernWeekPlan.routine(model, on: weekday) != nil) else { return }
        pending[weekday] = next
        let previous = queue
        queue = Task {
            await previous?.value
            await KernWeekPlan.set(weekday, to: next, model: model, repo: repo)
            if pending[weekday] == next { pending[weekday] = nil }
        }
    }
}

// MARK: - A day

/// One day's routine as one list: each exercise with its last performance and its prescription, drag to
/// reorder, swipe to remove, more for the day's focus, and the day's Start.
struct KernTrainingDayView: View {
    @ObservedObject var model: TrainingHubModel
    let weekday: TrainingWeekday
    /// Debug screenshots: opens this exercise's sheet once the day has loaded.
    var opensExercise: Int? = nil

    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var session: ActiveSessionController
    // LOCAL PATCH (Kern 1.1.5): read, not watched. It publishes with every heartbeat and nothing here shows that (KernWatch).
    private var app: AppModel { KernWatched.model }

    @State private var draft: TrainingRoutine?
    @State private var saving: Task<Void, Never>?
    @State private var editing: EntryRef?
    @State private var searching = false
    @State private var editingRoutine = false
    @State private var startingCardio = false
    @State private var suggestions: [TrainingExercise] = []
    @State private var opened = false

    struct EntryRef: Identifiable { let id: UUID }

    private var stored: TrainingRoutine? { KernWeekPlan.routine(model, on: weekday) }
    private var dayName: String { KernWeekPlan.date(weekday).formatted(.dateTime.weekday(.wide)) }
    private var focuses: [TrainingDayFocus] { KernWeekPlan.focuses(of: draft) }

    var body: some View {
        let titles = model.exerciseById
        List {
            header.plainRow()
            if let draft {
                if draft.exercises.isEmpty {
                    emptyDay.plainRow(top: 14)
                } else {
                    ForEach(Array(draft.exercises.enumerated()), id: \.element.id) { index, entry in
                        exerciseRow(entry, index: index, in: draft, titles: titles)
                            .listRowInsets(EdgeInsets(top: 0, leading: 32, bottom: 0, trailing: 32))
                            .listRowSeparator(.hidden)
                            .listRowBackground(KernCardSlice(first: index == 0, last: index == draft.exercises.count - 1)
                                .padding(.top, index == 0 ? 14 : 0))
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) { remove(entry.id) } label: {
                                    Label("Remove", systemImage: "trash")
                                }
                            }
                    }
                    .onMove { from, to in
                        guard var copy = self.draft else { return }
                        RoutineEditing.move(&copy.exercises, from: from, to: to)
                        self.draft = copy
                    }
                }
                if !draft.exercises.isEmpty || focuses != [.cardio] {
                    moreCard(titles).plainRow(top: 14)
                }
                startButton(draft).plainRow(top: 14)
            } else if model.loaded {
                restDay.plainRow(top: 14)
            }
            Color.clear.frame(height: 96).plainRow()
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 1)
        .background(KernGround(strength: 0.7).ignoresSafeArea())
        .foregroundStyle(Statement.text)
        .kernPage(dayName)
        .task { await model.load(repo: repo, session: session) }
        .onAppear {
            if draft == nil { draft = stored }
            openForDebug()
        }
        .onChange(of: stored) { _, fresh in
            // The plan read back after a save, or changed elsewhere. A change still waiting to be saved wins.
            if draft?.id != fresh?.id || (saving == nil && draft != fresh) { draft = fresh }
            openForDebug()
        }
        .onChange(of: draft) { _, value in if value != stored { save() } }
        .task(id: draft.map { $0.exercises.map(\.exerciseId) } ?? []) { refreshSuggestions() }
        .onDisappear { flush() }
        .sheet(item: $editing) { ref in
            KernExerciseSheet(entry: binding(ref.id), exercise: titles[entry(ref.id)?.exerciseId ?? ""],
                              last: KernWeekPlan.last(model.performanceHistory.latest(for: entry(ref.id)?.exerciseId ?? "")),
                              lastWeightKg: lastWeight(entry(ref.id)?.exerciseId))
        }
        .sheet(isPresented: $searching) {
            NavigationStack {
                KernExerciseLibrary(exercises: model.exercises, performance: model.performanceHistory,   // LOCAL PATCH 217
                                            mode: .addToRoutine, onPick: { exercise in
                    add(exercise)
                    searching = false
                })
            }
            .environmentObject(repo)
        }
        .sheet(isPresented: $editingRoutine) {
            if let draft {
                NavigationStack {
                    // LOCAL PATCH 215: Kern's routine editor.
                    KernRoutineEditor(routine: draft, isNew: false, weekdays: model.weekdays(of: draft),
                        exercises: model.exercises, programTitle: model.program(draft.programId)?.title,
                        performance: model.performanceHistory,
                        onSave: { updated, weekdays in
                            self.draft = updated
                            Task { await model.saveRoutine(updated, weekdays: weekdays, repo: repo) }
                        },
                        onDelete: { id in Task { await model.deleteRoutine(id, repo: repo) } })
                }
                .environmentObject(repo)
            }
        }
        .sheet(isPresented: $startingCardio) { KernWorkoutStartSheet() }
    }

    // MARK: Parts

    private var header: some View {
        StatementHeader(title: dayName, subtitle: subtitle) {
            if draft != nil {
                Menu {
                    Button { editingRoutine = true } label: {
                        Label("Notes, supersets and progression", systemImage: "slider.horizontal.3")
                    }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Statement.text)
                        .frame(width: 44, height: 34)
                        .background(Color.white.opacity(0.08), in: Capsule())
                }
                .accessibilityLabel("More for this day")
            }
        }
        .padding(.top, 8)
    }

    private var subtitle: String {
        guard let draft else { return model.loaded ? "Rest" : "" }
        var parts = [focuses.isEmpty ? draft.title : PlanBuilder.title(for: focuses).replacingOccurrences(of: " + ", with: " and ")]
        if !draft.exercises.isEmpty {
            parts.append(draft.exercises.count == 1 ? "1 exercise" : "\(draft.exercises.count) exercises")
            parts.append("\(SessionEstimate.minutes(draft)) min")
        }
        return parts.joined(separator: " · ")
    }

    private func exerciseRow(_ entry: RoutineExercise, index: Int, in routine: TrainingRoutine,
                             titles: [String: TrainingExercise]) -> some View {
        let next = routine.exercises.indices.contains(index + 1) ? routine.exercises[index + 1] : nil
        let paired = entry.supersetId != nil && entry.supersetId == next?.supersetId
        let last = KernWeekPlan.last(model.performanceHistory.latest(for: entry.exerciseId))
        let detail = paired ? "Superset with the next" : last.map { "Last: \($0)" } ?? "New to you"
        return VStack(spacing: 0) {
            if index > 0 { StatementRule() }
            HStack(spacing: 10) {
                Image(systemName: "line.3.horizontal").font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Statement.faint)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(titles[entry.exerciseId]?.title ?? entry.exerciseId)
                        .font(.kern(.subheadline, .semibold)).lineLimit(1)
                    Text(detail).font(.kern(.caption)).foregroundStyle(Statement.dim).lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(KernTrainingWeek.prescription(entry))
                    .font(.kern(.footnote, .semibold)).monospacedDigit().lineLimit(1)
                    .foregroundStyle(editing?.id == entry.id ? Statement.energy : Statement.text)
                    .padding(.horizontal, 11).frame(height: 34)
                    .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        if editing?.id == entry.id {
                            RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Statement.energy, lineWidth: 1.5)
                        }
                    }
            }
            .padding(.vertical, 10)
        }
        .padding(.top, index == 0 ? 18 : 0)
        .padding(.bottom, index == routine.exercises.count - 1 ? 4 : 0)
        .contentShape(Rectangle())
        .onTapGesture { editing = EntryRef(id: entry.id) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Change sets, reps, weight and rest")
    }

    private func moreCard(_ titles: [String: TrainingExercise]) -> some View {
        let word = focuses.filter { $0 != .cardio }.map { $0.title.lowercased() }.joined(separator: " and ")
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(word.isEmpty ? "Add exercises" : "More for \(word)").font(.kern(.footnote, .semibold))
                Spacer(minLength: 8)
                Button { searching = true } label: {
                    Label("Search", systemImage: "magnifyingglass").font(.kern(.caption, .medium))
                        .foregroundStyle(Statement.dim)
                        .kernReach()
                }
                .buttonStyle(.kernPlain)
            }
            if !suggestions.isEmpty {
                KernFlow(spacing: 6) {
                    ForEach(suggestions) { exercise in
                        Button { add(exercise) } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "plus").font(.system(size: 10, weight: .heavy))
                                    .foregroundStyle(Statement.energy)
                                Text(exercise.title).font(.kern(.footnote, .medium)).lineLimit(1)
                            }
                            .padding(.horizontal, 10).frame(height: 30)
                            .background(Color.white.opacity(0.06), in: Capsule())
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.kernPlain)
                        .accessibilityLabel("Add \(exercise.title)")
                    }
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .kernPane()
    }

    @ViewBuilder private func startButton(_ routine: TrainingRoutine) -> some View {
        if app.activeWorkout != nil || session.hasLiveSession {
            Button { session.present() } label: { Label("Back to your workout", systemImage: "arrow.uturn.left") }
                .buttonStyle(KernButtonStyle(tint: Statement.text))
        } else if routine.exercises.isEmpty {
            Button { startingCardio = true } label: { Text("Start a workout") }
                .buttonStyle(KernButtonStyle(tint: Statement.text))
        } else {
            Button {
                flush()
                if let draft { session.requestStrength(routines: [draft]) }
            } label: { Text("Start \(dayName) now") }
            .buttonStyle(KernButtonStyle(tint: Statement.text))
        }
    }

    private var emptyDay: some View {
        StatementCard {
            Text(focuses == [.cardio] ? "A cardio day" : "No exercises yet").font(.kern(.body, .semibold))
            Text(focuses == [.cardio]
                 ? "Start it as a workout and the strap scores it. Zone 2 counts toward the week's minutes."
                 : "Add some below, or search the library.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.top, 2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var restDay: some View {
        StatementCard {
            Text("A rest day").font(.kern(.body, .semibold))
            Text("Pick a focus for it on the week, and Kern fills it with exercises.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.top, 2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Changes

    private func entry(_ id: UUID) -> RoutineExercise? { draft?.exercises.first { $0.id == id } }

    private func binding(_ id: UUID) -> Binding<RoutineExercise> {
        Binding(get: { entry(id) ?? RoutineExercise(exerciseId: "", sets: []) },
                set: { value in
                    guard let index = draft?.exercises.firstIndex(where: { $0.id == id }) else { return }
                    draft?.exercises[index] = value
                })
    }

    private func lastWeight(_ exerciseId: String?) -> Double? {
        guard let exerciseId else { return nil }
        return model.performanceHistory.latest(for: exerciseId)?.workingSets.compactMap(\.weightKg).filter { $0 > 0 }.max()
    }

    private func remove(_ id: UUID) {
        guard var copy = draft else { return }
        copy.exercises.removeAll { $0.id == id }
        // A pair that lost one of its two is no longer a superset.
        let counts = Dictionary(grouping: copy.exercises.compactMap(\.supersetId), by: { $0 }).mapValues(\.count)
        for index in copy.exercises.indices where counts[copy.exercises[index].supersetId ?? UUID(), default: 0] < 2 {
            copy.exercises[index].supersetId = nil
        }
        draft = copy
    }

    /// A new exercise gets what Settings › Training says a new exercise gets, as the routine editor does.
    private func add(_ exercise: TrainingExercise) {
        let defaults = UserDefaults.standard
        let sets = defaults.integer(forKey: TrainingPreferences.newExerciseSetsKey)
        let rest = defaults.integer(forKey: TrainingPreferences.defaultRestKey)
        let warmupRest = defaults.integer(forKey: TrainingPreferences.warmupRestKey)
        draft?.exercises.append(RoutineExercise(
            exerciseId: exercise.id,
            sets: RoutineSetPlan.defaults(for: exercise.mode,
                                          count: sets > 0 ? sets : TrainingPreferences.defaultNewExerciseSets),
            restSeconds: rest > 0 ? rest : TrainingPreferences.defaultRestSeconds,
            warmupRestSeconds: warmupRest > 0 ? warmupRest : TrainingPreferences.defaultWarmupRestSeconds))
    }

    private func refreshSuggestions() {
        guard let draft else { suggestions = []; return }
        let picked = focuses.filter { $0 != .cardio }
        suggestions = PlanBuilder.suggestions(for: picked.isEmpty ? [.full] : picked, exercises: model.exercises,
                                              equipment: TrainingPreferences.availableEquipment,
                                              excluding: Set(draft.exercises.map(\.exerciseId)), limit: 5)
    }

    /// Saves a moment after the last change, so a run of taps on − and + is one write.
    private func save() {
        saving?.cancel()
        saving = Task {
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled, let draft else { return }
            await model.saveRoutine(draft, repo: repo)
            saving = nil
        }
    }

    /// Saves now what is still waiting.
    private func flush() {
        guard let pending = saving else { return }
        pending.cancel()
        saving = nil
        guard let draft, draft != stored else { return }
        Task { await model.saveRoutine(draft, repo: repo) }
    }

    private func openForDebug() {
        guard let index = opensExercise, !opened, let draft, draft.exercises.indices.contains(index) else { return }
        opened = true
        editing = EntryRef(id: draft.exercises[index].id)
    }
}

/// One row's share of a card in a list: the card's colour, its corners only at the card's top and bottom.
struct KernCardSlice: View {   // LOCAL PATCH 215: the routine editor's list too (was private)
    let first: Bool
    let last: Bool

    var body: some View {
        UnevenRoundedRectangle(topLeadingRadius: first ? KernRadius.card : 0,
                               bottomLeadingRadius: last ? KernRadius.card : 0,
                               bottomTrailingRadius: last ? KernRadius.card : 0,
                               topTrailingRadius: first ? KernRadius.card : 0, style: .continuous)
            .fill(Statement.surface)
            .padding(.horizontal, 16)
    }
}

private extension View {
    /// A row of the day's list that draws itself: no separator, no background, the page's gutters.
    func plainRow(top: CGFloat = 0) -> some View {
        self.padding(.top, top)
            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }
}

// MARK: - One exercise

/// Every number of one exercise on one sheet: sets, reps and weight as figures with − and +, the rep range,
/// the rest and the warm-up sets as switches, and the per-set editor one push away. Changes go straight into
/// the routine's exercise.
struct KernExerciseSheet: View {
    @Binding var entry: RoutineExercise
    let exercise: TrainingExercise?
    /// "80 kg × 6, 6, 5", the last time.
    let last: String?
    /// The heaviest working set last time, where + starts from on an exercise with no weight set yet.
    let lastWeightKg: Double?

    @Environment(\.dismiss) private var dismiss

    private static let rests = [60, 90, 120, 180]

    private var mode: TrainingMeasurementMode { exercise?.mode ?? .weightReps }
    private var loaded: Bool { [.weightReps, .weightedBodyweight, .weightDuration, .distanceWeight].contains(mode) }
    private var work: [RoutineSetPlan] { entry.sets.filter { $0.phase == .work } }
    private var first: RoutineSetPlan? { work.first }
    private var unit: TrainingWeightUnit { TrainingPreferences.weightUnit }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                Text(exercise?.title ?? "Exercise").font(.kern(size: 20, .semibold)).tracking(-0.3)
                    .lineLimit(2)
                Text(last.map { "Last time \($0)" } ?? "Not done yet")
                    .font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 2)
                HStack(spacing: 8) {
                    KernDialCell(label: "Sets", value: "\(work.count)",
                                 minus: { setCount(work.count - 1) }, plus: { setCount(work.count + 1) })
                    if mode.recordsRepetitions {
                        KernDialCell(label: "Reps", value: first?.repsMin.map(String.init) ?? "–",
                                     minus: { shiftReps(-1) }, plus: { shiftReps(1) })
                    } else {
                        KernDialCell(label: "Seconds", value: first?.targetDurationS.map(String.init) ?? "–",
                                     minus: { shiftSeconds(-15) }, plus: { shiftSeconds(15) })
                    }
                    if loaded {
                        KernDialCell(label: unit.symbol, value: weightText,
                                     minus: { shiftWeight(-1) }, plus: { shiftWeight(1) })
                    }
                }
                .padding(.top, 16).padding(.bottom, 10)
                if mode.recordsRepetitions {
                    settingRow("Rep range") {
                        KernSegment(labels: rangeLabels, selection: rangeBinding)
                    }
                }
                settingRow("Rest") {
                    KernSegment(labels: ["60 s", "90 s", "2 min", "3 min"], selection: restBinding)
                }
                settingRow("Warm-up sets") {
                    KernSegment(labels: ["None", "1", "2"], selection: warmupBinding)
                }
                StatementRule()
                NavigationLink {
                    KernSetTableEditor(entry: $entry, exercise: exercise)   // LOCAL PATCH 215: Kern's table, not the original editor
                } label: {
                    HStack {
                        Text("Each set different").font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                        Spacer()
                        Text("Edit sets").font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.energy)
                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Statement.energy)
                    }
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.kernPlain)
                Button { dismiss() } label: { Text("Done") }
                    .buttonStyle(KernButtonStyle(tint: Statement.text))
                    .padding(.top, 10)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18).padding(.top, 26)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .foregroundStyle(Statement.text)
            .background(Statement.surface.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
        }
        .presentationDetents([.height(mode.recordsRepetitions ? 520 : 470), .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Statement.surface)
        .presentationCornerRadius(30)
    }

    private func settingRow<Control: View>(_ label: String, @ViewBuilder control: () -> Control) -> some View {
        VStack(spacing: 0) {
            StatementRule()
            HStack {
                Text(label).font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                Spacer(minLength: 8)
                control()
            }
            .padding(.vertical, 9)
        }
    }

    // MARK: Figures

    private var weightText: String {
        guard let kg = first?.targetWeightKg, kg > 0 else { return "–" }
        return TrainingPreferences.displayWeight(kg, unit: unit)
            .formatted(.number.precision(.fractionLength(0...2)))
    }

    /// Every working set takes the change; per-set differences are what "Edit sets" is for.
    private func eachWorkSet(_ change: (inout RoutineSetPlan) -> Void) {
        for index in entry.sets.indices where entry.sets[index].phase == .work { change(&entry.sets[index]) }
    }

    private func setCount(_ count: Int) {
        let target = min(12, max(1, count))
        var current = work.count
        while current < target {
            let template = work.last ?? RoutineSetPlan.defaults(for: mode, count: 1)[0]
            entry.sets.append(RoutineSetPlan(phase: .work, intensifier: template.intensifier,
                                             targetWeightKg: template.targetWeightKg, repsMin: template.repsMin,
                                             repsMax: template.repsMax, targetDurationS: template.targetDurationS,
                                             targetDistanceM: template.targetDistanceM))
            current += 1
        }
        while current > target, let index = entry.sets.lastIndex(where: { $0.phase == .work }) {
            entry.sets.remove(at: index)
            current -= 1
        }
    }

    private func shiftReps(_ by: Int) {
        let low = first?.repsMin ?? 8
        let spread = max(0, (first?.repsMax ?? low) - low)
        let next = min(50, max(1, low + by))
        eachWorkSet { $0.repsMin = next; $0.repsMax = next + spread }
    }

    private func shiftSeconds(_ by: Int) {
        let next = min(600, max(5, (first?.targetDurationS ?? 30) + by))
        eachWorkSet { $0.targetDurationS = next }
    }

    private func shiftWeight(_ direction: Int) {
        let step = TrainingPreferences.weightStep(for: exercise?.equipmentIds ?? [])
        let current = first?.targetWeightKg
        let next: Double
        if let current, current > 0 {
            next = current + Double(direction) * step
        } else {
            // Nothing set yet: + starts where the wearer was last time, or one step.
            guard direction > 0 else { return }
            next = lastWeightKg ?? step
        }
        eachWorkSet { $0.targetWeightKg = next > 0 ? (next * 1000).rounded() / 1000 : nil }
    }

    // MARK: Switches

    private var rangeLabels: [String] {
        let low = first?.repsMin ?? 8
        return ["Exact", "\(low)–\(low + 2)", "\(low)–\(low + 4)"]
    }

    private var rangeBinding: Binding<Int> {
        Binding(get: {
            let low = first?.repsMin ?? 0
            return [0, 2, 4].firstIndex(of: (first?.repsMax ?? low) - low) ?? -1
        }, set: { index in
            let spread = [0, 2, 4][max(0, min(2, index))]
            let low = first?.repsMin ?? 8
            eachWorkSet { $0.repsMin = low; $0.repsMax = low + spread }
        })
    }

    private var restBinding: Binding<Int> {
        Binding(get: { Self.rests.firstIndex(of: entry.restSeconds) ?? -1 },
                set: { entry.restSeconds = Self.rests[max(0, min(Self.rests.count - 1, $0))] })
    }

    private var warmupBinding: Binding<Int> {
        Binding(get: { min(2, entry.sets.filter { $0.phase == .warmup }.count) },
                set: { count in
                    let records = mode.recordsRepetitions
                    entry.sets.removeAll { $0.phase == .warmup }
                    // Warm-ups go first and carry no weight: the session's own ramp fills it from the
                    // working weight, as a built plan's warm-up does.
                    let warmups = (0..<max(0, count)).map { _ in
                        RoutineSetPlan(phase: .warmup, repsMin: records ? 8 : nil, repsMax: records ? 8 : nil)
                    }
                    entry.sets.insert(contentsOf: warmups, at: 0)
                    if entry.warmupRestSeconds == nil, count > 0 {
                        entry.warmupRestSeconds = TrainingPreferences.defaultWarmupRestSeconds
                    }
                })
    }
}

/// A big figure over its name with − and + under it.
private struct KernDialCell: View {
    let label: String
    let value: String
    let minus: () -> Void
    let plus: () -> Void

    var body: some View {
        VStack(spacing: 2) {
            Text(label).font(.kern(.caption)).foregroundStyle(Statement.dim)
            Text(value).font(.kern(size: 26, .semibold)).tracking(-0.5).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
            HStack(spacing: 10) {
                step("minus", label: "Less", action: minus)
                step("plus", label: "More", action: plus)
            }
            .padding(.top, 4)
        }
        .padding(.top, 8).padding(.bottom, 10)
        .frame(maxWidth: .infinity)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    private func step(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
                .frame(width: 34, height: 30)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: KernRadius.small, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.kernPlain)
        .accessibilityLabel("\(label) \(self.label)")
    }
}
