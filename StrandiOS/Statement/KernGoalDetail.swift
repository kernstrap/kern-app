import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandCore

// LOCAL PATCH 216 (not upstream): one goal's own page as a Kern page. A weekly or monthly goal's page
// (`PeriodGoalDetailView`), a catalog long-term goal's page (`LongTermGoalPage`) and an older long-term goal's
// journey (`JourneyView`) were the original screens on Kern's ground (`kernForm`). Here they are built from
// Kern's parts, with the same stores, the same calls and every fact and action the originals had. The small
// marks the originals drew with StrandDesign's goal visuals (day dots, pace track, target columns, history
// bars, milestone track, week dots, month calendar, rest-day chips) are redrawn below in Kern's colours, from
// the same data.

// MARK: - Colours and marks shared by the goal pages (KernGoalLists.swift uses them too)

enum KernGoalLook {
    /// A goal state's tone in Kern's palette.
    static func color(_ tone: StrandTone) -> Color {
        switch tone {
        case .neutral: return Statement.dim
        case .accent: return Statement.accent
        case .positive: return Statement.good
        case .warning: return KernSoft.amber
        case .critical: return Statement.heart
        }
    }

    static func color(_ tone: GoalTone) -> Color { color(StrandTone(tone)) }

    /// The fill of a goal's progress: its own colour, quieter once out of reach, grey without data.
    static func track(_ snapshot: PeriodGoalSnapshot) -> Color {
        switch snapshot.state {
        case .noData: return Statement.faint
        case .outOfReach, .protected: return snapshot.identityColor.opacity(0.55)
        default: return snapshot.identityColor
        }
    }

    /// A finished period's column: reached in the goal's colour, almost lighter, missed a quiet grey.
    static func outcome(_ outcome: PeriodOutcome, identity: Color) -> Color {
        switch outcome {
        case .achieved: return identity
        case .almost: return identity.opacity(0.5)
        case .missed: return Statement.dim.opacity(0.45)
        case .protected, .noData: return Statement.dim.opacity(0.2)
        }
    }

    /// A long-term goal week's chip, on the same table `GoalWeekGrid` reads.
    static func week(_ state: GoalTrackingSnapshot.WeekState) -> Color {
        switch state {
        case .successful: return Statement.good
        case .unsuccessful: return KernSoft.amber
        case .protected: return Statement.accent.opacity(0.45)
        case .neutral: return Statement.raised
        case .pending: return Statement.faint
        }
    }

    /// The state word with its symbol, in the state's colour: never colour alone.
    static func stateLabel(_ style: GoalStatusStyle, font: Font = .kern(.footnote, .semibold)) -> some View {
        Label { Text(style.wordText) } icon: { Image(systemName: style.symbol) }
            .font(font).foregroundStyle(color(style.tone))
    }
}

/// A progress bar with the mark where the plan stands today, an optional projection behind it, and gaps for
/// a small count goal.
struct KernGoalPace: View {
    let fraction: Double
    var pace: Double? = nil
    var tint: Color = Statement.accent
    var height: CGFloat = 8
    var segments: Int? = nil
    var projected: Double? = nil

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Statement.raised)
                if let projected, projected > fraction {
                    Capsule().fill(tint.opacity(0.22)).frame(width: max(height, width * CGFloat(min(1, projected))))
                }
                if fraction > 0 {
                    Capsule().fill(tint).frame(width: max(height, width * CGFloat(min(1, fraction))))
                }
                if let segments, segments > 1 {
                    ForEach(1..<segments, id: \.self) { index in
                        Rectangle().fill(Statement.surface).frame(width: 2, height: height)
                            .offset(x: width * CGFloat(index) / CGFloat(segments) - 1)
                    }
                }
                if let pace, pace > 0, pace < 1 {
                    RoundedRectangle(cornerRadius: 1).fill(Statement.text)
                        .frame(width: 2.5, height: height + 8)
                        .offset(x: width * CGFloat(pace) - 1.25)
                }
            }
            .frame(height: height)
            .frame(maxHeight: .infinity)
        }
        .frame(height: height + 8)
        .accessibilityHidden(true)
    }
}

/// The days of a week as dots: met filled, today ringed, rest days dashed, the pace's suggested days ringed in
/// the goal's colour.
struct KernGoalDots: View {
    let days: [DayDotStrip.Day]
    var tint: Color = Statement.accent
    var diameter: CGFloat = 26
    var suggested: Set<String> = []

    var body: some View {
        HStack(spacing: 0) {
            ForEach(days) { day in
                VStack(spacing: 4) {
                    dot(day)
                    if !day.label.isEmpty {
                        Text(day.label).font(.kern(.caption2)).foregroundStyle(Statement.dim)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder private func dot(_ day: DayDotStrip.Day) -> some View {
        ZStack {
            switch day.state {
            case .met, .todayMet:
                Circle().fill(tint)
                if let symbol = day.symbol {
                    Image(systemName: symbol).font(.system(size: diameter * 0.42, weight: .bold)).foregroundStyle(Statement.ground)
                } else {
                    Image(systemName: "checkmark").font(.system(size: diameter * 0.4, weight: .bold)).foregroundStyle(Statement.ground)
                }
            case .today:
                Circle().fill(Statement.raised)
                Circle().strokeBorder(Statement.text, lineWidth: 1.5)
            case .missed:
                Circle().fill(Statement.raised)
            case .rest:
                Circle().strokeBorder(Statement.faint, style: StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
            case .future:
                Circle().strokeBorder(suggested.contains(day.id) ? tint : Statement.raised, lineWidth: suggested.contains(day.id) ? 2 : 1.5)
            case .noData:
                Circle().fill(Statement.raised.opacity(0.45))
            }
        }
        .overlay {
            if day.state == .todayMet { Circle().strokeBorder(Statement.text, lineWidth: 1.5).padding(-3) }
        }
        .frame(width: diameter, height: diameter)
    }
}

/// Columns of a daily average against its target, the target as a dashed line. A mean can fall, so it never
/// fills up; a column on the right side of the target is in the goal's colour, the others quieter.
struct KernGoalColumns: View {
    let values: [Double?]
    let target: Double
    var tint: Color = Statement.accent
    var height: CGFloat = 90
    var higherIsBetter = true

    var body: some View {
        let peak = max(values.compactMap { $0 }.max() ?? 0, target) * 1.15
        GeometryReader { proxy in
            let size = proxy.size
            let slot = size.width / CGFloat(max(values.count, 1))
            ZStack(alignment: .bottomLeading) {
                ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                    let h = value.map { CGFloat($0 / max(peak, 0.0001)) * size.height } ?? 3
                    let good = value.map { higherIsBetter ? $0 >= target : $0 <= target } ?? false
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(value == nil ? Statement.raised : (good ? tint : tint.opacity(0.45)))
                        .frame(width: max(3, slot * 0.6), height: max(3, h))
                        .offset(x: CGFloat(index) * slot + slot * 0.2)
                }
                Path { path in
                    let y = size.height - CGFloat(target / max(peak, 0.0001)) * size.height
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: size.width, y: y))
                }
                .stroke(Statement.text.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// The last periods as columns against a target line at full height, the running one hollow. A tap picks
/// one when `selection` is given.
struct KernGoalHistoryBars: View {
    struct Bar: Identifiable {
        let id: String
        let fraction: Double
        let tint: Color
        var isCurrent = false
    }
    let bars: [Bar]
    var height: CGFloat = 80
    var selection: Binding<String?>? = nil

    var body: some View {
        let top = max(1.25, bars.map(\.fraction).max() ?? 1)
        GeometryReader { proxy in
            let size = proxy.size
            ZStack(alignment: .bottom) {
                Path { path in
                    let y = size.height - size.height / CGFloat(top)
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: size.width, y: y))
                }
                .stroke(Statement.text.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                HStack(alignment: .bottom, spacing: 5) {
                    ForEach(bars) { bar in
                        let h = max(4, size.height * CGFloat(min(bar.fraction, top) / top))
                        let selected = selection?.wrappedValue == bar.id
                        Group {
                            if bar.isCurrent {
                                RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(bar.tint, lineWidth: 1.5)
                            } else {
                                RoundedRectangle(cornerRadius: 4, style: .continuous).fill(bar.tint)
                            }
                        }
                        .frame(height: h)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .overlay(alignment: .bottom) {
                            if selected { Capsule().fill(Statement.text).frame(width: 12, height: 3).offset(y: 7) }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            guard let selection, !bar.isCurrent else { return }
                            selection.wrappedValue = selection.wrappedValue == bar.id ? nil : bar.id
                        }
                    }
                }
            }
        }
        .frame(height: height)
        .padding(.bottom, selection == nil ? 0 : 6)
    }
}

/// The days of a month as a calendar, each cell filled by how much the day contributed.
struct KernGoalMonth: View {
    let snapshot: PeriodGoalSnapshot

    var body: some View {
        let first = snapshot.periodDays.first.flatMap(PeriodCalendar.weekday) ?? 2
        let leading = (first - TrainingPreferences.firstWeekday + 7) % 7
        let maxValue = max(1, snapshot.dayValues.compactMap { $0 }.max() ?? 1)
        let tint = KernGoalLook.track(snapshot)
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
            ForEach(0..<leading, id: \.self) { _ in Color.clear.frame(height: 24) }
            ForEach(Array(snapshot.periodDays.enumerated()), id: \.element) { index, day in
                let value = snapshot.dayValues[index] ?? 0
                let future = index > snapshot.todayIndex
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(future ? Color.clear : (value > 0 ? tint.opacity(0.3 + 0.7 * min(1, value / maxValue)) : Statement.raised))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(index == snapshot.todayIndex ? Statement.text : (future ? Statement.raised : Color.clear),
                                      lineWidth: index == snapshot.todayIndex ? 1.5 : 1))
                    .frame(height: 24)
                    .overlay(Text(String(Int(day.suffix(2)) ?? 0)).font(.kern(size: 9))
                        .foregroundStyle(value > 0 && !future ? Statement.ground : Statement.dim))
            }
        }
        .accessibilityHidden(true)
    }
}

/// Seven weekday chips in the training week's order.
struct KernGoalRestDays: View {
    @Binding var selection: Set<Int>

    var body: some View {
        let order = (0..<7).map { ((TrainingPreferences.firstWeekday - 1 + $0) % 7) + 1 }
        let symbols = Calendar.autoupdatingCurrent.shortStandaloneWeekdaySymbols
        HStack(spacing: 6) {
            ForEach(order, id: \.self) { weekday in
                let on = selection.contains(weekday)
                Button {
                    if on { selection.remove(weekday) } else { selection.insert(weekday) }
                    StrandHaptic.selection.play()
                } label: {
                    Text(String(symbols[weekday - 1].prefix(2)))
                        .font(.kern(.footnote, .medium))
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .foregroundStyle(on ? Statement.ground : Statement.text)
                        .background(Capsule().fill(on ? Statement.accent : Statement.raised))
                }
                .buttonStyle(.kernPlain)
                .accessibilityLabel(Text(symbols[weekday - 1]))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

/// Waypoints along a line: reached filled, the next ringed, the rest open.
struct KernGoalMilestoneTrack: View {
    let points: [LongTermGoalContent.Point]
    var moreBefore = false
    var moreAfter = false

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            if moreBefore { Text("…").font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 2) }
            ForEach(points) { point in
                VStack(spacing: 6) {
                    ZStack {
                        Rectangle().fill(Statement.raised).frame(height: 2)
                        Group {
                            switch point.state {
                            case .reached: Circle().fill(Statement.good)
                                    .overlay(Image(systemName: "checkmark").font(.system(size: 8, weight: .bold)).foregroundStyle(Statement.ground))
                            case .next: Circle().fill(Statement.surface).overlay(Circle().strokeBorder(Statement.good, lineWidth: 2.5))
                            case .open: Circle().fill(Statement.surface).overlay(Circle().strokeBorder(Statement.faint, lineWidth: 1.5))
                            }
                        }
                        .frame(width: 16, height: 16)
                    }
                    Text(verbatim: point.label).font(.kern(.caption2, point.state == .next ? .semibold : nil)).monospacedDigit()
                        .foregroundStyle(point.state == .open ? Statement.dim : Statement.text)
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity)
            }
            if moreAfter { Text("…").font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 2) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(points.map { "\($0.label) \($0.state.rawValue)" }.joined(separator: ", "))
    }
}

/// A long-term goal's weeks as dots: kept, almost, missed, protected, no data, the running one hollow.
struct KernGoalWeekDots: View {
    let weeks: [LongTermGoalContent.Week]

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(weeks) { week in
                VStack(spacing: 4) {
                    Group {
                        switch week.state {
                        case .kept: Circle().fill(Statement.good)
                        case .almost: Circle().fill(Statement.good.opacity(0.5))
                        case .missed: Circle().fill(Statement.raised)
                        case .protected: Circle().strokeBorder(Statement.accent, style: StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
                        case .noData: Circle().fill(Statement.raised.opacity(0.45))
                        case .running: Circle().strokeBorder(Statement.good, lineWidth: 2)
                        }
                    }
                    .frame(width: 18, height: 18)
                    if !week.label.isEmpty {
                        Text(verbatim: week.label).font(.kern(.caption2)).foregroundStyle(Statement.dim).lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(weeks.map { "\($0.label) \($0.state.rawValue)" }.joined(separator: ", "))
    }
}

/// A small text button in the accent, for the two answers inside a card.
private struct KernGoalTextButton: View {
    let title: String
    var tint: Color = Statement.accent
    let action: () -> Void
    var body: some View {
        Button(title, action: action)
            .font(.kern(.subheadline, .semibold)).foregroundStyle(tint)
            .buttonStyle(.kernPlain).kernReach(8)
    }
}

// MARK: - A weekly or monthly goal

/// One weekly or monthly goal in full: where it stands, how to get there, how it went, what counted, what it
/// serves, and its settings. Replaces `PeriodGoalDetailView` on iOS.
struct KernPeriodGoalDetailView: View {
    let goalId: UUID

    @EnvironmentObject private var repo: Repository
    @ObservedObject private var store = PeriodGoalStore.shared
    @ObservedObject private var tracking = GoalTrackingStore.shared
    @ObservedObject private var longTerm = CoachGoalStore.shared
    @ObservedObject private var corrections = GoalCountingCorrections.shared
    @Environment(\.dismiss) private var dismiss

    @State private var selectedHistory: String?
    @State private var showNotCounted = false
    @State private var showAdvanced = false
    @State private var showDeleteConfirm = false
    @State private var showPauseConfirm = false
    @State private var journeyId: UUID?
    @State private var draftTarget: Double?

    private var snapshot: PeriodGoalSnapshot? { tracking.periodSnapshot(for: goalId) }
    private var goal: PeriodGoal? { store.goal(id: goalId) }

    private var pageTitle: String {
        goal.map { $0.period == .week ? String(localized: "Weekly goal") : String(localized: "Monthly goal") }
            ?? String(localized: "Goal")
    }

    var body: some View {
        StatementScreen {
            if let snapshot, let goal {
                StatementHeader(title: GoalFormat.title(goal),
                                subtitle: "\(GoalFormat.range(snapshot.periodDays)) · \(GoalFormat.remainingLine(snapshot))")
                hero(snapshot)
                facts(snapshot)
                if let ramp = snapshot.rampSuggestion { rampCard(snapshot, suggested: ramp) }
                planCard(snapshot)
                historyCard(snapshot)
                countedCard(snapshot)
                chainCard(goal)
                settingsCard(goal)
            } else if let goal {
                // Ended or not computed yet: the settings are still reachable.
                StatementHeader(title: GoalFormat.title(goal), subtitle: pageTitle)
                settingsCard(goal)
            } else {
                StatementHeader(title: pageTitle, subtitle: "")
                KernSettingsNote(text: String(localized: "This goal no longer exists."))
            }
        }
        .kernPage(pageTitle)
        .task { await tracking.refresh(repo: repo) }
        .sheet(isPresented: Binding(get: { journeyId != nil }, set: { if !$0 { journeyId = nil } })) {
            if let journeyId { KernJourneyView(goalId: journeyId) }
        }
        .confirmationDialog("Delete this goal?", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button("Delete goal", role: .destructive) {
                store.remove(goalId)
                refresh()
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes the goal and its history from the device. Ending it keeps the history.")
        }
        .confirmationDialog("Pause this goal?", isPresented: $showPauseConfirm, titleVisibility: .visible) {
            ForEach(CoachGoal.PauseReason.allCases) { reason in
                Button(reason.label.localizedCatalogValue) {
                    store.pause(goalId, reason: reason)
                    refresh()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Paused weeks are protected: they don't count as missed and your series stays.")
        }
    }

    private func refresh() { Task { await tracking.refresh(repo: repo) } }

    // MARK: Where it stands

    private func hero(_ s: PeriodGoalSnapshot) -> some View {
        let r = s.result
        let tint = KernGoalLook.track(s)
        return StatementCard(lifted: true) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    KernRing(fraction: min(1, r.fraction), colors: [tint, tint.opacity(0.7)], diameter: 64, lineWidth: 6) {
                        Text(GoalFormat.number(r.current, s.goal.metric)).font(.kern(.subheadline, .semibold)).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.5)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        KernGoalLook.stateLabel(s.style)
                        Text(String(localized: "of \(GoalFormat.amount(r.target, s.goal.metric))"))
                            .font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                    }
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
                switch s.goal.metric.aggregation {
                case .count, .hitDays:
                    if s.goal.period == .week {
                        KernGoalDots(days: s.dayDots(diameter: 28, withSymbols: true), tint: tint, diameter: 28,
                                     suggested: Set(s.suggestedDays))
                    } else {
                        KernGoalMonth(snapshot: s)
                    }
                    KernGoalPace(fraction: r.fraction, pace: s.state == .achieved ? nil : r.paceFraction, tint: tint,
                                 height: 10, segments: s.trackSegments,
                                 projected: r.projected.map { $0 / max(r.target, 0.0001) })
                case .sum:
                    KernGoalPace(fraction: r.fraction, pace: s.state == .achieved ? nil : r.paceFraction, tint: tint,
                                 height: 10, projected: r.projected.map { $0 / max(r.target, 0.0001) })
                    if s.goal.period == .month { KernGoalMonth(snapshot: s) }
                case .average:
                    KernGoalColumns(values: s.dayValues.enumerated().map { $0.offset <= s.todayIndex ? $0.element : nil },
                                    target: r.target, tint: tint, height: 90)
                }
                // A projection only says something while days are left to change it.
                if let projected = r.projected, s.daysLeft > 1,
                   ![.achieved, .outOfReach, .protected, .noData].contains(s.state),
                   s.goal.metric.aggregation != .average {
                    Text(s.goal.period == .week
                         ? String(localized: "At your pace: about \(GoalFormat.amount(projected, s.goal.metric)) by the end of the week")
                         : String(localized: "At your pace: about \(GoalFormat.amount(projected, s.goal.metric)) by the end of the month"))
                        .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func facts(_ s: PeriodGoalSnapshot) -> some View {
        let r = s.result
        let metric = s.goal.metric
        return StatementCard {
            HStack(alignment: .top, spacing: 0) {
                if let pace = r.paceFraction, pace < 0.999 {
                    KernStat(label: String(localized: "Target by today"), value: GoalFormat.amount(pace * r.target, metric))
                } else {
                    KernStat(label: String(localized: "Target"), value: GoalFormat.amount(r.target, metric))
                }
                if let best = s.history.map(\.value).max(), metric.aggregation != .average {
                    KernStat(label: String(localized: "Best"), value: GoalFormat.amount(max(best, r.current), metric))
                } else if let needed = r.requiredPerDay {
                    KernStat(label: String(localized: "Needed"), value: GoalFormat.amount(needed, metric))
                }
            }
        }
    }

    // MARK: Plan and step-up

    @ViewBuilder private func planCard(_ s: PeriodGoalSnapshot) -> some View {
        if !s.suggestedDays.isEmpty || !s.restDays.isEmpty, s.state != .achieved {
            StatementCard {
                StatementCardTitle(title: String(localized: "Plan to the end of the \(GoalFormat.periodWord(s.goal.period))"))
                VStack(alignment: .leading, spacing: 6) {
                    if !s.suggestedDays.isEmpty {
                        Text("Suggested: \(dayNames(s.suggestedDays))").font(.kern(.subheadline))
                    }
                    let restLeft = s.restDays.filter { $0 >= (s.periodDays[safe: max(0, s.todayIndex)] ?? "") }.sorted()
                    if !restLeft.isEmpty {
                        Text("Rest days: \(dayNames(restLeft))").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                    }
                    if [.close, .behind].contains(s.state), let needed = s.result.requiredPerDay {
                        Text("That is \(GoalFormat.amount(needed, s.goal.metric)) per planned day.")
                            .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func dayNames(_ days: [String]) -> String {
        days.compactMap { day -> String? in
            PeriodGoalTracker.date(day, calendar: .autoupdatingCurrent)?.formatted(.dateTime.weekday(.wide))
        }
        .formatted(.list(type: .and))
    }

    private func rampCard(_ s: PeriodGoalSnapshot, suggested: Double) -> some View {
        StatementCard {
            StatementCardTitle(title: String(localized: "Next step"))
            Text("Your long-term plan suggests \(GoalFormat.amount(suggested, s.goal.metric)) this week instead of \(GoalFormat.amount(s.goal.target, s.goal.metric)).")
                .font(.kern(.subheadline)).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 18) {
                KernGoalTextButton(title: String(localized: "Take \(GoalFormat.number(suggested, s.goal.metric))")) {
                    store.setTarget(s.id, suggested, today: s.periodStart)
                    store.markRampAnswered(s.id, periodStart: s.periodStart)
                    StrandHaptic.commit.play()
                    refresh()
                }
                KernGoalTextButton(title: String(localized: "Stay at \(GoalFormat.number(s.goal.target, s.goal.metric))")) {
                    store.markRampAnswered(s.id, periodStart: s.periodStart)
                    refresh()
                }
            }
            .padding(.top, 10)
        }
    }

    // MARK: History

    @ViewBuilder private func historyCard(_ s: PeriodGoalSnapshot) -> some View {
        if !s.history.isEmpty {
            StatementCard {
                StatementCardTitle(title: s.goal.period == .week ? String(localized: "Last weeks") : String(localized: "Last months"))
                KernGoalHistoryBars(bars: s.history.map {
                    .init(id: $0.periodStart, fraction: $0.fraction, tint: KernGoalLook.outcome($0.outcome, identity: s.identityColor))
                } + [.init(id: s.periodStart, fraction: s.result.fraction, tint: s.identityColor, isCurrent: true)],
                                    selection: $selectedHistory)
                VStack(alignment: .leading, spacing: 6) {
                    if let id = selectedHistory, let entry = s.history.first(where: { $0.periodStart == id }) {
                        let days = PeriodGoalTracker.periodDays(s.goal.period, containing: entry.periodStart,
                                                                calendar: TrainingPreferences.weekCalendar)
                        Text("\(GoalFormat.range(days)): \(GoalFormat.amount(entry.value, s.goal.metric)) of \(GoalFormat.amount(entry.target, s.goal.metric)) · \(GoalStatusStyle.of(entry.outcome).wordText)")
                            .font(.kern(.footnote))
                    } else {
                        let reached = s.history.filter { $0.outcome == .achieved }.count
                        Text(s.goal.period == .week
                             ? String(localized: "Reached in \(reached) of the last \(s.history.count) weeks. Tap a column for details.")
                             : String(localized: "Reached in \(reached) of the last \(s.history.count) months. Tap a column for details."))
                            .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                    }
                    if s.currentStreak > 0 || s.bestStreak > 0 {
                        Text(streakLine(s)).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        Text("A period at 80 % or more keeps the series as “Almost”. Paused periods don't break it.")
                            .font(.kern(.caption)).foregroundStyle(Statement.faint)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
            }
        }
    }

    private func streakLine(_ s: PeriodGoalSnapshot) -> String {
        let week = s.goal.period == .week
        if s.currentStreak > 0 {
            let running = week ? String(localized: "\(s.currentStreak) weeks in a row")
                               : String(localized: "\(s.currentStreak) months in a row")
            return s.bestStreak > s.currentStreak ? String(localized: "\(running) · best \(s.bestStreak)") : running
        }
        return week ? String(localized: "Best series so far: \(s.bestStreak) weeks")
                    : String(localized: "Best series so far: \(s.bestStreak) months")
    }

    // MARK: What counted

    private func countedCard(_ s: PeriodGoalSnapshot) -> some View {
        StatementCard {
            StatementCardTitle(title: String(localized: "What counted"))
            if s.counted.isEmpty {
                Text("Nothing yet this \(GoalFormat.periodWord(s.goal.period)).").font(.kern(.footnote)).foregroundStyle(Statement.dim)
            }
            ForEach(Array(s.counted.enumerated()), id: \.element.id) { index, item in
                if index > 0 { StatementRule() }
                contributionRow(item, goal: s.goal, counted: true)
            }
            if s.goal.metric.isWorkoutBased {
                Text("Missing a workout? Add it as a manual workout and it counts here.")
                    .font(.kern(.caption)).foregroundStyle(Statement.faint)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 6)
            }
            if !s.notCounted.isEmpty {
                StatementRule().padding(.top, 8)
                Button { withAnimation(.snappy) { showNotCounted.toggle() } } label: {
                    HStack {
                        Text("Not counted (\(s.notCounted.count))").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        Spacer()
                        Image(systemName: showNotCounted ? "chevron.up" : "chevron.down")
                            .font(.system(size: 11, weight: .semibold)).foregroundStyle(Statement.dim)
                    }
                    .frame(minHeight: 40).contentShape(Rectangle())
                }
                .buttonStyle(.kernPlain)
                if showNotCounted {
                    ForEach(Array(s.notCounted.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { StatementRule() }
                        contributionRow(item, goal: s.goal, counted: false)
                    }
                }
            }
        }
    }

    private func contributionRow(_ item: PeriodGoalSnapshot.Contribution, goal: PeriodGoal, counted: Bool) -> some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(rowTitle(item, goal: goal)).font(.kern(.subheadline))
                    .foregroundStyle(counted ? Statement.text : Statement.dim)
                if let reason = item.reason {
                    Text(reason).font(.kern(.caption)).foregroundStyle(Statement.dim)
                }
            }
            Spacer(minLength: 6)
            if let source = item.source {
                Text(PeriodGoalDetailView.sourceLabel(source))
                    .font(.kern(.caption)).foregroundStyle(Statement.dim)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Capsule().fill(Statement.raised))
            }
            if item.isManual {
                Image(systemName: "hand.raised.fill").font(.system(size: 11)).foregroundStyle(Statement.dim)
                    .accessibilityLabel(Text("Corrected by you"))
            }
            if goal.metric.isWorkoutBased {
                Menu {
                    if counted {
                        Button("Doesn't count", systemImage: "minus.circle") {
                            corrections.set(goalId: goal.id, workoutKey: item.id, counts: false); refresh()
                        }
                    } else {
                        Button("Counts", systemImage: "plus.circle") {
                            corrections.set(goalId: goal.id, workoutKey: item.id, counts: true); refresh()
                        }
                    }
                    if item.isManual {
                        Button("Let Kern decide", systemImage: "arrow.uturn.backward") {
                            corrections.set(goalId: goal.id, workoutKey: item.id, counts: nil); refresh()
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").foregroundStyle(Statement.dim).frame(width: 30, height: 30)
                }
                .accessibilityLabel(Text("Change whether this counts"))
            }
        }
        .padding(.vertical, 8)
    }

    private func rowTitle(_ item: PeriodGoalSnapshot.Contribution, goal: PeriodGoal) -> String {
        let date = PeriodGoalTracker.date(item.day, calendar: .autoupdatingCurrent)?
            .formatted(.dateTime.weekday(.abbreviated).day()) ?? item.day
        switch goal.metric {
        case .workouts:
            return "\(date) · \(item.title)"
        case .trainingMinutes, .distance, .zoneMinutes, .strengthMinutes:
            return "\(date) · \(item.title) · \(GoalFormat.amount(item.value, goal.metric))"
        case .moderateMinutes, .vigorousMinutes:
            return "\(date) · \(GoalFormat.amount(item.value, goal.metric))"
        case .stepDays:
            return "\(date) · \(Int(item.value).formatted()) \(String(localized: "steps"))"
        case .sleepNights, .sleepAverage:
            return "\(date) · \(item.value.formatted(.number.precision(.fractionLength(1)))) h"
        case .workingSets:
            return "\(date) · \(Int(item.value)) \(String(localized: "sets"))"
        case .activeEnergy:
            return "\(date) · \(Int(item.value).formatted()) kcal"
        case .hydrationDays:
            return "\(date) · \((item.value / 1000).formatted(.number.precision(.fractionLength(1)))) l"
        case .restDays, .habitDays:
            return date
        }
    }

    // MARK: What it serves

    private func chainCard(_ goal: PeriodGoal) -> some View {
        StatementCard {
            StatementCardTitle(title: String(localized: "Belongs to"))
            if let parentId = goal.parentGoalId, let parent = longTerm.goal(id: parentId) {
                Button { journeyId = parentId } label: {
                    KernSettingsRowLabel(title: parent.title.isEmpty ? parent.kind.label.localizedCatalogValue : parent.title,
                                         symbol: parent.kind.icon, tint: Statement.accent)
                }
                .buttonStyle(.kernPlain)
                StatementRule()
            }
            Menu {
                Button("No long-term goal") { link(nil) }
                ForEach(longTerm.activeGoals) { parent in
                    Button(parent.title.isEmpty ? parent.kind.label.localizedCatalogValue : parent.title) { link(parent.id) }
                }
            } label: {
                Text(goal.parentGoalId == nil ? "Link to a long-term goal" : "Change link")
                    .font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.accent)
                    .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
            }
        }
    }

    private func link(_ parentId: UUID?) {
        guard let index = store.goals.firstIndex(where: { $0.id == goalId }) else { return }
        store.goals[index].parentGoalId = parentId
        refresh()
    }

    // MARK: Settings: the target changes right here

    private func settingsCard(_ goal: PeriodGoal) -> some View {
        let range = goal.metric.range(for: goal.period)
        let step = goal.metric.step(for: goal.period)
        let target = Binding<Double>(get: { draftTarget ?? goal.target }, set: { draftTarget = $0 })
        return VStack(alignment: .leading, spacing: 14) {
            StatementSectionLabel(text: String(localized: "Settings"))
            StatementCard {
                Stepper(value: target, in: range, step: step) {
                    KernRow(label: String(localized: "Target value"), value: GoalFormat.amount(target.wrappedValue, goal.metric))
                }
                if let draft = draftTarget, draft != goal.target {
                    Button("Save new target") {
                        store.setTarget(goal.id, draft, today: Repository.localDayKey(Date()))
                        draftTarget = nil
                        StrandHaptic.commit.play()
                        refresh()
                    }
                    .buttonStyle(KernButtonStyle(compact: true))
                    .padding(.top, 6)
                    Text("Applies from this \(GoalFormat.periodWord(goal.period)) on; earlier ones keep their target.")
                        .font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 6)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if goal.metric.usesRestDays {
                    StatementRule().padding(.top, 8)
                    Button { withAnimation(.snappy) { showAdvanced.toggle() } } label: {
                        HStack {
                            Text("Advanced: rest days for this goal").font(.kern(.subheadline))
                            Spacer()
                            Image(systemName: showAdvanced ? "chevron.up" : "chevron.down")
                                .font(.system(size: 11, weight: .semibold)).foregroundStyle(Statement.dim)
                        }
                        .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.kernPlain)
                    if showAdvanced {
                        KernGoalRestDays(selection: Binding(
                            get: { Set(goal.restWeekdaysOverride ?? TrainingPreferences.restWeekdays) },
                            set: { newValue in
                                guard let index = store.goals.firstIndex(where: { $0.id == goal.id }) else { return }
                                store.goals[index].restWeekdaysOverride = newValue.sorted()
                                refresh()
                            }))
                        if goal.restWeekdaysOverride != nil {
                            KernGoalTextButton(title: String(localized: "Use my usual rest days")) {
                                guard let index = store.goals.firstIndex(where: { $0.id == goal.id }) else { return }
                                store.goals[index].restWeekdaysOverride = nil
                                refresh()
                            }
                            .padding(.top, 10)
                        }
                    }
                }
            }
            HStack(spacing: 10) {
                if goal.status == .paused {
                    Button { store.resume(goal.id); refresh() } label: { Label("Resume", systemImage: "play.fill") }
                        .buttonStyle(KernButtonStyle(kind: .secondary, compact: true))
                } else if goal.status == .active {
                    Button { showPauseConfirm = true } label: { Label("Pause", systemImage: "pause.fill") }
                        .buttonStyle(KernButtonStyle(kind: .secondary, compact: true))
                }
                if goal.isOpen {
                    Button { store.end(goal.id); refresh() } label: { Label("End goal", systemImage: "flag.checkered") }
                        .buttonStyle(KernButtonStyle(kind: .secondary, compact: true))
                }
                Button { showDeleteConfirm = true } label: { Image(systemName: "trash") }
                    .buttonStyle(KernButtonStyle(kind: .secondary, tint: Statement.heart, compact: true))
                    .frame(width: 64)
                    .accessibilityLabel(Text("Delete"))
            }
        }
    }
}

// MARK: - A catalog long-term goal

/// The page of one catalog long-term goal: the figure that answers it, a decision when one is due, the route,
/// the coach's tip, the insights and managing the goal. Goals without a catalog reading open their journey.
/// Replaces `LongTermGoalPage` on iOS.
struct KernLongTermGoalPage: View {
    let goalId: UUID
    @EnvironmentObject private var repo: Repository
    @ObservedObject private var tracking = GoalTrackingStore.shared
    @ObservedObject private var goals = CoachGoalStore.shared
    @AppStorage(AppleInspiredColorsPrefs.enabledKey) private var appleColors = AppleInspiredColorsPrefs.defaultEnabled
    @State private var showJourney = false
    @State private var showRaise = false
    @State private var raisedTarget: Double = 0
    @State private var allMilestones: [LongTermGoalContent.Point]?
    @State private var agelessWeek: HealthspanEngine.Inputs?

    private var snapshot: GoalTrackingSnapshot? { tracking.snapshot(for: goalId) }

    var body: some View {
        StatementScreen {
            if let snapshot, let content = LongTermGoalContent(snapshot) {
                head(content, snapshot: snapshot)
                if snapshot.reading?.state == .achieved, snapshot.goal.status == .active { reachedCard(snapshot) }
                if let week = agelessWeek, let years = AgeLessGoalLink.years(goal: snapshot.goal, week: week) {
                    StatementCard {
                        Label(AgeLessGoalLink.worthLine(years: years), systemImage: "hourglass")
                            .font(.kern(.footnote)).foregroundStyle(Statement.good)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let note = GoalConflicts.longTermNotes(goals.goals).first(where: { $0.goalId == goalId }) {
                    StatementCard {
                        Label(note.text, systemImage: "exclamationmark.triangle")
                            .font(.kern(.footnote)).foregroundStyle(KernSoft.amber)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let band = content.band { bandSection(content.bandTitle, band) }
                if let reading = snapshot.reading { KernLongTermGoalTipCard(goal: snapshot.goal, reading: reading) }
                insightsSection(content.insights)
                manageSection(snapshot)
            } else {
                StatementHeader(title: goals.goal(id: goalId)?.title ?? String(localized: "Goal"), subtitle: "")
                if goals.goal(id: goalId)?.measure?.metric == .vo2max {
                    KernSettingsNote(text: String(localized: "Wear your Apple Watch on walks, or enter a lab value."))
                } else {
                    KernSettingsNote(text: String(localized: "This goal has no page yet."))
                }
            }
        }
        .kernPage(String(localized: "Long-term goal"))
        .task { await tracking.refresh(repo: repo) }
        .task { await loadAgeLessWeek() }
        .sheet(isPresented: $showJourney) { KernJourneyView(goalId: goalId) }
        .sheet(isPresented: $showRaise) { raiseSheet }
        .sheet(isPresented: Binding(get: { allMilestones != nil }, set: { if !$0 { allMilestones = nil } })) {
            KernGoalMilestoneListSheet(points: allMilestones ?? [])
        }
    }

    private func head(_ content: LongTermGoalContent, snapshot: GoalTrackingSnapshot) -> some View {
        let tint = appleColors ? CoachIconColors.color(for: "coach.goal.\(snapshot.goal.kind.rawValue)") : Statement.accent
        return VStack(alignment: .leading, spacing: 14) {
            StatementHeader(title: content.title, subtitle: "") {
                Image(systemName: GoalCatalog.template(for: snapshot.goal)?.icon ?? snapshot.goal.kind.icon)
                    .font(.system(size: 18, weight: .semibold)).foregroundStyle(tint)
                    .frame(width: 44, height: 44)
                    .background(tint.opacity(0.18), in: RoundedRectangle(cornerRadius: KernRadius.small, style: .continuous))
                    .accessibilityHidden(true)
            }
            StatementCard(lifted: true) {
                VStack(alignment: .leading, spacing: 4) {
                    KernGoalLook.stateLabel(content.style)
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(content.heroValue).font(.kern(size: 44, .medium)).tracking(-0.6).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.6)
                        if let caption = content.heroCaption {
                            Text(caption).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    if let fraction = content.stats.first(where: { $0.fraction != nil })?.fraction {
                        KernBar(fraction: max(0, fraction), color: tint, height: 6).padding(.top, 6)
                    }
                }
                if !content.stats.isEmpty {
                    StatementRule().padding(.top, 12)
                    ForEach(Array(content.stats.enumerated()), id: \.element.id) { index, stat in
                        if index > 0 { StatementRule() }
                        KernRow(label: stat.label, value: stat.value)
                    }
                }
            }
        }
    }

    private func loadAgeLessWeek() async {
        guard HealthspanFeature.isEnabled else { agelessWeek = nil; return }
        let profile = ProfileStore.persistedAnalyticsProfile
        guard let sex = HealthspanEngine.Sex(profileValue: profile.sex) else { return }
        agelessWeek = await HealthspanSnapshot.latestInputs(repo: repo, age: Int(profile.age), sex: sex)
    }

    /// The goal reached: the wearer decides what happens next, nothing closes by itself.
    private func reachedCard(_ snapshot: GoalTrackingSnapshot) -> some View {
        let template = snapshot.goal.templateId.flatMap(GoalTemplateID.init(rawValue:))
        let canKeep: Bool = {
            if template == .weightLose, case .target? = snapshot.reading { return true }
            return false
        }()
        return StatementCard {
            Label("Goal reached", systemImage: "checkmark.seal.fill")
                .font(.kern(.headline)).foregroundStyle(Statement.good)
            Text(canKeep ? String(localized: "Close it, aim higher, or keep what you have reached.")
                         : String(localized: "Close it or aim higher."))
                .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 4)
            HStack(spacing: 8) {
                Button("Close it") { goals.markAchieved(goalId); refresh() }
                    .buttonStyle(KernButtonStyle(tint: Statement.good, compact: true))
                Button("Aim higher") {
                    raisedTarget = snapshot.goal.target ?? 0
                    showRaise = true
                }
                .buttonStyle(KernButtonStyle(kind: .secondary, compact: true))
                if template == .weightLose, case .target(let data)? = snapshot.reading {
                    Button("Keep the weight") { keepWeight(at: data.current, from: snapshot.goal) }
                        .buttonStyle(KernButtonStyle(kind: .secondary, compact: true))
                }
            }
            .padding(.top, 12)
        }
    }

    /// Closes a reached weight loss and starts holding the weight it reached, in a band of one kilo.
    private func keepWeight(at weight: Double, from goal: CoachGoal) {
        goals.markAchieved(goal.id)
        let center = (weight * 2).rounded() / 2
        let keep = CoachGoal(kind: .weight, title: GoalCatalog.template(.weightMaintain)?.title.localizedCatalogValue ?? goal.title,
                             baseline: center, target: center,
                             templateId: GoalTemplateID.weightMaintain.rawValue,
                             measure: GoalMeasureSpec(metric: .weight, band: 1))
        goals.commit(keep)
        StrandHaptic.commit.play()
        refresh()
    }

    @ViewBuilder private var raiseSheet: some View {
        if let snapshot, let metric = snapshot.goal.measure?.metric {
            NavigationStack {
                StatementScreen {
                    StatementHeader(title: String(localized: "Aim higher"), subtitle: content(snapshot)?.title ?? "")
                    StatementCard {
                        Stepper(value: $raisedTarget, in: 0...100_000, step: LongTermFormat.raiseStep(metric, raisedTarget)) {
                            KernRow(label: String(localized: "New target"), value: LongTermFormat.value(raisedTarget, metric))
                        }
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { showRaise = false }.foregroundStyle(Statement.accent)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            var raised = snapshot.goal
                            raised.target = raisedTarget
                            goals.commit(raised, editingId: snapshot.goal.id)
                            showRaise = false
                            refresh()
                        }
                        .foregroundStyle(Statement.accent)
                    }
                }
                .toolbarBackground(.hidden, for: .navigationBar)
            }
            .presentationDetents([.medium])
        }
    }

    private func content(_ snapshot: GoalTrackingSnapshot) -> LongTermGoalContent? { LongTermGoalContent(snapshot) }

    @ViewBuilder private func bandSection(_ title: String, _ band: LongTermGoalContent.Band) -> some View {
        HStack(alignment: .firstTextBaseline) {
            StatementSectionLabel(text: title)
            Spacer()
            if case .milestones(_, let before, let after, let all) = band, before || after {
                Button("All") { allMilestones = all }
                    .font(.kern(.caption, .semibold)).foregroundStyle(Statement.accent)
                    .buttonStyle(.kernPlain).padding(.top, 8).padding(.horizontal, 4).kernReach()
            }
        }
        StatementCard {
            switch band {
            case .milestones(let points, let before, let after, _):
                KernGoalMilestoneTrack(points: points, moreBefore: before, moreAfter: after).padding(.vertical, 4)
            case .weeks(let weeks):
                if weeks.isEmpty {
                    Text("The first week shows here once it ends.").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                } else {
                    KernGoalWeekDots(weeks: weeks)
                }
            case .columns(let values, let target, let higherIsBetter):
                KernGoalColumns(values: values, target: target, tint: Statement.accent, height: 90, higherIsBetter: higherIsBetter)
            }
        }
    }

    @ViewBuilder private func insightsSection(_ items: [LongTermGoalContent.Insight]) -> some View {
        if !items.isEmpty {
            StatementSectionLabel(text: String(localized: "Insights"))
            StatementCard {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    if index > 0 { StatementRule() }
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: item.icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(Statement.dim)
                            .frame(width: 22).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: item.title).font(.kern(.subheadline))
                            if let caption = item.caption {
                                Text(verbatim: caption).font(.kern(.caption)).foregroundStyle(Statement.dim)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Spacer(minLength: 8)
                        Text(verbatim: item.value).font(.kern(.subheadline, .semibold)).monospacedDigit()
                            .foregroundStyle(item.tone.map { KernGoalLook.color($0) } ?? Statement.text)
                    }
                    .padding(.vertical, 9)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    /// What can be done with the goal: its history, keeping it on Today, pausing it.
    private func manageSection(_ snapshot: GoalTrackingSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            StatementSectionLabel(text: String(localized: "Manage"))
            StatementCard {
                Button { showJourney = true } label: {
                    KernSettingsRowLabel(title: String(localized: "Details and history"), symbol: "clock.arrow.circlepath",
                                         tint: Statement.accent)
                }
                .buttonStyle(.kernPlain)
                StatementRule()
                KernSettingsToggle(title: String(localized: "Keep on Today"),
                                   isOn: Binding(get: { GoalPrefs.pinnedLongTermIds.contains(goalId) },
                                                 set: { GoalPrefs.setPinned(goalId, $0); tracking.objectWillChange.send() }))
                StatementRule()
                if snapshot.goal.status == .paused {
                    Button { goals.resume(goalId); refresh() } label: {
                        KernSettingsRowLabel(title: String(localized: "Resume"), symbol: "play.fill", tint: Statement.good, chevron: false)
                    }
                    .buttonStyle(.kernPlain)
                } else {
                    Menu {
                        ForEach(CoachGoal.PauseReason.allCases) { reason in
                            Button(reason.label.localizedCatalogValue) { goals.pause(goalId, reason: reason); refresh() }
                        }
                    } label: {
                        KernSettingsRowLabel(title: String(localized: "Pause"), symbol: "pause.fill", tint: Statement.dim, chevron: false)
                    }
                }
            }
        }
    }

    private func refresh() { Task { await tracking.refresh(repo: repo) } }
}

/// Every waypoint of a long route, from the bottom: the band shows five, this shows how far it all goes.
private struct KernGoalMilestoneListSheet: View {
    let points: [LongTermGoalContent.Point]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                StatementScreen {
                    StatementHeader(title: String(localized: "Milestones"),
                                    subtitle: String(localized: "\(points.filter { $0.state == .reached }.count) of \(points.count) reached"))
                    StatementCard {
                        ForEach(Array(points.enumerated()), id: \.element.id) { index, point in
                            if index > 0 { StatementRule() }
                            HStack(spacing: 12) {
                                Image(systemName: point.state == .reached ? "checkmark.circle.fill"
                                      : point.state == .next ? "circle.circle" : "circle")
                                    .foregroundStyle(point.state == .open ? Statement.faint : Statement.good)
                                    .accessibilityHidden(true)
                                Text(verbatim: point.label).font(.kern(.subheadline, point.state == .next ? .semibold : nil)).monospacedDigit()
                                    .foregroundStyle(point.state == .open ? Statement.dim : Statement.text)
                                Spacer()
                                if point.state == .next {
                                    Text("Up next").font(.kern(.caption, .semibold)).foregroundStyle(Statement.good)
                                }
                            }
                            .frame(minHeight: 40)
                            .id(point.id)
                        }
                    }
                }
                .onAppear {
                    if let next = points.first(where: { $0.state == .next }) { proxy.scrollTo(next.id, anchor: .center) }
                }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.foregroundStyle(Statement.accent) }
            }
            .toolbarBackground(.hidden, for: .navigationBar)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

/// The coach's tip on this goal's own figures, new at most once a day or when its state changes. Absent without
/// the coach, a connection or data sharing, and while the first tip is on its way. Tapping it opens the coach
/// with this goal as the topic. The original's `LongTermGoalTipCard`, in Kern's parts.
private struct KernLongTermGoalTipCard: View {
    let goal: CoachGoal
    let reading: GoalShapeReading

    @EnvironmentObject private var coach: AICoachEngine
    @ObservedObject private var tips = LongTermGoalTipStore.shared
    @AppStorage(CoachFeaturePrefs.enabledKey) private var coachEnabled = false

    private var stateKey: String { reading.state?.rawValue ?? "none" }

    var body: some View {
        Group {
            if coachEnabled, LongTermGoalTipStore.allowed(reading, coach: coach),
               let tip = tips.current(for: goal.id, state: stateKey) {
                Button {
                    coach.openedFromCard(LongTermGoalTipStore.cardContext(goal: goal, reading: reading))
                    NotificationCenter.default.post(name: .noopOpenCoachCard, object: nil)
                } label: {
                    StatementCard {
                        Label("Coach tip", systemImage: "sparkles").font(.kern(.caption, .semibold)).foregroundStyle(Statement.accent)
                        Text(verbatim: tip.text).font(.kern(.subheadline)).foregroundStyle(Statement.text)
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 6)
                        Text("Ask the coach about this goal").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                            .padding(.top, 6)
                    }
                }
                .buttonStyle(.kernPlain)
                .accessibilityHint("Opens the AI coach with this goal's figures.")
            }
        }
        .task(id: stateKey) {
            guard coachEnabled else { return }
            await tips.refreshIfNeeded(goal: goal, reading: reading, coach: coach)
        }
    }
}

// MARK: - An older long-term goal's journey

/// The goal, made visible: where you stand, what's next, how the last stretch went. Never an invented
/// percentage: a fraction only appears when built from a real measurement. A sheet with Done, as the
/// original. Replaces `JourneyView` on iOS.
struct KernJourneyView: View {
    @AppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = EffortScale.hundred.rawValue
    private var effortScale: EffortScale { UnitPrefs.resolveEffortScale(effortScaleRaw) }

    @EnvironmentObject private var coach: AICoachEngine
    @EnvironmentObject private var repo: Repository
    @ObservedObject private var goalStore = CoachGoalStore.shared
    @ObservedObject private var planStore = CoachPlanStore.shared
    @ObservedObject private var contributionStore = GoalContributionStore.shared
    @ObservedObject private var trackingStore = GoalTrackingStore.shared
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AppleInspiredColorsPrefs.enabledKey) private var appleColors = AppleInspiredColorsPrefs.defaultEnabled

    let goalId: UUID

    @State private var evidence = GoalFeasibility.Evidence()
    @State private var loaded = false
    @State private var showEditor = false
    @State private var showSetAsideDialog = false
    @State private var openExplanations: Set<String> = []
    @State private var showLogSession = false
    @State private var logSessionText = ""
    @State private var dismissedReachedCandidate = false
    @State private var editingContribution: GoalWorkoutAttributionSuggestion?
    @State private var editingMilestone: JourneyView.MilestoneEdit?

    var body: some View {
        NavigationStack {
            StatementScreen {
                if let goal = goalStore.goal(id: goalId) {
                    StatementHeader(title: goal.title.isEmpty ? goal.kind.label.localizedCatalogValue : goal.title,
                                    subtitle: GoalJourney.timeSummary(goal) ?? "")
                    if let ack = goal.acknowledgedRisk {
                        KernSettingsNote(text: String(localized: "Pace acknowledged: \"\(ack.reason)\""))
                    }
                    closureOrExpiryCard(goal)
                    if goal.templateId == nil {
                        progressCard(goal)
                        routeCard(goal)
                        trendCard(goal)
                        weeklyMomentumCard(goal)
                        milestonesCard(goal)
                        readinessCard
                    }
                    planHistoryCard
                    contributionCard(goal)
                    if !goal.history.isEmpty { historyCard(goal) }
                } else {
                    StatementHeader(title: String(localized: "Your journey"), subtitle: "")
                    StatementCard {
                        Text("No goal set").font(.kern(.headline))
                        Text("Set one from Coach settings to see your journey here.")
                            .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.top, 4)
                    }
                }
            }
            .navigationTitle("Your journey")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { Text(verbatim: "") }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.foregroundStyle(Statement.accent) }
            }
            .toolbarBackground(.hidden, for: .navigationBar)
            .task {
                guard !loaded else { return }
                loaded = true
                await PlanReconciliationCoordinator.reconcile(repo: repo)
                await trackingStore.refresh(repo: repo)
                evidence = await coach.goalEvidence()
            }
            // LOCAL PATCH 218: Kern's editors (KernGoalEditing.swift); they were the originals in Kern's ground.
            .sheet(isPresented: $showEditor) { KernCoachGoalEditorView(isOnboarding: false, editingGoalId: goalId) }
            .sheet(item: $editingContribution) { suggestion in
                KernGoalWorkoutAttributionSheet(suggestion: suggestion) { Task { await trackingStore.refresh(repo: repo) } }
            }
            .sheet(item: $editingMilestone) { edit in
                KernMilestoneEditorSheet(edit: edit, unit: goalStore.goal(id: edit.goalId)?.kind.unit ?? "") {
                    Task { await trackingStore.refresh(repo: repo) }
                }
            }
            .confirmationDialog("Set this goal aside?", isPresented: $showSetAsideDialog, titleVisibility: .visible) {
                Button("Injury or health") { goalStore.setAside(goalId, reason: "injury or health") }
                Button("Life got busy") { goalStore.setAside(goalId, reason: "life got busy") }
                Button("Priorities changed") { goalStore.setAside(goalId, reason: "priorities changed") }
                Button("No particular reason") { goalStore.setAside(goalId, reason: "") }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("It stays in your history. Nothing is lost, and there's nothing to justify.")
            }
        }
    }

    // MARK: The route

    @ViewBuilder private func routeCard(_ goal: CoachGoal) -> some View {
        if !goal.milestones.isEmpty {
            let snapshot = trackingStore.snapshot(for: goal.id)
            StatementCard {
                StatementCardTitle(title: String(localized: "Your route"))
                if let line = courseSummary(snapshot) {
                    Text(line).font(.kern(.subheadline)).fixedSize(horizontal: false, vertical: true).padding(.bottom, 4)
                }
                ForEach(Array(goal.milestones.enumerated()), id: \.element.id) { index, milestone in
                    if index > 0 { StatementRule() }
                    Button { editingMilestone = .init(goalId: goal.id, milestone: milestone) } label: {
                        waypointRow(goal, milestone, isNext: snapshot?.nextMilestone?.id == milestone.id)
                    }
                    .buttonStyle(.kernPlain)
                }
                Text("Waypoints are a plan, not a score. Tap one to move it.")
                    .font(.kern(.caption)).foregroundStyle(Statement.faint).padding(.top, 6)
                KernGoalTextButton(title: String(localized: "Reset to suggestion")) {
                    goalStore.resetMilestones(goalId: goal.id)
                    Task { await trackingStore.refresh(repo: repo) }
                }
                .padding(.top, 10)
            }
        }
    }

    private func waypointRow(_ goal: CoachGoal, _ milestone: CoachGoal.Milestone, isNext: Bool) -> some View {
        let reached = milestone.achievedAt != nil
        // LOCAL PATCH 222: numbers on this page in the reader's format ("7,5 km"), as elsewhere in the app.
        let number = Self.decimal(milestone.value)
        let value = number + " " + goal.kind.unit
        return HStack(spacing: 10) {
            Image(systemName: reached ? "checkmark.circle.fill" : (isNext ? "target" : "circle"))
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(reached ? Statement.good : (isNext ? Statement.accent : Statement.faint))
                .accessibilityHidden(true)
            Text(value).font(.kern(.subheadline, isNext ? .semibold : nil)).monospacedDigit()
                .foregroundStyle(reached ? Statement.dim : Statement.text)
            if milestone.isCustom {
                Text("edited").font(.kern(.caption)).foregroundStyle(Statement.faint)
            }
            Spacer(minLength: 8)
            Text((milestone.achievedAt ?? milestone.expectedDate).formatted(.dateTime.day().month(.abbreviated)))
                .font(.kern(.caption)).foregroundStyle(reached ? Statement.good : Statement.dim)
        }
        .frame(minHeight: 40)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(reached
                            ? Text("Reached \(number) \(goal.kind.unit)")
                            : Text("Waypoint \(number) \(goal.kind.unit), expected \(milestone.expectedDate.formatted(.dateTime.day().month()))"))
    }

    // LOCAL PATCH 222: one decimal in the reader's number format; `fixed` keeps the decimal on whole numbers.
    static func decimal(_ value: Double, fixed: Bool = false) -> String {
        value.formatted(.number.precision(.fractionLength(fixed ? 1...1 : 0...1)))
    }

    private func courseSummary(_ snapshot: GoalTrackingSnapshot?) -> String? {
        guard let snapshot, let course = snapshot.course, let goal = goalStore.goal(id: goalId) else { return nil }
        // LOCAL PATCH 222: the verdict word is the trend card's (one judgement), in the reader's number format.
        return JourneyExplain.courseLine(goal: goal, trend: snapshot.trend, course: course,
                                         current: snapshot.measurement?.value)
    }

    // MARK: Closure, or the passed-date fork

    @ViewBuilder private func closureOrExpiryCard(_ goal: CoachGoal) -> some View {
        switch goal.status {
        case .achieved:
            StatementCard {
                Label("You made it", systemImage: "checkmark.seal.fill").font(.kern(.headline)).foregroundStyle(Statement.good)
                Text("This goal is closed as achieved. Everything below is its story. Set a new one whenever you're ready.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true).padding(.top, 4)
            }
        case .abandoned:
            StatementCard {
                Label("This goal was set aside", systemImage: "moon.zzz").font(.kern(.headline))
                Text("Its story below stays yours. A new goal is one tap away in Coach settings.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true).padding(.top, 4)
            }
        case .active where GoalJourney.appearsReached(goal, current: trackingStore.snapshot(for: goal.id)?.measurement?.value)
                            && !dismissedReachedCandidate:
            StatementCard(lifted: true) {
                Label("Your measured target appears reached", systemImage: "target").font(.kern(.headline))
                    .foregroundStyle(Statement.accent)
                Text("Kern will not close the goal for you. Confirm it only if this measurement means the goal is complete to you.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true).padding(.top, 4)
                HStack(spacing: 8) {
                    Button("Mark as achieved") { goalStore.markAchieved(goal.id) }
                        .buttonStyle(KernButtonStyle(compact: true))
                    Button("Keep working") { dismissedReachedCandidate = true }
                        .buttonStyle(KernButtonStyle(kind: .secondary, compact: true))
                }
                .padding(.top, 12)
            }
        case .active where (ProactiveCoach.daysPastTarget(goal) ?? 0) >= 1:
            StatementCard(lifted: true) {
                Label("Your target date has passed", systemImage: "calendar.badge.exclamationmark")
                    .font(.kern(.headline)).foregroundStyle(KernSoft.amber)
                Text("How did it go? Close it out, give it more time, or set it aside. Your call.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true).padding(.top, 4)
                HStack(spacing: 18) {
                    KernGoalTextButton(title: String(localized: "I reached it")) { goalStore.markAchieved(goalId) }
                    KernGoalTextButton(title: String(localized: "Extend the date")) { showEditor = true }
                    KernGoalTextButton(title: String(localized: "Set aside"), tint: Statement.dim) { showSetAsideDialog = true }
                }
                .padding(.top, 10)
            }
        default:
            EmptyView()
        }
    }

    // MARK: Progress: a real measurement or an honest fallback

    private func progressCard(_ goal: CoachGoal) -> some View {
        let measured = measuredProgress(goal)
        return StatementCard {
            StatementCardTitle(title: String(localized: "Progress"))
            VStack(alignment: .leading, spacing: 8) {
                if let measured {
                    if let fraction = measured.fraction {
                        KernBar(fraction: fraction, color: Statement.good, height: 8)
                            .accessibilityElement()
                            .accessibilityLabel("Progress toward your goal")
                            .accessibilityValue("\(Int((fraction * 100).rounded())) percent")
                    }
                    Text(measured.line).font(.kern(.subheadline))
                }
                Text(JourneyExplain.countLine(for: goal.kind, count: completedSessionCount(for: goal)))
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                explanation(id: "progress", text: JourneyExplain.progressExplanation(for: goal.kind) + "\n\n"
                            + JourneyExplain.sessionRule(for: goal.kind).definition)
                if JourneyExplain.sessionRule(for: goal.kind).allowsManualLog, goal.status == .active {
                    logSessionRow(goal)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The fraction comes from `GoalTrackingEngine`, as Today's ring and the goal card draw it.
    private func measuredProgress(_ goal: CoachGoal) -> (fraction: Double?, line: String)? {
        guard let snapshot = trackingStore.snapshot(for: goal.id), let measurement = snapshot.measurement else { return nil }
        // LOCAL PATCH 222: the reader's number format, and the one target every screen states (`displayTarget`).
        // The goal list's amount format too, so "14 sessions/week" there is not "13,8" here.
        let amount = { (v: Double) in GoalTrackingSnapshot.amountText(v, goal.kind) }
        let value = amount(measurement.value)
        let unit = goal.kind.unit
        guard goal.kind.isQuantified else {
            return (nil, String(localized: "Currently \(value) \(unit): held, not scored."))
        }
        guard let baselineValue = goal.baseline, let targetValue = snapshot.displayTarget, targetValue != baselineValue else {
            return (nil, String(localized: "Currently \(value) \(unit). Set a starting point and target to see a progress bar."))
        }
        let baseline = amount(baselineValue), target = amount(targetValue)
        let line = goal.kind == .consistency
            ? String(localized: "Averaging \(value) \(unit) over the last 4 weeks, from \(baseline) toward \(target).")
            : String(localized: "\(value) \(unit) now, from \(baseline) toward \(target) \(unit).")
        return (snapshot.progressFraction, line)
    }

    /// A folded "How is this worked out?" note under a card.
    @ViewBuilder private func explanation(id: String, text: String) -> some View {
        let open = openExplanations.contains(id)
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.snappy) { if open { openExplanations.remove(id) } else { openExplanations.insert(id) } }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle").font(.system(size: 11, weight: .semibold)).foregroundStyle(Statement.dim)
                        .accessibilityHidden(true)
                    Text("How is this worked out?").font(.kern(.caption, .medium)).foregroundStyle(Statement.accent)
                    Image(systemName: open ? "chevron.up" : "chevron.down").font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Statement.dim).accessibilityHidden(true)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 30).contentShape(Rectangle())
            }
            .buttonStyle(.kernPlain)
            .accessibilityLabel(open ? "Hide how this is worked out" : "Show how this is worked out")
            if open {
                Text(text).font(.kern(.caption)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// "I did something for this goal": a completed session linked to the goal, for kinds Kern cannot measure.
    @ViewBuilder private func logSessionRow(_ goal: CoachGoal) -> some View {
        if showLogSession {
            VStack(alignment: .leading, spacing: 8) {
                TextField(logPlaceholder(goal.kind), text: $logSessionText)
                    .textFieldStyle(.plain).font(.kern(.subheadline))
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .background(Statement.raised, in: RoundedRectangle(cornerRadius: KernRadius.small, style: .continuous))
                    .accessibilityLabel("What you did for this goal")
                HStack(spacing: 18) {
                    KernGoalTextButton(title: String(localized: "Cancel"), tint: Statement.dim) {
                        showLogSession = false
                        logSessionText = ""
                    }
                    KernGoalTextButton(title: String(localized: "Log it")) { logSession(for: goal) }
                        .disabled(logSessionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Spacer(minLength: 0)
                }
            }
        } else {
            Button { showLogSession = true } label: {
                Label("Log something for this goal", systemImage: "plus.circle")
                    .font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.accent)
                    .frame(minHeight: 36)
            }
            .buttonStyle(.kernPlain)
            .accessibilityLabel("Log something you did for this goal")
        }
    }

    private func logPlaceholder(_ kind: CoachGoal.Kind) -> String {
        switch kind {
        case .stress: return String(localized: "e.g. 10 min breathing")
        case .recovery: return String(localized: "e.g. full rest day")
        case .strength: return String(localized: "e.g. full-body session")
        default: return String(localized: "what you did")
        }
    }

    private func logSession(for goal: CoachGoal) {
        let what = logSessionText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !what.isEmpty else { return }
        planStore.addUserSession(day: Repository.localDayKey(Date()), time: nil, sport: what, intent: .easy, goalId: goal.id)
        if let logged = planStore.proposals.first(where: { $0.serves(goal.id) && $0.sport == what }) {
            planStore.complete(logged.id)
        }
        showLogSession = false
        logSessionText = ""
    }

    // MARK: Trend

    private func trendCard(_ goal: CoachGoal) -> some View {
        let trend = trackingStore.snapshot(for: goal.id)?.trend ?? JourneyExplain.trend(goal: goal, current: nil)
        return StatementCard {
            HStack {
                StatementCardTitle(title: String(localized: "Trend towards the goal"))
                Spacer()
                Text(JourneyExplain.label(for: trend.verdict)).font(.kern(.caption, .medium))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(Statement.raised))
                    .padding(.bottom, 8)
            }
            Text(trend.line).font(.kern(.subheadline)).foregroundStyle(Statement.body).fixedSize(horizontal: false, vertical: true)
            explanation(id: "trend", text: JourneyExplain.trendExplanation).padding(.top, 4)
        }
    }

    // MARK: Goal weeks

    private func weeklyMomentumCard(_ goal: CoachGoal) -> some View {
        let snapshot = trackingStore.snapshot(for: goal.id)
        return StatementCard {
            StatementCardTitle(title: String(localized: "Goal weeks"), note: snapshot.map { String(localized: "\($0.currentStreak) in a row") })
            if let snapshot {
                HStack {
                    Text("Plan \(snapshot.currentWeek.planCompleted)/\(snapshot.currentWeek.planPlanned)")
                    Text("Daily actions \(snapshot.currentWeek.actionCompleted)/\(snapshot.currentWeek.actionPlanned)")
                    Spacer()
                    Text("Best \(snapshot.bestStreak)")
                }
                .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                KernGoalWeekChips(recent: snapshot.recentWeeks, current: snapshot.currentWeek, dated: true).padding(.top, 8)
            } else {
                Text("Goal-week tracking is loading.").font(.kern(.footnote)).foregroundStyle(Statement.dim)
            }
            explanation(id: "goal-weeks", text: String(localized: "Execution and outcome stay separate. A completed calendar week counts when both non-empty lanes (planned sessions and due daily actions) reach at least 80%. Paused weeks and weeks protected by illness, pain or travel neither extend nor break the run. Weeks with nothing due are neutral."))
                .padding(.top, 4)
        }
    }

    // MARK: Supporting activities and what was reached

    @ViewBuilder private func contributionCard(_ goal: CoachGoal) -> some View {
        let contributions = contributionStore.contributions
            .filter { $0.goalIds.contains(goal.id) }
            .sorted { $0.workout.startTs > $1.workout.startTs }
        if !contributions.isEmpty {
            StatementCard {
                StatementCardTitle(title: String(localized: "Supporting activities"))
                Text("These show execution, not proof that the outcome itself was reached.")
                    .font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.bottom, 4)
                ForEach(Array(contributions.prefix(8).enumerated()), id: \.element.id) { index, item in
                    if index > 0 { StatementRule() }
                    Button {
                        editingContribution = .init(workout: item.workout, suggestedGoalIds: item.goalIds)
                    } label: {
                        HStack {
                            Image(systemName: "checkmark.circle").foregroundStyle(Statement.accent)
                            Text(item.workout.sport).font(.kern(.subheadline))
                            Spacer()
                            Text(Date(timeIntervalSince1970: Double(item.workout.startTs)).formatted(date: .abbreviated, time: .omitted))
                                .font(.kern(.caption)).foregroundStyle(Statement.dim)
                            Image(systemName: "pencil").font(.system(size: 11)).foregroundStyle(Statement.dim)
                        }
                        .frame(minHeight: 40).contentShape(Rectangle())
                    }
                    .buttonStyle(.kernPlain)
                }
            }
        }
    }

    private func milestonesCard(_ goal: CoachGoal) -> some View {
        let inputs = milestoneInputs(goal)
        let achieved = JourneyMilestones.achieved(inputs)
        let rule = JourneyExplain.sessionRule(for: goal.kind)
        return StatementCard {
            StatementCardTitle(title: String(localized: "What you've reached"))
            if achieved.isEmpty {
                Text("Nothing yet: that's normal for a goal this new.").font(.kern(.footnote)).foregroundStyle(Statement.dim)
            } else {
                ForEach(achieved) { m in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "checkmark.seal.fill").foregroundStyle(Statement.good).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(m.title).font(.kern(.subheadline))
                            Text(m.detail).font(.kern(.caption)).foregroundStyle(Statement.dim)
                        }
                    }
                    .padding(.vertical, 4)
                    .accessibilityElement(children: .combine)
                }
            }
            StatementRule().padding(.vertical, 8)
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "arrow.forward.circle").foregroundStyle(Statement.accent).accessibilityHidden(true)
                Text(JourneyMilestones.nextSuggestion(inputs)).font(.kern(.footnote)).foregroundStyle(Statement.body)
                    .fixedSize(horizontal: false, vertical: true)
            }
            explanation(id: "milestones", text: String(localized: "These are statements about what has already happened, never streaks or scores: a first week with at least one \(rule.localizedNoun) done, the \(rule.localizedPluralNoun) you've completed, your longest recorded run, a week without a pain or illness skip, and a week whose average Charge ran higher than the one before it. The dated waypoints ahead of you live under Your route."))
                .padding(.top, 4)
        }
    }

    private func milestoneInputs(_ goal: CoachGoal) -> JourneyMilestones.Inputs {
        let days = Calendar.current.dateComponents([.day], from: goal.createdAt, to: Date()).day ?? 0
        return JourneyMilestones.Inputs(
            daysSinceGoalCreated: max(0, days),
            completedSessionCount: completedSessionCount(for: goal),
            longestRunKm: trackingStore.snapshot(for: goal.id)?.longestRunSinceStart?.value,  // LOCAL PATCH 222
            recentAvgCharge: coach.meanTrustedCharge(lastDays: 7),
            priorAvgCharge: coach.meanTrustedCharge(lastDays: 7, endingDaysAgo: 7),
            hasRecentCautionSkip: planStore.recentCautionSkip() != nil,
            measuredSessionsPerWeek: goal.kind == .consistency   // LOCAL PATCH 222
                ? trackingStore.snapshot(for: goal.id)?.measurement?.value : nil)
    }

    private func completedSessionCount(for goal: CoachGoal) -> Int {
        planStore.completedSessions(forGoal: goal.id, since: Repository.localDayKey(goal.createdAt)).count
    }

    // MARK: Readiness, from the engine the coach reads

    private var readinessCard: some View {
        let readiness = coach.currentReadiness()
        return StatementCard {
            HStack {
                StatementCardTitle(title: String(localized: "Readiness"))
                Spacer()
                Text(readinessLabel(readiness.level)).font(.kern(.caption, .medium))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(Statement.raised))
                    .padding(.bottom, 8)
            }
            Text(readiness.summary).font(.kern(.subheadline)).foregroundStyle(Statement.body).fixedSize(horizontal: false, vertical: true)
            explanation(id: "readiness", text: JourneyExplain.readinessExplanation).padding(.top, 4)
        }
    }

    private func readinessLabel(_ level: ReadinessEngine.Level) -> String {
        switch level {
        case .primed: return "Push"
        case .balanced: return "Maintain"
        case .strained, .rundown: return "Rest"
        case .insufficient: return "Calibrating"
        }
    }

    // MARK: Planned vs actual

    private var planHistoryCard: some View {
        let today = Repository.localDayKey(Date())
        let recent = Array(planStore.proposals
            .filter { $0.serves(goalId) && $0.day < today && $0.status.isDecided }
            .sorted { $0.day > $1.day }
            .prefix(10))
        let upcoming = Array(planStore.commitments(fromDay: today).filter { $0.serves(goalId) }.prefix(5))
        return StatementCard {
            StatementCardTitle(title: String(localized: "Planned vs actual"))
            if upcoming.isEmpty && recent.isEmpty {
                Text("Nothing planned yet.").font(.kern(.footnote)).foregroundStyle(Statement.dim)
            } else {
                ForEach(upcoming) { p in planRow(p) }
                if !upcoming.isEmpty && !recent.isEmpty { StatementRule().padding(.vertical, 4) }
                ForEach(recent) { p in planRow(p) }
            }
        }
    }

    private func planRow(_ p: PlanProposal) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: planIcon(p.status)).font(.system(size: 12)).foregroundStyle(Statement.dim).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(p.summary(effortScale: effortScale)).font(.kern(.subheadline))
                Text(planStatusLine(p)).font(.kern(.caption)).foregroundStyle(Statement.dim)
            }
            Spacer(minLength: 4)
            Text(p.day).font(.kern(.caption)).monospacedDigit().foregroundStyle(Statement.dim)
        }
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(p.summary(effortScale: effortScale)), \(planStatusLine(p)), \(p.day)")
    }

    private func planIcon(_ status: PlanProposal.Status) -> String {
        switch status {
        case .completed: return "checkmark.circle.fill"
        case .skipped: return "xmark.circle"
        case .declined: return "hand.thumbsdown"
        case .paused: return "pause.circle"
        case .modifiedByUser: return "arrow.triangle.2.circlepath"
        case .rescheduled: return "calendar.badge.clock"
        case .accepted: return "calendar"
        case .proposed: return "sparkles"
        }
    }

    private func planStatusLine(_ p: PlanProposal) -> String {
        switch p.status {
        case .skipped:
            if let reason = p.skipReason {
                return String(localized: "didn't happen, \(reason.label.localizedCatalogValue)")
            }
            return String(localized: "didn't happen")
        case .declined: return String(localized: "passed on this one")
        case .rescheduled: return String(localized: "moved to another day")
        default: return p.status.rawValue
        }
    }

    // MARK: Changes to the goal

    private func historyCard(_ goal: CoachGoal) -> some View {
        StatementCard {
            StatementCardTitle(title: String(localized: "Changes to this goal"))
            ForEach(Array(goal.history.reversed().prefix(10).enumerated()), id: \.offset) { _, event in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(event.date.formatted(date: .abbreviated, time: .omitted)).font(.kern(.caption)).foregroundStyle(Statement.dim)
                    Text(event.what).font(.kern(.footnote)).foregroundStyle(Statement.body).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 3)
            }
        }
    }
}

/// A long-term goal's weeks as chips, the running one hollow, on `GoalWeekGrid`'s colour table.
struct KernGoalWeekChips: View {
    let recent: [GoalTrackingSnapshot.GoalWeek]
    let current: GoalTrackingSnapshot.GoalWeek
    var dated = false

    var body: some View {
        HStack(spacing: 6) {
            ForEach(recent) { chip($0, isCurrent: false) }
            chip(current, isCurrent: true)
        }
    }

    private func chip(_ week: GoalTrackingSnapshot.GoalWeek, isCurrent: Bool) -> some View {
        let tint = KernGoalLook.week(week.state)
        return VStack(spacing: 3) {
            Group {
                if isCurrent {
                    RoundedRectangle(cornerRadius: 3).strokeBorder(tint, lineWidth: 1.5)
                } else {
                    RoundedRectangle(cornerRadius: 3).fill(tint)
                }
            }
            .frame(height: 8)
            if dated {
                Text(week.start.formatted(.dateTime.day().month(.abbreviated))).font(.kern(size: 8)).foregroundStyle(Statement.dim)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(GoalWeekGrid.label(for: week.state)))
    }
}
