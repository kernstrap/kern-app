import SwiftUI
import Charts
import StrandDesign
import StrandAnalytics
import StrandCore
import WhoopStore

// LOCAL PATCH: the Statement screen layer.

/// Sleep: time asleep, bed and wake, the stage timeline as stored, and stages that sum to the night.
struct StatementSleepView: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore   // LOCAL PATCH: today's Effort for tonight's need
    @Environment(\.sleepPresentationStore) private var sceneSleepStore
    @Environment(\.dashboardAppModel) private var appModel
    @Environment(\.statementEmbedded) private var embedded
    /// LOCAL PATCH 261: the one part the Sleep tab's section bar shows; nil draws them all.
    @Environment(\.kernShownPart) var shownPart
    @ObservedObject private var actions = KernSleepActions.shared
    @StateObject private var editor = SleepNightEditor()
    /// LOCAL PATCH 181: true while "Edit this night" is pushed, so its wake-time question is asked there and
    /// not by this page underneath it.
    @State private var inEditPage = false

    @State private var presentation: SleepPresentation?
    /// LOCAL PATCH: the date control picks the night that ended on its day; that day may have none.
    @ObservedObject private var selection = HealthDate.shared
    @State private var appliedDate = ""
    @State private var noNightThatDay = false
    @State private var night: Night?
    @State private var offset = 0
    @State private var restByDay: [String: Double] = [:]
    @ObservedObject private var sleepScore = KernSleepScore.shared
    /// LOCAL PATCH 119: whether the shown night may still be going on.
    @ObservedObject private var nightOpen = KernNightOpen.shared
    @State private var loaded = false
    @State private var onsetReviewDue = false   // LOCAL PATCH (Kern 1.1.3)
    @State private var how: StatementHow?
    /// A moment tapped on the stage chart, offered as the new wake time.
    @State private var picked: Date?
    /// When the strap alarm fired during or just after the shown night, if its log says so.
    @State private var alarmFired: Date?
    /// The wake time awaiting confirmation, and why.
    @State private var pendingWake: PendingWake?
    @State private var editFailure: String?
    /// LOCAL PATCH 176: the shown night's "Heart settled", and the usual time over recent nights.
    @State private var settle: KernHeartSettle.Night?
    @State private var settleUsual: Int?
    /// LOCAL PATCH: the need of the night still to come (`KernNeed.tonight`).
    @State private var tonightNeed: KernSleepNeed.Breakdown?
    /// LOCAL PATCH 125/126: the strap's SpO2 readings and how it sat, from the night's 5.0/MG aux rows.
    @State private var spo2: KernNightSpO2.Summary?
    @State private var fit: KernStrapFit.Night?
    /// LOCAL PATCH 127: the shown night's vitals, through the resolver Summary and Vitals use.
    @State private var vitals: [BodyVitalReading] = []
    /// LOCAL PATCH 129: the Vitals page, opened from the chart.
    /// LOCAL PATCH 163/164: the night's tags, the rough-night page, and the body clock.
    @State private var nightTags = Set<KernNightTag>()
    @State private var showRoughNight = false
    @State private var bodyClock: KernBodyClock.Summary?

    fileprivate struct PendingWake: Identifiable {
        let id = UUID()
        let date: Date
        let reason: String
    }

    private var sleepStore: SleepPresentationStore { sceneSleepStore ?? repo.sleepPresentation }
    private var nightCount: Int { presentation?.groups.count ?? 0 }

    private var wakeDate: Date? { night.map { Date(timeIntervalSince1970: TimeInterval($0.session.endTs)) } }
    private var wakeKey: String? { wakeDate.map(Repository.localDayKey) }
    private var nightRow: DailyMetric? { wakeKey.flatMap { key in repo.days.last(where: { $0.day == key }) } }

    var body: some View {
        StatementScreen {
          nightLayout   // LOCAL PATCH 180: the night look's page skeleton
        }
        .refreshable { await repo.refresh(); await load() }
        .task(id: SleepPresentationRevision(repo: repo)) { await load() }
        // LOCAL PATCH 236: timed, for the lag hunt (`KernHangWatch`).
        .task(id: selection.key) {
            KernHangWatch.page = "Sleep \(selection.key)"
            await KernHangWatch.timed("Sleep load \(selection.key)") { await load() }
        }
        .task(id: offset) { await KernHangWatch.timed("Sleep night \(offset)") { await loadNight() } }
        .task(id: night?.session.endTs) {
            picked = nil; pendingWake = nil
            await KernHangWatch.timed("Sleep night extras") {
                await loadAlarm(); await loadSettle(); await loadStrapSignals(); await loadVitals()
            }
        }
        .sleepNightEditing(editor)
        // LOCAL PATCH 261: the Sleep tab's title line asks; this page has the night and the editor.
        .onChange(of: actions.request) { _, request in takeAction(request) }
        .onChange(of: night?.session.endTs) { _, _ in
            if embedded, loaded, appliedDate == selection.key {
                actions.shown(key: selection.key, editable: night?.editTarget != nil)
            }
        }
        // LOCAL PATCH 160: "Change…" on the morning question opens the editor on that night.
        .onReceive(NotificationCenter.default.publisher(for: .kernMorningEdit)) { _ in openPendingEdit() }
        .task(id: SleepPresentationRevision(repo: repo)) { bodyClock = KernBodyClock.summary(await KernBodyClock.load(repo: repo)) }
        .task(id: night?.session.endTs) { await loadTags() }
        .task(id: SleepPresentationRevision(repo: repo)) { settleUsual = KernHeartSettleLoad.usual(await KernHeartSettleLoad.recent(repo: repo)) }
        .sheet(isPresented: $showRoughNight, onDismiss: { Task { await loadTags() } }) {
            if let night, let wakeKey {
                NavigationStack {
                    KernRoughNightView(wakeDay: wakeKey, headline: roughHeadline(night), detail: roughDetail(night))
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { showRoughNight = false } } }
                }
                .environmentObject(repo)
                .environment(\.dashboardAppModel, appModel)
            }
        }
        .onChange(of: night?.session.endTs) { _, _ in openPendingEdit() }
        .onAppear { openPendingEdit() }
        .modifier(wakeDialog(shown: !inEditPage))
        .alert("The night was not changed", isPresented: Binding(get: { editFailure != nil }, set: { if !$0 { editFailure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(editFailure ?? "") }
        .sheet(item: $how) { StatementHowSheet(how: $0) }
    }

    private var subtitle: String {
        guard let night, let wakeDate else {
            return loaded ? (noNightThatDay ? (selection.isToday ? "No night yet today" : "No night ended on this day") : "No nights on record") : " "
        }
        let count = nightCount
        let position = count > 0 ? " · night \(count - offset) of \(count)" : ""
        let onset = night.onsetDate.formatted(.dateTime.weekday(.wide))
        let wake = wakeDate.formatted(.dateTime.weekday(.wide))
        return (onset == wake ? wake : "\(onset) to \(wake)") + position
    }

    private var arrows: some View {
        HStack(spacing: 0) {
            Button { noNightThatDay = false; offset += 1 } label: {
                Image(systemName: "chevron.left").font(.kern(.body, .semibold)).frame(width: 44, height: 44)
                    .foregroundStyle(offset >= nightCount - 1 ? Statement.rule : Statement.text)
            }
            .disabled(offset >= nightCount - 1)
            .accessibilityLabel("Earlier night")
            Button { noNightThatDay = false; offset -= 1 } label: {
                Image(systemName: "chevron.right").font(.kern(.body, .semibold)).frame(width: 44, height: 44)
                    .foregroundStyle(offset <= 0 ? Statement.rule : Statement.text)
            }
            .disabled(offset <= 0)
            .accessibilityLabel("Later night")
        }
    }

    private func load() async {
        let asked = selection.key   // LOCAL PATCH 262
        let revision = SleepPresentationRevision(repo: repo)
        if let loadedPresentation = try? await sleepStore.presentation(repo: repo, revision: revision) {
            // LOCAL PATCH 181: the page holds a position counted back from the newest night. When a re-score
            // adds or merges a night, the same position is another night, so it follows the shown night's end.
            let shownEnd = night?.session.endTs
            presentation = loadedPresentation
            if let shownEnd, offset > 0, selection.key == appliedDate, !noNightThatDay,
               let moved = loadedPresentation.groups.firstIndex(where: { group in
                   group.contains { abs($0.endTs - shownEnd) <= SettledNight.boundTolerance }
               }) {
                offset = moved
            }
            if offset >= loadedPresentation.groups.count { offset = 0 }
            // LOCAL PATCH 67: also while the day still has no night. A page that loaded before the night was
            // scored kept "no night" for good, because the day itself never changed (seen 23 Nov: Today
            // showed the night, the Sleep tab did not).
            if selection.key != appliedDate || noNightThatDay {
                appliedDate = selection.key
                if let chosen = selection.day {
                    let found = StatementDay.nightOffset(wakeDay: Repository.localDayKey(chosen), groups: loadedPresentation.groups)
                    noNightThatDay = found == nil
                    if let found { offset = found }
                } else if embedded {
                    // Inside a Today or Sleep tab page, today means the night that ended today.
                    let found = StatementDay.nightOffset(wakeDay: Repository.localDayKey(Date()), groups: loadedPresentation.groups)
                    noNightThatDay = found == nil
                    offset = found ?? 0
                } else {
                    noNightThatDay = false
                    offset = 0
                }
            }
        }
        let series = await repo.exploreSeries(key: "sleep_performance", source: Repository.whoopSource, days: 120)
        restByDay = Dictionary(series.map { ($0.day, $0.value) }, uniquingKeysWith: { _, last in last })
        await sleepScore.refresh()
        tonightNeed = await KernNeed.tonight(repo: repo, profile: profile, sleepStore: sleepStore)
        await loadNight()
        loaded = true
        // LOCAL PATCH 262: the night for the day asked for is on the page now.
        if embedded, asked == selection.key { actions.shown(key: asked, editable: night?.editTarget != nil) }
    }

    private func loadNight() async {
        guard let presentation else { return }
        guard !noNightThatDay else { night = nil; return }
        let revision = SleepPresentationRevision(repo: repo)
        let requested = offset
        if let shown = try? await sleepStore.night(offset: offset, presentation: presentation, repo: repo,
                                                   revision: revision) {
            // LOCAL PATCH 181: arrows tapped quickly; only the night still asked for is shown.
            guard requested == offset else { return }
            night = shown
        } else if offset == 0, let latest = presentation.model?.night {
            night = latest   // LOCAL PATCH: a reload with nothing to show keeps the night on screen
        }
    }


    /// LOCAL PATCH: the chart runs from falling asleep to the last moment asleep. Lying awake before
    /// sleep and after waking is time in bed, which the tiles give; drawn here it only squeezes the night.
    private func sleptIntervals(_ night: Night) -> [SleepInterval] {
        let all = night.intervals.sorted { $0.start < $1.start }
        guard let first = all.firstIndex(where: { $0.stage != .awake }),
              let last = all.lastIndex(where: { $0.stage != .awake }) else { return all }
        return Array(all[first...last])
    }

    private func alarmInChart(_ fired: Date, _ night: Night) -> Bool {
        let slept = sleptIntervals(night)
        let bed = night.onsetDate
        let onset = bed.addingTimeInterval(slept.first?.start ?? 0)
        let end = slept.last.map { bed.addingTimeInterval($0.end) } ?? Date(timeIntervalSince1970: TimeInterval(night.session.endTs))
        return fired >= onset && fired <= end
    }

    /// The night's stages from falling asleep to the last moment asleep (`KernHypnogram`).
    private func timeline(_ night: Night) -> some View {
        let slept = sleptIntervals(night)
        let bed = night.onsetDate
        let onset = bed.addingTimeInterval(slept.first?.start ?? 0)
        let end = slept.last.map { bed.addingTimeInterval($0.end) }
            ?? Date(timeIntervalSince1970: TimeInterval(night.session.endTs))
        return KernHypnogram(intervals: slept, bed: bed, from: onset, to: max(end, onset.addingTimeInterval(60)),
                             picked: $picked, alarm: alarmFired, motion: night.motionEpochs,
                             epochSeconds: SleepStager.epochS, heading: "Stages")
    }

    // MARK: Corrections

    /// One-tap fixes for a wake time the strap got wrong. Both go through the app's own edit path.
    @ViewBuilder private func corrections(_ night: Night) -> some View {
        let wake = Date(timeIntervalSince1970: TimeInterval(night.session.endTs))
        if night.editTarget != nil {
            StatementCard {
                if let fired = alarmFired, abs(fired.timeIntervalSince(wake)) > 120 {
                    correctionRow("I woke at the alarm", "The strap alarm fired at \(Statement.clock(fired))") {
                        pendingWake = PendingWake(date: fired, reason: "The strap alarm fired then.")
                    }
                    StatementRule()
                }
                if let picked {
                    correctionRow("Awake from \(Statement.clock(picked))", "The moment you tapped on the chart") {
                        pendingWake = PendingWake(date: picked, reason: "You marked this moment on the chart.")
                    }
                } else {
                    Text("Tap the chart where you were already awake to cut the night there.")
                        .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.vertical, 10)
                }
                StatementRule()
                correctionRow("Edit bed and wake times", night.session.userEdited ? "You have corrected this night" : nil) {
                    editor.edit(night)
                }
                if night.editGroup.contains(where: \.userEdited) {
                    StatementRule()
                    correctionRow("Use the detected times again", "Drops your correction and works the night out afresh") {
                        Task { await clearCorrection() }
                    }
                }
            }
        }
    }

    private func correctionRow(_ title: String, _ detail: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.kern(.body))
                    if let detail { Text(detail).font(.kern(.footnote)).foregroundStyle(Statement.dim) }
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.kern(.footnote, .semibold)).foregroundStyle(Statement.dim)
            }
            .padding(.vertical, 8)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.kernPlain)
    }

    /// LOCAL PATCH 129: the night's vitals as Apple Health draws them (`KernVitalsChartView`), from the same
    /// readings and SpO2 summary as before.
    /// LOCAL PATCH 193: the card stands on the page itself, under the stage tiles, where it was a row of the
    /// list that opened a page holding it. The whole card is one link to the Vitals page for that night, on
    /// the stack's path. The chart is not dragged here: a drag that starts on it scrolls the page or changes
    /// the day like anywhere else, and the readout under a finger is the Vitals page's.
    @ViewBuilder private func vitalsCard(_ night: Night) -> some View {
        let key = Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(night.session.endTs)))
        let chart = KernVitalsChart.night(dayKey: key, readings: vitals, spo2Average: spo2?.average, days: repo.days)
        let figures = nightRow.map(overnightItems) ?? []
        if chart.measured > 0 {
            KernPageLink("vitals-" + key) { StatementVitalsView(nightKey: key) } label: {
                StatementCard {
                    KernEyebrow(text: "Vitals", trailing: chart.headline + " ›", icon: "waveform.path.ecg", tint: Statement.vitals)
                    if let note = KernVitalsChart.note(chart, illness: key == repo.today?.day ? appModel?.illnessSignal : nil) {
                        Text(note).font(.kern(.footnote)).foregroundStyle(Statement.text)
                            .multilineTextAlignment(.leading).padding(.top, 6)
                    }
                    KernVitalsChartView(night: chart, compact: true)
                        .allowsHitTesting(false)   // the card is the link; the chart takes no touch of its own here
                        .padding(.top, 10)
                    if !figures.isEmpty { StatementTrio(items: figures).padding(.top, 12) }
                    if let s = spo2 {
                        Text("Blood oxygen \(Int(s.average.rounded())) %, lowest \(Int(s.lowest.rounded())) %, \(s.windows) readings.")
                            .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                            .multilineTextAlignment(.leading).padding(.top, 8)
                    }
                    if fit?.loose == true {
                        Text("The strap may have been loose this night, so its readings are less reliable.")
                            .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                            .multilineTextAlignment(.leading).padding(.top, 4)
                    }
                }
            }
            .buttonStyle(.kernPlain)
            .accessibilityHint("Opens Vitals for this night")
        }
    }

    private func loadVitals() async {
        guard let night else { vitals = []; return }
        // Four hours past the wake, so the resolver's logical day (it rolls at 04:00) is the wake day.
        let wake = Date(timeIntervalSince1970: TimeInterval(night.session.endTs))
        let fresh = await StatementDay.vitals(repo: repo, now: wake.addingTimeInterval(4 * 3_600))
        guard night.session.endTs == self.night?.session.endTs else { return }
        vitals = fresh
    }

    /// LOCAL PATCH 125/126: one read of the night's aux rows for both.
    private func loadStrapSignals() async {
        spo2 = nil; fit = nil
        guard let night, let store = await repo.storeHandle() else { return }
        let from = night.session.effectiveStartTs, to = night.session.endTs
        guard to > from, let aux = try? await store.v18AuxSamples(deviceId: repo.deviceId, from: from, to: to,
                                                                  limit: Int.max), !aux.isEmpty else { return }
        let summary = KernNightSpO2.summary(aux, from: from, to: to)
        let judged = KernStrapFit.night(aux, from: from, to: to)
        guard night.session.endTs == self.night?.session.endTs else { return }
        spo2 = summary; fit = judged
    }

    /// The strap's own record of its alarm firing, from an hour into the night to half an hour after it.
    private func loadAlarm() async {
        alarmFired = nil
        guard let night, let store = await repo.storeHandle() else { return }
        let from = night.session.effectiveStartTs + 3600
        let to = night.session.endTs + 1800
        guard to > from,
              let events = try? await store.events(deviceId: repo.deviceId, from: from, to: to, limit: 5_000) else { return }
        // LOCAL PATCH 181: a night stepped away from while this loaded keeps its alarm to itself.
        guard night.session.endTs == self.night?.session.endTs else { return }
        if let fired = events.last(where: { $0.kind.hasPrefix("STRAP_DRIVEN_ALARM_EXECUTED") }) {
            alarmFired = Date(timeIntervalSince1970: TimeInterval(fired.ts))
        }
    }

    /// LOCAL PATCH 160: the editor for the night the morning question's "Change…" named, once it is shown.
    private func openPendingEdit() {
        guard let night else { return }
        let start = night.session.effectiveStartTs
        if KernMorningQuestion.takePendingRough(nightStart: start) { showRoughNight = true; return }
        guard KernMorningQuestion.takePendingEdit(nightStart: start) else { return }
        editor.edit(night)
    }

    // MARK: LOCAL PATCH 163, what was going on

    private func loadTags() async {
        guard let key = wakeKey else { nightTags = []; return }
        let found = await KernRoughNight.tags(day: key, repo: repo).tags
        if key == wakeKey { nightTags = found }
    }

    private func roughHeadline(_ night: Night) -> String {
        "\(night.onsetDate.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))) · Rest \(score(night).total)"
    }

    private func roughDetail(_ night: Night) -> String {
        "\(night.onsetText) – \(night.wakeText), \(Statement.duration(minutes: night.stages.asleep)) asleep."
    }

    /// "Set the wake time to …?", asked by whichever page is on screen.
    private func wakeDialog(shown: Bool) -> WakeDialog {
        WakeDialog(pending: shown ? pendingWake : nil, clear: { pendingWake = nil }, apply: { date in Task { await applyWake(date) } })
    }

    private func applyWake(_ date: Date) async {
        guard let night, let window = SleepGroupEdit.groupWindow(night.editGroup) else { return }
        let wakeTs = Int(date.timeIntervalSince1970)
        let outcome = await repo.editSleepGroupTimes(night.editGroup, newStartTs: window.start, newEndTs: wakeTs)
        switch outcome {
        case .success(let result):
            CoachBriefStamp.invalidateAfterSleepCorrection(wakeTs: wakeTs)
            if !result.retired.isEmpty {
                editor.presentUndo(result.retired, displayStart: window.start, windowEnd: wakeTs, fromEdit: true)
            }
            SleepNightEditor.scheduleRescore(wakeDays: result.affectedWakeDays, required: result.requiresLocalRescore,
                                             repo: repo, appModel: appModel)
            picked = nil
        case .failure(let failure):
            editFailure = SleepNightEditor.failureMessage(failure)
        }
    }

    /// LOCAL PATCH: back to what the strap's data says.
    private func clearCorrection() async {
        guard let night else { return }
        guard let days = await repo.clearSleepEdits(night.editGroup) else {
            editFailure = "The correction could not be removed."
            return
        }
        CoachBriefStamp.invalidateAfterSleepCorrection(wakeTs: night.session.endTs)
        SleepNightEditor.scheduleRescore(wakeDays: days, required: true, repo: repo, appModel: appModel)
        picked = nil
    }

    private func score(_ night: Night) -> AppleStyleSleepScore.Result {
        sleepScore.result(for: night)
    }

    /// LOCAL PATCH: the shown night's own need (usual + debt + the day before's effort − its naps).
    private var shownNeed: KernSleepNeed.Breakdown {
        KernNeed.night(wakeDay: wakeKey ?? Repository.localDayKey(Date()), days: repo.days,
                       restTraits: repo.restTraits, napsByDay: KernNeed.napsByDay(presentation))
    }

    private var needMinutes: Double { shownNeed.totalMin }

    private func needMet(_ night: Night) -> Int {
        Int((min(1, night.stages.asleep / max(needMinutes, 1)) * 100).rounded())
    }

    /// The stored sleep regularity the shown night was scored with (`sleep_consistency`).
    private var regularity: Double? {
        wakeKey.flatMap { repo.restTraits.consistencyPctByDay[$0] }
    }

    private func asleepShare(_ night: Night) -> String {
        guard night.timeInBed > 0 else { return "–" }
        return String(Int((night.stages.asleep / night.timeInBed * 100).rounded()))
    }

    private func loadSettle() async {
        guard let night else { settle = nil; return }
        let start = night.session.effectiveStartTs, end = night.session.endTs
        let fresh = await KernHeartSettleLoad.night(start: start, end: end, repo: repo)
        guard self.night?.session.endTs == end else { return }
        settle = fresh
    }

    /// LOCAL PATCH: the other sleeps of the same day. The app finds and stores them (they count toward
    /// the day's sleep), but the new Sleep page had nowhere to show them.
    @ViewBuilder private func naps(_ night: Night) -> some View {
        let main = night.mainGroupStarts
        let blocks = (presentation?.groups.indices.contains(offset) == true ? presentation?.groups[offset] ?? [] : [])
            .filter { !main.contains($0.startTs) }
            .sorted { $0.effectiveStartTs < $1.effectiveStartTs }
        if !blocks.isEmpty {
            StatementCard {
                StatementCardTitle(title: blocks.count == 1 ? "Nap" : "Naps", note: "the same day")
                ForEach(Array(blocks.enumerated()), id: \.element.startTs) { index, block in
                    if index > 0 { StatementRule() }
                    let asleep = SleepNight.asleepMinutes(block.stagesJSON, effectiveStartTs: block.effectiveStartTs)
                    StatementRow(label: "\(Statement.clock(Date(timeIntervalSince1970: TimeInterval(block.effectiveStartTs)))) to \(Statement.clock(Date(timeIntervalSince1970: TimeInterval(block.endTs))))",
                                 detail: block.userEdited ? "Corrected by hand" : nil,
                                 value: asleep > 0 ? Statement.duration(minutes: asleep) : Statement.duration(minutes: Double(block.endTs - block.effectiveStartTs) / 60),
                                 dot: Statement.sleep)
                }
            }
        }
    }

    /// The strap's own nights, newest last. One or two nights show as one or two bars.
    @ViewBuilder private var recentNights: some View {
        let nights = StatementDayPoint.points(
            repo.days.filter { $0.day <= Repository.localDayKey(selection.shown) }.suffix(14).compactMap { row in row.totalSleepMin.map { (day: row.day, value: $0 / 60) } },
            strap: true)
        if !nights.isEmpty {
            StatementCard {
                StatementCardTitle(title: "Recent nights", note: "\(nights.count) on record · hours asleep")
                Chart {
                    ForEach(nights) { point in
                        BarMark(x: .value("Night", point.date, unit: .day), y: .value("Hours", point.value), width: .fixed(18))
                            .foregroundStyle(Statement.sleep)
                            .cornerRadius(4)
                            .annotation(position: .top, spacing: 3) {
                                Text(Statement.duration(minutes: point.value * 60)).font(.kern(.caption2)).monospacedDigit()
                                    .foregroundStyle(Statement.dim)
                            }
                    }
                    RuleMark(y: .value("Need", shownNeed.usualMin / 60))
                        .foregroundStyle(Statement.dim)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
                .chartXScale(domain: recentDomain(nights))
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day, count: 2)) { _ in
                        AxisValueLabel(format: .dateTime.day().month(.abbreviated)).foregroundStyle(Statement.dim)
                    }
                }
                .chartYAxis(.hidden)
                .frame(height: 150)
                Text("The dashed line is your usual sleep need.").font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.top, 6)
            }
        }
    }

    /// Always a week wide at least, so two nights sit as two bars instead of filling the card.
    private func recentDomain(_ nights: [StatementDayPoint]) -> ClosedRange<Date> {
        let last = (nights.map(\.date).max() ?? Date()).addingTimeInterval(86_400)
        let first = min(nights.map(\.date).min() ?? last, last.addingTimeInterval(-8 * 86_400))
        return first.addingTimeInterval(-43_200)...last
    }

    /// The night as one bar, each stage as wide as its share.
    private func stageBar(_ night: Night) -> some View {
        let parts: [(SleepStage, Double)] = [(.deep, night.stages.deep), (.rem, night.stages.rem),
                                             (.light, night.stages.light), (.awake, night.stages.awake)]
        let total = max(parts.map(\.1).reduce(0, +), 1)
        return GeometryReader { geo in
            HStack(spacing: 2) {
                ForEach(parts, id: \.0) { stage, minutes in
                    RoundedRectangle(cornerRadius: 3).fill(Statement.stage(stage).opacity(stage == .awake ? 0.5 : 1))
                        .frame(width: max(0, (geo.size.width - 6) * minutes / total))
                }
            }
        }
        .frame(height: 12)
        .padding(.bottom, 8)
        .accessibilityHidden(true)
    }

    private func stages(_ night: Night) -> some View {
        let asleep = max(night.stages.asleep, 1)
        func share(_ minutes: Double) -> String { "\(Int((minutes / asleep * 100).rounded()))% of sleep" }
        return StatementCard {
            stageBar(night)
            StatementRow(label: "Deep", detail: share(night.stages.deep),
                         value: Statement.duration(minutes: night.stages.deep), dot: Statement.stage(.deep))
            StatementRule()
            StatementRow(label: "REM", detail: share(night.stages.rem),
                         value: Statement.duration(minutes: night.stages.rem), dot: Statement.stage(.rem))
            StatementRule()
            StatementRow(label: "Light", detail: share(night.stages.light),
                         value: Statement.duration(minutes: night.stages.light), dot: Statement.stage(.light))
            StatementRule(sum: true)
            StatementRow(label: "Asleep", value: Statement.duration(minutes: night.stages.asleep), strong: true)
            StatementRule()
            StatementRow(label: "Awake", value: Statement.duration(minutes: night.stages.awake))
            StatementRule()
            StatementRow(label: "In bed", value: Statement.duration(minutes: night.timeInBed))
        }
    }

    private func overnightItems(_ row: DailyMetric) -> [StatementTrio.Item] {
        var items: [StatementTrio.Item] = []
        if let resting = row.restingHr { items.append(.init(value: String(resting), unit: "bpm", label: "Resting")) }
        if let hrv = row.avgHrv { items.append(.init(value: String(Int(hrv.rounded())), unit: "ms", label: "HRV")) }
        if let resp = row.respRateBpm { items.append(.init(value: String(format: "%.1f", locale: .current, resp), unit: "/min", label: "Breathing")) }
        return items
    }
}

// MARK: - LOCAL PATCH 180: the night look's Sleep page
//
// Head (score, ‹ time asleep ›, bed → wake and the share of the need), one notice, the stage chart with the
// stage totals under it, the score card lifted, one card of facts, Tonight, and a list of rows that open
// every other card of the old page on a page of its own.

extension StatementSleepView {
    @ViewBuilder var nightLayout: some View {
        // LOCAL PATCH 209: the ⋯ opens the sleep settings (Sleep tracking: the night hours, the bedtime reminder,
        // the morning question), their one home; Settings keeps a row to the same page. On the Sleep tab the
        // header is the tab's bar, so the ⋯ sits on a line of its own above the head.
        StatementHeader(title: "Sleep", subtitle: subtitle) { sleepSettingsButton }
        // LOCAL PATCH 250: embedded, the ⋯ sits on the bar's title line (KernNightTopBar's accessory).
        // LOCAL PATCH 259: the parts the section bar jumps to carry marks (`kernPart`).
        // LOCAL PATCH 261: on the Sleep tab the bar shows one part at a time (`kernShownPart`), in the bar's order:
        // Night, Stages, Score, Tonight, Heart, Bedtimes, Recent, Body clock. Pushed from elsewhere, with no bar,
        // the page draws them all in that order.
        SleepUndoStrip(editor: editor)
        if let night {
            if shows("night") {
                nightHead.kernPart("night")
                    .task { onsetReviewDue = await KernOnsetReview.due(repo: repo) }   // LOCAL PATCH (Kern 1.1.3)
                KernStreakLine(kind: .sleep)   // LOCAL PATCH 264
                nightNotices(night, open: nightOpen.isOpen(night))
                // LOCAL PATCH (Kern 1.1.3): check when you fall asleep, once ten nights are in.
                if onsetReviewDue { KernOnsetReviewCard { onsetReviewDue = false } }
                nightTiles(night)   // LOCAL PATCH 191
                nightTools(night)
            }
            if shows("stages") {
                partTitle("Stages")
                if !night.intervals.isEmpty { nightChart(night).kernPart("stages") }
                stageTiles(night)   // LOCAL PATCH 185
            }
            if shows("score") {
                partTitle("Score")
                KernSleepScoreCard(result: score(night), awakeMinutes: KernSleepScore.sleptSpan(night).awakeMinutes,
                                   wakeUps: KernSleepScore.wakeUps(night))
                    .kernPart("score")
            }
            if shows("tonight") { tonightPart }
            if shows("heart") {
                partTitle("Heart overnight").kernPart("heart")
                if let settle, settle.start == night.session.effectiveStartTs, settle.end == night.session.endTs {
                    KernHeartSettleCard(night: settle, usual: settleUsual)
                }
                vitalsCard(night)   // LOCAL PATCH 193
            }
            if shows("bedtimes") {
                partTitle("Bedtimes").kernPart("bedtimes")
                KernBedtimeCard(result: score(night), onset: KernSleepScore.sleptSpan(night).onset,
                                earlier: sleepScore.earlier(than: night))
                let napCount = napBlocks(night).count
                if napCount > 0 {
                    partTitle(napCount == 1 ? "Nap" : "Naps", always: true)
                    naps(night)
                }
            }
            if shows("recent") {
                partTitle("Recent nights", trailing: recentAverage, always: true).kernPart("recent")
                recentNights
                stages(night)
            }
        } else if loaded {
            if shows("tonight") {
                tonightPart
            } else if !shows("clock") || shownPart == nil {
                StatementCard {
                    Text(noNightThatDay ? "No night ended on this day" : "No night recorded yet").font(.kern(.body))
                    Text("A night appears here after the strap has synced it.")
                        .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.top, 2)
                }
            }
        }
        if shows("clock") {
            partTitle("Body clock").kernPart("clock")
            KernBodyClockView().environment(\.statementEmbedded, true)
        }
    }

    /// LOCAL PATCH 261: whether the part is drawn: the one the section bar shows, or every part without a bar.
    private func shows(_ id: String) -> Bool { shownPart == nil || shownPart == id }

    /// LOCAL PATCH 261: tonight's need, or why there is none yet.
    @ViewBuilder private var tonightPart: some View {
        if let tonightNeed {
            KernTonightCard(need: tonightNeed).kernPart("tonight")
        } else if shownPart != nil {
            StatementCard {
                Text("Nothing planned for tonight yet").font(.kern(.body))
                Text("Tonight's sleep need is worked out once a night is scored.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.top, 2)
            }
        }
    }

    /// LOCAL PATCH 209: the sleep settings, one tap from the page.
    private var sleepSettingsButton: some View { KernSleepSettingsButton() }
}

/// LOCAL PATCH 261: the Sleep tab's title line acts on the day shown: on today, or a day with no night, it adds a
/// sleep (a nap, a night the strap missed); on an earlier day with a night, it edits that night. The Sleep page
/// carries the request out (`StatementSleepView.takeAction`).
@MainActor
final class KernSleepActions: ObservableObject {
    static let shared = KernSleepActions()
    enum Request { case add, edit }
    @Published var request: Request?
    /// LOCAL PATCH 262: the day (`HealthDate.key`) whose night the page has finished reading, and the day whose
    /// shown night can be edited. One funnel for the title's button and for the tab's slide, so the button
    /// cannot name a night the page is not showing.
    @Published private(set) var readyKey: String?
    @Published private(set) var editableKey: String?

    func shown(key: String, editable: Bool) {
        readyKey = key
        editableKey = editable ? key : nil
    }

    /// LOCAL PATCH 262: the tab slides the new day in once the page has its night, not before. Gives up after a
    /// second and a half.
    func waitReady(for key: String) async {
        for _ in 0..<50 where readyKey != key {
            try? await Task.sleep(nanoseconds: 30_000_000)
        }
    }
}

struct KernSleepTitleAction: View {
    @ObservedObject private var actions = KernSleepActions.shared
    @ObservedObject private var selection = HealthDate.shared

    var body: some View {
        let edit = !selection.isToday && actions.editableKey == selection.key
        Button { actions.request = edit ? .edit : .add } label: {
            Label(edit ? "Edit night" : "Add sleep", systemImage: edit ? "pencil" : "plus")
                .font(.kern(.footnote, .semibold)).padding(.horizontal, 14).frame(height: 34)
                .background(Color.white.opacity(0.08), in: Capsule())
                .foregroundStyle(Statement.text)
        }
        .buttonStyle(.kernPlain)
        .accessibilityLabel(edit ? "Edit this night" : "Add a sleep")
    }
}

/// LOCAL PATCH 250: the ⋯ to the sleep settings, shared by the page's own header and the Sleep tab's bar.
struct KernSleepSettingsButton: View {
    var body: some View {
        NavigationLink(value: KernSettingsRoute.sleepTracking) {
            Image(systemName: "ellipsis").font(.kern(.body, .semibold)).foregroundStyle(Statement.dim)
                .frame(width: 34, height: 34)
                .background(Circle().fill(Color.white.opacity(0.08)))
                .contentShape(Circle())   // LOCAL PATCH 266: Strain's ⋯ size, so Sleep's title sits where Strain's does
        }
        .buttonStyle(.kernPlain)
        .accessibilityLabel("Sleep settings")
    }
}

extension StatementSleepView {
    // MARK: Head

    /// LOCAL PATCH 185: the Soft look's head. The score in a ring with its band, then time asleep, bedtime and
    /// wake, and the share of the need.
    /// LOCAL PATCH 191: on the Sleep tab the arrows beside the ring are gone: they stepped through the nights
    /// apart from the date in the bar, which the swipe and the date control already move. The page opened from
    /// Me has neither, so it keeps them. The night's need, which had a cell of its own further down, is named
    /// in the line under the figures; a tap explains it.
    private var nightHead: some View {
        let open = night.map { nightOpen.isOpen($0) } ?? false
        let result = night.map { score($0) }
        return StatementCard {
            VStack(spacing: 14) {
                HStack(spacing: 0) {
                    if !embedded {
                        headArrow("chevron.left", enabled: offset < nightCount - 1, label: "Earlier night") { noNightThatDay = false; offset += 1 }
                    }
                    Spacer(minLength: 4)
                    KernDraw { drawn in
                        KernRing(fraction: result.map { Double($0.total) / 100 * Double(drawn) },
                                 colors: KernSoft.sleep.map { $0.opacity(open ? 0.5 : 1) }, glow: true) {
                            VStack(spacing: 0) {
                                Text(result.map { String($0.total) } ?? "–").font(.kern(size: 50, .semibold)).tracking(-1)
                                    .monospacedDigit().foregroundStyle(open ? Statement.body : Statement.text)
                                Text(result == nil ? "No night" : (open ? "So far" : result?.band ?? ""))
                                    .font(.kern(.footnote, .medium)).foregroundStyle(Statement.body)
                            }
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(result.map { "Sleep score \($0.total), \(open ? "so far" : $0.band)" } ?? "No night")
                    Spacer(minLength: 4)
                    if !embedded {
                        headArrow("chevron.right", enabled: offset > 0, label: "Later night") { noNightThatDay = false; offset -= 1 }
                    }
                }
                if let night {
                    let slept = sleptIntervals(night)
                    let from = night.onsetDate.addingTimeInterval(slept.first?.start ?? 0)
                    let to = slept.last.map { night.onsetDate.addingTimeInterval($0.end) }
                        ?? Date(timeIntervalSince1970: TimeInterval(night.session.endTs))
                    HStack(alignment: .top, spacing: 0) {
                        KernStat(label: "Asleep", value: Statement.duration(minutes: night.stages.asleep))
                        KernStat(label: "Fell asleep", value: Statement.clock(from))
                        KernStat(label: open ? "Until" : "Woke", value: Statement.clock(to))
                    }
                    Button { how = StatementHowBuilder.sleepNeed(shownNeed) } label: {
                        HStack(spacing: 4) {
                            Text("\(needMet(night)) % of your \(Statement.duration(minutes: needMinutes)) need")
                            Image(systemName: "info.circle").font(.system(size: 10, weight: .semibold))
                        }
                        .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        .frame(maxWidth: .infinity)
                        .kernReach()   // LOCAL PATCH 194: a line 17 pt high was the whole target
                    }
                    .buttonStyle(.kernPlain)
                    .accessibilityHint("How the need is calculated")
                } else {
                    Text(subtitle).font(.kern(.footnote)).foregroundStyle(Statement.dim).multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func headArrow(_ symbol: String, enabled: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold))
                .foregroundStyle(enabled ? Statement.text : Statement.faint.opacity(0.5))
                .frame(width: 36, height: 36)
                .background(Color.white.opacity(enabled ? 0.07 : 0.03), in: Circle())
        }
        .buttonStyle(.kernPlain)
        .disabled(!enabled)
        .opacity(nightCount > 0 ? 1 : 0)
        .accessibilityLabel(label)
    }

    // MARK: Notices

    @ViewBuilder private func nightNotices(_ night: Night, open: Bool) -> some View {
        if open {
            KernNoticeStrip(color: Statement.energy, text: "Not final yet. " + KernNightOpen.explanation(night))
        }
        Button { showRoughNight = true } label: {
            KernNoticeStrip(color: nightTags.isEmpty ? Statement.sleep : Statement.energy,
                            text: nightTags.isEmpty ? "What was going on this night?"
                                : KernNightTag.allCases.filter(nightTags.contains).map(\.title).joined(separator: " · "),
                            action: nightTags.isEmpty ? "Tag" : "Change")
        }
        .buttonStyle(.kernPlain)
        if let active = KernExperiments.active {
            KernPageLink("experiment-\(active.id)") { KernExperimentView(experimentId: active.id) } label: {
                KernNoticeStrip(color: Statement.energy, text: "Experiment: \(active.name)", action: "Open")
            }
            .buttonStyle(.kernPlain)
        }
    }

    // MARK: Chart

    private func nightChart(_ night: Night) -> some View {
        StatementCard {
            timeline(night)
            if let fired = alarmFired, !alarmInChart(fired, night) {
                Text("The strap alarm went off at \(Statement.clock(fired)).")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.top, 8)
            }
            if let picked, night.editTarget != nil {
                Button { pendingWake = PendingWake(date: picked, reason: "You marked this moment on the chart.") } label: {
                    KernNoticeStrip(color: Statement.accent, text: "Already awake at \(Statement.clock(picked))?", action: "Set wake")
                }
                .buttonStyle(.kernPlain)
                .padding(.top, 10)
            }
        }
    }

    /// LOCAL PATCH 185: a tile per stage in place of the legend under the chart: its time, its share of the
    /// sleep (awake: of the time in bed) and that share as a bar.
    /// LOCAL PATCH 191: on the shared tile.
    @ViewBuilder private func stageTiles(_ night: Night) -> some View {
        let asleep = max(night.stages.asleep, 1), inBed = max(night.timeInBed, 1)
        let rows: [[(SleepStage, Double)]] = [[(.deep, night.stages.deep), (.rem, night.stages.rem)],
                                              [(.light, night.stages.light), (.awake, night.stages.awake)]]
        ForEach(rows.indices, id: \.self) { index in
            KernTileRow {
                ForEach(rows[index], id: \.0) { stage, minutes in
                    let share = minutes / (stage == .awake ? inBed : asleep)
                    KernTile(label: Statement.stageName(stage), dot: Statement.stage(stage),
                             trailing: "\(Int((share * 100).rounded())) %" + (stage == .awake ? " in bed" : ""),
                             value: Statement.duration(minutes: minutes), size: 22) {
                        KernBar(fraction: share, color: Statement.stage(stage)).padding(.top, 6).padding(.bottom, 1)
                    }
                }
            }
        }
    }

    // MARK: Tiles

    /// LOCAL PATCH 191: time in bed and regularity as two tiles, in place of the card of four facts. The need
    /// moved into the head, "Heart settled" into the list; the time awake is the Awake tile's.
    private func nightTiles(_ night: Night) -> some View {
        KernTileRow {
            KernTile(label: "In bed", icon: "bed.double", tint: Statement.sleep,
                     value: Statement.duration(minutes: night.timeInBed), note: "\(asleepShare(night)) % of it asleep", size: 22)
            // LOCAL PATCH 255: the body clock is a part of this page further down, so the tile no longer opens it.
            KernTile(label: "Regularity", icon: "repeat", tint: Statement.sleep,
                     value: bodyClock?.regularity.map { "\(Int($0.rounded()))" } ?? "–",
                     unit: bodyClock?.regularity == nil ? "" : "of 100",
                     note: bodyClock.map { "Last \($0.nights.count) nights" } ?? "Needs a week", size: 22)
        }
    }

    // MARK: More

    // LOCAL PATCH 255: the night's parts are on the page under titles of their own (Heart overnight, Bedtimes,
    // Naps, Recent nights, Body clock), where each was a one-card page behind a row. What is left in the list
    // is a tool: editing the night and testing a habit.
    /// The night's corrections on a page of their own. LOCAL PATCH 261: also opened by the title line's Edit night.
    private func editPage(_ night: Night) -> some View {
        KernSubPage(title: "Edit this night", subtitle: roughHeadline(night)) { corrections(night) }
            .onAppear { inEditPage = true }
            .onDisappear { inEditPage = false }
            .modifier(wakeDialog(shown: inEditPage))
    }

    /// LOCAL PATCH 261: the title line's button, carried out here where the night and its editor are.
    func takeAction(_ request: KernSleepActions.Request?) {
        guard embedded, let request else { return }
        actions.request = nil
        switch request {
        case .add:
            editor.startAdding(dayStart: Calendar.current.startOfDay(for: selection.shown), hasMainSleep: night != nil)
        case .edit:
            if let night, night.editTarget != nil {
                KernPagePresenter.shared.page = KernShownSheet(view: AnyView(editPage(night)))
            }
        }
    }

    /// LOCAL PATCH 261: what is left of the list under the night: editing it and testing a habit.
    @ViewBuilder private func nightTools(_ night: Night) -> some View {
        KernMoreList {
            if night.editTarget != nil {
                NavigationLink {
                    editPage(night)
                } label: {
                    KernMoreRow(icon: "pencil", color: Statement.sleep, title: "Edit this night",
                                detail: night.session.userEdited ? "Corrected by hand" : "Bed and wake times")
                }
            }
            if KernExperiments.active == nil {
                KernPageLink("experiment-setup") { KernExperimentSetupView() } label: {
                    KernMoreRow(icon: "flask.fill", color: Statement.energy, title: "Test a habit", detail: "Planned on and off nights")
                }
            }
        }
        .buttonStyle(.kernPlain)
    }

    /// LOCAL PATCH 255: a part's title, the same as Home's and Health's.
    /// LOCAL PATCH 261: left out when the part is shown alone (the bar's lit button names it), unless `always`.
    @ViewBuilder private func partTitle(_ text: String, trailing: String? = nil, always: Bool = false) -> some View {
        if shownPart == nil || always {
        HStack(alignment: .firstTextBaseline) {
            Text(text).font(.kern(size: 19, .semibold)).tracking(-0.3).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let trailing { Text(trailing).font(.kern(.subheadline)).foregroundStyle(Statement.dim) }
        }
        .padding(.horizontal, 4).padding(.top, 8)
        }
    }

    private func napBlocks(_ night: Night) -> [CachedSleepSession] {
        let main = night.mainGroupStarts
        return (presentation?.groups.indices.contains(offset) == true ? presentation?.groups[offset] ?? [] : [])
            .filter { !main.contains($0.startTs) }
    }

    private var recentAverage: String? {
        let nights = repo.days.filter { $0.day <= Repository.localDayKey(selection.shown) }.suffix(14).compactMap(\.totalSleepMin)
        guard !nights.isEmpty else { return nil }
        return "avg " + Statement.duration(minutes: nights.reduce(0, +) / Double(nights.count))
    }
}

/// LOCAL PATCH 181: the wake-time question, so the page and its "Edit this night" sub-page can each ask it.
private struct WakeDialog: ViewModifier {
    let pending: StatementSleepView.PendingWake?
    let clear: () -> Void
    let apply: (Date) -> Void

    func body(content: Content) -> some View {
        content.alert(pending.map { "Set the wake time to \(Statement.clock($0.date))?" } ?? "",
                                   isPresented: Binding(get: { pending != nil }, set: { if !$0 { clear() } }), presenting: pending) { p in
            Button("Set wake to \(Statement.clock(p.date))") { apply(p.date) }
            Button("Cancel", role: .cancel) {}
        } message: { p in
            Text("\(p.reason) The night is cut there and its stages and scores are worked out again. You can change it again afterwards.")
        }
    }
}
