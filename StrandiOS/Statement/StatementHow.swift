import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandCore
import WhoopStore

// LOCAL PATCH: the Statement screen layer. "How this is calculated".

/// What one figure's sheet says: the value, where it came from that day, how it was produced, and the
/// settings that change it. Every source and method line is read from the data layer when the sheet opens.
struct StatementHow: Identifiable {
    struct Row: Identifiable {
        let id = UUID()
        let label: String
        let text: String
    }
    struct Link: Identifiable {
        let id = UUID()
        let label: String
        let detail: String
        let destination: MoreDestination
    }
    let id = UUID()
    let title: String
    let value: String
    var rows: [Row] = []
    var note: String? = nil
    var links: [Link] = []

    static let calculations = Link(label: "How Kern calculates", detail: "Sleep stage method, wake detection, HRV window, day start",
                                   destination: .settingsPage(.calculations))
}

@MainActor
enum StatementHowBuilder {
    static func formulaName(_ formula: BasalFormula) -> String {
        switch formula {
        case .revisedHarrisBenedict: return "Revised Harris-Benedict"
        case .mifflinStJeor: return "Mifflin-St Jeor"
        case .katchMcArdle: return "Katch-McArdle (lean mass)"
        }
    }

    static func activeEnergy(_ day: StatementDay, repo: Repository) async -> StatementHow {
        var how = StatementHow(title: "Active energy", value: "\(Statement.whole(day.active)) kcal")
        if let summary = day.energySummary {
            how.rows.append(.init(label: "Source", text: EnergyProvenance.sourceLabel(summary.source)))
            how.rows.append(.init(label: "Confidence", text: EnergyProvenance.confidenceLabel(summary.confidence)))
        }
        how.rows.append(.init(label: "Method", text: "Energy model \(EnergyProvenance.modelGeneration), worked out on this phone in 5-minute blocks, each priced as (MET - 1) x 3.5 x weight / 200 kcal a minute."))
        how.rows.append(.init(label: "Walking and running", text: "MET from your pace, on the Compendium of Physical Activities' speed table"))
        how.rows.append(.init(label: "Workouts", text: "MET from heart-rate reserve (ACSM: share of reserve equals share of oxygen-uptake reserve)"))
        how.rows.append(.init(label: "Awake, not walking", text: "1.15 MET, about 13 kcal an hour at 83 kg. Published values run from 1.0 (sitting at rest) to 1.3 (the Compendium's sitting quietly and desk work); your food log, your weight and your Apple Watch days all put you near the middle."))
        how.rows.append(.init(label: "Asleep or strap off", text: "No active energy"))
        let calibration = await repo.energyCalibrationState()
        let calibrationText: String
        switch calibration.status {
        case .active: calibrationText = "On, multiplying active energy by \(String(format: "%.2f", locale: .current, calibration.factor ?? 1)) (learned from \(calibration.sampleDays) Apple Watch days)"
        case .learning: calibrationText = "Learning from Apple Watch days (\(calibration.sampleDays) so far), not applied yet"
        case .paused: calibrationText = "Paused"
        case .off: calibrationText = "Off"
        }
        how.rows.append(.init(label: "Apple Watch calibration", text: calibrationText))
        how.note = "The hourly bars come from the stored hourly rows; the figure comes from the day's summary, so they can differ by a few kcal."
        how.links = [.init(label: "Energy plan", detail: "Formula, calibration and targets", destination: .energyPlan)]
        return how
    }

    static func restingEnergy(_ day: StatementDay, repo: Repository) async -> StatementHow {
        var how = StatementHow(title: "Resting energy", value: "\(Statement.whole(day.resting)) kcal")
        let chosen = EnergyPlanStore.formulaLog.current
        let bodyFat = await repo.bodyFatResolver(for: chosen)(Repository.localDayKey(day.now))
        let used: BasalFormula = (chosen == .katchMcArdle && bodyFat == nil) ? .mifflinStJeor : chosen
        how.rows.append(.init(label: "Formula in use", text: formulaName(used)))
        if used != chosen {
            how.rows.append(.init(label: "Formula chosen", text: "\(formulaName(chosen)), but no body-fat figure is stored, so \(formulaName(used)) is used instead"))
        }
        if let full = day.energySummary?.estimatedBMR24h {
            how.rows.append(.init(label: "Whole day", text: "\(Statement.whole(full)) kcal over 24 hours; the figure above is the share up to now"))
        }
        how.rows.append(.init(label: "Inputs", text: "Height, weight, age and sex from your profile"))
        how.note = "The other formulas are revised Harris-Benedict and Katch-McArdle. A change applies to the whole history."
        how.links = [.init(label: "Change the formula", detail: "Energy plan, basal formula", destination: .energyPlan),
                     .init(label: "Profile", detail: "Height, weight, age", destination: .settingsPage(.profile))]
        return how
    }

    static func totalEnergy(_ day: StatementDay) -> StatementHow {
        var how = StatementHow(title: "Total energy so far", value: "\(Statement.whole(day.total)) kcal")
        how.rows = [.init(label: "Active", text: "\(Statement.whole(day.active)) kcal"),
                    .init(label: "Resting", text: "\(Statement.whole(day.resting)) kcal"),
                    .init(label: "Method", text: "The sum of the two figures above, each rounded first, as Apple Health adds them")]
        how.links = [.init(label: "Energy plan", detail: "Formula, calibration and targets", destination: .energyPlan)]
        return how
    }

    static func sourceName(_ source: DailyMetricSource?) -> String {
        // LOCAL PATCH 231: no brand name on screen
        switch source {
        case .noopComputed: return "Strap, computed on this phone"
        case .whoopImport: return "Strap app export you imported"
        case .appleHealth: return "Apple Health (a different device)"
        case .localCache: return "Stored on this phone"
        case nil: return "Not recorded"
        }
    }

    static func vital(_ reading: BodyVitalReading) -> StatementHow {
        var how = StatementHow(title: reading.label, value: reading.formattedValue ?? "No value")
        if let day = reading.day {
            how.rows.append(.init(label: "Night", text: "Into \(SleepModel.shortDayLabel(day))"))
        }
        how.rows.append(.init(label: "Source", text: sourceName(reading.source)))
        let method: String
        switch reading.key {
        case "hrv": method = "RMSSD: the beat-to-beat variation of your heart during last night's sleep."
        case "rhr": method = "Your settled heart rate during last night's sleep."
        case "resp": method = "Breaths per minute during last night's sleep."
        case "spo2": method = "Blood oxygen estimated from the strap's red and infrared light readings during sleep. On this strap the estimate is experimental, not a calibrated medical value."
        case "spo2raw": method = "The raw red and infrared light ratio from the strap. Uncalibrated."
        case "skin": method = "Skin temperature at the wrist during last night's sleep."
        default: method = "Measured during last night's sleep."
        }
        how.rows.append(.init(label: "Method", text: method))
        how.rows.append(.init(label: "Compared with", text: reading.statementBaselineDetail))
        if reading.key == "hrv" {
            how.note = "Apple Watch history is not mixed in here. It measured HRV another way (SDNN), so its numbers are not comparable with the strap's RMSSD."
        } else if reading.key == "rhr" {
            how.note = "Only nights from the same kind of device are used for your range."
        }
        how.links = [StatementHow.calculations]
        return how
    }

    static func sleep(_ night: Night) -> StatementHow {
        var how = StatementHow(title: "Sleep", value: "\(Statement.duration(minutes: night.stages.asleep)) asleep")
        how.rows.append(.init(label: "Bed and wake", text: "\(night.onsetText) to \(night.wakeText)"))
        how.rows.append(.init(label: "Source", text: night.realSegments != nil
            ? "Strap, staged on this phone from heart rate and movement"
            : "Imported totals; the stage timeline is reconstructed"))
        if night.session.userEdited {
            how.rows.append(.init(label: "Edited", text: "You corrected the bed or wake time; the stages were worked out again for the new window"))
        }
        if night.session.stagingSparse == true {
            how.rows.append(.init(label: "Data", text: "Sparse: parts of the night had too little signal to stage finely"))
        }
        how.rows.append(.init(label: "Stage method", text: "\(PuffinExperiment.sleepStagerMethod().rawValue.uppercased()) is the current setting. The app does not record which method staged a past night."))
        how.rows.append(.init(label: "Wake detection", text: PuffinExperiment.motionAwareWakeEnabled
            ? "Motion-aware wake is on"
            : "The night ends at the last still stretch; motion-aware wake is off"))
        how.note = "This build also moves a wake time earlier to the last settled quiet stretch when the strap's motion shows you were already up. Whether that happened on a given night is not recorded."
        how.links = [StatementHow.calculations,
                     .init(label: "Alarm", detail: "Wake time and days", destination: .alarms)]
        return how
    }
}

// LOCAL PATCH: how a night's sleep need was made up (`KernSleepNeed`).
@MainActor
extension StatementHowBuilder {
    static func sleepNeed(_ b: KernSleepNeed.Breakdown) -> StatementHow {
        var how = StatementHow(title: "Sleep need", value: Statement.duration(minutes: b.totalMin))
        how.rows.append(.init(label: "Usual", text: "\(Statement.duration(minutes: b.usualMin)): what you sleep on your longer nights, never under the 8 h adult target"))
        how.rows.append(.init(label: "Sleep owed", text: b.debtMin >= 1
            ? "+ \(Statement.duration(minutes: b.debtMin)): about half of what earlier nights fell short carries on, at most \(Statement.duration(minutes: KernSleepNeed.maxDebtMin))"
            : "Nothing: the nights before were long enough"))
        how.rows.append(.init(label: "Strain", text: b.effortMin >= 1
            ? "+ \(Statement.duration(minutes: b.effortMin)) for the day before; a hard day adds up to \(Statement.duration(minutes: KernSleepNeed.maxEffortMin))"
            : "Nothing: an ordinary day adds none"))
        how.rows.append(.init(label: "Naps", text: b.napMin >= 1
            ? "− \(Statement.duration(minutes: b.napMin)) asleep in the day's naps"
            : "None that day"))
        how.note = "Kern's own rule, made the way the strap maker's sleep need moves. The Rest score keeps the usual need."   // LOCAL PATCH 231: no brand name on screen
        return how
    }
}

extension BodyVitalReading {
    /// A personal verdict only once the strap has enough of its own nights; before that, the count.
    var statementBaselineNote: String {
        if banding.basis == .personal { return stateText }
        if key.hasPrefix("spo2") { return "Typical is 95 to 100%" }
        let nights = min(banding.nights, Baselines.minNightsTrust)
        return "Learning your baseline · night \(max(nights, 1)) of \(Baselines.minNightsTrust)"
    }

    var statementBaselineDetail: String {
        if banding.basis == .personal { return "Your own range, from \(banding.nights) nights: \(stateText.lowercased())" }
        if key.hasPrefix("spo2") { return "The typical adult range, 95 to 100%. There is no personal range for blood oxygen." }
        return "Nothing yet. The strap has \(banding.nights) of the \(Baselines.minNightsTrust) nights it needs before the app judges this against your own range."
    }
}

/// The sheet itself. It has its own navigation stack, so a settings link opens inside the sheet.
struct StatementHowSheet: View {
    let how: StatementHow
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            StatementScreen {
                StatementFigure(value: how.value, caption: "", color: Statement.text)
                StatementCard {
                    ForEach(Array(how.rows.enumerated()), id: \.element.id) { index, row in
                        if index > 0 { StatementRule() }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.label).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                            Text(row.text).font(.kern(.body)).fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.vertical, 10)
                        .accessibilityElement(children: .combine)
                    }
                }
                if let note = how.note {
                    Text(note).font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 16)
                }
                if !how.links.isEmpty {
                    StatementSectionLabel(text: "Settings that change this")
                    StatementCard {
                        ForEach(Array(how.links.enumerated()), id: \.element.id) { index, link in
                            if index > 0 { StatementRule() }
                            NavigationLink(value: link.destination) {
                                HStack {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(link.label).font(.kern(.body))
                                        Text(link.detail).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                                    }
                                    Spacer(minLength: 8)
                                    Image(systemName: "chevron.right").font(.kern(.footnote, .semibold))
                                        .foregroundStyle(Statement.dim)
                                }
                                .padding(.vertical, 10)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.kernPlain)
                        }
                    }
                }
            }
            .navigationTitle(how.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .navigationDestination(for: MoreDestination.self) { $0.destination }
            .kernSettingsDestinations()   // LOCAL PATCH 193: the pages it links to can open their own rows
        }
        .presentationDetents([.medium, .large])
        .environment(\.statementEmbedded, false)   // a sheet is its own page, never an embedded one
    }
}
