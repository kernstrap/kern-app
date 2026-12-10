import SwiftUI
import HealthKit
import StrandAnalytics
import StrandDesign
import WhoopProtocol
import WhoopStore

// LOCAL PATCH 216 (not upstream): the ECG pages, Mi Band and "Values by source" as Kern pages.
//
// They replace, with the same data, the same calls and the same controller, upstream's
// `EcgReadingDetailView` (a saved strap reading), `AppleWatchEcgDetailView` (an Apple Watch ECG beside the
// nearest strap reading), `EcgReadingSheet` (taking a reading), `XiaomiBandView` (the Mi Fitness import) and
// `FusedRecordHost` (today's values with the source each one came from). Those were original pages shown on
// Kern's ground (`kernForm`). The ECG drawing keeps upstream's paper (`EcgPaper`: 25 mm/s, 10 mm/mV) and its
// layout (`EcgPrintout.layout`); only the colours are Kern's. Nothing sent to the strap changes: the sheet
// calls `begin`, `retry`, `cancel` and `reset` exactly where upstream's did.

// MARK: - ECG parts

/// Kern's colour for the strap's category (upstream's `EcgCategoryText.tint`, in Kern's tokens).
enum KernEcgTint {
    static func of(_ raw: String) -> Color {
        switch EcgCategory(rawValue: raw) {
        case .sinusRhythm: return Statement.good
        case .possibleAfib, .afibHighHeartRate: return Statement.heart
        case .lowHeartRate, .highHeartRate, .highHeartRateNoAfib: return KernSoft.amber
        default: return Statement.dim
        }
    }
}

/// The ECG paper in Kern's colours: a faint heart-red grid and the trace in the text colour.
private struct KernEcgInk {
    let paper: EcgPaper

    func grid(in context: inout GraphicsContext, size: CGSize) {
        var minor = Path()
        var major = Path()
        var index = 0
        var x: CGFloat = 0
        while x <= size.width + 0.5 {
            if index % 5 == 0 { major.move(to: CGPoint(x: x, y: 0)); major.addLine(to: CGPoint(x: x, y: size.height)) }
            else { minor.move(to: CGPoint(x: x, y: 0)); minor.addLine(to: CGPoint(x: x, y: size.height)) }
            index += 1
            x += paper.pointsPerMillimeter
        }
        index = 0
        var y: CGFloat = 0
        while y <= size.height + 0.5 {
            if index % 5 == 0 { major.move(to: CGPoint(x: 0, y: y)); major.addLine(to: CGPoint(x: size.width, y: y)) }
            else { minor.move(to: CGPoint(x: 0, y: y)); minor.addLine(to: CGPoint(x: size.width, y: y)) }
            index += 1
            y += paper.pointsPerMillimeter
        }
        context.stroke(minor, with: .color(Statement.heart.opacity(0.10)), lineWidth: 0.5)
        context.stroke(major, with: .color(Statement.heart.opacity(0.22)), lineWidth: 0.75)
    }

    func trace(_ samples: ArraySlice<Double?>, in context: inout GraphicsContext, originX: CGFloat, baselineY: CGFloat) {
        var path = Path()
        var penDown = false
        for (i, sample) in samples.enumerated() {
            guard let sample else { penDown = false; continue }
            let point = CGPoint(x: originX + CGFloat(i) * paper.pointsPerSample, y: baselineY - paper.offset(microvolts: sample))
            if penDown { path.addLine(to: point) } else { path.move(to: point); penDown = true }
        }
        context.stroke(path, with: .color(Statement.text),
                       style: StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round))
    }
}

/// A saved reading as a printout: whole seconds per row on one sheet (upstream's `EcgPrintout`).
struct KernEcgPrintout: View {
    let samples: [Int16?]
    var rowMillimeters: CGFloat = 20
    @State private var width: CGFloat = 0

    var body: some View {
        let layout = EcgPrintout.layout(width: width, sampleCount: samples.count)
        let ink = KernEcgInk(paper: EcgPaper(pointsPerMillimeter: layout.paper))
        let rowHeight = rowMillimeters * layout.paper
        Canvas { context, size in
            ink.grid(in: &context, size: size)
            let signal = EcgSignal.centered(samples)
            let perRow = layout.secondsPerRow * EcgPaper.sampleRate
            for row in 0..<layout.rows {
                let lo = row * perRow
                let hi = min(signal.count, lo + perRow)
                guard lo < hi else { break }
                let top = CGFloat(row) * rowHeight
                ink.trace(signal[lo..<hi], in: &context, originX: 0, baselineY: top + rowHeight / 2)
                let label = Text("\(row * layout.secondsPerRow) s").font(.kern(.caption2)).foregroundColor(Statement.dim)
                context.draw(label, at: CGPoint(x: 4, y: top + 4), anchor: .topLeading)
            }
        }
        .frame(height: width > 0 ? CGFloat(layout.rows) * rowHeight : 160)
        .frame(maxWidth: .infinity)
        .background(GeometryReader { proxy in
            Color.clear
                .onAppear { width = proxy.size.width }
                .onChange(of: proxy.size.width) { _, new in width = new }
        })
        .background(Statement.raised.opacity(0.5))
        .clipShape(RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous))
        .accessibilityLabel(Text("ECG trace"))
    }
}

/// The live sweep while a reading runs (upstream's `EcgLiveStrip`).
private struct KernEcgLiveStrip: View {
    let samples: [Int16]
    var heightMillimeters: CGFloat = 30
    private var paper: EcgPaper { EcgPaper(pointsPerMillimeter: EcgPaper.targetPointsPerMillimeter) }

    var body: some View {
        let ink = KernEcgInk(paper: paper)
        Canvas { context, size in
            ink.grid(in: &context, size: size)
            let visible = Int(size.width / paper.pointsPerSample)
            let shown = EcgSignal.centered(samples.map { Optional($0) }).suffix(visible)
            let originX = size.width - CGFloat(shown.count) * paper.pointsPerSample
            ink.trace(shown, in: &context, originX: originX, baselineY: size.height / 2)
        }
        .frame(height: heightMillimeters * paper.pointsPerMillimeter)
        .background(Statement.raised.opacity(0.5))
        .clipShape(RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous))
        .accessibilityLabel(Text("Live ECG trace"))
    }
}

/// The median beat with the measuring points (upstream's `EcgAverageBeatView`).
private struct KernEcgAverageBeat: View {
    let template: [Double]
    let rIndex: Int
    let fiducials: EcgAnalysis.Fiducials?
    @State private var width: CGFloat = 0

    private var spanMillimeters: CGFloat {
        CGFloat(template.count) / CGFloat(EcgPaper.sampleRate) * EcgPaper.millimetersPerSecond
    }

    private var range: (top: Double, bottom: Double) {
        let hi = (template.max() ?? 0) / 1000, lo = (template.min() ?? 0) / 1000
        return ((max(0.5, hi * 1.15) * 2).rounded(.up) / 2, (max(0.5, -lo * 1.15) * 2).rounded(.up) / 2)
    }

    var body: some View {
        let ppm = width > 0 ? width / spanMillimeters : 1
        let paper = EcgPaper(pointsPerMillimeter: ppm)
        let ink = KernEcgInk(paper: paper)
        let height = CGFloat(range.top + range.bottom) * EcgPaper.millimetersPerMillivolt * ppm
        Canvas { context, size in
            ink.grid(in: &context, size: size)
            let baseline = CGFloat(range.top) * EcgPaper.millimetersPerMillivolt * ppm
            ink.trace(template.map { Optional($0) }[...], in: &context, originX: 0, baselineY: baseline)
            guard let f = fiducials else { return }
            let marks: [(String, Double?)] = [("P", f.pOnsetMs), ("Q", f.qrsOnsetMs), ("J", f.jPointMs), ("T", f.tEndMs)]
            for (label, ms) in marks {
                guard let ms else { continue }
                let x = (CGFloat(rIndex) + CGFloat(ms) / 1000 * CGFloat(EcgPaper.sampleRate)) * paper.pointsPerSample
                var line = Path()
                line.move(to: CGPoint(x: x, y: 16))
                line.addLine(to: CGPoint(x: x, y: size.height))
                context.stroke(line, with: .color(Statement.accent), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                context.draw(Text(verbatim: label).font(.kern(.caption2, .semibold)).foregroundColor(Statement.accent),
                             at: CGPoint(x: x, y: 4), anchor: .top)
            }
        }
        .frame(height: width > 0 ? height : 160)
        .frame(maxWidth: .infinity)
        .background(GeometryReader { proxy in
            Color.clear
                .onAppear { width = proxy.size.width }
                .onChange(of: proxy.size.width) { _, new in width = new }
        })
        .background(Statement.raised.opacity(0.5))
        .clipShape(RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous))
        .accessibilityLabel(Text("Average beat"))
    }
}

/// Three figures side by side in a card, each over its name.
private struct KernEcgTrio: View {
    let items: [(label: LocalizedStringKey, value: String, unit: String)]

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            ForEach(items.indices, id: \.self) { index in
                VStack(alignment: .leading, spacing: 2) {
                    Text(items[index].label).font(.kern(.caption)).foregroundStyle(Statement.dim)
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(verbatim: items[index].value).font(.kern(.title3, .semibold)).monospacedDigit()
                            .contentTransition(.numericText())
                        if !items[index].unit.isEmpty {
                            Text(verbatim: items[index].unit).font(.kern(.caption)).foregroundStyle(Statement.dim)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.vertical, 6)
    }
}

/// The category, the time and the three numbers the strap gave (upstream's `EcgResultHeader`).
private struct KernEcgResultCard: View {
    let reading: EcgReadingRow

    var body: some View {
        StatementCard(lifted: true) {
            Label { Text(EcgCategoryText.title(reading.category)) } icon: { Image(systemName: "waveform.path.ecg") }
                .font(.kern(.title3, .semibold)).foregroundStyle(KernEcgTint.of(reading.category))
            Text(Date(timeIntervalSince1970: TimeInterval(reading.startTs)),
                 format: .dateTime.weekday(.wide).day().month(.wide).hour().minute())
                .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.top, 2).padding(.bottom, 10)
            KernEcgTrio(items: [
                ("Heart rate", reading.averageHr.map(String.init) ?? "–", "bpm"),
                ("HRV", reading.variabilityRaw.map(String.init) ?? "–", "ms"),
                ("Length", "\(reading.sampleCount / EcgPaper.sampleRate)", "s"),
            ])
        }
    }
}

/// Rhythm, variability, the average beat and its intervals, measured from the samples on display
/// (upstream's `EcgMeasurementsSection`: same analysis, same recompute key).
private struct KernEcgMeasurements: View {
    let readingId: String
    let samples: [Int16?]
    var fromStrap = true
    @State private var result: (key: String, analysis: EcgAnalysis.Result?)?

    private var key: String { "\(readingId)#\(samples.count)" }

    var body: some View {
        Group {
            if let result, result.key == key {
                if let analysis = result.analysis {
                    measurements(analysis)
                } else {
                    KernSettingsNote(text: String(localized: "Too few clear beats to measure this reading."))
                }
            } else if !samples.isEmpty {
                Color.clear
                    .frame(height: 0)
                    .task(id: key) {
                        let key = key
                        let input = samples
                        let cutoff = fromStrap ? EcgAnalysis.strapHighPassHz : nil
                        let analysis = await Task.detached(priority: .userInitiated) {
                            EcgAnalysis.analyze(input, compensatingHighPassHz: cutoff)
                        }.value
                        guard !Task.isCancelled else { return }
                        result = (key, analysis)
                    }
            }
        }
    }

    @ViewBuilder private func measurements(_ a: EcgAnalysis.Result) -> some View {
        StatementSectionLabel(text: String(localized: "Rhythm"))
        StatementCard {
            KernEcgTrio(items: [
                ("Average", "\(Int(a.meanHeartRate.rounded()))", "bpm"),
                ("Lowest", "\(Int(a.minHeartRate.rounded()))", "bpm"),
                ("Highest", "\(Int(a.maxHeartRate.rounded()))", "bpm"),
            ])
            StatementRule().padding(.vertical, 6)
            Group {
                if a.irregularBeats == 0 {
                    Text("No irregular beats in this reading.")
                } else {
                    Text("Irregular beats: \(a.irregularBeats)")
                }
            }
            .font(.kern(.subheadline)).foregroundStyle(Statement.dim).padding(.vertical, 4)
        }
        StatementSectionLabel(text: String(localized: "Heart rate variability"))
        StatementCard {
            KernEcgTrio(items: [
                ("RMSSD", a.rmssdMs.map { "\(Int($0.rounded()))" } ?? "–", "ms"),
                ("SDNN", a.sdnnMs.map { "\(Int($0.rounded()))" } ?? "–", "ms"),
                ("pNN50", a.pnn50.map { "\(Int($0.rounded()))" } ?? "–", "%"),
            ])
        }
        if !a.template.isEmpty {
            StatementSectionLabel(text: String(localized: "Average beat"))
            StatementCard {
                KernEcgAverageBeat(template: a.template, rIndex: a.templateRIndex, fiducials: a.fiducials)
                Text("From \(a.beatsAveraged) of \(a.beatsDetected) beats. P, Q, J and T mark where the intervals are measured.")
                    .font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 8)
                    .fixedSize(horizontal: false, vertical: true)
            }
            StatementSectionLabel(text: String(localized: "Intervals"))
            StatementCard {
                interval("PR interval", a.prMs, typical: "Typical: 120 to 200 ms")
                StatementRule()
                interval("QRS duration", a.qrsMs, typical: "Typical: under 120 ms")
                StatementRule()
                interval("QT interval", a.qtMs, typical: nil)
                StatementRule()
                interval("QTc (Fridericia)", a.qtcFridericiaMs, typical: "Typical: under 450 ms")
            }
            KernSettingsNote(text: String(localized: "Experimental. Checked against cardiologist annotations (PhysioNet QT Database) and, for the strap, against an Apple Watch, but not clinically validated. One sample every 10 ms limits every interval. A single wrist lead cannot show the heart's axis or the ST changes a 12-lead ECG looks for."))
        }
    }

    private func interval(_ label: LocalizedStringKey, _ value: Double?, typical: LocalizedStringKey?) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(.kern(.subheadline))
                if let typical { Text(typical).font(.kern(.caption)).foregroundStyle(Statement.dim) }
            }
            Spacer(minLength: 8)
            if let value {
                Text("\(Int(value.rounded())) ms").font(.kern(.subheadline, .semibold)).monospacedDigit()
            } else {
                Text("not measurable").font(.kern(.caption)).foregroundStyle(Statement.dim)
            }
        }
        .padding(.vertical, 9)
        .accessibilityElement(children: .combine)
    }
}

/// The limits and intended-use notice (upstream's `EcgReadingIntro`), read-only or asking to be confirmed.
private struct KernEcgNotice: View {
    let onAccept: (() -> Void)?
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("Experimental", systemImage: "flask").font(.kern(.caption, .semibold)).foregroundStyle(KernSoft.amber)
            Text("Before you record an ECG").font(.kern(size: 24, .medium)).tracking(-0.4)
        }
        .padding(.horizontal, 4)
        StatementCard {
            ForEach(EcgReadingConsent.points.indices, id: \.self) { i in
                if i > 0 { StatementRule() }
                VStack(alignment: .leading, spacing: 3) {
                    Text(EcgReadingConsent.points[i].0).font(.kern(.subheadline, .semibold))
                    Text(EcgReadingConsent.points[i].1).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 10)
            }
        }
        if let onAccept {
            Button(action: onAccept) { Text("I understand, continue") }
                .buttonStyle(KernButtonStyle(tint: Statement.heart))
            Button(action: onDismiss) { Text("Not now") }
                .buttonStyle(KernButtonStyle(kind: .secondary, tint: Statement.dim))
        } else {
            Button(action: onDismiss) { Text("Done") }
                .buttonStyle(KernButtonStyle(kind: .secondary))
        }
    }
}

/// The notice behind an info mark in the bar (upstream's `EcgInfoButton`).
struct KernEcgInfoButton: View {
    @State private var presented = false

    var body: some View {
        Button { presented = true } label: {
            Image(systemName: "info.circle").foregroundStyle(Statement.dim)
        }
        .accessibilityLabel("Limits and intended use")
        .sheet(isPresented: $presented) {
            StatementScreen {
                KernEcgNotice(onAccept: nil, onDismiss: { presented = false })
            }
            .padding(.top, 12)
            .environment(\.colorScheme, .dark)
            .environment(\.statementEmbedded, false)   // LOCAL PATCH: keep the scroll view inside a sheet
            .presentationDragIndicator(.visible)
        }
    }
}

// MARK: - A saved strap reading

/// LOCAL PATCH 216: upstream's `EcgReadingDetailView` as a Kern page.
struct KernEcgReadingDetailView: View {
    let reading: EcgReadingRow
    @EnvironmentObject private var repo: Repository
    @State private var samples: [Int16?] = []

    var body: some View {
        StatementScreen {
            StatementHeader(title: String(localized: "ECG reading"), subtitle: "")
            KernEcgResultCard(reading: reading)
            StatementCard {
                KernEcgPrintout(samples: samples)
                Text("25 mm/s, 10 mm/mV nominal: the strap's amplitude scale is not calibrated.")
                    .font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 8)
                    .fixedSize(horizontal: false, vertical: true)
            }
            KernEcgMeasurements(readingId: reading.id, samples: samples)
            StatementSectionLabel(text: String(localized: "The reading"))
            StatementCard {
                StatementRow(label: String(localized: "Wrist"),
                             value: reading.wrist == "right" ? String(localized: "Right") : String(localized: "Left"))
                StatementRule()
                StatementRow(label: String(localized: "Strap result code"), value: "\(reading.resultCode)")
                if let quality = reading.quality {
                    StatementRule()
                    StatementRow(label: String(localized: "Signal quality"), value: "\(quality)/3")
                }
                if reading.missingSegments > 0 {
                    StatementRule()
                    StatementRow(label: String(localized: "Lost packets"), value: "\(reading.missingSegments)")
                }
                if reading.interruptions > 0 {
                    StatementRule()
                    StatementRow(label: String(localized: "Contact interruptions"), value: "\(reading.interruptions)")
                }
                if reading.status == "inconclusive" {
                    StatementRule()
                    StatementRow(label: String(localized: "Status"), value: String(localized: "Inconclusive after a retry"))
                }
            }
        }
        .kernPage(String(localized: "ECG reading"))
        .toolbar { ToolbarItem(placement: .primaryAction) { KernEcgInfoButton() } }
        .task {
            guard let store = await repo.storeHandle(),
                  let packets = try? await store.ecgReadingPackets(id: reading.id) else { return }
            samples = EcgSamples.flatten(packets)
        }
    }
}

// MARK: - An Apple Watch ECG

/// LOCAL PATCH 216: upstream's `AppleWatchEcgDetailView` as a Kern page: the trace, the strap reading nearest
/// in time beside it (and the comparison file the Test Centre's Connection domain asks for), the measurements.
struct KernAppleWatchEcgDetailView: View {
    let ecg: AppleWatchEcg
    let noopReadings: [EcgReadingRow]
    @EnvironmentObject private var repo: Repository
    @State private var nearest: (row: EcgReadingRow, samples: [Int16?])?

    var body: some View {
        StatementScreen {
            StatementHeader(title: String(localized: "Apple Watch ECG"), subtitle: "")
            StatementCard(lifted: true) {
                Label { Text(AppleWatchEcgSource.title(ecg.classification)) } icon: { Image(systemName: "applewatch") }
                    .font(.kern(.title3, .semibold))
                Text(ecg.start, format: .dateTime.weekday(.wide).day().month(.wide).hour().minute())
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.top, 2)
                Text("Apple's own classification, recorded at \(Int(ecg.samplingHz.rounded())) Hz and shown here at 100 Hz.")
                    .font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 6)
                    .fixedSize(horizontal: false, vertical: true)
                if let hr = ecg.averageHeartRate {
                    StatementRule().padding(.top, 10)
                    StatementRow(label: String(localized: "Average heart rate"), value: "\(Int(hr.rounded()))", unit: "bpm")
                }
            }
            StatementCard { KernEcgPrintout(samples: ecg.samples) }
            if let nearest {
                KernEcgComparison(noop: nearest.samples, noopDate: Date(timeIntervalSince1970: TimeInterval(nearest.row.startTs)),
                                  apple: ecg.samples)
            } else if noopReadings.isEmpty {
                KernSettingsNote(text: String(localized: "No strap reading to compare with yet."))
            }
            KernEcgMeasurements(readingId: ecg.id.uuidString, samples: ecg.samples, fromStrap: false)
        }
        .kernPage(String(localized: "Apple Watch ECG"))
        .task {
            let target = ecg.start.timeIntervalSince1970
            guard let row = noopReadings.min(by: { abs(Double($0.startTs) - target) < abs(Double($1.startTs) - target) }),
                  let store = await repo.storeHandle(),
                  let packets = try? await store.ecgReadingPackets(id: row.id) else { return }
            let samples = EcgSamples.flatten(packets)
            nearest = (row, samples)
            EcgComparisonExport.write(apple: ecg, strap: row, strapSamples: samples)
        }
    }
}

/// The strap and the watch measured by the same code, side by side (upstream's `EcgComparisonCard`).
private struct KernEcgComparison: View {
    let noop: [Int16?]
    let noopDate: Date
    let apple: [Int16?]
    @State private var results: (noop: EcgAnalysis.Result?, apple: EcgAnalysis.Result?)?

    var body: some View {
        StatementSectionLabel(text: String(localized: "Compared with the strap"))
        StatementCard {
            if let results {
                HStack {
                    Spacer()
                    Text("Strap").frame(width: 56, alignment: .trailing)
                    Text("Watch").frame(width: 56, alignment: .trailing)
                    Text("Diff.").frame(width: 48, alignment: .trailing)
                }
                .font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.bottom, 4)
                StatementRule()
                row("Heart rate", results.noop?.meanHeartRate, results.apple?.meanHeartRate, unit: "bpm")
                StatementRule()
                row("PR interval", results.noop?.prMs, results.apple?.prMs, unit: "ms")
                StatementRule()
                row("QRS duration", results.noop?.qrsMs, results.apple?.qrsMs, unit: "ms")
                StatementRule()
                row("QT interval", results.noop?.qtMs, results.apple?.qtMs, unit: "ms")
                StatementRule()
                row("QTc (Fridericia)", results.noop?.qtcFridericiaMs, results.apple?.qtcFridericiaMs, unit: "ms")
                StatementRule()
                row("R wave", rAmplitude(results.noop), rAmplitude(results.apple), unit: "µV")
                StatementRule()
                row("RMSSD", results.noop?.rmssdMs, results.apple?.rmssdMs, unit: "ms")
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 12)
            }
        }
        .task {
            let a = noop, b = apple
            results = await Task.detached(priority: .userInitiated) {
                (EcgAnalysis.analyze(a, compensatingHighPassHz: EcgAnalysis.strapHighPassHz), EcgAnalysis.analyze(b))
            }.value
        }
        KernSettingsNote(text: String(localized: "Strap reading from \(noopDate.formatted(.dateTime.day().month().hour().minute())). Heart rate and RMSSD differ between two moments by nature; intervals, QTc and the R wave should agree closely if both devices see the same lead."))
    }

    private func row(_ label: LocalizedStringKey, _ a: Double?, _ b: Double?, unit: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(.kern(.subheadline))
                Text(verbatim: unit).font(.kern(.caption)).foregroundStyle(Statement.dim)
            }
            Spacer(minLength: 4)
            Text(verbatim: a.map { "\(Int($0.rounded()))" } ?? "–").frame(width: 56, alignment: .trailing)
            Text(verbatim: b.map { "\(Int($0.rounded()))" } ?? "–").frame(width: 56, alignment: .trailing)
            Text(verbatim: diff(a, b)).frame(width: 48, alignment: .trailing).foregroundStyle(Statement.dim)
        }
        .font(.kern(.subheadline, .semibold)).monospacedDigit()
        .padding(.vertical, 8)
    }

    private func diff(_ a: Double?, _ b: Double?) -> String {
        guard let a, let b else { return "–" }
        let d = Int((a - b).rounded())
        return d > 0 ? "+\(d)" : "\(d)"
    }

    private func rAmplitude(_ result: EcgAnalysis.Result?) -> Double? {
        guard let result, result.template.indices.contains(result.templateRIndex) else { return nil }
        return abs(result.template[result.templateRIndex])
    }
}

// MARK: - Taking a reading

/// LOCAL PATCH 216: upstream's `EcgReadingSheet` in Kern's parts. The same controller and the same calls
/// (`begin`, `retry`, `cancel`, `reset`), the same consent, wrist and switch settings; only the drawing is Kern's.
struct KernEcgReadingSheet: View {
    @ObservedObject var controller: EcgReadingController
    let onClose: () -> Void
    @AppStorage("noopEcgReadingWrist") private var wristRaw = Int(Whoop5Ecg.WristSelection.left.rawValue)
    @AppStorage(EcgReadingConsent.acceptedVersionKey) private var consentVersion = ""
    @AppStorage(PuffinExperiment.ecgKey) private var ecgEnabled = true
    @State private var path = NavigationPath()

    private var wrist: Whoop5Ecg.WristSelection {
        Whoop5Ecg.WristSelection(rawValue: UInt8(clamping: wristRaw)) ?? .left
    }

    var body: some View {
        NavigationStack(path: $path) {
            StatementScreen {
                content
            }
            .animation(.default, value: controller.phase)
            .kernPage(String(localized: "ECG reading"))
            .kernSettingsDestinations()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if controller.phase.isRunning {
                        Button("Stop") { controller.cancel() }.foregroundStyle(Statement.heart)
                    } else {
                        Button("Close") {
                            controller.reset()
                            onClose()
                        }
                        .foregroundStyle(Statement.accent)
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    KernPageLink("ecg") { KernEcgPage() } label: {
                        Image(systemName: "list.bullet").foregroundStyle(Statement.dim)
                    }
                    .disabled(controller.phase.isRunning)
                    .accessibilityLabel("Saved ECGs")
                }
                ToolbarItem(placement: .primaryAction) { KernEcgInfoButton() }
            }
        }
        .kernPush(onto: $path)
        .environment(\.colorScheme, .dark)
        // LOCAL PATCH: a sheet inherits `statementEmbedded` from the Heart page it opens from, which left
        // `StatementScreen` without its scroll view and the notice cut off and unscrollable.
        .environment(\.statementEmbedded, false)
        // Swiping the sheet away mid-reading would leave the strap recording out of sight; Stop is the way out.
        .interactiveDismissDisabled(controller.phase.isRunning)
    }

    @ViewBuilder private var content: some View {
        if controller.cleanupIncomplete && !controller.phase.isRunning {
            StatementCard {
                Label("The strap did not confirm that ECG recording stopped. Starting a new reading stops it first.",
                      systemImage: "exclamationmark.triangle")
                    .font(.kern(.subheadline)).foregroundStyle(KernSoft.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        switch controller.phase {
        case .idle, .cancelled, .failed:
            if !EcgReadingConsent.isAccepted(consentVersion) {
                KernEcgNotice(onAccept: { consentVersion = EcgReadingConsent.currentVersion },
                              onDismiss: {
                                  controller.reset()
                                  onClose()
                              })
            } else {
                setup
            }
        case .preparing, .waiting, .active, .contactLost, .restarting, .finishing, .stopping:
            running
        case .completed:
            KernEcgSavedResult(controller: controller) { controller.begin(wrist: wrist) }
        case .unreadable:
            outcome(icon: "waveform.slash", title: "Unreadable",
                    lines: EcgCategoryText.unreadableReasons(controller.unreadableMask)
                        + ["Rest your arm on a table, keep still and hold the clasp a little firmer."])
            Button { controller.begin(wrist: wrist) } label: { Text("Try again") }
                .buttonStyle(KernButtonStyle(tint: Statement.heart))
        case .inconclusiveRetry:
            outcome(icon: "questionmark.circle", title: "Inconclusive",
                    lines: ["The strap could not decide. One more reading usually settles it."])
            Button { controller.retry() } label: { Text("Take one more reading") }
                .buttonStyle(KernButtonStyle(tint: Statement.heart))
        }
    }

    // MARK: Setup

    @ViewBuilder private var setup: some View {
        StatementHeader(title: String(localized: "Record an ECG"),
                        subtitle: String(localized: "Sit still and rest your arm. Hold the two indents on the clasp with the fingers of your other hand for about 40 seconds."))
        StatementCard { KernEcgClaspDrawing().frame(height: 150) }
        if controller.phase == .failed || controller.phase == .cancelled {
            Label { Text(EcgCategoryText.failure(controller.failureReason)) } icon: {
                Image(systemName: controller.phase == .failed ? "exclamationmark.triangle" : "xmark.circle")
            }
            .font(.kern(.subheadline))
            .foregroundStyle(controller.phase == .failed ? KernSoft.amber : Statement.dim)
            .padding(.horizontal, 4)
            .fixedSize(horizontal: false, vertical: true)
        }
        StatementCard {
            HStack {
                Text("Wrist").font(.kern(.subheadline))
                Spacer()
                KernSegment(labels: [String(localized: "Left"), String(localized: "Right")],
                            selection: Binding(
                                get: { wristRaw == Int(Whoop5Ecg.WristSelection.right.rawValue) ? 1 : 0 },
                                set: { wristRaw = Int(($0 == 1 ? Whoop5Ecg.WristSelection.right : .left).rawValue) }))
            }
            .padding(.vertical, 4)
            if !ecgEnabled {
                StatementRule()
                KernSettingsToggle(title: String(localized: "ECG readings"), isOn: $ecgEnabled)
            }
        }
        // LOCAL PATCH 73 (kept): readiness is not published, so it is read again every second while open.
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let blocker = ecgEnabled ? controller.blocker : "switch"
            VStack(alignment: .leading, spacing: 8) {
                Button { controller.begin(wrist: wrist) } label: { Label("Start", systemImage: "waveform.path.ecg") }
                    .buttonStyle(KernButtonStyle(tint: Statement.heart))
                    .disabled(blocker != nil)
                if let blocker {
                    Text(Self.blockerText(blocker)).font(.kern(.footnote)).foregroundStyle(KernSoft.amber)
                        .padding(.horizontal, 4).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private static func blockerText(_ blocker: String) -> String {
        switch blocker {
        case "switch": return String(localized: "ECG readings are switched off. Turn the switch on to start.")
        case "disconnected": return String(localized: "The strap is not connected yet. Start unlocks by itself when it connects.")
        case "notMG": return String(localized: "Waiting for the strap to say which model it is. Only the medical-grade Gen 5 strap has the electrodes.")
        case "bond": return String(localized: "The strap is connected but its secure pairing has not finished yet.")
        default: return String(localized: "The strap is busy with another recording. Try again in a moment.")
        }
    }

    // MARK: Running

    @ViewBuilder private var running: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(statusTitle).font(.kern(size: 24, .medium)).tracking(-0.4)
                .foregroundStyle(controller.phase == .contactLost ? KernSoft.amber : Statement.text)
            Text(statusHint).font(.kern(.subheadline)).foregroundStyle(Statement.dim)
        }
        .padding(.horizontal, 4)
        StatementCard {
            KernEcgLiveStrip(samples: controller.liveSamples)
            KernBar(fraction: Double(controller.progress) / 100, color: Statement.heart).padding(.top, 12)
            HStack {
                Text("\(controller.progress) %")
                Spacer()
                // Once the strap reports progress it is counting down its 30 s recording; before that only the
                // elapsed time is honest.
                if let left = EcgHeartKeyProgress(raw: UInt8(clamping: controller.progress)).remainingSeconds {
                    Text("\(left) s left")
                } else {
                    Text("\(controller.elapsedSeconds) s")
                }
            }
            .font(.kern(.caption)).monospacedDigit().foregroundStyle(Statement.dim).padding(.top, 6)
        }
        StatementCard {
            KernEcgTrio(items: [
                ("Heart rate", controller.liveHr.map(String.init) ?? "–", "bpm"),
                ("Signal", "\(controller.quality)/3", ""),
                ("Interruptions", "\(controller.interruptions)/3", ""),
            ])
        }
    }

    private var statusTitle: LocalizedStringKey {
        switch controller.phase {
        case .preparing: return "Preparing the strap"
        case .stopping: return "Stopping"
        case .waiting: return "Touch the clasp"
        case .contactLost: return "Contact lost"
        case .restarting: return "Restarting"
        case .finishing: return "Result received"
        default: return "Recording"
        }
    }

    private var statusHint: LocalizedStringKey {
        switch controller.phase {
        case .preparing: return "Waiting for the strap to confirm each command."
        case .stopping: return "Switching the strap's ECG off."
        case .waiting: return "Hold both indents with the fingers of your other hand."
        case .contactLost: return "Hold the clasp again; the reading continues."
        case .restarting: return "Keep holding the clasp."
        case .finishing: return "Saving the reading."
        default: return "Keep still and keep holding the clasp."
        }
    }

    private func outcome(icon: String, title: LocalizedStringKey, lines: [LocalizedStringKey]) -> some View {
        StatementCard {
            Label { Text(title) } icon: { Image(systemName: icon) }.font(.kern(.title3, .semibold))
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line).font(.kern(.subheadline)).foregroundStyle(Statement.dim).padding(.top, 6)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// The just-saved reading, loaded back from the store so what is shown is what was kept.
private struct KernEcgSavedResult: View {
    @ObservedObject var controller: EcgReadingController
    let onNewReading: () -> Void
    @EnvironmentObject private var repo: Repository
    @State private var loaded: (row: EcgReadingRow, samples: [Int16?])?

    var body: some View {
        Group {
            if let loaded {
                KernEcgResultCard(reading: loaded.row)
                StatementCard { KernEcgPrintout(samples: loaded.samples) }
                KernEcgMeasurements(readingId: loaded.row.id, samples: loaded.samples)
                Button(action: onNewReading) { Text("New reading") }
                    .buttonStyle(KernButtonStyle(kind: .secondary, tint: Statement.heart))
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 24)
            }
        }
        .task(id: controller.savedRevision) {
            guard let id = controller.savedReadingId, let store = await repo.storeHandle(),
                  let row = try? await store.ecgReadings().first(where: { $0.id == id }) else { return }
            let packets = (try? await store.ecgReadingPackets(id: id)) ?? []
            loaded = (row, EcgSamples.flatten(packets))
        }
    }
}

/// Fingers of the free hand on the two indents of the clasp (upstream's `ExplainerClaspFingers`, Kern's colours).
private struct KernEcgClaspDrawing: View {
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let bandY = h * 0.68
            ZStack {
                Capsule().fill(Statement.raised).frame(width: w, height: 44).position(x: w / 2, y: bandY)
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Statement.dim.opacity(0.6))
                    .frame(width: 112, height: 58).position(x: w / 2, y: bandY)
                ForEach([-1, 1], id: \.self) { side in
                    let x = w / 2 + CGFloat(side) * 28
                    Circle().fill(Statement.heart).frame(width: 18, height: 18)
                        .shadow(color: Statement.heart.opacity(0.7), radius: 6)
                        .position(x: x, y: bandY)
                    Capsule().fill(Statement.heart.opacity(0.3))
                        .overlay(Capsule().strokeBorder(Statement.heart.opacity(0.7), lineWidth: 1.5))
                        .frame(width: 34, height: bandY + 8)
                        .position(x: x, y: (bandY - 8) / 2 + 4)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Mi Band

/// LOCAL PATCH 216: upstream's `XiaomiBandView` as a Kern page. Everything from the "xiaomi-band" source the
/// Mi Fitness import writes: one range switch over the whole page (windowed back from each series' latest day,
/// a sparse series widened to the smallest range that holds data), the latest figures, the last night with
/// stages, and a chart with average, low, high and count for every series.
struct KernXiaomiBandView: View {
    @EnvironmentObject private var repo: Repository
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @AppStorage(UnitPrefs.distanceSystemKey) private var distanceSystemRaw = ""

    private typealias MiRange = XiaomiBandView.RangeWindow
    private static let source = "xiaomi-band"
    private static let seriesKeys = [
        "steps", "distance_m", "energy_kcal", "intensity_min",
        "rhr", "avg_hr", "max_hr", "spo2",
        "sleep_total_min", "sleep_deep_min", "sleep_rem_min", "sleep_light_min", "sleep_score",
        "stress", "vitality",
    ]

    @State private var loaded = false
    @State private var series: [String: [(day: String, value: Double)]] = [:]
    @State private var sleeps: [CachedSleepSession] = []
    @State private var rangeIndex = MiRange.allCases.firstIndex(of: .quarter) ?? 2
    @State private var picked: Date?

    private var range: MiRange { MiRange.allCases[rangeIndex] }
    private var distanceUnitSystem: UnitSystem {
        UnitPrefs.resolveDistance(system: UnitSystem(rawValue: unitSystemRaw) ?? .metric, override: distanceSystemRaw)
    }

    private static let dayParser: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private func date(_ day: String) -> Date? { Self.dayParser.date(from: day) }

    private var hasAnyData: Bool { series.values.contains { !$0.isEmpty } }

    var body: some View {
        StatementScreen {
            StatementHeader(title: String(localized: "Mi Band"), subtitle: spanSubtitle)
            if !loaded {
                StatementCard {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Reading your Mi Band history…").font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                    }
                    .padding(.vertical, 6)
                }
            } else if !hasAnyData {
                StatementCard {
                    Text("Nothing imported yet. In Data Sources, choose your Mi Fitness export (a .zip of the Mi Fitness app folder from the Files app) to bring in your steps, heart rate, sleep stages, SpO₂ and stress.")
                        .font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                        .fixedSize(horizontal: false, vertical: true).padding(.vertical, 6)
                    NavigationLink(value: KernSettingsRoute.sources) { Text("Open Data Sources") }
                        .buttonStyle(KernButtonStyle(kind: .secondary)).padding(.top, 6)
                }
            } else {
                StatementCard {
                    KernSettingsLink(KernSettingsRoute.sources, String(localized: "Import again"),
                                     detail: String(localized: "Imported from the Mi Fitness app, in Sources"),
                                     symbol: "applewatch", tint: Statement.vitals)
                }
                KernSegment(labels: MiRange.allCases.map(\.label), selection: $rangeIndex, fill: true)
                KernSettingsNote(text: rangeSummary)
                latest
                sleepNight
                ForEach(Self.groups, id: \.title) { group in
                    StatementSectionLabel(text: group.title)
                    ForEach(group.charts, id: \.key) { chart in
                        chartCard(chart)
                    }
                }
            }
        }
        .refreshable { await repo.refresh() }
        .kernPage(String(localized: "Mi Band"))
        .task(id: repo.refreshSeq) { await load() }
    }

    private func load() async {
        var fetched: [String: [(day: String, value: Double)]] = [:]
        for key in Self.seriesKeys {
            fetched[key] = await repo.series(key: key, source: Self.source)
        }
        var loadedSleeps: [CachedSleepSession] = []
        if let store = await repo.storeHandle() {
            let far = Int(Date.distantFuture.timeIntervalSince1970)
            loadedSleeps = (try? await store.sleepSessions(deviceId: Self.source, from: 0, to: far, limit: 4000)) ?? []
        }
        series = fetched
        sleeps = loadedSleeps
        loaded = true
    }

    // MARK: Windows

    private func raw(_ key: String) -> [(day: String, value: Double)] { series[key] ?? [] }

    private func slice(_ key: String, _ r: MiRange) -> [(day: String, value: Double)] {
        let all = raw(key)
        guard let n = r.days else { return all }
        guard let lastDay = all.last?.day, let last = date(lastDay) else { return [] }
        let cutoff = last.addingTimeInterval(-Double(n - 1) * 86_400)
        return all.filter { date($0.day).map { $0 >= cutoff } ?? false }
    }

    private func effective(_ key: String) -> MiRange {
        guard !raw(key).isEmpty else { return range }
        for r in range.widening where !slice(key, r).isEmpty { return r }
        return .all
    }

    private func window(_ key: String) -> [(day: String, value: Double)] { slice(key, effective(key)) }

    private var rangeSummary: String {
        let widened = Self.seriesKeys.contains { !raw($0).isEmpty && effective($0) != range }
        return widened ? String(localized: "\(range.name) · some sparse series widened") : range.name
    }

    private var spanSubtitle: String {
        let days = series.values.flatMap { $0 }.map(\.day)
        guard let first = days.min(), let last = days.max(), let lo = date(first), let hi = date(last) else {
            return String(localized: "Steps, heart rate, sleep, SpO₂ and stress, imported from Mi Fitness, read locally on \(Platform.deviceNounPhrase).")
        }
        let from = lo.formatted(.dateTime.day().month(.abbreviated).year())
        let to = hi.formatted(.dateTime.day().month(.abbreviated).year())
        return from == to ? from : "\(from) → \(to)"
    }

    // MARK: Latest figures

    private struct Tile { let key: String; let label: String; let unit: String; let mean: Bool; let format: (Double) -> String }

    private var tiles: [Tile] {
        [
            Tile(key: "steps", label: String(localized: "Steps"), unit: "", mean: false, format: Self.int),
            Tile(key: "rhr", label: String(localized: "Resting HR"), unit: "bpm", mean: false, format: { "\(Int($0.rounded()))" }),
            Tile(key: "sleep_total_min", label: String(localized: "Sleep avg"), unit: "", mean: true, format: Self.duration),
            Tile(key: "sleep_score", label: String(localized: "Sleep score"), unit: "", mean: false, format: { "\(Int($0.rounded()))" }),
            Tile(key: "spo2", label: String(localized: "Blood oxygen"), unit: "%", mean: false, format: { String(format: "%.0f", $0) }),
            Tile(key: "stress", label: String(localized: "Stress avg"), unit: "", mean: true, format: { "\(Int($0.rounded()))" }),
            Tile(key: "avg_hr", label: String(localized: "Avg HR"), unit: "bpm", mean: true, format: { "\(Int($0.rounded()))" }),
            Tile(key: "vitality", label: String(localized: "Vitality"), unit: "", mean: false, format: { "\(Int($0.rounded()))" }),
            Tile(key: "energy_kcal", label: String(localized: "Calories"), unit: "kcal", mean: false, format: { "\(Int($0.rounded()))" }),
        ]
    }

    private var latest: some View {
        StatementTileGrid {
            ForEach(tiles, id: \.key) { tile in
                let rows = window(tile.key)
                let values = rows.map(\.value)
                let shown: Double? = tile.mean ? Self.mean(values) : values.last
                let note: String = {
                    guard !values.isEmpty else { return String(localized: "No readings") }
                    if tile.mean { return String(localized: "avg · \(values.count)d") }
                    return rows.last.flatMap { date($0.day) }
                        .map { String(localized: "as of \($0.formatted(.dateTime.day().month(.abbreviated)))") } ?? ""
                }()
                StatementTile(label: tile.label, value: shown.map(tile.format) ?? "—", unit: tile.unit, note: note, trend: {
                    if values.count > 1 {
                        KernSpark(values: Array(values.suffix(40)), color: Self.color(tile.key)).frame(height: 26)
                    }
                })
            }
        }
    }

    // MARK: The last night with stages

    @ViewBuilder private var sleepNight: some View {
        if let night = sleeps.last(where: { ($0.stagesJSON?.count ?? 0) > 2 }),
           let decoded = Self.decodeStages(night.stagesJSON, sessionStart: night.startTs),
           decoded.intervals.count >= 2 {
            let bed = Date(timeIntervalSince1970: TimeInterval(night.startTs))
            let end = Date(timeIntervalSince1970: TimeInterval(night.endTs))
            let inBed = Double(night.endTs - night.startTs) / 60
            StatementSectionLabel(text: String(localized: "Last sleep"))
            StatementCard {
                StatementCardTitle(title: String(localized: "Stage breakdown"),
                                   note: bed.formatted(.dateTime.day().month(.abbreviated)))
                HStack(alignment: .firstTextBaseline) {
                    Text(Self.duration(decoded.asleep)).font(.kern(.title3, .semibold)).monospacedDigit()
                    Text("asleep").font(.kern(.caption)).foregroundStyle(Statement.dim)
                    Spacer()
                    Text(night.efficiency.map { String(localized: "\(Self.duration(inBed)) in bed · \(Int($0.rounded()))% efficiency") }
                         ?? String(localized: "\(Self.duration(inBed)) in bed"))
                        .font(.kern(.caption)).foregroundStyle(Statement.dim)
                }
                .padding(.bottom, 8)
                KernHypnogram(intervals: decoded.intervals, bed: bed, from: bed, to: end, picked: $picked,
                              tapLeadSeconds: 1e9)
                StatementRule().padding(.top, 8)
                ForEach([SleepStage.rem, .deep, .light, .awake], id: \.self) { stage in
                    KernRow(label: Statement.stageName(stage), dot: Statement.stage(stage),
                            value: Self.duration(decoded.minutes[stage] ?? 0))
                }
            }
        }
    }

    /// The importer's `[{start,end,stage}]` JSON as intervals from onset, and minutes per stage
    /// (upstream's `decodeStages`).
    private static func decodeStages(_ json: String?, sessionStart: Int)
        -> (intervals: [SleepInterval], minutes: [SleepStage: Double], asleep: Double)? {
        guard let json, let data = json.data(using: .utf8),
              let array = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]], !array.isEmpty
        else { return nil }
        var minutes: [SleepStage: Double] = [:]
        var intervals: [SleepInterval] = []
        for segment in array {
            guard let start = (segment["start"] as? NSNumber)?.intValue,
                  let end = (segment["end"] as? NSNumber)?.intValue, end > start,
                  let name = segment["stage"] as? String else { continue }
            let stage: SleepStage
            switch name {
            case "wake", "awake": stage = .awake
            case "light": stage = .light
            case "deep": stage = .deep
            case "rem": stage = .rem
            default: continue
            }
            minutes[stage, default: 0] += Double(end - start) / 60
            intervals.append(SleepInterval(stage: stage, start: TimeInterval(start - sessionStart),
                                           end: TimeInterval(end - sessionStart)))
        }
        let asleep = (minutes[.light] ?? 0) + (minutes[.deep] ?? 0) + (minutes[.rem] ?? 0)
        return asleep > 0 ? (intervals, minutes, asleep) : nil
    }

    // MARK: Charts

    private struct MiChart { let key: String; let title: String; let format: (Double) -> String }
    private struct MiGroup { let title: String; let charts: [MiChart] }

    private static var groups: [MiGroup] {
        [
            MiGroup(title: String(localized: "Heart and vitals"), charts: [
                MiChart(key: "rhr", title: String(localized: "Resting heart rate"), format: { "\(Int($0.rounded())) bpm" }),
                MiChart(key: "avg_hr", title: String(localized: "Average heart rate"), format: { "\(Int($0.rounded())) bpm" }),
                MiChart(key: "max_hr", title: String(localized: "Peak heart rate"), format: { "\(Int($0.rounded())) bpm" }),
                MiChart(key: "spo2", title: String(localized: "Blood oxygen"), format: { String(format: "%.0f%%", $0) }),
            ]),
            MiGroup(title: String(localized: "Sleep"), charts: [
                MiChart(key: "sleep_total_min", title: String(localized: "Time asleep"), format: duration),
                MiChart(key: "sleep_deep_min", title: String(localized: "Deep sleep"), format: duration),
                MiChart(key: "sleep_rem_min", title: String(localized: "REM sleep"), format: duration),
                MiChart(key: "sleep_light_min", title: String(localized: "Light sleep"), format: duration),
                MiChart(key: "sleep_score", title: String(localized: "Sleep score"), format: { "\(Int($0.rounded()))" }),
            ]),
            MiGroup(title: String(localized: "Activity and energy"), charts: [
                MiChart(key: "steps", title: String(localized: "Steps"), format: int),
                MiChart(key: "distance_m", title: String(localized: "Distance"), format: { $0.description }),
                MiChart(key: "energy_kcal", title: String(localized: "Active energy"), format: { "\(int($0)) kcal" }),
                MiChart(key: "intensity_min", title: String(localized: "Intensity minutes"), format: { "\(Int($0.rounded())) min" }),
            ]),
            MiGroup(title: String(localized: "Wellbeing"), charts: [
                MiChart(key: "stress", title: String(localized: "Stress"), format: { "\(Int($0.rounded()))" }),
                MiChart(key: "vitality", title: String(localized: "Vitality"), format: { "\(Int($0.rounded()))" }),
            ]),
        ]
    }

    private func chartCard(_ chart: MiChart) -> some View {
        let rows = window(chart.key)
        let values = rows.map(\.value)
        let format: (Double) -> String = chart.key == "distance_m"
            ? { UnitFormatter.distanceFromMeters($0, system: distanceUnitSystem) } : chart.format
        let eff = effective(chart.key)
        let count = values.count
        let note: String = eff != range
            ? (count == 1 ? String(localized: "1 reading · sparse, widened to \(eff.name)")
                          : String(localized: "\(count) readings · sparse, widened to \(eff.name)"))
            : (count == 1 ? String(localized: "1 reading · \(range.name)") : String(localized: "\(count) readings · \(range.name)"))
        return StatementCard {
            StatementCardTitle(title: chart.title, note: Self.mean(values).map(format))
            if values.count >= 2 {
                KernSpark(values: Self.thin(values, to: 160), color: Self.color(chart.key)).frame(height: 90)
            } else if let only = values.last {
                Text(format(only)).font(.kern(size: 30, .semibold)).monospacedDigit()
                    .foregroundStyle(Self.color(chart.key)).padding(.vertical, 6)
            } else {
                Text("No readings recorded.").font(.kern(.subheadline)).foregroundStyle(Statement.dim).padding(.vertical, 6)
            }
            Text(note).font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 6)
            HStack(spacing: 0) {
                foot(String(localized: "Avg"), Self.mean(values).map(format))
                foot(String(localized: "Min"), values.min().map(format))
                foot(String(localized: "Max"), values.max().map(format))
                foot(String(localized: "Points"), "\(count)")
            }
            .padding(.top, 8)
        }
    }

    private func foot(_ label: String, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.kern(.caption2)).foregroundStyle(Statement.dim)
            Text(value ?? "—").font(.kern(.caption, .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: Helpers

    private static func color(_ key: String) -> Color {
        switch key {
        case "rhr", "avg_hr", "max_hr": return Statement.heart
        case "spo2", "steps", "distance_m": return Statement.vitals
        case "sleep_total_min", "sleep_deep_min", "sleep_rem_min", "sleep_light_min": return Statement.sleep
        case "energy_kcal", "intensity_min", "stress": return Statement.energy
        default: return Statement.accent
        }
    }

    /// At most `count` points, evenly picked, the first and the last kept; the figures under the chart use all.
    private static func thin(_ values: [Double], to count: Int) -> [Double] {
        guard values.count > count, count > 2 else { return values }
        let step = Double(values.count - 1) / Double(count - 1)
        return (0..<count).map { values[min(values.count - 1, Int((Double($0) * step).rounded()))] }
    }

    private static func mean(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    private static func int(_ value: Double) -> String { Int(value.rounded()).formatted() }

    private static func duration(_ minutes: Double) -> String {
        let total = Int(minutes.rounded())
        let h = total / 60, m = total % 60
        return h > 0 ? String(localized: "\(h)h \(m)m") : String(localized: "\(m)m")
    }
}

// MARK: - Values by source

/// LOCAL PATCH 216: upstream's `FusedRecordHost` and `FusedRecordView` as a Kern page: today's value of each core
/// metric from its best source, the source and its reason, whether the other sources agree, and for a
/// disagreement every source side by side. The record is built by the same call (`buildTodayFusedRecord`).
struct KernFusedRecordHost: View {
    // LOCAL PATCH (Kern 1.1.5): read, not watched. It publishes with every heartbeat and nothing here shows that (KernWatch).
    private var model: AppModel { KernWatched.model }
    @EnvironmentObject private var repo: Repository
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @AppStorage(UnitPrefs.temperatureKey) private var temperatureRaw = ""
    @State private var record = FusedRecord(rows: [], dayOwner: nil, contributingSourceCount: 0)
    @State private var loaded = false
    @State private var comparing: FusedRow?

    private var multi: Bool { record.contributingSourceCount > 1 }
    private var temperature: TemperatureUnit {
        UnitPrefs.resolveTemperature(system: UnitSystem(rawValue: unitSystemRaw) ?? .metric, override: temperatureRaw)
    }

    private func text(_ value: Double, _ key: String) -> String {
        FusionFormat.kern(value, metricKey: key, temperature: temperature)
    }

    var body: some View {
        StatementScreen {
            StatementHeader(title: String(localized: "Values by source"), subtitle: subtitle)
            if !loaded {
                StatementCard {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Reading your sources…").font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                    }
                    .padding(.vertical, 6)
                }
            } else {
                if multi {
                    Label {
                        if let owner = record.dayOwner {
                            Text("Today's scores owned by \(owner.kernName)")
                        } else {
                            Text("Scores still calibrating, no single day-owner yet")
                        }
                    } icon: { Image(systemName: "checkmark.seal").foregroundStyle(Statement.accent) }
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 4)
                }
                if record.rows.isEmpty {
                    StatementCard {
                        Text("Nothing to fuse yet").font(.kern(.subheadline, .semibold))
                        Text("Import a strap app export, Apple Health or a second band and your best-sourced record builds here, on this device.")
                            .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.top, 2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    StatementCard {
                        ForEach(Array(record.rows.enumerated()), id: \.element.id) { index, row in
                            if index > 0 { StatementRule() }
                            metricRow(row)
                        }
                    }
                }
                Label("Fused on this device. Nothing leaves it: no account, no cloud.", systemImage: "lock.fill")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 16)
                KernSettingsNote(text: String(localized: "Kern picks the best-sourced number and shows you where each came from. It's for wellness and curiosity. It doesn't diagnose or replace medical advice."))
            }
        }
        .kernPage(String(localized: "Values by source"))
        .task(id: repo.refreshSeq) {
            record = await model.buildTodayFusedRecord()
            loaded = true
        }
        .sheet(item: $comparing) { row in compareSheet(row) }
    }

    private var subtitle: String {
        guard loaded else { return String(localized: "Building your best-sourced record…") }
        if multi {
            return String(localized: "Today · best signal per metric, from \(record.contributingSourceCount) sources. Everything stays on this device.")
        }
        if let only = record.rows.first?.point.winningSource.kernName {
            return String(localized: "Today · every value from \(only), on this device.")
        }
        return String(localized: "Today · your record, on this device.")
    }

    private func metricRow(_ row: FusedRow) -> some View {
        let point = row.point
        let conflict = point.agreement == .conflict
        let content = VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(LocalizedStringKey(row.label)).font(.kern(.subheadline, .medium))
                Spacer(minLength: 8)
                Text(text(point.value, point.metric)).font(.kern(.body, .semibold)).monospacedDigit()
                    .foregroundStyle(row.accentHex.map { Color(hex: $0) } ?? Statement.text)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            if multi {
                HStack(spacing: 6) {
                    Text("from \(point.winningSource.kernName)").font(.kern(.caption, .semibold))
                        .foregroundStyle(Statement.accent)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Statement.accent.opacity(0.15), in: Capsule())
                    if let reason = point.contributors.first?.reason {
                        Text(reason).font(.kern(.caption)).foregroundStyle(Statement.dim)
                    }
                }
                agreement(point)
            }
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        return Group {
            if conflict {
                Button { comparing = row } label: { content }
                    .buttonStyle(.kernPlain)
                    .accessibilityHint("Compare sources")
            } else {
                content.accessibilityElement(children: .combine)
            }
        }
    }

    @ViewBuilder private func agreement(_ point: FusedMetricPoint) -> some View {
        let other = point.contributors.dropFirst().first
        switch point.agreement {
        case .single:
            EmptyView()
        case .agree:
            if let other {
                Text("\(other.source.kernName) agrees: \(text(other.value, point.metric))")
                    .font(.kern(.caption)).foregroundStyle(Statement.dim)
            }
        case .minorDelta:
            if let other {
                Text("Differs slightly · \(other.source.kernName): \(text(other.value, point.metric))")
                    .font(.kern(.caption)).foregroundStyle(Statement.dim)
            }
        case .conflict:
            HStack(spacing: 4) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(KernSoft.amber)
                if let other {
                    Text("Sources differ · \(other.source.kernName) says \(text(other.value, point.metric)). Tap to compare")
                } else {
                    Text("Sources differ · Tap to compare")
                }
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Statement.faint)
            }
            .font(.kern(.caption)).foregroundStyle(Statement.dim)
        }
    }

    private func compareSheet(_ row: FusedRow) -> some View {
        let point = row.point
        return NavigationStack {
            StatementScreen {
                StatementHeader(title: row.label,
                                subtitle: String(localized: "Your bands report different numbers. Here's every source, and the one Kern is using."))
                StatementCard {
                    ForEach(Array(point.contributors.enumerated()), id: \.offset) { index, contributor in
                        if index > 0 { StatementRule() }
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(contributor.source.kernName).font(.kern(.subheadline, .semibold))
                                    if index == 0 {
                                        Text("Using").font(.kern(.caption2, .semibold)).foregroundStyle(Statement.accent)
                                            .padding(.horizontal, 6).padding(.vertical, 2)
                                            .background(Statement.accent.opacity(0.15), in: Capsule())
                                    }
                                }
                                Text(contributor.reason).font(.kern(.caption)).foregroundStyle(Statement.dim)
                            }
                            Spacer(minLength: 8)
                            Text(text(contributor.value, point.metric)).font(.kern(.body, .semibold)).monospacedDigit()
                                .foregroundStyle(index == 0 ? Statement.text : Statement.dim)
                        }
                        .padding(.vertical, 10)
                        .accessibilityElement(children: .combine)
                    }
                }
                if let winner = point.contributors.first {
                    KernSettingsNote(text: String(localized: "Kern shows the \(winner.source.kernName) reading because it \(winner.reason) for this metric: a higher-trust source here, not a verdict that the others are wrong."))
                }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { comparing = nil }.foregroundStyle(Statement.accent)
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .presentationDetents([.medium, .large])
    }
}
