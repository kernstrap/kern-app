import SwiftUI
import UserNotifications
import StrandAnalytics
import WhoopStore

// LOCAL PATCH (not upstream): tonight's bedtime, the week's sleep debt, and a reminder before bed.
// The arithmetic is `BedtimePlan`; this file reads the alarm and the nights, and shows the result.

@MainActor
enum KernBedtime {
    static let reminderKey = "local.bedtime.reminder"
    private static let ids = (0..<3).map { "kern-bedtime-\($0)" }

    struct Plan: Equatable {
        let bedtime: Date
        /// The alarm the bedtime was worked back from; nil when it is the average bedtime.
        let alarm: Date?
        /// LOCAL PATCH 131: minutes this bedtime was pulled earlier after low Charge mornings (0 = not moved).
        var earlierForCharge: Int = 0
    }

    /// LOCAL PATCH 131: one Charge per calendar day, oldest first, ending today (nil where a day has none), for
    /// `KernChargePlan.bedtimeEarlierMinutes`.
    static func recentCharges(_ days: [DailyMetric], now: Date = Date(), count: Int = 3) -> [Double?] {
        let byDay = Dictionary(days.map { ($0.day, $0.recovery) }, uniquingKeysWith: { a, _ in a })
        let calendar = Calendar.current
        return (0..<count).reversed().map { back in
            let date = calendar.date(byAdding: .day, value: -back, to: now) ?? now
            return byDay[Repository.logicalDayKey(date)] ?? nil
        }
    }

    /// LOCAL PATCH 131: tonight's plan (the first) pulled earlier after a run of low Charge mornings; the later
    /// nights are left alone, since tomorrow's Charge decides tomorrow's.
    static func applyingCharge(_ plans: [Plan], charges: [Double?]) -> [Plan] {
        let earlier = KernChargePlan.bedtimeEarlierMinutes(charges: charges)
        guard earlier > 0, var first = plans.first else { return plans }
        first = Plan(bedtime: first.bedtime.addingTimeInterval(-Double(earlier) * 60), alarm: first.alarm,
                     earlierForCharge: earlier)
        return [first] + plans.dropFirst()
    }

    /// The next three bedtimes: one per upcoming alarm, or the average bedtime on the next three days.
    static func upcoming(model: AppModel?, needMinutes: Double, averageBedtimeMinutes: Double?,
                         now: Date = Date()) -> [Plan] {
        var plans: [Plan] = []
        if let model, var alarm = alarmForBedtime(model: model, now: now) {
            for _ in 0..<3 {
                let bed = BedtimePlan.bedtime(beforeAlarm: Int(alarm.timeIntervalSince1970), needMinutes: needMinutes)
                plans.append(Plan(bedtime: Date(timeIntervalSince1970: TimeInterval(bed)), alarm: alarm))
                guard let next = model.scheduledAlarm(after: alarm.addingTimeInterval(1)) else { break }   // LOCAL PATCH 194
                alarm = next
            }
            return plans
        }
        guard let average = averageBedtimeMinutes else { return [] }
        var after = now
        for _ in 0..<3 {
            guard let next = AlarmActions.nextOccurrence(ofMinutes: Int(average.rounded()) % 1_440, after: after) else { break }
            plans.append(Plan(bedtime: next, alarm: nil))
            after = next
        }
        return plans
    }

    /// LOCAL PATCH 181: the alarm bedtimes are worked back from. A snooze is this morning's business; it hides
    /// the planned alarm until it fires, and without this tonight's bedtime fell back to the average.
    private static func alarmForBedtime(model: AppModel, now: Date) -> Date? {
        if let alarm = model.plannedAlarm(now: now) { return alarm }
        guard model.behavior.smartAlarmEnabled, AlarmActions.snoozeDate(now: now) != nil else { return nil }
        return model.scheduledAlarm(after: now)   // LOCAL PATCH 194
    }

    /// LOCAL PATCH 181: the night each pending reminder is for (its bedtime's day) and when it fires, and the
    /// nights already reminded. A reminder that has gone off is not booked again when the bedtime moves.
    private static let bookedKey = "local.bedtime.booked"
    private static let remindedKey = "local.bedtime.reminded"
    /// LOCAL PATCH 181: the last need and average bedtime the Sleep tab worked with, so the alarm and the
    /// Settings switch can book reminders without the Sleep tab on screen.
    private static let lastNeedKey = "local.bedtime.lastNeed"
    private static let lastAverageKey = "local.bedtime.lastAverage"
    /// LOCAL PATCH 181: what is booked now, so an unchanged plan (most alarm re-applies) touches nothing.
    private static let signatureKey = "local.bedtime.signature"
    /// LOCAL PATCH 181: the notification centre waits on its daemon; never on the main thread.
    private static let queue = DispatchQueue(label: "kern.bedtime.reminders", qos: .utility)

    /// LOCAL PATCH 181: books the reminders again from the last known need, after the alarm changed or the
    /// switch was turned on. Nothing known yet (the Sleep tab never opened) books nothing.
    static func rescheduleFromStored(model: AppModel?, now: Date = Date()) {
        let defaults = UserDefaults.standard
        let need = defaults.double(forKey: lastNeedKey)
        guard need > 0 else { if !defaults.bool(forKey: reminderKey) { cancel() }; return }
        let average = defaults.object(forKey: lastAverageKey) as? Double
        let plans = applyingCharge(upcoming(model: model, needMinutes: need, averageBedtimeMinutes: average, now: now),
                                   charges: recentCharges(model?.repo.days ?? [], now: now))
        reschedule(plans, needMinutes: need, averageBedtimeMinutes: average, now: now)
    }

    /// Replaces the pending reminders with ones for the bedtimes given. Off, it only removes them.
    static func reschedule(_ plans: [Plan], needMinutes: Double, averageBedtimeMinutes: Double? = nil,
                           now: Date = Date()) {
        let defaults = UserDefaults.standard
        // LOCAL PATCH 181: every write below only when the value changed, so the many callers (each alarm
        // re-apply, each Sleep tab load) do not wake every defaults observer.
        func put(_ value: Any, _ key: String) {
            if (defaults.object(forKey: key) as AnyObject?)?.isEqual(value) != true { defaults.set(value, forKey: key) }
        }
        put(needMinutes, lastNeedKey)
        if let averageBedtimeMinutes { put(averageBedtimeMinutes, lastAverageKey) }
        // Reminders booked earlier whose moment has passed have gone off: their nights are reminded.
        var reminded = defaults.stringArray(forKey: remindedKey) ?? []
        for (night, fire) in (defaults.dictionary(forKey: bookedKey) as? [String: Double] ?? [:])
            where fire <= now.timeIntervalSince1970 && !reminded.contains(night) {
            reminded.append(night)
        }
        reminded = Array(reminded.sorted().suffix(7))
        put(reminded, remindedKey)

        var booked: [String: Double] = [:]
        var requests: [UNNotificationRequest] = []
        if defaults.bool(forKey: reminderKey) {
            for (index, plan) in plans.prefix(ids.count).enumerated() {
                let fire = plan.bedtime.addingTimeInterval(-Double(BedtimePlan.reminderLeadMinutes) * 60)
                let night = Repository.logicalDayKey(plan.bedtime)
                guard fire > now, !reminded.contains(night) else { continue }
                booked[night] = fire.timeIntervalSince1970
                let content = UNMutableNotificationContent()
                content.title = "Bedtime at \(Statement.clock(plan.bedtime))"
                content.body = plan.alarm.map {
                    "In bed by then, you get your \(Statement.duration(minutes: needMinutes)) before the \(Statement.clock($0)) alarm."
                } ?? "That is your average bedtime."
                content.sound = .default
                let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
                requests.append(UNNotificationRequest(identifier: ids[index], content: content,
                                                      trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
            }
        }
        put(booked, bookedKey)
        let signature = requests.map { r -> String in
            let c = r.content
            let t = (r.trigger as? UNCalendarNotificationTrigger)?.dateComponents
            return "\(r.identifier)|\(t?.day ?? 0)-\(t?.hour ?? 0):\(t?.minute ?? 0)|\(c.title)|\(c.body)"
        }.joined(separator: "\n")
        guard defaults.string(forKey: signatureKey) != signature else { return }
        defaults.set(signature, forKey: signatureKey)
        let batch = KernSendable(requests), idList = ids
        queue.async {
            let center = UNUserNotificationCenter.current()
            center.removePendingNotificationRequests(withIdentifiers: idList)
            for request in batch.value { center.add(request) }
        }
    }

    /// LOCAL PATCH 157: removes every pending bedtime reminder.
    static func cancel() {
        // LOCAL PATCH 181: on the same queue as the booking, so a booking still in flight cannot come back.
        let idList = ids
        queue.async { UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: idList) }
        // LOCAL PATCH 181: a reminder taken away never went off; its night is not counted as reminded, and
        // the next booking is not skipped as unchanged.
        UserDefaults.standard.removeObject(forKey: bookedKey)
        UserDefaults.standard.removeObject(forKey: signatureKey)
    }

    /// LOCAL PATCH 157: the original wind-down nudge is retired in Kern; switched off once (its repeating
    /// notification lives in the notification centre and outlasts the app), so only Kern's reminder is left.
    static func retireWindDown() {
        let key = "local.bedtime.windDownRetired"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        WindDownNudge.setEnabled(false)
        // Both start off; the one switch in Settings (or on the Tonight card) turns Kern's back on.
        UserDefaults.standard.set(false, forKey: reminderKey)
        cancel()
        UserDefaults.standard.set(true, forKey: key)
    }

    /// Asks for notification access when the reminder is switched on. False when it was refused.
    static func allowNotifications() async -> Bool {
        let center = UNUserNotificationCenter.current()
        switch await center.notificationSettings().authorizationStatus {
        case .authorized, .provisional, .ephemeral: return true
        case .notDetermined: return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        default: return false
        }
    }
}

/// Tonight's bedtime, the week's debt and the reminder switch.
struct KernTonightCard: View {
    @EnvironmentObject private var repo: Repository
    @Environment(\.dashboardAppModel) private var appModel
    @ObservedObject private var sleepScore = KernSleepScore.shared
    @AppStorage(KernBedtime.reminderKey) private var reminder = false

    /// LOCAL PATCH: tonight's need (`KernNeed.tonight`); its debt part is the debt shown here.
    let need: KernSleepNeed.Breakdown
    private var needMinutes: Double { need.totalMin }

    @State private var refused = false
    @State private var how: StatementHow?

    private var average: Double? {
        let minutes = sleepScore.bedtimes.suffix(13).map { KernSleepScore.minutesOfDay($0.onset) }
        return minutes.count >= 3 ? AppleStyleSleepScore.circularMean(minutes) : nil
    }

    private var plans: [KernBedtime.Plan] {
        // LOCAL PATCH 131: earlier after low Charge mornings.
        KernBedtime.applyingCharge(
            KernBedtime.upcoming(model: appModel, needMinutes: needMinutes, averageBedtimeMinutes: average),
            charges: KernBedtime.recentCharges(repo.days))
    }

    /// LOCAL PATCH 191: short enough for a row. The need is the row above; it is not repeated here.
    private var bedtimeNote: String {
        guard let plan = plans.first else { return "Needs an alarm, or three nights in Apple Health" }
        // LOCAL PATCH 131: say why it moved.
        let moved = plan.earlierForCharge > 0 ? ", \(plan.earlierForCharge) min earlier after low Charge mornings" : ""
        guard let alarm = plan.alarm else { return "Your average bedtime\(moved). Set an alarm to plan around it." }
        return "\(BedtimePlan.fallAsleepMinutes) min to fall asleep before the \(Statement.clock(alarm)) alarm\(moved)"
    }

    /// LOCAL PATCH 191: the card in the page's compact rows under a heading with its icon. The debt lost its
    /// row: it is one of the parts named under the need ("+ 1 h 30 m owed"), and a tap on that row explains all
    /// of them.
    var body: some View {
        StatementCard {
            KernEyebrow(text: "Tonight", icon: "moon", tint: Statement.sleep).padding(.bottom, 3)
            Button { how = StatementHowBuilder.sleepNeed(need) } label: {
                KernRow(label: "Sleep need", detail: KernNeed.parts(need), stacked: true) {
                    HStack(spacing: 5) {
                        Text(Statement.duration(minutes: needMinutes)).font(.kern(.subheadline, .semibold)).monospacedDigit()
                        Image(systemName: "info.circle").font(.system(size: 10, weight: .semibold)).foregroundStyle(Statement.dim)
                    }
                }
            }
            .buttonStyle(.kernPlain)
            .accessibilityHint("How the need is calculated")
            StatementRule()
            KernRow(label: "Bedtime", detail: bedtimeNote, stacked: true, value: plans.first.map { Statement.clock($0.bedtime) } ?? "–")
                .accessibilityElement(children: .combine)
            StatementRule()
            Toggle(isOn: $reminder) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Bedtime reminder").font(.kern(.subheadline))
                    Text(refused ? "Notifications are off for Kern in Settings"
                         : "\(BedtimePlan.reminderLeadMinutes) minutes before bedtime")
                        .font(.kern(.caption)).foregroundStyle(refused ? Statement.heart : Statement.dim)
                }
            }
            .tint(Statement.good).padding(.vertical, 5)
        }
        .sheet(item: $how) { StatementHowSheet(how: $0) }
        .task(id: repo.refreshSeq) { await load() }
        .onChange(of: need) { _, _ in KernBedtime.reschedule(plans, needMinutes: needMinutes, averageBedtimeMinutes: average) }
        .onChange(of: reminder) { _, on in
            Task {
                if on, !(await KernBedtime.allowNotifications()) {
                    refused = true
                    reminder = false
                    return
                }
                refused = false
                KernBedtime.reschedule(plans, needMinutes: needMinutes, averageBedtimeMinutes: average)
            }
        }
    }

    private func load() async {
        await sleepScore.refresh()
        KernBedtime.reschedule(plans, needMinutes: needMinutes, averageBedtimeMinutes: average)
    }
}
