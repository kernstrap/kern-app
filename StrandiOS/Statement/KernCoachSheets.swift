import SwiftUI
import StrandDesign
import WhoopStore

// LOCAL PATCH 218 (not upstream): the coach chat's plan book and its small sheets, and the Hevy review sheets, in
// Kern's pieces. Replaces, where the chat opens them on iOS: `CoachPlanView` with its `PlanEffectFeedbackSheet`
// (a system Form), `PlanSwapSheet`, `PlanTimeSheet`, `PlanRescheduleSheet` (Strand/Screens/CoachPlanView.swift),
// `HevyRoutineReviewView` and `HevyWorkoutReviewView`. Same stores, same calls (accept / decline / swap / set or
// clear a time / move / done / skip with a reason / link goals / record an effect / send to Hevy / discard), same
// order of toolbar actions and the same "nothing is sent until you press this" lines.

// MARK: - Shared pieces

/// A small action inside a plan card: filled in the accent when it is the card's main answer.
private struct KernPlanAction: View {
    let title: String
    let icon: String
    var prominent = false
    let run: () -> Void

    var body: some View {
        Button(action: run) {
            Label(LocalizedStringKey(title), systemImage: icon)
                .font(.kern(.footnote, .semibold))
                .lineLimit(1)
                .foregroundStyle(prominent ? Statement.ground : Statement.text)
                .padding(.horizontal, 11).frame(minHeight: 34)
                .background(prominent ? Statement.accent : Statement.raised,
                            in: RoundedRectangle(cornerRadius: KernRadius.small, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.kernPlain)
        .accessibilityLabel(LocalizedStringKey(title))
    }
}

/// The plan's day as the original names it: Today, Tomorrow, Yesterday, else "Tue 9 Dec".
private func kernPlanDayLabel(_ day: String) -> String {
    let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd"
    guard let date = df.date(from: day) else { return day }
    if Calendar.current.isDateInToday(date) { return "Today" }
    if Calendar.current.isDateInTomorrow(date) { return "Tomorrow" }
    if Calendar.current.isDateInYesterday(date) { return "Yesterday" }
    let out = DateFormatter(); out.dateFormat = "EEE d MMM"
    return out.string(from: date)
}

/// A sheet's Cancel and its confirming action, in Kern's accent.
private struct KernPlanToolbar: ToolbarContent {
    let confirm: String
    let canConfirm: Bool
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Cancel", action: onCancel).foregroundStyle(Statement.accent)
        }
        ToolbarItem(placement: .confirmationAction) {
            Button(LocalizedStringKey(confirm), action: onConfirm).fontWeight(.semibold)
                .foregroundStyle(canConfirm ? Statement.accent : Statement.dim)
                .disabled(!canConfirm)
        }
    }
}

// MARK: - Plan book

/// `CoachPlanView` in Kern's parts: what the coach suggested, what you agreed to, and what happened.
struct KernCoachPlanView: View {
    @AppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = EffortScale.hundred.rawValue
    private var effortScale: EffortScale { UnitPrefs.resolveEffortScale(effortScaleRaw) }

    @EnvironmentObject private var coach: AICoachEngine
    @EnvironmentObject private var repo: Repository
    @ObservedObject private var store = CoachPlanStore.shared
    @ObservedObject private var goalStore = CoachGoalStore.shared
    @Environment(\.dismiss) private var dismiss

    @State private var inputs = PlanConsequence.Inputs()
    @State private var swapping: PlanProposal?
    @State private var scheduling: PlanProposal?
    @State private var rescheduling: PlanProposal?
    @State private var feedbackProposal: PlanProposal?
    @State private var skippingReason: PlanProposal?

    init() {}

    private var today: String { Repository.localDayKey(Date()) }

    var body: some View {
        NavigationStack {
            StatementScreen {
                StatementHeader(title: String(localized: "Your plan"), subtitle: "")
                if !store.reconciliationResolutions.isEmpty {
                    StatementSectionLabel(text: String(localized: "Needs your check"))
                    ForEach(store.reconciliationResolutions) { resolution in reconciliationCard(resolution) }
                }
                goalContextCard
                if !store.pending.isEmpty {
                    StatementSectionLabel(text: String(localized: "Waiting for your call"))
                    ForEach(store.pending) { p in pendingCard(p) }
                }
                let upcoming = store.commitments(fromDay: today)
                if !upcoming.isEmpty {
                    StatementSectionLabel(text: String(localized: "Agreed"))
                    ForEach(upcoming) { p in commitmentCard(p) }
                }
                let recent = Array(store.proposals.filter { $0.day < today && $0.status.isDecided }.prefix(10))
                if !recent.isEmpty {
                    StatementSectionLabel(text: String(localized: "Recently"))
                    StatementCard {
                        ForEach(Array(recent.enumerated()), id: \.element.id) { index, p in
                            if index > 0 { StatementRule() }
                            historyRow(p)
                        }
                    }
                }
                if store.proposals.isEmpty { emptyState }
            }
            .navigationTitle("Your plan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { Text(verbatim: "") }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.foregroundStyle(Statement.accent)
                }
            }
            .task {
                inputs = await coach.planInputs()
                await PlanReconciliationCoordinator.reconcile(repo: repo)
                await GoalTrackingStore.shared.refresh(repo: repo)
            }
            .sheet(item: $swapping) { p in KernPlanSwapSheet(proposal: p, inputs: inputs) }
            .sheet(item: $scheduling) { p in KernPlanTimeSheet(proposal: p) }
            .sheet(item: $rescheduling) { p in KernPlanRescheduleSheet(proposal: p) }
            .sheet(item: $feedbackProposal) { p in KernPlanEffectFeedbackSheet(proposal: p) }
            .confirmationDialog("Why didn't it happen?",
                                isPresented: Binding(get: { skippingReason != nil },
                                                     set: { if !$0 { skippingReason = nil } }),
                                titleVisibility: .visible,
                                presenting: skippingReason) { p in
                ForEach(PlanProposal.SkipReason.allCases, id: \.self) { reason in
                    Button(LocalizedStringKey(reason.label)) { store.skip(p.id, reason: reason) }
                }
                Button("Cancel", role: .cancel) {}
            }
        }
        .environment(\.colorScheme, .dark)
        .tint(Statement.accent)
    }

    // MARK: Cards

    @ViewBuilder
    private func reconciliationCard(_ resolution: PlanReconciliationResolution) -> some View {
        if let proposal = store.proposals.first(where: { $0.id == resolution.proposalId }) {
            StatementCard {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "questionmark.circle.fill").foregroundStyle(KernSoft.amber)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(proposal.summary(effortScale: effortScale))
                                .font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.text)
                            Text(resolution.kind == .overdue
                                 ? "This date has passed, but nothing has been assumed."
                                 : "A recorded workout may belong to this plan.")
                                .font(.kern(.caption)).foregroundStyle(Statement.dim)
                        }
                    }
                    if resolution.kind == .candidates {
                        ForEach(resolution.candidates) { workout in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(workoutLine(workout)).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                                HStack(spacing: 8) {
                                    KernPlanAction(title: "Yes, link it", icon: "link", prominent: true) {
                                        store.confirmWorkout(workout, for: proposal.id)
                                    }
                                    KernPlanAction(title: "Not this workout", icon: "xmark") {
                                        store.rejectWorkout(workout.workoutKey, for: proposal.id)
                                    }
                                }
                            }
                            if workout.id != resolution.candidates.last?.id { StatementRule() }
                        }
                    } else {
                        HStack(spacing: 8) {
                            KernPlanAction(title: "Done", icon: "checkmark.circle", prominent: true) {
                                store.complete(proposal.id)
                            }
                            KernPlanAction(title: "Move day", icon: "calendar.badge.clock") { rescheduling = proposal }
                            KernPlanAction(title: "Didn't happen", icon: "xmark.circle") { skippingReason = proposal }
                        }
                    }
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: KernRadius.card, style: .continuous)
                    .strokeBorder(KernSoft.amber.opacity(0.4), lineWidth: 1)
            }
        }
    }

    private func workoutLine(_ workout: PlanWorkoutReference) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(workout.startTs))
        let when = date.formatted(date: .abbreviated, time: .shortened)
        let duration = workout.durationS.map { " · \(Int(($0 / 60).rounded())) min" } ?? ""
        return "\(workout.sport) · \(when)\(duration)"
    }

    private func cardHead(_ icon: String, _ p: PlanProposal, detail: String? = nil) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(Statement.accent)
                .frame(width: 30, height: 30).background(Statement.accent.opacity(0.16), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(p.summary(effortScale: effortScale))
                    .font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.text)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail {
                    Text(detail).font(.kern(.caption)).foregroundStyle(Statement.dim)
                }
            }
            Spacer(minLength: 4)
            Text(LocalizedStringKey(kernPlanDayLabel(p.day))).font(.kern(.caption, .semibold)).foregroundStyle(Statement.dim)
        }
    }

    private func pendingCard(_ p: PlanProposal) -> some View {
        StatementCard {
            VStack(alignment: .leading, spacing: 10) {
                cardHead("sparkles", p)
                if !p.rationale.isEmpty {
                    Text(p.rationale).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 8) {
                    // Accept opens the time sheet, as the original: agreeing and saying when are one step.
                    KernPlanAction(title: "Accept", icon: "checkmark", prominent: true) { scheduling = p }
                    KernPlanAction(title: "Change", icon: "arrow.triangle.2.circlepath") { swapping = p }
                    KernPlanAction(title: "Not this one", icon: "xmark") {
                        StrandHaptic.selection.play()
                        store.decline(p.id)
                    }
                }
            }
        }
    }

    private func commitmentCard(_ p: PlanProposal) -> some View {
        StatementCard {
            VStack(alignment: .leading, spacing: 10) {
                cardHead("calendar", p, detail: p.swappedFrom.map { String(localized: "swapped from \($0)") })
                if p.status == .completed {
                    effectFeedbackControl(p)
                } else {
                    HStack(spacing: 8) {
                        KernPlanAction(title: p.time == nil ? "Set a time" : "Change time", icon: "clock") { scheduling = p }
                        KernPlanAction(title: "Move day", icon: "calendar.badge.clock") { rescheduling = p }
                        KernPlanAction(title: "Swap", icon: "arrow.triangle.2.circlepath") { swapping = p }
                    }
                    HStack(spacing: 8) {
                        KernPlanAction(title: "Done", icon: "checkmark.circle", prominent: true) { store.complete(p.id) }
                        KernPlanAction(title: "Didn't happen", icon: "xmark.circle") { skippingReason = p }
                            .accessibilityLabel("Mark as not done, and say why")
                    }
                }
            }
        }
    }

    private func historyRow(_ p: PlanProposal) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: icon(for: p.status)).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(p.summary(effortScale: effortScale)).font(.kern(.subheadline)).foregroundStyle(Statement.text)
                    Text(statusLine(p)).font(.kern(.caption)).foregroundStyle(Statement.dim)
                }
                Spacer(minLength: 4)
                Text(LocalizedStringKey(kernPlanDayLabel(p.day))).font(.kern(.caption)).foregroundStyle(Statement.faint)
            }
            if p.status == .completed { effectFeedbackControl(p) }
        }
        .padding(.vertical, 9)
    }

    @ViewBuilder
    private func effectFeedbackControl(_ proposal: PlanProposal) -> some View {
        if let feedback = proposal.effectFeedback {
            Button { feedbackProposal = proposal } label: {
                Label(feedback.label, systemImage: "bubble.left.and.text.bubble.right")
                    .font(.kern(.caption)).foregroundStyle(Statement.dim)
            }
            .buttonStyle(.kernPlain)
            .kernReach(8)
            .accessibilityLabel("Recommendation effect: \(feedback.label). Change feedback")
        } else {
            KernPlanAction(title: "How did it feel?", icon: "bubble.left.and.text.bubble.right") {
                feedbackProposal = proposal
            }
        }
    }

    private var emptyState: some View {
        StatementCard {
            Text("No plan yet").font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.text)
            Text("Ask the coach what to do this week. Anything it suggests lands here for your yes first. Nothing gets scheduled behind your back.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 4)
        }
    }

    @ViewBuilder
    private var goalContextCard: some View {
        let goals = goalStore.activeGoals
        StatementCard {
            HStack(spacing: 8) {
                Image(systemName: "target").foregroundStyle(goals.isEmpty ? Statement.faint : Statement.accent)
                    .accessibilityHidden(true)
                Text(goals.isEmpty ? "No goal set" : "Working towards")
                    .font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.text)
            }
            .padding(.bottom, 4)
            if goals.isEmpty {
                Text("These sessions aren't tied to a target yet. Set a goal under Goal & Journey and the coach plans towards it.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(goals) { goal in
                    KernRow(label: goal.title.isEmpty ? goal.kind.label.localizedCatalogValue : goal.title,
                            value: goalTimeLine(goal))
                        .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func goalTimeLine(_ goal: CoachGoal) -> String {
        // LOCAL PATCH 222: the one countdown.
        return goal.weeksToGoText() ?? String(localized: "No target date set")
    }

    private func icon(for status: PlanProposal.Status) -> String {
        switch status {
        case .completed:      return "checkmark.circle.fill"
        case .skipped:        return "xmark.circle"
        case .declined:       return "hand.thumbsdown"
        case .paused:         return "pause.circle"
        case .modifiedByUser: return "arrow.triangle.2.circlepath"
        case .rescheduled:    return "calendar.badge.clock"
        case .accepted:       return "calendar"
        case .proposed:       return "sparkles"
        }
    }

    private func statusLine(_ p: PlanProposal) -> String {
        switch p.status {
        case .completed:
            if let feedback = p.effectFeedback {
                return String(localized: "completed, \(feedback.label.localizedCatalogValue)")
            }
            return String(localized: "completed: effect not rated")
        case .skipped:
            if let reason = p.skipReason {
                return String(localized: "didn't happen, \(reason.label.localizedCatalogValue)")
            }
            return String(localized: "didn't happen")
        case .declined:
            return String(localized: "you passed on this one")
        case .rescheduled:
            if let from = p.rescheduledFrom {
                return String(localized: "moved from \(kernPlanDayLabel(from).localizedCatalogValue)")
            }
            return String(localized: "moved")
        default:
            return p.status.rawValue
        }
    }
}

// MARK: - Recommendation effect

/// `PlanEffectFeedbackSheet` in Kern's parts: what happened after a completed session, and an optional note.
struct KernPlanEffectFeedbackSheet: View {
    @AppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = EffortScale.hundred.rawValue
    private var effortScale: EffortScale { UnitPrefs.resolveEffortScale(effortScaleRaw) }

    let proposal: PlanProposal
    @ObservedObject private var store = CoachPlanStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var selection: PlanProposal.EffectFeedback?
    @State private var note = ""

    init(proposal: PlanProposal) { self.proposal = proposal }

    var body: some View {
        NavigationStack {
            StatementScreen {
                StatementHeader(title: String(localized: "Recommendation effect"), subtitle: "")
                StatementCard {
                    Text(proposal.summary(effortScale: effortScale)).font(.kern(.subheadline, .semibold))
                        .foregroundStyle(Statement.text)
                    Text("Completion and effect are stored separately. Missing feedback stays missing and is never treated as “no effect”.")
                        .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        .fixedSize(horizontal: false, vertical: true).padding(.top, 4)
                }
                StatementSectionLabel(text: String(localized: "What happened afterwards?"))
                StatementCard {
                    ForEach(Array(PlanProposal.EffectFeedback.allCases.enumerated()), id: \.element) { index, feedback in
                        if index > 0 { StatementRule() }
                        Button { selection = feedback } label: {
                            HStack {
                                Text(feedback.label).font(.kern(.body)).foregroundStyle(Statement.text)
                                Spacer()
                                if selection == feedback {
                                    Image(systemName: "checkmark").foregroundStyle(Statement.accent)
                                }
                            }
                            .frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.kernPlain)
                        .accessibilityAddTraits(selection == feedback ? .isSelected : [])
                    }
                }
                StatementSectionLabel(text: String(localized: "Optional note"))
                StatementCard {
                    TextField("What did you notice?", text: $note, axis: .vertical)
                        .lineLimit(3...6).font(.kern(.body)).padding(.vertical, 8)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                KernPlanToolbar(confirm: "Save", canConfirm: selection != nil, onCancel: { dismiss() }) {
                    guard let selection else { return }
                    store.recordEffect(proposal.id, feedback: selection, note: note)
                    dismiss()
                }
            }
            .onAppear {
                selection = proposal.effectFeedback
                note = proposal.feedbackNote ?? ""
            }
        }
        .environment(\.colorScheme, .dark)
        .tint(Statement.accent)
    }
}

// MARK: - Swap

/// `PlanSwapSheet` in Kern's parts: another activity in its place, and what your own history says it costs.
struct KernPlanSwapSheet: View {
    let proposal: PlanProposal
    let inputs: PlanConsequence.Inputs

    @ObservedObject private var store = CoachPlanStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var sport = ""
    @State private var intent: PlanProposal.Intent = .moderate

    init(proposal: PlanProposal, inputs: PlanConsequence.Inputs) {
        self.proposal = proposal
        self.inputs = inputs
    }

    private var trimmed: String { sport.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var comparison: PlanConsequence.Comparison? {
        guard !trimmed.isEmpty else { return nil }
        return PlanConsequence.compare(from: proposal.sport, fromEffort: proposal.targetEffort,
                                       to: trimmed, toEffort: nil, inputs: inputs)
    }

    var body: some View {
        NavigationStack {
            StatementScreen {
                StatementHeader(title: String(localized: "Swap session"),
                                subtitle: String(localized: "Instead of \(proposal.sport)"))
                StatementCard {
                    TextField("e.g. CrossFit", text: $sport).font(.kern(.body)).frame(minHeight: 44)
                        .accessibilityLabel("New activity")
                    StatementRule()
                    KernSegment(labels: PlanProposal.Intent.allCases.map { $0.label.localizedCatalogValue },
                                selection: Binding(get: { PlanProposal.Intent.allCases.firstIndex(of: intent) ?? 0 },
                                                   set: { intent = PlanProposal.Intent.allCases[$0] }),
                                fill: true)
                        .padding(.vertical, 8)
                        .accessibilityLabel("How hard")
                }
                if let comparison {
                    StatementCard {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "info.circle.fill").foregroundStyle(Statement.accent)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 3) {
                                KernEyebrow(text: String(localized: "What your history says"))
                                Text(comparison.sentence()).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                KernPlanToolbar(confirm: "Swap", canConfirm: !trimmed.isEmpty, onCancel: { dismiss() }) {
                    store.swap(proposal.id, toSport: trimmed, intent: intent)
                    dismiss()
                }
            }
            .onAppear { intent = proposal.intent }
        }
        .environment(\.colorScheme, .dark)
        .tint(Statement.accent)
    }
}

// MARK: - Time

/// `PlanTimeSheet` in Kern's parts: a time for the session, and which goals it supports.
struct KernPlanTimeSheet: View {
    let proposal: PlanProposal

    @ObservedObject private var store = CoachPlanStore.shared
    @ObservedObject private var goalStore = CoachGoalStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var time = Date()
    @State private var selectedGoalIds: Set<UUID> = []

    init(proposal: PlanProposal) { self.proposal = proposal }

    var body: some View {
        NavigationStack {
            StatementScreen {
                StatementHeader(title: String(localized: "Set a time"), subtitle: proposal.sport)
                StatementCard {
                    DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute)
                        .datePickerStyle(.wheel)
                        .labelsHidden()
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel("Session time")
                }
                if !goalStore.activeGoals.isEmpty {
                    StatementSectionLabel(text: String(localized: "Which goals does this support?"))
                    StatementCard {
                        Text("One activity can support several goals. Confirm the suggestions before saving.")
                            .font(.kern(.caption)).foregroundStyle(Statement.dim)
                            .fixedSize(horizontal: false, vertical: true).padding(.bottom, 4)
                        ForEach(goalStore.activeGoals) { goal in
                            StatementRule()
                            Button {
                                if selectedGoalIds.contains(goal.id) { selectedGoalIds.remove(goal.id) }
                                else { selectedGoalIds.insert(goal.id) }
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: selectedGoalIds.contains(goal.id) ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 18))
                                        .foregroundStyle(selectedGoalIds.contains(goal.id) ? Statement.accent : Statement.faint)
                                    Text(goal.title.isEmpty ? goal.kind.label.localizedCatalogValue : goal.title)
                                        .font(.kern(.body)).foregroundStyle(Statement.text)
                                    Spacer()
                                }
                                .frame(minHeight: 44).contentShape(Rectangle())
                            }
                            .buttonStyle(.kernPlain)
                        }
                    }
                }
                if proposal.time != nil || proposal.status == .proposed {
                    StatementCard {
                        if proposal.time != nil {
                            Button {
                                store.clearTime(proposal.id)
                                dismiss()
                            } label: {
                                Text("Remove time").font(.kern(.body)).foregroundStyle(Statement.heart)
                                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                            }
                            .buttonStyle(.kernPlain)
                        }
                        if proposal.time != nil && proposal.status == .proposed { StatementRule() }
                        // The escape hatch: accepting still commits, only the time is left open.
                        if proposal.status == .proposed {
                            Button {
                                StrandHaptic.commit.play()
                                applyGoalLink()
                                store.accept(proposal.id)
                                dismiss()
                            } label: {
                                Text("Accept without a time").font(.kern(.body)).foregroundStyle(Statement.text)
                                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                            }
                            .buttonStyle(.kernPlain)
                        }
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                KernPlanToolbar(confirm: "Set", canConfirm: true, onCancel: { dismiss() }) {
                    // Keep the session's own day. A time alone would silently move it to today.
                    let cal = Calendar.current
                    let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd"
                    let base = df.date(from: proposal.day) ?? Date()
                    let hm = cal.dateComponents([.hour, .minute], from: time)
                    let combined = cal.date(bySettingHour: hm.hour ?? 0, minute: hm.minute ?? 0, second: 0, of: base)
                    StrandHaptic.commit.play()
                    applyGoalLink()
                    if proposal.status == .proposed {
                        store.accept(proposal.id, at: combined)
                    } else {
                        store.setTime(proposal.id, at: combined)
                    }
                    dismiss()
                }
            }
            .onAppear {
                time = proposal.time ?? Date()
                if proposal.goalIds.isEmpty {
                    selectedGoalIds = Set(GoalAttributionSuggester.suggestedGoalIds(
                        for: proposal.sport, goals: goalStore.activeGoals))
                } else {
                    selectedGoalIds = Set(proposal.goalIds)
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .tint(Statement.accent)
    }

    private func applyGoalLink() {
        let ordered = goalStore.activeGoals.map(\.id).filter { selectedGoalIds.contains($0) }
        store.linkGoals(ordered, to: proposal.id)
    }
}

// MARK: - Move day

/// `PlanRescheduleSheet` in Kern's parts: the session on another day, keeping its time of day.
struct KernPlanRescheduleSheet: View {
    let proposal: PlanProposal

    @ObservedObject private var store = CoachPlanStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var day = Date()

    init(proposal: PlanProposal) { self.proposal = proposal }

    var body: some View {
        NavigationStack {
            StatementScreen {
                StatementHeader(title: String(localized: "Move to another day"), subtitle: proposal.sport)
                StatementCard {
                    DatePicker("New day", selection: $day, in: Date()..., displayedComponents: .date)
                        .datePickerStyle(.graphical)
                        .labelsHidden()
                        .tint(Statement.accent)
                        .accessibilityLabel("New day")
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                KernPlanToolbar(confirm: "Move", canConfirm: true, onCancel: { dismiss() }) {
                    let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd"
                    let newDay = df.string(from: day)
                    var newTime: Date?
                    if let t = proposal.time {
                        let cal = Calendar.current
                        let hm = cal.dateComponents([.hour, .minute], from: t)
                        newTime = cal.date(bySettingHour: hm.hour ?? 0, minute: hm.minute ?? 0, second: 0, of: day)
                    }
                    store.reschedule(proposal.id, toDay: newDay, at: newTime)
                    dismiss()
                }
            }
            .onAppear {
                let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd"
                day = df.date(from: proposal.day) ?? Date()
            }
        }
        .environment(\.colorScheme, .dark)
        .tint(Statement.accent)
    }
}

// MARK: - Hevy routine

/// `HevyRoutineReviewView` in Kern's parts: the drafted routine beside what it would replace, and the one button
/// that sends it. Nothing is sent by any other path.
struct KernHevyRoutineReviewView: View {
    let proposalId: UUID
    var onFinish: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var proposals = HevyRoutineProposalStore.shared

    @State private var sending = false
    @State private var errorMessage: String?
    @State private var sentTitle: String?

    init(proposalId: UUID, onFinish: @escaping () -> Void = {}) {
        self.proposalId = proposalId
        self.onFinish = onFinish
    }

    private var proposal: HevyRoutineProposal? { proposals.proposal(id: proposalId) }

    var body: some View {
        NavigationStack {
            StatementScreen {
                if let proposal {
                    StatementHeader(title: proposal.title,
                                    subtitle: proposal.operation == .update
                                        ? String(localized: "Change to a routine") : String(localized: "New routine"))
                    header(proposal)
                    if !proposal.warnings.isEmpty { warnings(proposal) }
                    if proposal.operation == .update, let previous = proposal.previousExercises {
                        replacementNotice(previous: previous, next: proposal.exercises)
                    }
                    StatementSectionLabel(text: String(localized: "The routine"))
                    ForEach(proposal.exercises) { exercise in exerciseCard(exercise) }
                    if let errorMessage { errorBanner(errorMessage) }
                    actions(proposal)
                } else {
                    StatementHeader(title: String(localized: "Routine draft"), subtitle: "")
                    StatementCard {
                        Text("This draft has already been decided.").font(.kern(.headline)).foregroundStyle(Statement.text)
                        Text("Ask the coach for a new one if you still want it.")
                            .font(.kern(.subheadline)).foregroundStyle(Statement.dim).padding(.top, 4)
                    }
                }
            }
            .navigationTitle(Text("Routine draft"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { Text(verbatim: "") }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Later") { dismiss(); onFinish() }.foregroundStyle(Statement.accent)
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .tint(Statement.accent)
    }

    private func header(_ proposal: HevyRoutineProposal) -> some View {
        StatementCard {
            KernEyebrow(text: "Hevy")
            Text("\(proposal.exercises.count) exercises · \(proposal.totalWorkingSets) working sets")
                .font(.kern(.subheadline)).foregroundStyle(Statement.text).padding(.top, 6)
            if !proposal.rationale.isEmpty {
                StatementRule().padding(.vertical, 8)
                Text(proposal.rationale).font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Nothing has been sent to Hevy. Your account is unchanged until you send this.")
                .font(.kern(.caption)).foregroundStyle(Statement.faint)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 8)
        }
    }

    private func warnings(_ proposal: HevyRoutineProposal) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            StatementSectionLabel(text: String(localized: "Worth a look"))
            StatementCard {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(proposal.warnings, id: \.self) { warning in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 12))
                                .foregroundStyle(KernSoft.amber).accessibilityHidden(true)
                            Text(warning).font(.kern(.subheadline)).foregroundStyle(Statement.text)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Text("These come from Kern's own check against your recent training, not from the coach. You can send it anyway.")
                        .font(.kern(.caption)).foregroundStyle(Statement.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: KernRadius.card, style: .continuous)
                    .strokeBorder(KernSoft.amber.opacity(0.4), lineWidth: 1)
            }
        }
    }

    private func replacementNotice(previous: [HevyRoutineDraftExercise], next: [HevyRoutineDraftExercise]) -> some View {
        let keptIds = Set(next.map(\.templateId))
        let dropped = previous.filter { !keptIds.contains($0.templateId) }
        let addedIds = Set(previous.map(\.templateId))
        let added = next.filter { !addedIds.contains($0.templateId) }

        return VStack(alignment: .leading, spacing: 14) {
            StatementSectionLabel(text: String(localized: "What changes"))
            StatementCard {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Sending this replaces the whole routine in Hevy. The exercises below are the routine afterwards.")
                        .font(.kern(.subheadline)).foregroundStyle(Statement.text)
                        .fixedSize(horizontal: false, vertical: true)
                    if !dropped.isEmpty {
                        changeList(String(localized: "Removed"), dropped.map(\.title), tint: KernSoft.amber, symbol: "minus.circle.fill")
                    }
                    if !added.isEmpty {
                        changeList(String(localized: "Added"), added.map(\.title), tint: Statement.good, symbol: "plus.circle.fill")
                    }
                    if dropped.isEmpty && added.isEmpty {
                        Text("Same exercises, only the sets change.").font(.kern(.caption)).foregroundStyle(Statement.dim)
                    }
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: KernRadius.card, style: .continuous)
                    .strokeBorder((dropped.isEmpty ? Statement.good : KernSoft.amber).opacity(0.4), lineWidth: 1)
            }
        }
    }

    private func changeList(_ title: String, _ names: [String], tint: Color, symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            KernEyebrow(text: title)
            ForEach(names, id: \.self) { name in
                HStack(spacing: 6) {
                    Image(systemName: symbol).font(.system(size: 11)).foregroundStyle(tint).accessibilityHidden(true)
                    Text(name).font(.kern(.subheadline)).foregroundStyle(Statement.text)
                }
            }
        }
    }

    private func exerciseCard(_ exercise: HevyRoutineDraftExercise) -> some View {
        StatementCard {
            HStack {
                Text(exercise.title).font(.kern(.headline)).foregroundStyle(Statement.text)
                Spacer(minLength: 8)
                if let superset = exercise.supersetId {
                    Text("Superset \(superset + 1)").font(.kern(.caption)).foregroundStyle(Statement.dim)
                }
            }
            .padding(.bottom, 4)
            // Every set on its own line, unrounded, so one wrong set can be seen.
            ForEach(Array(exercise.sets.enumerated()), id: \.offset) { index, set in
                HStack(spacing: 8) {
                    Text("\(index + 1)").font(.kern(.caption)).monospacedDigit().foregroundStyle(Statement.faint)
                        .frame(width: 16, alignment: .trailing)
                    Text(set.summary).font(.kern(.subheadline)).foregroundStyle(Statement.text)
                }
                .padding(.vertical, 2)
            }
            if let rest = exercise.restSeconds, rest > 0 {
                Text("Rest \(rest)s").font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 4)
            }
            if let notes = exercise.notes, !notes.isEmpty {
                Text(notes).font(.kern(.caption)).foregroundStyle(Statement.dim)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 2)
            }
        }
    }

    private func actions(_ proposal: HevyRoutineProposal) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let sentTitle {
                Text("Sent “\(sentTitle)” to Hevy.").font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.good)
                    .padding(.horizontal, 4)
            } else {
                HStack(spacing: 10) {
                    Button {
                        Task { await send(proposal) }
                    } label: {
                        Label(sending ? "Sending…" : "Send to Hevy", systemImage: "arrow.up.circle")
                    }
                    .buttonStyle(KernButtonStyle())
                    .disabled(sending)
                    Button {
                        proposals.decide(proposal.id, as: .declined)
                        dismiss()
                        onFinish()
                    } label: {
                        Text("Discard")
                    }
                    .buttonStyle(KernButtonStyle(kind: .secondary, tint: Statement.heart))
                    .disabled(sending)
                }
                if sending { ProgressView().controlSize(.small).tint(Statement.accent).frame(maxWidth: .infinity) }
                Text("The coach can't send this by itself, only this button does.")
                    .font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.horizontal, 4)
            }
        }
        .padding(.top, 4)
    }

    private func errorBanner(_ text: String) -> some View {
        StatementCard {
            Text(text).font(.kern(.subheadline)).foregroundStyle(KernSoft.amber)
                .fixedSize(horizontal: false, vertical: true)
        }
        .overlay {
            RoundedRectangle(cornerRadius: KernRadius.card, style: .continuous)
                .strokeBorder(KernSoft.amber.opacity(0.4), lineWidth: 1)
        }
    }

    private func send(_ proposal: HevyRoutineProposal) async {
        sending = true
        errorMessage = nil
        defer { sending = false }
        do {
            _ = try await HevyRoutineWriter.send(proposal, using: HevyAPIClient())
            proposals.decide(proposal.id, as: .sent)
            sentTitle = proposal.title
        } catch {
            let text = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            proposals.decide(proposal.id, as: .failed, error: text)
            errorMessage = text
        }
    }
}

// MARK: - Hevy workout

/// `HevyWorkoutReviewView` in Kern's parts: a finished workout (or its correction) before it goes to Hevy.
struct KernHevyWorkoutReviewView: View {
    let proposalId: UUID
    let onDone: () -> Void
    @EnvironmentObject private var repo: Repository
    @ObservedObject private var proposals = HevyWorkoutProposalStore.shared
    @State private var sending = false
    @AppStorage(TrainingPreferences.weightUnitKey) private var weightUnitRaw = TrainingWeightUnit.kilograms.rawValue

    init(proposalId: UUID, onDone: @escaping () -> Void) {
        self.proposalId = proposalId
        self.onDone = onDone
    }

    private var trainingWeightUnit: TrainingWeightUnit { TrainingWeightUnit(rawValue: weightUnitRaw) ?? .kilograms }

    var body: some View {
        NavigationStack {
            StatementScreen {
                if let proposal = proposals.proposal(id: proposalId) {
                    StatementHeader(title: proposal.operation == .update
                                        ? String(localized: "Workout correction") : String(localized: "Completed workout"),
                                    subtitle: String(localized: "Review before sending"))
                    if let previous = proposal.previousWorkout {
                        workoutCard(previous, title: String(localized: "Before"))
                    }
                    workoutCard(proposal.workout, title: proposal.operation == .update
                                ? String(localized: "After") : String(localized: "Workout"))
                    if proposal.operation == .create {
                        Text("The documented Hevy API does not provide workout deletion. Check this new workout carefully before sending.")
                            .font(.kern(.caption)).foregroundStyle(KernSoft.amber)
                            .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
                    }
                    if let error = proposal.lastError {
                        Text(error).font(.kern(.caption)).foregroundStyle(Statement.heart).padding(.horizontal, 4)
                    }
                    HStack(spacing: 10) {
                        Button { proposals.decide(proposal.id, as: .declined); onDone() } label: { Text("Decline") }
                            .buttonStyle(KernButtonStyle(kind: .secondary))
                        Button { Task { await send(proposal) } } label: { Text(sending ? "Sending…" : "Send to Hevy") }
                            .buttonStyle(KernButtonStyle())
                            .disabled(sending)
                    }
                    .padding(.top, 4)
                } else {
                    StatementHeader(title: String(localized: "Hevy workout"), subtitle: "")
                    StatementCard {
                        Text("No workout draft waiting").font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                    }
                }
            }
            .navigationTitle(Text("Hevy workout"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { Text(verbatim: "") }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", action: onDone).foregroundStyle(Statement.accent)
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .tint(Statement.accent)
    }

    private func workoutCard(_ workout: HevyWorkout, title: String) -> some View {
        StatementCard {
            KernEyebrow(text: title)
            Text(workout.title).font(.kern(.headline)).foregroundStyle(Statement.text).padding(.top, 6)
            Text(Date(timeIntervalSince1970: TimeInterval(workout.startTs)).formatted(date: .abbreviated, time: .shortened))
                .font(.kern(.caption)).foregroundStyle(Statement.dim)
            ForEach(workout.exercises, id: \.index) { exercise in
                StatementRule().padding(.vertical, 6)
                Text(exercise.title).font(.kern(.subheadline, .medium)).foregroundStyle(Statement.text)
                Text(exercise.sets.map(setText).joined(separator: " · "))
                    .font(.kern(.caption)).foregroundStyle(Statement.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            let volume = workout.exercises.flatMap(\.workingSets).compactMap(\.volumeLoadKg).reduce(0, +)
            StatementRule().padding(.vertical, 6)
            KernRow(label: String(localized: "Volume"),
                    value: TrainingPreferences.formattedWeight(volume, unit: trainingWeightUnit))
        }
    }

    private func setText(_ set: HevySet) -> String {
        var text = "\(set.weightKg.map { TrainingPreferences.formattedWeight($0, unit: trainingWeightUnit) } ?? "bodyweight") × \(set.reps.map(String.init) ?? "—")"
        if let rpe = set.rpe { text += " @ RPE \(String(format: "%.1f", rpe))" }
        return text
    }

    private func send(_ proposal: HevyWorkoutProposal) async {
        sending = true
        defer { sending = false }
        do {
            let saved = try await HevyWorkoutWriter.send(proposal, using: HevyAPIClient())
            if let store = await repo.storeHandle() { try await store.upsertHevyWorkouts([saved]) }
            proposals.decide(proposal.id, as: .sent)
            await repo.refresh()
            onDone()
        } catch {
            proposals.decide(proposal.id, as: .failed, error: error.localizedDescription)
        }
    }
}
