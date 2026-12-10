import SwiftUI
import StrandAnalytics
import StrandCore
import WhoopStore

// LOCAL PATCH (not upstream): what is left of Today's Summary page. LOCAL PATCH 263 removed the page itself
// (`KernSummaryPage`, unused since the night Home); its pulse curve is shared with Home.

/// The day's pulse on a midnight-to-midnight axis, drawn left to right.
struct KernPulseCurve: View {   // LOCAL PATCH 179: shared with the night Today
    let buckets: [HRBucket]
    let dayStart: Date
    let drawn: CGFloat
    let color: Color

    var body: some View {
        GeometryReader { proxy in
            let points = points(in: proxy.size)
            if points.count >= 2 {
                ZStack {
                    area(points, height: proxy.size.height)
                        .fill(LinearGradient(colors: [color.opacity(0.35), color.opacity(0)], startPoint: .top, endPoint: .bottom))
                        .opacity(Double(drawn))
                    line(points).trim(from: 0, to: drawn)
                        .stroke(color, style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                    if let last = points.last {
                        Circle().fill(color).frame(width: 9, height: 9).position(last).opacity(Double(drawn))
                    }
                }
            } else {
                Text("No pulse recorded yet").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .accessibilityHidden(true)
    }

    private func points(in size: CGSize) -> [CGPoint] {
        guard let low = buckets.map(\.bpm).min(), let high = buckets.map(\.bpm).max() else { return [] }
        let span = max(20, high - low)
        let start = dayStart.timeIntervalSince1970
        return buckets.map { bucket in
            let x = CGFloat((Double(bucket.ts) - start) / 86_400) * size.width
            let y = size.height - 4 - CGFloat((bucket.bpm - low) / span) * (size.height - 10)
            return CGPoint(x: min(size.width, max(0, x)), y: y)
        }
    }

    private func line(_ points: [CGPoint]) -> Path {
        var path = Path()
        path.addLines(points)
        return path
    }

    private func area(_ points: [CGPoint], height: CGFloat) -> Path {
        var path = line(points)
        if let first = points.first, let last = points.last {
            path.addLine(to: CGPoint(x: last.x, y: height))
            path.addLine(to: CGPoint(x: first.x, y: height))
            path.closeSubpath()
        }
        return path
    }
}
