import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandCore
import WhoopStore

// LOCAL PATCH: Today in the Health look.

/// The topic's colour washing down from the top into the page ground.
struct HealthGround: View {
    let color: Color
    var body: some View {
        // LOCAL PATCH 51: the moving lights of the Summary, all in the topic's own colour.
        KernGround(colors: [color], strength: 0.8)
    }
}

/// The wearer's usual active day: the mean of the last 30 finished days that have a figure.
enum HealthUsual {
    @MainActor
    static func active(repo: Repository) async -> (value: Double?, days: Int) {
        let today = Repository.localDayKey(Date())
        let series = await repo.exploreSeries(key: "active_kcal", source: MetricResolver.appleHealthSource, days: 31)
        let finished = series.filter { $0.day < today && $0.value > 0 }.suffix(30)
        guard !finished.isEmpty else { return (nil, 0) }
        return (finished.map(\.value).reduce(0, +) / Double(finished.count), finished.count)
    }
}

/// One topic's page: a large figure, a headline in plain words, then the topic's own cards.
/// The whole of a topic's own tab. (Today held copies of these until patch 187.)
struct HealthTopicPage: View {
    let topic: HealthTopic
    let day: StatementDay
    let usualActive: Double?
    let usualDays: Int
    private var measuredVitals: Int { day.vitals.filter { $0.value != nil }.count }

    var body: some View {
        Group {
            if day.loaded {
                loadedBody.environment(\.statementSeedDay, day).transition(.opacity)
            } else {
                HealthSkeleton().transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.25), value: day.loaded)
        .onAppear { KernHangWatch.page = "Home" }   // LOCAL PATCH 236
    }

    /// LOCAL PATCH 181: each page draws its own head in the night look; only Vitals keeps a figure above its
    /// page here.
    @ViewBuilder private var loadedBody: some View {
        switch topic {
        case .sleep:
            StatementSleepView().environment(\.statementEmbedded, true)
        case .energy:
            StatementEnergyView().environment(\.statementEmbedded, true)
        case .heart:
            StatementHeartView().environment(\.statementEmbedded, true)   // LOCAL PATCH 190: draws its own head
        case .vitals:
            VStack(alignment: .leading, spacing: 16) {
                HealthVitalsHero(measured: measuredVitals, total: max(day.vitals.count, measuredVitals))
                KernNightLede(text: HealthHeadline.vitals(day).lede)
                StatementVitalsView().environment(\.statementEmbedded, true)
            }
        case .charge:
            HealthChargeCards(day: day)
        case .health:
            KernHealthSections(day: day)   // LOCAL PATCH 254
        }
    }
}

/// Live heart rate as a state of the app, not of one page: it stays on across tabs and with the app in
/// the background, until the Heart page's ring (`KernHeartHead`) is tapped again or 30 minutes have passed.
///
/// While it is on the app holds the strap's realtime stream (`AppModel.startRealtimeHR`, the hold the
/// Live screen takes) and the original app's live heart-rate banner is switched on, which puts the
/// reading on the Lock Screen and in the Dynamic Island (`LiveActivityController` follows that switch
/// and starts, feeds and ends the banner). Off switches both off again. The time limit is there
/// because the realtime stream costs the strap battery and a forgotten one would run all day.
@MainActor
final class LiveHeartMode: ObservableObject {
    static let shared = LiveHeartMode()
    static let limitSeconds: UInt64 = 30 * 60   // LOCAL PATCH 267: was two hours; the stream costs both batteries

    @Published private(set) var on = false
    /// LOCAL PATCH (Kern 1.1.3): when the 30-minute limit ends it, for the top bar's indicator.
    @Published private(set) var endsAt: Date?
    private var limit: Task<Void, Never>?

    /// At launch the mode is off, so the banner's switch is too: the heart is what turns it on.
    static func resetAtLaunch() {
        UserDefaults.standard.set(false, forKey: UnitPrefs.liveActivityKey)
    }

    func toggle(model: AppModel) {
        if on { stop(model: model) } else { start(model: model) }
    }

    private func start(model: AppModel) {
        on = true
        endsAt = Date().addingTimeInterval(TimeInterval(Self.limitSeconds))
        model.startRealtimeHR()
        UserDefaults.standard.set(true, forKey: UnitPrefs.liveActivityKey)
        limit = Task { [weak self, weak model] in
            try? await Task.sleep(nanoseconds: Self.limitSeconds * 1_000_000_000)
            guard !Task.isCancelled, let self, let model else { return }
            self.stop(model: model)
        }
    }

    func stop(model: AppModel) {
        guard on else { return }
        on = false
        endsAt = nil
        limit?.cancel()
        limit = nil
        model.stopRealtimeHR()
        UserDefaults.standard.set(false, forKey: UnitPrefs.liveActivityKey)
    }
}

/// LOCAL PATCH: the day every Health tab is showing. One choice for all of them, so a day picked on
/// Today is the day Energy and Sleep open on. Back to today after ten minutes away from the app, so it
/// never opens the next morning on a day chosen the night before.
@MainActor
final class HealthDate: ObservableObject {
    static let shared = HealthDate()

    /// The start of an earlier day, or nil for today.
    @Published private(set) var day: Date?
    private var leftAt: Date?
    /// LOCAL PATCH 181: today's date and the 04:00 day it belongs to, moved on at midnight and at the 04:00 roll,
    /// so pages on today load the new day by themselves (Charge and the night follow the 04:00 day).
    @Published private var today = HealthDate.todayKey()
    private var rollTimer: Timer?

    private static func todayKey(_ now: Date = Date()) -> String {
        "\(Repository.localDayKey(now))/\(Repository.logicalDayKey(now))"
    }

    /// Rolls `today` and sets a timer for the next 04:00 roll (midnight has its own notification).
    private func roll() {
        let key = Self.todayKey()
        if key != today { today = key }
        rollTimer?.invalidate()
        let calendar = Calendar.current
        var parts = DateComponents()
        parts.hour = Repository.logicalDayRolloverHour
        guard let next = calendar.nextDate(after: Date(), matching: parts, matchingPolicy: .nextTime) else { return }
        let timer = Timer(fire: next.addingTimeInterval(1), interval: 0, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.roll() }
        }
        RunLoop.main.add(timer, forMode: .common)
        rollTimer = timer
    }

    private init() {
        #if DEBUG
        // LOCAL PATCH 179: simulator shots open a chosen day (`-kernDebugDay 2026-12-04`). Debug builds only.
        if let text = UserDefaults.standard.string(forKey: "kernDebugDay") {
            let parser = DateFormatter()
            parser.calendar = Calendar(identifier: .gregorian)
            parser.locale = Locale(identifier: "en_US_POSIX")
            parser.dateFormat = "yyyy-MM-dd"
            if let date = parser.date(from: text) { day = Calendar.current.startOfDay(for: date) }
        }
        #endif
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.leftAt = Date() }
        }
        center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.roll()
                guard let leftAt = self.leftAt, Date().timeIntervalSince(leftAt) > 600 else { return }
                self.day = nil
            }
        }
        center.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.roll() }
        }
        roll()
    }

    /// LOCAL PATCH 186: the side Today's page for a newly shown day (or topic) comes in from. A later day comes in
    /// from the trailing edge unless the caller says otherwise (a swipe follows the finger).
    var entersFromTrailing = true

    var isToday: Bool { day == nil }
    var shown: Date { day ?? Date() }
    /// Changes whenever the shown day does; views reload on it.
    var key: String { day.map { Repository.localDayKey($0) } ?? "today-\(today)" }

    func set(_ date: Date, entersFromTrailing: Bool? = nil) {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: date)
        let next: Date? = start >= calendar.startOfDay(for: Date()) ? nil : start
        if next != day {
            self.entersFromTrailing = entersFromTrailing ?? (start > calendar.startOfDay(for: shown))
            day = next
        }
    }

    func step(_ days: Int, entersFromTrailing: Bool? = nil) {
        let calendar = Calendar.current
        if let next = calendar.date(byAdding: .day, value: days, to: calendar.startOfDay(for: shown)) {
            set(next, entersFromTrailing: entersFromTrailing)
        }
    }
}

/// The date as a button that opens a calendar, a way back to today, and a step either side.
struct HealthDateBar: View {
    @ObservedObject private var selection = HealthDate.shared
    @State private var picking = false

    var body: some View {
        HStack(spacing: 0) {
            Button { picking = true } label: {
                HStack(spacing: 5) {
                    Text(Statement.longDay(selection.shown)).font(.kern(.subheadline, .semibold))
                        .lineLimit(1).minimumScaleFactor(0.75)
                    Image(systemName: "chevron.down").font(.kern(.caption2, .bold))
                }
                .foregroundStyle(selection.isToday ? Statement.dim : Statement.text)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.kernPlain)
            .accessibilityLabel(Statement.longDay(selection.shown))
            .accessibilityHint("Choose another day")
            if !selection.isToday {
                Button { selection.set(Date()) } label: {
                    Text("Today").font(.kern(.footnote, .semibold)).foregroundStyle(Statement.accent)
                        .padding(.horizontal, 12).frame(height: 30)
                        .kernGlass(cornerRadius: 15, interactive: true)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.kernPlain)
                .padding(.leading, 8)
            }
            Spacer(minLength: 4)
            step("chevron.left", "Earlier day", enabled: true) { selection.step(-1) }
            step("chevron.right", "Later day", enabled: !selection.isToday) { selection.step(1) }
        }
        .sheet(isPresented: $picking) { HealthDatePicker(initial: selection.shown) }
    }

    private func step(_ symbol: String, _ label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.kern(.body, .semibold))
                .foregroundStyle(enabled ? Statement.text : Statement.rule)
                .frame(width: 40, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.kernPlain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}

/// The calendar: tap a day and it closes on that day.
struct HealthDatePicker: View {
    @ObservedObject private var selection = HealthDate.shared
    @Environment(\.dismiss) private var dismiss
    @State private var picked: Date

    init(initial: Date) { _picked = State(initialValue: initial) }

    var body: some View {
        NavigationStack {
            ScrollView {
                DatePicker("Day", selection: $picked, in: ...Date(), displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .padding(.horizontal, 12)
            }
            .onChange(of: picked) { _, value in
                selection.set(value)
                dismiss()
            }
            .navigationTitle("Choose a Day")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Today") { selection.set(Date()); dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// The strap's charge, beside the date. The last level the strap reported, which stays up while the
/// strap is out of reach. A view of its own so the strap's
/// updates redraw this and not the page.
struct HealthStrapBattery: View {
    // LOCAL PATCH (Kern 1.1.5): redraws when what it shows changes, not with every heartbeat (KernWatch).
    @StateObject private var liveWatch = KernWatched.live { [$0.charging, $0.kernBatteryLevel] }
    private var live: LiveState { liveWatch.object }

    private var percent: Int? {
        return live.kernBatteryLevel.map { Int($0.rounded()) }
    }

    /// LOCAL PATCH 183: the battery with its figure inside, in the Battery page's colours, on a
    /// pill that opens the Battery page. Shown with a dash before the strap has reported a level.
    var body: some View {
        let charging = live.charging == true
        let tint: Color = charging ? Statement.good : percent.map { $0 < 15 ? Statement.heart : $0 < 35 ? Statement.energy : Statement.good } ?? Statement.dim
        NavigationLink(value: KernSettingsRoute.battery) {
            KernBatteryGlyph(percent: percent, tint: tint, charging: charging)
                .padding(.horizontal, 4)
                .frame(height: 32)   // LOCAL PATCH 246: no grey pill behind it
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.kernPlain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(percent.map { "Strap battery \($0) percent" + (charging ? ", charging" : "") } ?? "Strap battery")
        .accessibilityHint("Opens the Battery page")
        .accessibilityAddTraits(.isButton)
    }
}

/// LOCAL PATCH 183: a battery filled to its level with the figure inside, as the phone's own battery shows it;
/// a bolt beside it while charging.
struct KernBatteryGlyph: View {
    let percent: Int?
    let tint: Color
    var charging = false

    var body: some View {
        let level = Double(percent ?? 0) / 100
        HStack(spacing: 1.5) {
            ZStack {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.white.opacity(0.14))
                // LOCAL PATCH 186: the fill is the level's colour at about half its brightness, so the white
                // figure reads on it without an edge.
                GeometryReader { proxy in
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(tint)
                        .overlay(Color.black.opacity(0.48))
                        .frame(width: proxy.size.width * min(1, max(0, level)))
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
                Text(percent.map(String.init) ?? "–").font(.kern(size: 12.5, .bold)).monospacedDigit()
                    .foregroundStyle(Color.white)
            }
            .frame(width: 36, height: 18)
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            RoundedRectangle(cornerRadius: 1, style: .continuous)
                .fill(Color.white.opacity(0.3))
                .frame(width: 2, height: 6)
            if charging {
                Image(systemName: "bolt.fill").font(.kern(size: 11, .bold)).foregroundStyle(Statement.good)
                    .padding(.leading, 2)
            }
        }
    }
}

/// LOCAL PATCH 277: a manual sync button beside the battery in the tab head. The tap routes through
/// the SAME gated `BLEManager.syncNow` the Health screen's "Sync now" button uses (it no-ops when no
/// strap is connected or a sync is already running) plus a 2-second local debounce, because the
/// offload session flips `backfilling` a moment AFTER the tap and a fast double-tap would otherwise
/// slip a second kick through that window.
///
/// The spin is DERIVED, never stored: a sync already running when the view appears never "changes",
/// so a change callback never armed the spinner, and a tap whose `syncNow` no-ops (link not ready,
/// an ECG capture holding the sync, a policy skip) left a stored `true` spinning forever. So: spin
/// while `backfilling` OR while a tap's pending window (3 s) is open; the window closes the moment
/// a session actually starts, and expires on its own if none did: the icon never claims work that
/// is not happening.
struct KernSyncButton: View {
    // LOCAL PATCH (Kern 1.1.5): redraws when what it shows changes, not with every heartbeat (KernWatch).
    @StateObject private var liveWatch = KernWatched.live { [$0.connected, $0.bonded, $0.historyReady, $0.backfilling] }
    private var live: LiveState { liveWatch.object }
    // LOCAL PATCH (Kern 1.1.5): read, not watched. It publishes with every heartbeat and nothing here shows that (KernWatch).
    private var model: AppModel { KernWatched.model }

    @State private var rotation: Double = 0
    @State private var pendingUntil: Date?
    @State private var lastTap = Date.distantPast

    private var canSync: Bool { live.connected && live.bonded && live.historyReady && !live.backfilling }

    private var isSpinning: Bool {
        live.backfilling || (pendingUntil.map { Date() < $0 } ?? false)
    }

    var body: some View {
        Button(action: tap) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.kern(.body))
                .foregroundStyle(isSpinning ? Statement.accent : canSync ? Statement.text : Statement.dim)
                .rotationEffect(.degrees(rotation))
                .frame(width: 36, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.kernPlain)
        .disabled(!canSync)
        .onChange(of: live.backfilling) { _, now in
            if now { pendingUntil = nil }   // the real session took over from the pending window
        }
        .task(id: isSpinning) {
            guard isSpinning else { return }
            // One GPU-interpolated turn per second: smooth, and one CPU wake per turn, not sixty.
            // `.task(id:)` cancels this loop the moment isSpinning drops: the glyph simply stops.
            while isSpinning && !Task.isCancelled {
                withAnimation(.linear(duration: 0.9)) { rotation += 360 }
                try? await Task.sleep(nanoseconds: 900_000_000)
            }
        }
        .accessibilityLabel("Sync now")
        .accessibilityHint(live.backfilling ? "A sync is already in progress."
                            : canSync ? "Pulls your strap's stored history immediately, without waiting for the next automatic sync."
                            : "Connect your strap first.")
    }

    private func tap() {
        let now = Date()
        guard now.timeIntervalSince(lastTap) >= 2 else { return }   // spam: at most one kick per 2 s
        lastTap = now
        let window = now.addingTimeInterval(3)
        pendingUntil = window   // spin at once so the tap reads as received…
        model.ble.syncNow()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            // …but only for as long as a session might still be starting. A no-op tap must not
            // leave the icon spinning: if no session began, the window closes and the glyph rests.
            // LOCAL PATCH 280: close only THIS tap's window. A later tap's window is its own.
            if !live.backfilling, pendingUntil == window { pendingUntil = nil }
        }
    }
}

/// LOCAL PATCH 153: opens Settings, set by the tab shell for the gear in the top bar.
private struct KernOpenSettingsKey: EnvironmentKey {
    nonisolated(unsafe) static let defaultValue: (() -> Void)? = nil
}

extension EnvironmentValues {
    var kernOpenSettings: (() -> Void)? {
        get { self[KernOpenSettingsKey.self] }
        set { self[KernOpenSettingsKey.self] = newValue }
    }
}

/// A topic as a tab of its own: the same page Today shows for it, without the chips.
struct HealthTopicScreen: View {
    let topic: HealthTopic

    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    @Environment(\.sleepPresentationStore) private var sceneSleepStore

    @State private var day = StatementDay()
    @State private var usualActive: Double?
    @State private var usualDays = 0
    @ObservedObject private var selection = HealthDate.shared
    /// LOCAL PATCH 181: what the page last loaded, so coming back to the tab does not read the whole day again.
    @State private var loadedFor: String?
    @State private var loadedAt = Date.distantPast
    /// LOCAL PATCH 189: a sideways swipe changes the day here as on Today, and the page slides the same way.
    /// The page keeps its identity (no `.id`): a new one would take a page pushed from it off the screen.
    @StateObject private var slide = KernDaySlide()
    /// LOCAL PATCH 259: the part last jumped to, drawn as chosen in the section bar.
    @State private var shownPart: String?

    /// LOCAL PATCH 261: the way the last change of part went, for the slide.
    @State private var partForward = true

    private var barParts: [KernPagePart] { barPage.map(KernParts.of) ?? [] }

    /// The part shown, changed with a slide the way the parts run.
    private var partBinding: Binding<String?> {
        Binding(get: { shownPart }, set: { new in
            guard new != shownPart else { return }
            let ids = barParts.map(\.id)
            partForward = (new.flatMap { ids.firstIndex(of: $0) } ?? 0) >= (shownPart.flatMap { ids.firstIndex(of: $0) } ?? 0)
            withAnimation(.smooth(duration: 0.3)) { shownPart = new }
        })
    }

    /// A sideways swipe: the next part or the one before, none past either end.
    private func stepPart(_ step: Int) {
        let ids = barParts.map(\.id)
        guard let at = ids.firstIndex(of: shownPart ?? ids.first ?? ""), ids.indices.contains(at + step) else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        partBinding.wrappedValue = ids[at + step]
    }

    @ViewBuilder private var titleActionsView: some View {
        switch topic {
        case .sleep: HStack(spacing: 8) { KernSleepTitleAction(); KernSleepSettingsButton() }
        case .health: KernHealthLogButton()
        default: EmptyView()
        }
    }

    private var titleActions: AnyView? {
        topic == .sleep || topic == .health ? AnyView(titleActionsView) : nil
    }

    /// LOCAL PATCH 259: the main page this topic is, for its section bar and its jumps.
    private var barPage: KernBarPage? {
        switch topic {
        case .health: return .health
        case .sleep: return .sleep
        default: return nil
        }
    }

    var body: some View {
        // LOCAL PATCH 254, 259: the page opens at the part a link asked for (`KernPartAnchor`); the section bar
        // under the top bar stays pinned while the page scrolls.
        ScrollViewReader { proxy in
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16, pinnedViews: [.sectionHeaders]) {
                // LOCAL PATCH 250: Sleep's ⋯ on the title's line.
                // LOCAL PATCH 261: the title's line keeps only what it can do: Sleep adds or edits a night, Health logs.
                KernNightTopBar(title: topic.title, accessory: titleActions)   // LOCAL PATCH 179; 246: no Me
                    // LOCAL PATCH 266: the empty first row this page had pushed its top bar 16 points below Home's
                    // and Strain's.
                    .id("top")
                Section {
                    if barPage != nil {
                        // LOCAL PATCH 261: one part at a time; a sideways swipe moves to the next part, not the day.
                        HealthTopicPage(topic: topic, day: day, usualActive: usualActive, usualDays: usualDays)
                            .environment(\.kernShownPart, shownPart ?? barParts.first?.id)
                            .id(shownPart)
                            .transition(.asymmetric(insertion: .move(edge: partForward ? .trailing : .leading),
                                                    removal: .move(edge: partForward ? .leading : .trailing))
                                .combined(with: .opacity))
                            .kernDaySlide(slide)
                            .padding(.horizontal, 16)
                            .kernPartContent()
                    } else {
                        HealthTopicPage(topic: topic, day: day, usualActive: usualActive, usualDays: usualDays)
                            .kernDaySlide(slide)
                            .padding(.horizontal, 16)
                    }
                } header: {
                    if let barPage { KernSectionBar(page: barPage, shown: partBinding) }
                }
            }
            .padding(.top, 4)
            .padding(.bottom, 96)   // clears the floating tab bar at the end of the page
        }
        .modifier(KernPartPager(page: barPage, proxy: proxy, shown: partBinding))
        // LOCAL PATCH 263: the whole page takes the swipe, not only its cards.
        .kernPageSwipe { step in
            if barPage != nil { stepPart(step) } else { Task { await slide.swipe(step) } }
        }
        }
        .kernPagePresenter()   // LOCAL PATCH 261
        .kernScrollsToTop()   // LOCAL PATCH 195: a second tap on the open tab, with Kern's own bar
        .forgeDemoScrollAnchor()   // Debug only: `--demo-anchor 1` opens the page at its end, for screenshots
        .background(HealthGround(color: topic.color).ignoresSafeArea())
        .foregroundStyle(Statement.text)
        .refreshable { await repo.refresh(); await load() }
        .task(id: "\(repo.refreshSeq)|\(selection.key)") {
            let key = "\(repo.refreshSeq)|\(selection.key)"
            // Same data and less than a minute old (a tab switch): keep what is on screen. A minute on, the
            // live figures (energy so far, latest heart rate) are worth reading again.
            if loadedFor == key, day.loaded, Date().timeIntervalSince(loadedAt) < 60 {
                if slide.gone { await slide.arrive() }   // swiped away and straight back
                return
            }
            await load()
            guard !Task.isCancelled else { return }
            loadedFor = key
            loadedAt = Date()
        }
        #if DEBUG
        .task { await KernDaySwipe.debugRun(slide) }   // for screenshots
        #endif
    }

    private func load() async {
        // LOCAL PATCH 181: no skeleton between days on a topic's tab. Swapping it in took the page, and any page
        // pushed from it (Sleep › Vitals overnight › Vitals), off the screen when the date was changed there.
        // The pages under it read the chosen day themselves; this day only feeds their seed and the Heart figure.
        // LOCAL PATCH 189: on a change of day the page slides out at once and comes back in when its day has
        // been read; the pages under it have read theirs by then or follow within the slide. A load overtaken
        // by another swipe stops, and the last one brings the page back.
        if day.loaded, day.dayStart != Calendar.current.startOfDay(for: selection.shown) {
            await slide.leave()
            guard !Task.isCancelled else { return }
        }
        // LOCAL PATCH 181: a load overtaken by a newer one (another day picked meanwhile) is dropped.
        let loadedDay = await StatementDay.load(repo: repo, profile: profile,
                                                sleepStore: sceneSleepStore ?? repo.sleepPresentation, previous: day,
                                                date: selection.day)
        guard !Task.isCancelled else { return }
        if slide.gone {
            // LOCAL PATCH 262: Sleep reads its night itself; the day comes in once that is there too.
            if topic == .sleep { await KernSleepActions.shared.waitReady(for: selection.key) }
            guard !Task.isCancelled else { return }
            await slide.arrive { day = loadedDay }
        } else {
            day = loadedDay
        }
        let usual = await HealthUsual.active(repo: repo)
        usualActive = usual.value
        usualDays = usual.days
        if day.isToday {
            KernWidgetPublish.publish(day, usualActive: usual.days >= 7 ? usual.value : nil)
            KernSync.shared.syncIfDue(day: day, repo: repo, profile: profile)
        }
    }
}

// LOCAL PATCH 267: the pushed Charge page (patch 187) is gone; Charge is Health › Charge since patch 254.

/// Today: the week, and under it the day's Summary.
///
/// LOCAL PATCH 187: Today no longer holds copies of the Sleep, Energy and Heart pages. A tap on one of those
/// cards opens that topic's own tab, on the day Today shows (`HealthDate` is shared). Charge has no tab, so it
/// opens as a page pushed on Today's stack.
struct HealthTodayView: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    @Environment(\.sleepPresentationStore) private var sceneSleepStore

    /// Opens a topic: its tab, or for Charge the pushed page. Set by the tab shell.
    let onOpen: (HealthTopic) -> Void
    /// LOCAL PATCH 242: the Add sheet (the tab bar's + until now) and the workout start, from the Training card.
    var onAdd: () -> Void = {}
    var onStartWorkout: () -> Void = {}

    @State private var day = StatementDay()
    /// Counts the changes of day, so each day's page is a view of its own (its rings draw in, its night and
    /// workouts are read for that day).
    @State private var pageSeq = 0
    @State private var showBackupOffer = false   // LOCAL PATCH 230
    /// LOCAL PATCH 189: the slide between days, shared with the topics' tabs.
    @StateObject private var slide = KernDaySlide()
    /// LOCAL PATCH 187: days already read, so going back to one shows it at once. Each is read again behind
    /// what is shown, and the lot is dropped when the data changed.
    @State private var cache: [Date: StatementDay] = [:]
    @State private var cacheSeq = -1
    @ObservedObject private var selection = HealthDate.shared
    @AppStorage(KernSkyWeather.enabledKey) private var skyOn = true   // LOCAL PATCH 197
    @AppStorage(KernHomeLayout.weatherLineKey) private var weatherLineOn = true   // LOCAL PATCH (Kern 1.1.2)
    @AppStorage(KernHomeLayout.weekStripKey) private var weekStripOn = true   // LOCAL PATCH (Kern 1.1.2)
    /// LOCAL PATCH 242: what Home last loaded and when, as the topic tabs keep it (patch 181): coming back to Home
    /// from a tab or a pushed page within a minute shows what is there instead of reading the day again.
    @State private var loadedFor: String?
    @State private var loadedAt = Date.distantPast

    /// The Charge shown on the page, for the week strip's ring of that day. Nil while another day loads, so
    /// the strip does not put the old day's Charge on the new day.
    private var shownCharge: Double? {
        day.loaded && !slide.gone && day.dayStart == Calendar.current.startOfDay(for: selection.shown) ? day.charge : nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                KernNightTopBar(title: "Home")   // LOCAL PATCH 197: Today renamed Home; 246: no Me
                if skyOn && weatherLineOn && selection.isToday { KernSkyLine().padding(.horizontal, 16).padding(.top, -10) }   // LOCAL PATCH 197
                VStack(alignment: .leading, spacing: 12) {
                    // LOCAL PATCH 186: the week stays put while the day's page under it changes.
                    // LOCAL PATCH 229: on the same pane as the card under it, so grey cloud or a bright sky cannot swallow
                    // the faint day letters.
                    if weekStripOn {   // LOCAL PATCH (Kern 1.1.2): can be hidden
                        KernWeekStrip(shownCharge: shownCharge)
                            .padding(.horizontal, 4).padding(.vertical, 2)
                            .kernPane()
                    }
                    // LOCAL PATCH 187: the slide is driven by hand (`KernDaySlide`).
                    KernNightSummary(day: day, open: { if KernSwipe.tapAllowed { onOpen($0) } },
                                     onAdd: onAdd, onStartWorkout: onStartWorkout)   // LOCAL PATCH 242
                        .id(pageSeq)
                        .kernDaySlide(slide)
                }
                .padding(.horizontal, 16)
                .contentShape(Rectangle())
                // A UIKit recogniser that only begins on a sideways drag: a SwiftUI DragGesture here stopped the
                // page scrolling.
                .kernPageSwipe { step in Task { await slide.swipe(step) } }   // LOCAL PATCH 186, 188: the day, as in a calendar
            }
            .padding(.top, 4)
            .padding(.bottom, 96)   // clears the floating tab bar at the end of the page
        }
        .kernScrollsToTop()   // LOCAL PATCH 195: a second tap on the open tab, with Kern's own bar
        .kernAutoScroll()
        // LOCAL PATCH 197: the weather where you are, as Apple Weather draws it; the cards turn frosted over it.
        .background { if skyOn { KernSkyView().ignoresSafeArea() } else { KernGround(drifts: true).ignoresSafeArea() } }
        .environment(\.kernOverSky, skyOn)
        .foregroundStyle(Statement.text)
        .refreshable { await repo.refresh(); await load() }
        .task(id: "\(repo.refreshSeq)|\(selection.key)") {
            // LOCAL PATCH 242: same data, same day and under a minute old: keep the page.
            let key = "\(repo.refreshSeq)|\(selection.key)"
            if loadedFor == key, day.loaded, Date().timeIntervalSince(loadedAt) < 60 {
                if slide.gone { await slide.arrive() }
                return
            }
            await load()
            guard !Task.isCancelled else { return }
            loadedFor = key
            loadedAt = Date()
        }
        .task {
            KernOwnerDefaults.seedOnce()   // LOCAL PATCH 228 (was KernRepairs, a one-off data fix)
            // LOCAL PATCH 230: once, on a phone set up before Kern's setup kept backups off the phone and locked.
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if KernBackupOffer.due { showBackupOffer = true }
        }
        .sheet(isPresented: $showBackupOffer) {
            KernBackupOfferSheet(onClose: { showBackupOffer = false })
                .interactiveDismissDisabled(false)
        }
        #if DEBUG
        .task {   // for screenshots: `-kernOpenCharge YES`, and `-kernDebugSwipe N` (`KernDaySwipe.debugRun`)
            if UserDefaults.standard.bool(forKey: "kernOpenCharge") { onOpen(.charge) }
            await KernDaySwipe.debugRun(slide)
        }
        #endif
    }

    /// Puts `next` on the page, out of sight, and slides it in from the other side.
    private func arrive(_ next: StatementDay) async {
        await slide.arrive {
            day = next
            pageSeq += 1
        }
    }

    private func read(_ date: Date?, previous: StatementDay? = nil) async -> StatementDay {
        await StatementDay.load(repo: repo, profile: profile, sleepStore: sceneSleepStore ?? repo.sleepPresentation,
                                previous: previous, date: date)
    }

    private func load() async {
        // LOCAL PATCH 187: no skeleton between days. The page on screen slides out the moment another day is
        // asked for, and the new day slides in whole once it has been read; a day read before comes straight
        // in. A load overtaken by a newer one (another swipe meanwhile) stops and leaves the page to that one:
        // the last load always runs to its end, and it brings the page back whatever state it finds.
        let calendar = Calendar.current
        let wanted = calendar.startOfDay(for: selection.shown)
        if cacheSeq != repo.refreshSeq {
            cache = [:]
            cacheSeq = repo.refreshSeq
        }
        if day.loaded, day.dayStart != wanted {
            await slide.leave()
            guard !Task.isCancelled else { return }
            if let known = cache[wanted] { await arrive(known) }
        }
        let loadedDay = await read(selection.day, previous: day.dayStart == wanted ? day : nil)
        guard !Task.isCancelled else { return }
        if slide.gone || (day.loaded && loadedDay.dayStart != day.dayStart) {
            await arrive(loadedDay)
        } else {
            day = loadedDay
        }
        if cache.count > 12 { cache = [:] }
        cache[loadedDay.dayStart] = loadedDay
        if loadedDay.isToday {
            let usual = await HealthUsual.active(repo: repo)
            KernWidgetPublish.publish(loadedDay, usualActive: usual.days >= 7 ? usual.value : nil)
            KernSync.shared.syncIfDue(day: loadedDay, repo: repo, profile: profile)
        }
        // The day before, read ahead: a swipe back is the usual next step.
        guard !Task.isCancelled, let before = calendar.date(byAdding: .day, value: -1, to: loadedDay.dayStart),
              cache[before] == nil else { return }
        let earlier = await read(before)
        guard !Task.isCancelled, cacheSeq == repo.refreshSeq else { return }
        cache[earlier.dayStart] = earlier
    }
}

/// Browse: each topic's full page, every metric, and Settings.
struct HealthBrowseView: View {
    let onProfile: () -> Void
    /// LOCAL PATCH 179: the night look's switch. Changing it redraws the whole app from its root.

    @EnvironmentObject private var repo: Repository
    // LOCAL PATCH 213: the optional areas get a row here while they are on, so each is two taps from a tab.
    @EnvironmentObject private var router: NavRouter
    @AppStorage(PuffinExperiment.ecgKey) private var ecgReadings = true
    @AppStorage(StatementAreas.foodKey) private var showFood = false
    @AppStorage(CoachFeaturePrefs.enabledKey) private var showCoach = false

    var body: some View {
        ScrollView {
          VStack(alignment: .leading, spacing: 14) {
              KernExampleInset().padding(.horizontal, -16)   // LOCAL PATCH (Kern 1.1.8): the example data's pill
              nightLayout
          }   // LOCAL PATCH 180
              .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 96)
        }
        .kernScrollsToTop()   // LOCAL PATCH 195: a second tap on the open tab, with Kern's own bar
        .background(KernGround(strength: 0.7).ignoresSafeArea())
        .foregroundStyle(Statement.text)
    }

    // MARK: LOCAL PATCH 180: the night look's Browse

    /// LOCAL PATCH 181: the day the date control shows, the same day the pages these rows open show.
    @ObservedObject private var selection = HealthDate.shared
    private var today: DailyMetric? {
        if let day = selection.day { return repo.days.last(where: { $0.day == Repository.localDayKey(day) }) }
        return repo.today ?? repo.days.last(where: { $0.day == Repository.logicalDayKey(Date()) })
    }

    @ViewBuilder private var nightLayout: some View {
        HStack(spacing: 8) {
            Text("More").font(.kern(size: 24, .medium)).tracking(-0.4).accessibilityAddTraits(.isHeader)   // LOCAL PATCH 242
            Spacer(minLength: 8)
            Button(action: onProfile) { headIcon("gearshape") }.buttonStyle(.kernPlain).accessibilityLabel("Settings")
            // LOCAL PATCH 246: the Me button is gone with Me.
        }
        .padding(.horizontal, 4)
        .frame(minHeight: 44)
        KernNightStrapCard()
        // LOCAL PATCH 258: the five pages, one row each, opened as the bar opens them. Energy and Workouts are Strain;
        // Heart, Vitals, ECG and Body are Health; All metrics is on Progress.
        KernEyebrow(text: "Pages").padding(.horizontal, 4).padding(.top, 6)
        KernMoreList {
            ForEach([KernBarPage.sleep, .strain, .health, .progress]) { page in
                NavigationLink(value: page.pushed) {
                    KernMoreRow(icon: page == .progress ? page.symbol : page.symbol + ".fill", color: page.tint, title: page.title, detail: page.detail)
                }
            }
        }
        .buttonStyle(.kernPlain)
        KernEyebrow(text: "Kern").padding(.horizontal, 4).padding(.top, 6)
        KernMoreList {
            // LOCAL PATCH 209: the one alarm page, as Settings opens it (was the editor sheet, a second design).
            NavigationLink(value: KernSettingsRoute.alarm) {
                KernMoreRow(icon: "alarm.fill", color: Statement.accent, title: "Alarm")
            }
            KernPageLink("noticed") { KernNoticedView() } label: {
                KernMoreRow(icon: "exclamationmark.bubble.fill", color: Statement.energy, title: "Noticed")
            }
            // LOCAL PATCH 214: the journal's one home (it was the original "What works" page, from the shortcut only).
            KernPageLink("journal") { KernJournalView() } label: {
                KernMoreRow(icon: "book.closed.fill", color: Statement.sleep, title: "Journal",
                            detail: "What you did, and what it does to you")
            }
            // LOCAL PATCH 258: how Kern works and how the scores are made, out of Settings › Help and diagnostics.
            NavigationLink(value: KernSettingsRoute.guides) {
                KernMoreRow(icon: "book.fill", color: Statement.accent, title: "Guides",
                            detail: "How Kern works and how the scores are made")
            }
            // LOCAL PATCH 209: the one Backup and dashboard page, as Settings opens it (was the dashboard alone).
            NavigationLink(value: KernSettingsRoute.backup) {
                KernMoreRow(icon: "arrow.triangle.2.circlepath", color: Statement.good, title: "Backup and dashboard")
            }
            // LOCAL PATCH 213: the optional areas, while on (Settings › Experiments turns them on and off).
            if showFood {
                NavigationLink(value: ForgeRoute.food) {
                    KernMoreRow(icon: "fork.knife", color: Statement.energy, title: "Food")
                }
            }
            if showCoach {
                Button { router.openCoach() } label: {
                    KernMoreRow(icon: "bubble.left.and.text.bubble.right.fill", color: Statement.accent, title: "Coach")
                }
            }
        }
        .buttonStyle(.kernPlain)
    }

    private func headIcon(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 17, weight: .regular)).foregroundStyle(Statement.dim)
            .frame(width: 36, height: 36)
            .background(Color.white.opacity(0.07), in: Circle())
    }

    // LOCAL PATCH 213: `row` and `label`, unused since the night look's rows, are gone.
}

/// LOCAL PATCH 179: the strap at the top of Browse in the night look: battery as the figure, its bar, and a
/// tap through to the Connection page. A view of its own so the strap's updates redraw only this card.
struct KernNightStrapCard: View {
    // LOCAL PATCH (Kern 1.1.5): read, not watched. It publishes with every heartbeat and nothing here shows that (KernWatch).
    private var model: AppModel { KernWatched.model }
    // LOCAL PATCH (Kern 1.1.5): redraws when what it shows changes, not with every heartbeat (KernWatch).
    @StateObject private var liveWatch = KernWatched.live { [$0.charging, $0.connected, $0.lastSyncedAt, $0.kernBatteryLevel] }
    private var live: LiveState { liveWatch.object }

    private var percent: Int? {
        return live.kernBatteryLevel.map { Int($0.rounded()) }
    }

    private var name: String {
        model.deviceRegistry?.devices.first { $0.status == .active && !$0.isImportSource }?.displayName ?? "Your strap"
    }

    private var status: String {
        if live.charging == true { return "charging" }
        if live.connected { return "connected" }
        if let at = live.lastSyncedAt {
            return "synced " + Date(timeIntervalSince1970: at).formatted(.relative(presentation: .named))
        }
        return "not connected"
    }

    var body: some View {
        NavigationLink(value: KernSettingsRoute.connection) {
            VStack(alignment: .leading, spacing: 8) {
                KernEyebrow(text: name, trailing: status + " ›")
                KernFigure(parts: [percent.map(String.init) ?? "–", "%"], size: 34)
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Statement.raised)
                        Capsule().fill(percent.map { $0 < 20 } == true ? Statement.heart : Statement.vitals)
                            .frame(width: proxy.size.width * CGFloat(percent ?? 0) / 100)
                    }
                }
                .frame(height: 6)
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .kernLift()
        }
        .buttonStyle(.kernPlain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens Connection")
    }
}
