import SwiftUI
import UserNotifications
import StrandAnalytics
import StrandCore
import WhoopStore

// LOCAL PATCH 173 (not upstream): experiments on one habit, after Loopr's experiments (datPascal/Loopr, MIT; an
// idea only, no code taken). The plan and the result's maths are `KernExperiment` (StrandAnalytics).
//
//   • one experiment at a time, kept in UserDefaults; finished ones stay in the list with their result
//   • an evening reminder on each planned night saying whether tonight is on or off
//   • the morning after an "on" night, once the morning question has been asked (or after 13:00), one question:
//     "Kept to it?" with Kept and Didn't; a night marked Didn't is left out. The page can change it too.
//   • the result: Rest, Charge and HRV on the kept "on" nights against the "off" nights, with the shuffle test,
//     recorded in Noticed when the plan ends
@MainActor
enum KernExperiments {
    static let storeKey = "local.experiments"
    static let keptAskedKey = "local.experiments.keptAsked"
    static let category = "kern.experiment"
    static let kept = "kern.experiment.kept", didnt = "kern.experiment.didnt"
    static let reminderPrefix = "kern.experiment.evening."

    static let ideas = ["No screen in bed", "No caffeine after 2 pm", "No late meal", "Magnesium", "In bed by 01:00",
                        "No alcohol", "Cool bedroom"]

    static weak var repo: Repository?

    static func start(repo: Repository) {
        self.repo = repo
        let cat = UNNotificationCategory(identifier: category, actions: [
            UNNotificationAction(identifier: kept, title: "Kept to it", options: []),
            UNNotificationAction(identifier: didnt, title: "Didn't", options: []),
        ], intentIdentifiers: [], options: [])
        NotificationCategories.register([cat])   // LOCAL PATCH 181
        finishIfDone()
    }

    // MARK: Store

    static var all: [KernExperiment] {
        get {
            guard let data = UserDefaults.standard.data(forKey: storeKey),
                  let list = try? JSONDecoder().decode([KernExperiment].self, from: data) else { return [] }
            return list
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) { UserDefaults.standard.set(data, forKey: storeKey) }
            NotificationCenter.default.post(name: .kernExperimentsChanged, object: nil)
        }
    }

    static var active: KernExperiment? { all.last { !$0.ended } }

    static func update(_ experiment: KernExperiment) {
        var list = all
        if let i = list.firstIndex(where: { $0.id == experiment.id }) { list[i] = experiment } else { list.append(experiment) }
        all = list
    }

    /// Local midnight of a "yyyy-MM-dd" day.
    nonisolated static func date(fromDay day: String) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        // LOCAL PATCH 202: the key's year is a Gregorian one. Read with `Calendar.current` on a Buddhist or Japanese
        // calendar it was a date centuries away, so every reminder was dropped as past (or never came).
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = .current
        return gregorian.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    static func wakeDays(from first: Date, count: Int) -> [String] {
        (0..<count).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: first) }.map(Repository.localDayKey)
    }

    /// Starts tonight: the first night wakes tomorrow.
    /// LOCAL PATCH 202: "tonight" by the 04:00 day (`KernNeed.tonightWakeDay`). Started at 01:00 before bed, the
    /// first night was the one after next, and the night about to begin was left out of the plan.
    static func begin(name: String, design: KernExperiment.Design, nights: Int, reminderMinute: Int?) {
        let tomorrow = date(fromDay: KernNeed.tonightWakeDay()) ?? Calendar.current.date(byAdding: .day, value: 1, to: Date()) ?? Date()
        let seed = UInt64(Date().timeIntervalSince1970 * 1_000)
        let experiment = KernExperiment(id: UUID().uuidString, name: name, design: design,
                                        plan: KernExperiment.plan(wakeDays: wakeDays(from: tomorrow, count: nights),
                                                                  design: design, seed: seed),
                                        reminderMinute: reminderMinute, startedAt: Date().timeIntervalSince1970)
        update(experiment)
        scheduleReminders(experiment)
        KernNoticed.record(.pattern, title: "Started an experiment: \(name)",
                           body: "\(nights) nights, \(design == .alternate ? "alternate nights" : "a week on, a week off").")
    }

    static func end(_ experiment: KernExperiment) {
        var e = experiment
        e.ended = true
        update(e)
        UNUserNotificationCenter.current().removePendingNotificationRequests(
            withIdentifiers: e.plan.map { reminderPrefix + e.id + "." + $0.wakeDay })
        Task { await recordResult(e) }
    }

    static func setKept(_ kept: Bool, wakeDay: String, in experiment: KernExperiment) {
        var e = experiment
        if kept { e.notKept.remove(wakeDay) } else { e.notKept.insert(wakeDay) }
        update(e)
    }

    /// Ends an experiment whose last night has passed (at launch and from `checkMorning`).
    static func finishIfDone() {
        guard let e = active, let last = e.plan.last?.wakeDay, Repository.localDayKey(Date()) > last else { return }
        end(e)
    }

    // MARK: Notifications

    static func scheduleReminders(_ e: KernExperiment) {
        guard let minute = e.reminderMinute else { return }
        let center = UNUserNotificationCenter.current()
        for night in e.plan {
            guard let wake = KernExperiments.date(fromDay: night.wakeDay),
                  // LOCAL PATCH 181: a reminder set after midnight (before 04:00) belongs to the small hours of
                  // the wake day itself, not to the evening before, which was the night before.
                  let evening = Calendar.current.date(byAdding: .day, value: minute < 4 * 60 ? 0 : -1, to: wake) else { continue }
            var parts = Calendar.current.dateComponents([.year, .month, .day], from: evening)
            parts.hour = minute / 60
            parts.minute = minute % 60
            guard let when = Calendar.current.date(from: parts), when > Date() else { continue }
            let content = UNMutableNotificationContent()
            content.title = night.on ? "Tonight: on" : "Tonight: off"
            content.body = night.on ? "\(e.name), for your experiment." : "As usual tonight; \(e.name.lowercased()) is for the on nights."
            content.sound = nil
            center.add(UNNotificationRequest(identifier: reminderPrefix + e.id + "." + night.wakeDay, content: content,
                                             trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
        }
    }

    /// From `KernMorningQuestion.check`: the morning after an "on" night, ask once whether it was kept.
    static func checkMorning() {
        finishIfDone()
        guard let e = active else { return }
        let today = Repository.localDayKey(Date())
        guard let night = e.night(wakeDay: today), night.on,
              UserDefaults.standard.string(forKey: keptAskedKey) != today else { return }
        let asked = UserDefaults.standard.string(forKey: KernMorningQuestion.askedDayKey) == today
        guard asked || Calendar.current.component(.hour, from: Date()) >= 13 else { return }
        UserDefaults.standard.set(today, forKey: keptAskedKey)
        let content = UNMutableNotificationContent()
        content.title = "Kept to it last night?"
        content.body = "\(e.name). Hold to answer; a night you didn't is left out of the result."
        content.categoryIdentifier = category
        content.userInfo = ["id": e.id, "day": today]
        content.sound = nil
        Task {
            guard await KernBedtime.allowNotifications() else { return }
            try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "kern.experiment.kept.\(today)",
                                                                                    content: content, trigger: nil))
        }
    }

    static func handle(action: String, userInfo: [AnyHashable: Any]) {
        guard let id = userInfo["id"] as? String, let day = userInfo["day"] as? String,
              let e = all.first(where: { $0.id == id }) else { return }
        if action == kept { setKept(true, wakeDay: day, in: e) }
        if action == didnt { setKept(false, wakeDay: day, in: e) }
    }

    // MARK: Result

    struct Result {
        let rest: KernExperiment.Comparison?
        let charge: KernExperiment.Comparison?
        let hrv: KernExperiment.Comparison?
    }

    static func result(_ e: KernExperiment, repo: Repository) async -> Result {
        let rest = Dictionary(await KernSleepScore.shared.series(repo: repo, days: 120, readHealth: false)
            .map { ($0.day, $0.value) }, uniquingKeysWith: { _, b in b })
        var charge: [String: Double] = [:], hrv: [String: Double] = [:]
        for row in repo.days {
            if let r = row.recovery { charge[row.day] = r }
            if let h = row.avgHrv { hrv[row.day] = h }
        }
        return Result(rest: e.compare(rest), charge: e.compare(charge), hrv: e.compare(hrv))
    }

    static func verdict(_ c: KernExperiment.Comparison, name: String, metric: String, unit: String = "") -> String {
        let d = Int(c.difference.rounded())
        let gap = d == 0 ? "made no difference to \(metric)" : "came with \(abs(d))\(unit) \(d > 0 ? "more" : "less") \(metric)"
        let chance = Int((c.pValue * 100).rounded())
        let read: String
        if c.pValue < 0.05 { read = "likely real: shuffling the nights gave a gap this big \(max(chance, 1)) % of the time" }
        else if c.pValue < 0.2 { read = "maybe: shuffling the nights gave a gap this big \(chance) % of the time" }
        else { read = "which chance alone explains: shuffling the nights gave a gap this big \(chance) % of the time" }
        return "\(name) \(gap), \(read)."
    }

    static func recordResult(_ e: KernExperiment) async {
        guard let repo else { return }
        let r = await result(e, repo: repo)
        guard let rest = r.rest else {
            KernNoticed.record(.pattern, title: "Experiment ended: \(e.name)",
                               body: "Too few scored nights on one side for a result (needs \(KernExperiment.minimumEachSide) each).")
            return
        }
        var body = "Rest \(Int(rest.onMean.rounded())) on \(rest.onCount) on nights, \(Int(rest.offMean.rounded())) on \(rest.offCount) off."
        if let c = r.charge { body += " Charge \(signed(c.difference))." }
        KernNoticed.record(.pattern, title: verdict(rest, name: e.name, metric: "Rest"), body: body)
    }

    static func signed(_ v: Double, unit: String = "") -> String {
        let n = Int(v.rounded())
        return (n > 0 ? "+" : (n < 0 ? "−" : "±")) + "\(abs(n))\(unit)"
    }
}

extension Notification.Name {
    /// LOCAL PATCH 173: an experiment was started, changed or ended.
    static let kernExperimentsChanged = Notification.Name("kern.experiments.changed")
}

// MARK: - The Sleep tab's card

// MARK: - Setup

struct KernExperimentSetupView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = KernExperiments.ideas[0]
    @State private var custom = ""
    @State private var useCustom = false
    @State private var design = KernExperiment.Design.alternate
    @State private var nights = 14
    @State private var remind = true
    @State private var reminder = Calendar.current.date(from: DateComponents(hour: 22, minute: 30)) ?? Date()

    private var chosen: String { useCustom ? custom.trimmingCharacters(in: .whitespaces) : name }

    var body: some View {
        StatementScreen {
            StatementHeader(title: "New experiment", subtitle: "One habit, planned nights")
            StatementSectionLabel(text: "What to test")
            StatementCard {
                KernChipFlow(spacing: 8) {
                    ForEach(KernExperiments.ideas, id: \.self) { idea in chip(idea, on: !useCustom && name == idea) { name = idea; useCustom = false } }
                    chip("Your own…", on: useCustom) { useCustom = true }
                }
                if useCustom {
                    TextField("For example: reading instead of the phone", text: $custom)
                        .textFieldStyle(.roundedBorder).padding(.top, 10)
                }
            }
            StatementSectionLabel(text: "How")
            StatementCard {
                Picker("Design", selection: $design) {
                    Text("Alternate nights").tag(KernExperiment.Design.alternate)
                    Text("Week on, week off").tag(KernExperiment.Design.blocks)
                }
                .pickerStyle(.segmented)
                Stepper(value: $nights, in: (design == .blocks ? 14 : 10)...28, step: design == .blocks ? 7 : 2) {
                    StatementRow(label: "Length", value: "\(nights) nights")
                }
                .padding(.top, 8)
                StatementRow(label: "Judged by", value: "Rest, Charge, HRV")
                Toggle(isOn: $remind) { Text("Evening reminder").font(.kern(.body)) }
                if remind {
                    DatePicker("Time", selection: $reminder, displayedComponents: .hourAndMinute)
                }
                Button {
                    let parts = Calendar.current.dateComponents([.hour, .minute], from: reminder)
                    KernExperiments.begin(name: chosen, design: design, nights: nights,
                                          reminderMinute: remind ? (parts.hour ?? 22) * 60 + (parts.minute ?? 30) : nil)
                    dismiss()
                } label: {
                    Text("Start tonight")
                }
                .buttonStyle(KernButtonStyle(tint: Statement.sleep))   // LOCAL PATCH 184
                .disabled(chosen.isEmpty)
                .padding(.top, 12)
            }
            Text("Kern picks which nights are on, so it is not only the good evenings. The morning after an on night it asks whether you kept to it; a night you didn't is left out, not counted against you. A result needs at least \(KernExperiment.minimumEachSide) scored nights on each side.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 4)
        }
        .onChange(of: design) { _, d in nights = d == .blocks ? 14 : 14 }
    }

    private func chip(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.kern(.subheadline)).padding(.horizontal, 12).padding(.vertical, 8)
                .background(on ? Statement.sleep.opacity(0.25) : Statement.raised, in: Capsule())
                .overlay(Capsule().stroke(on ? Statement.sleep : .clear, lineWidth: 1.5))
                .foregroundStyle(Statement.text)
        }
        .buttonStyle(.kernPlain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - Running and the result

struct KernExperimentView: View {
    @EnvironmentObject private var repo: Repository
    let experimentId: String
    @State private var experiment: KernExperiment?
    @State private var result: KernExperiments.Result?
    @State private var confirmEnd = false

    private var today: String { Repository.localDayKey(Date()) }

    var body: some View {
        StatementScreen {
            if let e = experiment {
                StatementHeader(title: e.name, subtitle: e.ended ? "Finished" : "\(e.design == .alternate ? "Alternate nights" : "Week on, week off") · \(e.plan.count) nights")
                if !e.ended, let tonight = e.night(wakeDay: tomorrow) {
                    StatementCard {
                        Text("Tonight: \(tonight.on ? "on" : "off")").font(.kern(.headline))
                        Text(tonight.on ? "\(e.name)." : "As usual tonight.")
                            .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                    }
                }
                StatementSectionLabel(text: "The nights")
                StatementCard { calendar(e) }
                resultCard(e)
                if !e.ended {
                    Button("End the experiment now", role: .destructive) { confirmEnd = true }
                        .font(.kern(.subheadline)).padding(.horizontal, 4)
                }
                Text("Tap an on night that has passed to mark whether you kept to it. Nights you didn't are left out. The result compares the kept on nights with the off nights; the percentage is how often a random split of the same nights gave a gap at least as big, so under 5 % is unlikely to be luck.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 4)
            }
        }
        .alert("End the experiment?", isPresented: $confirmEnd) {
            Button("End and keep the result", role: .destructive) {
                if let e = experiment { KernExperiments.end(e) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("The reminders stop; the nights so far are compared.") }
        .task { await load() }
        .onReceive(NotificationCenter.default.publisher(for: .kernExperimentsChanged)) { _ in Task { await load() } }
    }

    /// LOCAL PATCH 202: the wake day of the night to come by the 04:00 day; at 01:00 "Tonight" named the next one.
    private var tomorrow: String { KernNeed.tonightWakeDay() }

    private func load() async {
        experiment = KernExperiments.all.first { $0.id == experimentId }
        if let e = experiment { result = await KernExperiments.result(e, repo: repo) }
    }

    private func calendar(_ e: KernExperiment) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 7), spacing: 5) {
            ForEach(e.plan, id: \.wakeDay) { night in
                let passed = night.wakeDay < tomorrow   // LOCAL PATCH 202: before 04:00 tonight's has not passed
                let skipped = e.notKept.contains(night.wakeDay)
                Button {
                    guard passed, night.on else { return }
                    KernExperiments.setKept(skipped, wakeDay: night.wakeDay, in: e)
                } label: {
                    VStack(spacing: 1) {
                        Text(evening(night.wakeDay, .weekday)).font(.kern(.caption2)).foregroundStyle(Statement.dim)
                        Text(evening(night.wakeDay, .day)).font(.kern(.footnote, .semibold)).monospacedDigit()
                        Text(skipped ? "missed" : (night.on ? "on" : "off")).font(.kern(.caption2))
                            .foregroundStyle(skipped ? Statement.heart : Statement.dim)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 5)
                    .background(night.on && !skipped ? Statement.sleep.opacity(0.28) : Statement.raised,
                                in: RoundedRectangle(cornerRadius: KernRadius.small))   // LOCAL PATCH 184: shared size
                    .overlay(RoundedRectangle(cornerRadius: KernRadius.small).stroke(night.wakeDay == tomorrow ? Statement.sleep : .clear, lineWidth: 1.5))   // LOCAL PATCH 184: shared size
                    .opacity(passed || night.wakeDay == tomorrow ? 1 : 0.6)
                }
                .buttonStyle(.kernPlain)
                .accessibilityLabel("\(evening(night.wakeDay, .day)) \(night.on ? "on" : "off")\(skipped ? ", not kept" : "")")
            }
        }
    }

    private enum Part { case weekday, day }

    /// The evening the night starts on (the wake day minus one), as the wearer thinks of it.
    private func evening(_ wakeDay: String, _ part: Part) -> String {
        guard let wake = KernExperiments.date(fromDay: wakeDay),
              let date = Calendar.current.date(byAdding: .day, value: -1, to: wake) else { return "" }
        switch part {
        case .weekday: return date.formatted(.dateTime.weekday(.abbreviated))
        case .day: return date.formatted(.dateTime.day())
        }
    }

    @ViewBuilder
    private func resultCard(_ e: KernExperiment) -> some View {
        StatementSectionLabel(text: e.ended ? "Result" : "So far")
        StatementCard {
            if let rest = result?.rest {
                HStack(spacing: 8) {
                    side("On, \(rest.onCount) nights", rest.onMean)
                    side("Off, \(rest.offCount) nights", rest.offMean)
                }
                Text(KernExperiments.verdict(rest, name: e.name, metric: "Rest")).font(.kern(.subheadline)).padding(.top, 10)
                    .fixedSize(horizontal: false, vertical: true)
                if let c = result?.charge { StatementRow(label: "Charge", value: KernExperiments.signed(c.difference)) }
                if let h = result?.hrv { StatementRow(label: "HRV", value: KernExperiments.signed(h.difference, unit: " ms")) }
            } else {
                Text("Needs \(KernExperiment.minimumEachSide) scored nights on each side.").font(.kern(.body))
                Text("On nights kept: \(keptCount(e)) · off nights: \(offCount(e)), so far.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.top, 2)
            }
        }
    }

    private func keptCount(_ e: KernExperiment) -> Int {
        e.plan.filter { $0.on && $0.wakeDay < tomorrow && !e.notKept.contains($0.wakeDay) }.count   // LOCAL PATCH 202
    }

    private func offCount(_ e: KernExperiment) -> Int { e.plan.filter { !$0.on && $0.wakeDay < tomorrow }.count }   // LOCAL PATCH 202

    private func side(_ label: String, _ value: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.kern(.caption)).foregroundStyle(Statement.dim)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("\(Int(value.rounded()))").font(.kern(size: 26, .semibold)).monospacedDigit()
                Text("Rest").font(.kern(.caption)).foregroundStyle(Statement.dim)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Statement.raised, in: RoundedRectangle(cornerRadius: KernRadius.medium))   // LOCAL PATCH 184: shared size
    }
}
