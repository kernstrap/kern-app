import SwiftUI
import StrandDesign
import StrandTraining

// LOCAL PATCH 215 (not upstream): the Plan tab's editors as Kern pages: building a plan, a plan's own page and
// its settings, the ready-made plans, one day changed, the week in detail, and the two import previews. Each
// replaces an original screen (`TrainingPlanBuilderView`, `TrainingProgramDetailView`, `TrainingProgramEditorView`,
// `TrainingTemplateListView`, `TrainingDayEditorView`, `TrainingScheduleEditorView`,
// `TrainingRoutineImportPreviewView`, `TrainingHistoryImportPreviewView`) with the same model calls and nothing
// it offered left out. The originals stay for the Mac app.

// MARK: - Build a plan

/// The builder's questions as Kern rows, the plan it makes as Kern cards, saved only when asked. The work is
/// `PlanBuilder`'s, as in the original.
struct KernPlanBuilder: View {
    @ObservedObject var model: TrainingHubModel
    var onSaved: (TrainingProgram) -> Void = { _ in }
    @EnvironmentObject private var repo: Repository
    @Environment(\.dismiss) private var dismiss

    @State private var daysPerWeek = 3
    @State private var experience = TrainingExperience.beginner
    @State private var emphasis = TrainingEmphasis.balanced
    @State private var minutes = 60
    @State private var onlyMyEquipment = true
    @State private var hasBlock = false
    @State private var blockWeeks = 8
    @State private var built: Built?
    @State private var saving = false
    @State private var problem: String?

    /// What came out, kept so the preview and the save use the same plan.
    private struct Built {
        let program: TrainingProgram
        let routines: [TrainingRoutine]
    }

    private static let experiences: [(TrainingExperience, String)] = [(.beginner, "New to this"), (.intermediate, "A while"), (.advanced, "Years")]
    private static let emphases: [(TrainingEmphasis, String)] = [
        (.balanced, "Balanced"), (.strength, "Strength"), (.hypertrophy, "Size"), (.upperBody, "Upper body"), (.lowerBody, "Lower body")
    ]

    var body: some View {
        Group {
            if let built { preview(built) } else { questions }
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        }
        .onChange(of: model.errorMessage) { _, message in if let message { problem = message } }
    }

    // MARK: Questions

    private var shape: [PlanBuilder.PlannedDay] { PlanBuilder.weekShape(daysPerWeek: daysPerWeek, emphasis: emphasis) }

    private var questions: some View {
        KernEditorPage(title: "Build a plan", subtitle: "\(daysPerWeek) sessions a week, about \(minutes) min each") {
            StatementCard {
                KernEyebrow(text: "Your week", icon: "calendar", tint: Statement.energy)
                KernWeekCells(days: Set(shape.map(\.weekday))).padding(.top, 10)
                Text(shape.map { "\(KernTrainingDays.short($0.weekday)) \($0.title)" }.joined(separator: " · "))
                    .font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 8)
                    .fixedSize(horizontal: false, vertical: true)
                StatementRule().padding(.top, 10)
                KernStepRow(label: "Days a week", value: "\(daysPerWeek)", canLess: daysPerWeek > 2, canMore: daysPerWeek < 6,
                            less: { daysPerWeek -= 1 }, more: { daysPerWeek += 1 })
                StatementRule()
                KernStepRow(label: "A session", value: "\(minutes) min", canLess: minutes > 20, canMore: minutes < 150,
                            less: { minutes -= 10 }, more: { minutes += 10 })
            }
            KernSettingsNote(text: "The sessions spread through the week, with rest days between them where the number allows.")
            StatementCard {
                KernEyebrow(text: "How long you have been training", icon: "clock", tint: Statement.energy)
                KernSegment(labels: Self.experiences.map(\.1),
                            selection: Binding(get: { Self.experiences.firstIndex { $0.0 == experience } ?? 0 },
                                               set: { experience = Self.experiences[$0].0 }),
                            fill: true)
                    .padding(.top, 10)
            }
            StatementCard {
                KernEyebrow(text: "Lean towards", icon: "scope", tint: Statement.energy)
                KernFlow(spacing: 6) {
                    ForEach(Self.emphases, id: \.0) { option in
                        Button { emphasis = option.0 } label: {
                            KernFocusChip(title: option.1, on: emphasis == option.0, tint: Statement.energy)
                        }
                        .buttonStyle(.kernPlain)
                        .accessibilityAddTraits(emphasis == option.0 ? .isSelected : [])
                    }
                }
                .padding(.top, 10)
                Text("A lean adds to the plan rather than taking anything out.")
                    .font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 8)
            }
            StatementCard {
                KernSettingsToggle(title: "Only the equipment I have", detail: equipmentNote, isOn: $onlyMyEquipment)
                StatementRule()
                KernSettingsToggle(title: "Run for a set number of weeks", detail: hasBlock ? "The last week is lighter" : nil,
                                   isOn: $hasBlock)
                if hasBlock {
                    StatementRule()
                    KernStepRow(label: "Weeks", value: "\(blockWeeks)", canLess: blockWeeks > 4, canMore: blockWeeks < 16,
                                less: { blockWeeks -= 1 }, more: { blockWeeks += 1 })
                }
            }
            if let problem { KernSettingsNote(text: problem, color: Statement.heart) }
            Button("Build the plan") { build() }
                .buttonStyle(KernButtonStyle(tint: Statement.text))
                .padding(.top, 4)
        }
    }

    private var equipmentNote: String {
        let available = TrainingPreferences.availableEquipment
        if !onlyMyEquipment { return "Every exercise in the library can be used." }
        return available.isEmpty
            ? "You have not said what you have (Workouts ⋯ › Your equipment), so everything is used."
            : "\(available.count) kinds of equipment, from Your equipment."
    }

    // MARK: The plan

    private func preview(_ built: Built) -> some View {
        KernEditorPage(title: built.program.title, subtitle: built.routines.count == 1 ? "1 session a week" : "\(built.routines.count) sessions a week") {
            StatementCard {
                KernWeekCells(days: Set(built.program.schedule.filter { !$0.value.isEmpty }.keys))
                if let block = built.program.block {
                    Text("\(block.weeks) weeks, the last one lighter").font(.kern(.caption)).foregroundStyle(Statement.dim)
                        .padding(.top, 8)
                }
            }
            ForEach(built.routines) { routine in
                StatementCard {
                    HStack(alignment: .firstTextBaseline) {
                        Text(routine.title).font(.kern(.body, .semibold))
                        Spacer(minLength: 8)
                        Text("\(SessionEstimate.minutes(routine)) min").font(.kern(.caption)).foregroundStyle(Statement.dim)
                    }
                    if let muscles = KernWeekPlan.muscles(routine, titles: model.exerciseById) {
                        Text(muscles).font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 1)
                    }
                    VStack(spacing: 0) {
                        ForEach(routine.exercises) { entry in
                            StatementRule()
                            KernRow(label: model.exerciseById[entry.exerciseId]?.title ?? entry.exerciseId,
                                    value: KernTrainingWeek.prescription(entry))
                        }
                    }
                    .padding(.top, 8)
                }
            }
            KernPlanReviewCards(review: model.review(of: built.program, routines: built.routines, askedMinutesPerSession: minutes),
                                routineTitles: Dictionary(built.routines.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first }))
            if let problem { KernSettingsNote(text: problem, color: Statement.heart) }
            Button("Save and follow this plan") { save(follow: true) }
                .buttonStyle(KernButtonStyle(tint: Statement.text))
                .disabled(saving)
            Button("Save it, resting") { save(follow: false) }
                .buttonStyle(KernButtonStyle(kind: .secondary, tint: Statement.text))
                .disabled(saving)
            Button { self.built = nil } label: {
                Text("Start over").font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.dim)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.kernPlain)
            KernSettingsNote(text: "Saved on its own, a plan rests until you follow it. Everything in it can be changed afterwards.")
        }
    }

    // MARK: Actions

    private func build() {
        problem = nil
        var request = PlanRequest(daysPerWeek: daysPerWeek,
                                  equipment: onlyMyEquipment ? TrainingPreferences.availableEquipment : [],
                                  experience: experience, emphasis: emphasis, minutesPerSession: minutes,
                                  weightStepKg: TrainingPreferences.weightStep(for: ["barbell"]))
        if hasBlock { request.block = TrainingProgramBlock(weeks: blockWeeks) }
        let result = PlanBuilder.build(request, exercises: model.exercises, now: Int(Date().timeIntervalSince1970))
        guard !result.routines.isEmpty else {
            problem = "No plan could be built from the equipment you have. Add more under Your equipment."
            return
        }
        withAnimation(.snappy(duration: 0.3)) { built = Built(program: result.program, routines: result.routines) }
    }

    private func save(follow: Bool) {
        guard let built, !saving else { return }
        saving = true
        Task {
            let saved = await model.saveBuiltPlan(built.program, routines: built.routines, activate: follow, repo: repo)
            saving = false
            guard saved else { return }
            onSaved(built.program)
            dismiss()
        }
    }
}

// MARK: - A week of a plan, reviewed

/// The plan review (`PlanReview`) as Kern cards: sets a week by region, time a session, and at most three
/// findings, biggest first. Every sentence is written from the figures, as `PlanReviewCard` writes them.
struct KernPlanReviewCards: View {
    let review: PlanReview
    let routineTitles: [UUID: String]

    var body: some View {
        let regions = review.weeklySetsByRegion.filter { $0.value > 0 }
            .sorted { ($0.value, $1.key.rawValue) > ($1.value, $0.key.rawValue) }
        let peak = regions.first?.value ?? 1
        StatementCard {
            KernEyebrow(text: "A week of this plan", trailing: timeRange, icon: "chart.bar", tint: Statement.energy)
            VStack(spacing: 8) {
                ForEach(regions, id: \.key) { region, sets in
                    HStack(spacing: 10) {
                        Text(PlanReviewCard.regionName(region)).font(.kern(.footnote)).frame(width: 78, alignment: .leading)
                        KernBar(fraction: sets / max(peak, 0.0001), color: Statement.energy)
                        Text("\(sets.formatted(.number.precision(.fractionLength(0...1)))) sets").font(.kern(.caption)).monospacedDigit()
                            .foregroundStyle(Statement.dim).frame(width: 56, alignment: .trailing)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.top, 10)
        }
        if !review.findings.isEmpty {
            StatementCard {
                KernEyebrow(text: "Worth a look", icon: "info.circle", tint: KernSoft.amber)
                ForEach(Array(review.findings.prefix(PlanReviewCard.shownFindings).enumerated()), id: \.offset) { index, finding in
                    if index > 0 { StatementRule() }
                    Text(sentence(finding)).font(.kern(.footnote)).foregroundStyle(Statement.body)
                        .padding(.vertical, 8).fixedSize(horizontal: false, vertical: true)
                }
                if review.findings.count > PlanReviewCard.shownFindings {
                    Text("\(review.findings.count - PlanReviewCard.shownFindings) more worth a look.")
                        .font(.kern(.caption)).foregroundStyle(Statement.dim)
                }
            }
        }
    }

    private var timeRange: String? {
        let minutes = review.sessionMinutes.values.sorted()
        guard let low = minutes.first, let high = minutes.last else { return nil }
        return low == high ? "\(low) min a session" : "\(low) to \(high) min a session"
    }

    private func sentence(_ finding: PlanReview.Finding) -> String {
        switch finding {
        case .regionUntrained(let region):
            return "Nothing for \(PlanReviewCard.regionName(region).lowercased()) this week."
        case .regionAboveUsual(let region, let weekly, let usual):
            return "\(PlanReviewCard.regionName(region)): \(Int(weekly.rounded())) sets a week, against your own recent average of \(Int(usual.rounded())). A big step up, which is fine if you meant it."
        case .heavyDaysBackToBack(let first, let second):
            return "\(PlanReviewCard.dayName(first)) and \(PlanReviewCard.dayName(second)) both lean on your legs."
        case .sessionLongerThanAsked(let id, let minutes, let asked):
            return "\(routineTitles[id] ?? "One session") comes to about \(minutes) min, more than the \(asked) you asked for."
        }
    }
}

// MARK: - One plan

/// One plan's page: whether it is followed, where its block stands, what it asks of a week, its week reviewed,
/// its routines (a tap edits one), earlier blocks, and edit, duplicate, delete. Following a plan happens here
/// and nowhere else, as on the original page.
struct KernProgramPage: View {
    let program: TrainingProgram
    @ObservedObject var model: TrainingHubModel
    var presentedAsSheet = false
    @EnvironmentObject private var repo: Repository
    @Environment(\.dismiss) private var dismiss
    @State private var routines: [TrainingRoutine] = []
    @State private var runs: [TrainingBlockRun] = []
    @State private var editing = false
    @State private var editingRoutine: RoutineEditorRequest?
    @State private var confirmingDelete = false

    private var current: TrainingProgram { model.program(program.id) ?? program }
    private var blockState: TrainingBlockState.State? {
        TrainingBlockState.resolve(block: current.block, today: Repository.localDayKey(Date()))
    }

    var body: some View {
        StatementScreen {
            StatementHeader(title: current.displayName, subtitle: kindTitle + (current.isActive ? " · being followed" : " · resting")) {
                if let coachContext { CoachCardButton(context: coachContext) }
            }
            stateCard
            if let block = current.block { blockCard(block) }
            runningBlockCard
            targetsCard
            if !routines.isEmpty {
                KernPlanReviewCards(review: model.review(of: current, routines: routines),
                                    routineTitles: Dictionary(routines.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first }))
            }
            routinesCard
            if !finishedRuns.isEmpty { historyCard }
            KernMoreList {
                Button { editing = true } label: {
                    KernMoreRow(icon: "slider.horizontal.3", color: Statement.energy, title: "Edit plan",
                                detail: "Name, targets, block")
                }
                Button { Task { await model.duplicateProgram(current, repo: repo) } } label: {
                    KernMoreRow(icon: "plus.square.on.square", color: Statement.energy, title: "Duplicate plan",
                                detail: "A resting copy with its routines")
                }
                Button { confirmingDelete = true } label: {
                    KernMoreRow(icon: "trash", color: Statement.heart, title: "Delete plan",
                                detail: "Its routines and week go with it")
                }
            }
            .buttonStyle(.kernPlain)
        }
        .kernPage(current.displayName)
        .toolbar {
            if presentedAsSheet {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .task(id: plansFingerprint) { await reload() }
        .sheet(isPresented: $editing) {
            NavigationStack {
                KernProgramEditor(program: current) { updated in Task { await model.saveProgram(updated, repo: repo) } }
            }
            .environmentObject(repo)
        }
        .sheet(item: $editingRoutine) { request in
            NavigationStack {
                KernRoutineEditor(routine: request.routine, isNew: request.isNew,
                                  weekdays: request.isNew ? [] : model.weekdays(of: request.routine),
                                  exercises: model.exercises, programTitle: current.displayName,
                                  performance: model.performanceHistory,
                                  onSave: { updated, weekdays in
                                      Task {
                                          await model.saveRoutine(updated, weekdays: weekdays, repo: repo)
                                          await reload()
                                      }
                                  },
                                  onDelete: { id in
                                      Task {
                                          await model.deleteRoutine(id, repo: repo)
                                          await reload()
                                      }
                                  })
            }
            .environmentObject(repo)
        }
        .confirmationDialog("Delete this plan?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete plan", role: .destructive) {
                Task { await model.deleteProgram(current.id, repo: repo); dismiss() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Its routines and its week go with it. Workouts you have logged stay in your history.")
        }
    }

    /// Changes whenever a plan is taken up, stood down or edited, as on the original page.
    private var plansFingerprint: String {
        model.programs.map { "\($0.id)|\($0.updatedAt)|\($0.isActive)" }.joined(separator: ",")
            + "|\(model.plan.routines.count)"
    }

    private func reload() async {
        routines = TrainingProgramEditing.inWeekOrder(await model.routines(ofProgram: program.id, repo: repo),
                                                      schedule: current.schedule)
        runs = await repo.nativeTrainingBlockRuns(programId: program.id)
    }

    private var kindTitle: String {
        switch current.kind {
        case .strength: return "Strength"
        case .conditioning: return "Conditioning"
        case .mobility: return "Mobility"
        }
    }

    // MARK: Cards

    private var stateCard: some View {
        StatementCard(lifted: current.isActive) {
            Text(current.isActive
                 ? "This plan is in your week, on Today and in the quick start."
                 : "Resting. Nothing from this plan can be started until you follow it.")
                .font(.kern(.subheadline)).foregroundStyle(Statement.body)
                .fixedSize(horizontal: false, vertical: true)
            if current.isActive {
                Button("Let this plan rest") { Task { await model.deactivateProgram(current.id, repo: repo) } }
                    .buttonStyle(KernButtonStyle(kind: .secondary, tint: Statement.text, compact: true))
                    .padding(.top, 12)
            } else {
                Button { Task { await model.activateProgram(current.id, repo: repo) } } label: {
                    Label("Follow this plan", systemImage: "play.fill")
                }
                .buttonStyle(KernButtonStyle(tint: Statement.energy))
                .padding(.top, 12)
                if let replaced = model.programs.first(where: { $0.isActive && $0.kind == current.kind && $0.id != current.id }) {
                    Text("\(replaced.displayName) goes back to resting.").font(.kern(.caption)).foregroundStyle(Statement.dim)
                        .padding(.top, 6)
                }
            }
        }
    }

    private func blockCard(_ block: TrainingProgramBlock) -> some View {
        let state = blockState
        let trailing: String = {
            guard let state else { return "\(block.weeks) weeks, starts when the plan is followed" }
            return state.isFinished ? "finished" : "week \(state.week) of \(state.weeks)"
        }()
        return StatementCard {
            KernEyebrow(text: "Block", trailing: trailing, icon: "chart.bar", tint: Statement.energy)
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(1...max(1, block.weeks), id: \.self) { week in
                    let deload = TrainingBlockState.isDeloadWeek(week, block: block)
                    let height = deload ? 0.45 : 0.5 + 0.5 * Double(week) / Double(max(1, block.weeks))
                    let isCurrent = state?.week == week && state?.isFinished == false
                    let past = (state?.week ?? 0) > week || state?.isFinished == true
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(past ? Statement.energy : isCurrent ? Statement.energy.opacity(0.6) : Statement.raised)
                        .frame(height: 46 * height).frame(maxWidth: .infinity)
                }
            }
            .frame(height: 46, alignment: .bottom)
            .padding(.top, 12).padding(.bottom, 8)
            .accessibilityHidden(true)
            Text(blockLine(block, state: state)).font(.kern(.caption)).foregroundStyle(Statement.dim)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func blockLine(_ block: TrainingProgramBlock, state: TrainingBlockState.State?) -> String {
        if let state {
            if state.isFinished { return "Nothing has changed by itself. Run it again, build the next one, or follow another plan." }
            if state.isDeload { return "A lighter week: this week's sessions are prescribed at \(Int((state.loadFactor * 100).rounded())) % of their load." }
            if state.week < block.weeks,
               let next = ((state.week + 1)...block.weeks).first(where: { TrainingBlockState.isDeloadWeek($0, block: block) }) {
                return "Lighter week in week \(next). " + KernWorkoutsPlanTab.progressionLine(block)
            }
        }
        return KernWorkoutsPlanTab.progressionLine(block)
    }

    private var finishedRuns: [TrainingBlockRun] { runs.filter { $0.endedOn != nil } }

    private func report(_ run: TrainingBlockRun) -> BlockReport {
        BlockReport.make(run: run, workouts: model.workouts, exercises: model.exerciseById,
                         sessionsPerWeek: current.targets.sessionsPerWeek, today: Repository.localDayKey(Date()))
    }

    @ViewBuilder private var runningBlockCard: some View {
        if let run = runs.first(where: { $0.endedOn == nil }) {
            StatementCard {
                KernEyebrow(text: "This block so far", icon: "flag", tint: Statement.energy)
                figures(report(run)).padding(.top, 4)
            }
        }
    }

    private func figures(_ report: BlockReport) -> some View {
        VStack(spacing: 0) {
            KernRow(label: "Sessions", value: report.plannedSessions.map { "\(report.doneSessions) of \($0)" } ?? "\(report.doneSessions)")
            StatementRule()
            KernRow(label: "Work sets", value: "\(report.workSets)")
            if report.loadKg > 0 {
                StatementRule()
                KernRow(label: "Moved", value: TrainingPreferences.formattedVolume(report.loadKg))
            }
            if report.unpricedWorkSets > 0 {
                Text("\(report.unpricedWorkSets) sets carried no weight to count.")
                    .font(.kern(.caption)).foregroundStyle(Statement.dim)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 4)
            }
        }
    }

    @ViewBuilder private var targetsCard: some View {
        if !current.targets.isEmpty || current.notes != nil {
            StatementCard {
                KernEyebrow(text: "What it asks of a week", icon: "target", tint: Statement.energy)
                VStack(spacing: 0) {
                    if let sessions = current.targets.sessionsPerWeek {
                        KernRow(label: "Sessions", value: "\(sessions) a week")
                    }
                    if let minutes = current.targets.cardioMinutesPerWeek {
                        if current.targets.sessionsPerWeek != nil { StatementRule() }
                        KernRow(label: "Cardio", value: "\(minutes) min a week")
                    }
                }
                .padding(.top, 2)
                if let notes = current.notes {
                    Text(notes).font(.kern(.footnote)).foregroundStyle(Statement.body).padding(.top, 6)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var routinesCard: some View {
        StatementCard {
            KernEyebrow(text: "Routines", trailing: "\(routines.count)", icon: "list.bullet", tint: Statement.energy)
            VStack(spacing: 0) {
                if routines.isEmpty {
                    Text("No routines yet.").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
                }
                ForEach(Array(routines.enumerated()), id: \.element.id) { index, routine in
                    if index > 0 { StatementRule() }
                    Button { editingRoutine = .existing(routine) } label: {
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(routine.title.isEmpty ? "Untitled" : routine.title).font(.kern(.subheadline, .semibold))
                                Text("\(routine.exercises.count) exercises · about \(SessionEstimate.minutes(routine)) min")
                                    .font(.kern(.caption)).foregroundStyle(Statement.dim)
                            }
                            Spacer(minLength: 8)
                            Text(weekdayLabel(routine)).font(.kern(.caption)).foregroundStyle(Statement.dim)
                            Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Statement.faint)
                        }
                        .padding(.vertical, 9)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.kernPlain)
                }
                Button { editingRoutine = .new(in: current.id) } label: {
                    Label("New routine in this plan", systemImage: "plus").font(.kern(.subheadline, .semibold))
                        .foregroundStyle(Statement.energy).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .buttonStyle(.kernPlain)
            }
            .padding(.top, 4)
        }
    }

    private func weekdayLabel(_ routine: TrainingRoutine) -> String {
        let days = RoutineEditing.weekdays(of: routine.id, in: current.schedule)
        return days.isEmpty ? "No day" : TrainingWeekday.allCases.filter(days.contains).map(KernTrainingDays.short).joined(separator: " ")
    }

    private var historyCard: some View {
        StatementCard {
            KernEyebrow(text: "Earlier blocks", icon: "clock.arrow.circlepath", tint: Statement.energy)
            let newestFirst = Array(finishedRuns.reversed())
            ForEach(Array(newestFirst.enumerated()), id: \.element.id) { index, run in
                if index > 0 { StatementRule().padding(.top, 6) }
                HStack(alignment: .firstTextBaseline) {
                    Text("\(run.startedOn) to \(run.endedOn ?? "")").font(.kern(.subheadline, .semibold))
                    Spacer(minLength: 8)
                    Text(run.outcome == .finished ? "Finished" : "Stopped early").font(.kern(.caption)).foregroundStyle(Statement.dim)
                }
                .padding(.top, 10)
                figures(report(run))
                if newestFirst.indices.contains(index + 1),
                   let line = comparison(previous: report(newestFirst[index + 1]), current: report(run)) {
                    Text(line).font(.kern(.caption)).foregroundStyle(Statement.dim)
                }
            }
        }
    }

    private func comparison(previous: BlockReport, current: BlockReport) -> String? {
        let delta = BlockReport.compare(previous: previous, current: current)
        var parts: [String] = []
        if delta.workSets != 0 {
            parts.append(delta.workSets > 0 ? "\(delta.workSets) work sets more than the block before"
                                            : "\(-delta.workSets) work sets fewer than the block before")
        }
        if abs(delta.loadKg) >= 1 {
            parts.append(delta.loadKg > 0 ? "\(TrainingPreferences.formattedVolume(delta.loadKg)) more moved"
                                          : "\(TrainingPreferences.formattedVolume(-delta.loadKg)) less moved")
        }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    /// The same figures the page shows, for the coach; nothing derived again, as on the original page.
    private var coachContext: CoachCardContext? {
        guard !routines.isEmpty else { return nil }
        let review = model.review(of: current, routines: routines)
        let week = review.weeklySetsByRegion.filter { $0.value > 0 }.sorted { $0.value > $1.value }
            .map { "\(PlanReviewCard.regionName($0.key)) \($0.value.formatted(.number.precision(.fractionLength(0...1))))" }
            .joined(separator: ", ")
        let minutes = review.sessionMinutes.values.sorted()
        var lines = ["Plan: \(current.displayName). Sessions a week: \(review.weeklySessionCount). Sets a week by region: \(week)."]
        if let low = minutes.first, let high = minutes.last { lines.append("Minutes a session: \(low) to \(high).") }
        if let state = blockState {
            lines.append(state.isFinished ? "Its block has finished." : "Block week \(state.week) of \(state.weeks).")
        }
        return CoachCardContext(title: "This plan", summary: lines.joined(separator: " "),
                                suggestions: ["Does this plan fit what I have been training lately?",
                                              "What would you change about this plan?",
                                              "What should the next block look like?"],
                                requiredPurposes: [.planning, .workouts])
    }
}

// MARK: - A plan's settings

/// A plan's name, kind, notes, what it asks of a week and its block. Nothing here starts a plan, as in
/// `TrainingProgramEditorView`, which this replaces.
struct KernProgramEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var program: TrainingProgram
    let onSave: (TrainingProgram) -> Void
    @State private var hasBlock: Bool
    @State private var block: TrainingProgramBlock
    @State private var sessionsPerWeek: Int
    @State private var cardioMinutes: Int

    private static let kinds: [(TrainingProgramKind, String)] = [(.strength, "Strength"), (.conditioning, "Conditioning"), (.mobility, "Mobility")]
    private static let progressions: [(BlockProgressionPolicy, String)] = [
        (.none, "Only what you earn"), (.weeklyLoad, "A weight step a week"), (.weeklyVolume, "A set more a week")
    ]

    init(program: TrainingProgram, onSave: @escaping (TrainingProgram) -> Void) {
        var named = program
        named.title = program.displayName
        _program = State(initialValue: named)
        self.onSave = onSave
        _hasBlock = State(initialValue: program.block != nil)
        _block = State(initialValue: program.block ?? TrainingProgramBlock())
        _sessionsPerWeek = State(initialValue: program.targets.sessionsPerWeek ?? 0)
        _cardioMinutes = State(initialValue: program.targets.cardioMinutesPerWeek ?? 0)
    }

    var body: some View {
        KernEditorPage(title: "Plan", subtitle: "Following it is a separate step, on its page") {
            StatementCard {
                KernTextRow(label: "Name", prompt: "My plan", text: $program.title, large: true)
                StatementRule()
                VStack(alignment: .leading, spacing: 6) {
                    Text("Kind").font(.kern(.caption)).foregroundStyle(Statement.dim)
                    KernSegment(labels: Self.kinds.map(\.1),
                                selection: Binding(get: { Self.kinds.firstIndex { $0.0 == program.kind } ?? 0 },
                                                   set: { program.kind = Self.kinds[$0].0 }),
                                fill: true)
                }
                .padding(.vertical, 8)
                StatementRule()
                KernTextRow(label: "Notes", prompt: "What this plan is for",
                            text: Binding(get: { program.notes ?? "" }, set: { program.notes = $0.isEmpty ? nil : $0 }),
                            multiline: true)
            }
            KernSettingsNote(text: "One strength plan is followed at a time, and one plan of another kind can run beside it.")
            StatementCard {
                KernEyebrow(text: "What it asks of a week", icon: "target", tint: Statement.energy)
                KernStepRow(label: "Sessions", value: sessionsPerWeek > 0 ? "\(sessionsPerWeek) a week" : "None",
                            canLess: sessionsPerWeek > 0, canMore: sessionsPerWeek < 14,
                            less: { sessionsPerWeek -= 1 }, more: { sessionsPerWeek += 1 })
                StatementRule()
                KernStepRow(label: "Cardio", value: cardioMinutes > 0 ? "\(cardioMinutes) min" : "None",
                            canLess: cardioMinutes > 0, canMore: cardioMinutes < 1_200,
                            less: { cardioMinutes = max(0, cardioMinutes - 15) }, more: { cardioMinutes += 15 })
            }
            KernSettingsNote(text: "These belong to the plan and leave with it.")
            StatementCard {
                KernSettingsToggle(title: "Run for a set number of weeks", isOn: $hasBlock)
                if hasBlock {
                    StatementRule()
                    KernStepRow(label: "Weeks", value: "\(block.weeks)", canLess: block.weeks > 2, canMore: block.weeks < 52,
                                less: { block.weeks -= 1 }, more: { block.weeks += 1 })
                    StatementRule()
                    KernSettingsToggle(title: "Lighter final week", isOn: $block.deloadInFinalWeek)
                    StatementRule()
                    KernSettingsToggle(title: "A lighter week every few weeks",
                                       isOn: Binding(get: { block.deloadEveryWeeks != nil },
                                                     set: { block.deloadEveryWeeks = $0 ? 4 : nil }))
                    if let every = block.deloadEveryWeeks {
                        StatementRule()
                        KernStepRow(label: "Every", value: "\(every) weeks", canLess: every > 2, canMore: every < 12,
                                    less: { block.deloadEveryWeeks = every - 1 }, more: { block.deloadEveryWeeks = every + 1 })
                    }
                    StatementRule()
                    KernPickRow(label: "Over the block", options: Self.progressions, selection: $block.progression)
                }
            }
            KernSettingsNote(text: hasBlock
                             ? "A lighter week keeps \(Int((block.deloadFactor * 100).rounded())) % of the load. The plan says when its last week is behind you, and changes nothing by itself."
                             : "Without a block the plan simply runs on.")
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save", action: save).fontWeight(.semibold)
                    .disabled(program.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private func save() {
        program.targets = TrainingProgramTargets(sessionsPerWeek: sessionsPerWeek > 0 ? sessionsPerWeek : nil,
                                                 cardioMinutesPerWeek: cardioMinutes > 0 ? cardioMinutes : nil,
                                                 effortLow: program.targets.effortLow, effortHigh: program.targets.effortHigh)
        // A running block keeps the day it started from.
        var kept = block
        kept.startedOn = program.block?.startedOn
        program.block = hasBlock ? kept : nil
        onSave(program)
        dismiss()
    }
}

// MARK: - Ready-made plans

/// The ready-made plans as Kern cards. Picking one writes it as a resting plan, as in the original list.
struct KernTemplateList: View {
    @ObservedObject var model: TrainingHubModel
    var onSaved: (TrainingProgram) -> Void = { _ in }
    @EnvironmentObject private var repo: Repository
    @Environment(\.dismiss) private var dismiss
    @State private var saving = false
    @State private var weeks: [String: Set<TrainingWeekday>] = [:]

    private var templates: [TrainingProgramCatalog.Template] { TrainingProgramCatalog.templates(exercises: model.exercises) }

    var body: some View {
        KernEditorPage(title: "Ready-made plans", subtitle: "Known programmes, filled with your exercises") {
            ForEach(templates) { template in
                Button { pick(template) } label: { card(template) }
                    .buttonStyle(.kernPlain)
                    .disabled(saving)
            }
            KernSettingsNote(text: "A plan picked here rests until you follow it, and everything in it can be changed.")
        }
        .task { await loadWeeks() }
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
    }

    private func card(_ template: TrainingProgramCatalog.Template) -> some View {
        StatementCard {
            HStack(alignment: .firstTextBaseline) {
                Text(template.title).font(.kern(.body, .semibold)).foregroundStyle(Statement.text)
                Spacer(minLength: 8)
                Text("\(template.daysPerWeek) days").font(.kern(.caption)).foregroundStyle(Statement.dim)
            }
            Text(template.summary).font(.kern(.footnote)).foregroundStyle(Statement.body)
                .multilineTextAlignment(.leading).padding(.top, 2)
                .fixedSize(horizontal: false, vertical: true)
            if let days = weeks[template.id] {
                KernWeekCells(days: days).padding(.top, 10)
            }
            let credit = template.origin.name.flatMap { name in template.origin.attribution.map { "\(name), \($0)" } }
            if let credit {
                Text(credit).font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 8)
                    .multilineTextAlignment(.leading)
            }
            if let missing = missingEquipment(template) {
                Text("Needs \(missing)").font(.kern(.caption)).foregroundStyle(KernSoft.amber).padding(.top, credit == nil ? 8 : 2)
                    .multilineTextAlignment(.leading)
            }
        }
        .contentShape(Rectangle())
    }

    /// Off the main actor, as the original list does it: making a template runs the builder.
    private func loadWeeks() async {
        guard weeks.isEmpty else { return }
        let now = Int(Date().timeIntervalSince1970)
        let step = TrainingPreferences.weightStep(for: ["barbell"])
        let made = templates
        weeks = await Task.detached(priority: .userInitiated) { () -> [String: Set<TrainingWeekday>] in
            Dictionary(made.map { ($0.id, Set($0.make(now, step).program.schedule.keys)) }, uniquingKeysWith: { first, _ in first })
        }.value
    }

    private func missingEquipment(_ template: TrainingProgramCatalog.Template) -> String? {
        let available = TrainingPreferences.availableEquipment
        guard !available.isEmpty, !template.requiredEquipment.isEmpty else { return nil }
        let missing = template.requiredEquipment.subtracting(available.map(TrainingEquipmentCatalog.canonical))
        return missing.isEmpty ? nil : missing.sorted().joined(separator: ", ")
    }

    private func pick(_ template: TrainingProgramCatalog.Template) {
        guard !saving else { return }
        saving = true
        let result = template.make(Int(Date().timeIntervalSince1970), TrainingPreferences.weightStep(for: ["barbell"]))
        Task {
            let saved = await model.saveBuiltPlan(result.program, routines: result.routines, activate: false, repo: repo)
            saving = false
            guard saved else { return }
            onSaved(result.program)
            dismiss()
        }
    }
}

// MARK: - One day changed

/// One date set apart from the week: rest, or any routines of the plan. The week itself stays as it is.
/// Replaces `TrainingDayEditorView`.
struct KernDayEditor: View {
    @Environment(\.dismiss) private var dismiss
    let date: Date
    let routines: [TrainingRoutine]
    let onSave: (TrainingDayOverride) -> Void
    let onReset: (String) -> Void
    @State private var selected: Set<UUID>
    @State private var isRest: Bool
    private let day: String
    private let changed: Bool

    init(date: Date, plan: TrainingPlan, onSave: @escaping (TrainingDayOverride) -> Void, onReset: @escaping (String) -> Void) {
        self.date = date
        routines = plan.routines
        self.onSave = onSave
        self.onReset = onReset
        let key = TrainingHubModel.dayString(date)
        day = key
        let existing = plan.overrides.last { $0.day == key }
        changed = existing != nil
        let weekly = plan.schedule[TrainingHubModel.weekday(date)] ?? []
        _selected = State(initialValue: Set(existing?.routineIds ?? weekly))
        _isRest = State(initialValue: existing?.isRest ?? false)
    }

    var body: some View {
        KernEditorPage(title: date.formatted(.dateTime.weekday(.wide).day().month(.wide)),
                       subtitle: changed ? "Changed from the week" : "As the week has it") {
            StatementCard {
                KernSettingsToggle(title: "Rest day", detail: "Nothing planned on this date", isOn: $isRest)
            }
            if !isRest {
                StatementCard {
                    KernEyebrow(text: "Routines on this date", trailing: selected.isEmpty ? "none" : "\(selected.count)",
                                icon: "list.bullet", tint: Statement.energy)
                    if routines.isEmpty {
                        Text("No routines yet.").font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.top, 8)
                    }
                    KernFlow(spacing: 6) {
                        ForEach(routines) { routine in
                            let on = selected.contains(routine.id)
                            Button {
                                if on { selected.remove(routine.id) } else { selected.insert(routine.id) }
                            } label: { KernFocusChip(title: routine.title, on: on, tint: Statement.accent) }
                            .buttonStyle(.kernPlain)
                            .accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                    .padding(.top, 10)
                }
            }
            KernSettingsNote(text: "A change here is for this date only. Your weekly schedule stays as it is.")
            if changed {
                Button("Back to the week's plan") { onReset(day); dismiss() }
                    .buttonStyle(KernButtonStyle(kind: .secondary, tint: Statement.text))
            }
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    onSave(TrainingDayOverride(day: day, routineIds: routines.map(\.id).filter(selected.contains), isRest: isRest))
                    dismiss()
                }
                .fontWeight(.semibold)
            }
        }
    }
}

// MARK: - The week in detail

/// Every day of the followed plan's week with a chip per routine, any number on a day. Replaces
/// `TrainingScheduleEditorView` (whose rows patch 214 had already made Kern's).
struct KernScheduleEditor: View {
    @Environment(\.dismiss) private var dismiss
    let routines: [TrainingRoutine]
    let planTitle: String?
    let onSave: ([TrainingWeekday: [UUID]]) -> Void
    @State private var schedule: [TrainingWeekday: [UUID]]

    init(program: TrainingProgram?, routines: [TrainingRoutine], onSave: @escaping ([TrainingWeekday: [UUID]]) -> Void) {
        self.routines = routines
        planTitle = program?.displayName
        self.onSave = onSave
        _schedule = State(initialValue: program?.schedule ?? [:])
    }

    var body: some View {
        KernEditorPage(title: "The week in detail", subtitle: planTitle ?? "") {
            if routines.isEmpty {
                StatementCard {
                    Text("No routines yet").font(.kern(.body, .semibold))
                    Text("Make or add a routine before building the week.").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        .padding(.top, 2)
                }
            } else {
                StatementCard {
                    ForEach(TrainingWeekday.allCases, id: \.rawValue) { weekday in
                        if weekday != .monday { StatementRule() }
                        KernScheduleDayRow(title: Text(KernTrainingDays.name(weekday)), routines: routines,
                                           selected: schedule[weekday, default: []]) { id in
                            toggle(id, on: weekday)
                        }
                    }
                }
                KernSettingsNote(text: "Tap a routine to put it on a day, again to take it off. A day with none is a rest day.")
            }
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { onSave(schedule); dismiss() }.fontWeight(.semibold).disabled(routines.isEmpty)
            }
        }
    }

    private func toggle(_ id: UUID, on weekday: TrainingWeekday) {
        var ids = schedule[weekday] ?? []
        if ids.contains(id) { ids.removeAll { $0 == id } } else { ids.append(id) }
        schedule[weekday] = ids
    }
}

// MARK: - Imports

/// Routines from Hevy or OpenGym before they are stored: each can be left out, the source's week is offered
/// apart, and what could not be matched is said. Replaces `TrainingRoutineImportPreviewView`.
struct KernRoutineImportPreview: View {
    let preview: TrainingHubModel.RoutineImportPreview
    let exercises: [String: TrainingExercise]
    let onCancel: () -> Void
    let onImport: (Set<UUID>, Bool) -> Void
    @State private var selected: Set<UUID>
    @State private var includeSchedule = false

    init(preview: TrainingHubModel.RoutineImportPreview, exercises: [String: TrainingExercise],
         onCancel: @escaping () -> Void, onImport: @escaping (Set<UUID>, Bool) -> Void) {
        self.preview = preview
        self.exercises = exercises
        self.onCancel = onCancel
        self.onImport = onImport
        _selected = State(initialValue: Set(preview.result.routines.map(\.id)))
    }

    private var sourceName: String {
        switch preview.source {
        case .hevy: "Hevy"
        case .openGym: "OpenGym"
        }
    }

    private var scheduledDays: Set<TrainingWeekday> {
        Set(TrainingWeekday.allCases.filter { (preview.result.schedule[$0] ?? []).contains(where: selected.contains) })
    }

    var body: some View {
        NavigationStack {
            KernEditorPage(title: "Import routines", subtitle: "From \(sourceName), \(selected.count) of \(preview.result.routines.count) picked") {
                StatementCard {
                    ForEach(Array(preview.result.routines.enumerated()), id: \.element.id) { index, routine in
                        if index > 0 { StatementRule() }
                        Toggle(isOn: Binding(get: { selected.contains(routine.id) },
                                             set: { on in if on { selected.insert(routine.id) } else { selected.remove(routine.id) } })) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: routine.title).font(.kern(.subheadline, .semibold))
                                Text(summary(routine)).font(.kern(.caption)).foregroundStyle(Statement.dim)
                                if preview.alreadyImported.contains(routine.id) {
                                    Text("Imported before. Importing again updates it.").font(.kern(.caption)).foregroundStyle(KernSoft.amber)
                                }
                            }
                        }
                        .tint(Statement.good)
                        .padding(.vertical, 8)
                    }
                }
                if !preview.result.schedule.isEmpty {
                    StatementCard {
                        KernSettingsToggle(title: "Add to my week", detail: "Your planned days stay; these go beside them",
                                           isOn: $includeSchedule)
                            .disabled(scheduledDays.isEmpty)
                        if !scheduledDays.isEmpty { KernWeekCells(days: scheduledDays).padding(.top, 4).padding(.bottom, 4) }
                    }
                }
                if !preview.result.newExercises.isEmpty || preview.result.skippedExercises > 0 {
                    StatementCard {
                        KernEyebrow(text: "Exercises", icon: "dumbbell", tint: Statement.energy)
                        if !preview.result.newExercises.isEmpty {
                            KernRow(label: "New, added to the library", value: "\(preview.result.newExercises.count)")
                            Text(preview.result.newExercises.map(\.title).formatted(.list(type: .and)))
                                .font(.kern(.caption)).foregroundStyle(Statement.dim)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if preview.result.skippedExercises > 0 {
                            KernRow(label: "Not found in Kern, left out", value: "\(preview.result.skippedExercises)")
                                .foregroundStyle(KernSoft.amber)
                        }
                    }
                }
                KernSettingsNote(text: "Only routines come in, no workouts or body data. None of your own routines is changed.")
                Button("Import \(selected.count == 1 ? "1 routine" : "\(selected.count) routines")") { onImport(selected, includeSchedule) }
                    .buttonStyle(KernButtonStyle(tint: Statement.text))
                    .disabled(selected.isEmpty)
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: onCancel) } }
        }
    }

    private func summary(_ routine: TrainingRoutine) -> String {
        let names = routine.exercises.prefix(3).compactMap { slot in
            exercises[slot.exerciseId]?.title ?? preview.result.newExercises.first { $0.id == slot.exerciseId }?.title
        }
        let more = routine.exercises.count > 3 ? ", …" : ""
        return "\(routine.exercises.count) exercises · " + names.joined(separator: ", ") + more
    }
}

/// A FitNotes or Strong history before it is stored: how many workouts, exercises and sets, how many were mapped
/// to muscles, the rows that will be skipped. Replaces `TrainingHistoryImportPreviewView`.
struct KernHistoryImportPreview: View {
    let preview: TrainingHubModel.HistoryImportPreview
    let onCancel: () -> Void
    let onImport: () -> Void

    var body: some View {
        NavigationStack {
            KernEditorPage(title: "Import history", subtitle: "Ready to bring in") {
                KernTileRow {
                    KernTile(label: "Workouts", icon: "calendar", tint: Statement.energy, value: preview.workoutCount.formatted())
                    KernTile(label: "Sets", icon: "list.number", tint: Statement.energy, value: preview.setCount.formatted())
                }
                StatementCard {
                    KernRow(label: "Exercises", value: preview.exerciseCount.formatted())
                    StatementRule()
                    KernRow(label: "Mapped to muscles", value: "\(preview.mappedExerciseCount) of \(preview.exerciseCount)")
                    Text("Mapped exercises count toward Strength, Training load and the muscle map. The others keep their sets and can be mapped later.")
                        .font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.bottom, 4)
                        .fixedSize(horizontal: false, vertical: true)
                    if preview.result.skippedRows > 0 {
                        StatementRule()
                        KernRow(label: "Incomplete rows, skipped", value: "\(preview.result.skippedRows)")
                            .foregroundStyle(KernSoft.amber)
                    }
                }
                KernSettingsNote(text: "Only the exercises and completed sets are stored. The file itself is not copied into Kern.")
                Button("Import", action: onImport).buttonStyle(KernButtonStyle(tint: Statement.text))
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: onCancel) } }
        }
    }
}
