import SwiftUI
import WhoopProtocol
import StrandDesign
import StrandAnalytics
import StrandCore
import WhoopStore

// LOCAL PATCH: the Statement screen layer. Settings, areas, backup and Health status.
// LOCAL PATCH 193: rebuilt. The first page is one list; each of its rows opens one page, by value
// (`KernSettingsRoute`, KernSettingsRoute.swift). The short pages that were views inside the first page,
// chosen by a name in a string, are views of their own below. Every setting has one place:
// - "Connection" opens the Connection page, not a page of three rows whose first row was "Connection".
// - "Apple Health" opens the one Apple Health page; its two write switches moved onto it.
// - "Imports and storage" opens Data sources; the page of one row before it, and the hub of three behind
//   that, are gone.
// - The sleep switches (phone use, Kern closed, bedtime reminder) left the Alarm page for "Sleep tracking".
// - "Find a setting" searches Kern's own pages and opens them; it used to open the original app's Settings.
// LOCAL PATCH 209: one home per subject. Your data is two rows, Sources (Apple Health, imports, Hevy,
// storage) and Backup and dashboard (one page, the same Browse opens). You gains Goals (the Energy page's,
// the step goal among them) and Training (its settings, no longer behind an "extra area" switch). Experiments
// keeps the experiments, food and the AI coach. Help no longer lists the original app's pages; Siri and
// Shortcuts is a page of Kern's.

/// Which optional areas of the app are shown. They default to hidden; nothing they stored is deleted.
enum StatementAreas {
    static let trainingKey = "local.area.training"
    static let strengthKey = "local.area.strength"
    static let foodKey = "local.area.food"
}

/// The state of the backup on this phone, read where a row needs it.
@MainActor
struct KernBackupState {
    var on = FolderBackup.autoEnabled
    var lastMs = FolderBackup.lastBackupMs
    var hasFolder = FolderBackup.hasFolder

    private var stale: Bool { lastMs > 0 && Date().timeIntervalSince1970 * 1000 - Double(lastMs) > 3 * 86_400_000 }
    /// Nothing protects the data: no server, and the phone's own backup is off, has no folder or is days old.
    var warn: Bool { !KernSync.configured && (!on || !hasFolder || stale) }

    var short: String { KernSync.configured ? "Server" : on ? "This phone" : "Off" }

    var detail: String {
        let last = lastMs > 0
            ? "last backup \(Date(timeIntervalSince1970: Double(lastMs) / 1000).formatted(date: .abbreviated, time: .shortened))"
            : "no backup made yet"
        if !on { return "Daily backup is off · \(last)" }
        if !hasFolder { return "Daily backup is on but no folder is chosen · \(last)" }
        return "Daily backup is on · \(last)"
    }
}

/// Settings: one list, each destination once.
struct StatementSettingsView<DeviceRow: View>: View {
    @ViewBuilder var deviceRow: () -> DeviceRow
    @EnvironmentObject private var health: HealthKitBridge
    // LOCAL PATCH (Kern 1.1.4): no LiveState here. It publishes on every heartbeat, so the whole list was
    // rebuilt several times a second while scrolling; only the Battery row reads it (`KernSettingsBatteryRow`).
    @Environment(\.dismiss) private var dismiss
    @AppStorage(PuffinExperiment.ecgKey) private var ecgReadings = true
    @AppStorage(HealthKitBridge.energyWriteEnabledKey) private var writeEnergy = true
    @AppStorage(HealthKitBridge.stepsWriteEnabledKey) private var writeSteps = true
    @AppStorage(ForgeToday.strainTargetModeKey) private var strainTargetModeRaw = KernStrainTarget.Mode.formula.rawValue   // LOCAL PATCH (Kern 1.1.3)
    @AppStorage(KernTabs.key) private var tabBarRaw = KernTabs.usual   // LOCAL PATCH 195
    @AppStorage(KernHomeLayout.sectionsKey) private var homeSectionsRaw = KernHomeLayout.usualSectionsRaw   // LOCAL PATCH (Kern 1.1.0)
    @AppStorage(KernHomeLayout.tilesKey) private var homeTilesRaw = KernHomeLayout.usualTilesRaw
    @AppStorage(KernHomeLayout.wideTilesKey) private var homeWideRaw = ""   // LOCAL PATCH (Kern 1.1.2)
    @AppStorage(KernHomeLayout.compactKey) private var homeCompactRaw = ""
    @AppStorage(KernHomeLayout.gaugesKey) private var homeGaugesRaw = KernHomeLayout.usualGaugesRaw   // LOCAL PATCH (Kern 1.1.2)
    @AppStorage(KernHomeLayout.gaugesShownKey) private var homeGaugesShown = true
    @AppStorage(KernHomeLayout.fourthGaugeKey) private var homeFourthRaw = KernHomeFourthGauge.none.rawValue
    @State private var backup = KernBackupState()
    @State private var query = ""

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Settings", subtitle: "")   // LOCAL PATCH 184
            deviceRow()
            // LOCAL PATCH (Kern 1.1.3): the search sits under the strap's card, not at the foot of the
            // list.
            StatementCard {
                TextField("Find a setting", text: $query)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .submitLabel(.search)
                    .padding(.vertical, 8)
                KernSettingsSearchHits(query: query)   // LOCAL PATCH 219: shared with the search page
            }

            if backup.warn {
                Text("Your data lives only on this phone. Turn on a backup under Your data.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.heart).padding(.horizontal, 16)
            }

            // LOCAL PATCH 75: one list, like the iPhone's own Settings.
            StatementSectionLabel(text: "Strap")
            StatementCard {
                KernSettingsBatteryRow()   // LOCAL PATCH (Kern 1.1.4): the one row that watches the strap
                StatementRule()
                row(.alarm, "Alarm", "alarm.fill", Statement.energy)
                StatementRule()
                row(.taps, "Taps and buzzes", "hand.tap.fill", Statement.sleep)
                StatementRule()
                row(.recording, "Recording", "waveform.path.ecg", Statement.heart)
                // LOCAL PATCH 194: no Connection row. The strap's card above opens that page and says whether
                // the strap is connected; the row said it a second time.
            }
            StatementSectionLabel(text: "You")
            StatementCard {
                row(.profile, "Profile", "person.fill", Statement.dim, value: "Height, weight, zones")
                StatementRule()
                row(.energyPlan, "Energy plan", "flame.fill", Statement.energy)
                StatementRule()
                row(.sleepTracking, "Sleep tracking", "moon.fill", Statement.sleep)
                StatementRule()
                // LOCAL PATCH 263: the goals live on Strain › Goals; Settings keeps their settings.
                row(.goals, "Goal settings", "target", Statement.energy)
                StatementRule()
                // LOCAL PATCH 209: Training settings, out from behind the "Training and workouts" switch.
                row(.trainingSettings, "Training", "dumbbell.fill", Statement.good)
                row(.strainTarget, "Strain target", "flame.fill", Statement.energy,   // LOCAL PATCH (Kern 1.1.3)
                    value: strainTargetModeRaw == KernStrainTarget.Mode.personal.rawValue ? "Personal" : "Kern's formula")
                StatementRule()
                row(.scores, "Scores and calculations", "function", Statement.sleep)
            }
            StatementSectionLabel(text: "Your data")
            StatementCard {
                // LOCAL PATCH 209: one Sources page (Apple Health, imports, Hevy, storage, values by source).
                KernSettingsLink(KernSettingsRoute.sources, "Sources", detail: "Apple Health, imports, Hevy, storage",
                                 symbol: "square.and.arrow.down.fill", tint: Statement.heart,
                                 value: health.lastError != nil ? "Health failed" : nil, warn: health.lastError != nil)
                StatementRule()
                row(.backup, "Backup and dashboard", "arrow.triangle.2.circlepath", Statement.good,
                    value: backup.short, warn: backup.warn)
            }
            StatementSectionLabel(text: "App")
            StatementCard {
                // LOCAL PATCH 181: the night look is the only look (dark, Geist), so its switch and the
                // Appearance picker are gone.
                row(.notifications, "Notifications", "bell.badge.fill", Statement.heart)
                StatementRule()
                row(.units, "Units and language", "textformat", Statement.accent)
                StatementRule()
                // LOCAL PATCH 195: which pages sit in the bar at the bottom.
                row(.tabBar, "Tab bar", "dock.rectangle", Statement.accent, value: tabBarValue)
                StatementRule()
                // LOCAL PATCH (Kern 1.1.0): what Home shows, its tiles and the weather sky, on one page. The sky's
                // switch (LOCAL PATCH 197) sat here as the only switch among rows.
                row(.homeScreen, "Home screen", "house.fill", Statement.good, value: homeValue)
                StatementRule()
                row(.experiments, "Experiments", "flask.fill", Statement.vitals, value: ecgReadings ? "ECG on" : nil)   // LOCAL PATCH 209
                StatementRule()
                row(.help, "Help", "questionmark", Statement.dim)   // LOCAL PATCH (Kern 1.1.1): with diagnostics on it
                StatementRule()
                row(.about, "About", "info", Statement.dim, value: buildShort)
            }

        }
        .kernPage("Settings")   // LOCAL PATCH 184: one page title, in the page
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
        }
        .onAppear { backup = KernBackupState() }
    }

    private func row(_ route: KernSettingsRoute, _ title: String, _ symbol: String, _ color: Color,
                     value: String? = nil, warn: Bool = false) -> some View {
        KernSettingsLink(route, title, symbol: symbol, tint: color, value: value, warn: warn)
    }

    /// LOCAL PATCH (Kern 1.1.0): nothing until Home is changed, then "Your own".
    private var homeValue: String? {
        let sections = KernHomeLayout.sections(homeSectionsRaw)
        let tiles = KernHomeLayout.tiles(homeTilesRaw)
        if sections == KernHomeLayout.usualSections && tiles == KernHomeLayout.usualTiles
            && KernHomeLayout.wide(homeWideRaw).isEmpty && KernHomeLayout.compact(homeCompactRaw).isEmpty
            && KernHomeLayout.gauges(homeGaugesRaw) == KernHomeLayout.usualGauges && homeGaugesShown
            && homeFourthRaw == KernHomeFourthGauge.none.rawValue { return nil }
        return String(localized: "Your own")   // LOCAL PATCH (Kern 1.1.1): tiles count as a change too
    }

    /// LOCAL PATCH 195: the pages between Today and Browse, as the row's value.
    private var tabBarValue: String? {
        let pages = KernTabs.pages(tabBarRaw)
        return pages.isEmpty ? "Home, Browse" : pages.map(\.title).joined(separator: ", ")
    }

    private var healthShort: String {
        if health.lastError != nil { return "Failed" }
        switch health.auth {
        case .authorized: return writeEnergy || writeSteps ? "Writing" : "Reading"
        case .denied: return "Denied"
        default: return "Off"
        }
    }

    /// Kern's version ("1.0.0") out of the build stamp. LOCAL PATCH (Kern 1.0.0): was "patch 75".
    private var buildShort: String? { KernVersion.version }
}

// MARK: - Find a setting

/// Kern's own settings, by the words someone would look for. A hit opens the page the setting is on.
/// LOCAL PATCH 219: the hits of a settings search under its field, one row per page that holds a match. Settings'
/// own card and the search page (`KernSettingsSearchPage`) show the same list.
struct KernSettingsSearchHits: View {
    let query: String

    var body: some View {
        let hits = KernSettingsIndex.search(query)
        ForEach(hits) { hit in
            StatementRule()
            KernSettingsLink(hit.route, hit.title, detail: hit.place)
        }
        if hits.isEmpty, !query.trimmingCharacters(in: .whitespaces).isEmpty {
            StatementRule()
            Text("Nothing in Kern's settings matches.")   // LOCAL PATCH 209: the original Settings are no longer listed
                .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.vertical, 10)
        }
    }
}

enum KernSettingsIndex {
    struct Entry: Identifiable {
        let title: String
        let place: String
        let words: String
        let route: KernSettingsRoute
        var id: String { title + place }
    }

    static let entries: [Entry] = [
        .init(title: "Battery", place: "Strap", words: "charge drain voltage level percent", route: .battery),
        .init(title: "Battery is low or full", place: "Notifications", words: "battery alerts low full charge tonight warning", route: .notifications),
        .init(title: "Alarm", place: "Strap", words: "wake time days schedule snooze", route: .alarm),
        .init(title: "Alarm feel", place: "Alarm", words: "buzz pattern strong soft hum taps vibration", route: .alarmFeel),
        .init(title: "Buzz length", place: "Alarm", words: "buzz for seconds how long", route: .alarm),
        .init(title: "iPhone alarm screen", place: "Alarm", words: "stop snooze sleep focus rings sound", route: .alarm),
        .init(title: "Double tap", place: "Taps and buzzes", words: "tap action mark moment shortcut", route: .taps),
        .init(title: "Buzzes during sessions", place: "Taps and buzzes", words: "breathing interval workout live vibrate haptic", route: .taps),
        .init(title: "Heart-rate ceiling", place: "Taps and buzzes", words: "buzz above max limit", route: .taps),
        .init(title: "Recording", place: "Strap", words: "continuous hrv power saving hourly sync raw", route: .recording),
        .init(title: "Connection", place: "Strap", words: "bluetooth pair scan disconnect reconnect signal strap name restart", route: .connection),
        // LOCAL PATCH 209: the homes since one-place.html.
        .init(title: "Devices", place: "Connection", words: "strap watch chest ring add pair forget merge remove", route: .connection),
        .init(title: "Steps from", place: "Sources", words: "which device data comes from steps source strap phone", route: .sources),
        .init(title: "Values by source", place: "Sources", words: "which device data comes from", route: .sources),
        .init(title: "Calibrate calories against Apple Watch", place: "Sources › Apple Health", words: "calories kcal active energy calibration watch learn", route: .appleHealth),   // LOCAL PATCH (Kern 1.1.12)
        .init(title: "Step correction", place: "Sources", words: "steps count correction calibration estimate motion", route: .sources),   // LOCAL PATCH (Kern 1.1.12)
        .init(title: "Heart-rate sharing", place: "Connection", words: "broadcast gym machine treadmill bike zwift watch", route: .stepsSharing),
        .init(title: "Profile", place: "You", words: "height weight age born sex max heart rate zones", route: .profile),
        .init(title: "Weight", place: "Profile", words: "weigh-in kg scale log", route: .weight),   // LOCAL PATCH 213: Body is its home
        .init(title: "Energy plan", place: "You", words: "calories kcal goal deficit surplus intake formula", route: .energyPlan),
        .init(title: "Sleep tracking", place: "You", words: "phone use awake night hours kern closed reminder", route: .sleepTracking),
        .init(title: "Bedtime reminder", place: "Sleep tracking", words: "wind down bed notification", route: .sleepTracking),
        .init(title: "Falling asleep", place: "Sleep tracking", words: "restless sensitivity movement fell asleep onset start find my setting test", route: .fallingAsleep),   // LOCAL PATCH (Kern 1.1.3)
        .init(title: "Ask about last night", place: "Sleep tracking", words: "morning question bed wake time right", route: .sleepTracking),
        .init(title: "Goals", place: "Strain › Goals", words: "move exercise stand ring step goal target weekly monthly long-term daily habit review badges", route: .ringGoals),   // LOCAL PATCH 214
        .init(title: "Goal settings", place: "You", words: "number of goals rest days badges streak notifications", route: .goals),
        .init(title: "Training", place: "You", words: "sets rest timer weights guided equipment workouts strength", route: .trainingSettings),
        .init(title: "Battery saving", place: "Battery", words: "low power sync battery drain saving background quiet apple health observers", route: .battery),   // LOCAL PATCH (Kern 1.1.3)
        .init(title: "Strain target", place: "You", words: "effort target personal formula goal ways steps experimental charge", route: .strainTarget),   // LOCAL PATCH (Kern 1.1.3)
        .init(title: "Calculations", place: "Scores and calculations", words: "day starts hrv window sleep stages wake check method", route: .calculations),
        .init(title: "How the scores are made", place: "Scores and calculations", words: "charge strain effort rest explained guide", route: .scoringGuide),
        .init(title: "Repair scores", place: "Scores and calculations", words: "recalculate reanalyse reset baseline rebuild", route: .repairScores),
        .init(title: "Apple Health", place: "Sources", words: "healthkit import history permissions write energy steps sync", route: .appleHealth),
        .init(title: "Export for Shortcuts", place: "Apple Health", words: "shortcuts sideload noop_sync file", route: .appleHealth),
        .init(title: "What Kern reads and writes", place: "Apple Health", words: "status last read write types", route: .healthStatus),
        .init(title: "All metrics", place: "Apple Health", words: "every reading history metric", route: .metrics),
        .init(title: "Dashboard and server backup", place: "Backup and dashboard", words: "sync server token dashboard", route: .backup),
        .init(title: "Backup on this phone", place: "Backup and dashboard", words: "folder daily restore icloud", route: .backup),
        .init(title: "Export or import one file", place: "Backup and dashboard", words: "noopbak csv export import move phone", route: .backup),
        .init(title: "Sources", place: "Your data", words: "whoop export csv file mi band oura fitbit garmin hevy workout import", route: .sources),
        .init(title: "Storage", place: "Sources", words: "space disk clean up size", route: .storage),
        .init(title: "Notifications", place: "App", words: "alerts morning question live activity lock screen illness sitting", route: .notifications),
        .init(title: "Units and language", place: "App", words: "km miles kg celsius week starts strain effort scale language", route: .units),
        .init(title: "Home screen", place: "App", words: "home sections order tiles widgets layout customise customize edit hide show", route: .homeScreen),   // LOCAL PATCH (Kern 1.1.0)
        .init(title: "Weather sky", place: "Home screen", words: "weather sky location open-meteo background", route: .homeScreen),
        .init(title: "Tab bar", place: "App", words: "tabs bottom bar navigation pages order workouts trends body add plus", route: .tabBar),
        .init(title: "ECG readings", place: "Experiments", words: "ecg heart rhythm experiment", route: .experiments),
        .init(title: "Strap experiments", place: "Experiments", words: "unfinished features optical flags", route: .strapExperiments),
        .init(title: "Food and coach", place: "Experiments", words: "optional extra areas logging ai coach show hide", route: .experiments),
        .init(title: "Guides", place: "Help", words: "how kern works explained apple watch strap", route: .guides),
        .init(title: "Diagnostics", place: "Help", words: "raw sensor export csv bug report this iphone sideload expires", route: .help),   // LOCAL PATCH (Kern 1.1.1)
        .init(title: "Test Centre", place: "Help", words: "strap log tests export probes connection diagnostics", route: .testCentre),
        .init(title: "Console", place: "Help › Test Centre", words: "strap log console live lines debug", route: .console),
        .init(title: "Siri and Shortcuts", place: "Help", words: "siri shortcuts voice back tap automation", route: .siri),
        .init(title: "About", place: "App", words: "build version patch acknowledgements what's new", route: .about),
        .init(title: "Version and source", place: "About", words: "version build source github noop ryanbr credits", route: .updatesAndSource)
    ]

    /// Every word of the query must be in the entry. At most eight, in the list's order.
    static func search(_ query: String) -> [Entry] {
        let words = query.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        guard !words.isEmpty else { return [] }
        return Array(entries.filter { entry in
            let text = (entry.title + " " + entry.place + " " + entry.words).lowercased()
            return words.allSatisfy { text.contains($0) }
        }.prefix(8))
    }
}

// MARK: - Alarm

// LOCAL PATCH 76: the alarm on one page.
// LOCAL PATCH 209: the one alarm page. The alarm button in Home's top bar and Browse's Alarm row open this page
// (the top bar as a sheet where it has no stack to push on), not a second editor of their own. From that
// editor it took the next alarm as the page's figure; every control it had was already here.
struct KernAlarmSettingsView: View {
    // LOCAL PATCH (Kern 1.1.5): read, not watched. It publishes with every heartbeat and nothing here shows that (KernWatch).
    private var model: AppModel { KernWatched.model }
    // LOCAL PATCH (Kern 1.1.5): redraws when what it shows changes, not with every heartbeat (KernWatch).
    @StateObject private var liveWatch = KernWatched.live { [$0.bonded] }
    private var live: LiveState { liveWatch.object }
    @AppStorage(StatementAlarm.buzzSecondsKey) private var buzzSeconds = StatementAlarm.defaultBuzzSeconds
    @AppStorage(AlarmActions.wakeFeelKey) private var wakeFeel = WakeFeel.strong.rawValue
    @AppStorage(KernPhoneAlarm.enabledKey) private var phoneAlarm = true
    @AppStorage(KernPhoneAlarm.soundKey) private var phoneAlarmSound = false
    @State private var phoneAlarmNote: String?
    @State private var tryingFeel = false

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Alarm", subtitle: "")
            KernNightAlarmHero()   // LOCAL PATCH 209: from the editor sheet
            HealthAlarmScheduleCards(compact: true)
            StatementSectionLabel(text: "On the strap")
            StatementCard {
                KernSettingsLink(KernSettingsRoute.alarmFeel, "Feel", value: KernAlarmFeelView.name(wakeFeel))
                StatementRule()
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Buzz for").font(.kern(.body))
                        Text("Applies from the next time the alarm is set on the strap")
                            .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                    }
                    Spacer(minLength: 8)
                    Picker("Alarm buzz length", selection: $buzzSeconds) {
                        ForEach(StatementAlarm.buzzChoices, id: \.self) { Text("\($0) s").tag($0) }
                    }
                    .labelsHidden()
                    .tint(Statement.text)
                }
                .padding(.vertical, 6)
                .onChange(of: buzzSeconds) { _, _ in model.applySmartAlarm() }
                StatementRule()
                Button {
                    tryingFeel = true
                    let seconds = Double(AlarmActions.buzzSeconds())
                    model.ble.armStrapAlarm(at: Date().addingTimeInterval(8))
                    // The test used the alarm's own slot, so the real alarm is set again once it has played.
                    DispatchQueue.main.asyncAfter(deadline: .now() + seconds + 20) {
                        tryingFeel = false
                        model.applySmartAlarm()
                    }
                } label: {
                    // LOCAL PATCH 193: with the strap out of reach this said "Buzzing in a few seconds" and
                    // nothing came; it is off then and says why.
                    VStack(alignment: .leading, spacing: 1) {
                        Text(tryingFeel ? "Buzzing in a few seconds. Stop it with a double tap on the strap." : "Try it now")
                            .font(.kern(.body)).foregroundStyle(live.bonded ? Statement.text : Statement.dim)
                        if !live.bonded {
                            Text("Strap not connected").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .disabled(tryingFeel || !live.bonded)
                .padding(.vertical, 6)
            }
            StatementSectionLabel(text: "On the iPhone")
            StatementCard {
                Toggle(isOn: $phoneAlarm) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Show on the iPhone's alarm screen").font(.kern(.body))
                        Text(phoneAlarmNote ?? "A full-screen Stop and Snooze when the strap alarm goes off, through Sleep Focus")
                            .font(.kern(.footnote)).foregroundStyle(phoneAlarmNote == nil ? Statement.dim : Statement.heart)
                    }
                }
                .tint(Statement.good).padding(.vertical, 6)
                .onChange(of: phoneAlarm) { _, on in
                    Task {
                        phoneAlarmNote = on ? await KernPhoneAlarm.requestAccess() : nil
                        model.applySmartAlarm()
                    }
                }
                if phoneAlarm {
                    StatementRule()
                    KernSettingsToggle(title: "iPhone rings too",
                                       detail: "Off: the strap wakes you and the iPhone only shows the buttons", isOn: $phoneAlarmSound)
                        .onChange(of: phoneAlarmSound) { _, _ in model.applySmartAlarm() }
                }
            }
            KernSettingsNote(text: "Stop the buzz with a double tap on the strap, or with Stop on the iPhone. The bedtime reminder is under Sleep tracking.")
        }
        .kernPage("Alarm")
    }
}

struct KernAlarmFeelView: View {
    // LOCAL PATCH (Kern 1.1.5): read, not watched. It publishes with every heartbeat and nothing here shows that (KernWatch).
    private var model: AppModel { KernWatched.model }
    // LOCAL PATCH (Kern 1.1.5): redraws when what it shows changes, not with every heartbeat (KernWatch).
    @StateObject private var liveWatch = KernWatched.live { [$0.bonded] }
    private var live: LiveState { liveWatch.object }
    @AppStorage(AlarmActions.wakeFeelKey) private var wakeFeel = WakeFeel.strong.rawValue

    static let feels: [(WakeFeel, String, String)] = [
        (.strong, "Strong", "The usual buzz at full strength, for the whole buzz length"),
        (.buildUp, "Builds up", "The usual buzz, starting low and rising"),
        (.brief, "Brief", "The usual buzz, four rounds and then quiet"),
        (.soft, "Soft, builds up", "A weaker buzz with a one second gap, rising"),
        (.lightPulses, "Light pulses", "The weakest buzz, one a second"),
        (.lowHum, "Low hum", "A smooth hum instead of a buzz"),
        (.slowSwell, "Slow swell", "Rises gently to half strength, then a gap"),
        (.twoTaps, "Two taps", "A double tap, then a gap"),
        // LOCAL PATCH 241: gentler wakes
        (.faintHum, "Faint hum", "The faintest hum, growing slowly over the rounds"),
        (.risingHum, "Rising hum", "A hum that rises from very faint to medium in each round, and grows"),
        (.wave, "Wave", "A slow swell from nothing to full, then a second's rest"),
        (.heartbeat, "Heartbeat", "Two soft beats and a rest, growing slowly")
    ]

    static func name(_ raw: String) -> String { feels.first(where: { $0.0.rawValue == raw })?.1 ?? "Strong" }

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Alarm feel", subtitle: "")
            StatementCard {
                // LOCAL PATCH 193: Try did nothing, and said nothing, with the strap out of reach.
                Text(live.bonded ? "Tap a name to use it for the alarm. Try plays it on the strap now, three rounds."
                                 : "Tap a name to use it for the alarm. Try needs the strap connected.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 6)
                ForEach(Self.feels, id: \.0) { feel, name, note in
                    HStack(spacing: 10) {
                        Button {
                            wakeFeel = feel.rawValue
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: wakeFeel == feel.rawValue ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(wakeFeel == feel.rawValue ? Statement.text : Statement.dim)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(name).font(.kern(.body)).foregroundStyle(Statement.text)
                                    Text(note).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                                }
                                Spacer(minLength: 0)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.kernPlain)
                        .accessibilityAddTraits(wakeFeel == feel.rawValue ? .isSelected : [])
                        Button("Try") { model.ble.tryWakeFeel(feel) }
                            .buttonStyle(.bordered)
                            .tint(Statement.text)
                            .disabled(!live.bonded)
                            .accessibilityLabel("Try \(name)")
                    }
                    .padding(.vertical, 5)
                }
                .onChange(of: wakeFeel) { _, _ in model.applySmartAlarm() }
            }
        }
        .kernPage("Alarm feel")
    }
}

// MARK: - Sleep tracking

/// What counts as the night and what Kern says around it. These switches sat at the foot of the Alarm page.
struct KernSleepTrackingSettingsView: View {
    // LOCAL PATCH (Kern 1.1.5): read, not watched. It publishes with every heartbeat and nothing here shows that (KernWatch).
    private var model: AppModel { KernWatched.model }
    // LOCAL PATCH 157: one bedtime reminder, Kern's (`KernBedtime`), the same switch as on the Tonight card.
    @AppStorage(KernBedtime.reminderKey) private var windDownOn = false
    @State private var windDownDenied = false
    @AppStorage(KernPhoneUse.enabledKey) private var phoneUse = true
    @AppStorage(KernPhoneUse.fromKey) private var phoneUseFrom = KernPhoneUse.defaultFrom
    @AppStorage(KernPhoneUse.toKey) private var phoneUseTo = KernPhoneUse.defaultTo
    @AppStorage(KernAliveReminder.enabledKey) private var aliveReminder = true   // LOCAL PATCH 89
    @AppStorage(KernMorningQuestion.enabledKey) private var morningQuestion = true   // LOCAL PATCH 209: from Notifications

    /// Minutes since midnight as a time of day for a picker.
    private func minutesBinding(_ minutes: Binding<Int>) -> Binding<Date> {
        Binding(
            get: { Calendar.current.date(bySettingHour: minutes.wrappedValue / 60, minute: minutes.wrappedValue % 60,
                                         second: 0, of: Date()) ?? Date() },
            set: {
                let parts = Calendar.current.dateComponents([.hour, .minute], from: $0)
                minutes.wrappedValue = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            })
    }

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Sleep tracking", subtitle: "")
            // LOCAL PATCH 88: time on the phone at night counts as awake (`KernPhoneUse`, `PhoneUse`).
            StatementSectionLabel(text: "At night")
            StatementCard {
                KernSettingsToggle(title: "Phone use counts as awake",
                                   detail: "While the iPhone is unlocked at night, you are not asleep", isOn: $phoneUse)
                StatementRule()
                KernSettingsToggle(title: "Remind me when Kern is closed",
                                   detail: "A silent notice when Kern has stopped tracking, so you can open it again", isOn: $aliveReminder)
                    .onChange(of: aliveReminder) { _, _ in KernAliveReminder.bump() }
                if phoneUse || aliveReminder {
                    StatementRule()
                    DatePicker("Night from", selection: minutesBinding($phoneUseFrom), displayedComponents: .hourAndMinute)
                        .padding(.vertical, 4)
                        .onChange(of: phoneUseFrom) { _, _ in KernAliveReminder.bump() }
                    StatementRule()
                    DatePicker("Until", selection: minutesBinding($phoneUseTo), displayedComponents: .hourAndMinute)
                        .padding(.vertical, 4)
                        .onChange(of: phoneUseTo) { _, _ in KernAliveReminder.bump() }
                }
            }
            KernSettingsNote(text: "Both work only in these night hours; lock and unlock times stay on this phone. A Kern closed in the daytime is caught half an hour after the night starts.")
            // LOCAL PATCH (Kern 1.1.3): how restless a sleeper is, and the test that finds it (`KernOnsetSetting`).
            StatementSectionLabel(text: "Falling asleep")
            StatementCard {
                KernSettingsLink(KernSettingsRoute.fallingAsleep, "Falling asleep",
                                 detail: "How big a movement early in the night means you were still awake",
                                 value: kernOnsetName(KernOnsetSetting.multiple))
            }
            // LOCAL PATCH 157: this switch was the original wind-down nudge (patch 111) while Kern's own "Bedtime
            // at" reminder had its switch on the Tonight card, so turning this off left the other firing. There is
            // one reminder now, Kern's, worked back from the alarm and tonight's need; this switch and the Tonight
            // card's are the same setting.
            StatementSectionLabel(text: "Before bed")
            StatementCard {
                KernSettingsToggle(title: "Bedtime reminder",
                                   detail: windDownOn ? "\(BedtimePlan.reminderLeadMinutes) minutes before tonight's bedtime"
                                       : "Off, no bedtime notifications",
                                   isOn: $windDownOn)
                    .onChange(of: windDownOn) { _, on in
                        Task {
                            if on, !(await KernBedtime.allowNotifications()) {
                                windDownOn = false
                                windDownDenied = true
                                return
                            }
                            windDownDenied = false
                            // LOCAL PATCH 181: on books tonight's reminder straight away, not at the next Sleep tab visit.
                            if on { KernBedtime.rescheduleFromStored(model: model) } else { KernBedtime.cancel() }
                        }
                    }
                if windDownDenied {
                    Text("Notifications for Kern are off. Turn them on in iPhone Settings › Notifications › Kern to get the reminder.")
                        .font(.kern(.footnote)).foregroundStyle(Statement.heart)
                        .fixedSize(horizontal: false, vertical: true).padding(.bottom, 8)
                }
            }
            KernSettingsNote(text: "Timed back from your next alarm and tonight's sleep need, the bedtime on the Sleep tab. Your strap alarm is what wakes you.")
            // LOCAL PATCH 209: the morning question's one home (it was under Notifications), so every sleep
            // setting is on this page, which the ⋯ of the Sleep page opens.
            StatementSectionLabel(text: "In the morning")
            StatementCard {
                KernSettingsToggle(title: "Ask about last night",
                                   detail: "Once each morning, when you first unlock: were bed and wake time right? Your answers teach Kern your nights",
                                   isOn: $morningQuestion)
                // LOCAL PATCH 235: only in a build with a share key (the friend build).
                if KernSleepSharing.available {
                    StatementRule()
                    KernSleepSharingRow()
                }
            }
            StatementCard {
                KernSettingsLink(KernSettingsRoute.calculations, "Sleep stage method and wake check",
                                 detail: "Under Scores and calculations › Calculations")
            }
        }
        .kernPage("Sleep tracking")
    }
}

// MARK: - Scores and calculations

struct KernScoresSettingsView: View {
    var body: some View {
        StatementScreen {
            StatementHeader(title: "Scores and calculations", subtitle: "")
            StatementCard {
                KernSettingsLink(KernSettingsRoute.calculations, "Calculations",
                                 detail: "When a day starts, HRV window, sleep stage method, wake check")   // LOCAL PATCH 107
                StatementRule()
                KernSettingsLink(KernSettingsRoute.scoringGuide, "How the scores are made", detail: "Charge, Strain and Rest explained")
                StatementRule()
                KernSettingsLink(KernSettingsRoute.repairScores, "Repair scores",
                                 detail: "Work the scores out again, or reset your baseline")   // LOCAL PATCH 107
            }
            KernSettingsNote(text: "Each figure in the app also has an information mark that opens how that one figure was worked out.")
        }
        .kernPage("Scores and calculations")
    }
}

// MARK: - Backup and dashboard

/// LOCAL PATCH 209: one page for backing up, the same from Browse and from Settings. It was a chooser of two
/// rows, one of which Browse skipped, with the one-file export behind an original card and the original
/// Backup & Sync page behind that. Now: your server, the folder on this phone, and one file, in that order.
struct KernBackupSettingsView: View {
    @State private var backup = KernBackupState()

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Backup and dashboard", subtitle: backup.warn ? "Nothing backs up your data yet" : "")
            KernServerBackupSection()
            KernReportAlertsCard()   // LOCAL PATCH (Kern 1.1.5)
            KernPhoneBackupSection()
            KernBackupFileSection()
        }
        .kernPage("Backup and dashboard")
        .onAppear { backup = KernBackupState() }
    }
}

/// LOCAL PATCH (Kern 1.1.5): the switch for "New report" notifications, only where this phone syncs to a dashboard.
private struct KernReportAlertsCard: View {
    @AppStorage(KernReportAlerts.enabledKey) private var on = true

    var body: some View {
        if KernSync.configured {
            StatementCard {
                KernSettingsToggle(title: "New reports",
                                   detail: "A notification when someone sends a report to this dashboard, seen at the next sync",
                                   isOn: $on)
            }
        }
    }
}

// MARK: - Experiments and extra areas

/// LOCAL PATCH 209: the experiments, and the two areas that are still optional (food, the AI coach). Training
/// and strength left: their pages are the Workouts page, their settings the Training row of Settings and the
/// ⋯ of Workouts. Goals left for the Energy page.
struct KernExperimentsSettingsView: View {
    // LOCAL PATCH (Kern 1.1.4): only an action uses the model, so it is not observed (its `bpm` publishes every
    // beat, which rebuilt this page the whole time it was open).
    @AppStorage(PuffinExperiment.ecgKey) private var ecgReadings = true
    @AppStorage(StatementAreas.foodKey) private var showFood = false
    @AppStorage(CoachFeaturePrefs.enabledKey) private var showCoach = false

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Experiments", subtitle: "")   // LOCAL PATCH 209
            StatementSectionLabel(text: "Experiments")
            StatementCard {
                KernSettingsToggle(title: "ECG readings",
                                   detail: "Take one from the Heart page. Called an experiment because only the strap's own app is approved for it",   // LOCAL PATCH 231: no brand name on screen
                                   isOn: $ecgReadings)
                    .onChange(of: ecgReadings) { _, on in if !on { AppModel.shared?.ecgStopCapture(reportsResult: false) } }
                StatementRule()
                KernSettingsLink(KernSettingsRoute.strapExperiments, "Strap experiments",
                                 detail: "Unfinished features for this strap, each off until you turn it on")   // LOCAL PATCH 115; 214
            }
            StatementSectionLabel(text: "Optional areas")   // LOCAL PATCH (Kern 1.1.1)
            StatementCard {
                area("Food logging", $showFood, ForgeRoute.food)
                StatementRule()
                area("AI coach", $showCoach, MoreDestination.coach)
            }
            KernSettingsNote(text: "Parts of the original app that are off unless you want them. A hidden area keeps everything it stored. Turning one on shows its row here. Workouts and their settings are on the Strain page.")
            if showCoach {
                StatementCard {
                    KernSettingsLink(MoreDestination.settingsPage(.coach), "Coach settings", detail: "Provider, model and memory")
                }
            }
        }
        .kernPage("Experiments")
    }

    @ViewBuilder
    private func area<Value: Hashable>(_ title: String, _ isOn: Binding<Bool>, _ value: Value) -> some View {
        Toggle(title, isOn: isOn).tint(Statement.good).padding(.vertical, 6)
        if isOn.wrappedValue {
            StatementRule()
            KernSettingsLink(value, "Open \(title.lowercased())")
        }
    }
}

// MARK: - Help and diagnostics

struct KernHelpSettingsView: View {
    var body: some View {
        StatementScreen {
            // LOCAL PATCH (Kern 1.1.1): one Help page. Diagnostics' export, this iPhone and Test Centre are on it,
            // not two rows away behind "Diagnostics".
            StatementHeader(title: "Help", subtitle: "")
            StatementSectionLabel(text: "Learn")
            StatementCard {
                KernSettingsLink(KernSettingsRoute.guides, "Guides",
                                 detail: "How Kern works, the scores, Apple Watch data, each strap")   // LOCAL PATCH 104
                StatementRule()
                // LOCAL PATCH 209: Siri and Shortcuts in Kern's look, no longer behind "Show its pages".
                KernSettingsLink(KernSettingsRoute.siri, "Siri and Shortcuts", detail: "What Kern answers to, and your own Shortcuts")
            }
            KernSettingsNote(text: "Widgets: Today, Energy, Sleep and Heart. Add them from the Home Screen: hold an empty spot, tap Edit, Add Widget, Kern.")
            KernDiagnosticsSections(testCentre: true)
            // LOCAL PATCH 209: "The original app" and its "Show its pages" switch are gone. Siri and Shortcuts is
            // Kern's page above, Export through Shortcuts is on Apple Health, what each strap can do is in Guides;
            // their look and the original Today and Trends set only pages this build no longer shows.
        }
        .kernPage("Help")
    }
}

/// The alarm's buzz length, kept here so the settings row and the arm command read one value.
enum StatementAlarm {
    static let buzzSecondsKey = AlarmActions.buzzSecondsKey
    static let defaultBuzzSeconds = 30
    /// The strap accepts 30 to 120 seconds for this pattern (docs/PROTOCOL_ALARMS.md).
    static let buzzChoices = [30, 45, 60, 90, 120]
}

/// Apple Health in one place: whether NOOP can use it, when it last read and wrote, whether the last
/// run failed, and what moves in each direction.
struct StatementHealthStatusView: View {
    @EnvironmentObject private var health: HealthKitBridge

    private static let reads = ["Heart rate, resting heart rate, HRV", "Blood oxygen, breathing rate, body temperature",
                                "Steps, distance, active and resting energy", "Sleep", "Workouts and routes",
                                "Weight, body fat, lean mass, waist", "Water, food energy and nutrients", "VO2 max"]
    private static let writes = ["Resting heart rate, HRV (as SDNN), blood oxygen, breathing rate",
                                 "Heart rate by the minute and heartbeat series", "Sleep stages",
                                 "Workouts with active energy and distance", "Weight and waist, if you log them",
                                 "Food, only while food logging writes to Health"]

    var body: some View {
        StatementScreen {
            StatementHeader(title: "What Kern reads and writes", subtitle: "Apple Health")   // LOCAL PATCH 184, 193
            StatementCard {
                StatementRow(label: "Access", value: accessText)
                StatementRule()
                StatementRow(label: "Last read", detail: health.syncing ? "Reading now" : nil,
                             value: health.lastSync.map(stamp) ?? "Not since the app opened")
                StatementRule()
                StatementRow(label: "Full history import",
                             detail: health.fullHistoryImporting ? "Importing now" : nil,
                             value: health.lastFullHistoryImport.map(stamp) ?? "Not since the app opened")
                StatementRule()
                StatementRow(label: "Last write", value: health.lastWritebackReport.map { stamp($0.completedAt) } ?? "Not since the app opened")
            }
            if let error = health.lastError {
                StatementCard {
                    Text("The last run failed").font(.kern(.body, .semibold)).foregroundStyle(Statement.heart)
                    Text(error).font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.top, 2)
                }
            }
            Text("These times are kept only while the app is open. After a restart they read \"not since the app opened\" until the next run.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 16)

            if let report = health.lastWritebackReport, !report.entries.isEmpty {
                StatementSectionLabel(text: "What the last write did")
                StatementCard {
                    ForEach(Array(report.entries.enumerated()), id: \.element.id) { index, entry in
                        if index > 0 { StatementRule() }
                        StatementRow(label: entry.id, detail: entry.detail,
                                     value: "\(entry.count)", unit: "\(entry.authorizedTypes)/\(entry.totalTypes) allowed")
                    }
                }
            }

            StatementSectionLabel(text: "Kern reads")
            StatementCard { list(Self.reads) }
            StatementSectionLabel(text: "Kern writes")
            StatementCard { list(Self.writes) }
            Text("Wrist temperature is never written: Apple reserves it for Apple Watch. Kern can only delete samples it wrote itself.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 16)

            StatementCard {
                Label("Do not use \"Rebuild HRV history in Apple Health\"", systemImage: "exclamationmark.triangle.fill")
                    .font(.kern(.body, .semibold)).foregroundStyle(Statement.heart)
                Text("In this build the rebuild and the nightly write use different labels for the same night, so the rebuild leaves two HRV samples per night in Apple Health. The fix is upstream pull request 55 and is not in this build yet.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.top, 4)
                if health.hrvRepairRunning {
                    Text("A rebuild is running now.").font(.kern(.footnote, .semibold)).foregroundStyle(Statement.heart).padding(.top, 4)
                }
            }
            // LOCAL PATCH 193: the row back to "Apple Health settings" is gone; this page is opened from there.
        }
        .kernPage("What Kern reads and writes")   // LOCAL PATCH 184: one page title, in the page
    }

    private var accessText: String {
        switch health.auth {
        case .authorized: return "Allowed"
        case .denied: return "Denied"
        case .unavailable: return "Not available"
        case .entitlementMissing: return "Build has no Health access"
        case .unknown: return "Not asked yet"
        }
    }

    private func stamp(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }

    private func list(_ items: [String]) -> some View {
        ForEach(Array(items.enumerated()), id: \.offset) { index, item in
            if index > 0 { StatementRule() }
            Text(item).font(.kern(.body)).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// LOCAL PATCH (Kern 1.1.4): Settings' Battery row, a view of its own so only it redraws when the strap's
/// live state moves, and only when the figure it shows changes.
private struct KernSettingsBatteryRow: View {
    @EnvironmentObject private var live: LiveState
    @State private var value: String?

    var body: some View {
        KernSettingsLink(KernSettingsRoute.battery, "Battery", symbol: "battery.75percent", tint: Statement.good, value: value)
            .onAppear { value = Self.value(live) }
            .onReceive(live.objectWillChange.receive(on: RunLoop.main)) { _ in
                let next = Self.value(live)
                if next != value { value = next }
            }
    }

    static func value(_ live: LiveState) -> String? {
        if live.connected, live.charging == true { return "Charging" }
        if let estimate = live.batteryEstimate {
            let hours = KernBattery.hoursLeft(estimate)   // LOCAL PATCH 169
            return hours < 48 ? "about \(Int(hours.rounded())) hours" : "about \(Int((hours / 24).rounded())) days"
        }
        return live.kernBatteryLevel.map { "\(Int($0.rounded())) %" }
    }
}
