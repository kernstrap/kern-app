import SwiftUI
import StrandDesign

// LOCAL PATCH 218 (not upstream): the long-term goal's editors in Kern's own parts. They replace, on iOS, the
// original app's `CoachGoalEditorView` (the one-page goal editor, Strand/Screens/CoachGoalView.swift),
// `CoachGoalOnboardingFlow` (the guided set-up, also the "Own goal" route), `MilestoneEditorSheet` (one waypoint
// on a goal's route) and `GoalWorkoutAttributionSheet` (which goals an activity supports, GoalActionsView.swift).
// Same stores, same gates (`canAdd`, `hasRoom`, `GoalSafetyGate`, `GoalVolumeGate`, `CoachGoalRange`), same
// commits, alerts and confirmations as the originals; only the page is Kern's. The originals stay for macOS.

// MARK: - Shared parts

/// A field's small label over a text field on a raised pane.
private struct KernGEditField: View {
    let label: String
    let placeholder: String
    @Binding var text: String
    var numeric = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label.localizedCatalogValue).font(.kern(.footnote)).foregroundStyle(Statement.dim)
            TextField(placeholder.localizedCatalogValue, text: $text)
                .textFieldStyle(.plain)
                .font(.kern(.body))
                .foregroundStyle(Statement.text)
                .disableAutocorrection(true)
                .keyboardType(numeric ? .decimalPad : .default)
                .padding(.horizontal, 12).frame(minHeight: 44)
                .background(Statement.raised, in: RoundedRectangle(cornerRadius: KernRadius.small, style: .continuous))
                .accessibilityLabel(label.localizedCatalogValue)
        }
    }
}

/// A goal type as a tappable tile: icon, name, one line about it (the original `GoalKindTile`).
private struct KernGEditKindTile: View {
    let kind: CoachGoal.Kind
    let selected: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: kind.icon).font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(selected ? Statement.accent : Statement.dim)
                    .accessibilityHidden(true)
                Text(kind.label.localizedCatalogValue).font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.text)
                Text(kind.blurb.localizedCatalogValue).font(.kern(.caption)).foregroundStyle(Statement.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
            .padding(12)
            .background(selected ? Statement.accent.opacity(0.14) : Statement.raised,
                        in: RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous)
                .strokeBorder(selected ? Statement.accent : Color.clear, lineWidth: 1.5))
            .contentShape(RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous))
        }
        .buttonStyle(.kernPlain)
        .accessibilityLabel(Text(kind.label.localizedCatalogValue))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// A motivation as a tappable chip (the original `GoalMotivationChip`).
private struct KernGEditMotivationChip: View {
    let tag: CoachGoal.MotivationTag
    let selected: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 6) {
                Image(systemName: tag.icon).font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(selected ? Statement.accent : Statement.dim)
                    .accessibilityHidden(true)
                Text(tag.label.localizedCatalogValue).font(.kern(.footnote)).foregroundStyle(Statement.text)
                    .lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10).frame(minHeight: 40)
            .background(selected ? Statement.accent.opacity(0.14) : Statement.raised,
                        in: RoundedRectangle(cornerRadius: KernRadius.small, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: KernRadius.small, style: .continuous)
                .strokeBorder(selected ? Statement.accent : Color.clear, lineWidth: 1.5))
            .contentShape(RoundedRectangle(cornerRadius: KernRadius.small, style: .continuous))
        }
        .buttonStyle(.kernPlain)
        .accessibilityLabel(Text(tag.label.localizedCatalogValue))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// An icon and a short explanation, for the pace, volume and same-range notes.
private struct KernGEditNote: View {
    let symbol: String
    let color: Color
    let title: String
    let text: String

    var body: some View {
        StatementCard {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(color)
                    .padding(.top, 2).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.text)
                    Text(text).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

private let kernGEditColumns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

private func kernGEditPlaceholder(_ kind: CoachGoal.Kind) -> String {
    switch kind {
    case .run:         return "e.g. Run 5k without stopping"
    case .consistency: return "e.g. Train three times a week"
    case .sleep:       return "e.g. Sleep 7.5 hours a night"
    case .strength:    return "e.g. Get back to full-body strength work"
    case .hardSets:    return "e.g. 18 hard sets a week for legs"
    case .weight:      return "e.g. Get to 78 kg"
    case .stress:      return "e.g. Fewer high-stress days each week"
    case .recovery:    return "e.g. Wake up feeling more recovered"
    case .custom, .endurance, .fitness, .body, .activity, .habit:
        return "e.g. Feel good on the hills again"
    }
}

/// The note under the type picker for a weight goal or one Kern can't measure; nil otherwise.
private func kernGEditKindNote(_ kind: CoachGoal.Kind) -> String? {
    if kind == .weight {
        return String(localized: "I'll track your weight and plan your training around it, but I have no nutrition data, and that's where most of weight change is decided. I won't pretend otherwise.")
    }
    if !kind.isQuantified {
        return String(localized: "I can hold this goal and shape your training around it, but I can't measure it from your strap, so I won't invent progress numbers for it.")
    }
    return nil
}

private let kernGEditTargetDateNote = String(localized: "Without one there's no route, no pace and no arrival date.")

// MARK: - The one-page goal editor

/// LOCAL PATCH 218: `CoachGoalEditorView` in Kern's parts. Adds a long-term goal (nil id) or edits one in place;
/// the live pace and combined-volume notes, the same-range gate that blocks Save, the replace and limit gates and
/// the pace reason are the original's, in the same order.
struct KernCoachGoalEditorView: View {
    @ObservedObject private var store = CoachGoalStore.shared
    @Environment(\.dismiss) private var dismiss

    let isOnboarding: Bool
    var onClose: () -> Void = {}
    var editingGoalId: UUID? = nil

    @State private var kind: CoachGoal.Kind = .run
    @State private var title = ""
    @State private var baselineText = ""
    @State private var targetText = ""
    @State private var hasTargetDate = CoachGoal.Kind.run.isQuantified
    @State private var targetDate = Date().addingTimeInterval(60 * 24 * 3600)
    @State private var targetDateTouched = false
    @State private var motivation = ""
    @State private var motivationTags: Set<CoachGoal.MotivationTag> = []
    @State private var shareMotivation = false
    @State private var reason = ""
    @State private var showReasonPrompt = false
    @State private var replaceCandidateId: UUID?
    @State private var showReplaceConfirm = false
    @State private var showLimitReached = false

    /// Plain read, never `ProfileStore()` (it writes defaults inside a body pass; #goal-journey-freeze).
    private var bodyWeightKg: Double { ProfileStore.persistedWeightKg }

    private var draft: CoachGoal {
        CoachGoal(kind: kind,
                  title: title,
                  baseline: Double(baselineText.replacingOccurrences(of: ",", with: ".")),
                  target: Double(targetText.replacingOccurrences(of: ",", with: ".")),
                  targetDate: hasTargetDate ? targetDate : nil,
                  motivation: motivation,
                  motivationTags: CoachGoal.MotivationTag.allCases.filter { motivationTags.contains($0) },
                  shareMotivation: shareMotivation)
    }

    private var safety: GoalSafetyGate.Assessment { GoalSafetyGate.assess(goal: draft, bodyWeightKg: bodyWeightKg) }

    private var volume: GoalVolumeGate.Assessment {
        GoalVolumeGate.assess(draft: draft, against: store.activeGoals, excludingId: editingGoalId)
    }

    private var rangeIsUsable: Bool {
        CoachGoalRange.isUsable(kind: kind, baselineText: baselineText, targetText: targetText)
    }

    private var canSave: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && rangeIsUsable
    }

    private var pageTitle: String {
        isOnboarding ? String(localized: "Your goal")
            : (editingGoalId != nil ? String(localized: "Edit goal") : String(localized: "Add a goal"))
    }

    var body: some View {
        NavigationStack {
            StatementScreen {
                StatementHeader(title: pageTitle, subtitle: "")
                if isOnboarding { introCard }
                kindSection
                detailsCard
                if !rangeIsUsable {
                    KernGEditNote(symbol: "exclamationmark.triangle.fill", color: Statement.energy,
                                  title: String(localized: "Start and target are the same"),
                                  text: String(localized: "With the same number in both fields there's nothing to move toward: no progress, no route, no arrival date. Give the target a different value."))
                }
                if let warning = safety.warning {
                    KernGEditNote(symbol: safety.verdict == .veryAggressive ? "exclamationmark.triangle.fill" : "info.circle.fill",
                                  color: safety.verdict == .veryAggressive ? Statement.energy : Statement.accent,
                                  title: String(localized: "About that pace"), text: warning)
                }
                if let warning = volume.warning {
                    KernGEditNote(symbol: "calendar.badge.clock", color: Statement.accent,
                                  title: String(localized: "About your combined training load"), text: warning)
                }
                motivationSection
            }
            .kernPage(pageTitle)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(isOnboarding ? "Skip" : "Cancel") { onClose(); dismiss() }
                        .foregroundStyle(Statement.accent)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { attemptSave() }.fontWeight(.semibold)
                        .foregroundStyle(canSave ? Statement.accent : Statement.dim)
                        .disabled(!canSave)
                }
            }
            .alert("Why this pace?", isPresented: $showReasonPrompt) {
                TextField("e.g. deliberate cut phase", text: $reason)
                Button("Cancel", role: .cancel) {}
                Button("Save anyway") { save(acknowledging: true) }
            } message: {
                Text("This is faster than usually recommended. It's your call: tell me why and I'll note it, so I coach you through it instead of arguing with you every week.")
            }
            .confirmationDialog("Replace your existing goal?", isPresented: $showReplaceConfirm, titleVisibility: .visible) {
                Button("Replace it") { proceedPastLimitCheck() }
                if store.hasRoom(replacing: editingGoalId) {
                    Button("Keep both") { replaceCandidateId = nil; proceedPastLimitCheck() }
                }
                Button("Cancel", role: .cancel) { replaceCandidateId = nil }
            } message: {
                Text("You already have an active \(kind.label.localizedCatalogValue) goal. Replacing it closes that one out. Its story stays in your history.")
            }
            .alert("You're at the limit", isPresented: $showLimitReached) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("You already have \(CoachGoalStore.maxActiveGoals) active goals. Set one aside or close one out before adding another.")
            }
            .onAppear(perform: load)
        }
        .tint(Statement.accent)
    }

    private var introCard: some View {
        StatementCard {
            VStack(alignment: .leading, spacing: 6) {
                Text("What are you working towards?").font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.text)
                Text("With a target and a date I can tell you where you stand, not just how you slept. Entirely optional: everything else works without it.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var kindSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            StatementSectionLabel(text: String(localized: "Goal type"))
            LazyVGrid(columns: kernGEditColumns, spacing: 10) {
                ForEach(CoachGoal.Kind.templateFreeCases) { k in
                    KernGEditKindTile(kind: k, selected: kind == k) { kind = k }
                }
            }
            if let note = kernGEditKindNote(kind) { KernSettingsNote(text: note) }
        }
        // Follow the kind's default until the wearer chooses: a measurable goal gets a date, a held one not.
        .onChange(of: kind) { newKind in
            guard !targetDateTouched else { return }
            hasTargetDate = newKind.isQuantified
        }
    }

    private var detailsCard: some View {
        StatementCard {
            VStack(alignment: .leading, spacing: 12) {
                KernGEditField(label: "Goal", placeholder: kernGEditPlaceholder(kind), text: $title)
                if kind.isQuantified {
                    HStack(spacing: 10) {
                        KernGEditField(label: "From (\(kind.unit))", placeholder: "now", text: $baselineText, numeric: true)
                        KernGEditField(label: "To (\(kind.unit))", placeholder: "target", text: $targetText, numeric: true)
                    }
                }
                StatementRule()
                KernSettingsToggle(title: String(localized: "Target date"), detail: kernGEditTargetDateNote, isOn: $hasTargetDate)
                    .onChange(of: hasTargetDate) { _ in targetDateTouched = true }
                if hasTargetDate {
                    HStack {
                        Text("Date").font(.kern(.body))
                        Spacer(minLength: 8)
                        DatePicker("Target date", selection: $targetDate, in: Date()..., displayedComponents: .date)
                            .datePickerStyle(.compact).labelsHidden().tint(Statement.accent)
                            .accessibilityLabel("Target date")
                    }
                    .frame(minHeight: 44)
                }
            }
        }
    }

    private var motivationSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            StatementSectionLabel(text: String(localized: "What are you really after?"))
            StatementCard {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Pick what's driving this: the coach uses it to shape its advice, not just decorate the screen.")
                        .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        .fixedSize(horizontal: false, vertical: true)
                    LazyVGrid(columns: kernGEditColumns, spacing: 8) {
                        ForEach(CoachGoal.MotivationTag.allCases) { tag in
                            KernGEditMotivationChip(tag: tag, selected: motivationTags.contains(tag)) {
                                if motivationTags.contains(tag) { motivationTags.remove(tag) } else { motivationTags.insert(tag) }
                            }
                        }
                    }
                    StatementRule()
                    KernGEditField(label: "Anything more personal? (optional)",
                                   placeholder: "the reason you'll remember at 6am", text: $motivation)
                    KernSettingsToggle(title: String(localized: "Share this with the coach"),
                                       detail: shareMotivation
                                           ? String(localized: "Sent to your AI provider along with the rest of your context.")
                                           : String(localized: "Stays on this device. The coach won't see it."),
                                       isOn: $shareMotivation)
                        .disabled(motivation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    // MARK: Load / save (the original's)

    private func load() {
        guard let id = editingGoalId, let g = store.goal(id: id) else { return }
        kind = g.kind
        title = g.title
        baselineText = g.baseline.map { String(format: "%g", $0) } ?? ""
        targetText = g.target.map { String(format: "%g", $0) } ?? ""
        hasTargetDate = g.targetDate != nil
        targetDateTouched = true
        if let d = g.targetDate { targetDate = d }
        motivation = g.motivation
        motivationTags = Set(g.motivationTags)
        shareMotivation = g.shareMotivation
    }

    private func attemptSave() {
        if let limit = store.canAdd(kind: draft.kind, replacing: editingGoalId) {
            switch limit {
            case .kindAlreadyActive(let existingId):
                replaceCandidateId = existingId
                showReplaceConfirm = true
            case .tooManyActive:
                showLimitReached = true
            }
            return
        }
        proceedPastLimitCheck()
    }

    private func proceedPastLimitCheck() {
        let existingAck = editingGoalId.flatMap { store.goal(id: $0)?.acknowledgedRisk }
        if safety.requiresReason && existingAck == nil {
            showReasonPrompt = true
        } else {
            save(acknowledging: false)
        }
    }

    private func save(acknowledging: Bool) {
        let ack: CoachGoal.RiskAcknowledgement? = acknowledging
            ? CoachGoalRisk.acknowledgement(verdict: safety.verdict.rawValue, reason: reason)
            : nil
        let clearStale = !acknowledging && (safety.verdict == .ok || safety.verdict == .notApplicable)
        store.commit(draft, editingId: editingGoalId, replacing: replaceCandidateId,
                     acknowledgedRisk: ack, clearStaleAck: clearStale)
        onClose()
        dismiss()
    }
}

// MARK: - The guided set-up

/// LOCAL PATCH 218: `CoachGoalOnboardingFlow` in Kern's parts: welcome, type, details, why, confirm, one at a
/// time, held in the shared `GoalOnboardingDraft` so a re-created page resumes. Always adds a new goal through
/// `CoachGoalStore.commit`, behind the same replace, limit and pace-reason gates. `pushed` leaves out its own
/// navigation stack, as the original.
struct KernCoachGoalOnboardingFlow: View {
    @ObservedObject private var store = CoachGoalStore.shared
    @ObservedObject private var draft = GoalOnboardingDraft.shared
    @Environment(\.dismiss) private var dismiss

    var pushed = false
    var onClose: () -> Void = {}

    private typealias Step = GoalOnboardingDraft.Step

    @State private var showReasonPrompt = false
    @State private var replaceCandidateId: UUID?
    @State private var showReplaceConfirm = false
    @State private var showLimitReached = false

    private var kindAlreadyActive: Bool { store.activeGoal(for: draft.kind) != nil }
    private var bodyWeightKg: Double { ProfileStore.persistedWeightKg }
    private var safety: GoalSafetyGate.Assessment { GoalSafetyGate.assess(goal: draft.goal, bodyWeightKg: bodyWeightKg) }

    var body: some View {
        if pushed {
            flow
        } else {
            NavigationStack { flow }
        }
    }

    private var flow: some View {
        VStack(spacing: 0) {
            StatementScreen {
                progress
                StatementHeader(title: draft.step.title.localizedCatalogValue, subtitle: "")
                content
            }
            footer
        }
        .background(KernGround(strength: 0.7).ignoresSafeArea())
        .tint(Statement.accent)
        .kernPage(String(localized: "Your goal"))
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Skip") { close() }.foregroundStyle(Statement.accent)
            }
        }
        .alert("Why this pace?", isPresented: $showReasonPrompt) {
            TextField("e.g. deliberate cut phase", text: $draft.reason)
            Button("Cancel", role: .cancel) {}
            Button("Save anyway") { commit(acknowledging: true) }
        } message: {
            Text("This is faster than usually recommended. It's your call: tell me why and I'll note it, so I coach you through it instead of arguing with you every week.")
        }
        .confirmationDialog("Replace your existing goal?", isPresented: $showReplaceConfirm, titleVisibility: .visible) {
            Button("Replace it") { proceedPastLimitCheck() }
            if store.hasRoom() {
                Button("Keep both") { replaceCandidateId = nil; proceedPastLimitCheck() }
            }
            Button("Cancel", role: .cancel) { replaceCandidateId = nil }
        } message: {
            Text("You already have an active \(draft.kind.label.localizedCatalogValue) goal. Replacing it closes that one out. Its story stays in your history.")
        }
        .alert("You're at the limit", isPresented: $showLimitReached) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("You already have \(CoachGoalStore.maxActiveGoals) active goals. Set one aside or close one out before adding another.")
        }
    }

    /// Five short bars, the done ones in the accent.
    private var progress: some View {
        let current = draft.step.rawValue
        let total = Step.allCases.count
        return HStack(spacing: 6) {
            ForEach(0..<total, id: \.self) { i in
                Capsule().fill(i <= current ? Statement.accent : Statement.raised).frame(height: 4)
            }
        }
        .padding(.horizontal, 4)
        .accessibilityElement()
        .accessibilityLabel("Step \(current + 1) of \(total)")
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if draft.step != .welcome {
                Button { withAnimation(StrandMotion.fade) { _ = draft.back() } } label: { Text("Back") }
                    .buttonStyle(KernButtonStyle(kind: .secondary))
            }
            if draft.step == .confirm {
                Button { attemptCommit() } label: { Label("Set my goal", systemImage: "checkmark") }
                    .buttonStyle(KernButtonStyle())
            } else {
                Button { withAnimation(StrandMotion.fade) { _ = draft.advance() } } label: {
                    Label(draft.step == .welcome ? LocalizedStringKey("Get started") : LocalizedStringKey("Next"), systemImage: "arrow.right")
                }
                .buttonStyle(KernButtonStyle())
                .disabled(!draft.canAdvance)
            }
        }
        .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 12)
        .background(Statement.ground.opacity(0.92).ignoresSafeArea(edges: .bottom))
    }

    @ViewBuilder
    private var content: some View {
        switch draft.step {
        case .welcome: welcomeStep
        case .type:    typeStep
        case .details: detailsStep
        case .why:     whyStep
        case .confirm: confirmStep
        }
    }

    private var welcomeStep: some View {
        StatementCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("A few quick questions and your coach knows what you're working towards, so it can tell you where you stand, not just how you slept.")
                    .font(.kern(.body)).foregroundStyle(Statement.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Entirely optional. Everything else works without a goal, and you can change or drop it any time.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var typeStep: some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: kernGEditColumns, spacing: 10) {
                ForEach(CoachGoal.Kind.templateFreeCases) { k in
                    KernGEditKindTile(kind: k, selected: draft.kind == k) { draft.kindChanged(to: k) }
                }
            }
            if kindAlreadyActive {
                KernSettingsNote(text: String(localized: "You already have an active \(draft.kind.label.localizedCatalogValue) goal. Continuing will offer to replace it."))
            } else if let note = kernGEditKindNote(draft.kind) {
                KernSettingsNote(text: note)
            }
        }
    }

    private var detailsStep: some View {
        StatementCard {
            VStack(alignment: .leading, spacing: 12) {
                KernGEditField(label: "Goal", placeholder: kernGEditPlaceholder(draft.kind), text: $draft.title)
                if draft.trimmedTitle.isEmpty {
                    Text("Give it a name to continue.").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                }
                if draft.kind.isQuantified {
                    HStack(spacing: 10) {
                        KernGEditField(label: "From (\(draft.kind.unit))", placeholder: "now", text: $draft.baselineText, numeric: true)
                        KernGEditField(label: "To (\(draft.kind.unit))", placeholder: "target", text: $draft.targetText, numeric: true)
                    }
                    if !draft.rangeIsUsable {
                        Text("Start and target are the same number. There'd be nothing to move toward, so no progress, no route and no arrival date.")
                            .font(.kern(.footnote)).foregroundStyle(Statement.energy)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                StatementRule()
                KernSettingsToggle(title: String(localized: "Target date"), detail: kernGEditTargetDateNote, isOn: $draft.hasTargetDate)
                    .onChange(of: draft.hasTargetDate) { _ in draft.targetDateTouched = true }
                if draft.hasTargetDate {
                    HStack {
                        Text("Date").font(.kern(.body))
                        Spacer(minLength: 8)
                        DatePicker("Target date", selection: $draft.targetDate, in: Date()..., displayedComponents: .date)
                            .datePickerStyle(.compact).labelsHidden().tint(Statement.accent)
                            .accessibilityLabel("Target date")
                    }
                    .frame(minHeight: 44)
                }
            }
        }
    }

    private var whyStep: some View {
        StatementCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Pick what's driving this: the coach uses it to shape its advice, not just decorate the screen.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                    .fixedSize(horizontal: false, vertical: true)
                LazyVGrid(columns: kernGEditColumns, spacing: 8) {
                    ForEach(CoachGoal.MotivationTag.allCases) { tag in
                        KernGEditMotivationChip(tag: tag, selected: draft.motivationTags.contains(tag)) {
                            draft.toggleMotivationTag(tag)
                        }
                    }
                }
                StatementRule()
                KernGEditField(label: "Anything more personal? (optional)",
                               placeholder: "the reason you'll remember at 6am", text: $draft.motivation)
                KernSettingsToggle(title: String(localized: "Share this with the coach"),
                                   detail: draft.shareMotivation
                                       ? String(localized: "Sent to your AI provider along with the rest of your context.")
                                       : String(localized: "Stays on this device. The coach won't see it."),
                                   isOn: $draft.shareMotivation)
                    .disabled(draft.motivation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    @ViewBuilder
    private var confirmStep: some View {
        StatementCard {
            HStack(spacing: 12) {
                Image(systemName: draft.kind.icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(Statement.accent)
                    .frame(width: 34, height: 34)
                    .background(Statement.accent.opacity(0.18), in: RoundedRectangle(cornerRadius: KernRadius.small, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(draft.trimmedTitle.isEmpty ? String(localized: "Your goal") : draft.trimmedTitle)
                        .font(.kern(.body, .semibold)).foregroundStyle(Statement.text)
                    Text(confirmSummary).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        if let warning = safety.warning {
            KernGEditNote(symbol: safety.verdict == .veryAggressive ? "exclamationmark.triangle.fill" : "info.circle.fill",
                          color: safety.verdict == .veryAggressive ? Statement.energy : Statement.accent,
                          title: String(localized: "About that pace"), text: warning)
        }
    }

    private var confirmSummary: String {
        var parts: [String] = [String(localized: "\(draft.kind.label.localizedCatalogValue) goal")]
        if draft.kind.isQuantified, let target = Double(draft.targetText.replacingOccurrences(of: ",", with: ".")) {
            parts.append(String(format: "target %g %@", target, draft.kind.unit))
        }
        if draft.hasTargetDate {
            parts.append(String(localized: "by \(draft.targetDate.formatted(date: .abbreviated, time: .omitted))"))
        }
        return parts.joined(separator: " · ")
    }

    // MARK: Commit (the original's)

    private func attemptCommit() {
        if let limit = store.canAdd(kind: draft.kind) {
            switch limit {
            case .kindAlreadyActive(let existingId):
                replaceCandidateId = existingId
                showReplaceConfirm = true
            case .tooManyActive:
                showLimitReached = true
            }
            return
        }
        proceedPastLimitCheck()
    }

    private func proceedPastLimitCheck() {
        if safety.requiresReason { showReasonPrompt = true } else { commit(acknowledging: false) }
    }

    private func commit(acknowledging: Bool) {
        let ack: CoachGoal.RiskAcknowledgement? = acknowledging
            ? CoachGoalRisk.acknowledgement(verdict: safety.verdict.rawValue, reason: draft.reason)
            : nil
        let clearStale = !acknowledging && (safety.verdict == .ok || safety.verdict == .notApplicable)
        store.commit(draft.goal, editingId: nil, replacing: replaceCandidateId,
                     acknowledgedRisk: ack, clearStaleAck: clearStale)
        close()
    }

    /// The single exit: the shared draft is cleared here and only here.
    private func close() {
        draft.reset()
        onClose()
        dismiss()
    }
}

// MARK: - One waypoint

/// LOCAL PATCH 218: `MilestoneEditorSheet` in Kern's parts: move a waypoint (value, expected date) or remove it.
/// A reached waypoint is shown as a record and cannot be changed, as in the original.
struct KernMilestoneEditorSheet: View {
    let edit: JourneyView.MilestoneEdit
    let unit: String
    var onChange: () -> Void

    @ObservedObject private var goalStore = CoachGoalStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var value: Double
    @State private var expectedDate: Date

    init(edit: JourneyView.MilestoneEdit, unit: String, onChange: @escaping () -> Void) {
        self.edit = edit
        self.unit = unit
        self.onChange = onChange
        _value = State(initialValue: edit.milestone.value)
        _expectedDate = State(initialValue: edit.milestone.expectedDate)
    }

    private var isReached: Bool { edit.milestone.achievedAt != nil }

    /// LOCAL PATCH 221: a waypoint sits between where the goal started and its target. Tap-through 7 Dec: a
    /// 1210 km waypoint on a 20 km goal saved without a word.
    private var range: ClosedRange<Double>? {
        guard let goal = goalStore.goals.first(where: { $0.id == edit.goalId }),
              let target = goal.target else { return nil }
        let start = goal.baseline ?? 0
        return min(start, target)...max(start, target)
    }
    private var valueFits: Bool { value.isFinite && (range?.contains(value) ?? true) }

    var body: some View {
        NavigationStack {
            StatementScreen {
                StatementHeader(title: String(localized: "Waypoint"), subtitle: "")
                if let reached = edit.milestone.achievedAt {
                    StatementCard {
                        Text("Reached on \(reached.formatted(.dateTime.day().month().year())). Waypoints you've already passed stay as they are. They're a record, not a plan.")
                            .font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.vertical, 4)
                    }
                } else {
                    StatementCard {
                        HStack {
                            Text("Value").font(.kern(.body))
                            Spacer(minLength: 8)
                            TextField("Value", value: $value, format: .number)
                                .font(.kern(.body)).monospacedDigit()
                                .multilineTextAlignment(.trailing)
                                .keyboardType(.decimalPad)
                                .frame(maxWidth: 120)
                            Text(unit).font(.kern(.body)).foregroundStyle(Statement.dim)
                        }
                        .frame(minHeight: 44)
                        StatementRule()
                        HStack {
                            Text("Expected").font(.kern(.body))
                            Spacer(minLength: 8)
                            DatePicker("Expected", selection: $expectedDate, displayedComponents: .date)
                                .datePickerStyle(.compact).labelsHidden().tint(Statement.accent)
                        }
                        .frame(minHeight: 44)
                    }
                    if !valueFits, let range {
                        KernSettingsNote(text: String(localized: "A waypoint has to sit between \(range.lowerBound.formatted()) and \(range.upperBound.formatted()) \(unit), on the way to your target."))
                    }
                    Button(role: .destructive) {
                        goalStore.removeMilestone(goalId: edit.goalId, milestoneId: edit.milestone.id)
                        onChange()
                        dismiss()
                    } label: {
                        Text("Remove this waypoint")
                    }
                    .buttonStyle(KernButtonStyle(kind: .secondary, tint: Statement.heart))
                    KernSettingsNote(text: String(localized: "Removing a waypoint doesn't change your goal or its date, only the route to it."))
                }
            }
            .kernPage(String(localized: "Waypoint"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.foregroundStyle(Statement.accent)
                }
                if !isReached {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            goalStore.updateMilestone(goalId: edit.goalId, milestoneId: edit.milestone.id,
                                                      value: value, expectedDate: expectedDate)
                            onChange()
                            dismiss()
                        }
                        .fontWeight(.semibold).foregroundStyle(valueFits ? Statement.accent : Statement.dim)
                        .disabled(!valueFits)
                    }
                }
            }
        }
        .tint(Statement.accent)
    }
}

// MARK: - Which goals an activity supports

/// LOCAL PATCH 218: `GoalWorkoutAttributionSheet` in Kern's parts: tick the goals an activity counts toward, or
/// say it supports none of them. Same `GoalContributionStore.confirm` / `dismiss` as the original.
struct KernGoalWorkoutAttributionSheet: View {
    let suggestion: GoalWorkoutAttributionSuggestion
    let onChange: () -> Void
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var goals = CoachGoalStore.shared
    @ObservedObject private var contributions = GoalContributionStore.shared
    @State private var selected: Set<UUID>

    init(suggestion: GoalWorkoutAttributionSuggestion, onChange: @escaping () -> Void) {
        self.suggestion = suggestion
        self.onChange = onChange
        _selected = State(initialValue: Set(suggestion.suggestedGoalIds))
    }

    private var eligibleGoals: [CoachGoal] {
        goals.goals.filter { $0.status == .active || selected.contains($0.id) }
    }

    var body: some View {
        NavigationStack {
            StatementScreen {
                StatementHeader(title: suggestion.workout.sport,
                                subtitle: Date(timeIntervalSince1970: Double(suggestion.workout.startTs))
                                    .formatted(date: .abbreviated, time: .shortened))
                StatementSectionLabel(text: String(localized: "Supports goals"))
                StatementCard {
                    if eligibleGoals.isEmpty {
                        Text("No active goals.").font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                            .padding(.vertical, 8)
                    }
                    ForEach(Array(eligibleGoals.enumerated()), id: \.element.id) { index, goal in
                        if index > 0 { StatementRule() }
                        let on = selected.contains(goal.id)
                        Button {
                            if on { selected.remove(goal.id) } else { selected.insert(goal.id) }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 18)).foregroundStyle(on ? Statement.accent : Statement.dim)
                                    .accessibilityHidden(true)
                                Text(goal.title.isEmpty ? goal.kind.label.localizedCatalogValue : goal.title)
                                    .font(.kern(.body)).foregroundStyle(Statement.text)
                                Spacer(minLength: 0)
                            }
                            .frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.kernPlain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                Button(role: .destructive) {
                    contributions.dismiss(suggestion.id); onChange(); dismiss()
                } label: {
                    Text("This activity supports none of these")
                }
                .buttonStyle(KernButtonStyle(kind: .secondary, tint: Statement.heart))
            }
            .kernPage(String(localized: "Link activity"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.foregroundStyle(Statement.accent)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let ordered = eligibleGoals.map(\.id).filter { selected.contains($0) }
                        contributions.confirm(suggestion.workout, goalIds: ordered)
                        onChange(); dismiss()
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(selected.isEmpty ? Statement.dim : Statement.accent)
                    .disabled(selected.isEmpty)
                }
            }
        }
        .tint(Statement.accent)
    }
}
