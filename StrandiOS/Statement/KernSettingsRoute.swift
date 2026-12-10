import SwiftUI
import StrandDesign

// LOCAL PATCH 193 (not upstream): one way to open a page of Settings.
//
// Before this patch Settings opened its pages in three ways at once: a value on the stack's path, a flag
// (`navigationDestination(isPresented:)`) and a link that builds its page itself. A page opened by a flag is
// not on the path, so a value link inside it pushed its page underneath, to be found only on the way back,
// and after one such page later value links could be ignored. The same list was registered on the Settings
// sheet only, so a settings page reached from a tab (Battery from Today) had rows that led nowhere.
//
// Now every page of Settings is a case of `KernSettingsRoute`, every row that opens one is a
// `NavigationLink(value:)` (`KernSettingsLink`), and the list is registered once on every stack
// (`kernSettingsDestinations`). No settings page opens another by a flag or by building it in place.

/// A page of Settings.
///
/// LOCAL PATCH 209: one route per subject. Gone: `devices` (its list is a section of Connection),
/// `dataSources` (one Sources page, `sources`), `sync` and `backupOnPhone` (one Backup and dashboard page,
/// `backup`). New: `ringGoals` (the goals of the Energy page, the step goal among them) and `siri` (Siri and
/// Shortcuts in Kern's look).
enum KernSettingsRoute: Hashable {
    // Strap
    case battery, alarm, alarmFeel, taps, recording, connection, stepsSharing
    case device(String), strapExperiments
    // You
    case fallingAsleep   // LOCAL PATCH (Kern 1.1.3)
    case strainTarget, strainTargetWhy   // LOCAL PATCH (Kern 1.1.3)
    case profile, weight, energyPlan, sleepTracking, scores, calculations, repairScores, scoringGuide
    case goals, ringGoals, trainingSettings
    case strengthSharing   // LOCAL PATCH 227
    case sleepSharing   // LOCAL PATCH 235
    // Your data
    case appleHealth, healthStatus, metrics, backup, sources, storage
    // App
    case notifications, units, experiments, help, guides, diagnostics, testCentre, console, about, siri
    case updatesAndSource   // LOCAL PATCH 216: the original About card, as a Kern page
    case tabBar   // LOCAL PATCH 195
    case homeScreen   // LOCAL PATCH (Kern 1.1.0): Home your way
    /// A page of the original app, shown as it is.
    case original(KernOriginalPage)
    /// Cards of the original app's Settings, chosen and titled by the row that opens them.
    case originalSettings(title: String, sections: [SettingsSectionID])
}

/// The original app's pages Settings still reaches.
/// LOCAL PATCH 209: Apple Health, Data Sources, Backup & Sync and Shortcuts Export left; what they did is on
/// Kern's pages. `devices` stays for one row of the Test Centre (the research probes and the two-strap
/// comparison, which Kern has not rebuilt).
enum KernOriginalPage: Hashable {
    case devices, rawCollector, exerciseMedia, equipment, rawDonation
    case watchData, strapLimits, valuesBySource, miBand
}

extension KernSettingsRoute {
    @MainActor @ViewBuilder var page: some View {
        switch self {
        case .battery: KernBatteryView()
        case .alarm: KernAlarmSettingsView()
        case .alarmFeel: KernAlarmFeelView()
        case .taps: KernTapsView()
        case .recording: KernRecordingView()
        case .connection: KernConnectionView()
        case .stepsSharing: KernStepsSharingView()
        case .device(let id): KernDevicePage(deviceId: id)
        case .strapExperiments: KernStrapExperimentsView()
        case .profile: KernProfileView()
        case .weight: KernBodyView()   // LOCAL PATCH 213: weight's one home, with its weigh-ins (was the original Weight page)
        case .energyPlan: KernEnergyPlanView()
        case .sleepTracking: KernSleepTrackingSettingsView()
        case .fallingAsleep: KernFallingAsleepView()   // LOCAL PATCH (Kern 1.1.3)
        case .strainTarget: KernStrainTargetSettingsView()   // LOCAL PATCH (Kern 1.1.3)
        case .strainTargetWhy: KernStrainTargetWhyView()   // LOCAL PATCH (Kern 1.1.3)
        case .scores: KernScoresSettingsView()
        case .calculations: KernCalculationsView()
        case .repairScores: KernRepairScoresView()
        case .scoringGuide: KernHowScoresPage()   // LOCAL PATCH 216: Kern's page
        case .goals: KernGoalsView()   // the goal settings, a row of the goals home's ⋯ menu (LOCAL PATCH 214)
        case .ringGoals: KernRingGoalsPage()   // LOCAL PATCH 209; 214: the one goals home
        case .trainingSettings: KernTrainingSettingsView()
        case .strengthSharing: KernStrengthSharingView()   // LOCAL PATCH 227
        case .sleepSharing: KernSleepSharingView()   // LOCAL PATCH 235
        case .appleHealth: KernAppleHealthOptionsView()
        case .healthStatus: StatementHealthStatusView()
        case .metrics: HealthMetricsView()
        case .backup: KernBackupSettingsView()   // LOCAL PATCH 209: the one Backup and dashboard page
        case .sources: KernDataSourcesView()   // LOCAL PATCH 209: the one Sources page
        case .storage: KernStorageView()
        case .notifications: KernNotificationsView()
        case .units: KernUnitsView()
        case .tabBar: KernTabBarSettingsView()
        case .homeScreen: KernHomeEditHandoff()   // LOCAL PATCH (Kern 1.1.0; 1.1.1: Home edits itself)
        case .experiments: KernExperimentsSettingsView()
        case .help: KernHelpSettingsView()
        case .guides: KernGuidesView()
        case .diagnostics: KernDiagnosticsView()
        case .testCentre: KernTestCentreView()
        case .console: KernConsoleView()
        case .about: KernAboutView()
        case .siri: KernSiriView()   // LOCAL PATCH 209
        case .updatesAndSource: KernUpdatesAndSourceView()   // LOCAL PATCH 216
        case .original(let page): page.page
        case .originalSettings(let title, let sections):
            SettingsView(title: title, sections: sections)
                .kernForm()   // LOCAL PATCH 213: Kern's ground, type and accent (was the original grey)
                .navigationBarTitleDisplayMode(.inline)
        }
    }
}

extension KernSettingsRoute {
    /// LOCAL PATCH 218: Kern's page for one of the original Settings pages, where Kern has one that holds the same
    /// settings; nil where it has not (the original page opens then).
    static func forSettingsPage(_ page: SettingsPage) -> KernSettingsRoute? {
        switch page {
        case .profile: return .profile
        case .goals: return .goals
        case .strap: return .connection
        case .batteryRecording: return .recording
        case .training: return .trainingSettings
        case .notifications: return .notifications
        case .siri: return .siri
        case .languageUnits: return .units
        case .calculations: return .calculations
        case .dataBackup: return .backup
        case .help: return .help
        case .lab: return .experiments
        case .about: return .about
        // LOCAL PATCH 219: the last three that opened the original's. Strap Actions are the settings of Taps and
        // buzzes (`AutomationsView(scope: .strapActions)`: double tap, buzzes, the heart-rate ceiling, wear). The
        // original's Today & Trends (its Today cards) and Appearance (theme, sky, chart colours, motion) set
        // nothing Kern draws, which has one look; the bar's pages are what Kern lets the wearer arrange.
        case .strapActions: return .taps
        case .todayTrends, .appearance: return .tabBar
        // LOCAL PATCH 220: the original Project page (upstream's network roadmap) has no place in Kern;
        // its updates-and-source part lives on About.
        case .roadmap: return .about
        default: return nil
        }
    }
}

/// LOCAL PATCH 218: a Kern settings page as a view of its own, for a caller outside the main actor
/// (`MoreDestination.destination`).
struct KernSettingsPageHost: View {
    let route: KernSettingsRoute
    var body: some View { route.page }
}

extension KernOriginalPage {
    @MainActor @ViewBuilder var page: some View {
        switch self {
        // LOCAL PATCH 216: Kern's own pages for these.
        case .watchData: KernWatchDataPage()
        case .strapLimits: KernNoopLimitationsView()
        case .valuesBySource: KernFusedRecordHost()
        case .miBand: KernXiaomiBandView()
        case .exerciseMedia: KernExerciseMediaPage()   // LOCAL PATCH 215: Kern's own page
        case .equipment: KernEquipmentPage()   // LOCAL PATCH 215: Kern's own page
        default:
            Group {
                switch self {
                case .devices: DevicesView()   // the Test Centre's research probes, kept as they are
                case .rawCollector: RawDataCollectorView()   // a research tool
                case .rawDonation: RawDonationView()   // a research tool
                default: EmptyView()
                }
            }
            .kernForm()   // LOCAL PATCH 213: Kern's ground, type and accent (was the original grey)
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

/// A page a row builds itself, carried on the path. For the pages of the tabs (Browse's rows, a topic page's
/// "more" rows) that take what they show from the row: a night, a reading, a measure. Two values are the
/// same page when their names are, so the name carries whatever the page was built from.
struct KernPageRoute: Hashable {
    let id: String
    let page: @MainActor () -> AnyView

    static func == (a: KernPageRoute, b: KernPageRoute) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// A link to a page built in place that still goes on the stack's path. A plain `NavigationLink { page }`
/// pushes outside the path, and the rows of a page opened that way could be ignored.
struct KernPageLink<Label: View>: View {
    private let route: KernPageRoute
    private let label: Label

    init<Page: View>(_ id: String, @ViewBuilder page: @escaping @MainActor () -> Page, @ViewBuilder label: () -> Label) {
        route = KernPageRoute(id: id, page: { AnyView(page()) })
        self.label = label()
    }

    var body: some View {
        NavigationLink(value: route) { label }
    }
}

extension View {
    /// Registers Kern's pages on a stack: Settings' and the ones a row builds (LOCAL PATCH 246: Me is gone). Once per stack, on its root.
    func kernSettingsDestinations() -> some View {
        navigationDestination(for: KernSettingsRoute.self) { $0.page }
            .navigationDestination(for: KernPageRoute.self) { $0.page() }
    }
}

/// Pushes a value on the path of the stack the view is in, for a button that is not a link (a tile with an
/// action). Set by every stack that has a path; nil where there is none.
private struct KernPushKey: EnvironmentKey {
    static let defaultValue: ((any Hashable) -> Void)? = nil
}

extension EnvironmentValues {
    var kernPush: ((any Hashable) -> Void)? {
        get { self[KernPushKey.self] }
        set { self[KernPushKey.self] = newValue }
    }
}

extension View {
    /// Gives the pages of a stack `kernPush`, appending to that stack's path.
    func kernPush(onto path: Binding<NavigationPath>) -> some View {
        environment(\.kernPush, { value in
            func add<V: Hashable>(_ v: V) { path.wrappedValue.append(v) }
            add(value)
        })
    }
}

/// "About Apple Watch data", whose own button opens the watch set-up as a sheet over it.
/// LOCAL PATCH 216: both Kern's pages (the score guide's page is `KernHowScoresPage`).
private struct KernWatchDataPage: View {
    @State private var setup = false
    var body: some View {
        KernAppleWatchAboutView(onStartSetup: { setup = true })
            .sheet(isPresented: $setup) { KernAppleWatchSetupView(onClose: { setup = false }) }
    }
}

// MARK: - Rows

/// The words of a settings row: a name, a line under it, and what it is set to at the end.
struct KernSettingsRowLabel: View {
    let title: String
    var detail: String? = nil
    /// A filled mark before the name, as on the first page of Settings.
    var symbol: String? = nil
    var tint: Color = Statement.accent
    var value: String? = nil
    var warn = false
    var chevron = true

    var body: some View {
        HStack(spacing: 12) {
            if let symbol {
                RoundedRectangle(cornerRadius: KernRadius.small, style: .continuous).fill(tint).frame(width: 30, height: 30)
                    .overlay(Image(systemName: symbol).font(.kern(.footnote, .bold)).foregroundStyle(Statement.surface))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.kern(.body)).foregroundStyle(Statement.text)
                if let detail {
                    Text(detail).font(.kern(.footnote)).foregroundStyle(warn && value == nil ? Statement.heart : Statement.dim)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            if let value {
                Text(value).font(.kern(.subheadline)).foregroundStyle(warn ? Statement.heart : Statement.dim).lineLimit(1)
            }
            if chevron {
                Image(systemName: "chevron.right").font(.kern(.footnote, .semibold)).foregroundStyle(Statement.dim)
            }
        }
        .padding(.vertical, detail == nil ? 0 : 6)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

/// A row that opens a page. The value is on the stack's path, so the page opens where the row is, Back
/// returns to the row, and a second tap on the tab pops it.
struct KernSettingsLink<Value: Hashable>: View {
    let value: Value
    let title: String
    var detail: String? = nil
    var symbol: String? = nil
    var tint: Color = Statement.accent
    var trailing: String? = nil
    var warn = false

    init(_ value: Value, _ title: String, detail: String? = nil, symbol: String? = nil, tint: Color = Statement.accent,
         value trailing: String? = nil, warn: Bool = false) {
        self.value = value; self.title = title; self.detail = detail; self.symbol = symbol; self.tint = tint
        self.trailing = trailing; self.warn = warn
    }

    var body: some View {
        NavigationLink(value: value) {
            KernSettingsRowLabel(title: title, detail: detail, symbol: symbol, tint: tint, value: trailing, warn: warn)
        }
        .buttonStyle(.kernPlain)
    }
}

/// A switch with a line under its name.
struct KernSettingsToggle: View {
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

/// The small print under a card.
struct KernSettingsNote: View {
    let text: String
    var color: Color = Statement.dim
    var body: some View {
        Text(text).font(.kern(.footnote)).foregroundStyle(color).padding(.horizontal, 16)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - LOCAL PATCH 213: the original app's routes that Kern has a page for

/// The first-hop routes of the original app (`TabRoute`: a widget's link, an original page's row, the Log
/// sheet) that Kern has its own page for. `tabRouteDestinations` asks here first in Kern's look, so every way
/// to one of these subjects lands on its one home instead of the original page. Nil: the original page.
@MainActor
enum KernTabRoutes {
    static func page(_ route: TabRoute) -> AnyView? {
        switch route {
        case .metric(let key):
            return MetricCatalog.all.first(where: { $0.key == key }).map { AnyView(HealthMetricDetailView(metric: $0)) }
        case .metricSourced(let key, let source):
            return (MetricCatalog.metric(key: key, source: source) ?? MetricCatalog.all.first(where: { $0.key == key }))
                .map { AnyView(HealthMetricDetailView(metric: $0)) }
        case .metricExplorer: return AnyView(HealthMetricsView())
        case .workouts: return AnyView(KernWorkoutsView())
        case .dataSources: return AnyView(KernDataSourcesView())
        case .stress: return AnyView(StatementHeartView())
        case .sleep: return AnyView(StatementSleepView())
        case .health: return AnyView(StatementVitalsView())
        case .weight: return AnyView(KernBodyView())
        case .energy: return AnyView(StatementEnergyView())
        case .battery: return AnyView(KernBatteryView())
        case .trends: return AnyView(HealthTrendsView().kernPage("Trends"))
        // LOCAL PATCH 214: goals' one home, and one goal's page (the widget's goal) in Kern's ground over it.
        case .goals: return AnyView(KernRingGoalsPage())
        // LOCAL PATCH 214: the training analyses Kern has its own pages for (patch 210); a widget's or a link's
        // route to them opened the original pages.
        case .strength: return AnyView(KernStrengthPage())
        case .cardio: return AnyView(KernCardioPage())
        case .trainingLoad: return AnyView(KernTrainingLoadPage())
        case .periodGoal(let id): return AnyView(KernPeriodGoalDetailView(goalId: id))   // LOCAL PATCH 216: Kern's page
        default: return nil
        }
    }
}
