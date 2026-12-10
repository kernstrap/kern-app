import Foundation
import SwiftUI
import AppIntents
import ActivityKit
#if canImport(AlarmKit)
import AlarmKit
#endif

// LOCAL PATCH (not upstream): the strap alarm on the phone's own alarm screen.
//
// The strap's alarm buzzes the wrist; stopping it from the phone was a notification whose buttons sit
// behind a long press and which Sleep Focus hides. iOS 26 lets an app put an alarm on the system's alarm
// screen (AlarmKit): full screen on the Lock Screen, in the Dynamic Island, through Focus and the mute
// switch, with a Stop and a Snooze button. This schedules one for every time the strap alarm is set for.
// Its Stop tells the strap to stop buzzing, and Snooze does what the notification's Snooze did.
//
// By default it makes no sound: the strap is the alarm, and this is the way to stop it. The sound can be
// turned on as a fallback for a strap that did not buzz at all.
enum KernPhoneAlarm {
    static let enabledKey = "local.alarm.phoneScreen"
    static let soundKey = "local.alarm.phoneSound"
    private static let idsKey = "local.alarm.phoneScreenIds"
    /// Counts schedulings. One that finds a newer one started while it waited takes its alarm back.
    @MainActor private static var generation = 0

    static var enabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
    static var sound: Bool { UserDefaults.standard.bool(forKey: soundKey) }

    /// The strap alarm was set: put the same times on the alarm screen. `weekdays` are Calendar weekdays
    /// (1 is Sunday), empty meaning every day; `overrides` gives a weekday its own time.
    static func arm(minutes: Int, weekdays: Set<Int>, overrides: [Int: Int]) {
        Task { @MainActor in await schedule(minutes: minutes, weekdays: weekdays, overrides: overrides) }
    }

    /// A time chosen for the next alarm only: the repeating alarm screens give way to one at that moment.
    static func once(at date: Date) {
        Task { @MainActor in
            generation += 1
            let mine = generation
            cancelAll()
            guard enabled else { return }
            #if canImport(AlarmKit)
            guard #available(iOS 26.0, *), AlarmManager.shared.authorizationState == .authorized else { return }
            let id = UUID()
            let configuration = AlarmManager.AlarmConfiguration<KernAlarmMetadata>.alarm(
                schedule: .fixed(date), attributes: attributes(title: "Wake up"),
                stopIntent: KernStopAlarmIntent(), secondaryIntent: KernSnoozeAlarmIntent(),
                sound: sound ? .default : .named("kern-silence.wav"))
            if (try? await AlarmManager.shared.schedule(id: id, configuration: configuration)) != nil {
                guard mine == generation else { try? AlarmManager.shared.cancel(id: id); return }
                UserDefaults.standard.set([id.uuidString], forKey: idsKey)
            }
            #endif
        }
    }

    /// A snooze: the alarm screen again when the strap buzzes again.
    static func snooze(until date: Date) {
        Task { @MainActor in
            guard enabled else { return }
            #if canImport(AlarmKit)
            guard #available(iOS 26.0, *), AlarmManager.shared.authorizationState == .authorized else { return }
            // LOCAL PATCH 181: one snooze at a time. Snoozing from the alarm screen and from the notification
            // used to leave two snoozed alarms.
            let snoozeKey = "local.alarm.phoneSnoozeId"
            if let previous = UserDefaults.standard.string(forKey: snoozeKey).flatMap(UUID.init(uuidString:)) {
                try? AlarmManager.shared.cancel(id: previous)
            }
            let id = UUID()
            UserDefaults.standard.set(id.uuidString, forKey: snoozeKey)
            let configuration = AlarmManager.AlarmConfiguration<KernAlarmMetadata>.alarm(
                schedule: .fixed(date), attributes: attributes(title: "Snoozed alarm"),
                stopIntent: KernStopAlarmIntent(), secondaryIntent: KernSnoozeAlarmIntent(),
                sound: sound ? .default : .named("kern-silence.wav"))
            if (try? await AlarmManager.shared.schedule(id: id, configuration: configuration)) != nil {
                UserDefaults.standard.set((UserDefaults.standard.stringArray(forKey: idsKey) ?? []) + [id.uuidString], forKey: idsKey)
            }
            #endif
        }
    }

    #if canImport(AlarmKit)
    @available(iOS 26.0, *)
    private static func attributes(title: LocalizedStringResource) -> AlarmAttributes<KernAlarmMetadata> {
        let alert = AlarmPresentation.Alert(
            title: title,
            stopButton: AlarmButton(text: "Stop", textColor: .white, systemImageName: "stop.fill"),
            secondaryButton: AlarmButton(text: "Snooze", textColor: .white, systemImageName: "zzz"),
            secondaryButtonBehavior: .custom)
        return AlarmAttributes<KernAlarmMetadata>(presentation: AlarmPresentation(alert: alert),
                                                  metadata: KernAlarmMetadata(), tintColor: .orange)
    }
    #endif

    /// The strap alarm was turned off.
    static func disarm() {
        Task { @MainActor in cancelAll() }
    }

    /// Ask iOS for permission to schedule alarms. Returns what the wearer should be told, if anything.
    @MainActor
    static func requestAccess() async -> String? {
        #if canImport(AlarmKit)
        if #available(iOS 26.0, *) {
            do {
                let state = try await AlarmManager.shared.requestAuthorization()
                return state == .authorized ? nil : "Alarms are switched off for Kern in the iPhone's Settings."
            } catch {
                return error.localizedDescription
            }
        }
        #endif
        return "This needs iOS 26 or later."
    }

    @MainActor
    private static func cancelAll() {
        #if canImport(AlarmKit)
        if #available(iOS 26.0, *) {
            for text in UserDefaults.standard.stringArray(forKey: idsKey) ?? [] {
                if let id = UUID(uuidString: text) { try? AlarmManager.shared.cancel(id: id) }
            }
            // LOCAL PATCH 72: and every alarm iOS holds for this app, listed or not. Two schedulings that
            // overlapped each wrote the list last, and the loser's alarm kept ringing: on 24 Nov 2026 the
            // repeating 09:30 rang after the night's alarm had been moved to 10:30.
            for alarm in (try? AlarmManager.shared.alarms) ?? [] { try? AlarmManager.shared.cancel(id: alarm.id) }
        }
        #endif
        UserDefaults.standard.removeObject(forKey: idsKey)
    }

    @MainActor
    private static func schedule(minutes: Int, weekdays: Set<Int>, overrides: [Int: Int]) async {
        generation += 1
        let mine = generation
        cancelAll()
        guard enabled else { return }
        #if canImport(AlarmKit)
        guard #available(iOS 26.0, *) else { return }
        // Asking shows a sheet, which only works with the app on screen; in the background an alarm that
        // was never allowed is left for the next time the alarm page is opened.
        if AlarmManager.shared.authorizationState == .notDetermined {
            guard UIApplication.shared.applicationState == .active, await requestAccess() == nil else { return }
        }
        guard AlarmManager.shared.authorizationState == .authorized else { return }

        // One alarm per distinct time, each on the days that use it.
        let days = weekdays.isEmpty ? Set(1...7) : weekdays.filter { (1...7).contains($0) }
        var byTime: [Int: [Int]] = [:]
        for day in days.sorted() {
            let time = overrides[day].flatMap { (0..<1_440).contains($0) ? $0 : nil } ?? minutes
            byTime[time, default: []].append(day)
        }
        let names: [Int: Locale.Weekday] = [1: .sunday, 2: .monday, 3: .tuesday, 4: .wednesday, 5: .thursday,
                                            6: .friday, 7: .saturday]
        let attributes = attributes(title: "Wake up")
        var ids: [String] = []
        for (time, timeDays) in byTime where (0..<1_440).contains(time) {
            let id = UUID()
            let relative = Alarm.Schedule.Relative(time: .init(hour: time / 60, minute: time % 60),
                                                   repeats: .weekly(timeDays.compactMap { names[$0] }))
            let configuration = AlarmManager.AlarmConfiguration<KernAlarmMetadata>.alarm(
                schedule: .relative(relative), attributes: attributes,
                stopIntent: KernStopAlarmIntent(), secondaryIntent: KernSnoozeAlarmIntent(),
                sound: sound ? .default : .named("kern-silence.wav"))
            if (try? await AlarmManager.shared.schedule(id: id, configuration: configuration)) != nil {
                ids.append(id.uuidString)
            }
            guard mine == generation else {
                for text in ids { if let stale = UUID(uuidString: text) { try? AlarmManager.shared.cancel(id: stale) } }
                return
            }
        }
        UserDefaults.standard.set(ids, forKey: idsKey)
        #endif
    }
}

#if canImport(AlarmKit)
@available(iOS 26.0, *)
struct KernAlarmMetadata: AlarmMetadata {}
#endif

/// Stop on the alarm screen: the strap stops buzzing.
struct KernStopAlarmIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop the alarm"
    static let openAppWhenRun = false

    func perform() async throws -> some IntentResult {
        await MainActor.run { AlarmActions.onStop?() }
        return .result()
    }
}

/// Snooze on the alarm screen: the strap stops and is set again a few minutes on.
struct KernSnoozeAlarmIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Snooze the alarm"
    static let openAppWhenRun = false

    func perform() async throws -> some IntentResult {
        await MainActor.run { AlarmActions.onSnooze?() }
        return .result()
    }
}
