import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandTraining

// LOCAL PATCH 109 (not upstream): Goals settings in Kern's look. The same stored settings and calls as
// upstream's GoalsSettingsView: how many goals, rest days (refreshing goal tracking), daily step goal,
// goal notifications (asking for permission when one is turned on), badges and streaks with the streak
// itself, the Today invitation, the week bar and the explainer reset.

struct KernGoalsView: View {
    @AppStorage(GoalPrefs.longTermLimitKey) private var longTermLimit = GoalPrefs.defaultLongTermLimit
    @AppStorage(GoalPrefs.periodLimitKey) private var periodLimit = GoalPrefs.defaultPeriodLimit
    @AppStorage(GoalsTodaySection.inviteDismissedKey) private var inviteDismissed = false
    @AppStorage(GoalsWeekAccessory.enabledKey) private var weekBar = false
    @State private var restDays: Set<Int> = Set(TrainingPreferences.restWeekdays)
    @State private var notify: [GoalPrefs.NotificationKind: Bool] = [:]
    @State private var eventNotify: [GoalEventNotifier.Kind: Bool] = [:]
    @State private var motivationOn = GoalPrefs.motivationEnabled
    @State private var explainerReset = false
    @EnvironmentObject private var repo: Repository

    /// Upstream's day streak (#569): consecutive days with a Charge score.
    private var streak: (current: Int, longest: Int) {
        let days = repo.days
        let today = AnalyticsEngine.dayString(Int(Date().timeIntervalSince1970),
                                              offsetSec: TimeZone.current.secondsFromGMT())
        let s = StreakCalculator.streaks(dayKeys: days.map { $0.day },
                                         qualified: days.map { $0.recovery != nil },
                                         today: today)
        return (s.current, s.longest)
    }

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Goal settings", subtitle: "")   // LOCAL PATCH 184; 209: the day's goals are on Goals
            StatementSectionLabel(text: "How many goals")
            StatementCard {
                stepper(String(localized: "Long-term goals"), "\(longTermLimit)", value: $longTermLimit, in: GoalPrefs.longTermLimitRange)
                StatementRule()
                stepper(String(localized: "Weekly and monthly goals"), "\(periodLimit)", value: $periodLimit, in: GoalPrefs.periodLimitRange)
            }
            note("Home shows the three most important. Fewer goals are easier to keep.")

            StatementSectionLabel(text: "Rest days")
            StatementCard {
                RestDaysPicker(selection: $restDays)
                    .padding(.vertical, 12)
                    .onChange(of: restDays) { _, value in
                        TrainingPreferences.setRestWeekdays(Array(value))
                        Task { await GoalTrackingStore.shared.refresh(repo: repo) }
                    }
            }
            note("Training goals spread their pace over the other days. The week starts on the day set under Units and language.")

            // LOCAL PATCH 209: the step goal's one home is Goals on the Energy page (`KernRingGoalsPage`), the
            // page this one is opened from.

            StatementSectionLabel(text: "Notifications")
            StatementCard {
                let events = GoalEventNotifier.Kind.allCases
                let kinds = GoalPrefs.NotificationKind.allCases
                ForEach(Array(events.enumerated()), id: \.element) { index, kind in
                    if index > 0 { StatementRule() }
                    toggle(kind.label, Binding(
                        get: { eventNotify[kind] ?? GoalEventNotifier.isOn(kind) },
                        set: { on in
                            eventNotify[kind] = on
                            GoalEventNotifier.setOn(kind, on)
                            UserDefaults.standard.set(true, forKey: GoalEventNotifier.consentAskedKey)
                            if on { GoalNotifier.requestAuthorization() }
                        }))
                }
                ForEach(kinds) { kind in
                    StatementRule()
                    toggle(kind.label.localizedCatalogValue, Binding(
                        get: { notify[kind] ?? GoalPrefs.notifies(kind) },
                        set: { on in
                            notify[kind] = on
                            GoalPrefs.setNotifies(kind, on)
                            if on { GoalNotifier.requestAuthorization() }
                        }))
                }
            }
            note("Off by default. At most two goal notifications a day, never after 21:00 or during a workout. Quiet hours from Notifications apply.")

            StatementSectionLabel(text: "Motivation")
            StatementCard {
                toggle(String(localized: "Badges, streaks and records"), Binding(
                    get: { motivationOn },
                    set: { on in
                        motivationOn = on
                        UserDefaults.standard.set(on, forKey: GoalPrefs.motivationEnabledKey)
                        Task { await GoalTrackingStore.shared.refresh(repo: repo) }
                    }))
                StatementRule()
                let streak = streak
                StatementRow(label: String(localized: "Streak"),
                             detail: streak.longest == 1 ? String(localized: "Longest: 1 day") : String(localized: "Longest: \(streak.longest) days"),
                             value: streak.current == 1 ? String(localized: "1 day") : String(localized: "\(streak.current) days"))
            }
            note("A streak counts the days in a row with a Charge score. Badges and records are worked out on this phone from your own data.")

            StatementSectionLabel(text: "On screen")
            StatementCard {
                toggle(String(localized: "Goal invitation on Home"), Binding(get: { !inviteDismissed }, set: { inviteDismissed = !$0 }))
                if #available(iOS 26.1, *) {
                    StatementRule()
                    toggle(String(localized: "Week bar above the tab bar"), $weekBar)
                }
                StatementRule()
                Button {
                    UserDefaults.standard.set(false, forKey: GoalPrefs.introSeenKey)
                    explainerReset = true
                } label: {
                    HStack {
                        Text(explainerReset ? "The explainer shows next time" : "Show the explainer again")
                            .font(.kern(.body)).foregroundStyle(explainerReset ? Statement.dim : Statement.accent)
                        Spacer()
                    }
                    .frame(minHeight: 48).contentShape(Rectangle())
                }
                .buttonStyle(.kernPlain)
            }
        }
        .kernPage("Goal settings")   // LOCAL PATCH 209   // LOCAL PATCH 184: one page title, in the page
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 16)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func toggle(_ title: String, _ isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) { Text(title).font(.kern(.body)).foregroundStyle(Statement.text) }
            .tint(Statement.good)
            .frame(minHeight: 48)
    }

    private func stepper(_ title: String, _ value: String, value binding: Binding<Int>, in range: ClosedRange<Int>,
                         step: Int = 1) -> some View {
        Stepper(value: binding, in: range, step: step) {
            HStack {
                Text(title).font(.kern(.body)).foregroundStyle(Statement.text)
                Spacer()
                Text(value).font(.kern(.body).monospacedDigit()).foregroundStyle(Statement.dim)
            }
        }
        .frame(minHeight: 48)
    }
}
