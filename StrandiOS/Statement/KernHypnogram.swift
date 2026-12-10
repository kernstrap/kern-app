import SwiftUI
import StrandDesign

// LOCAL PATCH (not upstream): the night's stages, drawn by hand.
//
// Swift Charts could not draw this the way Apple's Health does: a short stage came out as a pill wider
// than its time, the joins sat beside the blocks they join, and the chart could not be read with a
// finger. Here every block is exactly as wide as its time (two points at the least, centred on it),
// every join is one line at the moment one stage hands over to the next, the hours are marked along the
// bottom, and dragging across the chart reads out the time and stage under the finger.
struct KernHypnogram: View {
    let intervals: [SleepInterval]
    /// What the intervals' seconds count from.
    let bed: Date
    let from: Date
    let to: Date
    /// The moment marked as "already awake", set by a tap.
    @Binding var picked: Date?
    /// A tap closer than this to the start does not mark anything.
    var tapLeadSeconds: TimeInterval = 600
    /// LOCAL PATCH: when the strap alarm fired, drawn as a line when it falls inside the chart.
    var alarm: Date? = nil
    /// LOCAL PATCH: the strap's movement per epoch, counted from `bed` (`Night.motionEpochs`).
    var motion: [Double] = []
    var epochSeconds: TimeInterval = 30
    /// LOCAL PATCH 191: the card's heading, drawn in the readout line.
    var heading: String? = nil

    @State private var scrub: Date?

    private static let lanes: [SleepStage] = [.awake, .rem, .light, .deep]
    private static let lane: CGFloat = 34
    private static let block: CGFloat = 18
    private static let join: CGFloat = 2
    private static let axis: CGFloat = 20
    private static let names: CGFloat = 44

    private var span: TimeInterval { max(60, to.timeIntervalSince(from)) }

    private func laneCentre(_ stage: SleepStage) -> CGFloat {
        CGFloat(Self.lanes.firstIndex(of: stage) ?? 0) * Self.lane + Self.lane / 2
    }

    private func stage(at date: Date) -> SleepStage? {
        let offset = date.timeIntervalSince(bed)
        return intervals.first { offset >= $0.start && offset < $0.end }?.stage
    }

    /// Whole hours inside the night, thinned so the labels never touch.
    private func hours(width: CGFloat) -> [Date] {
        let calendar = Calendar.current
        guard var hour = calendar.dateInterval(of: .hour, for: from)?.end else { return [] }
        var all: [Date] = []
        while hour < to {
            all.append(hour)
            hour = hour.addingTimeInterval(3_600)
        }
        let room = max(1, Int(width / 56))
        let step = max(1, Int((Double(all.count) / Double(room)).rounded(.up)))
        return all.enumerated().filter { $0.offset % step == 0 }.map(\.element)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: heading == nil ? 8 : 10) {
            readout
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Self.lanes, id: \.self) { stage in
                        // LOCAL PATCH 195: at a larger text size "Awake" read "Awa…" in the fixed column.
                        Text(Statement.stageName(stage)).font(.kern(.caption)).foregroundStyle(Statement.dim)
                            .lineLimit(1).minimumScaleFactor(0.6)
                            .frame(width: Self.names, height: Self.lane, alignment: .leading)
                    }
                }
                GeometryReader { geo in
                    let width = geo.size.width
                    Canvas { context, size in draw(&context, size: size) }
                        .contentShape(Rectangle())
                        // LOCAL PATCH 193: a sideways drag reads a time; an up-and-down one scrolls the page
                        // (`kernScrub`). The SwiftUI drag that was here kept the page from scrolling.
                        .kernScrub { place in scrub = place.map { date(atX: $0.x, width: width) } }
                        .onTapGesture { location in
                            let date = date(atX: location.x, width: width)
                            if date > from.addingTimeInterval(tapLeadSeconds), date < to { picked = date }
                        }
                }
                .frame(height: Self.lane * CGFloat(Self.lanes.count) + Self.axis)
            }
            if motion.count >= 2 {
                HStack(alignment: .center, spacing: 8) {
                    Text("Moving").font(.kern(.caption)).foregroundStyle(Statement.dim)
                        .lineLimit(1).minimumScaleFactor(0.6)   // was "Movi / ng" on two lines at a larger size
                        .frame(width: Self.names, alignment: .leading)
                    Canvas { context, size in drawMotion(&context, size: size) }
                        .frame(height: 30)
                        .accessibilityLabel("Movement through the night")
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Sleep stages from \(Statement.clock(from)) to \(Statement.clock(to))")
    }

    /// The time and stage under the finger, or what the chart covers when nothing is being read.
    /// LOCAL PATCH 191: with a `heading` this line is the card's heading (the page's head already gives when
    /// the night began and ended), and the time under the finger stands at its trailing edge.
    private var readout: some View {
        HStack(spacing: 6) {
            if let heading {
                Image(systemName: "moon").font(.system(size: 12, weight: .semibold)).foregroundStyle(Statement.sleep)
                Text(heading).font(.kern(.footnote, .semibold)).lineLimit(1)
                Spacer(minLength: 8)
                if let scrub {
                    if let stage = stage(at: scrub) {
                        Circle().fill(Statement.stage(stage)).frame(width: 8, height: 8)
                        Text(Statement.stageName(stage)).font(.kern(.caption))
                    }
                    Text(Statement.clock(scrub)).font(.kern(.caption, .semibold)).monospacedDigit()
                } else {
                    Text("Drag to read a time").font(.kern(.caption)).foregroundStyle(Statement.dim)
                }
            } else {
                if let scrub {
                    Text(Statement.clock(scrub)).font(.kern(.subheadline, .semibold)).monospacedDigit()
                    if let stage = stage(at: scrub) {
                        Circle().fill(Statement.stage(stage)).frame(width: 8, height: 8)
                        Text(Statement.stageName(stage)).font(.kern(.subheadline))
                    }
                } else {
                    Text("\(Statement.clock(from)) – \(Statement.clock(to))")
                        .font(.kern(.subheadline, .semibold)).monospacedDigit()
                    Text("Drag to read a time").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                }
                Spacer(minLength: 0)
            }
        }
        .frame(height: 20)
    }

    private func date(atX x: CGFloat, width: CGFloat) -> Date {
        from.addingTimeInterval(span * Double(max(0, min(width, x)) / max(1, width)))
    }

    private func x(_ date: Date, width: CGFloat) -> CGFloat {
        CGFloat(date.timeIntervalSince(from) / span) * width
    }

    private func draw(_ context: inout GraphicsContext, size: CGSize) {
        let width = size.width
        let plot = Self.lane * CGFloat(Self.lanes.count)

        // The rows, and the hours.
        for row in 1..<Self.lanes.count {
            let y = CGFloat(row) * Self.lane
            context.stroke(Path { $0.move(to: CGPoint(x: 0, y: y)); $0.addLine(to: CGPoint(x: width, y: y)) },
                           with: .color(Statement.rule.opacity(0.6)), lineWidth: 0.5)
        }
        for hour in hours(width: width) {
            let at = x(hour, width: width)
            context.stroke(Path { $0.move(to: CGPoint(x: at, y: 0)); $0.addLine(to: CGPoint(x: at, y: plot + 4)) },
                           with: .color(Statement.rule.opacity(0.6)), style: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
            let label = context.resolve(Text(Statement.clock(hour)).font(.kern(.caption2)).monospacedDigit()
                .foregroundColor(Statement.dim))
            let half = label.measure(in: size).width / 2
            context.draw(label, at: CGPoint(x: min(width - half, max(half, at)), y: plot + Self.axis / 2 + 3))
        }

        let sorted = intervals.sorted { $0.start < $1.start }
        func edge(_ seconds: TimeInterval) -> CGFloat { x(bed.addingTimeInterval(seconds), width: width) }

        // Joins first, so the blocks sit on top of their ends.
        for (index, item) in sorted.enumerated() where index + 1 < sorted.count {
            let next = sorted[index + 1]
            guard next.stage != item.stage, next.start - item.end <= 90 else { continue }
            let at = edge((item.end + next.start) / 2)
            let a = laneCentre(item.stage), b = laneCentre(next.stage)
            let upper = a < b ? item.stage : next.stage, lower = a < b ? next.stage : item.stage
            let line = Path { $0.move(to: CGPoint(x: at, y: min(a, b))); $0.addLine(to: CGPoint(x: at, y: max(a, b))) }
            context.stroke(line, with: .linearGradient(
                Gradient(colors: [Statement.stage(upper), Statement.stage(lower)]),
                startPoint: CGPoint(x: at, y: min(a, b)), endPoint: CGPoint(x: at, y: max(a, b))),
                lineWidth: Self.join)
        }
        for item in sorted {
            let left = edge(item.start), right = edge(item.end)
            let wide = max(Self.join, right - left)
            let rect = CGRect(x: (left + right) / 2 - wide / 2, y: laneCentre(item.stage) - Self.block / 2,
                              width: wide, height: Self.block)
            context.fill(Path(roundedRect: rect, cornerRadius: min(4, wide / 2), style: .continuous),
                         with: .color(Statement.stage(item.stage)))
        }

        // LOCAL PATCH: the strap alarm.
        if let alarm, alarm >= from, alarm <= to {
            let at = x(alarm, width: width)
            context.stroke(Path { $0.move(to: CGPoint(x: at, y: 0)); $0.addLine(to: CGPoint(x: at, y: plot)) },
                           with: .color(Statement.dim), style: StrokeStyle(lineWidth: 1.2, dash: [3, 2]))
            let label = context.resolve(Text("alarm").font(.kern(.caption2, .semibold)).foregroundColor(Statement.dim))
            let w = label.measure(in: size).width
            context.draw(label, at: CGPoint(x: at - w / 2 - 3 >= 0 ? at - w / 2 - 3 : at + w / 2 + 3, y: 8))
        }

        // The moment marked awake, and the finger.
        for (date, weight) in [(picked, 1.5), (scrub, 1.0)] {
            guard let date, date >= from, date <= to else { continue }
            let at = x(date, width: width)
            context.stroke(Path { $0.move(to: CGPoint(x: at, y: 0)); $0.addLine(to: CGPoint(x: at, y: plot)) },
                           with: .color(Statement.text), lineWidth: weight)
        }
    }

    /// LOCAL PATCH: movement in five-minute columns on the same time axis as the stages. Heights are against
    /// the night's own still floor, on a log scale, so a turn over and getting up both show without one
    /// flattening the rest. Still columns are pale, moving ones full.
    private func drawMotion(_ context: inout GraphicsContext, size: CGSize) {
        let perBin = max(1, Int((300 / epochSeconds).rounded()))
        var bins: [(start: Date, value: Double)] = []
        var index = 0
        while index < motion.count {
            let slice = motion[index..<min(motion.count, index + perBin)].filter { $0.isFinite && $0 >= 0 }
            if !slice.isEmpty {
                bins.append((bed.addingTimeInterval(Double(index) * epochSeconds), slice.reduce(0, +) / Double(slice.count)))
            }
            index += perBin
        }
        let shown = bins.filter { $0.start >= from.addingTimeInterval(-300) && $0.start < to }
        let positive = shown.map(\.value).filter { $0 > 0 }.sorted()
        guard let top = positive.last, !positive.isEmpty else { return }
        let floor = max(positive[positive.count / 10], top / 1000)
        let scale = log2(top / floor + 1)
        let width = size.width
        let binWidth = max(1.5, CGFloat(300 / span) * width - 1)
        for bin in shown {
            let left = x(bin.start, width: width)
            guard left + binWidth > 0, left < width else { continue }
            let share = scale > 0 ? log2(bin.value / floor + 1) / scale : 0
            let height = max(2, CGFloat(share) * size.height)
            let rect = CGRect(x: max(0, left), y: size.height - height, width: binWidth, height: height)
            let moving = bin.value >= floor * 1.5
            context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(Statement.sleep.opacity(moving ? 1 : 0.3)))
        }
    }
}
