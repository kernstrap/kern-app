import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandCore

// LOCAL PATCH: the Health look for the Statement layer. A row of summary chips, one large figure
// per topic, a headline in plain words, then cards.

/// The topics Today pages between.
enum HealthTopic: String, CaseIterable, Identifiable {
    case sleep, energy, heart, vitals, charge, health   // LOCAL PATCH 254: health, the merged page
    var id: String { rawValue }

    var title: String {
        switch self {
        case .sleep: return "Sleep"
        case .energy: return "Energy"
        case .heart: return "Heart"
        case .vitals: return "Vitals"
        case .charge: return "Charge"
        case .health: return "Health"
        }
    }

    var symbol: String {
        switch self {
        case .sleep: return "moon.fill"
        case .energy: return "flame.fill"
        case .heart: return "heart.fill"
        case .vitals: return "waveform.path.ecg"
        case .charge: return "bolt.fill"
        case .health: return "heart.text.square.fill"
        }
    }

    var color: Color {
        switch self {
        case .sleep: return Statement.sleep
        case .energy: return Statement.energy
        case .heart: return Statement.heart
        case .vitals: return Statement.vitals
        case .charge: return Statement.good
        case .health: return Statement.heart
        }
    }
}

/// The headline and the sentence under it. Written by rule from the day's own figures; nothing here
/// claims a trend the data cannot support.
enum HealthHeadline {
    static func vitals(_ day: StatementDay) -> (title: String, lede: String) {
        let measured = day.vitals.filter { $0.value != nil }
        guard !measured.isEmpty else {
            return ("No Vitals Yet", "They appear after a night the strap has synced.")
        }
        let personal = measured.contains { $0.banding.basis == .personal }
        if personal {
            return ("\(measured.count) Vitals Measured Last Night", "Each one is judged against your own range.")
        }
        return ("Learning Your Baseline",
                "\(measured.count) vitals were measured last night. Until the strap has \(Baselines.minNightsTrust) "
                + "nights of its own, they are shown without a verdict.")
    }
}

/// One summary chip in the row at the top of Today.
struct HealthChip<Icon: View>: View {
    let label: String
    let value: String
    let selected: Bool
    @ViewBuilder var icon: () -> Icon

    var body: some View {
        HStack(spacing: 8) {
            icon().frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 0) {
                Text(label).font(.kern(.caption)).foregroundStyle(Statement.dim)
                Text(value).font(.kern(.footnote, .semibold)).monospacedDigit().foregroundStyle(Statement.text)
            }
            .lineLimit(1)
        }
        .padding(.leading, 8).padding(.trailing, 12)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .kernGlass(cornerRadius: KernRadius.medium, interactive: true)   // LOCAL PATCH 184: shared size
        .overlay(RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous)   // LOCAL PATCH 184: shared size
            .strokeBorder(Statement.text.opacity(selected ? 0.55 : 0), lineWidth: 1.5))
        .opacity(selected ? 1 : 0.78)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// A filled disc carrying a symbol, for a chip.
struct HealthChipSymbol: View {
    let symbol: String
    let color: Color
    var body: some View {
        Circle().fill(color)
            .overlay(Image(systemName: symbol).font(.kern(.caption, .bold)).foregroundStyle(.white))
    }
}

/// A small score ring with its figure inside, for a chip.
struct HealthChipRing: View {
    let value: Double?
    let color: Color
    var body: some View {
        ZStack {
            Circle().stroke(Statement.raised, lineWidth: 3.5)
            Circle().trim(from: 0, to: CGFloat(min(1, max(0, (value ?? 0) / 100))))
                .stroke(color, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text(value.map { String(Int($0.rounded())) } ?? "–")
                .font(.kern(size: 10, .bold)).monospacedDigit().foregroundStyle(Statement.text)
        }
        .padding(2)
    }
}

// MARK: - Loading

/// What a page shows until its day has loaded: the shape of the page in quiet blocks, so the
/// figures arrive into place instead of appearing out of nothing.
/// LOCAL PATCH 187: the 196 pt ring of the old Health look is gone. The blocks are the Soft look's cards, with
/// the three small rings on Today (`rings`), and they only come up when a load takes longer than a blink, so a
/// quick one goes from the ground straight to the page.
struct HealthSkeleton: View {
    /// Today's shape: the card with the three rings first.
    var rings = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if rings {
                HStack(spacing: 0) {
                    ForEach(0..<3, id: \.self) { _ in
                        KernRing(fraction: nil, colors: [Statement.raised], diameter: 92, lineWidth: 9) { EmptyView() }
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, 6).padding(.top, 16).padding(.bottom, 54)
                .background(RoundedRectangle(cornerRadius: KernRadius.card, style: .continuous).fill(Statement.surface))
                block(height: 128)
                block(height: 54)
            } else {
                block(height: 300)
            }
            HStack(spacing: 12) { block(height: 150); block(height: 150) }
            block(height: 170)
        }
        .opacity(shown ? 1 : 0)
        .onAppear {
            if reduceMotion { shown = true } else { withAnimation(.easeIn(duration: 0.25).delay(0.3)) { shown = true } }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading")
    }

    private func block(height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: KernRadius.card, style: .continuous).fill(Statement.surface)   // LOCAL PATCH 184: shared size
            .frame(maxWidth: .infinity).frame(height: height)
    }
}

// MARK: - Heroes

/// Vitals: how many were measured last night, one segment each.
struct HealthVitalsHero: View {
    let measured: Int
    let total: Int

    var body: some View {
        let count = max(total, 1)
        ZStack {
            KernDraw { drawn in
                ForEach(0..<count, id: \.self) { index in
                    let span = 1.0 / Double(count)
                    let from = CGFloat(Double(index) * span + 0.012), to = CGFloat(Double(index + 1) * span - 0.012)
                    Circle().trim(from: min(from, drawn), to: min(to, drawn))
                        .stroke(index < measured ? Statement.vitals : Statement.raised,
                                style: StrokeStyle(lineWidth: 22, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
            }
            VStack(spacing: 0) {
                Text("\(measured)").font(.kern(size: 64, .bold)).monospacedDigit()
                    .foregroundStyle(Statement.vitals)
                Text("OF \(total) MEASURED").font(.kern(.caption, .semibold)).kerning(1).foregroundStyle(Statement.dim)
            }
        }
        .frame(width: 196, height: 196)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(measured) of \(total) vitals measured last night")
    }
}
