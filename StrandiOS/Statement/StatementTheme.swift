import SwiftUI
import UIKit
import StrandDesign

// LOCAL PATCH: the Statement screen layer.
// Colours, formatting and the shared parts every Statement screen is built from.

/// The tabs of the Statement shell, used by Today to send the wearer to a subject's own screen.
enum StatementTab { case energy, heart, vitals, sleep }

enum Statement {
    private static func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color {
        Color(red: r / 255, green: g / 255, blue: b / 255)
    }

    // LOCAL PATCH 179/181: the night look's palette (`KernNight`), the only one since patch 181.
    private static let night = KernNight.self
    static let ground = Color(night.ground)
    static let surface = Color(night.surface)
    static let raised = Color(night.track)
    static let rule = Color(night.rule)
    static let text = Color(night.text)
    static let dim = Color(night.dim)
    /// LOCAL PATCH 179: the night look's quieter grey, for times and sources under a figure.
    static let faint = Color(night.faint)
    /// LOCAL PATCH 179: running text inside a card, a step softer than a title.
    static let body = Color(night.body)

    static let energy = Color(night.effort)
    static let energyIdle = Color(night.track)
    static let heart = Color(night.heart)
    static let vitals = Color(night.vitals)
    static let sleep = Color(night.sleep)
    static let good = Color(night.charge)
    static let accent = Color(night.accent)

    static func stage(_ stage: SleepStage) -> Color {
        switch stage {
        case .awake: return Color(KernNight.rgb(255, 122, 102))
        case .rem: return Color(night.vitals)
        case .light: return Color(KernNight.rgb(91, 140, 255))
        case .deep: return Color(night.sleep)
        }
    }

    static func stageName(_ stage: SleepStage) -> String {
        switch stage {
        case .awake: return "Awake"
        case .rem: return "REM"
        case .light: return "Light"
        case .deep: return "Deep"
        }
    }

    /// Below the zones, then zones 1 to 5. LOCAL PATCH 190: one colour a zone, the same on the Heart page and
    /// on a workout (they were five shades of red here and another set there).
    static let zoneColors: [Color] = [dim.opacity(0.45), rgb(95, 180, 255), rgb(52, 211, 153),
                                      rgb(255, 206, 84), rgb(255, 157, 60), rgb(255, 95, 109)]

    /// "1,771" for a kcal or step figure; a dash when there is none.
    static func whole(_ value: Double?) -> String {
        guard let value else { return "–" }
        return Int(value.rounded()).formatted(.number)
    }

    /// "6 h 53 m" from minutes.
    static func duration(minutes: Double) -> String {
        let total = max(0, Int(minutes.rounded()))
        let h = total / 60, m = total % 60
        if h == 0 { return "\(m) m" }
        return "\(h) h \(m) m"
    }

    static func clock(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    /// "09:00" for a fractional hour of the day.
    static func clock(hour: Double) -> String {
        let minutes = max(0, min(24 * 60 - 1, Int((hour * 60).rounded())))
        return String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }

    static func longDay(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }
}

/// The scrolling page every Statement tab root uses: warm black ground, 16 pt gutters.
struct StatementScreen<Content: View>: View {
    @Environment(\.statementEmbedded) private var embedded
    @ViewBuilder var content: () -> Content

    var body: some View {
        if embedded {
            // Inside a Today topic page: the page owns the scroll view, the ground and the hero.
            VStack(alignment: .leading, spacing: 14) { content() }
                .frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(Statement.text)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) { content() }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 96)   // clears the floating tab bar at the end of the page
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .kernScrollsToTop()   // LOCAL PATCH 195: a second tap on the open tab, with Kern's own bar
            .forgeDemoScrollAnchor()   // LOCAL PATCH 192: Debug shots further down a page
            .background(KernGround(strength: 0.7).ignoresSafeArea())
            .foregroundStyle(Statement.text)
        }
    }
}

private struct StatementEmbeddedKey: EnvironmentKey {
    static let defaultValue = false
}

private struct StatementSeedDayKey: EnvironmentKey {
    nonisolated(unsafe) static let defaultValue: StatementDay? = nil
}

extension EnvironmentValues {
    /// True while a Statement screen is shown inside a Today topic page, which supplies its own
    /// title and headline figure. The screen then drops its header and leading figure.
    var statementEmbedded: Bool {
        get { self[StatementEmbeddedKey.self] }
        set { self[StatementEmbeddedKey.self] = newValue }
    }

    /// The day the surrounding page has already loaded. An embedded Statement screen starts from it,
    /// so its cards are there on the first frame instead of arriving after the page.
    var statementSeedDay: StatementDay? {
        get { self[StatementSeedDayKey.self] }
        set { self[StatementSeedDayKey.self] = newValue }
    }
}

/// The large title with the line under it, and whatever sits at its trailing edge.
struct StatementHeader<Trailing: View>: View {
    @Environment(\.statementEmbedded) private var embedded
    let title: String
    let subtitle: String
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        if !embedded { full }
    }

    private var full: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 1) {
                // LOCAL PATCH 180: the night look's quieter title, as on the topic pages' top bar.
                Text(title).font(.kern(size: 28, .medium))
                    .tracking(-0.5)
                    .accessibilityAddTraits(.isHeader)
                // LOCAL PATCH 184: no empty line under a title without one.
                if !subtitle.trimmingCharacters(in: .whitespaces).isEmpty {
                    Text(subtitle).font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            trailing()
        }
        .padding(.horizontal, 4)
    }
}

extension View {
    /// LOCAL PATCH 184: a page opened from another one. Its title is the `StatementHeader` in the page, as on
    /// every Kern page; the bar keeps only the back button. The title still names the page for VoiceOver and
    /// for the back button of the page after it.
    func kernPage(_ title: String) -> some View {
        navigationTitle(title)
            .onAppear { KernHangWatch.page = title }   // LOCAL PATCH 236
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .principal) { Text(verbatim: "") } }
    }
}

extension StatementHeader where Trailing == EmptyView {
    init(title: String, subtitle: String) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

/// The one large figure a detail screen leads with.
struct StatementFigure: View {
    @Environment(\.statementEmbedded) private var embedded
    let value: String
    let caption: String
    let color: Color
    var onInfo: (() -> Void)? = nil

    var body: some View {
        if embedded {
            EmptyView()
        } else if let onInfo {
            Button(action: onInfo) { content }
                .buttonStyle(.kernPlain)
                .accessibilityHint("How this is calculated")
        } else {
            content
        }
    }

    @ViewBuilder private var content: some View {
        nightContent
    }

    /// LOCAL PATCH 180: the night look's head, centred: the caption as a coloured label over the figure.
    private var nightContent: some View {
        VStack(spacing: 4) {
            HStack(spacing: 5) {
                Text(caption).font(.kern(.footnote, .semibold))   // LOCAL PATCH 185: ordinary case
                if onInfo != nil { Image(systemName: "info.circle").font(.system(size: 10, weight: .semibold)) }
            }
            .foregroundStyle(color)
            Text(value).font(.kern(size: 52, .medium)).tracking(-0.6).monospacedDigit()
                .foregroundStyle(Statement.text).minimumScaleFactor(0.6).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

}

struct StatementCard<Content: View>: View {
    /// LOCAL PATCH 179: the page's one card that matters, lifted in the night look (`kernLift`).
    var lifted = false
    @ViewBuilder var content: () -> Content

    var body: some View {
        let card = VStack(alignment: .leading, spacing: 0) { content() }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
        if lifted { card.kernLift() } else { card.kernPane(cornerRadius: KernRadius.card) }   // LOCAL PATCH 184: shared size
    }
}

struct StatementSectionLabel: View {
    let text: String
    var body: some View {
        // LOCAL PATCH 180: small capitals, as the cards' own labels.
        KernEyebrow(text: text).padding(.horizontal, 4).padding(.top, 8).padding(.bottom, -4)
    }
}

/// A hairline between rows; `sum` draws the double rule a total sits under.
struct StatementRule: View {
    var sum = false
    var body: some View {
        if sum {
            VStack(spacing: 2) {
                Rectangle().fill(Statement.dim).frame(height: 1)
                Rectangle().fill(Statement.dim).frame(height: 1)
            }
        } else {
            Rectangle().fill(Statement.rule).frame(height: 1)
        }
    }
}

/// One itemised line: what it is, where it came from, and the figure.
struct StatementRow: View {
    let label: String
    var detail: String? = nil
    let value: String
    var unit: String? = nil
    var dot: Color? = nil
    var strong = false
    /// When set, the row is a button that opens "how this is calculated" and shows the info mark.
    var onInfo: (() -> Void)? = nil

    var body: some View {
        if let onInfo {
            Button(action: onInfo) { content }
                .buttonStyle(.kernPlain)
                .accessibilityHint("How this is calculated")
        } else {
            content
        }
    }

    private var content: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            if let dot {
                Circle().fill(dot).frame(width: 8, height: 8)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 3 }
            }
            // LOCAL PATCH 192: the size of `KernRow`, so a card's rows are one size on every page (they were a
            // size larger here than on Heart, Energy and Sleep).
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(.kern(.subheadline, strong ? .semibold : nil))
                if let detail { Text(detail).font(.kern(.caption)).foregroundStyle(Statement.dim) }
            }
            Spacer(minLength: 8)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value).font(strong ? .kern(.body, .semibold) : .kern(.subheadline, .semibold)).monospacedDigit()
                if let unit { Text(unit).font(.kern(.caption)).foregroundStyle(Statement.dim) }
                if onInfo != nil {
                    Image(systemName: "info.circle").font(.system(size: 10, weight: .semibold)).foregroundStyle(Statement.dim).padding(.leading, 3)
                }
            }
        }
        .padding(.vertical, 9)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Three figures side by side, each over its name.
struct StatementTrio: View {
    struct Item: Identifiable {
        let id = UUID()
        let value: String
        let unit: String
        let label: String
    }
    let items: [Item]

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            ForEach(items) { item in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(item.value).font(.kern(.title3, .semibold)).monospacedDigit()
                        Text(item.unit).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                    }
                    Text(item.label).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// "00 06 12 18 24" under a chart whose plot spans the full width.
struct StatementDayAxis: View {
    var body: some View {
        HStack(spacing: 0) {
            ForEach([0, 6, 12, 18, 24], id: \.self) { hour in
                Text(String(format: "%02d", hour))
                if hour != 24 { Spacer(minLength: 0) }
            }
        }
        .font(.kern(.caption2)).monospacedDigit().foregroundStyle(Statement.dim)
        .accessibilityHidden(true)
    }
}

/// One fact in a two-column grid: its name, the figure, an optional trend and one line of context.
struct StatementTile<Trend: View>: View {
    let label: String
    let value: String
    var unit: String = ""
    var color: Color = Statement.text
    /// LOCAL PATCH 192: the line icon before the name, in the tile's colour.
    var icon: String? = nil
    let note: String
    var showsInfo = false
    var action: (() -> Void)? = nil
    @ViewBuilder var trend: () -> Trend

    var body: some View {
        if let action {
            Button { if KernSwipe.tapAllowed { action() } } label: { content }.buttonStyle(.kernPlain)
        } else {
            content
        }
    }

    /// LOCAL PATCH 192: drawn by `KernTile`, the tile of Heart, Energy and Sleep, so there is one tile in the
    /// app. The figure is in the text colour as there; the tile's colour is its icon's, or a dot before the name.
    private var content: some View {
        let tinted = color != Statement.text
        return KernTile(label: label, icon: icon, dot: icon == nil && tinted ? color : nil, tint: tinted ? color : Statement.dim,
                        value: value, unit: unit, note: note, info: showsInfo, noteLines: 2) { trend() }
    }
}

extension StatementTile where Trend == EmptyView {
    init(label: String, value: String, unit: String = "", color: Color = Statement.text, icon: String? = nil, note: String,
         showsInfo: Bool = false, action: (() -> Void)? = nil) {
        self.init(label: label, value: value, unit: unit, color: color, icon: icon, note: note, showsInfo: showsInfo,
                  action: action) { EmptyView() }
    }
}

/// The two-column grid the tiles sit in.
/// LOCAL PATCH 192: rows of two tiles of one height (`KernTileRow`); a lazy grid left a tile with a shorter
/// note shorter than its neighbour.
struct StatementTileGrid<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        _VariadicView.Tree(StatementTilePairs()) { content() }
    }
}

private struct StatementTilePairs: _VariadicView_MultiViewRoot {
    func body(children: _VariadicView.Children) -> some View {
        let all = Array(children)
        let rows = stride(from: 0, to: all.count, by: 2).map { Array(all[$0..<min($0 + 2, all.count)]) }
        return VStack(spacing: 12) {
            ForEach(rows.indices, id: \.self) { index in
                KernTileRow {
                    ForEach(rows[index]) { $0 }
                    if rows[index].count == 1 { Color.clear.frame(maxWidth: .infinity) }
                }
            }
        }
    }
}

/// A card's own heading with a short note at its trailing edge.
struct StatementCardTitle: View {
    let title: String
    var note: String? = nil
    var body: some View {
        KernEyebrow(text: title, trailing: note).padding(.bottom, 8)
    }
}

/// One day's value on a history chart, with whether the strap measured it.
struct StatementDayPoint: Identifiable {
    let id: String
    let date: Date
    let value: Double
    let strap: Bool

    private static let parser: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    static func points(_ series: [(day: String, value: Double)], strap: Bool) -> [StatementDayPoint] {
        series.compactMap { item in
            parser.date(from: item.day).map {
                StatementDayPoint(id: "\(strap ? "s" : "a")\(item.day)", date: $0, value: item.value, strap: strap)
            }
        }
    }
}

/// LOCAL PATCH 184: the three corner sizes. Cards; buttons and panes inside a card; small things (chips, badges,
/// icon squares). Drawing marks (bars, a battery) keep their own.
enum KernRadius {
    static let card: CGFloat = 26   // LOCAL PATCH 185: the Soft look's rounder cards (was 22)
    static let medium: CGFloat = 14
    static let small: CGFloat = 10
}

/// LOCAL PATCH 184: the one look for a page's action buttons. `.primary` is filled with the page's colour (the
/// accent unless the page belongs to a topic, as a workout to Effort), dark text on it; `.secondary` is a quiet
/// pane with the colour in its text. Disabled is the same button faded, never another colour.
/// LOCAL PATCH 193: only a tap fires it, never the end of a scroll or a swipe (`KernTapButton`).
struct KernButtonStyle: PrimitiveButtonStyle {
    enum Kind { case primary, secondary }
    var kind: Kind = .primary
    var tint: Color = Statement.accent
    /// A pair of actions inside a card: lower and in the smaller type.
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        KernTapButton(configuration: configuration) { label, pressed in
            KernButtonBody(label: label, pressed: pressed, kind: kind, tint: tint, compact: compact)
        }
    }
}

private struct KernButtonBody: View {
    let label: PrimitiveButtonStyleConfiguration.Label
    let pressed: Bool
    let kind: KernButtonStyle.Kind
    let tint: Color
    let compact: Bool
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: compact ? KernRadius.small : KernRadius.medium, style: .continuous)
        label
            .font(.kern(compact ? .subheadline : .body, .semibold))
            .labelStyle(.titleAndIcon)
            .lineLimit(1)
            .frame(maxWidth: .infinity, minHeight: compact ? 40 : 50)
            .padding(.horizontal, 12)
            .foregroundStyle(kind == .primary ? Statement.ground : (enabled ? tint : Statement.dim))
            .background(kind == .primary ? tint : Statement.raised, in: shape)
            .opacity(enabled ? (pressed ? 0.75 : 1) : 0.4)
            .contentShape(shape)
    }
}

extension View {
    /// LOCAL PATCH 194: more room to hit a small control, without moving anything: the label keeps its size and
    /// its place, the finger gets `by` points more on every side. For the information marks, the text links and
    /// the Test Centre's "Share", which the system's audit measured at 17 to 19 pt high.
    func kernReach(_ by: CGFloat = 12) -> some View {
        padding(by).contentShape(Rectangle()).padding(-by)
    }
}
