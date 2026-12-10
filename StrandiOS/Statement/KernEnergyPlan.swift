import SwiftUI
import StrandCore
import StrandAnalytics
import StrandDesign
import WhoopStore

// LOCAL PATCH 112 (not upstream): the Energy plan in Kern's look. The same EnergyPlanModel and the same
// calls as upstream's EnergyPlanView: the three-route corridor with its spread, today's intake (saved to
// the same manual source, removable), macros and the day's verdict with its projected range, the formula
// route (activity level, formula choice through KernFormulaSwitchSheet (LOCAL PATCH 218; was upstream's FormulaSwitchSheet), which re-prices history),
// the measured route (burn quality and composition, energy balance, digesting food, nutrition source,
// a day by hand), the weekly target and the explainers. Upstream's onboarding, sheets and texts are used
// as they are. It computes nothing of its own. LOCAL PATCH 218: the onboarding, formula and intake sheets are
// Kern's (KernEnergySheets.swift), with upstream's texts and calls.

struct KernEnergyPlanView: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    @EnvironmentObject private var health: HealthKitBridge

    @StateObject private var model = EnergyPlanModel()

    @State private var route: Route = .measured
    @State private var info: Info?
    @State private var switching: BasalFormula?
    @State private var enteringIntake = false
    @State private var intakeDraft = ""
    @State private var saveState: SaveState = .idle
    @State private var nutritionSources = NutritionSourcePreferences.availableHealthSources
    @State private var onboarding = false
    @FocusState private var intakeFocused: Bool

    private enum Route { case calculated, measured, balance }   // LOCAL PATCH 194: a part for each row
    private enum SaveState: Equatable { case idle, saving, saved, failed }
    private enum Info: String, Identifiable {
        case corridor, pal, quality, balance, formula
        var id: String { rawValue }
    }

    private var analyticsProfile: UserProfile { Repository.analyticsProfile(profile) }

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Energy plan", subtitle: "")   // LOCAL PATCH 184
            corridor
            today
            switch route {
            case .calculated: calculated
            case .measured: measured
            case .balance: balance
            }
            plan
            Button { onboarding = true } label: {
                Label("How this works", systemImage: "questionmark.circle")
                    .font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.accent).kernReach()
            }
            .buttonStyle(.kernPlain)
            .padding(.horizontal, 16)
        }
        .kernPage("Energy plan")   // LOCAL PATCH 184: one page title, in the page
        .task {
            await model.load(repo: repo, profile: analyticsProfile)
            nutritionSources = NutritionSourcePreferences.availableHealthSources
            if !EnergyOnboarding.hasSeen { onboarding = true }
        }
        .sheet(isPresented: $onboarding) {
            KernEnergyOnboardingFlow(model: model, profile: analyticsProfile) {   // LOCAL PATCH 218: Kern's sheet
                Task { await model.load(repo: repo, profile: analyticsProfile) }
            }
        }
        .sheet(item: $info) { infoSheet($0) }
        .sheet(item: $switching) { formula in
            KernFormulaSwitchSheet(model: model, target: formula, profile: analyticsProfile) {   // LOCAL PATCH 218: Kern's sheet
                // The whole history is computed with the new formula, as upstream does it.
                repo.scheduleEnergyRefresh(coveringStart: 0)
                await model.load(repo: repo, profile: analyticsProfile)
            }
        }
        .sheet(isPresented: $enteringIntake) {
            KernIntakeEntrySheet { entry in   // LOCAL PATCH 218: Kern's sheet
                let saved = await repo.recordManualNutrition(entry)
                if saved { await model.load(repo: repo, profile: analyticsProfile) }
                return saved
            }
        }
    }

    // MARK: Corridor

    private var corridor: some View {
        let c = model.corridor(profile: analyticsProfile)
        return VStack(alignment: .leading, spacing: 10) {
            heading("How much you burn a day", info: .corridor)
            StatementCard {
                VStack(alignment: .leading, spacing: 4) {
                    CorridorBar(entries: corridorEntries(c)).padding(.vertical, 8)
                    routeRow(String(localized: "Formula"), c.formulaKcal, String(localized: "from your height, weight and age"),
                             Statement.energy, .calculated)
                    StatementRule()
                    // LOCAL PATCH 194: "strap" on this page too (it said "band" four times and "Strap worn" once), and
                    // its whole figures carry the thousands mark like the three at its head ("2262" under "2.262").
                    routeRow(String(localized: "Your strap"), c.measuredKcal, qualityNote, Statement.accent, .measured)
                    StatementRule()
                    routeRow(String(localized: "Food and scale"), c.balanceKcal, balanceNote, Statement.sleep, .balance)
                }
            }
            // LOCAL PATCH 194: "The two" when one route has no figure yet (it said "The three" over a row reading
            // "—"), and the gap between the figures as printed: 2.472 and 2.262 stood over "209 kcal apart".
            Text(spreadText(c)
                 ?? String(localized: "Only one route has data so far. Give the others a couple of weeks."))
                .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 16)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func spreadText(_ c: EnergyCorridor) -> String? {
        let shown = [c.formulaKcal, c.measuredKcal, c.balanceKcal].compactMap { $0 }.map { Int($0.rounded()) }
        guard shown.count >= 2, let low = shown.min(), let high = shown.max() else { return nil }
        let gap = (high - low).formatted(.number.grouping(.automatic))
        return shown.count == 2
            ? String(localized: "The two land \(gap) kcal apart. Work with that range, not with one number.")
            : String(localized: "The three land \(gap) kcal apart. Work with that range, not with one number.")
    }

    private func corridorEntries(_ c: EnergyCorridor) -> [CorridorBar.Entry] {
        var entries: [CorridorBar.Entry] = []
        if let v = c.formulaKcal { entries.append(.init(id: "formula", value: v, color: Statement.energy)) }
        if let v = c.measuredKcal { entries.append(.init(id: "measured", value: v, color: Statement.accent)) }
        if let v = c.balanceKcal { entries.append(.init(id: "balance", value: v, color: Statement.sleep)) }
        return entries
    }

    private func routeRow(_ label: String, _ value: Double?, _ note: String?, _ tint: Color, _ target: Route) -> some View {
        Button { route = target } label: {
            HStack(spacing: 12) {
                Circle().fill(value == nil ? Statement.dim : tint).frame(width: 10, height: 10)
                VStack(alignment: .leading, spacing: 1) {
                    Text(label).font(.kern(.body)).foregroundStyle(Statement.text)
                    if let note { Text(note).font(.kern(.footnote)).foregroundStyle(Statement.dim) }
                }
                Spacer(minLength: 8)
                Text(value.map { kcal($0) } ?? "—").font(.kern(.title3, .semibold).monospacedDigit())
                    .foregroundStyle(value == nil ? Statement.dim : Statement.text)
                Image(systemName: route == target ? "chevron.down" : "chevron.right")
                    .font(.kern(.footnote, .semibold)).foregroundStyle(Statement.dim)
            }
            .frame(minHeight: 52).contentShape(Rectangle())
        }
        .buttonStyle(.kernPlain)
    }

    private var qualityNote: String {
        switch model.burn.quality {
        case .measured:
            return String(localized: "measured on \(model.burn.measuredDays) of \(model.burn.totalDays) days")
        case .mixed:
            return String(localized: "part measured, part modelled, \(model.burn.measuredDays) of \(model.burn.totalDays) days")
        case .mostlyModelled:
            return String(localized: "mostly modelled, only \(model.burn.measuredDays) of \(model.burn.totalDays) days measured")
        }
    }

    private var balanceNote: String? {
        guard let balance = model.balance else { return String(localized: "needs ~2 weeks of food logs and weigh-ins") }
        return String(localized: "\(balance.intakeDays) days logged out of \(balance.windowDays)")
    }

    // MARK: Today

    private var today: some View {
        VStack(alignment: .leading, spacing: 10) {
            heading("Where today lands")
            StatementCard {
                VStack(alignment: .leading, spacing: 8) {
                    intakeRow
                    macros
                    if let b = model.todayBalance {
                        StatementRule()
                        verdict(b)
                        valueRow(String(localized: "Burn, projected"), kcal(b.projectedBurnKcal))
                        if b.thermicKcal > 0 { valueRow(String(localized: "Digesting food"), kcal(b.thermicKcal)) }
                        if let target = model.targetDailyKcal { valueRow(String(localized: "Your target"), signed(target)) }
                        Text(balanceFootnote(b)).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if let burn = model.todayProjectedBurnKcal {
                        StatementRule()
                        valueRow(String(localized: "Projected burn"), kcal(burn))
                        Text("Add what you have eaten to see where today lands.").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                    } else {
                        Text("No burn forecast yet; the day is still too young to project from. Check back in a few hours.")
                            .font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, 10)
            }
        }
    }

    private var intakeRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("Eaten today").font(.kern(.body)).foregroundStyle(Statement.text)
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    TextField("0", text: $intakeDraft)
                        .multilineTextAlignment(.trailing).keyboardType(.numberPad)
                        .font(.kern(.body).monospacedDigit()).frame(width: 72)
                        .focused($intakeFocused)
                        .onSubmit { submitIntake() }
                    Text(verbatim: "kcal").font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize()
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Statement.raised, in: RoundedRectangle(cornerRadius: KernRadius.small, style: .continuous))   // LOCAL PATCH 184: shared size
                Button(saveState == .saving ? "Saving…" : "Save") { submitIntake() }
                    .font(.kern(.subheadline, .semibold)).tint(Statement.accent)
                    .disabled((Double(intakeDraft.trimmingCharacters(in: .whitespaces)) ?? 0) <= 0 || saveState == .saving)
            }
            if let source = nutritionSourceText {
                HStack(alignment: .firstTextBaseline) {
                    Text(source).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                    Spacer()
                    if model.todayNutrition?.caloriesSource == .manual {
                        Button("Remove manual entry") { removeManual() }
                            .font(.kern(.footnote)).tint(Statement.heart)
                            .disabled(saveState == .saving)
                    }
                }
            }
            if let mismatch = macroMismatch {
                Text(mismatch).font(.kern(.footnote)).foregroundStyle(Statement.dim)
            }
            switch saveState {
            case .saved: Text("Saved").font(.kern(.footnote, .semibold)).foregroundStyle(Statement.good)
            case .failed: Text("Could not save. Your input is still here. Try again.").font(.kern(.footnote)).foregroundStyle(Statement.heart)
            default: EmptyView()
            }
        }
        .onChange(of: model.todayIntakeKcal) { _, _ in syncDraft() }
        .onAppear { syncDraft() }
    }

    @ViewBuilder private var macros: some View {
        if let n = model.todayNutrition, n.proteinG != nil || n.carbsG != nil || n.fatG != nil {
            HStack(spacing: 8) {
                macro(String(localized: "Protein"), n.proteinG, Statement.accent)
                macro(String(localized: "Carbs"), n.carbsG, Statement.energy)
                macro(String(localized: "Fat"), n.fatG, Statement.sleep)
            }
        }
    }

    private func macro(_ label: String, _ grams: Double?, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.kern(.footnote)).foregroundStyle(Statement.dim)
            Text(grams.map { "\(Int($0.rounded())) g" } ?? "—").font(.kern(.body, .semibold).monospacedDigit())
                .foregroundStyle(Statement.text)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: KernRadius.small, style: .continuous))   // LOCAL PATCH 184: shared size
    }

    private func verdict(_ b: EnergyPlanning.DailyBalance) -> some View {
        HStack(spacing: 12) {
            Image(systemName: verdictIcon(b.verdict)).font(.kern(size: 15, .semibold))   // LOCAL PATCH 184: shared size
                .foregroundStyle(verdictColor(b.verdict))
                .frame(width: 32, height: 32).background(verdictColor(b.verdict).opacity(0.16), in: Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text(verdictTitle(b.verdict)).font(.kern(.headline)).foregroundStyle(verdictColor(b.verdict))
                if b.verdict != .tooEarly {
                    Text("Maintenance is ±\(Int(b.maintenanceBandKcal.rounded())) kcal").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                }
            }
            Spacer(minLength: 8)
            if b.verdict != .tooEarly {
                Text(signed(b.balanceKcal)).font(.kern(.body, .semibold).monospacedDigit()).foregroundStyle(Statement.text)
            }
        }
    }

    private func verdictTitle(_ v: EnergyPlanning.DailyBalance.Verdict) -> String {
        switch v {
        case .deficit: return String(localized: "Heading for a deficit")
        case .maintenance: return String(localized: "Holding steady")
        case .surplus: return String(localized: "Heading for a surplus")
        case .tooEarly: return String(localized: "Still open")
        }
    }

    private func verdictColor(_ v: EnergyPlanning.DailyBalance.Verdict) -> Color {
        switch v {
        case .deficit, .surplus: return Statement.text
        case .maintenance: return Statement.good
        case .tooEarly: return Statement.dim
        }
    }

    private func verdictIcon(_ v: EnergyPlanning.DailyBalance.Verdict) -> String {
        switch v {
        case .deficit: return "arrow.down.right"
        case .maintenance: return "equal"
        case .surplus: return "arrow.up.right"
        case .tooEarly: return "clock"
        }
    }

    private func balanceFootnote(_ b: EnergyPlanning.DailyBalance) -> String {
        guard let range = b.range else {
            return String(localized: "Measured against what today is on course to burn, not what it has burned so far.")
        }
        let low = signed(range.lowerBound), high = signed(range.upperBound)
        if b.verdict == .tooEarly { return String(localized: "Today could still end between \(low) and \(high). Check back later.") }
        return String(localized: "Projected, not measured: you will land between \(low) and \(high).")
    }

    // MARK: Calculated route

    private var calculated: some View {
        VStack(alignment: .leading, spacing: 10) {
            heading("From a published formula", info: .pal)
            StatementCard {
                if let basal = model.basalRate(model.currentFormula, profile: analyticsProfile) {
                    StatementRow(label: String(localized: "Basal rate"), detail: formulaName(model.currentFormula),
                                 value: Int(basal.rounded()).formatted(), unit: "kcal/day")
                } else {
                    Text("Add your height and weight to calculate a basal rate.").font(.kern(.subheadline))
                        .foregroundStyle(Statement.dim).padding(.vertical, 12)
                }
                StatementRule()
                HStack {
                    Text("An ordinary day").font(.kern(.body)).foregroundStyle(Statement.text)
                    Spacer(minLength: 8)
                    Picker("Activity", selection: $model.activity) {
                        ForEach(ActivityLevel.allCases, id: \.self) { level in
                            Text("\(activityName(level))  ×\(level.factor.formatted())").tag(level)
                        }
                    }
                    .labelsHidden().pickerStyle(.menu).tint(Statement.dim)
                }
                .frame(minHeight: 48)
                Text("These steps are conventions, not measurements; nobody's day is exactly ×\(model.activity.factor.formatted()). So this is a prediction, not a reading.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 10)
            }

            HStack {
                StatementSectionLabel(text: "Basal formula")
                Spacer()
                Button { info = .formula } label: { Image(systemName: "info.circle").foregroundStyle(Statement.dim).kernReach() }
                    .buttonStyle(.kernPlain).padding(.horizontal, 16)
                    .accessibilityLabel(Text("What this means"))
            }
            StatementCard {
                ForEach(Array(BasalFormula.allCases.enumerated()), id: \.element) { index, formula in
                    if index > 0 { StatementRule() }
                    formulaRow(formula)
                }
            }
            Text(EnergyPlanStore.formulaLog.lastSwitchDay == nil
                 ? String(localized: "Mifflin–St Jeor is the default: the more accurate formula from height and weight. Earlier versions used revised Harris–Benedict; every day, past ones included, is now computed with Mifflin–St Jeor.")
                 : String(localized: "The chosen formula applies to your whole history, so every day is compared on the same method."))
                .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 16)
                .fixedSize(horizontal: false, vertical: true)
            if model.currentFormula.needsBodyFat {
                Text("Katch–McArdle uses the body-fat reading in force on each day. Days before your first reading use Mifflin–St Jeor, so the curve steps where your first reading begins.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 16)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func formulaRow(_ formula: BasalFormula) -> some View {
        let current = formula == model.currentFormula
        let available = model.isAvailable(formula)
        return Button {
            if !current, available { switching = formula }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: current ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(current ? Statement.accent : Statement.dim)
                VStack(alignment: .leading, spacing: 1) {
                    Text(formulaName(formula)).font(.kern(.body)).foregroundStyle(available ? Statement.text : Statement.dim)
                    if formula.needsBodyFat, model.bodyFatToday == nil {
                        Text("Needs a body-fat reading").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                    } else if formula.needsBodyFat, !current, let reading = model.bodyFatToday {
                        Text(reading.source == "dexa"
                             ? String(localized: "Recommended: your DEXA reading makes this the most accurate formula")
                             : String(localized: "Your body-fat reading is an estimate, so this is not reliably better than Mifflin–St Jeor"))
                            .font(.kern(.footnote)).foregroundStyle(reading.source == "dexa" ? Statement.accent : Statement.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer()
                if let value = model.basalRate(formula, profile: analyticsProfile) {
                    Text(Int(value.rounded()).formatted()).font(.kern(.subheadline).monospacedDigit()).foregroundStyle(Statement.dim)
                }
            }
            .frame(minHeight: 50).contentShape(Rectangle())
        }
        .buttonStyle(.kernPlain)
        .disabled(!available)
    }

    // MARK: Measured route

    private var measured: some View {
        VStack(alignment: .leading, spacing: 10) {
            heading("What your strap recorded", info: .quality)
            StatementCard {
                StatementRow(label: String(localized: "Average burn"), detail: qualityNote,
                             value: model.burn.measuredMeanKcal.map { Int($0.rounded()).formatted() } ?? "—",
                             unit: model.burn.measuredMeanKcal == nil ? nil : "kcal/day")
                ForEach(model.burn.composition.sorted { $0.value > $1.value }, id: \.key) { entry in
                    StatementRule()
                    // LOCAL PATCH 194: a count of days says so ("Strap worn 16" under "kcal/day").
                    StatementRow(label: sourceName(entry.key), value: "\(entry.value)", unit: entry.value == 1 ? "day" : "days")
                }
            }
        }
    }

    // LOCAL PATCH 194: the food-and-scale row opens its own part. It shared one with "Your strap", so both
    // rows pointed down at once and the second one tapped did nothing.
    private var balance: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                StatementSectionLabel(text: "Energy balance")
                Spacer()
                Button { info = .balance } label: { Image(systemName: "info.circle").foregroundStyle(Statement.dim).kernReach() }
                    .buttonStyle(.kernPlain).padding(.horizontal, 16)
                    .accessibilityLabel(Text("What this means"))
            }
            StatementCard {
                VStack(alignment: .leading, spacing: 6) {
                    if let b = model.balance {
                        Text(kcalPerDay(b.estimatedDailyKcal)).font(.kern(.title2, .semibold).monospacedDigit())
                            .foregroundStyle(Statement.text)
                        Text("Between \(Int(b.lowerBoundKcal.rounded()).formatted()) and \(Int(b.upperBoundKcal.rounded()).formatted()), from \(b.intakeDays) days of intake and \(b.weightReadings) weigh-ins.")
                            .font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
                        Text("Most people log 10–30 % less than they eat, which drags this figure down and makes the strap look like it is overcounting. Worth checking your diary before you blame the band.")
                            .font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("Needs about two weeks of food logs and regular weigh-ins. You have \(model.intakeDays) so far.")
                            .font(.kern(.subheadline)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, 10)
                if let thermic = model.thermicEffectKcal {
                    StatementRule()
                    StatementRow(label: String(localized: "Digesting food"), value: "≈" + Int(thermic.rounded()).formatted(), unit: "kcal/day")
                    Text("Roughly a tenth of what you eat, more on a high-protein day. No strap measures it, so it is counted against your food rather than in the burn.")
                        .font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 10)
                }
            }

            StatementSectionLabel(text: "Food")
            StatementCard {
                Text("Calories and macros come from Apple Health; whatever you log in another app counts here on its own.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 10)
                if nutritionSources.count > 1 {
                    StatementRule()
                    HStack {
                        Text("Nutrition source").font(.kern(.body)).foregroundStyle(Statement.text)
                        Spacer(minLength: 8)
                        Picker("Nutrition source", selection: Binding(
                            get: { NutritionSourcePreferences.preferredHealthSourceId ?? "" },
                            set: { newValue in
                                UserDefaults.standard.set(newValue, forKey: NutritionSourcePreferences.preferredHealthSourceKey)
                                Task {
                                    _ = await health.sync()
                                    nutritionSources = NutritionSourcePreferences.availableHealthSources
                                    await model.load(repo: repo, profile: analyticsProfile)
                                }
                            })) {
                            Text("Choose…").tag("")
                            ForEach(nutritionSources) { source in Text(source.name).tag(source.id) }
                        }
                        .labelsHidden().pickerStyle(.menu).tint(Statement.dim)
                    }
                    .frame(minHeight: 48)
                    Text("Several apps supplied nutrition data. Choose one so meals are not counted twice.")
                        .font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 10)
                }
                StatementRule()
                Button { enteringIntake = true } label: {
                    HStack {
                        Label("Add a day by hand", systemImage: "square.and.pencil").font(.kern(.body)).foregroundStyle(Statement.text)
                        Spacer()
                        Image(systemName: "chevron.right").font(.kern(.footnote, .semibold)).foregroundStyle(Statement.dim)
                    }
                    .frame(minHeight: 48).contentShape(Rectangle())
                }
                .buttonStyle(.kernPlain)
            }
        }
    }

    // MARK: Plan

    private var plan: some View {
        VStack(alignment: .leading, spacing: 10) {
            heading("A target")
            StatementCard {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Aim for").font(.kern(.body)).foregroundStyle(Statement.text)
                        Spacer()
                        Text(rateText).font(.kern(.body, .semibold)).foregroundStyle(Statement.text)
                    }
                    Slider(value: $model.targetKgPerWeek, in: -1...0.5, step: 0.05).tint(Statement.accent)
                    WeightGoalRateHint(currentRate: model.targetKgPerWeek) { model.targetKgPerWeek = $0 }
                    HStack {
                        Text(verbatim: "−1 kg").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        Spacer()
                        // LOCAL PATCH 194: the decimal mark of the figures above it ("+0.5" under "83,0 kg").
                        Text(verbatim: "+\((0.5).formatted(.number.precision(.fractionLength(1)))) kg").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                    }
                    if let delta = model.dailyDelta() {
                        Text(delta == 0
                             ? String(localized: "Eat what you burn.")
                             : (delta < 0
                                ? String(localized: "About \(Int(abs(delta).rounded())) kcal a day under what you burn.")
                                : String(localized: "About \(Int(delta.rounded())) kcal a day over what you burn.")))
                            .font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.text)
                    }
                    Text(model.observedKcalPerKg.map { String(localized: "Using your own \(Int($0.rounded())) kcal per kilogram, worked out from what you ate, burned and weighed. The usual \(Self.standardKcalPerKg) is a 1958 convention and runs optimistic over months.") }
                         ?? String(localized: "Using the standard \(Self.standardKcalPerKg) kcal per kilogram: a 1958 convention that runs optimistic over months. Your own figure replaces it once you have logged enough food and weigh-ins."))
                        .font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 10)
            }
        }
    }

    private var rateText: String {
        let rate = model.targetKgPerWeek
        if abs(rate) < 0.025 { return String(localized: "Hold weight") }
        let value = abs(rate).formatted(.number.precision(.fractionLength(2)))
        return rate < 0 ? String(localized: "Lose \(value) kg/week") : String(localized: "Gain \(value) kg/week")
    }

    // MARK: Actions (upstream's)

    private func syncDraft() {
        guard !intakeFocused else { return }
        intakeDraft = model.todayIntakeKcal.map { String(Int($0.rounded())) } ?? ""
    }

    private func submitIntake() {
        guard let value = Double(intakeDraft.trimmingCharacters(in: .whitespaces)), value > 0 else { return }
        intakeFocused = false
        saveState = .saving
        Task { saveState = await model.recordTodayIntake(value, repo: repo, profile: analyticsProfile) ? .saved : .failed }
    }

    private func removeManual() {
        saveState = .saving
        Task {
            if await repo.deleteIntake(on: model.today) {
                await model.load(repo: repo, profile: analyticsProfile)
                syncDraft()
                saveState = .saved
            } else {
                saveState = .failed
            }
        }
    }

    private var nutritionSourceText: String? {
        guard let n = model.todayNutrition else { return nil }
        func name(_ source: NutritionDay.Source?) -> String? {
            switch source {
            case .appleHealth: return n.healthSourceName.map { "Apple Health · \($0)" } ?? "Apple Health"
            case .csv: return "CSV import"
            case .healthConnect: return "Health Connect"
            case .foodLog: return String(localized: "Food log")
            case .manual: return "Manual"
            case nil: return nil
            }
        }
        let calories = name(n.caloriesSource), macros = name(n.macrosSource)
        if let calories, let macros, calories != macros { return String(localized: "Calories: \(calories) · Macros: \(macros)") }
        return calories.map { String(localized: "Source: \($0)") }
    }

    private var macroMismatch: String? {
        guard let n = model.todayNutrition, let calories = n.calories, let p = n.proteinG, let c = n.carbsG, let f = n.fatG
        else { return nil }
        let fromMacros = p * 4 + c * 4 + f * 9
        guard abs(fromMacros - calories) > max(100, calories * 0.1) else { return nil }
        return String(localized: "Macros add up to about \(Int(fromMacros.rounded())) kcal; the logged calorie total remains authoritative.")
    }

    // MARK: Pieces

    private func heading(_ title: String, info topic: Info? = nil) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.kern(.title3, .semibold)).foregroundStyle(Statement.text)
            Spacer()
            if let topic {
                Button { info = topic } label: { Image(systemName: "info.circle").foregroundStyle(Statement.dim).kernReach() }
                    .buttonStyle(.kernPlain).accessibilityLabel(Text("What this means"))
            }
        }
        .padding(.horizontal, 16).padding(.top, 8)
    }

    private func valueRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).font(.kern(.subheadline)).foregroundStyle(Statement.dim)
            Spacer(minLength: 8)
            Text(value).font(.kern(.subheadline).monospacedDigit()).foregroundStyle(Statement.text)
        }
    }

    /// LOCAL PATCH 194: "7.700" with the thousands mark of every other figure on the page (it was typed "7,700").
    private static var standardKcalPerKg: String { 7_700.formatted(.number.grouping(.automatic)) }

    private func kcal(_ value: Double) -> String { "\(Int(value.rounded()).formatted(.number.grouping(.automatic))) kcal" }

    private func kcalPerDay(_ value: Double) -> String {
        "\(value.rounded().formatted(.number.precision(.fractionLength(0)))) kcal/day"
    }

    /// "−700 kcal" / "+220 kcal", with a true minus sign.
    private func signed(_ value: Double) -> String {
        let r = Int(value.rounded())
        return "\(r < 0 ? "\u{2212}" : "+")\(abs(r).formatted(.number.grouping(.automatic))) kcal"
    }

    private func formulaName(_ formula: BasalFormula) -> String {
        switch formula {
        case .revisedHarrisBenedict: return String(localized: "Revised Harris–Benedict")
        case .mifflinStJeor: return "Mifflin-St Jeor"
        case .katchMcArdle: return String(localized: "Katch-McArdle (lean mass)")
        }
    }

    private func activityName(_ level: ActivityLevel) -> String {
        switch level {
        case .sedentary: return String(localized: "Desk")
        case .light: return String(localized: "Light")
        case .moderate: return String(localized: "Moderate")
        case .high: return String(localized: "High")
        case .veryHigh: return String(localized: "Very high")
        }
    }

    private func sourceName(_ source: EnergySource) -> String {
        switch source {
        case .appleSplit: return String(localized: "Apple measured")
        case .strapWornTime: return String(localized: "Strap worn")
        case .mixed: return String(localized: "Part measured")
        case .stepsEstimate: return String(localized: "Estimated from steps")
        case .loggedActivity: return String(localized: "From logged sessions")
        case .profileOnly: return String(localized: "Profile only")
        }
    }

    /// Upstream's explainers, word for word.
    @ViewBuilder private func infoSheet(_ topic: Info) -> some View {
        let content: (String, String) = {
            switch topic {
            case .corridor:
                return (String(localized: "Why three numbers"),
                        String(localized: "Nobody can say how accurately a wearable measures a person's energy. Printing one maintenance figure would hide that behind a decimal point.\n\nSo you get three, from three independent routes: what a published formula predicts for a body like yours, what your strap recorded, and what your intake and weight change imply. The last one is the only one that does not inherit the strap's conversion error, which makes it the check value rather than a third opinion.\n\nThe gap between them is the real output. A narrow corridor means the routes agree and you can plan against the middle. A wide one means you are guessing, and it is better to know that."))
            case .pal:
                return (String(localized: "Activity multipliers"),
                        String(localized: "The steps are conventions. They come from the literature and are what every calorie calculator uses, but nobody's actual life has a multiplier of exactly 1.55. The ladder is a way of talking about activity, not a measurement of it.\n\nThat is the difference between this page and the other one. This page says what a formula predicts for a body like yours. The other says what your own days actually recorded."))
            case .quality:
                return (String(localized: "What counts as measured"),
                        String(localized: "A thirty-day average of which most days came from a step estimate is a formula calculation with extra steps. Calling it measured would be a claim Kern cannot support.\n\nSo a day counts as measured only when the burn came from a real energy source (Apple's own split or the strap's worn time) and enough of the day was covered. Days that do not meet that bar are still counted and shown, but they are not folded into the measured figure at a discount, because the weighting that would need would be invented.\n\nThe composition list says exactly which days came from where."))
            case .balance:
                return (String(localized: "Intake and weight"),
                        String(localized: "Over a few weeks, what you ate minus what your weight did tells you what you actually burned: regardless of what any device thinks. That independence is the whole value: it is the one figure that does not inherit a wearable's conversion error.\n\nIt has its own weakness, and it runs one way. Self-reported intake is under-reported, commonly by 10 to 30 percent. Under-reported intake produces a low estimate here, and a low estimate makes your strap look like it is overestimating. Before reading the gap as a device problem, it is worth asking whether the diary is complete.\n\nIt is never used to correct the daily figure. It sits beside it as a check."))
            case .formula:
                return (String(localized: "Which basal formula"),
                        String(localized: "Harris–Benedict and Mifflin-St Jeor both estimate basal metabolism from height, weight, age and sex. Katch-McArdle works from lean mass instead, which makes it the better formula when (and only when) the body-fat figure behind it is good.\n\nFed a tape estimate carrying ±4 percentage points, its error can be as large as what it replaced. So it is offered rather than applied, and the switch sheet names what your number rests on.\n\nA change applies from the day you make it and never backwards. Days already scored keep the formula that applied then, so the step in the curve sits at the date you chose, with a reason beside it."))
            }
        }()
        NavigationStack {
            StatementScreen {
                Text(content.1).font(.kern(.body)).foregroundStyle(Statement.text)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 16)
            }
            .navigationTitle(content.0)
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
    }
}
