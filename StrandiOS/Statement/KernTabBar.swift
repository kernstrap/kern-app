import SwiftUI
import StrandDesign
import WhoopStore

// LOCAL PATCH 195 (not upstream): Kern's own tab bar, with the round + beside it and the pages in it chosen
// by the wearer.
//
// Why the bar is drawn here and not the system's: an iPhone tab bar holds five items and cannot set one
// apart. Asked for a + (a tab with the search role), iOS showed it as an ordinary fifth tab in Browse's
// place, and with all five tabs kept it folded two of them into "More" (seen in the simulator, patch 185).
// So the system's `TabView` still holds the pages and their stacks, with its own bar hidden, and this bar
// lies over it and drives the same selection binding. What the system's bar did by itself and this one has
// to do by hand: the second tap on the open tab (back to the tab's first page, then to its top, see
// `kernScrollsToTop`), VoiceOver's "tab, 2 of 5" (`.isTabBar`), and standing above a running workout's bar.
//
// Today is always first and Browse always last: Today is where every notice and widget lands, and Browse
// holds every page, so nothing can be made unreachable by taking it out of the bar. Up to three pages sit
// between them (`KernTabs.most`); five is what fits beside the + on the narrowest phone.

/// A page that can sit in the bar between Home and More.
/// LOCAL PATCH 253: five main pages instead of eight. Energy and Workouts are Strain; Heart, Vitals and Body are
/// Health; Trends is Progress. Every old way in still lands (`KernBarPage.energy` and the others below name the page
/// that now holds it), Health scrolled to the part asked for.
enum KernBarPage: String, CaseIterable, Identifiable {
    case sleep, strain, health, progress, noticed

    var id: String { rawValue }

    // The pages that were merged, by their old names: where a link to one of them now goes.
    static let energy = KernBarPage.strain
    static let workouts = KernBarPage.strain
    static let heart = KernBarPage.health
    static let vitals = KernBarPage.health
    static let body = KernBarPage.health
    static let trends = KernBarPage.progress

    var title: String {
        switch self {
        case .sleep: return "Sleep"
        case .strain: return "Strain"
        case .health: return "Health"
        case .progress: return "Progress"
        case .noticed: return "Noticed"
        }
    }

    /// The outline mark; the bar fills it while the page is open.
    var symbol: String {
        switch self {
        case .sleep: return "moon"
        case .strain: return "flame"
        case .health: return "heart"
        case .progress: return "chart.line.uptrend.xyaxis"
        case .noticed: return "exclamationmark.bubble"
        }
    }

    var detail: String {
        switch self {
        case .sleep: return "Last night, stages, your need and body clock"
        case .strain: return "Strain, energy, workouts and goals"
        case .health: return "Charge, heart, stress, vitals, ECG and body"
        case .progress: return "Weeks and months of every measure"
        case .noticed: return "Everything Kern told you"
        }
    }

    var tint: Color {
        switch self {
        case .strain: return Statement.energy
        case .sleep: return Statement.sleep
        case .health: return Statement.heart
        case .progress: return Statement.accent
        case .noticed: return Statement.energy
        }
    }

    /// The tab's tag in the shell. Sleep keeps 3 and Health takes Heart's 6 (their stacks are indexed by them);
    /// Strain takes Workouts' 9, Progress Trends' 10.
    var tag: Int {
        switch self {
        case .sleep: return 3
        case .strain: return 9
        case .health: return 6
        case .progress: return 10
        case .noticed: return 12
        }
    }

    /// The page as More opens it, for when something asks for a page that is not in the bar: the same
    /// ids as More's rows, so one page is one value on a stack whoever pushed it.
    @MainActor var pushed: KernPageRoute {
        switch self {
        case .sleep: return KernPageRoute(id: "sleep") { AnyView(StatementSleepView()) }
        case .strain: return KernPageRoute(id: "strain") { AnyView(KernWorkoutsView()) }
        case .health: return KernPageRoute(id: "health") { AnyView(HealthTopicScreen(topic: .health)) }
        case .progress: return KernPageRoute(id: "progress") { AnyView(HealthTrendsView().kernPage("Progress")) }
        case .noticed: return KernPageRoute(id: "noticed") { AnyView(KernNoticedView()) }
        }
    }
}

/// What is in the bar: the one reading of the stored choice, for the shell, the bar and its settings page.
enum KernTabs {
    /// LOCAL PATCH 253: a new key, so every phone starts once on the new pages; the choice in Settings › Tab
    /// bar holds after that. Before: "kern.bar.pages.v2" (patch 242), "kern.bar.pages".
    static let key = "kern.bar.pages.v3"
    /// The bar as it comes: Home, Sleep, Strain, Health, More.
    static let usual = "sleep,strain,health"
    /// Pages between Today and Browse.
    static let most = 3
    static let todayTag = 0
    static let browseTag = 1

    struct Item: Identifiable, Equatable {
        let tag: Int
        let title: String
        let symbol: String
        var id: Int { tag }
    }

    /// The chosen pages in their order: each once, unknown names dropped, no more than `most`.
    static func pages(_ raw: String) -> [KernBarPage] {
        var out: [KernBarPage] = []
        for name in raw.split(separator: ",") {
            guard let page = KernBarPage(rawValue: name.trimmingCharacters(in: .whitespaces)), !out.contains(page) else { continue }
            out.append(page)
            if out.count == most { break }
        }
        return out
    }

    static func raw(_ pages: [KernBarPage]) -> String { pages.map(\.rawValue).joined(separator: ",") }

    static func items(_ pages: [KernBarPage]) -> [Item] {
        [Item(tag: todayTag, title: "Home", symbol: "house")]   // LOCAL PATCH 197: Today renamed Home
            + pages.map { Item(tag: $0.tag, title: $0.title, symbol: $0.symbol) }
            + [Item(tag: browseTag, title: "More", symbol: "line.3.horizontal")]   // LOCAL PATCH 242: Browse renamed
    }

    static func page(tag: Int) -> KernBarPage? { KernBarPage.allCases.first { $0.tag == tag } }

    // The bar's measures, shared with what has to stand clear of it.
    static let height: CGFloat = 60
    static let side: CGFloat = 20
    static let bottom: CGFloat = 20
}

// MARK: - The bar

struct KernTabBar: View {
    let items: [KernTabs.Item]
    let selected: Int
    let select: (Int) -> Void
    /// LOCAL PATCH 242: nil leaves the round + out (it moved to Home's Training card).
    let add: (() -> Void)?

    @Namespace private var mark

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    tab(item, place: index + 1)
                }
            }
            .padding(.horizontal, 4)
            .frame(height: KernTabs.height)
            .background { pill }
            .animation(.snappy(duration: 0.22), value: selected)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isTabBar)
            .accessibilityIdentifier("kern-tabbar")

            if let add { Button(action: add) {
                Image(systemName: "plus")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(Statement.ground)
                    .frame(width: KernTabs.height, height: KernTabs.height)
                    .background(Statement.text, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.kernPlain)
            .accessibilityLabel("Add")
            .accessibilityIdentifier("kern-tab-add") }
        }
        .shadow(color: .black.opacity(0.35), radius: 14, y: 8)
    }

    private func tab(_ item: KernTabs.Item, place: Int) -> some View {
        let open = item.tag == selected
        return Button { select(item.tag) } label: {
            VStack(spacing: 3) {
                Image(systemName: item.symbol)
                    .symbolVariant(open ? .fill : .none)
                    .font(.system(size: 20, weight: .regular))
                    .frame(height: 25)
                Text(item.title)
                    .font(.kern(size: 10.5, .medium))
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(open ? Statement.accent : Statement.text)
            .frame(maxWidth: .infinity)
            .frame(height: KernTabs.height - 8)
            .background {
                if open {
                    Capsule().fill(Color.white.opacity(0.09)).matchedGeometryEffect(id: "open", in: mark)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.kernPlain)
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(open ? [.isSelected] : [])
        .accessibilityIdentifier("kern-tab-\(item.tag)")
        .accessibilityShowsLargeContentViewer { Label(item.title, systemImage: item.symbol) }
    }

    /// The system's glass where there is any (iOS 26), as its own tab bar has; a painted pane before that.
    @ViewBuilder private var pill: some View {
        if #available(iOS 26.0, *) {
            // Tinted with the ground: a page's words under the bar must not read through the tabs' names.
            Color.clear.glassEffect(.regular.tint(Statement.ground.opacity(0.55)), in: Capsule())
        } else {
            Capsule().fill(.ultraThinMaterial)
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
        }
    }
}

/// What scrolls under the bar fades into the ground, as it did under the system's bar: without it a row's
/// words stood sharp in the strip between the bar and the screen's edge.
struct KernBarFade: View {
    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            LinearGradient(stops: [.init(color: Statement.ground.opacity(0), location: 0),
                                   .init(color: Statement.ground.opacity(0.8), location: 0.5),
                                   .init(color: Statement.ground.opacity(0.96), location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: KernTabs.height + KernTabs.bottom + 44)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A running workout's bar, standing on Kern's tab bar. A view of its own so the shell does not have to watch
/// the session (it must not be drawn again for every tick of a workout's clock).
struct KernSessionBar: View {
    @EnvironmentObject private var session: ActiveSessionController

    var body: some View {
        if session.hasLiveSession, !session.isPresented {
            ActiveSessionMiniBar()
                .background(Statement.surface, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

// MARK: - The second tap

@available(iOS 18.0, *)
private struct KernScrollsToTop: ViewModifier {
    @Environment(\.scrollToTopSignal) private var signal
    @State private var position = ScrollPosition(edge: .top)

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .onChange(of: signal) { _, _ in
                withAnimation(.timingCurve(0.22, 1, 0.36, 1, duration: 0.3)) { position.scrollTo(edge: .top) }
            }
    }
}

extension View {
    /// On a page's scroll view: a second tap on the open tab, with the tab at its first page, brings the page
    /// to its top. The system's tab bar did this by itself; Kern's own bar raises the tab's
    /// `scrollToTopSignal` (`RootTabView.reselectTab`) and the page answers here.
    @ViewBuilder func kernScrollsToTop() -> some View {
        if #available(iOS 18.0, *) { modifier(KernScrollsToTop()) } else { self }
    }
}

// MARK: - Settings › Tab bar

struct KernTabBarSettingsView: View {
    @AppStorage(KernTabs.key) private var raw = KernTabs.usual

    private var pages: [KernBarPage] { KernTabs.pages(raw) }
    private var others: [KernBarPage] { KernBarPage.allCases.filter { !pages.contains($0) } }
    private var full: Bool { pages.count >= KernTabs.most }

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Tab bar", subtitle: "The pages at the bottom of every screen")
            KernTabBar(items: KernTabs.items(pages), selected: KernTabs.todayTag, select: { _ in }, add: {})
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .padding(.vertical, 6)

            StatementSectionLabel(text: "In the bar")
            StatementCard {
                fixed("Home", "house", "Always first")   // LOCAL PATCH 197
                ForEach(Array(pages.enumerated()), id: \.element.id) { index, page in
                    StatementRule()
                    chosen(page, at: index)
                }
                StatementRule()
                fixed("More", "line.3.horizontal", "Always last. Every page is in it.")   // LOCAL PATCH 242
            }

            if !others.isEmpty {
                StatementSectionLabel(text: "Other pages")
                StatementCard {
                    ForEach(Array(others.enumerated()), id: \.element.id) { index, page in
                        if index > 0 { StatementRule() }
                        other(page)
                    }
                }
            }
            Text(full ? "The bar holds five pages. Take one out to put another in."
                      : "The bar holds five pages. A page that is not in it stays in More.")   // LOCAL PATCH 242
                .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 4)
                .fixedSize(horizontal: false, vertical: true)

            if raw != KernTabs.usual {
                Button { change(KernTabs.pages(KernTabs.usual)) } label: {
                    Text("Back to Sleep, Strain, Health")   // LOCAL PATCH 253
                        .font(.kern(.subheadline, .semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(Statement.accent)
                        .background(Statement.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous))
                }
                .buttonStyle(.kernPlain)
                .padding(.top, 4)
            }
        }
        .kernPage("Tab bar")
    }

    private func change(_ next: [KernBarPage]) {
        withAnimation(.timingCurve(0.22, 1, 0.36, 1, duration: 0.24)) { raw = KernTabs.raw(next) }
    }

    private func chip(_ symbol: String, _ tint: Color) -> some View {
        RoundedRectangle(cornerRadius: KernRadius.small, style: .continuous).fill(tint).frame(width: 30, height: 30)
            .overlay(Image(systemName: symbol).font(.kern(.footnote, .bold)).foregroundStyle(Statement.surface))
            .accessibilityHidden(true)
    }

    private func name(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.kern(.body)).foregroundStyle(Statement.text)
            Text(detail).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func fixed(_ title: String, _ symbol: String, _ detail: String) -> some View {
        HStack(spacing: 12) {
            chip(symbol, Statement.dim)
            name(title, detail)
            Spacer(minLength: 8)
            Image(systemName: "lock.fill").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                .frame(width: 44, height: 44).accessibilityHidden(true)
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }

    private func chosen(_ page: KernBarPage, at index: Int) -> some View {
        HStack(spacing: 4) {
            // The name alone: beside three buttons the line under it broke into three.
            HStack(spacing: 12) {
                chip(page.symbol, page.tint)
                Text(page.title).font(.kern(.body)).foregroundStyle(Statement.text)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 4)
            step("chevron.up", "Move \(page.title) up", on: index > 0) {
                var next = pages
                next.swapAt(index, index - 1)
                change(next)
            }
            step("chevron.down", "Move \(page.title) down", on: index < pages.count - 1) {
                var next = pages
                next.swapAt(index, index + 1)
                change(next)
            }
            step("minus.circle.fill", "Take \(page.title) out of the bar", on: true, tint: Statement.heart) {
                change(pages.filter { $0 != page })
            }
        }
        .frame(minHeight: 52)
    }

    private func step(_ symbol: String, _ label: String, on: Bool, tint: Color = Statement.text,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.kern(.body, .semibold))
                .foregroundStyle(on ? tint : Statement.faint)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.kernPlain)
        .disabled(!on)
        .accessibilityLabel(label)
    }

    private func other(_ page: KernBarPage) -> some View {
        Button { change(pages + [page]) } label: {
            HStack(spacing: 12) {
                chip(page.symbol, page.tint)
                name(page.title, page.detail)
                Spacer(minLength: 8)
                Image(systemName: "plus.circle.fill").font(.kern(.title3))
                    .foregroundStyle(full ? Statement.faint : Statement.good)
                    .frame(width: 44, height: 44)
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.kernPlain)
        .disabled(full)
        .accessibilityLabel("Put \(page.title) in the bar")
        .accessibilityHint(full ? "The bar is full" : "")
    }
}

// MARK: - Workouts

// LOCAL PATCH 207: `KernWorkoutsView` moved to KernWorkoutsHome.swift, where it became the one home for training.
