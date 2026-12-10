import SwiftUI
import StrandDesign

// LOCAL PATCH 259: the section bar, the standard head of every main page. Under the top bar (battery, day, alarm,
// Settings) a floating bar in the tab bar's look holds quick buttons to the page's parts from the left and a search
// button on the right. A button jumps to its part; the bar stays pinned while the page scrolls. Search opens from
// right to left into a field with the keyboard up and finds any part of any page ("if you ever add a page, that
// should be that").

/// A part of a main page: what a quick button, a search result or a link opens.
struct KernPagePart: Identifiable, Hashable {
    let page: KernBarPage
    /// The part's id on its page (`kernPart(_:)`), or a Strain tab's name.
    let id: String
    let title: String
    /// More words a search finds it by.
    let words: String

    var key: String { "\(page.rawValue).\(id)" }
}

/// Every page's parts, in page order: the quick buttons of each page and the search index of all of them.
enum KernParts {
    static let health: [KernPagePart] = [
        .init(page: .health, id: "charge", title: "Charge", words: "recovery readiness score what shaped it"),
        .init(page: .health, id: "heart", title: "Heart", words: "heart rate pulse live resting hrv zones overnight 30 days"),
        .init(page: .health, id: "stress", title: "Stress", words: "stress calm tension"),
        .init(page: .health, id: "vitals", title: "Vitals", words: "breathing respiratory rate oxygen spo2 blood skin temperature"),
        .init(page: .health, id: "ecg", title: "ECG", words: "ecg ekg electrocardiogram rhythm afib"),
        .init(page: .health, id: "body", title: "Body", words: "weight weigh-in body fat lean mass vo2max fitness lab book blood pressure ageless health age daily rhythm"),
    ]
    static let sleep: [KernPagePart] = [
        .init(page: .sleep, id: "night", title: "Night", words: "last night sleep score asleep bed wake need"),
        .init(page: .sleep, id: "stages", title: "Stages", words: "stages deep rem light awake hypnogram"),
        .init(page: .sleep, id: "score", title: "Score", words: "sleep score duration bedtime interruptions vitals overnight"),
        .init(page: .sleep, id: "tonight", title: "Tonight", words: "tonight bedtime need alarm reminder owed debt"),
        .init(page: .sleep, id: "heart", title: "Heart", words: "heart overnight settled"),
        .init(page: .sleep, id: "bedtimes", title: "Bedtimes", words: "bedtimes average consistency"),
        .init(page: .sleep, id: "recent", title: "Recent", words: "recent nights history week"),
        .init(page: .sleep, id: "clock", title: "Body clock", words: "body clock regularity rhythm usual bedtime wake weekend shift"),
    ]
    static let strain: [KernPagePart] = [
        .init(page: .strain, id: "today", title: "Activity", words: "today strain energy calories kcal active resting steps rings move exercise stand day workouts"),
        .init(page: .strain, id: "plan", title: "Plan", words: "plan routine program week block build import training today's session"),
        .init(page: .strain, id: "exercises", title: "Exercises", words: "exercises library muscles"),
        .init(page: .strain, id: "history", title: "History", words: "workouts history strength cardio training load past workout"),
        .init(page: .strain, id: "goals", title: "Goals", words: "goals daily weekly monthly badges streaks achievements"),
    ]
    // LOCAL PATCH 267: Progress has a bar too.
    static let progress: [KernPagePart] = [
        .init(page: .progress, id: "overview", title: "Overview", words: "progress trends every measure averages latest months years"),
        .init(page: .progress, id: "sleep", title: "Sleep", words: "sleep trend rest score history"),
        .init(page: .progress, id: "charge", title: "Charge", words: "charge recovery trend history"),
        .init(page: .progress, id: "heart", title: "Heart", words: "resting heart rate hrv trend history"),
        .init(page: .progress, id: "activity", title: "Activity", words: "active energy calories kcal steps trend history"),
        .init(page: .progress, id: "learned", title: "Learned", words: "noticed what works all metrics findings habits"),
    ]
    static let others: [KernPagePart] = [
        .init(page: .noticed, id: "top", title: "Noticed", words: "noticed findings patterns found"),
    ]

    static func of(_ page: KernBarPage) -> [KernPagePart] {
        switch page {
        case .health: return health
        case .sleep: return sleep
        case .strain: return strain
        case .progress: return progress
        default: return []
        }
    }

    static var all: [KernPagePart] { health + sleep + strain + progress + others }

    /// The parts whose name, page or words hold every word typed, the closest names first.
    static func search(_ text: String) -> [KernPagePart] {
        let terms = text.lowercased().split(separator: " ").map(String.init)
        guard !terms.isEmpty else { return [] }
        let hits = all.filter { part in
            let hay = "\(part.title) \(part.page.title) \(part.words)".lowercased()
            return terms.allSatisfy { hay.contains($0) }
        }
        return hits.sorted { a, b in
            let pa = a.title.lowercased().hasPrefix(terms[0]), pb = b.title.lowercased().hasPrefix(terms[0])
            return pa && !pb
        }
    }
}

/// The part a page is asked to show next. Set by whoever opens it (a quick button, a search result, a card on
/// Home, a widget), taken by the page once it is there. One value, so a later ask always wins.
@MainActor
final class KernPartAnchor: ObservableObject {
    static let shared = KernPartAnchor()
    @Published var pending: KernPagePart?

    /// Asks for a part by its page and id; an id no page has opens the page at its top.
    func ask(_ page: KernBarPage, _ id: String) {
        pending = KernParts.of(page).first { $0.id == id }
            ?? KernPagePart(page: page, id: id, title: page.title, words: "")
    }
}

/// Opens any page at a part, set by the tab shell; nil where there is no shell (previews, debug pages).
private struct KernOpenPartKey: EnvironmentKey {
    nonisolated(unsafe) static let defaultValue: ((KernPagePart) -> Void)? = nil
}

extension EnvironmentValues {
    var kernOpenPart: ((KernPagePart) -> Void)? {
        get { self[KernOpenPartKey.self] }
        set { self[KernOpenPartKey.self] = newValue }
    }
}

extension View {
    /// Marks a part of a page a jump lands on. The mark sits above the part by the bar's height, so a part a jump
    /// brings to the top is not hidden under the pinned bar.
    func kernPart(_ id: String) -> some View {
        background(alignment: .top) {
            Color.clear.frame(width: 1, height: 1)
                .id(id)
                .position(x: 0, y: -KernSectionBar.clearance)
                .accessibilityHidden(true)
        }
    }
}

/// LOCAL PATCH 261: the one part of its page a view draws, set by a page with a section bar; nil draws them all
/// (the same page pushed from somewhere else, with no bar).
private struct KernShownPartKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

extension EnvironmentValues {
    var kernShownPart: String? {
        get { self[KernShownPartKey.self] }
        set { self[KernShownPartKey.self] = newValue }
    }
}

/// LOCAL PATCH 261: where the page's content starts in its scroll view, so a new part can start at its top.
struct KernContentTop: PreferenceKey {
    static let space = "kernPage"
    static let defaultValue: CGFloat = .infinity
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = min(value, nextValue()) }
}

extension View {
    /// LOCAL PATCH 261: the content of a page with a section bar: what a part starts at.
    func kernPartContent() -> some View {
        kernPart(KernPartPager.content)
            .background {
                GeometryReader { geo in
                    Color.clear.preference(key: KernContentTop.self, value: geo.frame(in: .named(KernContentTop.space)).minY)
                }
            }
    }
}

/// LOCAL PATCH 261: a page with a section bar shows one part at a time. This takes the part a link asked for
/// (`KernPartAnchor`) and, when the part changes with the page scrolled past its head, brings the new part's
/// start up under the bar.
struct KernPartPager: ViewModifier {
    static let content = "kernContent"

    let page: KernBarPage?
    let proxy: ScrollViewProxy
    @Binding var shown: String?
    @ObservedObject private var anchor = KernPartAnchor.shared
    /// Read every frame while scrolling; kept out of SwiftUI's state so scrolling draws nothing again.
    @State private var top = Box()
    #if DEBUG
    @MainActor static var debugAsked: Set<KernBarPage> = []
    #endif

    final class Box { var value: CGFloat = .infinity }

    func body(content: Content) -> some View {
        content
            .coordinateSpace(name: KernContentTop.space)
            .onPreferenceChange(KernContentTop.self) { value in top.value = value }
            .onAppear {
                #if DEBUG
                // Screenshots: `-kernPart stress` opens the page at that part once.
                if let page, let id = UserDefaults.standard.string(forKey: "kernPart"), !Self.debugAsked.contains(page) {
                    Self.debugAsked.insert(page)
                    anchor.ask(page, id)
                }
                #endif
                take()
                if shown == nil, let page { shown = KernParts.of(page).first?.id }
            }
            .onChange(of: anchor.pending) { _, _ in take() }
            .onChange(of: shown) { _, _ in
                if top.value < KernSectionBar.clearance - 2 { proxy.scrollTo(Self.content, anchor: .top) }
            }
    }

    private func take() {
        guard let page, let part = anchor.pending, part.page == page else { return }
        let ids = KernParts.of(page).map(\.id)
        shown = ids.contains(part.id) ? part.id : (shown ?? ids.first)
        anchor.pending = nil
    }
}

/// LOCAL PATCH 261: a page pushed or a sheet shown from a page's title line. Its buttons sit in the page's lazy
/// stack, where SwiftUI ignores `navigationDestination` and may drop a sheet, so the page shell presents them.
struct KernShownSheet: Identifiable, Hashable {
    let id = UUID()
    let view: AnyView
    static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

@MainActor
final class KernPagePresenter: ObservableObject {
    static let shared = KernPagePresenter()
    @Published var page: KernShownSheet?
    @Published var sheet: KernShownSheet?
}

extension View {
    /// LOCAL PATCH 261: on a page shell, outside its lazy stack.
    func kernPagePresenter() -> some View { modifier(KernPagePresenting()) }
}

private struct KernPagePresenting: ViewModifier {
    @ObservedObject private var presenter = KernPagePresenter.shared
    func body(content: Content) -> some View {
        content
            .navigationDestination(item: $presenter.page) { $0.view }
            .sheet(item: $presenter.sheet) { $0.view }
    }
}

/// The floating bar: the page's parts as quick buttons, and search.
struct KernSectionBar: View {
    /// The height a part's mark keeps clear above it (the bar and its margins).
    static let clearance: CGFloat = height + 24

    /// LOCAL PATCH 260: the bar's height (the tab bar is 60).
    static let height: CGFloat = 48   // LOCAL PATCH 261: 54 showed three buttons; this shows four or five

    let page: KernBarPage
    /// The part last jumped to, drawn as chosen.
    @Binding var shown: String?

    @Environment(\.kernOpenPart) private var openPart
    @State private var searching = false
    @State private var text = ""
    @FocusState private var typing: Bool
    @Namespace private var mark

    private var parts: [KernPagePart] { KernParts.of(page) }
    private var results: [KernPagePart] { Array(KernParts.search(text).prefix(7)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ZStack {
                    // LOCAL PATCH 260: smoother; the field slides in from the search button, the buttons step aside.
                    if searching {
                        field.transition(.move(edge: .trailing).combined(with: .opacity))
                    } else {
                        chips.transition(.move(edge: .leading).combined(with: .opacity))
                    }
                }
                .frame(height: Self.height)   // LOCAL PATCH 260: as tall as the tab bar's look, not a thin strip
                .frame(maxWidth: .infinity)
                .clipShape(Capsule())
                .background { pill(Capsule()) }
                searchButton
            }
            if searching, !text.isEmpty { resultList.transition(.opacity) }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .animation(.smooth(duration: 0.34), value: searching)
        .animation(.smooth(duration: 0.24), value: text.isEmpty)
        .onChange(of: searching) { _, now in
            if now {
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 60_000_000)
                    typing = true
                }
            } else {
                typing = false
                text = ""
            }
        }
    }

    private var chips: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(parts) { part in
                        let on = part.id == shown
                        Button { jump(part) } label: {
                            Text(part.title).font(.kern(size: 14, .semibold))
                                .foregroundStyle(on ? Statement.text : Statement.dim)
                                .padding(.horizontal, 12).frame(height: Self.height - 12)
                                .background {
                                    if on { Capsule().fill(Color.white.opacity(0.11)).matchedGeometryEffect(id: "on", in: mark) }
                                }
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.kernPlain)
                        .id(part.id)
                        .accessibilityAddTraits(on ? [.isSelected] : [])
                    }
                }
                .padding(.horizontal, 5)
            }
            .onChange(of: shown) { _, now in
                if let now { withAnimation(.snappy(duration: 0.25)) { reader.scrollTo(now, anchor: .center) } }
            }
        }
        .clipShape(Capsule())
        .animation(.snappy(duration: 0.22), value: shown)
    }

    private var field: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 14, weight: .semibold)).foregroundStyle(Statement.dim)
            TextField("Search Kern", text: $text)
                .font(.kern(.body))
                .focused($typing)
                .submitLabel(.go)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .onSubmit { if let first = results.first { go(first) } }
        }
        .padding(.horizontal, 18)
    }

    private var searchButton: some View {
        Button { searching.toggle() } label: {
            Image(systemName: searching ? "xmark" : "magnifyingglass")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Statement.text)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: Self.height, height: Self.height)
                .background { pill(Circle()) }
                .contentShape(Circle())
        }
        .buttonStyle(.kernPlain)
        .accessibilityLabel(searching ? "Close search" : "Search")
    }

    private var resultList: some View {
        VStack(alignment: .leading, spacing: 0) {
            if results.isEmpty {
                Text("Nothing called that").font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                    .padding(.horizontal, 16).padding(.vertical, 12)
            }
            ForEach(Array(results.enumerated()), id: \.element.key) { index, part in
                if index > 0 { Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1).padding(.leading, 16) }
                Button { go(part) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: part.page.symbol).font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(part.page.tint).frame(width: 20)
                        Text(part.title).font(.kern(.subheadline)).foregroundStyle(Statement.text)
                        Spacer(minLength: 8)
                        Text(part.page.title).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                    }
                    .padding(.horizontal, 16).frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.kernPlain)
            }
        }
        .background { pill(RoundedRectangle(cornerRadius: 20, style: .continuous)) }
    }

    /// A quick button: this page's own part.
    private func jump(_ part: KernPagePart) {
        shown = part.id   // LOCAL PATCH 261: the page shows that part
    }

    /// A search result: this page's part here, another page's through the shell.
    private func go(_ part: KernPagePart) {
        searching = false
        if part.page == page {
            jump(part)
        } else if let openPart {
            openPart(part)
        } else {
            KernPartAnchor.shared.pending = part
        }
    }

    /// The tab bar's glass (`KernTabBar.pill`).
    @ViewBuilder private func pill<S: InsettableShape>(_ shape: S) -> some View {
        if #available(iOS 26.0, *) {
            Color.clear.glassEffect(.regular.tint(Statement.ground.opacity(0.55)), in: shape)
        } else {
            shape.fill(.ultraThinMaterial).overlay(shape.strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
        }
    }
}
