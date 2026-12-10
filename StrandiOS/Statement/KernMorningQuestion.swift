import UIKit
import UserNotifications
import StrandAnalytics
import StrandCore
import WhoopStore
import WhoopProtocol

// LOCAL PATCH 160 (not upstream): the morning question.
//
// Once a night, the first time the phone is unlocked at least 20 minutes after the stored night ended, Kern
// asks whether it got the night right:
//   "Slept 02:02 – 10:22?"  [Yes, right]  [Woke 09:39]  [Change…]
// "Yes" records the night as told; "Woke HH:MM" (only when `KernWakeSuggest` finds a moment he was plainly up)
// cuts the night there, the same correction as the Sleep tab's editor, and records it; "Change…" opens the
// editor on that night. Every answer is a lesson for the learned sleep edges: an event on device `kern-label`,
// kind `KERN_SLEEP_LABEL`, payload `{"start": ts, "end": ts}`.
@MainActor
enum KernMorningQuestion {
    static let enabledKey = "local.morningQuestion.enabled"
    static let askedKey = "local.morningQuestion.askedEnd"
    /// LOCAL PATCH 167: the wake day last asked about. Once a morning, whatever the night's end does after.
    static let askedDayKey = "local.morningQuestion.askedDay"
    /// LOCAL PATCH 167: starts of the nights answered "Yes, right" (last 30), held by `SettledNight`.
    static let confirmedKey = "local.morningQuestion.confirmedStarts"
    /// LOCAL PATCH 167: the strap's data must reach this far past the night's end before it is asked about.
    /// LOCAL PATCH 181: 45 minutes (was 20), so a wake in the night that ends in sleep again is not asked
    /// about as the morning and does not use up the day's one question.
    static let upFor = 45 * 60
    static let category = "kern.morning"
    static let yes = "kern.morning.yes", woke = "kern.morning.woke", change = "kern.morning.change"
    static let rough = "kern.morning.rough"   // LOCAL PATCH 163
    static let labelDevice = "kern-label", labelKind = "KERN_SLEEP_LABEL"
    static let requestId = "kern.morning.question"

    private static weak var model: AppModel?
    private static var checking = false
    /// The night the Sleep tab should open the editor on (set by "Change…"). LOCAL PATCH 181: held by the
    /// night's start, which an offload does not move, and only for ten minutes, so it never opens later.
    static var pendingEdit: Pending?
    /// LOCAL PATCH 163: the night the Sleep tab should open "What happened?" on.
    static var pendingRough: Pending?

    struct Pending {
        let start: Int
        let at = Date()
        func matches(_ nightStart: Int) -> Bool {
            Date().timeIntervalSince(at) < 600 && abs(nightStart - start) <= SettledNight.boundTolerance
        }
        var expired: Bool { Date().timeIntervalSince(at) >= 600 }
    }

    static func start(model: AppModel) {
        UserDefaults.standard.register(defaults: [enabledKey: true])
        self.model = model
        loadConfirmed()
        registerCategory(wokeTitle: nil, rough: false)
    }

    /// Called on every unlock, strap wake while unlocked, and coming to the front. Cheap when already asked.
    static func check() {
        // LOCAL PATCH 173: the experiment's "Kept to it?" after an on night.
        if UIApplication.shared.isProtectedDataAvailable { KernExperiments.checkMorning() }
        // LOCAL PATCH (Kern 1.1.3): once ten nights are in, ask once to check the falling-asleep level.
        if UIApplication.shared.isProtectedDataAvailable, let model { KernOnsetReview.check(repo: model.repo) }
        guard UserDefaults.standard.bool(forKey: enabledKey), !checking, let model,
              UIApplication.shared.isProtectedDataAvailable else { return }
        let hour = Calendar.current.component(.hour, from: Date())
        guard hour >= 4, hour < 20 else {
            // LOCAL PATCH 181: a morning's question left unanswered is gone by the evening.
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [requestId])
            return
        }
        checking = true
        Task {
            defer { checking = false }
            await ask(repo: model.repo)
        }
    }

    private static func ask(repo: Repository) async {
        let now = Int(Date().timeIntervalSince1970)
        let store = repo.sleepPresentation
        let revision = SleepPresentationRevision(repo: repo)
        guard let presentation = try? await store.presentation(repo: repo, revision: revision),
              let night = try? await store.night(offset: 0, presentation: presentation, repo: repo, revision: revision)
        else { return }
        let start = night.session.effectiveStartTs, end = night.session.endTs
        // A finished night from the last 14 hours that has not been asked about, and is not already corrected.
        // LOCAL PATCH 167 (2 Dec 2026, asked four times in one morning): "finished" was "ended 20 min ago",
        // but the stored end is only where the offloaded data stops, so a night still going on ended 20 min
        // ago at every unlock, and every offload made a new end that had not been asked about. Now: once per
        // wake day, and only when the strap's data runs `upFor` past the end, so the wearer is plainly up.
        let wakeDay = Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(end)))
        guard end > now - 14 * 3_600, end - start >= 3 * 3_600, !night.session.userEdited,
              UserDefaults.standard.string(forKey: askedDayKey) != wakeDay,
              let raw = await repo.storeHandle(),
              let newest = try? await raw.latestHRSampleTs(deviceId: repo.deviceId), newest >= end + upFor
        else { return }
        guard now >= end + upFor else { return }
        // LOCAL PATCH 181: with notifications refused there is nothing to post; the day counts as asked so the
        // reads below are not repeated at every unlock.
        guard await KernBedtime.allowNotifications() else {
            UserDefaults.standard.set(wakeDay, forKey: askedDayKey)
            return
        }
        // LOCAL PATCH 181: and on your feet since. A night that "ended" at a spell on the phone in bed, with
        // sleep after it, has no walking after its end; the question waits for an unlock after a few steps.
        let after = (try? await raw.stepSamples(deviceId: repo.deviceId, from: end, to: now, limit: Int.max)) ?? []
        // Counted as the day's steps are (walking bouts only), so turning over in bed does not count.
        guard (StepsCounter.stepsInWindow(after) ?? 0) >= minSteps else { return }
        // Already answered (before this build, or on another path): take that answer as the confirmation.
        let answers = ((try? await raw.events(deviceId: labelDevice, from: start, to: now, limit: 100)) ?? [])
            .filter { $0.kind == labelKind }
        if answers.contains(where: {
            if case .int(let s)? = $0.payload["start"] { return abs(s - start) <= SettledNight.boundTolerance }
            return false
        }) {
            UserDefaults.standard.set(wakeDay, forKey: askedDayKey)
            confirm(start: start, repo: repo)
            return
        }

        var suggestion: (ts: Int, reason: KernWakeSuggest.Reason)?
        do {
            let id = repo.deviceId
            let gravity = (try? await raw.gravitySamples(deviceId: id, from: start, to: end, limit: Int.max)) ?? []
            let steps = (try? await raw.stepSamples(deviceId: id, from: end - 8_000, to: end, limit: Int.max)) ?? []
            let unlocks = ((try? await raw.events(deviceId: PhoneUse.deviceId, from: start, to: end, limit: 5_000)) ?? [])
                .filter { $0.kind == PhoneUse.unlockedKind }.map(\.ts)
            suggestion = KernWakeSuggest.suggest(start: start, end: end, gravity: gravity, steps: steps, phoneUnlocks: unlocks)
        }
        func clock(_ ts: Int) -> String { Statement.clock(Date(timeIntervalSince1970: TimeInterval(ts))) }
        // LOCAL PATCH 163: a night well under the usual Rest gets a fourth button, "Rough night…".
        await KernSleepScore.shared.refresh()
        let rest = Double(KernSleepScore.shared.result(for: night).total)
        let earlier = await KernSleepScore.shared.series(repo: repo, days: 15).filter { $0.day != wakeDay }.map(\.value).sorted()
        let usual = earlier.count >= 5 ? earlier[earlier.count / 2] : nil
        let rough = KernRoughNight.isRough(rest: rest, usual: usual)
        registerCategory(wokeTitle: suggestion.map { "Woke \(clock($0.ts))" }, rough: rough)
        let content = UNMutableNotificationContent()
        content.title = "Slept \(clock(start)) – \(clock(end))?"
        switch suggestion?.reason {
        case .moving?: content.body = "You were up and moving from \(clock(suggestion!.ts)). Hold to answer."
        case .phone?: content.body = "Your phone was on from \(clock(suggestion!.ts)). Hold to answer."
        case nil: content.body = "Hold to answer, so Kern learns your nights."
        }
        if rough {
            let under = usual.map { ", well under your usual \(Int($0.rounded()))" } ?? ""
            content.body = "Rest \(Int(rest.rounded()))\(under). " + content.body.replacingOccurrences(of: "Hold to answer", with: "Hold to answer or say what happened")
        }
        content.categoryIdentifier = category
        content.userInfo = ["start": start, "end": end, "suggested": suggestion?.ts ?? 0]
        content.sound = nil
        // LOCAL PATCH 181: the morning counts as asked only once the question is really out.
        do {
            try await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: requestId, content: content, trigger: nil))
            UserDefaults.standard.set(wakeDay, forKey: askedDayKey)
            UserDefaults.standard.set(end, forKey: askedKey)
        } catch {}
    }

    /// LOCAL PATCH 181: steps since the night's end before the morning is asked about.
    static let minSteps = 60

    /// The buttons. The middle one names the suggested time, so it is registered again before each question.
    static func registerCategory(wokeTitle: String?, rough: Bool) {
        var actions = [UNNotificationAction(identifier: yes, title: "Yes, right", options: [])]
        if let wokeTitle { actions.append(UNNotificationAction(identifier: woke, title: wokeTitle, options: [])) }
        actions.append(UNNotificationAction(identifier: change, title: "Change…", options: [.foreground]))
        if rough { actions.append(UNNotificationAction(identifier: self.rough, title: "Rough night…", options: [.foreground])) }
        let cat = UNNotificationCategory(identifier: category, actions: actions, intentIdentifiers: [], options: [])
        NotificationCategories.register([cat])   // LOCAL PATCH 181
    }

    /// A button or a tap. Returns true when the Sleep tab should open.
    @discardableResult
    static func handle(action: String, userInfo: [AnyHashable: Any]) async -> Bool {
        guard let start = (userInfo["start"] as? NSNumber)?.intValue, let end = (userInfo["end"] as? NSNumber)?.intValue,
              let model else { return action != yes && action != woke }
        let repo = model.repo
        switch action {
        case yes:
            // LOCAL PATCH 181: a "Yes" tapped on a question left over after the night was corrected in the app
            // would teach the old bounds; the correction stands and the answer is dropped. Any corrected night
            // over the asked one counts, since the correction may have moved the bedtime too.
            let store = repo.sleepPresentation
            let revision = SleepPresentationRevision(repo: repo)
            if let presentation = try? await store.presentation(repo: repo, revision: revision),
               let night = try? await store.night(offset: 0, presentation: presentation, repo: repo, revision: revision),
               night.session.userEdited, night.session.effectiveStartTs < end, night.session.endTs > start {
                return false
            }
            await label(start: start, end: end, repo: repo)
            confirm(start: start, repo: repo)
            KernNoticed.record(.sleep, title: "Slept \(clock(start)) – \(clock(end))", body: "You said that was right.")
            await KernSleepSharing.shared.answered(kernStart: start, kernEnd: end, givenStart: nil, givenEnd: nil,
                                                   answer: .right, model: model)   // LOCAL PATCH 235
            return false
        case rough:
            pendingRough = Pending(start: start)
            return true
        case woke:
            guard let wokeTs = (userInfo["suggested"] as? NSNumber)?.intValue, wokeTs > start else { return true }
            if await correct(start: start, end: end, newEnd: wokeTs, repo: repo, appModel: model) {
                await label(start: start, end: wokeTs, repo: repo)
                KernNoticed.record(.sleep, title: "Slept \(clock(start)) – \(clock(wokeTs))",
                                   body: "You moved the wake time from \(clock(end)).")
                await KernSleepSharing.shared.answered(kernStart: start, kernEnd: end, givenStart: nil, givenEnd: wokeTs,
                                                       answer: .woke, model: model)   // LOCAL PATCH 235
                return false
            }
            pendingEdit = Pending(start: start)   // could not apply: let him do it by hand
            return true
        default:
            // "Change…" or a plain tap: the editor on that night. The edit itself is the lesson (userEdited).
            pendingEdit = Pending(start: start)
            return true
        }
    }

    /// LOCAL PATCH 167: "Yes" holds the night as it is stored now (`SettledNight.confirmedStarts`).
    private static func confirm(start: Int, repo: Repository) {
        var starts = UserDefaults.standard.array(forKey: confirmedKey) as? [Int] ?? []
        starts.append(start)
        starts = Array(Set(starts).sorted().suffix(30))
        UserDefaults.standard.set(starts, forKey: confirmedKey)
        SettledNight.confirmedStarts = Set(starts)
    }

    /// At launch, before any analysis.
    static func loadConfirmed() {
        SettledNight.confirmedStarts = Set(UserDefaults.standard.array(forKey: confirmedKey) as? [Int] ?? [])
    }

    private static func label(start: Int, end: Int, repo: Repository) async {
        guard let store = await repo.storeHandle() else { return }
        try? await store.recordEvent(deviceId: labelDevice, ts: Int(Date().timeIntervalSince1970), kind: labelKind,
                                     payloadJSON: "{\"start\":\(start),\"end\":\(end)}")
    }

    private static func correct(start: Int, end: Int, newEnd: Int, repo: Repository, appModel: AppModel) async -> Bool {
        let store = repo.sleepPresentation
        let revision = SleepPresentationRevision(repo: repo)
        guard let presentation = try? await store.presentation(repo: repo, revision: revision),
              let night = try? await store.night(offset: 0, presentation: presentation, repo: repo, revision: revision),
              night.session.endTs == end, let window = SleepGroupEdit.groupWindow(night.editGroup) else { return false }
        switch await repo.editSleepGroupTimes(night.editGroup, newStartTs: window.start, newEndTs: newEnd) {
        case .success(let result):
            CoachBriefStamp.invalidateAfterSleepCorrection(wakeTs: newEnd)
            SleepNightEditor.scheduleRescore(wakeDays: result.affectedWakeDays, required: result.requiresLocalRescore,
                                             repo: repo, appModel: appModel)
            return true
        case .failure:
            return false
        }
    }

    private static func clock(_ ts: Int) -> String { Statement.clock(Date(timeIntervalSince1970: TimeInterval(ts))) }

    /// LOCAL PATCH 163: true once, for the night "Rough night…" was pressed on.
    static func takePendingRough(nightStart: Int) -> Bool {
        if pendingRough?.expired == true { pendingRough = nil }
        guard let pending = pendingRough, pending.matches(nightStart) else { return false }
        pendingRough = nil
        return true
    }

    /// The Sleep tab asks this when it shows a night: true once, for the night "Change…" was pressed on.
    static func takePendingEdit(nightStart: Int) -> Bool {
        if pendingEdit?.expired == true { pendingEdit = nil }
        guard let pending = pendingEdit, pending.matches(nightStart) else { return false }
        pendingEdit = nil
        return true
    }
}

extension Notification.Name {
    /// LOCAL PATCH 160: "Change…" on the morning question, while the Sleep tab is already on screen.
    static let kernMorningEdit = Notification.Name("kern.morning.edit")
}
