import SwiftUI
import StrandAnalytics
import StrandCore
import WhoopStore

// LOCAL PATCH 123 (not upstream): the activities the strap noticed, on Energy, to add or turn down. Upstream's
// detector (`ActivitySuggestions`, fork decision 2026-10-31) stores what it finds and asks about it only on
// the upstream Today screen, which Kern does not show. Detection was off (Settings › Training › Finding
// activities, default off). Both go through `ActivitySuggestionCenter`, so they land in upstream's answer
// table like any other answer.
//
// What he saved a kind as is what Add offers next time.

/// What the answers say about which spans to ask about and what to call them.
struct KernActivityLearning: Equatable {
    /// Walks this many minutes or shorter are held back.
    var walkMinutes: Double?
    /// Heart-rate spans this light (Edwards load) or lighter are held back.
    var heartRateLoad: Double?
    /// The sport each detected kind was saved as most often.
    var sports: [String: String] = [:]
    var declined = 0
    var accepted = 0

    /// How many turned-down spans it takes before any are held back.
    static let minimumDeclines = 3
    /// How far back answers count.
    static let days = 180

    static func learn(_ answers: [ActivitySuggestionAnswer]) -> Self {
        var out = Self()
        func feature(_ a: ActivitySuggestionAnswer) -> Double? {
            switch a.track {
            case .walk: return Double(a.candidateEndTs - a.candidateStartTs) / 60
            case .heartRate: return a.shownScore
            }
        }
        func isYes(_ a: ActivitySuggestionAnswer) -> Bool { a.answer == .walk || a.answer == .sport }
        for track in ActivitySuggestionAnswer.Track.allCases {
            let own = answers.filter { $0.track == track }
            let no = own.filter { !isYes($0) }.compactMap(feature)
            let yes = own.filter(isYes).compactMap(feature)
            let value = bar(declined: no, accepted: yes)
            switch track {
            case .walk: out.walkMinutes = value
            case .heartRate: out.heartRateLoad = value
            }
        }
        out.declined = answers.filter { !isYes($0) }.count
        out.accepted = answers.filter(isYes).count
        var counts: [String: [String: Int]] = [:]
        for a in answers where isYes(a) {
            guard let kind = a.shownKind else { continue }
            let sport = a.answer == .walk ? "Walking" : (a.sport ?? "")
            guard !sport.isEmpty else { continue }
            counts[kind, default: [:]][sport, default: 0] += 1
        }
        for (kind, bySport) in counts {
            out.sports[kind] = bySport.max { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) }?.key
        }
        return out
    }

    /// Nil below `minimumDeclines`.
    static func bar(declined: [Double], accepted: [Double]) -> Double? {
        let ceiling = accepted.min() ?? .infinity
        let below = declined.filter { $0 < ceiling }.sorted()
        guard below.count >= minimumDeclines else { return nil }
        return below[Int((Double(below.count - 1) * 0.75).rounded(.down))]
    }

    func holdsBack(_ s: ActivitySuggestions.Suggestion) -> Bool {
        switch s.track {
        case .walk: return walkMinutes.map { Double(s.end - s.start) / 60 <= $0 } ?? false
        case .heartRate: return heartRateLoad.map { s.load <= $0 } ?? false
        }
    }

    func sport(for s: ActivitySuggestions.Suggestion) -> String {
        sports[s.likelyKind.rawValue] ?? ActivitySuggestionCenter.sportToken(s.likelyKind)
    }

    /// One line on what was learned, or nil while nothing is.
    var summary: String? {
        var parts: [String] = []
        if let walkMinutes { parts.append("walks of \(Int(walkMinutes.rounded())) min or less") }
        if heartRateLoad != nil { parts.append("light stretches of raised heart rate") }
        guard !parts.isEmpty else { return nil }
        return "From your answers, Kern no longer asks about " + parts.joined(separator: " or ") + "."
    }
}

@MainActor
enum KernFoundActivitiesSetup {
    static let enabledOnceKey = "kern.activityDetection.enabledOnce"

    /// Detection on once, with its notifications off (on iOS their tap opens nothing in Kern). A later switch in
    /// Settings › Training is left alone.
    static func enableOnce(repo: Repository, hrMax: Int) async {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: enabledOnceKey) else { return }
        defaults.set(true, forKey: enabledOnceKey)
        defaults.set(true, forKey: ActivitySuggestions.enabledKey)
        defaults.set(false, forKey: ActivitySuggestions.notificationsKey)
        await repo.refreshActivitySuggestions(hrMax: hrMax)
    }

    static func answers(repo: Repository) async -> [ActivitySuggestionAnswer] {
        guard let store = await repo.storeHandle() else { return [] }
        let now = Int(Date().timeIntervalSince1970)
        return (try? await store.activitySuggestionAnswers(from: now - KernActivityLearning.days * 86_400,
                                                           to: now + 1)) ?? []
    }
}

struct KernFoundActivitiesCard: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    @ObservedObject private var center = ActivitySuggestionCenter.shared
    @State private var learning = KernActivityLearning()
    @State private var showHeld = false
    @State private var adding: ActivitySuggestions.Suggestion?
    @State private var busy: String?
    var onSaved: (() -> Void)? = nil

    private var open: [ActivitySuggestions.Suggestion] {
        guard ActivitySuggestionCenter.isEnabled else { return [] }
        let now = Int(Date().timeIntervalSince1970)
        return center.all
            .filter { $0.state == .open && $0.asks && $0.isSettled(now: now) && !center.snoozed.contains($0.id) }
            .sorted { $0.start > $1.start }
    }

    var body: some View {
        let all = open
        let asked = all.filter { !learning.holdsBack($0) }
        let held = all.filter { learning.holdsBack($0) }
        Group {
            if !asked.isEmpty || !held.isEmpty {
                StatementCard {
                    StatementCardTitle(title: "Found activities", note: asked.isEmpty ? "" : "\(asked.count)")
                    Text("Kern noticed these in the strap's data. Nothing is added unless you tap Add.")
                        .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.bottom, 6)
                    ForEach(Array(asked.enumerated()), id: \.element.id) { index, s in
                        if index > 0 { StatementRule() }
                        row(s)
                    }
                    if !held.isEmpty {
                        if !asked.isEmpty { StatementRule() }
                        Button { withAnimation(.easeOut(duration: 0.2)) { showHeld.toggle() } } label: {
                            HStack {
                                Text(showHeld ? "Hide the \(held.count) held back"
                                     : "\(held.count) held back, like ones you said no to")
                                    .font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                                Spacer()
                                Image(systemName: showHeld ? "chevron.up" : "chevron.down")
                                    .font(.kern(.footnote, .semibold)).foregroundStyle(Statement.dim)
                            }
                            .padding(.vertical, 10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.kernPlain)
                        if showHeld {
                            ForEach(held) { s in
                                StatementRule()
                                row(s).opacity(0.7)
                            }
                        }
                    }
                    if let summary = learning.summary {
                        Text(summary).font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.top, 6)
                    }
                }
            }
        }
        .task {
            center.attach(repo)
            await KernFoundActivitiesSetup.enableOnce(repo: repo, hrMax: profile.hrMax)
            await center.reload()
            learning = KernActivityLearning.learn(await KernFoundActivitiesSetup.answers(repo: repo))
        }
        .onChange(of: center.all) { _, _ in
            Task { learning = KernActivityLearning.learn(await KernFoundActivitiesSetup.answers(repo: repo)) }
        }
        .sheet(item: $adding) { s in
            KernPastWorkoutSheet(suggestion: s, sport: learning.sport(for: s)) { onSaved?() }
        }
    }

    private func row(_ s: ActivitySuggestions.Suggestion) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: ActivitySuggestionCard.symbol(s.likelyKind))
                    .font(.kern(size: 15, .semibold)).foregroundStyle(Statement.energy)
                    .frame(width: 34, height: 34).background(Statement.energy.opacity(0.18), in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(title(s)) · \(Statement.duration(minutes: Double(s.durationMinutes)))")
                        .font(.kern(.body, .semibold))
                    Text(detail(s)).font(.kern(.footnote)).foregroundStyle(Statement.dim).monospacedDigit()
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                // LOCAL PATCH 184: the shared button look, compact.
                Button { adding = s } label: { Text("Add") }
                    .buttonStyle(KernButtonStyle(tint: Statement.energy, compact: true))
                Button { decline(s) } label: { Text("Not a workout") }
                    .buttonStyle(KernButtonStyle(kind: .secondary, tint: Statement.text, compact: true))
            }
            .disabled(busy == s.id)
        }
        .padding(.vertical, 10)
        .task(id: s.id) {
            center.markShown(s)
            // LOCAL PATCH 166: kept in Noticed, since the card shows only today's.
            KernNoticed.record(.activity, title: "Found: \(title(s)), \(Statement.duration(minutes: Double(s.durationMinutes)))",
                               body: detail(s))
        }
    }

    private func title(_ s: ActivitySuggestions.Suggestion) -> String {
        if s.track == .walk { return "Walk" }
        return s.likelyKind == .other ? "Activity" : ActivitySuggestionCenter.kindName(s.likelyKind)
    }

    /// "Today, 18:54 to 19:30 · avg 106 bpm"
    private func detail(_ s: ActivitySuggestions.Suggestion) -> String {
        let when = ActivitySuggestionNotifier.whenLine(s)
        guard let avg = s.avgBpm else { return when }
        return when + " · avg \(avg) bpm"
    }

    private func decline(_ s: ActivitySuggestions.Suggestion) {
        busy = s.id
        Task {
            await center.answer(s, .everyday, origin: .today)
            busy = nil
        }
    }
}
