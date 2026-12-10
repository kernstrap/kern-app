import SwiftUI
import StrandDesign
import StrandAnalytics

// LOCAL PATCH (not upstream): the strap alarm: the top-bar button, its editor and the schedule cards.
//
// They edit the same three values the Alarm page edits (`BehaviorStore.smartAlarm...`) and arm the strap the
// same way (`AppModel.applySmartAlarm`), so the two cannot disagree. A different time for single days, the
// wind-down reminder and the rest stay on the Alarm page under Settings, Strap.
/// The alarm in the top bar, beside the strap's battery: lit when the alarm is on, and a tap opens the editor.
struct HealthAlarmButton: View {
    @EnvironmentObject private var behavior: BehaviorStore
    @State private var editing = false
    @Environment(\.kernPush) private var push   // LOCAL PATCH 209

    var body: some View {
        // LOCAL PATCH 209: the one alarm page, pushed where the bar has a stack (Settings shows the same page).
        Button { if let push { push(KernSettingsRoute.alarm) } else { editing = true } } label: {
            Image(systemName: behavior.smartAlarmEnabled ? "alarm.fill" : "alarm")
                .font(.kern(.body, .semibold))
                .foregroundStyle(behavior.smartAlarmEnabled ? Statement.energy : Statement.dim)
                .frame(width: 36, height: 44)   // LOCAL PATCH 183: was 40
        }
        .accessibilityLabel(behavior.smartAlarmEnabled
            ? "Alarm, \(NextStrapAlarm.timeOfDay(minutes: behavior.smartAlarmMinutes))" : "Alarm, off")
        .accessibilityHint("Change the time and days")
        .sheet(isPresented: $editing) { HealthAlarmEditor() }
    }
}

/// LOCAL PATCH 76: the alarm's schedule, shared by the editor sheet on Today and the Alarm page in Settings.
/// `compact` is the Settings layout: one card with the switch, the time in its row, the days and the early wake.
struct HealthAlarmScheduleCards: View {
    // LOCAL PATCH (Kern 1.1.5): read, not watched. It publishes with every heartbeat and nothing here shows that (KernWatch).
    private var model: AppModel { KernWatched.model }
    @EnvironmentObject private var behavior: BehaviorStore
    var compact = false

    private static let order = [2, 3, 4, 5, 6, 7, 1]   // Monday first

    private var time: Binding<Date> {
        Binding(get: {
            var parts = Calendar.current.dateComponents([.year, .month, .day], from: Date())
            parts.hour = behavior.smartAlarmMinutes / 60
            parts.minute = behavior.smartAlarmMinutes % 60
            return Calendar.current.date(from: parts) ?? Date()
        }, set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            behavior.smartAlarmMinutes = (parts.hour ?? 7) * 60 + (parts.minute ?? 0)
        })
    }

    @AppStorage(AlarmActions.smartWakeKey) private var smartWake = false
    @AppStorage(AlarmActions.skipWhenUpKey) private var skipWhenUp = false   // LOCAL PATCH 177; 228: off by default
    @State private var overrides = WindDownNudge.perDayWakeOverrides
    @State private var onceAt = AlarmActions.onceDate(now: Date())
    @State private var ownTimesOpen = WindDownNudge.hasPerDayOverrides

    private func clock(_ minutes: Int) -> Date {
        var parts = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        parts.hour = minutes / 60
        parts.minute = minutes % 60
        return Calendar.current.date(from: parts) ?? Date()
    }

    private func minutes(of date: Date) -> Int {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 7) * 60 + (parts.minute ?? 0)
    }

    /// When the alarm would next go off on its usual schedule.
    private var usualNext: Date? {
        NextStrapAlarm.date(enabled: true, willArm: true, minutes: behavior.smartAlarmMinutes,
                            weekdays: behavior.smartAlarmWeekdays, overrides: overrides, from: Date())
    }

    /// The next alarm's time, for this one occasion.
    private var onceTime: Binding<Date> {
        Binding(get: { onceAt ?? usualNext ?? clock(behavior.smartAlarmMinutes) },
                set: { picked in
                    guard let next = AlarmActions.nextOccurrence(ofMinutes: minutes(of: picked), after: Date()) else { return }
                    UserDefaults.standard.set(Int(next.timeIntervalSince1970), forKey: AlarmActions.onceAtKey)
                    onceAt = next
                    if behavior.smartAlarmEnabled { model.applySmartAlarm() }
                })
    }

    private func clearOnce() {
        UserDefaults.standard.removeObject(forKey: AlarmActions.onceAtKey)
        onceAt = nil
        if behavior.smartAlarmEnabled { model.applySmartAlarm() }
    }

    private func dayTime(_ day: Int) -> Binding<Date> {
        Binding(get: { clock(overrides[day] ?? behavior.smartAlarmMinutes) },
                set: { picked in
                    let value = minutes(of: picked)
                    WindDownNudge.setWakeOverride(weekday: day, minutes: value)
                    overrides[day] = value
                    if behavior.smartAlarmEnabled { model.applySmartAlarm() }
                })
    }

    private func clearDay(_ day: Int) {
        WindDownNudge.setWakeOverride(weekday: day, minutes: nil)
        overrides[day] = nil
        if behavior.smartAlarmEnabled { model.applySmartAlarm() }
    }


    private var nextText: String {
        guard behavior.smartAlarmEnabled else { return "Off" }
        let now = Date()
        if let once = AlarmActions.onceDate(now: now) { return "Next: \(NextStrapAlarm.shortLabel(for: once, now: now)), just this once" }
        guard let fire = NextStrapAlarm.date(enabled: true, willArm: NextStrapAlarm.willArm(whoop5Detected: model.whoop5Detected),
                                             minutes: behavior.smartAlarmMinutes, weekdays: behavior.smartAlarmWeekdays,
                                             overrides: overrides, from: now) else { return "On, but this strap cannot be armed" }
        return "Next: \(NextStrapAlarm.shortLabel(for: fire, now: now))"
    }

    private var wakeToggle: some View {
        Toggle(isOn: $smartWake) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Wake in light sleep").font(.kern(.body))
                Text("Up to \(SmartWake.windowMinutes) minutes early, when you first move. Otherwise at the set time.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim)
            }
        }
        .tint(Statement.good).padding(.vertical, 4)
    }

    // LOCAL PATCH 177
    private var upToggle: some View {
        Toggle(isOn: $skipWhenUp) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Not when I'm already up").font(.kern(.body))
                Text("In the \(KernAlreadyUp.windowSeconds / 60) minutes before, \(KernAlreadyUp.upForSeconds / 60) minutes on your phone or walking turns that morning's alarm off.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim)
            }
        }
        .tint(Statement.good).padding(.vertical, 4)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if compact {
                StatementCard {
                    Toggle(isOn: $behavior.smartAlarmEnabled) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Alarm").font(.kern(.body))
                            Text(nextText).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        }
                    }
                    .tint(Statement.good).padding(.vertical, 4)
                    StatementRule()
                    HStack {
                        Text("Time").font(.kern(.body))
                        Spacer(minLength: 8)
                        DatePicker("Wake time", selection: time, displayedComponents: .hourAndMinute).labelsHidden()
                    }
                    .frame(minHeight: 44)
                    StatementRule()
                StatementCardTitle(title: "Days", note: SmartAlarmView.alarmWeekdaySummary(behavior.smartAlarmWeekdays))
                HStack(spacing: 6) {
                    ForEach(Self.order, id: \.self) { day in
                        let on = SmartAlarmView.alarmWeekdayIsSelected(day, in: behavior.smartAlarmWeekdays)
                        Button {
                            behavior.smartAlarmWeekdays = SmartAlarmView.alarmToggledWeekday(day, in: behavior.smartAlarmWeekdays)
                        } label: {
                            Text(Calendar.current.veryShortStandaloneWeekdaySymbols[day - 1])
                                .font(.kern(.subheadline, .semibold))
                                .frame(maxWidth: .infinity).frame(height: 44)
                                .background(on ? Statement.accent : Statement.raised, in: Circle())
                                .foregroundStyle(on ? .white : Statement.dim)
                        }
                        .buttonStyle(.kernPlain)
                        .accessibilityLabel(Calendar.current.standaloneWeekdaySymbols[day - 1])
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(.top, 4)
                    StatementRule().padding(.top, 8)
                    wakeToggle
                    StatementRule()
                    upToggle
                }
            } else {
                StatementCard {
                    Toggle("Alarm", isOn: $behavior.smartAlarmEnabled).tint(Statement.good).padding(.vertical, 4)
                }
                StatementCard { wakeToggle; StatementRule(); upToggle }
                StatementCard {
                    DatePicker("Wake time", selection: time, displayedComponents: .hourAndMinute)
                        .datePickerStyle(.wheel).labelsHidden()
                        .frame(maxWidth: .infinity)
                }
            StatementCard {
                StatementCardTitle(title: "Days", note: SmartAlarmView.alarmWeekdaySummary(behavior.smartAlarmWeekdays))
                HStack(spacing: 6) {
                    ForEach(Self.order, id: \.self) { day in
                        let on = SmartAlarmView.alarmWeekdayIsSelected(day, in: behavior.smartAlarmWeekdays)
                        Button {
                            behavior.smartAlarmWeekdays = SmartAlarmView.alarmToggledWeekday(day, in: behavior.smartAlarmWeekdays)
                        } label: {
                            Text(Calendar.current.veryShortStandaloneWeekdaySymbols[day - 1])
                                .font(.kern(.subheadline, .semibold))
                                .frame(maxWidth: .infinity).frame(height: 44)
                                .background(on ? Statement.accent : Statement.raised, in: Circle())
                                .foregroundStyle(on ? .white : Statement.dim)
                        }
                        .buttonStyle(.kernPlain)
                        .accessibilityLabel(Calendar.current.standaloneWeekdaySymbols[day - 1])
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(.top, 4)
            }
            }
            StatementCard {
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Next alarm only").font(.kern(.body))
                        Text(onceAt.map { "Changed to \(NextStrapAlarm.shortLabel(for: $0, now: Date())). After that, the usual time." }
                             ?? "A different time just this once")
                            .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                    }
                    Spacer(minLength: 8)
                    DatePicker("Next alarm only", selection: onceTime, displayedComponents: .hourAndMinute)
                        .labelsHidden()
                }
                .padding(.vertical, 4)
                if onceAt != nil {
                    StatementRule()
                    Button("Back to the usual time", action: clearOnce)
                        .font(.kern(.body)).foregroundStyle(Statement.accent)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
            }
            StatementCard {
                Toggle("A different time on some days", isOn: $ownTimesOpen).tint(Statement.good).padding(.vertical, 4)
                if ownTimesOpen {
                    ForEach(Self.order, id: \.self) { day in
                        StatementRule()
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(Calendar.current.standaloneWeekdaySymbols[day - 1]).font(.kern(.body))
                                if overrides[day] == nil {
                                    Text("the usual time").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                                }
                            }
                            Spacer(minLength: 8)
                            if overrides[day] != nil {
                                Button { clearDay(day) } label: {
                                    Image(systemName: "arrow.uturn.backward").font(.kern(.footnote, .semibold))
                                        .foregroundStyle(Statement.dim).frame(width: 44, height: 44)
                                }
                                .buttonStyle(.kernPlain)
                                .accessibilityLabel("Use the usual time on \(Calendar.current.standaloneWeekdaySymbols[day - 1])")
                            }
                            DatePicker(Calendar.current.standaloneWeekdaySymbols[day - 1], selection: dayTime(day),
                                       displayedComponents: .hourAndMinute)
                                .labelsHidden()
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .onChange(of: ownTimesOpen) { _, open in
                // Switching it off puts every day back on the usual time.
                if !open { for day in overrides.keys { clearDay(day) } }
            }
        }
        .onChange(of: behavior.smartAlarmEnabled) { _, _ in model.applySmartAlarm() }
        .onChange(of: behavior.smartAlarmWeekdays) { _, _ in model.applySmartAlarm() }
        // The wind-down reminder keeps its own copy of the wake time; the Alarm page mirrors it, so this does too.
        .onChange(of: behavior.smartAlarmMinutes) { _, minutes in
            WindDownNudge.setWakeMinutes(minutes)
            if behavior.smartAlarmEnabled { model.applySmartAlarm() }
        }
    }
}

/// The alarm as a sheet, where the top bar has no stack to push on.
/// LOCAL PATCH 209: the same page Settings shows (`KernAlarmSettingsView`), in a stack of its own so its Feel
/// row opens; it was a second design with a wheel and without the strap's and the iPhone's settings.
struct HealthAlarmEditor: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            KernAlarmSettingsView()
                .kernSettingsDestinations()
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.large])
    }
}

/// LOCAL PATCH 179: the next alarm as the night look's figure, over the schedule. The time is the one the
/// strap will actually buzz at: a one-time alarm first, else the schedule as `NextStrapAlarm` arms it, and
/// nothing at all (no countdown) when the alarm is off or cannot be armed. One clock for both lines.
struct KernNightAlarmHero: View {
    // LOCAL PATCH (Kern 1.1.5): read, not watched. It publishes with every heartbeat and nothing here shows that (KernWatch).
    private var model: AppModel { KernWatched.model }
    @EnvironmentObject private var behavior: BehaviorStore
    // LOCAL PATCH 181: watched so the figure redraws the moment a one-time alarm or a day's time is changed
    // below, not at the next 30-second tick; `fire` still reads them through their own resolvers.
    @AppStorage(AlarmActions.onceAtKey) private var onceAtWatch = 0
    @AppStorage("windDown.perDayWakeMinutes") private var overridesWatch: Data?
    @AppStorage(AlarmActions.snoozeUntilKey) private var snoozeWatch = 0

    private func fire(now: Date) -> Date? { Self.nextFire(model: model, behavior: behavior, now: now) }

    /// LOCAL PATCH 242: the one answer to "when does the alarm next go off", shared with Home's Tonight row.
    static func nextFire(model: AppModel, behavior: BehaviorStore, now: Date) -> Date? {
        // The same order as the Today card's line: off first, then a one-time alarm, then the schedule.
        guard behavior.smartAlarmEnabled else { return nil }
        if let once = AlarmActions.onceDate(now: now) { return once }
        return NextStrapAlarm.date(enabled: behavior.smartAlarmEnabled,
                                   willArm: NextStrapAlarm.willArm(whoop5Detected: model.whoop5Detected),
                                   minutes: behavior.smartAlarmMinutes, weekdays: behavior.smartAlarmWeekdays,
                                   overrides: WindDownNudge.perDayWakeOverrides, from: now)
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { tick in
            let now = tick.date
            let _ = (onceAtWatch, overridesWatch, snoozeWatch)
            if let at = fire(now: now) {
                KernHero(label: Self.countdown(from: now, to: at), color: Statement.accent,
                         line: "Next alarm, \(NextStrapAlarm.shortLabel(for: at, now: now))") {
                    KernFigure(parts: [Statement.clock(at)], size: 76)
                }
            } else {
                // LOCAL PATCH 184: the time it is set to, greyed, rather than a bare dash. No countdown: it will not ring.
                KernHero(label: behavior.smartAlarmEnabled ? "Can't be set" : "Alarm off", color: Statement.dim,
                         line: behavior.smartAlarmEnabled ? "This strap cannot be armed" : "Switch it on below") {
                    KernFigure(parts: [NextStrapAlarm.timeOfDay(minutes: behavior.smartAlarmMinutes)], size: 76,
                               color: Statement.faint)
                }
            }
        }
        .padding(.vertical, 10)
    }

    static func countdown(from now: Date, to at: Date) -> String {
        let minutes = max(0, Int(at.timeIntervalSince(now) / 60))
        let h = minutes / 60, m = minutes % 60
        return h == 0 ? "In \(m) min" : "In \(h) h \(m) min"
    }
}
