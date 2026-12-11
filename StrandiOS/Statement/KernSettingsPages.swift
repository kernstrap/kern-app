import SwiftUI
import StrandAnalytics
import StrandCore
import WhoopStore
import WhoopProtocol   // LOCAL PATCH 196: StrapFirmwareVersion

// Same stored settings and the same actions as upstream's pages (AutomationsView, PowerSavingView, the
// Profile card of SettingsView); only the layout is Kern's. Left out on purpose: the list of recent
// double-tap moments, the profile photo, the sync reminder (Kern's own "Remind me when Kern is closed"
// does that job) and imperial units on Profile.

// MARK: - Rows

private struct KernToggle: View {
    let title: String
    var detail: String? = nil
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.kern(.body))
                if let detail {
                    Text(detail).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .tint(Statement.good)
        .padding(.vertical, 6)
    }
}

private struct KernValueRow<Trailing: View>: View {
    let title: String
    var detail: String? = nil
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.kern(.body))
                if let detail {
                    Text(detail).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            trailing()
        }
        .frame(minHeight: 44)
        .padding(.vertical, 2)
    }
}

/// Rows that only matter while the switch above them is on, set in with a line on their left.
private struct KernIndented<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .padding(.leading, 14)
            .overlay(alignment: .leading) { Rectangle().fill(Statement.rule).frame(width: 2) }
            .padding(.leading, 2)
    }
}

private struct KernPageIntro: View {
    let text: String
    var body: some View {
        Text(text).font(.kern(.subheadline)).foregroundStyle(Statement.dim).padding(.horizontal, 16)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct KernFootnote: View {
    let text: String
    var color: Color = Statement.dim
    var body: some View {
        Text(text).font(.kern(.footnote)).foregroundStyle(color).padding(.horizontal, 16)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private func kernMinutesDate(_ m: Int) -> Date {
    Calendar.current.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: Date()) ?? Date()
}

private func kernMinutes(_ d: Date) -> Int {
    let c = Calendar.current.dateComponents([.hour, .minute], from: d)
    return (c.hour ?? 0) * 60 + (c.minute ?? 0)
}

// MARK: - Taps and buzzes

struct KernTapsView: View {
    // LOCAL PATCH (Kern 1.1.5): read, not watched. It publishes with every heartbeat and nothing here shows that (KernWatch).
    private var model: AppModel { KernWatched.model }
    @EnvironmentObject private var behavior: BehaviorStore
    @EnvironmentObject private var profile: ProfileStore
    // LOCAL PATCH (Kern 1.1.5): redraws when what it shows changes, not with every heartbeat (KernWatch).
    @StateObject private var liveWatch = KernWatched.live { [$0.bonded] }
    private var live: LiveState { liveWatch.object }

    @AppStorage(HapticPrefs.breathing) private var breathing = true
    @AppStorage(HapticPrefs.intervals) private var intervals = true
    @AppStorage(HapticPrefs.liveSession) private var liveSession = true
    @AppStorage(HapticPrefs.workout) private var workout = true

    private var actions: [MacActionKind] { MacActionKind.allCases.filter { $0 != .lockScreen } }

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Taps and buzzes", subtitle: "What the strap does when you tap it, and when it buzzes you")   // LOCAL PATCH 184

            StatementSectionLabel(text: "Double-tap the strap")
            StatementCard {
                KernValueRow(title: "Action") {
                    Picker("Action", selection: $behavior.doubleTapAction) {
                        ForEach(actions) { Text($0.label).tag($0) }
                    }
                    .labelsHidden().pickerStyle(.menu).tint(Statement.accent)
                }
                if behavior.doubleTapAction == .runShortcut {
                    StatementRule()
                    KernValueRow(title: "Shortcut") {
                        TextField("Name", text: $behavior.doubleTapShortcut)
                            .multilineTextAlignment(.trailing).foregroundStyle(Statement.accent)
                    }
                }
                StatementRule()
                KernValueRow(title: "Test it", detail: live.bonded ? "Strap connected" : "Strap not connected") {   // LOCAL PATCH 194: was "Strap bonded"
                    Button("Try") { model.runMacAction(behavior.doubleTapAction, shortcut: behavior.doubleTapShortcut) }
                        .disabled(behavior.doubleTapAction == .none)
                        .tint(Statement.accent)
                }
            }

            StatementSectionLabel(text: "Buzz me during")
            StatementCard {
                KernToggle(title: "Breathing", detail: "Each breath in and out", isOn: $breathing)
                StatementRule()
                KernToggle(title: "Interval timers", detail: "Each change", isOn: $intervals)
                StatementRule()
                KernToggle(title: "Live session", detail: "Coaching cues during a live workout", isOn: $liveSession)
                StatementRule()
                KernToggle(title: "Workout start and end", detail: "A buzz confirms a workout starting and saving", isOn: $workout)
            }

            StatementSectionLabel(text: "Heart-rate ceiling")
            StatementCard {
                KernToggle(title: "Buzz above a heart rate",
                           detail: "When your heart rate reaches the ceiling, and again when it comes back down",
                           isOn: $behavior.zoneCoaching)
                if behavior.zoneCoaching {
                    KernIndented {
                        KernValueRow(title: "Ceiling from") {
                            Picker("Ceiling from", selection: $behavior.hrCeilingThresholdMode) {
                                Text("Your zones").tag(HRCeilingThresholdMode.zone)
                                Text("A fixed rate").tag(HRCeilingThresholdMode.bpm)
                            }
                            .labelsHidden().pickerStyle(.menu).tint(Statement.accent)
                        }
                        StatementRule()
                        if behavior.hrCeilingThresholdMode == .zone {
                            KernValueRow(title: "Highest zone allowed") {
                                Picker("Highest zone allowed", selection: $behavior.hrCeilingAllowedZone) {
                                    ForEach(1...4, id: \.self) { Text(verbatim: "Zone \($0)").tag($0) }
                                }
                                .labelsHidden().pickerStyle(.menu).tint(Statement.accent)
                            }
                        } else {
                            Stepper(value: $behavior.hrCeilingBPM, in: 40...220) {
                                KernValueRow(title: "Ceiling") {
                                    Text("\(behavior.hrCeilingBPM) bpm").monospacedDigit().foregroundStyle(Statement.dim)
                                }
                            }
                        }
                        StatementRule()
                        KernValueRow(title: "Watch") {
                            Picker("Watch", selection: $behavior.hrCeilingScope) {
                                Text("Always").tag(HRCeilingScope.always)
                                Text("During workouts").tag(HRCeilingScope.workout)
                            }
                            .labelsHidden().pickerStyle(.menu).tint(Statement.accent)
                        }
                        StatementRule()
                        KernValueRow(title: "How often") {
                            Picker("How often", selection: $behavior.hrCeilingReminderMode) {
                                Text("Standard").tag(HRCeilingReminderMode.standard)
                                Text("Every 2 seconds").tag(HRCeilingReminderMode.everyTwoSeconds)
                            }
                            .labelsHidden().pickerStyle(.menu).tint(Statement.accent)
                        }
                    }
                }
            }
            if behavior.zoneCoaching {
                KernFootnote(text: (ceilingBpm.map { "Buzzes at \($0) bpm. " } ?? "")
                             + "Needs the strap worn and connected. A training aid, not medical monitoring.")
            }

            StatementSectionLabel(text: "Stress check-ins")
            StatementCard {
                KernToggle(title: "Offer a breathing minute", detail: "When your HRV dips while you sit still",
                           isOn: $behavior.stressCheckIn)
                if behavior.stressCheckIn {
                    KernIndented {
                        KernToggle(title: "On its own", detail: "Off: only when you start a breath yourself",
                                   isOn: $behavior.stressAutoNudge)
                        StatementRule()
                        KernToggle(title: "Not at night", detail: "22:00 to 07:00", isOn: $behavior.stressQuietHours)
                        StatementRule()
                        KernToggle(title: "At my own pace", detail: "The pace your last \u{201C}find my pace\u{201D} found",
                                   isOn: $behavior.stressUseResonancePace)
                    }
                }
            }

            StatementSectionLabel(text: "Strap off and on")
            StatementCard {
                KernValueRow(title: "When taken off", detail: "Runs a Shortcut") {
                    TextField("None", text: $behavior.wristOffShortcut)
                        .multilineTextAlignment(.trailing).foregroundStyle(Statement.accent).frame(maxWidth: 150)
                }
                StatementRule()
                KernValueRow(title: "When put back on", detail: "Runs a Shortcut") {
                    TextField("None", text: $behavior.wristOnShortcut)
                        .multilineTextAlignment(.trailing).foregroundStyle(Statement.accent).frame(maxWidth: 150)
                }
            }
        }
        .kernPage("Taps and buzzes")   // LOCAL PATCH 184: one page title, in the page
    }

    /// The whole bpm the wearer will cross (a fractional zone edge rounds up), as upstream's page shows it.
    private var ceilingBpm: Int? {
        switch behavior.hrCeilingThresholdMode {
        case .zone:
            guard let lower = HRCeilingAlertEngine.profileZoneCeiling(
                zoneSet: profile.hrZoneSet, allowedZone: behavior.hrCeilingAllowedZone) else { return nil }
            return Int(ceil(lower - HRZoneSet.edgeEpsilon))
        case .bpm:
            return behavior.hrCeilingBPM
        }
    }
}

// MARK: - Recording

struct KernRecordingView: View {
    // LOCAL PATCH (Kern 1.1.5): read, not watched. It publishes with every heartbeat and nothing here shows that (KernWatch).
    private var model: AppModel { KernWatched.model }
    // LOCAL PATCH (Kern 1.1.5): redraws when what it shows changes, not with every heartbeat (KernWatch).
    @StateObject private var liveWatch = KernWatched.live { [$0.charging, $0.connected, $0.kernBatteryLevel, $0.batterySamples.count, $0.batteryRatedHours] }
    private var live: LiveState { liveWatch.object }

    @AppStorage(PuffinExperiment.keepRealtimeForDataKey) private var continuousHrv = false
    @AppStorage(PuffinExperiment.continuousHrvOvernightOnlyKey) private var nightsOnly = true
    @AppStorage(PuffinExperiment.powerSavingKey) private var powerSaving = false
    @AppStorage(PuffinExperiment.powerSavingBatteryPctKey) private var kickInPct = 20
    @AppStorage(PuffinExperiment.pauseHrvDisabledKey) private var pauseHrvDisabled = false
    @AppStorage(PuffinExperiment.lowRefreshKey) private var lowRefresh = false

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Recording", subtitle: "How much the strap records, and what it costs in battery")   // LOCAL PATCH 184

            StatementSectionLabel(text: "Beat-to-beat (HRV)")
            // LOCAL PATCH (Kern 1.1.3): what the switch adds depends on the strap. A strap whose own history carries
            // the beats (a 5/MG with working history, a 4.0) records them day and night without it; the switch then
            // only streams a second copy. "About half the battery" was never measured, so it is gone.
            StatementCard {
                if strapKeepsBeats == true {
                    KernSettingsRowLabel(title: "Your strap records this itself",
                                         detail: "It keeps every beat in its own memory, and Kern collects it at each sync, day and night. Charge, HRV and stress already use it.",
                                         symbol: "checkmark", tint: Statement.good, chevron: false)
                    StatementRule()
                }
                KernToggle(title: strapKeepsBeats == true ? "Also stream it live" : "Record all the time",
                           detail: recordDetail, isOn: $continuousHrv)
                    .onChange(of: continuousHrv) { _, on in model.ble.setKeepRealtimeForData(on) }
                if continuousHrv {
                    KernIndented {
                        KernToggle(title: "Nights only",
                                   detail: strapKeepsBeats == false
                                       ? "22:00 to 07:00. That covers sleep, which is all Charge needs, at a lower battery cost."
                                       : "22:00 to 07:00",
                                   isOn: $nightsOnly)
                            .onChange(of: nightsOnly) { _, _ in
                                model.ble.setKeepRealtimeForData(PuffinExperiment.keepRealtimeForDataEnabled)
                            }
                    }
                }
            }

            StatementSectionLabel(text: "Saving battery")
            StatementCard {
                KernToggle(title: "When the strap is low", detail: "Sync every 45 minutes instead of 15",
                           isOn: $powerSaving)
                    .onChange(of: powerSaving) { _, _ in model.applyPowerSaving() }
                if powerSaving {
                    KernIndented {
                        KernValueRow(title: "Low means below") {
                            Text("\(kickInPct) %").monospacedDigit().foregroundStyle(Statement.dim)
                        }
                        Slider(value: Binding(get: { Double(kickInPct) }, set: { kickInPct = Int($0.rounded()) }),
                               in: 10...35, step: 5) { editing in
                            if !editing { model.applyPowerSaving() }
                        }
                        .tint(Statement.good)
                        .padding(.bottom, 6)
                        StatementRule()
                        KernToggle(title: "Pause HRV recording while low", detail: "The biggest steady drain",
                                   isOn: Binding(get: { !pauseHrvDisabled }, set: { pauseHrvDisabled = !$0 }))
                            .onChange(of: pauseHrvDisabled) { _, _ in model.applyPowerSaving() }
                    }
                }
                StatementRule()
                KernToggle(title: "Sync hourly, always", detail: "Whatever the charge; nothing is lost, it just arrives later",
                           isOn: $lowRefresh)
                    .onChange(of: lowRefresh) { _, _ in model.applyPowerSaving() }
            }

            StatementSectionLabel(text: "Strap now")
            StatementCard {
                // LOCAL PATCH (Kern 1.1.1): one row, the charge now, opening the Battery page (was a figure and a
                // second "Battery page" row under it).
                NavigationLink(value: KernSettingsRoute.battery) {
                    KernValueRow(title: "Battery", detail: "Charge history and drain") {
                        HStack(spacing: 6) {
                            Text(batteryText).monospacedDigit().foregroundStyle(Statement.dim)
                            Image(systemName: "chevron.right").font(.kern(.footnote, .semibold)).foregroundStyle(Statement.dim)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.kernPlain)
            }
        }
        .kernPage("Recording")   // LOCAL PATCH 184: one page title, in the page
        .task { strapKeepsBeats = await model.repo.strapKeepsBeatToBeat() }   // LOCAL PATCH (Kern 1.1.3)
    }

    /// LOCAL PATCH (Kern 1.1.3): nil until the store has answered; then the page says what this strap does.
    @State private var strapKeepsBeats: Bool?

    private var recordDetail: String {
        switch strapKeepsBeats {
        case true?: return "Not needed with this strap. It sends a second copy of the same beats and costs strap battery."
        case false?: return "Your strap doesn't keep beat-to-beat data in its memory. Without this, Kern only gets HRV while Live is open."
        case nil: return "Not only while Live is open"
        }
    }

    private var batteryText: String {
        if live.connected, live.charging == true { return "Charging" }
        let pct = live.kernBatteryLevel.map { "\(Int($0.rounded())) %" }
        guard let estimate = live.batteryEstimate else { return pct ?? "–" }
        let hours = KernBattery.hoursLeft(estimate)   // LOCAL PATCH 169
        let left = hours < 48 ? "about \(Int(hours.rounded())) h" : "about \(Int((hours / 24).rounded())) days"
        return [pct, left].compactMap { $0 }.joined(separator: " · ")
    }
}

// MARK: - Profile

struct KernProfileView: View {
    @EnvironmentObject private var profile: ProfileStore
    @State private var zones = false

    private static let levels: [(Int, String)] = [
        (0, "Auto"), (1, "1 · Little beyond daily life"), (2, "2 · Light, most days"),
        (3, "3 · Exercise 20–60 min a week"), (4, "4 · 1 to 3 hours a week"), (5, "5 · Over 3 hours a week"),
    ]

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Profile", subtitle: "Used for energy, zones, sleep need and VO₂max")   // LOCAL PATCH 184

            StatementCard {
                KernValueRow(title: "Born", detail: "\(profile.age) years") {
                    DatePicker("Born", selection: $profile.dateOfBirth, in: ProfileStore.dateOfBirthRange,
                               displayedComponents: .date)
                        .labelsHidden()
                }
                StatementRule()
                KernValueRow(title: "Sex") {
                    Picker("Sex", selection: $profile.sex) {
                        Text("Male").tag("male")
                        Text("Female").tag("female")
                        Text("Non-binary").tag("nonbinary")
                    }
                    .labelsHidden().pickerStyle(.menu).tint(Statement.accent)
                }
                if profile.sex == "nonbinary" {
                    StatementRule()
                    KernValueRow(title: "Body-fat formula", detail: "Which published equation to use") {
                        Picker("Body-fat formula", selection: $profile.bodyFormulaSex) {
                            Text("Not set").tag("")
                            Text("Male equation").tag("male")
                            Text("Female equation").tag("female")
                        }
                        .labelsHidden().pickerStyle(.menu).tint(Statement.accent)
                    }
                }
                StatementRule()
                NavigationLink(value: KernSettingsRoute.weight) {   // LOCAL PATCH 193: by value, as every settings page
                    KernValueRow(title: "Weight", detail: "Your weigh-ins, from Kern and Apple Health") {
                        Text(String(format: "%.1f kg", locale: .current, profile.weightKg)).monospacedDigit().foregroundStyle(Statement.dim)
                        Image(systemName: "chevron.right").font(.kern(.footnote, .semibold)).foregroundStyle(Statement.dim)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.kernPlain)
                StatementRule()
                Stepper(value: $profile.heightCm, in: 120...230, step: 1) {
                    KernValueRow(title: "Height") {
                        Text("\(Int(profile.heightCm.rounded())) cm").monospacedDigit().foregroundStyle(Statement.dim)
                    }
                }
                StatementRule()
                Stepper {
                    KernValueRow(title: "Waist", detail: "Optional") {
                        Text(profile.waistCm > 0 ? "\(Int(profile.waistCm.rounded())) cm" : "Not set")
                            .monospacedDigit().foregroundStyle(Statement.dim)
                    }
                } onIncrement: {
                    profile.waistCm = profile.waistCm > 0 ? min(200, profile.waistCm + 1) : 80
                } onDecrement: {
                    profile.waistCm = profile.waistCm > 50 ? profile.waistCm - 1 : 0
                }
            }

            StatementSectionLabel(text: "Heart and fitness")
            StatementCard {
                Stepper {
                    KernValueRow(title: "Max heart rate", detail: maxHrCaption) {
                        Text("\(profile.hrMax)").monospacedDigit().foregroundStyle(Statement.dim)
                    }
                } onIncrement: {
                    profile.hrMaxOverride = min(230, (profile.hrMaxOverride > 0 ? profile.hrMaxOverride : profile.hrMax) + 1)
                } onDecrement: {
                    let next = (profile.hrMaxOverride > 0 ? profile.hrMaxOverride : profile.hrMax) - 1
                    profile.hrMaxOverride = next < 120 ? 0 : next
                }
                if profile.hrMaxOverride > 0 {
                    Button("Back to automatic") { profile.hrMaxOverride = 0 }
                        .font(.kern(.footnote)).tint(Statement.accent).padding(.bottom, 6)
                }
                StatementRule()
                Stepper {
                    KernValueRow(title: "VO₂max", detail: vo2Caption) {
                        Text(profile.vo2maxManual > 0 ? String(format: "%.1f", locale: .current, profile.vo2maxManual) : "Auto")
                            .monospacedDigit().foregroundStyle(Statement.dim)
                    }
                } onIncrement: {
                    profile.setManualVO2max(profile.vo2maxManual > 0 ? min(90, profile.vo2maxManual + 0.5) : 35)
                } onDecrement: {
                    let next = profile.vo2maxManual - 0.5
                    profile.setManualVO2max(profile.vo2maxManual > 0 && next >= 10 ? next : nil)
                }
                StatementRule()
                KernValueRow(title: "Activity level", detail: profile.activityLevelOverride == 0 ? "From your weeks" : "Set by you") {
                    Picker("Activity level", selection: $profile.activityLevelOverride) {
                        ForEach(Self.levels, id: \.0) { Text($0.1).tag($0.0) }
                    }
                    .labelsHidden().pickerStyle(.menu).tint(Statement.accent)
                }
                StatementRule()
                Button { zones = true } label: {
                    KernValueRow(title: "Heart-rate zones", detail: zonesDetail) {
                        Image(systemName: "chevron.right").font(.kern(.footnote, .semibold)).foregroundStyle(Statement.dim)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.kernPlain)
                // LOCAL PATCH 133: the zones in beats, from the one resolver every screen uses.
                Text(zonesLine).font(.kern(.footnote)).foregroundStyle(Statement.dim).monospacedDigit()
                    .padding(.bottom, 8)
            }
            KernFootnote(text: "VO₂max on Auto uses your Apple Watch reading, else Kern's estimate. A value you enter counts for six months.")
        }
        .kernPage("Profile")   // LOCAL PATCH 184: one page title, in the page
        .sheet(isPresented: $zones) { KernHRZoneEditorSheet(onClose: { zones = false }) }   // LOCAL PATCH 218: Kern's sheet
    }

    // LOCAL PATCH 133
    private var zonesDetail: String {
        if profile.hasCustomHRZones { return "Custom" }
        return profile.hrZoneSet.source == "reserve"
            ? "From your resting heart rate (\(Int(profile.zoneRestingHr))) and max (\(profile.hrMax)), like Apple Watch"
            : "% of max until the strap has 5 nights"
    }

    /// "Z1 under 137 · Z2 137–149 · Z3 150–163 · Z4 164–176 · Z5 177+"
    private var zonesLine: String {
        let b = KernZoneBands.bands(profile.hrZoneSet)   // LOCAL PATCH 194: the limits the Heart tab prints
        guard b.count == 5 else { return "" }
        return "Z1 under \(b[1].first) · "
            + b[1...3].map { "Z\($0.number) \($0.first)–\($0.last ?? $0.first)" }.joined(separator: " · ")
            + " · Z5 \(b[4].first)+"
    }

    private var maxHrCaption: String {
        switch profile.maxHeartRate.source {
        case .override: return "Set by you"
        case .measured: return "Measured in your workouts"
        case .gellish: return "Estimated from your age"
        case .default: return "Automatic"
        }
    }

    private var vo2Caption: String {
        guard profile.vo2maxManual > 0 else { return "Apple Watch, else Kern's estimate" }
        let date = WeightSeries.date(forDay: profile.vo2maxManualDay)
            .map { $0.formatted(date: .abbreviated, time: .omitted) } ?? profile.vo2maxManualDay
        return "Entered \(date)"
    }
}

// MARK: - Notifications

struct KernNotificationsView: View {
    // LOCAL PATCH (Kern 1.1.5): read, not watched. It publishes with every heartbeat and nothing here shows that (KernWatch).
    private var model: AppModel { KernWatched.model }
    @EnvironmentObject private var behavior: BehaviorStore
    @StateObject private var inactivity = InactivityPrefs()

    @AppStorage(UnitPrefs.liveActivityKey) private var liveHeartRate = true
    @AppStorage(UnitPrefs.workoutLiveActivityKey) private var workoutBanner: Bool?
    @AppStorage(UnitPrefs.syncLiveActivityKey) private var syncBanner = true
    @AppStorage("notif.masterEnabled") private var wristMaster = false
    @AppStorage(AppModel.cycleAwarenessKey) private var cycleAwareness = false
    @AppStorage(AppModel.cycleAwarenessHiddenKey) private var cycleHidden = false
    @AppStorage(FertileReminder.enabledKey) private var fertileReminder = false
    @AppStorage(FertileReminder.discreetKey) private var fertileDiscreet = true
    @AppStorage(KernMorningQuestion.enabledKey) private var morningQuestion = true   // LOCAL PATCH 160; 209: for the row's value

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Notifications", subtitle: "Lock Screen banners, and what Kern tells you about")   // LOCAL PATCH 184

            // LOCAL PATCH 160: the morning sleep question.
            // LOCAL PATCH 209: its switch moved to Sleep tracking, with the bedtime reminder; this is a door to it.
            StatementSectionLabel(text: "Sleep")
            StatementCard {
                KernSettingsLink(KernSettingsRoute.sleepTracking, "Ask about last night and bedtime",
                                 detail: "On Sleep tracking", value: morningQuestion ? "On" : "Off")
            }

            StatementSectionLabel(text: "Lock Screen")
            StatementCard {
                KernToggle(title: "Live heart rate", detail: "While the strap is connected", isOn: $liveHeartRate)
                StatementRule()
                KernToggle(title: "Workout", detail: "Time, distance and heart rate while a workout runs",
                           isOn: Binding(get: { workoutBanner ?? true }, set: { workoutBanner = $0 }))
                StatementRule()
                KernToggle(title: "Strap sync", detail: "While history comes in from the strap", isOn: $syncBanner)
            }

            StatementSectionLabel(text: "Buzzes on the wrist")
            StatementCard {
                KernToggle(title: "Allow wrist buzzes", detail: "The switch for every buzz below", isOn: $wristMaster)
                StatementRule()
                KernToggle(title: "Sitting too long", detail: sittingDetail, isOn: $inactivity.enabled)
                if inactivity.enabled {
                    KernIndented {
                        Stepper(value: $inactivity.thresholdMinutes, in: 15...120, step: 15) {
                            KernValueRow(title: "After") { minutes(inactivity.thresholdMinutes) }
                        }
                        StatementRule()
                        Stepper(value: $inactivity.reNudgeMinutes, in: 15...120, step: 15) {
                            KernValueRow(title: "Again every") { minutes(inactivity.reNudgeMinutes) }
                        }
                        StatementRule()
                        Stepper(value: $inactivity.buzzLoops, in: 1...4) {
                            KernValueRow(title: "Strength") {
                                Text("\(inactivity.buzzLoops)×").monospacedDigit().foregroundStyle(Statement.dim)
                            }
                        }
                        StatementRule()
                        KernToggle(title: "Only in active hours", isOn: $inactivity.activeHoursEnabled)
                        if inactivity.activeHoursEnabled {
                            HStack {
                                Text("From")
                                DatePicker("Active hours start", selection: Binding(
                                    get: { kernMinutesDate(inactivity.activeStartMinutes) },
                                    set: { inactivity.activeStartMinutes = kernMinutes($0) }),
                                           displayedComponents: .hourAndMinute).labelsHidden()
                                Text("to")
                                DatePicker("Active hours end", selection: Binding(
                                    get: { kernMinutesDate(inactivity.activeEndMinutes) },
                                    set: { inactivity.activeEndMinutes = kernMinutes($0) }),
                                           displayedComponents: .hourAndMinute).labelsHidden()
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 6)
                        }
                    }
                }
            }
            if inactivity.enabled && !wristMaster {
                KernFootnote(text: "Wrist buzzes are off, so this cannot buzz yet.", color: Statement.heart)
            }

            StatementSectionLabel(text: "Tell me when")
            StatementCard {
                KernToggle(title: "Battery is low or full", detail: "At 20 % and at 100 %, once per charge",
                           isOn: $behavior.batteryAlerts)
                    .onChange(of: behavior.batteryAlerts) { _, on in if on { BatteryNotifier.requestAuthorization() } }
                if behavior.batteryAlerts {
                    KernIndented {
                        KernToggle(title: "Charge tonight", detail: "When about a day is left", isOn: $behavior.batteryPredictiveAlerts)
                    }
                }
                StatementRule()
                KernToggle(title: "Signs of getting ill",
                           detail: "Resting HR, HRV, temperature and breathing drift together. Needs 14 days; not a diagnosis",
                           isOn: $behavior.illnessWatch)
                    .onChange(of: behavior.illnessWatch) { _, on in
                        model.reevaluateIllness()
                        if on { IllnessNotifier.requestAuthorization() }
                    }
                StatementRule()
                KernToggle(title: "Strain reaches its target", detail: "Once a day, after a sync",
                           isOn: $behavior.strainTargetNudge)
                    .onChange(of: behavior.strainTargetNudge) { _, on in
                        if on {
                            StrainTargetNotifier.requestAuthorization()
                            model.evaluateStrainTarget()
                        }
                    }
                StatementRule()
                KernToggle(title: "Training load jumps", detail: "Your last seven days well above your usual",
                           isOn: $behavior.trainingLoadAlert)
                    .onChange(of: behavior.trainingLoadAlert) { _, on in if on { TrainingLoadNotifier.requestAuthorization() } }
            }

            if model.profile.cycleAwarenessApplies {
                StatementSectionLabel(text: "Cycle")
                StatementCard {
                    KernToggle(title: "Show cycle awareness", detail: "Turn off to hide it everywhere",
                               isOn: Binding(get: { !cycleHidden }, set: { show in
                                   cycleHidden = !show
                                   if !show {
                                       cycleAwareness = false
                                       model.cycleAwarenessEnabled = false
                                       Task { await model.refreshV5Signals() }
                                   }
                               }))
                    if !cycleHidden {
                        StatementRule()
                        KernToggle(title: "Cycle awareness", detail: "A rough phase from your night temperature. Not contraception",
                                   isOn: $cycleAwareness)
                            .onChange(of: cycleAwareness) { _, on in
                                model.cycleAwarenessEnabled = on
                                Task { await model.refreshV5Signals() }
                            }
                        if cycleAwareness {
                            KernIndented {
                                KernToggle(title: "Remind me of fertile days", detail: "A rough estimate, not birth control",
                                           isOn: Binding(get: { fertileReminder }, set: { on in
                                               FertileReminder.setEnabled(on) { fertileReminder = $0 == .scheduled }
                                           }))
                                if fertileReminder {
                                    StatementRule()
                                    KernToggle(title: "Discreet on the Lock Screen", detail: "Shows only \u{201C}Cycle update\u{201D}",
                                               isOn: Binding(get: { fertileDiscreet }, set: { FertileReminder.setDiscreet($0) }))
                                }
                            }
                        }
                    }
                }
            }

            // LOCAL PATCH 263: the rhythm picture's switch moved to Health › ECG (`KernRhythmCard`).
            KernFootnote(text: "Kern's reminder when it has been closed sits under Alarm › Sleep tracking. The rhythm picture is on Health › ECG.")
        }
        .kernPage("Notifications")   // LOCAL PATCH 184: one page title, in the page
    }

    private var sittingDetail: String {
        var text = "After \(inactivity.thresholdMinutes) min, again every \(inactivity.reNudgeMinutes)"
        if inactivity.activeHoursEnabled {
            text += ", \(Statement.clock(kernMinutesDate(inactivity.activeStartMinutes)))–\(Statement.clock(kernMinutesDate(inactivity.activeEndMinutes)))"
        }
        return text
    }

    private func minutes(_ value: Int) -> some View {
        Text("\(value) min").monospacedDigit().foregroundStyle(Statement.dim)
    }
}

// MARK: - LOCAL PATCH 99: Connection

/// The strap: who it is, whether it is connected and paired, battery and last sync, and what can be done
/// about it. Stands in for the Forge "Strap" hub and the old "Strap name and details" card (SettingsView
/// `.strap`): the same status sentence, Re-scan and Disconnect, connection diagnostics, the WHOOP 4.0
/// rename and keep-awake while syncing. Pairing a new strap, other devices, forgetting, merging and the
/// research probes stay on upstream's Devices page, linked below.
/// LOCAL PATCH 209: the one home of the strap and every device. The device list (pairing, merging, adding,
/// each device's page) is a section of this page; "All devices" and "Devices and sources" are gone, and
/// Sources (where each kind of data comes from) is one row at the foot.
struct KernConnectionView: View {
    // LOCAL PATCH (Kern 1.1.5): read, not watched. It publishes with every heartbeat and nothing here shows that (KernWatch).
    private var model: AppModel { KernWatched.model }
    // LOCAL PATCH (Kern 1.1.5): redraws when what it shows changes, not with every heartbeat (KernWatch).
    @StateObject private var liveWatch = KernWatched.live { [$0.advertisingName, $0.backfilling, $0.bonded, $0.charging, $0.connected, $0.connectionStatusIsActive, $0.connectionStatusIsIdle, $0.encryptedBond, $0.kernBatteryLevel, String(describing: $0.kernLinkWords), $0.lastSyncedAt, $0.lastSyncError, $0.liveStepsLastCounter, String(describing: $0.liveStepsStatus), $0.pairingHint, $0.renameStatus, $0.strapFirmware, String(describing: $0.strapLock)] }
    private var live: LiveState { liveWatch.object }

    @AppStorage(ScreenIdle.strapSyncKeepAwakeKey) private var keepScreenOn = ScreenIdle.strapSyncKeepAwakeDefault   // LOCAL PATCH
    @AppStorage("selectedWhoopModel") private var selectedWhoopModelRaw = WhoopModel.whoop4.rawValue
    @State private var nameDraft = ""
    @State private var confirmRestart = false
    @State private var syncing = false
    // LOCAL PATCH 196: the Live Steps switch, read by BLEManager at every workout start and connect. LOCAL PATCH 228:
    // default off; it also gates the strap-lock check.
    @AppStorage(BLEManager.liveStepsEnabledKey) private var liveStepsOn = false   // LOCAL PATCH 228
    @AppStorage(SyncLiveActivityController.enabledKey) private var syncOnLockScreen = false   // LOCAL PATCH 233

    private var device: PairedDevice? {
        model.deviceRegistry?.devices.first { $0.status == .active && !$0.isImportSource }
    }

    private var tone: Color {
        if live.connectionStatusIsActive { return Statement.good }
        if live.connectionStatusIsIdle { return Statement.energy }
        return Statement.heart
    }

    /// Upstream's `strapStatusDetail`, word for word in meaning.
    private var detail: String {
        if live.encryptedBond && live.connected {
            return String(localized: "Your strap is paired and sending data.")
        }
        if live.connected, let hint = live.pairingHint { return hint }
        if live.bonded && live.connected {
            return String(localized: "Live heart rate is streaming, but your strap is not fully paired. The encrypted pairing is what carries motion, skin temperature, SpO₂ and respiratory rate, without it, sleep is staged from heart rate alone. Buzz, alarms and history sync need it too.")
        }
        if live.connected { return String(localized: "Connected. Finishing the secure pairing handshake…") }
        if live.bonded { return String(localized: "Previously paired but not currently connected. Re-scan to reconnect.") }
        return String(localized: "No strap connected. Put your strap nearby and tap Re-scan to pair.")
    }

    private var syncLine: String? {
        if syncing { return String(localized: "Syncing history…") }
        if let error = live.lastSyncError { return error }
        guard let at = live.lastSyncedAt else { return nil }
        let date = Date(timeIntervalSince1970: at)
        return String(localized: "Last synced \(date.formatted(.relative(presentation: .named)))")
    }

    private var canRestart: Bool { live.connected && device != nil && !model.ble.isWhoop4 }

    // MARK: LOCAL PATCH 196

    private var lockWord: String {
        switch live.strapLock {
        case .notAsked: return String(localized: "Unknown")
        case .asking: return String(localized: "Checking…")
        case .answered(.locked): return String(localized: "Locked")
        case .answered(.unlocked): return String(localized: "Unlocked")
        case .answered(.notInitialised), .answered(.unknown), .noAnswer: return String(localized: "Unknown")
        }
    }

    private var lockDetail: String? {
        switch live.strapLock {
        case .notAsked:
            return StrapFirmwareVersion.atLeast(live.strapFirmware, .helloRevision3Minimum)
                ? nil : String(localized: "Firmware before 50.43 has no lock to report")
        case .asking: return nil
        case .answered(.locked): return String(localized: "History and the strap's own live heart rate are refused")
        case .answered(.unlocked): return String(localized: "History and live data are served")
        case .answered(.notInitialised): return String(localized: "The strap says its lock is not set up")
        case .answered(.unknown): return String(localized: "The strap sent a lock value Kern does not know")
        case .noAnswer(let why): return String(localized: "No answer from the strap (\(why))")
        }
    }

    private var lockTone: Color {
        switch live.strapLock {
        case .answered(.locked): return Statement.heart
        case .answered(.unlocked): return Statement.good
        default: return Statement.dim
        }
    }

    private var liveStepsDetail: String {
        switch live.liveStepsStatus {
        case .streaming:
            let count = live.liveStepsLastCounter.map { $0.formatted(.number) } ?? "–"
            return String(localized: "Counting during this workout (strap counter \(count)). Today's steps add these until the next sync brings the strap's history.")
        case .requested: return String(localized: "Workout running: asked the strap, waiting for its first count.")
        case .waitingForWorkout: return String(localized: "Starts when a workout starts and stops when it ends. Outside workouts, steps come from the strap's history at each sync.")
        case .switchedOff: return String(localized: "Off. Steps come from the strap's history at each sync.")
        case .firmwareTooOld: return String(localized: "Needs strap firmware 50.44 or later. Steps come from the strap's history at each sync.")
        case .notApplicable: return String(localized: "Steps as you walk during a workout, on firmware 50.44 or later. Turned back on after a reconnect mid-workout.")
        }
    }

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Connection", subtitle: "")   // LOCAL PATCH 184
            StatementCard {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        Image(systemName: live.connected ? "sensor.tag.radiowaves.forward.fill" : "sensor.tag.radiowaves.forward")
                            .font(.kern(size: 18, .semibold))
                            .foregroundStyle(tone)
                            .frame(width: 42, height: 42)
                            .background(tone.opacity(0.18), in: Circle())
                        VStack(alignment: .leading, spacing: 2) {
                            Text(StrapDisplayName.clean(device?.displayName) ?? String(localized: "No strap")).font(.kern(.title3, .semibold))
                            HStack(spacing: 6) {
                                Circle().fill(tone).frame(width: 7, height: 7)
                                Text(live.kernLinkWords).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                            }
                        }
                        Spacer(minLength: 8)
                        if let pct = live.kernBatteryLevel {
                            VStack(alignment: .trailing, spacing: 1) {
                                Text("\(Int(pct.rounded())) %").font(.kern(.title3, .semibold)).monospacedDigit()
                                    .foregroundStyle(pct < 20 ? Statement.heart : Statement.text)
                                Text(live.charging == true ? "Charging" : "Battery").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                            }
                        }
                    }
                    Text(detail).font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                        .fixedSize(horizontal: false, vertical: true)
                    if let syncLine {
                        Text(syncLine).font(.kern(.footnote))
                            .foregroundStyle(live.lastSyncError != nil && !syncing ? Statement.heart : Statement.dim)
                    }
                    HStack(spacing: 10) {
                        // LOCAL PATCH 184: the shared button look.
                        Button { model.scan() } label: { Label("Re-scan", systemImage: "arrow.clockwise") }
                            .buttonStyle(KernButtonStyle())
                        Button { model.disconnect() } label: { Label("Disconnect", systemImage: "xmark.circle") }
                            .buttonStyle(KernButtonStyle(kind: .secondary, tint: Statement.heart))
                            .disabled(!live.connected && !live.bonded)
                    }
                    .padding(.top, 2)
                }
                .padding(.vertical, 6)
            }

            // LOCAL PATCH 196: firmware, lock state and Live Steps of a connected WHOOP 5.0/MG.
            if live.connected && model.kernStrapIsFiveMG(stored: selectedWhoopModelRaw) {
                StatementSectionLabel(text: "Firmware")
                StatementCard {
                    KernRow(label: "Firmware", value: live.strapFirmware ?? String(localized: "Not read yet"))
                    StatementRule()
                    KernRow(label: "Lock", detail: lockDetail, dot: lockTone, stacked: true, value: lockWord)
                    StatementRule()
                    KernToggle(title: "Live steps during workouts", detail: liveStepsDetail, isOn: $liveStepsOn)
                        .onChange(of: liveStepsOn) { _, on in model.ble.setLiveStepsEnabled(on) }
                }
                if live.strapLock.isLocked {
                    KernFootnote(text: String(localized: "This strap's firmware is locked. History (the strap's stored sleep, steps and recovery data) and the strap maker's own live heart rate will not arrive, so Kern does not ask for them. Standard heart rate still works, so live heart rate keeps showing."),
                                 color: Statement.heart)
                }
            }

            // LOCAL PATCH 233: whether a strap sync shows on the Lock Screen and in the Dynamic Island.
            StatementCard {
                KernToggle(title: "Show syncing on the Lock Screen",
                           detail: "Off: the strap syncs in the background without a banner.",
                           isOn: $syncOnLockScreen)
            }

            // LOCAL PATCH 209: every device, here and not on a page of its own.
            KernDevicesView(embedded: true)

            StatementSectionLabel(text: "The strap")
            StatementCard {
                // LOCAL PATCH 193: Recording, Taps and buzzes and Battery are rows of Settings' first page and are
                // not listed a second time here.
                link(KernSettingsRoute.stepsSharing,
                     "Heart-rate sharing", "Sending heart rate to a treadmill, bike or watch")   // LOCAL PATCH (Kern 1.1.12)
                StatementRule()
                KernToggle(title: "Keep screen on while syncing",
                           detail: "Only while a sync runs and Kern is open. Uses a little more battery.",
                           isOn: $keepScreenOn)
            }

            // LOCAL PATCH 194: which strap it is comes from the one place that knows (the active strap, then
            // the stored choice). The stored choice alone offered "your WHOOP 4.0" a new name on an MG.
            if live.connected && !model.kernStrapIsFiveMG(stored: selectedWhoopModelRaw) {
                StatementSectionLabel(text: "Strap name")
                StatementCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Now \u{201C}\(StrapDisplayName.clean(live.advertisingName) ?? "–")\u{201D}").font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                        HStack(spacing: 10) {
                            TextField("New name", text: $nameDraft)
                                .autocorrectionDisabled()
                                .padding(.horizontal, 12).padding(.vertical, 9)
                                .background(Statement.raised, in: RoundedRectangle(cornerRadius: KernRadius.small, style: .continuous))   // LOCAL PATCH 184: shared size
                            Button("Rename") { model.ble.renameStrap(nameDraft) }
                                .font(.kern(.subheadline, .semibold)).tint(Statement.accent)
                                .disabled(nameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                        if let status = live.renameStatus {
                            Text(status).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        }
                    }
                    .padding(.vertical, 8)
                }
                KernFootnote(text: "The Bluetooth name your Gen 4 strap shows when pairing. The strap restarts to apply it, so the new name appears on the next connect.")
            }

            StatementSectionLabel(text: "More")
            StatementCard {
                // LOCAL PATCH (Kern 1.1.1): no Sources row here; it is a row of Settings itself.
                if canRestart {
                    Button { confirmRestart = true } label: {
                        HStack {
                            Text("Restart the strap").font(.kern(.body)).foregroundStyle(Statement.text)
                            Spacer()
                            Image(systemName: "power").font(.kern(.footnote, .semibold)).foregroundStyle(Statement.dim)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.kernPlain)
                }
                if canRestart { StatementRule() }
                link(KernSettingsRoute.testCentre, "Test Centre", "Strap log, connection readouts and exports")   // LOCAL PATCH (Kern 1.1.1): one name
            }
        }
        .kernPage("Connection")   // LOCAL PATCH 184: one page title, in the page
        .debouncedSyncSignal(live.backfilling, into: $syncing)
        .alert("Restart the strap?", isPresented: $confirmRestart) {
            Button("Restart") { model.rebootStrap() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The strap turns itself off and on again, then reconnects.")
        }
    }

    private func link<Value: Hashable>(_ value: Value, _ title: String, _ detail: String) -> some View {
        NavigationLink(value: value) { kernLinkLabel(title, detail) }.buttonStyle(.kernPlain)
    }
}

private func kernLinkLabel(_ title: String, _ detail: String?) -> some View {
    HStack {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.kern(.body)).foregroundStyle(Statement.text)
            if let detail {
                Text(detail).font(.kern(.footnote)).foregroundStyle(Statement.dim).multilineTextAlignment(.leading)
            }
        }
        Spacer(minLength: 8)
        Image(systemName: "chevron.right").font(.kern(.footnote, .semibold)).foregroundStyle(Statement.dim)
    }
    .frame(minHeight: 44)
    .padding(.vertical, 2)
    .contentShape(Rectangle())
}

// MARK: - LOCAL PATCH 99: Devices and sources
// LOCAL PATCH 209: gone. Its rows and the steps source are on the one Sources page (`KernDataSourcesView`),
// its device list on Connection.

// MARK: - LOCAL PATCH 102: Steps and heart-rate sharing

/// Settings › Connection › Steps and heart-rate sharing in Kern's look: upstream's Steps card (the 5/MG
/// step-correction divisor and the WHOOP 4.0 step-estimate calibration) and `HeartRateSharingView` (the
/// phone as a heart-rate sensor while the page is open, and the 5/MG strap's own broadcast with what the
/// strap reports and the stop button) on one page, with the same keys and calls.
struct KernStepsSharingView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var live: LiveState
    @EnvironmentObject private var profile: ProfileStore

    @AppStorage(HrBroadcaster.defaultsKey) private var phoneBroadcast = false
    @AppStorage(PuffinExperiment.broadcastHrKey) private var strapBroadcast = false
    @AppStorage("selectedWhoopModel") private var selectedWhoopModelRaw = WhoopModel.whoop4.rawValue
    private final class LogSink { weak var live: LiveState? }
    private let sink: LogSink
    @StateObject private var broadcaster: HrBroadcaster

    init() {
        let sink = LogSink()
        self.sink = sink
        _broadcaster = StateObject(wrappedValue: HrBroadcaster(log: { [weak sink] line in
            MainActor.assumeIsolated { sink?.live?.append(log: line) }
        }))
    }

    private var strapCanBroadcast: Bool { model.kernStrapIsFiveMG(stored: selectedWhoopModelRaw) }   // LOCAL PATCH 193

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Heart-rate sharing", subtitle: "")   // LOCAL PATCH 184; LOCAL PATCH (Kern 1.1.12): steps moved to Sources
            // LOCAL PATCH (Kern 1.1.12): the Steps card moved to Settings › Sources (KernStepCorrectionSection).
            StatementSectionLabel(text: "Share your heart rate")
            KernPageIntro(text: "Let a treadmill, bike computer, Zwift or a sports watch read your heart rate.")
            StatementCard {
                KernToggle(title: "Via iPhone",
                           detail: "A standard Bluetooth heart-rate sensor. Works with every strap. Shares only while this page is open.",
                           isOn: $phoneBroadcast)
                if phoneBroadcast {
                    StatementRule()
                    phoneStatus.padding(.vertical, 8)
                }
            }
            if strapCanBroadcast {
                StatementCard {
                    KernToggle(title: "Via strap",
                               detail: "Gen 5 only. The strap sends its heart rate itself, even without your iPhone nearby. Uses more strap battery.",
                               isOn: $strapBroadcast)
                    StatementRule()
                    strapStatus.padding(.vertical, 8)
                    if live.strapSharingOn != false {
                        StatementRule()
                        Button { model.ble.stopStrapSharingOnStrap() } label: {
                            HStack {
                                Text("Stop sharing on the strap").font(.kern(.body)).foregroundStyle(Statement.heart)
                                Spacer()
                                Image(systemName: "antenna.radiowaves.left.and.right.slash").foregroundStyle(Statement.heart)
                            }
                            .frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.kernPlain)
                        // LOCAL PATCH 193: it is a command to the strap, so it waits for one (it did nothing, silently).
                        .disabled(!live.bonded).opacity(live.bonded ? 1 : 0.45)
                    }
                }
                KernFootnote(text: "The switch applies on the next connection, or right away when connected, and turning it off reverses it. Stop sharing sends the off command again even if the switch already looks off; your live heart rate in Kern is not affected.")
            }
        }
        .kernPage("Heart-rate sharing")   // LOCAL PATCH 184: one page title, in the page; LOCAL PATCH (Kern 1.1.12)
        .onChange(of: phoneBroadcast) { _, on in if on { broadcaster.start() } else { broadcaster.stop() } }
        .onChange(of: strapBroadcast) { _, on in model.ble.setBroadcastHr(on) }
        .onAppear {
            sink.live = live
            broadcaster.bind(to: live)
            if phoneBroadcast { broadcaster.start() }
            readSharing()
        }
        .onChange(of: live.bonded) { _, _ in readSharing() }
        .onDisappear { broadcaster.stop() }
    }

    /// Upstream: ask the strap here and when the bond lands, never on every connect.
    private func readSharing() {
        guard strapCanBroadcast, live.connected, live.bonded else { return }
        model.ble.readStrapSharingState()
    }

    @ViewBuilder private var phoneStatus: some View {
        if let note = broadcaster.statusNote {
            Text(note).font(.kern(.footnote)).foregroundStyle(Statement.energy).fixedSize(horizontal: false, vertical: true)
        } else if broadcaster.subscriberCount > 0 {
            let n = broadcaster.subscriberCount
            Text(n == 1 ? "1 device reading your heart rate" : "\(n) devices reading your heart rate")
                .font(.kern(.footnote)).foregroundStyle(Statement.good)
        } else if let hr = live.heartRate {
            Text("Sharing \(hr) bpm. Waiting for a device to pair.").font(.kern(.footnote)).foregroundStyle(Statement.dim)
        } else {
            Text("No live heart rate yet. Open Live to pair your strap.").font(.kern(.footnote)).foregroundStyle(Statement.dim)
        }
    }

    /// What the strap says, never what the switch says (upstream's reasoning: the flag lives on the strap).
    @ViewBuilder private var strapStatus: some View {
        switch live.strapSharingOn {
        case true?:
            Label {
                Text("Your strap is sending its heart rate right now, to anything in range, even when nothing is connected to it. That drains it much faster. Turn it off when no other device needs it.")
            } icon: { Image(systemName: "battery.25") }
            .font(.kern(.footnote)).foregroundStyle(Statement.energy).fixedSize(horizontal: false, vertical: true)
        case false?:
            Text("Your strap says it is not sharing.").font(.kern(.footnote)).foregroundStyle(Statement.dim)
        case nil:
            // LOCAL PATCH 194: with the strap connected and its answer not in yet, this said "Connect your strap".
            Text(live.connected
                 ? "Your strap has not said yet whether it is sharing. This is a setting on the strap itself, so it can be on even when this switch is off."
                 : "Connect your strap to see whether it is sharing. This is a setting on the strap itself, so it can be on even when this switch is off.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension LiveState {
    /// LOCAL PATCH 194: the link in the words the rest of Kern uses. This page said "Disconnected" where the
    /// strap's card, the console and every dimmed button say "Not connected"; the states with a link up keep
    /// the original app's finer words, which this page is the place for.
    var kernLinkWords: String {
        switch connectionStatusLabel {
        case "Disconnected": return "Not connected"
        case "Bonded · idle": return "Paired, not connected"
        // The strap's card in Settings says "Connected" for the same link.
        case "Bonded · streaming": return "Connected"
        case "Live HR (not fully paired)": return "Connected, not fully paired"
        default: return connectionStatusLabel
        }
    }
}

/// LOCAL PATCH 194: the zone limits in whole beats, read in one place. Profile wrote "Z2 132–145 · Z3 146–158"
/// and the Heart tab "Zone 2 132 to 146 · Zone 3 146 to 159" for the same zones: one rounded each limit up and
/// ended a zone a beat under the next, the other rounded both ends to the nearest and named a beat twice.
enum KernZoneBands {
    /// Each zone's first whole beat and its last (one under the next zone's first; none for the top zone).
    static func bands(_ set: HRZoneSet) -> [(number: Int, first: Int, last: Int?)] {
        let firsts = set.zones.map { Int($0.lower.rounded(.up)) }
        return set.zones.enumerated().map { index, zone in
            (number: zone.number, first: firsts[index], last: index + 1 < firsts.count ? firsts[index + 1] - 1 : nil)
        }
    }

    /// "132 to 145 bpm", and "173 bpm and up" for the top zone.
    static func text(_ band: (number: Int, first: Int, last: Int?)) -> String {
        band.last.map { "\(band.first) to \($0) bpm" } ?? "\(band.first) bpm and up"
    }
}

// MARK: - LOCAL PATCH (Kern 1.1.12): step correction on Sources

/// The Steps card that used to sit on Connection › Steps and heart-rate sharing, where it could only be found by
/// searching. Now under Settings › Sources, next to "Steps from". A 5.0/MG gets the step
/// correction, a 4.0 the step estimate from motion; same stored values as before.
struct KernStepCorrectionSection: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var profile: ProfileStore
    @AppStorage("selectedWhoopModel") private var selectedWhoopModelRaw = WhoopModel.whoop4.rawValue
    @State private var showCalibration = false

    private var strapCanBroadcast: Bool { model.kernStrapIsFiveMG(stored: selectedWhoopModelRaw) }   // LOCAL PATCH 193

    private static func oneDecimal(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(1))) }

    private var calibrationSummary: String {
        if profile.stepsManualCoefficient > 0 { return String(localized: "Manual") }
        if profile.stepsCalibrationCoefficient > 0 {
            return String(localized: "Auto · \(StepsCalibrationFormat.confidenceLabel(profile.stepsCalibrationConfidence)) confidence")
        }
        return String(localized: "Not calibrated")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {   // StatementScreen's own spacing
            StatementSectionLabel(text: "Steps")
            // LOCAL PATCH 193: each strap its own row. The page showed both, so a 5.0/MG had a "Step estimate,
            // WHOOP 4.0 only" row that did nothing for it, and a 4.0 a correction it does not use. The numbers in
            // the words are written the way the figure beside them is (1,1 where the phone writes a comma).
            StatementCard {
                if strapCanBroadcast {
                KernValueRow(title: "Step correction", detail: "Leave at \(Self.oneDecimal(1.1)) if your step count looks right") {   // LOCAL PATCH 174: the default
                    HStack(spacing: 8) {
                        Text(profile.stepTicksPerStep, format: .number.precision(.fractionLength(1)))
                            .font(.kern(.body, .semibold)).monospacedDigit()
                        Stepper("Step correction") {
                            profile.stepTicksPerStep = ProfileStore.steppedStepScale(profile.stepTicksPerStep, up: true)
                        } onDecrement: {
                            profile.stepTicksPerStep = ProfileStore.steppedStepScale(profile.stepTicksPerStep, up: false)
                        }
                        .labelsHidden()
                    }
                }
                } else {
                Button { showCalibration = true } label: {
                    KernValueRow(title: "Step estimate", detail: "From motion, set against your phone's count") {
                        HStack(spacing: 6) {
                            Text(calibrationSummary).font(.kern(.subheadline))
                                .foregroundStyle(profile.stepsManualCoefficient > 0 ? Statement.accent : Statement.dim)
                            Image(systemName: "chevron.right").font(.kern(.footnote, .semibold)).foregroundStyle(Statement.dim)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.kernPlain)
                }
            }
            KernFootnote(text: strapCanBroadcast
                         ? "If Kern shows \(10_000.formatted()) steps after a counted \(1_000.formatted())-step walk, set the correction to \(Self.oneDecimal(10))."
                         : "A Gen 4 strap sends no step count, so Kern estimates steps from motion and calibrates them to your phone.")
        }
        .sheet(isPresented: $showCalibration) {
            KernStepsCalibrationSheet(repo: model.repo, onClose: { showCalibration = false })   // LOCAL PATCH 218: Kern's sheet
                .environmentObject(profile)
        }
    }
}
