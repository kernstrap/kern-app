import SwiftUI
import UIKit
import CoreText

// LOCAL PATCH 179: the night look.
//
// Dark only, Geist for every word and figure, solid cards with a hairline edge, the one card that
// matters lifted above the rest, and the topic's colour washing down from the top of a page. Since patch
// 181 it is the only look.

enum KernNight {
    /// LOCAL PATCH 181: the night look is the only look; the old Health look and its switch are gone
    /// (kept in the `kern-look-v2-health` tag).
    static let on = true

    // MARK: Fonts

    /// Puts the bundled Geist faces into the process, once, before the first view draws.
    @MainActor static func registerFonts() {
        let urls = Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? []
        for url in urls where url.lastPathComponent.hasPrefix("Geist-") {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
        applyUIKit()
    }

    /// The Geist face for a weight. Thin and ultra-light share the lightest face bundled.
    static func face(_ weight: Font.Weight) -> String {
        switch weight {
        case .ultraLight, .thin: return "Geist-ExtraLight"
        case .light: return "Geist-Light"
        case .medium: return "Geist-Medium"
        case .semibold: return "Geist-SemiBold"
        case .bold, .heavy, .black: return "Geist-Bold"
        default: return "Geist-Regular"
        }
    }

    /// The point size of each text style at the default text size; Geist then scales with Dynamic Type.
    static func size(_ style: Font.TextStyle) -> CGFloat {
        switch style {
        case .largeTitle: return 34
        case .title: return 28
        case .title2: return 22
        case .title3: return 20
        case .headline, .body: return 17
        case .callout: return 16
        case .subheadline: return 15
        case .footnote: return 13
        case .caption: return 12
        case .caption2: return 11
        default: return 17
        }
    }

    /// LOCAL PATCH 180: large figures and titles in the night look are never heavier than medium; the old
    /// look's bold heroes read as shouting next to Geist. Small text keeps its weight.
    static func figureWeight(_ weight: Font.Weight, size: CGFloat) -> Font.Weight {
        guard size >= 24 else { return weight }
        switch weight {
        case .semibold, .bold, .heavy, .black: return .medium
        default: return weight
        }
    }

    /// The weight a style carries when none is named: headline is semibold, as in the system font.
    static func defaultWeight(_ style: Font.TextStyle) -> Font.Weight {
        style == .headline ? .semibold : .regular
    }

    private static func uiFont(_ size: CGFloat, _ weight: Font.Weight, style: UIFont.TextStyle) -> UIFont {
        let base = UIFont(name: face(weight), size: size) ?? .systemFont(ofSize: size)
        return UIFontMetrics(forTextStyle: style).scaledFont(for: base)
    }

    /// Navigation titles, back buttons, the tab bar and segmented controls are UIKit's; they take Geist
    /// through their appearance proxies while the night look is on.
    @MainActor static func applyUIKit() {
        let nav = UINavigationBar.appearance()
        let tab = UITabBarItem.appearance()
        let segment = UISegmentedControl.appearance()
        if on {
            nav.titleTextAttributes = [.font: uiFont(17, .semibold, style: .headline)]
            nav.largeTitleTextAttributes = [.font: uiFont(28, .medium, style: .largeTitle)]   // LOCAL PATCH 180: as StatementHeader
            tab.setTitleTextAttributes([.font: uiFont(10, .medium, style: .caption2)], for: .normal)
            segment.setTitleTextAttributes([.font: uiFont(13, .medium, style: .footnote)], for: .normal)
        } else {
            nav.titleTextAttributes = nil
            nav.largeTitleTextAttributes = nil
            tab.setTitleTextAttributes(nil, for: .normal)
            segment.setTitleTextAttributes(nil, for: .normal)
        }
    }

    // MARK: Colours

    static func rgb(_ r: Double, _ g: Double, _ b: Double) -> UIColor {
        UIColor(red: r / 255, green: g / 255, blue: b / 255, alpha: 1)
    }

    // LOCAL PATCH 185: the Soft look's ground and cards.
    static let ground = rgb(11, 12, 16)
    static let surface = rgb(22, 25, 31)
    static let lifted = rgb(29, 33, 41)
    static let track = rgb(35, 39, 46)
    static let rule = rgb(38, 42, 49)
    static let text = rgb(243, 244, 246)
    static let dim = rgb(141, 146, 155)
    static let faint = rgb(91, 96, 104)
    static let body = rgb(195, 199, 206)

    static let sleep = rgb(140, 136, 255)
    static let charge = rgb(52, 211, 153)
    static let effort = rgb(255, 157, 60)
    static let heart = rgb(255, 90, 120)
    static let vitals = rgb(92, 207, 255)
    static let accent = rgb(122, 167, 255)
}

extension Font {
    /// A text style in Geist.
    static func kern(_ style: Font.TextStyle, _ weight: Font.Weight? = nil) -> Font {
        let size = KernNight.size(style)
        let face = KernNight.face(KernNight.figureWeight(weight ?? KernNight.defaultWeight(style), size: size))
        return .custom(face, size: size, relativeTo: style)
    }

    /// A fixed size in Geist.
    static func kern(size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        return .custom(KernNight.face(KernNight.figureWeight(weight, size: size)), fixedSize: size)
    }
}

// MARK: - Parts of the night look

extension View {
    /// The one card on a page that matters most: a shade lighter than the others, with a shadow under it,
    /// standing slightly wider than the column.
    /// LOCAL PATCH 185: in the Soft look it stays in the column, a shade lighter with a soft shadow.
    @ViewBuilder func kernLift(cornerRadius: CGFloat = KernRadius.card) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        self.background {
            KernCardFill(shape: shape, color: Color(KernNight.lifted))   // LOCAL PATCH 197: frosted over Home's sky
                .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.10), .white.opacity(0.02)],
                                                           startPoint: .top, endPoint: .bottom), lineWidth: 1))
                .shadow(color: .black.opacity(0.4), radius: 14, y: 10)
        }
    }
}

/// A card's heading: "Last night", "What shaped it", with a grey note at the trailing edge.
/// LOCAL PATCH 185: ordinary case and the text colour in the Soft look (it was small grey capitals), with the
/// topic's line icon before it where one is given.
struct KernEyebrow: View {
    let text: String
    var trailing: String? = nil
    var color: Color = Statement.text
    var icon: String? = nil
    var tint: Color = Statement.dim

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if let icon {
                Image(systemName: icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(tint)
                    .accessibilityHidden(true)
            }
            Text(text).font(.kern(.footnote, .semibold)).foregroundStyle(color).lineLimit(1)
            Spacer(minLength: 8)
            if let trailing { Text(trailing).font(.kern(.caption)).foregroundStyle(Statement.dim).lineLimit(1) }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A figure with its units in small grey beside it, medium weight and large: "7 h 21 m", "1,486 kcal".
/// `parts` alternate number and unit: ["7", "h", "21", "m"].
struct KernFigure: View {
    let parts: [String]
    var size: CGFloat = 58
    var color: Color = Statement.text

    var body: some View {
        parts.indices.reduce(Text("")) { text, index in
            let part = parts[index]
            if index % 2 == 0 {
                return text + Text(part).font(.kern(size: size, .medium)).foregroundColor(color)
                    .tracking(size >= 40 ? -0.6 : -0.2)
            }
            // Units get a real gap on both sides; the tight tracking is the figure's only.
            return text + Text("\u{2005}" + part + (index < parts.count - 1 ? "\u{2002}\u{2009}" : ""))
                .font(.kern(size: max(13, size * 0.34), .regular)).foregroundColor(Statement.dim)
        }
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .accessibilityElement(children: .combine)
    }

    /// "7 h 21 m" from minutes, split for the figure.
    static func duration(minutes: Double) -> [String] {
        let total = max(0, Int(minutes.rounded()))
        let h = total / 60, m = total % 60
        return h == 0 ? ["\(m)", "m"] : ["\(h)", "h", "\(m)", "m"]
    }
}

/// A ring with its figure inside, Today's three gauges and the Charge page's large ring.
/// LOCAL PATCH 185: the Soft look's thick ring (`KernRing`), from the colour into `colors`' second end.
struct KernGauge: View {
    /// 0 to 1 of the ring drawn; nil draws only the track.
    let fraction: Double?
    let value: String
    let color: Color
    /// The ring's two ends; the plain colour when nil.
    var colors: [Color]? = nil
    var diameter: CGFloat = 92
    var lineWidth: CGFloat = 9
    var glow = false

    var body: some View {
        KernRing(fraction: fraction, colors: colors ?? [color, color], diameter: diameter, lineWidth: lineWidth, glow: glow) {
            Text(value)
                .font(.kern(size: diameter * 0.26, .semibold))
                .monospacedDigit()
                .minimumScaleFactor(0.6)
                .lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(value)
    }
}

/// The centred head of a topic page: a coloured label, the large figure, and one line under it.
struct KernHero<Figure: View>: View {
    let label: String
    let color: Color
    let line: String?
    @ViewBuilder var figure: () -> Figure

    var body: some View {
        VStack(spacing: 6) {
            Text(label)
                .font(.kern(.footnote, .semibold))   // LOCAL PATCH 185: ordinary case
                .foregroundStyle(color)
            figure()
            if let line {
                Text(line).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
    }
}

// MARK: - The page skeleton
//
// Every topic page in the night look: the head, at most a slim notice, the page's one chart, the lifted card
// that explains the figure, one card of facts, and a "More" list whose rows open the long-tail cards.

/// The slim strip under a page's head for what only shows sometimes: not final yet, a tag to add, an
/// experiment running, an activity found.
struct KernNoticeStrip: View {
    let color: Color
    let text: String
    var action: String? = nil

    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).font(.kern(.subheadline, .medium)).foregroundStyle(Statement.text)
                .lineLimit(2).multilineTextAlignment(.leading)
            Spacer(minLength: 6)
            if let action {
                Text(action).font(.kern(.footnote, .medium)).foregroundStyle(Statement.accent).lineLimit(1)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// A row of a "More" list: tinted icon, title, today's value, chevron.
struct KernMoreRow: View {
    let icon: String
    let color: Color
    let title: String
    var detail: String? = nil
    var value: String? = nil

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(color)
                .frame(width: 28, height: 28)
                .background(color.opacity(0.18), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.kern(.body)).foregroundStyle(Statement.text)
                if let detail { Text(detail).font(.kern(.caption)).foregroundStyle(Statement.dim) }
            }
            Spacer(minLength: 8)
            if let value { Text(value).font(.kern(.subheadline, .medium)).monospacedDigit().foregroundStyle(Statement.body).lineLimit(1) }
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Statement.faint)
        }
        .padding(.vertical, 10)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

/// The card that holds a page's "More" rows, a hairline between each.
struct KernMoreList<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        StatementCard {
            _VariadicView.Tree(KernMoreLayout()) { content() }
                .padding(.vertical, -6)
        }
    }
}

private struct KernMoreLayout: _VariadicView_MultiViewRoot {
    func body(children: _VariadicView.Children) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(children.enumerated()), id: \.element.id) { index, child in
                if index > 0 { Rectangle().fill(Statement.rule).frame(height: 1).padding(.leading, 40) }
                child
            }
        }
    }
}

/// A page opened from a "More" row: its own title and scroll, never the embedded form of its parent.
struct KernSubPage<Content: View>: View {
    let title: String
    var subtitle: String = ""
    @ViewBuilder var content: () -> Content

    var body: some View {
        StatementScreen {
            StatementHeader(title: title, subtitle: subtitle)
            content()
        }
        .environment(\.statementEmbedded, false)
        .navigationBarTitleDisplayMode(.inline)
    }
}
