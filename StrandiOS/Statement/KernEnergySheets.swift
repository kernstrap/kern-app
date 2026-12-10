import SwiftUI
import StrandCore
import StrandAnalytics

// LOCAL PATCH 218 (not upstream): the Energy plan's three sheets in Kern's parts. Replaces, where the Kern
// Energy plan page (KernEnergyPlan.swift) opens them:
// - `EnergyOnboardingFlow` (Strand/Screens/EnergyOnboarding.swift) -> `KernEnergyOnboardingFlow`: the same five
//   steps (why, body, activity, goal, corridor), the same `model.activity` / `model.targetKgPerWeek` writes, and
//   Done marks `EnergyOnboarding.markSeen()`, calls `onFinished` and closes, as the original does. Close leaves
//   it unseen, as the original does.
// - `FormulaSwitchSheet` (Strand/Screens/EnergyPlanSheets.swift) -> `KernFormulaSwitchSheet`: the same size of
//   the step, the same "what this rests on" text, and Change runs the same
//   `EnergyPlanStore.switchFormula(to:effectiveFrom:)` then the caller's `onSwitched` (which re-prices history).
// - `IntakeEntrySheet` -> `KernIntakeEntrySheet`: the same day, calories and optional macros, "No intake this
//   day", the same `ManualNutritionEntry` handed to the same closure, the same errors. The system Form with
//   its disclosure group became Kern cards with a show/hide row for the macronutrients.

// MARK: - Onboarding

struct KernEnergyOnboardingFlow: View {
    @ObservedObject var model: EnergyPlanModel
    let profile: UserProfile
    let onFinished: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var step = 0

    private static let stepCount = 5

    private var hasBody: Bool {
        model.metrics.value("height", on: model.today) != nil || profile.heightCm > 0
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    kesProgress
                    switch step {
                    case 0: whyStep
                    case 1: bodyStep
                    case 2: activityStep
                    case 3: goalStep
                    default: corridorStep
                    }
                }
                .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 32)
                .frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(Statement.text)
            }
            .tint(Statement.accent)
            .background(KernGround(strength: 0.7).ignoresSafeArea())
            .navigationTitle("Energy")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { Text(verbatim: "") }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }.foregroundStyle(Statement.dim)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(step >= 4 ? String(localized: "Done") : String(localized: "Next")) {
                        if step >= 4 {
                            EnergyOnboarding.markSeen()
                            onFinished()
                            dismiss()
                        } else {
                            step += 1
                        }
                    }
                    .foregroundStyle(Statement.accent)
                }
            }
        }
        .preferredColorScheme(.dark)
        .presentationDragIndicator(.visible)
    }

    private var kesProgress: some View {
        HStack(spacing: 5) {
            ForEach(0..<Self.stepCount, id: \.self) { index in
                Capsule()
                    .fill(index <= step ? Statement.vitals : Statement.raised)
                    .frame(height: 4)
            }
        }
        .padding(.horizontal, 4)
        .accessibilityLabel(Text("Step \(step + 1) of \(Self.stepCount)"))
    }

    // LOCAL PATCH 184: "Kern takes three" (was "NOOP").
    private var whyStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            kesStepBody(title: String(localized: "Three routes to one number"),
                        body: String(localized: "How much you burn in a day cannot be measured directly outside a laboratory. Everything else is an estimate by another route.\n\nKern takes three. A published formula predicts what a body like yours costs. Your strap records what your days actually looked like. And your intake against your weight change says what you must have burned, whatever any device thought.\n\nThey will not agree. The distance between them is the useful part. It tells you how much confidence the plan deserves."))
            StatementCard {
                kesRouteRow(symbol: "function", title: String(localized: "Formula predicts"))
                StatementRule()
                kesRouteRow(symbol: "applewatch", title: String(localized: "Your strap recorded"))
                StatementRule()
                kesRouteRow(symbol: "scalemass", title: String(localized: "Intake and weight imply"))
            }
        }
    }

    private func kesRouteRow(symbol: String, title: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Statement.vitals)
                .frame(width: 32, height: 32)
                .background(Statement.vitals.opacity(0.18), in: Circle())
            Text(title).font(.kern(.body)).foregroundStyle(Statement.text)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }

    private var bodyStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            kesStepBody(title: String(localized: "What the formula needs"),
                        body: String(localized: "Height, weight, age and sex. These four are all a basal formula uses. It is a population regression, not a measurement of your metabolism, and it cannot see anything else about you.\n\nIf you also have a body-fat figure, a better formula becomes available: Katch-McArdle works from lean mass, so it can tell two people of the same height and weight apart. It is only better when that figure is good, which is why Kern offers it rather than switching for you."))
            if !hasBody {
                KernSettingsNote(text: String(localized: "Your height is not recorded yet. The Body page is where it goes, along with everything else that has a date."),
                                 color: Statement.energy)
            }
        }
    }

    private var activityStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            kesStepBody(title: String(localized: "How active is an ordinary day?"),
                        body: String(localized: "The formula multiplies your basal rate by an activity step. These steps are conventions (the ones the literature and every calorie calculator use) and nobody's real life has a multiplier of exactly 1.55.\n\nThis is the input that moves the formula's answer most. One step up or down is worth a few hundred kilocalories a day, which is more than most people's deficit. That sensitivity is exactly why the formula's answer is worth comparing against what your strap recorded rather than trusted alone."))
            StatementCard {
                ForEach(Array(ActivityLevel.allCases.enumerated()), id: \.element) { index, level in
                    if index > 0 { StatementRule() }
                    Button { model.activity = level } label: {
                        HStack(spacing: 12) {
                            Image(systemName: model.activity == level ? "largecircle.fill.circle" : "circle")
                                .font(.system(size: 18))
                                .foregroundStyle(model.activity == level ? Statement.accent : Statement.faint)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(kesActivityName(level)).font(.kern(.body)).foregroundStyle(Statement.text)
                                Text(kesActivityDetail(level)).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                            Text("×\(level.factor.formatted())")
                                .font(.kern(.subheadline)).monospacedDigit()
                                .foregroundStyle(Statement.dim)
                        }
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.kernPlain)
                    .accessibilityAddTraits(model.activity == level ? .isSelected : [])
                }
            }
        }
    }

    private func kesActivityDetail(_ level: ActivityLevel) -> String {
        switch level {
        case .sedentary: return String(localized: "Seated most of the day, little walking")
        case .light:     return String(localized: "Some walking, one or two sessions a week")
        case .moderate:  return String(localized: "On your feet a fair amount, three to five sessions")
        case .high:      return String(localized: "Physical work or training most days")
        case .veryHigh:  return String(localized: "Hard training twice a day, or heavy manual work")
        }
    }

    private func kesActivityName(_ level: ActivityLevel) -> String {
        switch level {
        case .sedentary: return String(localized: "Desk")
        case .light:     return String(localized: "Light")
        case .moderate:  return String(localized: "Moderate")
        case .high:      return String(localized: "High")
        case .veryHigh:  return String(localized: "Very high")
        }
    }

    private var goalStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            kesStepBody(title: String(localized: "What are you aiming for?"),
                        body: String(localized: "A target rate of change, not a calorie number. The calories follow from it.\n\nThe conversion uses 7 700 kcal per kilogram: the Wishnofsky convention from 1958. It is an approximation and it runs optimistic over months, because a body that has been in a deficit for a while burns a little less than it used to. Once you have logged enough intake and weigh-ins, Kern replaces it with your own observed figure."))
            StatementCard {
                Text(kesRateText).font(.kern(size: 28, .medium)).monospacedDigit()
                    .foregroundStyle(Statement.text)
                    .padding(.top, 4)
                Slider(value: $model.targetKgPerWeek, in: -1...0.5, step: 0.05)
                    .tint(Statement.accent)
                    .padding(.vertical, 6)
                HStack {
                    Text("−1,0 kg/week").font(.kern(.caption)).foregroundStyle(Statement.dim)
                    Spacer()
                    Text("+0,5 kg/week").font(.kern(.caption)).foregroundStyle(Statement.dim)
                }
            }
        }
    }

    private var corridorStep: some View {
        let corridor = model.corridor(profile: profile)
        return VStack(alignment: .leading, spacing: 14) {
            Text("Where that leaves you")
                .font(.kern(size: 28, .medium)).tracking(-0.5)
                .foregroundStyle(Statement.text)
                .padding(.horizontal, 4)
            StatementCard {
                kesRow(String(localized: "Formula predicts"), corridor.formulaKcal)
                StatementRule()
                kesRow(String(localized: "Your strap recorded"), corridor.measuredKcal)
                StatementRule()
                kesRow(String(localized: "Intake and weight imply"), corridor.balanceKcal)
            }
            if let spread = corridor.spreadKcal {
                KernSettingsNote(text: String(localized: "They span \(Int(spread.rounded())) kcal a day. Plan against the middle, and let the routes that are still missing fill in: the balance figure in particular needs a couple of weeks before it says anything."),
                                 color: Statement.text)
            } else {
                KernSettingsNote(text: String(localized: "Only one route can answer so far. The others fill in as your strap records days and you log what you eat, and the comparison is what this screen is for."),
                                 color: Statement.text)
            }
            KernSettingsNote(text: String(localized: "Nothing here is a measurement of your metabolism. Each number names where it came from, so you can tell which one to doubt when they disagree."))
        }
    }

    private func kesStepBody(title: String, body: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.kern(size: 28, .medium)).tracking(-0.5)
                .foregroundStyle(Statement.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(body).font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 4)
    }

    private func kesRow(_ label: String, _ value: Double?) -> some View {
        HStack {
            Text(label).font(.kern(.body)).foregroundStyle(Statement.dim)
            Spacer()
            Text(value.map { "\(Int($0.rounded())) kcal" } ?? String(localized: "not yet"))
                .font(.kern(size: 20, .semibold)).monospacedDigit()
                .foregroundStyle(value == nil ? Statement.faint : Statement.text)
        }
        .padding(.vertical, 8)
    }

    private var kesRateText: String {
        let rate = model.targetKgPerWeek
        if abs(rate) < 0.025 { return String(localized: "Hold weight") }
        let value = abs(rate).formatted(.number.precision(.fractionLength(2)))
        return rate < 0 ? String(localized: "Lose \(value) kg/week")
                        : String(localized: "Gain \(value) kg/week")
    }
}

// MARK: - Formula switch

struct KernFormulaSwitchSheet: View {
    @ObservedObject var model: EnergyPlanModel
    let target: BasalFormula
    let profile: UserProfile
    let onSwitched: () async -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    StatementHeader(title: String(localized: "Change formula"), subtitle: "")
                    if let delta = model.switchDelta(to: target, profile: profile) {
                        StatementCard(lifted: true) {
                            Text(delta >= 0
                                 ? String(localized: "Your basal rate rises by \(Int(delta.rounded())) kcal a day")
                                 : String(localized: "Your basal rate falls by \(Int(abs(delta).rounded())) kcal a day"))
                                .font(.kern(.headline, .semibold))
                                .foregroundStyle(Statement.text)
                                .fixedSize(horizontal: false, vertical: true)
                            Text("Applied to your whole history, past days included, so every day is compared on the same formula.")
                                .font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.top, 4)
                        }
                    }
                    if target.needsBodyFat {
                        StatementSectionLabel(text: String(localized: "What this rests on"))
                        StatementCard {
                            Text(kesRestsOnText)
                                .font(.kern(.subheadline)).foregroundStyle(Statement.text)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        KernSettingsNote(text: String(localized: "Katch–McArdle uses the body-fat reading in force on each day. Days before your first reading use Mifflin–St Jeor, so the curve steps where your first reading begins."))
                    }
                }
                .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 32)
                .frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(Statement.text)
            }
            .tint(Statement.accent)
            .background(KernGround(strength: 0.7).ignoresSafeArea())
            .navigationTitle("Change formula")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { Text(verbatim: "") }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.foregroundStyle(Statement.dim)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Change") {
                        EnergyPlanStore.switchFormula(to: target, effectiveFrom: model.today)
                        Task { await onSwitched(); dismiss() }
                    }
                    .foregroundStyle(Statement.accent)
                }
            }
        }
        .preferredColorScheme(.dark)
        .presentationDragIndicator(.visible)
    }

    /// The source of the body-fat figure, word for word as upstream's sheet states it.
    private var kesRestsOnText: String {
        guard let reading = model.bodyFatToday else {
            return String(localized: "This formula needs a body-fat reading, and there is none yet.")
        }
        switch reading.source {
        case "dexa":
            return String(localized: "A DEXA reading of \(reading.value.formatted(.number.precision(.fractionLength(1)))) %. That is the strongest input this formula can have.")
        case "caliper", "bia", "inbody":
            return String(localized: "A measured reading of \(reading.value.formatted(.number.precision(.fractionLength(1)))) %. Good enough to work from, though less certain than a scan.")
        case "navy":
            return String(localized: "A tape estimate of \(reading.value.formatted(.number.precision(.fractionLength(1)))) %, which carries about ±4 percentage points. On a number that uncertain, this formula is not reliably better than the one it replaces. It is a different kind of wrong, not a smaller one.")
        default:
            return String(localized: "A reading of \(reading.value.formatted(.number.precision(.fractionLength(1)))) %. How much this formula improves on the last one depends entirely on how that figure was obtained.")
        }
    }
}

// MARK: - Intake

struct KernIntakeEntrySheet: View {
    let onSave: (ManualNutritionEntry) async -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var day = Date()
    @State private var text = ""
    @State private var protein = ""
    @State private var carbs = ""
    @State private var fat = ""
    @State private var saving = false
    @State private var error: String?
    @State private var showMacros = false

    private func number(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return Double(trimmed.replacingOccurrences(of: ",", with: "."))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    StatementHeader(title: String(localized: "Intake"), subtitle: "")
                    StatementCard {
                        DatePicker("Day", selection: $day, in: ...Date(), displayedComponents: .date)
                            .font(.kern(.body)).padding(.vertical, 4)
                        StatementRule()
                        HStack {
                            Text("Calories in").font(.kern(.body))
                            Spacer()
                            TextField("kcal", text: $text)
                                .font(.kern(.body)).monospacedDigit()
                                .multilineTextAlignment(.trailing)
                                .frame(width: 100)
                                .keyboardType(.numberPad)
                        }
                        .frame(minHeight: 44)
                        StatementRule()
                        Button { withAnimation(.easeOut(duration: 0.2)) { showMacros.toggle() } } label: {
                            HStack {
                                Text("Macronutrients (optional)").font(.kern(.body)).foregroundStyle(Statement.text)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.kern(.footnote, .semibold)).foregroundStyle(Statement.dim)
                                    .rotationEffect(.degrees(showMacros ? 90 : 0))
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.kernPlain)
                        if showMacros {
                            StatementRule()
                            kesNutrientRow("Protein", text: $protein)
                            StatementRule()
                            kesNutrientRow("Carbohydrates", text: $carbs)
                            StatementRule()
                            kesNutrientRow("Fat", text: $fat)
                        }
                    }
                    Button("No intake this day") { save(calories: 0, confirmedZero: true) }
                        .buttonStyle(KernButtonStyle(kind: .secondary))
                        .disabled(saving)
                    if let error {
                        KernSettingsNote(text: error, color: Statement.heart)
                    }
                    KernSettingsNote(text: String(localized: "A fallback for a day Apple Health did not receive. Kern ships no food database and is not trying to be a diary: anything you log in a nutrition app that syncs to Health already counts here without being retyped."))
                }
                .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 32)
                .frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(Statement.text)
            }
            .tint(Statement.accent)
            .background(KernGround(strength: 0.7).ignoresSafeArea())
            .navigationTitle("Intake")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { Text(verbatim: "") }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.foregroundStyle(Statement.dim)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let kcal = number(text), kcal > 0 else { return }
                        save(calories: kcal, confirmedZero: false)
                    }
                    .foregroundStyle(Statement.accent)
                    .disabled((number(text) ?? 0) <= 0 || saving)
                }
            }
        }
        .preferredColorScheme(.dark)
        .presentationDragIndicator(.visible)
    }

    private func kesNutrientRow(_ label: LocalizedStringKey, text: Binding<String>) -> some View {
        HStack {
            Text(label).font(.kern(.body))
            Spacer()
            TextField("g", text: text)
                .font(.kern(.body)).monospacedDigit()
                .multilineTextAlignment(.trailing)
                .frame(width: 100)
                .keyboardType(.decimalPad)
        }
        .frame(minHeight: 44)
    }

    private func save(calories: Double, confirmedZero: Bool) {
        let values = [number(protein), number(carbs), number(fat)]
        guard values.allSatisfy({ $0.map { $0 >= 0 } ?? true }) else {
            error = String(localized: "Macronutrients cannot be negative.")
            return
        }
        saving = true
        error = nil
        let entry = ManualNutritionEntry(
            day: Repository.localDayKey(day), calories: calories,
            proteinG: confirmedZero ? nil : values[0],
            carbsG: confirmedZero ? nil : values[1],
            fatG: confirmedZero ? nil : values[2],
            isConfirmedNoIntake: confirmedZero)
        Task {
            if await onSave(entry) {
                dismiss()
            } else {
                saving = false
                error = String(localized: "Could not save the entry. Your input is still here. Try again.")
            }
        }
    }
}
