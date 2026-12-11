import SwiftUI
import StrandCore
import StrandDesign
import StrandAnalytics
import StrandTraining

// LOCAL PATCH 107 (not upstream): Units and language, Calculations and Repair scores in Kern's look. The
// same stored settings and the same calls as SettingsView's languageCard, unitsCard, calculationCard and
// AnalysisMaintenanceSettingsCard, including the recalculations each switch starts.

/// A label on the left and a menu picker on the right, the row every settings page here is built of.
private struct KernPickerRow<Selection: Hashable, Options: View>: View {
    let label: String
    @Binding var selection: Selection
    @ViewBuilder var options: () -> Options

    var body: some View {
        HStack {
            Text(label).font(.kern(.body)).foregroundStyle(Statement.text)
            Spacer(minLength: 8)
            Picker(label, selection: $selection, content: options)
                .labelsHidden().pickerStyle(.menu).tint(Statement.dim)
        }
        .frame(minHeight: 48)
    }
}

private func kernNote(_ text: String) -> some View {
    Text(text).font(.kern(.footnote)).foregroundStyle(Statement.dim)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.bottom, 8)
}

// MARK: - Units and language

struct KernUnitsView: View {
    @AppStorage(AppLanguage.storageKey) private var appLanguageRaw = AppLanguage.system.rawValue
    @AppStorage(ClockFormatPreference.defaultsKey) private var clockFormatRaw = ClockFormatPreference.system.rawValue
    @AppStorage(TrainingPreferences.weekStartKey) private var weekStartRaw = TrainingWeekStart.monday.rawValue
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @AppStorage(UnitPrefs.distanceSystemKey) private var distanceSystemRaw = ""
    @AppStorage(UnitPrefs.temperatureKey) private var temperatureRaw = ""
    @AppStorage(UnitPrefs.skinTempDisplayKey) private var skinTempDisplayRaw = ""
    @AppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = EffortScale.hundred.rawValue

    /// Upstream's binding: shows the resolved distance system, writes an explicit override.
    private var distanceBinding: Binding<String> {
        Binding(get: {
            UnitPrefs.resolveDistance(system: UnitSystem(rawValue: unitSystemRaw) ?? .metric,
                                      override: distanceSystemRaw).rawValue
        }, set: { distanceSystemRaw = $0 })
    }

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Units and language", subtitle: "")   // LOCAL PATCH 184
            StatementSectionLabel(text: "Language and time")
            StatementCard {
                KernPickerRow(label: String(localized: "Language"), selection: $appLanguageRaw) {
                    ForEach(AppLanguage.allCases) { language in
                        Text(language == .system ? String(localized: "System default") : language.autonym)
                            .tag(language.rawValue)
                    }
                }
                .onChange(of: appLanguageRaw) { _, raw in AppLanguage.apply(raw) }
                kernNote("Takes effect after you reopen Kern.")
                StatementRule()
                KernPickerRow(label: String(localized: "Clock"), selection: $clockFormatRaw) {
                    Text("System default").tag(ClockFormatPreference.system.rawValue)
                    Text("12-hour").tag(ClockFormatPreference.twelveHour.rawValue)
                    Text("24-hour").tag(ClockFormatPreference.twentyFourHour.rawValue)
                }
                // #1829: the resolved clock is memoised; drop the memo or the change shows only after a restart.
                .onChange(of: clockFormatRaw) { _, _ in AppClock.invalidate() }
                StatementRule()
                KernPickerRow(label: String(localized: "Week starts on"), selection: $weekStartRaw) {
                    Text("Monday").tag(TrainingWeekStart.monday.rawValue)
                    Text("Sunday").tag(TrainingWeekStart.sunday.rawValue)
                }
                kernNote("Used by training, the weekly review, Trends and the goal calendar.")
            }

            StatementSectionLabel(text: "Units")
            StatementCard {
                KernPickerRow(label: String(localized: "Body"), selection: $unitSystemRaw) {
                    Text("Metric").tag(UnitSystem.metric.rawValue)
                    Text("Imperial").tag(UnitSystem.imperial.rawValue)
                }
                StatementRule()
                KernPickerRow(label: String(localized: "Distance and pace"), selection: distanceBinding) {
                    Text("Kilometres").tag(UnitSystem.metric.rawValue)
                    Text("Miles").tag(UnitSystem.imperial.rawValue)
                }
                StatementRule()
                KernPickerRow(label: String(localized: "Temperature"), selection: $temperatureRaw) {
                    Text("Same as body").tag("")
                    Text("°C").tag(TemperatureUnit.celsius.rawValue)
                    Text("°F").tag(TemperatureUnit.fahrenheit.rawValue)
                }
                StatementRule()
                KernPickerRow(label: String(localized: "Skin temperature"), selection: $skinTempDisplayRaw) {
                    Text("Temperature").tag("")
                    Text("Against your baseline").tag(SkinTempDisplay.Kind.deviation.rawValue)
                }
                StatementRule()
                KernPickerRow(label: String(localized: "Strain scale"), selection: $effortScaleRaw) {
                    Text("0–100").tag(EffortScale.hundred.rawValue)
                    Text("0–21").tag(EffortScale.whoop.rawValue)
                }
            }
            Text("Units only change what you see; Kern stores the same values either way. A night with only one skin temperature reading shows that one whatever you choose.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 16)
                .fixedSize(horizontal: false, vertical: true)
        }
        .kernPage("Units and language")   // LOCAL PATCH 184: one page title, in the page
    }
}

// MARK: - Calculations

struct KernCalculationsView: View {
    // LOCAL PATCH (Kern 1.1.5): read, not watched. It publishes with every heartbeat and nothing here shows that (KernWatch).
    private var model: AppModel { KernWatched.model }
    @AppStorage(DayCycleMode.storageKey) private var dayCycleModeRaw = DayCycleMode.sleepOnset.rawValue
    @AppStorage(UnitPrefs.hrvWindowKey) private var hrvWindowRaw = HrvWindow.whole.rawValue
    @AppStorage(PuffinExperiment.sleepStagerMethodKey) private var sleepStagerMethodRaw = ""
    @AppStorage(PuffinExperiment.motionAwareWakeKey) private var motionAwareWake = false
    @AppStorage(KernShadowStager.choiceKey) private var sleepStagesRaw = "learned"   // LOCAL PATCH (Kern 1.1.9)

    private func recalculateRecent() {
        Task { await model.intelligence.analyzeRecent(); await model.repo.refresh() }
    }

    private var dayStart: Binding<DayCycleMode> {
        Binding(get: { DayCycleMode.persisted(dayCycleModeRaw) },
                set: { mode in
                    dayCycleModeRaw = mode.rawValue
                    recalculateRecent()
                })
    }

    private var stagerMethod: Binding<SleepStager.Method> {
        Binding(get: {
            SleepStager.Method.resolvedPreference(
                rawValue: sleepStagerMethodRaw,
                legacyV2: UserDefaults.standard.object(forKey: PuffinExperiment.experimentalSleepV2Key) as? Bool)
        }, set: { sleepStagerMethodRaw = $0.rawValue })
    }

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Calculations", subtitle: "Changing one of these works out recent days again. Your recorded data stays as it is.")   // LOCAL PATCH 184
            StatementCard {
                KernPickerRow(label: String(localized: "A day starts at"), selection: dayStart) {
                    Text("Falling asleep").tag(DayCycleMode.sleepOnset)
                    Text("Midnight").tag(DayCycleMode.midnight)
                }
                kernNote(dayCycleModeRaw == DayCycleMode.midnight.rawValue
                         ? String(localized: "An ordinary calendar day, from midnight to midnight.")
                         : String(localized: "Steps and Strain start again when your main sleep begins. Naps do not start a new day; without a sleep the day starts at midnight."))
                StatementRule()
                KernPickerRow(label: String(localized: "HRV window"), selection: $hrvWindowRaw) {
                    Text("Whole night").tag(HrvWindow.whole.rawValue)
                    Text("Deep sleep").tag(HrvWindow.deep.rawValue)
                }
                // #201/#195: analyzeRecent re-scores the recent nights and re-folds the baseline in one pass.
                .onChange(of: hrvWindowRaw) { _, _ in recalculateRecent() }
                kernNote("Deep sleep only gives lower values. Changing it works out your recent nights again.")
                StatementRule()
                KernPickerRow(label: String(localized: "Sleep stage method"), selection: stagerMethod) {
                    Text(verbatim: "V3").tag(SleepStager.Method.v3)
                    Text(verbatim: "V2").tag(SleepStager.Method.v2)
                    Text(verbatim: "V1").tag(SleepStager.Method.v1)
                }
                .onChange(of: sleepStagerMethodRaw) { _, _ in recalculateRecent() }
                kernNote("V3 finds the start of sleep more cautiously and stages it like V2. V2 is the previous method, V1 the original one. Changing it works out recent nights again.")
                StatementRule()
                // LOCAL PATCH (Kern 1.1.9): who stages the night inside the times the method found.
                KernPickerRow(label: String(localized: "Sleep stages"), selection: $sleepStagesRaw) {
                    Text("Learned").tag("learned")
                    Text(verbatim: "Kern").tag("kern")
                }
                .onChange(of: sleepStagesRaw) { _, raw in
                    KernShadowStager.choose(learned: raw != "kern")
                    recalculateRecent()
                }
                kernNote("Learned uses a model trained on sleep lab recordings; tested on 122 people it never saw, it matched the lab more closely than Kern's own staging. Experimental. A night with too little motion or heart rate keeps Kern's own stages. Changing it works out recent nights again.")
                StatementRule()
                Toggle(isOn: $motionAwareWake) {
                    Text("Wake check").font(.kern(.body)).foregroundStyle(Statement.text)
                }
                .tint(Statement.accent)
                .frame(minHeight: 48)
                kernNote("Counts a wake-up only if you walked or turned over; a heart-rate rise alone stays light sleep. Skipped on nights with too little motion. Applies from the next night.")
            }
        }
        .kernPage("Calculations")   // LOCAL PATCH 184: one page title, in the page
    }
}

// MARK: - Repair scores

struct KernRepairScoresView: View {
    // LOCAL PATCH (Kern 1.1.5): read, not watched. It publishes with every heartbeat and nothing here shows that (KernWatch).
    private var model: AppModel { KernWatched.model }

    var body: some View {
        KernRepairScoresContent(engine: model.intelligence, model: model)
    }
}

private struct KernRepairScoresContent: View {
    @ObservedObject var engine: IntelligenceEngine
    let model: AppModel
    @State private var confirmRecalculate = false
    @State private var confirmRecalculateAll = false   // LOCAL PATCH (Kern 1.1.11)
    @State private var confirmBaseline = false
    @State private var baselineReset = false

    private var busy: Bool {
        switch engine.analysisMaintenancePhase {
        case .checking, .migrating, .manualRecent, .manualAll, .refreshingToday: return true   // LOCAL PATCH (Kern 1.1.11): manualAll
        default: return engine.computing
        }
    }

    /// Upstream's status line, word for word.
    private var statusText: String {
        switch engine.analysisMaintenancePhase {
        case .idle:
            let ts = UserDefaults.standard.double(forKey: IntelligenceEngine.analysisLastRunKey)
            guard ts > 0 else { return String(localized: "Ready when a recent insight looks out of date.") }
            return String(format: String(localized: "Last completed %@"), locale: AppLanguage.activeLocale,
                          Date(timeIntervalSince1970: ts).formatted(.relative(presentation: .named)))
        case .checking: return String(localized: "Checking recent insights…")
        case .migrating: return String(localized: "Updating calculations…")
        case .manualRecent: return String(localized: "Recalculating the last 21 days…")
        case .manualAll: return String(localized: "Recalculating all history…")   // LOCAL PATCH (Kern 1.1.11)
        case .refreshingToday: return String(localized: "Refreshing today's activity…")
        case .completed(let date):
            return String(format: String(localized: "Completed %@"), locale: AppLanguage.activeLocale,
                          date.formatted(.relative(presentation: .named)))
        case .failed(let message): return message
        }
    }

    private var failed: Bool {
        if case .failed = engine.analysisMaintenancePhase { return true }
        return false
    }

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Repair scores", subtitle: "Kern works out new data on its own. Use these only when a score looks out of date or wrong.")   // LOCAL PATCH 184

            StatementCard {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        if busy && engine.analysisProgress == nil { ProgressView() }
                        Text(statusText).font(.kern(.subheadline))
                            .foregroundStyle(failed ? Statement.heart : Statement.text)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let progress = engine.analysisProgress {
                        // One tick a second while a pass runs, so a stalled pass shows its age growing.
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            VStack(alignment: .leading, spacing: 4) {
                                ProgressView(value: progress.fraction).tint(Statement.accent)
                                Text(AnalysisProgressFormat.detailLine(progress, now: context.date))
                                    .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(AnalysisProgressFormat.freshnessLine(progress, now: context.date))
                                    .font(.kern(.footnote))
                                    .foregroundStyle(progress.looksStalled(now: context.date) ? Statement.heart : Statement.dim)
                            }
                        }
                    }
                }
                .padding(.vertical, 12)
            }

            StatementCard {
                action("Refresh today", "Today's steps and activity", "figure.walk.motion", disabled: busy) {
                    Task { _ = await engine.manuallyRefreshCurrentDayActivity() }
                }
                StatementRule()
                action("Recalculate the last 21 days", "Can take several minutes", "clock.arrow.2.circlepath", disabled: busy) {
                    confirmRecalculate = true
                }
                // LOCAL PATCH (Kern 1.1.11): the whole history, as a formula change does once.
                StatementRule()
                action("Recalculate all history", "Every day since your first sync. Can take a long time", "arrow.counterclockwise", disabled: busy) {
                    confirmRecalculateAll = true
                }
            }
            Text("Only the worked-out scores change. Raw data and your sleep or workout corrections stay as they are.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 16)
                .fixedSize(horizontal: false, vertical: true)

            StatementCard {
                action("Reset Charge baseline", "Start learning your normal again from tonight", "arrow.triangle.2.circlepath",
                       tint: Statement.heart, disabled: false) {
                    confirmBaseline = true
                }
                if baselineReset {
                    Text("Kern learns your baseline again from tonight. Your history is kept; it takes a few nights to settle.")
                        .font(.kern(.footnote, .semibold)).foregroundStyle(Statement.good)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 10)
                }
            }
            Text("Restarts the build-up of about four nights for Charge and your HRV, resting heart rate, breathing and skin temperature baselines. Use it if a bad first week, such as wearing it while ill, set them off.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 16)
                .fixedSize(horizontal: false, vertical: true)
        }
        .kernPage("Repair scores")   // LOCAL PATCH 184: one page title, in the page
        .alert("Recalculate the last 21 days?", isPresented: $confirmRecalculate) {
            Button("Recalculate") { Task { _ = await engine.manuallyReanalyzeRecent() } }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("This can take several minutes. Kern keeps all raw data and manual corrections and recalculates only derived scores.")
        }
        // LOCAL PATCH (Kern 1.1.11)
        .alert("Recalculate all history?", isPresented: $confirmRecalculateAll) {
            Button("Recalculate") { Task { _ = await engine.manuallyReanalyzeAllHistory() } }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Kern works out every day again from the raw data. With months of data this can take a long time and uses battery, so keep Kern open, ideally while charging. Raw data and your corrections stay as they are.")
        }
        .alert("Reset your Charge baseline?", isPresented: $confirmBaseline) {
            Button("Reset") { resetBaseline() }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("This restarts the roughly 4-night build-up for Charge and your baselines. Your history stays.")
        }
    }

    /// Upstream's `recalibrateHrvBaseline`: re-anchor every baseline that feeds Charge, then re-score.
    private func resetBaseline() {
        Baselines.recalibrateRecoveryBaselines()
        Task {
            await model.intelligence.analyzeRecent()
            await model.repo.refresh()
        }
        baselineReset = true
    }

    private func action(_ title: String, _ detail: String, _ symbol: String, tint: Color = Statement.text,
                        disabled: Bool, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.kern(size: 15, .semibold)).foregroundStyle(tint).frame(width: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.kern(.body)).foregroundStyle(tint)
                    Text(detail).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                }
                Spacer()
            }
            .frame(minHeight: 50).contentShape(Rectangle())
        }
        .buttonStyle(.kernPlain)
        .disabled(disabled)
        .opacity(disabled ? 0.5 : 1)
    }
}
