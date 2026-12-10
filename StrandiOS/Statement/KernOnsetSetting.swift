import Foundation
import SwiftUI
import UserNotifications
import StrandAnalytics
import StrandCore

// LOCAL PATCH (Kern 1.1.3): the wearer's falling-asleep sensitivity (`OnsetSensitivity`), kept between
// launches, and the answers they gave in the onset test, so a second run does not ask again.
enum KernOnsetSetting {
    static let multipleKey = "local.onset.largeMultiple"
    static let answersKey = "local.onset.answers"
    /// The last change: the level before it, when, and whether by hand or from the test.
    static let previousKey = "local.onset.previous"
    static let changedAtKey = "local.onset.changedAt"
    static let changedByKey = "local.onset.changedBy"

    enum Source: String { case hand, test }

    struct Change {
        let previous: Double
        let at: Date
        let by: Source
    }

    static var lastChange: Change? {
        let d = UserDefaults.standard
        guard let previous = d.object(forKey: previousKey) as? Double,
              let at = d.object(forKey: changedAtKey) as? Double else { return nil }
        return Change(previous: previous, at: Date(timeIntervalSince1970: at),
                      by: Source(rawValue: d.string(forKey: changedByKey) ?? "") ?? .hand)
    }

    /// At launch, before any night is staged.
    static func applyStored() {
        OnsetSensitivity.apply(UserDefaults.standard.object(forKey: multipleKey) as? Double)
    }

    static var multiple: Double { OnsetSensitivity.current }

    /// Saves and puts in force; the caller re-scores the recent nights (Recalculate) so they follow it.
    static func set(_ multiple: Double, by source: Source) {
        let value = OnsetSensitivity.clamped(multiple)
        let before = OnsetSensitivity.current
        if value != before {
            UserDefaults.standard.set(before, forKey: previousKey)
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: changedAtKey)
            UserDefaults.standard.set(source.rawValue, forKey: changedByKey)
        }
        if value == OnsetSensitivity.defaultMultiple {
            UserDefaults.standard.removeObject(forKey: multipleKey)
        } else {
            UserDefaults.standard.set(value, forKey: multipleKey)
        }
        OnsetSensitivity.apply(value)
    }

    /// Night (in-bed start) → when the wearer said they fell asleep. Kept for the last 60 nights.
    static var answers: [Int: Int] {
        get {
            let raw = UserDefaults.standard.dictionary(forKey: answersKey) as? [String: Int] ?? [:]
            return Dictionary(uniqueKeysWithValues: raw.compactMap { key, value in Int(key).map { ($0, value) } })
        }
        set {
            let kept = newValue.sorted { $0.key > $1.key }.prefix(60)
            UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: kept.map { (String($0.key), $0.value) }),
                                      forKey: answersKey)
        }
    }
}

// MARK: - Settings › Sleep tracking › Falling asleep

/// The level's name: a preset's, or the multiple for one the test chose between them.
@MainActor
func kernOnsetName(_ multiple: Double) -> String {
    OnsetSensitivity.preset(for: multiple)?.name ?? "\(Int(multiple.rounded()))×"
}

/// The settings that give a start, in words: "Normal · Restless", or "only 6×".
@MainActor
private func kernOnsetWho(_ multiples: [Double]) -> String {
    let named = multiples.compactMap { OnsetSensitivity.preset(for: $0)?.name }
    if !named.isEmpty { return named.joined(separator: " · ") }
    guard let first = multiples.first, let last = multiples.last else { return "" }
    return first == last ? "only \(Int(first))×" : "\(Int(first))–\(Int(last))×"
}

private func kernClock(_ ts: Int) -> String {
    Statement.clock(Date(timeIntervalSince1970: TimeInterval(ts)))
}

/// The first minutes from going to bed: one bar a minute (log scale), red where a minute counts as awake at
/// `multiple`, the level's line across, and a mark at each start.
struct KernOnsetChart: View {
    let night: OnsetCalibration.NightResult
    let multiple: Double
    var marks: [(ts: Int, picked: Bool)] = []

    var body: some View {
        VStack(spacing: 2) {
            Canvas { context, size in
                guard let floor = night.floor, floor > 0 else { return }
                let lo = log(0.004), hi = log(0.320)
                func y(_ v: Double) -> CGFloat {
                    size.height - CGFloat((log(min(0.320, max(0.004, v))) - lo) / (hi - lo)) * (size.height - 8)
                }
                let count = max(1, night.motion.count)
                let width = size.width / CGFloat(count)
                let line = floor * multiple
                for (i, value) in night.motion.enumerated() {
                    guard let value else { continue }
                    let top = y(value)
                    let rect = CGRect(x: CGFloat(i) * width + 0.3, y: top, width: max(0.6, width - 0.6), height: size.height - top)
                    context.fill(Path(roundedRect: rect, cornerRadius: 1),
                                 with: .color(value >= line ? Statement.heart : Statement.dim.opacity(0.45)))
                }
                var level = Path()
                level.move(to: CGPoint(x: 0, y: y(line)))
                level.addLine(to: CGPoint(x: size.width, y: y(line)))
                context.stroke(level, with: .color(Statement.text.opacity(0.8)), lineWidth: 1)
                for mark in marks {
                    let x = CGFloat(mark.ts - night.inBed) / 60 * width
                    guard x >= 0, x <= size.width else { continue }
                    var path = Path()
                    path.move(to: CGPoint(x: x, y: 4))
                    path.addLine(to: CGPoint(x: x, y: size.height))
                    let color = mark.picked ? Statement.good : Statement.sleep
                    context.stroke(path, with: .color(color), lineWidth: 1.6)
                    context.fill(Path(ellipseIn: CGRect(x: x - 3, y: 1, width: 6, height: 6)), with: .color(color))
                }
            }
            .frame(height: 84)
            HStack {
                ForEach(Array(stride(from: 0, through: max(0, night.motion.count - 1), by: 30)), id: \.self) { minute in
                    Text(kernClock(night.inBed + minute * 60))
                    if minute + 30 <= night.motion.count - 1 { Spacer(minLength: 0) }
                }
            }
            .font(.kern(.caption2)).foregroundStyle(Statement.dim).monospacedDigit()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Movement in the first \(night.motion.count) minutes in bed")
    }
}

struct KernFallingAsleepView: View {
    // LOCAL PATCH (Kern 1.1.5): read, not watched. It publishes with every heartbeat and nothing here shows that (KernWatch).
    private var model: AppModel { KernWatched.model }
    @State private var multiple = KernOnsetSetting.multiple
    @State private var lastNight: OnsetCalibration.NightResult?
    @State private var rescoring = false
    @State private var change = KernOnsetSetting.lastChange

    /// Now, Kern's default, and what it was before the last change, with a way back to either.
    private var levelCard: some View {
        let standard = OnsetSensitivity.defaultMultiple
        return StatementCard {
            StatementCardTitle(title: "Your level")
            row("Now", kernOnsetName(multiple))
            StatementRule()
            row("Kern's default", kernOnsetName(standard))
            if let change, change.previous != multiple {
                StatementRule()
                row("Before", "\(kernOnsetName(change.previous)) · until \(change.at.formatted(.dateTime.day().month(.abbreviated)))")
                Text(change.by == .test ? "Changed by Find my setting" : "Changed by you")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.bottom, 6)
            }
            if multiple != standard {
                backButton("Back to \(kernOnsetName(standard)), Kern's default") { choose(standard, by: .hand) }
            }
            if let change, change.previous != multiple, change.previous != standard {
                backButton("Back to \(kernOnsetName(change.previous))") { choose(change.previous, by: .hand) }
            }
        }
    }

    private func backButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.kern(.subheadline, .semibold))
                .frame(maxWidth: .infinity).padding(.vertical, 10)
                .background(Capsule().fill(Statement.raised))
        }
        .buttonStyle(.plain)
        .padding(.vertical, 4)
    }

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Falling asleep",
                            subtitle: "How big a movement early in the night means you were still awake")
            StatementCard {
                KernOnsetLevelPicker(multiple: multiple) { choose($0, by: .hand) }
                    .padding(.vertical, 8)
                Text(levelDetail)
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                    .fixedSize(horizontal: false, vertical: true).padding(.bottom, 10)
            }
            levelCard
            if rescoring {
                KernSettingsNote(text: "Re-scoring your last 21 nights with \(kernOnsetName(multiple))…")
            }
            if let night = lastNight {
                StatementCard {
                    StatementCardTitle(title: "Last night", note: "in bed \(kernClock(night.inBed))")
                    let mine = night.start(at: multiple)
                    KernOnsetChart(night: night, multiple: multiple,
                                   marks: mine.map { [(ts: $0, picked: true)] } ?? [])
                    HStack(spacing: 12) {
                        legend(Statement.heart, "counts as awake")
                        legend(Statement.dim.opacity(0.45), "movement")
                    }
                    .padding(.top, 4)
                    if let mine {
                        StatementRule().padding(.top, 8)
                        row("Asleep from, at \(kernOnsetName(multiple))", kernClock(mine))
                        ForEach(night.options.filter { $0.start != mine }, id: \.start) { option in
                            StatementRule()
                            let minutes = (option.start - mine) / 60
                            row("At \(kernOnsetWho(option.multiples))",
                                "\(kernClock(option.start)) · \(abs(minutes)) min \(minutes > 0 ? "less" : "more") sleep")
                        }
                    }
                }
            }
            StatementCard {
                NavigationLink {
                    KernOnsetTestView(current: $multiple) { choose($0, by: .test) }
                } label: {
                    KernSettingsRowLabel(title: "Find my setting",
                                         detail: "Tries every level on your last 21 nights and asks you about the few nights where they disagree",
                                         symbol: "wand.and.stars", tint: Statement.good)
                }
                .buttonStyle(.kernPlain)
            }
            KernSettingsNote(text: "Changing it re-scores your last 21 nights. Older nights keep the level they were scored with. Nothing here is perfect: check a few mornings that the start matches when you fell asleep.")
        }
        .kernPage("Falling asleep")
        .task { await loadLastNight() }
    }

    private var levelDetail: String {
        if let preset = OnsetSensitivity.preset(for: multiple) {
            return "\(preset.name): \(preset.detail). A movement about \(Int(multiple)) times bigger than yours while asleep counts as awake."
        }
        return "Set by the test: a movement about \(Int(multiple)) times bigger than yours while asleep counts as awake."
    }

    private func legend(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 8, height: 8)
            Text(text)
        }
        .font(.kern(.caption2)).foregroundStyle(Statement.dim)
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).font(.kern(.subheadline))
            Spacer(minLength: 8)
            Text(value).font(.kern(.subheadline)).foregroundStyle(Statement.dim).monospacedDigit()
        }
        .padding(.vertical, 8)
    }

    private func loadLastNight() async {
        lastNight = await model.repo.onsetTestResults(answers: [:], limit: 1).first
    }

    private func choose(_ value: Double, by source: KernOnsetSetting.Source) {
        guard value != multiple else { return }
        KernOnsetSetting.set(value, by: source)
        change = KernOnsetSetting.lastChange
        multiple = KernOnsetSetting.multiple
        rescoring = true
        Task {
            _ = await model.intelligence.manuallyReanalyzeRecent()
            rescoring = false
        }
    }
}

/// Still · Normal · Restless · Very restless, and the test's own level when it is none of them.
struct KernOnsetLevelPicker: View {
    let multiple: Double
    let pick: (Double) -> Void

    var body: some View {
        let levels = OnsetSensitivity.presets.map(\.multiple)
            + (OnsetSensitivity.preset(for: multiple) == nil ? [multiple] : [])
        KernOnsetFlow(spacing: 6) {
            ForEach(levels.sorted(), id: \.self) { level in
                Button { pick(level) } label: {
                    Text(kernOnsetName(level))
                        .font(.kern(.subheadline, level == multiple ? .semibold : .regular))
                        .foregroundStyle(level == multiple ? Statement.ground : Statement.text)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(Capsule().fill(level == multiple ? Statement.good : Statement.raised))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(level == multiple ? .isSelected : [])
            }
        }
    }
}

/// Chips that wrap onto a second line.
struct KernOnsetFlow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += line + spacing; line = 0 }
            x += size.width + spacing
            widest = max(widest, x - spacing)
            line = max(line, size.height)
        }
        return CGSize(width: min(width, widest), height: y + line)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, line: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX { x = bounds.minX; y += line + spacing; line = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            line = max(line, size.height)
        }
    }
}

// MARK: - Find my setting

struct KernOnsetTestView: View {
    // LOCAL PATCH (Kern 1.1.5): read, not watched. It publishes with every heartbeat and nothing here shows that (KernWatch).
    private var model: AppModel { KernWatched.model }
    @Environment(\.dismiss) private var dismiss
    @Binding var current: Double
    let use: (Double) -> Void

    @State private var results: [OnsetCalibration.NightResult]?
    /// Answers given on this page: night → the start picked, or nil for "Not sure".
    @State private var picked: [Int: Int?] = [:]

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Find my setting", subtitle: subtitle)
            if let results {
                content(results)
            } else {
                StatementCard {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Trying every level on your last 21 nights…").font(.kern(.subheadline))
                    }
                    .padding(.vertical, 12)
                }
            }
        }
        .kernPage("Find my setting")
        .task {
            let saved = KernOnsetSetting.answers
            let loaded = await model.repo.onsetTestResults(answers: saved)
            for night in loaded where night.disputed {
                if let answer = saved[night.inBed] { picked[night.inBed] = nearest(night, answer)?.start }
            }
            results = loaded
            if loaded.count >= OnsetCalibration.minimumNights { KernOnsetReview.finish() }
        }
    }

    private var disputed: [OnsetCalibration.NightResult] { (results ?? []).filter(\.disputed) }

    private var subtitle: String {
        guard let results else { return "" }
        if results.count < OnsetCalibration.minimumNights { return "" }
        let agree = results.count - disputed.count
        if disputed.isEmpty { return "\(results.count) nights tried at every level" }
        return "\(results.count) nights tried at every level. On \(agree) they all agree. \(disputed.count == 1 ? "This one depends" : "These \(disputed.count) depend") on it:"
    }

    @ViewBuilder
    private func content(_ results: [OnsetCalibration.NightResult]) -> some View {
        if results.count < OnsetCalibration.minimumNights {
            StatementCard {
                Text("The test needs at least \(OnsetCalibration.minimumNights) nights with the strap on; Kern has \(results.count) from the last three weeks. Try again in a few days.")
                    .font(.kern(.subheadline)).fixedSize(horizontal: false, vertical: true).padding(.vertical, 10)
            }
        } else if disputed.isEmpty {
            StatementCard {
                Text("Every level gives the same start on all of them, so the level makes no difference for you right now. \(kernOnsetName(current)) is fine.")
                    .font(.kern(.subheadline)).fixedSize(horizontal: false, vertical: true).padding(.vertical, 10)
            }
        } else {
            let answered = disputed.filter { picked[$0.inBed] != nil }.count
            ProgressView(value: Double(answered), total: Double(disputed.count))
                .tint(Statement.good).padding(.horizontal, 4)
            ForEach(disputed, id: \.inBed) { night in nightCard(night) }
            KernSettingsNote(text: "Answer the ones you remember; two or three are enough. Your answers are kept for next time.")
            result
        }
    }

    private func nightCard(_ night: OnsetCalibration.NightResult) -> some View {
        let choice = picked[night.inBed] ?? nil
        let notSure = picked[night.inBed] != nil && choice == nil
        return StatementCard {
            StatementCardTitle(title: Date(timeIntervalSince1970: TimeInterval(night.end))
                                .formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)),
                               note: "in bed \(kernClock(night.inBed))")
            KernOnsetChart(night: night, multiple: current,
                           marks: night.options.map { (ts: $0.start, picked: $0.start == choice) })
            Text("When did you fall asleep?").font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.top, 6)
            HStack(spacing: 6) {
                ForEach(night.options, id: \.start) { option in
                    choiceButton(kernClock(option.start), kernOnsetWho(option.multiples), on: choice == option.start) {
                        answer(night, option.start)
                    }
                }
                choiceButton("Not sure", "skip", on: notSure) { answer(night, nil) }
            }
            .padding(.vertical, 8)
        }
    }

    private func choiceButton(_ title: String, _ detail: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Text(title).font(.kern(.subheadline, .semibold)).monospacedDigit()
                Text(detail).font(.kern(.caption2)).foregroundStyle(Statement.dim)
                    .multilineTextAlignment(.center).lineLimit(3).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 8).padding(.horizontal, 4)
            .background(RoundedRectangle(cornerRadius: 10).fill(Statement.raised))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(on ? Statement.good : .clear, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func answer(_ night: OnsetCalibration.NightResult, _ start: Int?) {
        picked[night.inBed] = .some(start)
        var saved = KernOnsetSetting.answers
        saved[night.inBed] = start
        KernOnsetSetting.answers = saved
    }

    private func nearest(_ night: OnsetCalibration.NightResult, _ ts: Int) -> OnsetCalibration.Option? {
        night.options.min { abs($0.start - ts) < abs($1.start - ts) }
    }

    @ViewBuilder
    private var result: some View {
        let answers = picked.compactMapValues { $0 }
        let recommendation = OnsetCalibration.recommend(disputed, answers: answers, current: current)
        if recommendation.answered > 0 {
            StatementSectionLabel(text: "Your setting")
            StatementCard {
                if let best = recommendation.multiple {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Best fit").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        Text(kernOnsetName(best)).font(.kern(.title, .bold))
                        Text(bestDetail(best, recommendation))
                            .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10)
                } else {
                    Text("None of the levels gives the times you picked.")
                        .font(.kern(.subheadline)).padding(.vertical, 10)
                }
            }
            StatementCard {
                ForEach(OnsetCalibration.candidates, id: \.self) { level in
                    scoreRow(level, recommendation)
                }
            }
            .padding(.top, 2)
            if let best = recommendation.multiple, best != current {
                Button { use(best); current = best; dismiss() } label: {
                    Text("Use \(kernOnsetName(best))").font(.kern(.body, .semibold)).foregroundStyle(Statement.ground)
                        .frame(maxWidth: .infinity).padding(.vertical, 12)
                        .background(Capsule().fill(Statement.good))
                }
                .buttonStyle(.plain)
                Button { dismiss() } label: {
                    Text("Keep \(kernOnsetName(current))").font(.kern(.body, .semibold))
                        .frame(maxWidth: .infinity).padding(.vertical, 12)
                        .background(Capsule().fill(Statement.raised))
                }
                .buttonStyle(.plain)
                KernSettingsNote(text: "Using it re-scores your last 21 nights. The Falling asleep page keeps \(kernOnsetName(current)) as \"Before\", with a button back to it.")
            }
        }
    }

    private func bestDetail(_ best: Double, _ r: OnsetCalibration.Recommendation) -> String {
        let of = "Right on \(r.agreeing) of \(r.answered) night\(r.answered == 1 ? "" : "s") you answered."
        if best == current { return "\(of) That's what you have now, so nothing needs changing." }
        return "\(of) \(kernOnsetName(current)), what you have now, was right on \(r.scores[current] ?? 0)."
    }

    private func scoreRow(_ level: Double, _ r: OnsetCalibration.Recommendation) -> some View {
        let score = r.scores[level] ?? 0
        let best = level == r.multiple
        return HStack(spacing: 8) {
            Text(kernOnsetName(level) + (level == current ? " (now)" : level == OnsetSensitivity.defaultMultiple ? " (default)" : ""))
                .font(.kern(.footnote, best ? .semibold : .regular)).frame(width: 118, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Statement.raised)
                    Capsule().fill(best ? Statement.good : Statement.dim)
                        .frame(width: geo.size.width * CGFloat(score) / CGFloat(max(1, r.answered)))
                }
            }
            .frame(height: 6)
            Text("\(score) of \(r.answered)").font(.kern(.caption)).foregroundStyle(Statement.dim)
                .monospacedDigit().fixedSize()
        }
        .padding(.vertical, 6)
    }
}

// MARK: - The prompt to check, instead of leaving people to find the setting themselves

/// Once the test has its ten nights, Kern asks once: a card on the Sleep tab's Night part, a notification, and a
/// line in Noticed. "Not now" puts it off a week; running the test ends it for good.
@MainActor
enum KernOnsetReview {
    static let doneKey = "local.onset.reviewDone"
    static let snoozeKey = "local.onset.reviewSnoozedUntil"
    static let notifiedKey = "local.onset.reviewNotified"
    static let checkedDayKey = "local.onset.reviewCheckedDay"
    /// Test Centre: show the card now, whatever the nights.
    static let forceKey = "local.onset.reviewForce"
    static let requestId = "kern.onset.review"
    static let snoozeDays = 7

    static var finished: Bool { UserDefaults.standard.bool(forKey: doneKey) }

    static var snoozed: Bool {
        Date().timeIntervalSince1970 < UserDefaults.standard.double(forKey: snoozeKey)
    }

    /// Whether the card should show (reads the nights; cheap, no samples).
    static func due(repo: Repository) async -> Bool {
        if UserDefaults.standard.bool(forKey: forceKey) { return true }
        guard !finished, !snoozed else { return false }
        return await repo.onsetTestNightCount() >= OnsetCalibration.minimumNights
    }

    /// From the morning check on unlock: once a day at most, the notification and the Noticed line, once ever.
    static func check(repo: Repository) {
        let today = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970
        guard !finished, !UserDefaults.standard.bool(forKey: notifiedKey),
              UserDefaults.standard.double(forKey: checkedDayKey) < today else { return }
        UserDefaults.standard.set(today, forKey: checkedDayKey)
        Task {
            guard await due(repo: repo) else { return }
            UserDefaults.standard.set(true, forKey: notifiedKey)
            let title = "Check when you fall asleep"
            let body = "Kern has \(OnsetCalibration.minimumNights) nights of yours now. A minute on the Sleep tab tells it whether it gets the time you fall asleep right."
            KernNoticed.record(.sleep, title: title, body: body)
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            guard [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus) else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            try? await UNUserNotificationCenter.current().add(
                UNNotificationRequest(identifier: requestId, content: content, trigger: nil))
        }
    }

    static func snooze() {
        UserDefaults.standard.set(Date().timeIntervalSince1970 + Double(snoozeDays) * 86_400, forKey: snoozeKey)
        UserDefaults.standard.set(false, forKey: forceKey)
    }

    /// The test ran with enough nights: never ask again.
    static func finish() {
        UserDefaults.standard.set(true, forKey: doneKey)
        UserDefaults.standard.set(false, forKey: forceKey)
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [requestId])
    }
}

/// On the Sleep tab's Night part while the check is due (the page asks `KernOnsetReview.due`).
struct KernOnsetReviewCard: View {
    // LOCAL PATCH (Kern 1.1.5): read, not watched. It publishes with every heartbeat and nothing here shows that (KernWatch).
    private var model: AppModel { KernWatched.model }
    @State private var multiple = KernOnsetSetting.multiple
    let dismissed: () -> Void

    var body: some View {
        StatementCard {
            StatementCardTitle(title: "Falling asleep")
            Text("Kern has \(OnsetCalibration.minimumNights) nights of yours now. Check that it gets the time you fall asleep right: Kern shows the few nights where it isn't sure, and you pick what you remember. About a minute.")
                .font(.kern(.subheadline)).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                NavigationLink {
                    KernOnsetTestView(current: $multiple) { value in
                        KernOnsetSetting.set(value, by: .test)
                        Task { _ = await model.intelligence.manuallyReanalyzeRecent() }
                    }
                } label: {
                    Text("Check now").font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.ground)
                        .frame(maxWidth: .infinity).padding(.vertical, 10)
                        .background(Capsule().fill(Statement.good))
                }
                .buttonStyle(.plain)
                Button {
                    KernOnsetReview.snooze()
                    withAnimation { dismissed() }
                } label: {
                    Text("Not now").font(.kern(.subheadline, .semibold))
                        .frame(maxWidth: .infinity).padding(.vertical, 10)
                        .background(Capsule().fill(Statement.raised))
                }
                .buttonStyle(.plain)
            }
            .padding(.vertical, 10)
        }
        .onAppear { multiple = KernOnsetSetting.multiple }
    }
}
