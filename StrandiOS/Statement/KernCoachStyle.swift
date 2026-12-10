import SwiftUI
import StrandDesign

// LOCAL PATCH 116 (not upstream): Kern's look for the AI Coach's settings pages without rewriting them.
// The coach's settings, goal, journey, action and info files each declare, on iOS
// only, file-private aliases that point the design-system names they use (StrandPalette, StrandFont,
// NoopCard, StatePill, NoopButton, NoopButtonStyle) at the stand-ins below. A file-private declaration
// shadows the imported StrandDesign one inside that file and nowhere else, so every control, call,
// binding and confirmation in those files stays exactly as upstream wrote it; only the colours, type,
// cards, pills and buttons change. The rest of the app is untouched.

enum KernCoachPalette {
    static var accent: Color { Statement.accent }
    static var hairline: Color { Statement.rule }
    static var recovery000: Color { Statement.heart }
    static var chargeColor: Color { Statement.good }
    static var statusCritical: Color { Statement.heart }
    static var statusPositive: Color { Statement.good }
    static var statusWarning: Color { Statement.energy }
    static var statusWarningForeground: Color { Statement.energy }
    static var surfaceBase: Color { Statement.ground }
    static var surfaceInset: Color { Statement.raised }
    static var textPrimary: Color { Statement.text }
    static var textSecondary: Color { Statement.dim }
    static var textTertiary: Color { Statement.dim.opacity(0.8) }
    // LOCAL PATCH 120: for the workout span picker.
    static var effortColor: Color { Statement.energy }
    static var effortGradient: Gradient { Gradient(colors: [Statement.energy.opacity(0.5), Statement.energy]) }
    // LOCAL PATCH 216: the chat's own tokens (CoachView, CoachHistoryView, CoachPlanView take these aliases too).
    static var surfaceOverlay: Color { Statement.surface }
    static var focusRing: Color { Statement.accent.opacity(0.7) }
    static var goldDeepText: Color { Statement.ground }
}

// LOCAL PATCH 216: Kern's typeface (Geist, `Font.kern`) for every coach screen; it was the system font.
enum KernCoachFont {
    static var body: Font { .kern(.body) }
    static var subhead: Font { .kern(.subheadline) }
    static var headline: Font { .kern(.headline, .semibold) }
    static var title2: Font { .kern(.title2, .semibold) }
    static var footnote: Font { .kern(.footnote) }
    static var caption: Font { .kern(.caption) }
    static var captionNumber: Font { .kern(.caption).monospacedDigit() }
}

/// NoopCard's initialiser, drawn as a Kern pane. A tint becomes a thin rim in that colour.
struct KernCoachCard<Content: View>: View {
    private let padding: CGFloat
    private let tint: Color?
    @ViewBuilder private let content: () -> Content

    init(padding: CGFloat = 14, tint: Color? = nil, cornerRadius: CGFloat = 24, kind: NoopCardKind? = nil,
         @ViewBuilder content: @escaping () -> Content) {
        self.padding = padding; self.tint = tint; self.content = content
    }

    var body: some View {
        content()
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .kernPane()
            .overlay {
                if let tint {
                    RoundedRectangle(cornerRadius: KernRadius.card, style: .continuous).strokeBorder(tint.opacity(0.45), lineWidth: 1)   // LOCAL PATCH 184: shared size
                }
            }
    }
}

/// StatePill's initialiser in Kern's colours.
struct KernCoachPill: View {
    let title: LocalizedStringKey
    let tone: StrandTone
    let showsDot: Bool

    init(_ title: LocalizedStringKey, tone: StrandTone = .neutral, showsDot: Bool = true, pulsing: Bool = false) {
        self.title = title; self.tone = tone; self.showsDot = showsDot
    }

    private var color: Color {
        switch tone {
        case .accent: return Statement.accent
        case .positive: return Statement.good
        case .warning: return Statement.energy
        case .critical: return Statement.heart
        default: return Statement.dim
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            if showsDot { Circle().fill(color).frame(width: 6, height: 6) }
            Text(title).font(.kern(.footnote, .semibold)).foregroundStyle(Statement.text).lineLimit(1)
        }
        .padding(.horizontal, 10).frame(minHeight: 26)
        .background(color.opacity(0.16), in: Capsule())
    }
}

/// NoopButtonStyle's initialiser in Kern's look: a filled accent capsule for primary, raised otherwise.
struct KernCoachButtonStyle: ButtonStyle {
    let kind: NoopButtonKind
    let fullWidth: Bool

    init(_ kind: NoopButtonKind = .primary, fullWidth: Bool = false, multiline: Bool = false) {
        self.kind = kind; self.fullWidth = fullWidth
    }

    func makeBody(configuration: Configuration) -> some View {
        let primary = kind == .primary
        let destructive = kind == .destructive
        configuration.label
            .font(.kern(.subheadline, .semibold))
            .foregroundStyle(primary ? Color.black : destructive ? Statement.heart : Statement.text)
            .padding(.horizontal, 14).frame(minHeight: 36)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .background(primary ? Statement.accent : Statement.raised, in: Capsule())
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// NoopButton's initialiser on KernCoachButtonStyle.
struct KernCoachButton: View {
    private let title: LocalizedStringKey
    private let systemImage: String?
    private let kind: NoopButtonKind
    private let fullWidth: Bool
    private let action: () -> Void

    init(_ title: LocalizedStringKey, systemImage: String? = nil, kind: NoopButtonKind = .primary,
         fullWidth: Bool = false, multiline: Bool = false, action: @escaping () -> Void) {
        self.title = title; self.systemImage = systemImage; self.kind = kind
        self.fullWidth = fullWidth; self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let systemImage { Image(systemName: systemImage) }
                Text(title)
            }
        }
        .buttonStyle(KernCoachButtonStyle(kind, fullWidth: fullWidth))
    }
}
