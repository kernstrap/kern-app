import SwiftUI
import StrandAnalytics
import StrandCore
import WhoopStore

// LOCAL PATCH 163 (not upstream): "What was going on?" for a night, after OpenStrap Edge's rough-night question
// (an idea only; no code taken).
//
// The tags are ordinary journal answers (`journal` table, the wake-day convention), the same rows the illness
// watch already reads through `JournalCause` and the effect ranking reads, so nothing new is stored. Into the
// algorithm: a wake day tagged alcohol or feeling ill is left out of every Charge baseline
// (`ChargeBaselines.excludedDays`), and the days after it are scored again.
enum KernNightTag: String, CaseIterable, Identifiable {
    case alcohol, lateMeal, screen, caffeine, stressed, ill, lateWorkout, hotRoom, travel, nothing
    var id: String { rawValue }

    var title: String {
        switch self {
        case .alcohol: return "Alcohol"
        case .lateMeal: return "Late meal"
        case .screen: return "Late screen"
        case .caffeine: return "Caffeine after 2 pm"
        case .stressed: return "Stressed"
        case .ill: return "Feeling ill"
        case .lateWorkout: return "Late workout"
        case .hotRoom: return "Hot room"
        case .travel: return "Travel"
        case .nothing: return "Nothing I know of"
        }
    }

    /// The journal question it is stored under: the starter questions where one fits, so imported and
    /// earlier answers line up; Kern's own wording otherwise.
    var question: String {
        switch self {
        case .alcohol: return "Did you drink any alcohol?"
        case .lateMeal: return "Did you eat close to bedtime?"
        case .screen: return "Did you view a screen in bed?"
        case .caffeine: return "Did you have caffeine late in the day?"
        case .stressed: return "Did you feel stressed?"
        case .ill: return "Did you feel sick or ill?"
        case .lateWorkout: return "Did you work out late in the day?"
        case .hotRoom: return "Was your bedroom hot?"
        case .travel: return "Did you travel?"
        case .nothing: return "Rough night, no known cause"
        }
    }

    /// The illness watch's cause key, written into the notes so it reads the same whatever the wording.
    var cause: JournalCause? {
        switch self {
        case .alcohol: return .alcohol
        case .ill: return .sick
        case .stressed: return .stress
        case .travel: return .travel
        case .lateWorkout: return .hardWorkout
        default: return nil
        }
    }

    /// A night tagged with one of these is out of the ordinary for the body, not only for sleep: it stays out
    /// of the Charge baselines.
    var leavesBaseline: Bool { self == .alcohol || self == .ill }

    static func from(question: String) -> KernNightTag? { allCases.first { $0.question == question } }
}

@MainActor
enum KernRoughNight {
    static let excludedKey = "local.roughNight.excludedDays"
    /// A night counts as rough for the morning question when Rest is this far under the usual, or under 55.
    static let roughDrop = 12.0, roughFloor = 55.0

    /// At launch, before any analysis: the days left out of the baselines, as last saved.
    static func start() {
        ChargeBaselines.excludedDays = Set(UserDefaults.standard.stringArray(forKey: excludedKey) ?? [])
    }

    /// The tags stored for a wake day.
    static func tags(day: String, repo: Repository) async -> (tags: Set<KernNightTag>, drinks: Int?) {
        let entries = await repo.journalEntries(days: 400).filter { $0.day == day && $0.answeredYes }
        var found = Set<KernNightTag>(), drinks: Int?
        for entry in entries {
            guard let tag = KernNightTag.from(question: entry.question) else { continue }
            found.insert(tag)
            if tag == .alcohol, let value = entry.numericValue { drinks = Int(value.rounded()) }
        }
        return (found, drinks)
    }

    /// Writes the night's tags (removing the ones taken off), updates the baseline exclusions, and scores the
    /// days after it again when that set changed.
    static func save(day: String, tags: Set<KernNightTag>, drinks: Int?, repo: Repository, appModel: AppModel?) async {
        let before = await self.tags(day: day, repo: repo).tags
        if let store = await repo.storeHandle() {
            for tag in before.subtracting(tags) {
                _ = try? await store.deleteJournal(deviceId: Repository.journalDeviceId, day: day, question: tag.question)
            }
        }
        for tag in tags {
            let notes = tag.cause.map { $0.key }
            if tag == .alcohol, let drinks, drinks > 0 {
                await repo.saveJournalNumeric(day: day, question: tag.question, value: Double(drinks), notes: notes)
            } else {
                await repo.saveJournalAnswer(day: day, question: tag.question, answeredYes: true, notes: notes)
            }
        }
        if !tags.isEmpty {
            KernNoticed.record(.tag, title: "Tagged the night to \(shortDay(day))",
                               body: tags.sorted { $0.rawValue < $1.rawValue }.map(\.title).joined(separator: ", "))
        }
        await refreshExclusions(repo: repo, rescoreFrom: before.contains(where: \.leavesBaseline)
                                    != tags.contains(where: \.leavesBaseline) ? day : nil, appModel: appModel)
    }

    /// Rebuilds the excluded set from the whole journal (so an answer given elsewhere counts too).
    static func refreshExclusions(repo: Repository, rescoreFrom day: String? = nil, appModel: AppModel?) async {
        let entries = await repo.journalEntries(days: 400)
        let days = Set(entries.filter { $0.answeredYes && (KernNightTag.from(question: $0.question)?.leavesBaseline ?? false) }
            .map(\.day))
        ChargeBaselines.excludedDays = days
        UserDefaults.standard.set(days.sorted(), forKey: excludedKey)
        if let day {
            SleepNightEditor.scheduleRescore(wakeDays: [day], required: true, repo: repo, appModel: appModel)
        }
    }

    static func shortDay(_ day: String) -> String {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3,
              let date = Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
        else { return day }
        return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }

    /// Whether a night's Rest is well under the usual (the morning question's fourth button).
    static func isRough(rest: Double, usual: Double?) -> Bool {
        rest < roughFloor || (usual.map { rest <= $0 - roughDrop } ?? false)
    }
}

/// The page: the night, the tags, Save.
struct KernRoughNightView: View {
    @EnvironmentObject private var repo: Repository
    @Environment(\.dashboardAppModel) private var appModel
    @Environment(\.dismiss) private var dismiss
    let wakeDay: String
    let headline: String
    let detail: String

    @State private var chosen = Set<KernNightTag>()
    @State private var drinks = 0
    @State private var loaded = false
    @State private var saving = false

    var body: some View {
        StatementScreen {
            StatementHeader(title: "What happened?", subtitle: headline)
            StatementCard {
                Text(headline).font(.kern(.headline))
                Text(detail).font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.top, 2)
            }
            StatementSectionLabel(text: "What was going on? Pick any")
            StatementCard {
                KernChipFlow(spacing: 8) {
                    ForEach(KernNightTag.allCases) { tag in
                        let on = chosen.contains(tag)
                        Button { toggle(tag) } label: {
                            Text(tag.title).font(.kern(.subheadline))
                                .padding(.horizontal, 12).padding(.vertical, 8)
                                .background(on ? Statement.sleep.opacity(0.25) : Statement.raised, in: Capsule())
                                .overlay(Capsule().stroke(on ? Statement.sleep : .clear, lineWidth: 1.5))
                                .foregroundStyle(Statement.text)
                        }
                        .buttonStyle(.kernPlain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                if chosen.contains(.alcohol) {
                    Stepper(value: $drinks, in: 0...20) {
                        Text(drinks == 0 ? "Drinks: not counted" : "Drinks: \(drinks)").font(.kern(.subheadline))
                    }
                    .padding(.top, 12)
                }
                Button {
                    saving = true
                    Task {
                        await KernRoughNight.save(day: wakeDay, tags: chosen, drinks: drinks > 0 ? drinks : nil,
                                                  repo: repo, appModel: appModel)
                        saving = false
                        dismiss()
                    }
                } label: {
                    Text(saving ? "Saving…" : "Save")
                }
                .buttonStyle(KernButtonStyle(tint: Statement.sleep))   // LOCAL PATCH 184
                .disabled(!loaded || saving)
                .padding(.top, 14)
            }
            Text("Alcohol and feeling ill keep the night out of the usual levels Charge compares against, so the next normal night is judged fairly. Every tag also feeds the patterns in Noticed.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 4)
        }
        .task {
            let stored = await KernRoughNight.tags(day: wakeDay, repo: repo)
            chosen = stored.tags
            drinks = stored.drinks ?? 0
            loaded = true
        }
    }

    private func toggle(_ tag: KernNightTag) {
        if tag == .nothing {
            chosen = chosen.contains(.nothing) ? [] : [.nothing]
        } else {
            chosen.remove(.nothing)
            if chosen.contains(tag) { chosen.remove(tag) } else { chosen.insert(tag) }
        }
    }
}

/// Chips that wrap onto as many lines as they need.
struct KernChipFlow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width { y += line + spacing; x = 0; line = 0 }
            x += size.width + spacing
            line = max(line, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, width), height: y + line)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, line: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX { y += line + spacing; x = bounds.minX; line = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            line = max(line, size.height)
        }
    }
}
