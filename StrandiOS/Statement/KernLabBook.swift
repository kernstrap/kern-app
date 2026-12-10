import SwiftUI
import Foundation
import UniformTypeIdentifiers
import StrandImport
import StrandAnalytics
import WhoopStore

// LOCAL PATCH 216 (not upstream): the Lab Book (health records) as a Kern page. It replaces the original
// `LabBookView` (Strand/Screens/LabBookView.swift) and the sheets it opens: a marker's detail
// (`MarkerDetailView`), the add-a-reading editor (`MarkerEditorView`), the PDF or photo review
// (`LabReportReviewView`) and the "what Lab Book is" note (`LabBookDisclaimerView`). Same store calls
// (`labMarkers`, `upsertLabMarkers`, `deleteLabMarker`), same CSV, WHOOP biomarker and report importers, same
// signal pairing (`LabBookProjection`, `CorrelationEngine`) and the same non-clinical wording. Merged: the
// original's "Import readings" card and the new design's Import menu are one menu under the count, with the
// importer's explanation as the small print under it.

struct KernLabBookView: View {
    @EnvironmentObject private var repo: Repository
    // LOCAL PATCH (Kern 1.1.5): read, not watched. It publishes with every heartbeat and nothing here shows that (KernWatch).
    private var live: LiveState { KernWatched.live }

    @State private var markers: [LabMarkerRow] = []
    @State private var loaded = false
    @State private var detailKey: String?
    @State private var showingEditor = false
    @State private var showingDisclaimer = false
    @State private var csvImporting = false
    @State private var lastNotice: String?
    @State private var lastNoticeFailed = false
    @State private var reportImporting = false
    @State private var reportSummary: String?
    @State private var reportFailed = false
    @State private var reportCandidates: [LabReportTextCandidate] = []
    @State private var showingReportReview = false
    @State private var query = ""

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Lab book", subtitle: "Your bloods, blood pressure and body numbers, kept on this iPhone") {
                Button { showingDisclaimer = true } label: {
                    Image(systemName: "info.circle").font(.system(size: 17, weight: .semibold)).foregroundStyle(Statement.dim)
                        .frame(width: 36, height: 36)
                        .background(Color.white.opacity(0.07), in: Circle())
                }
                .buttonStyle(.kernPlain)
                .accessibilityLabel("What Lab Book is (and isn't)")
            }
            headCard
            if Set(markers.map(\.markerKey)).count > 6 { searchField }
            if !loaded {
                StatementCard {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Reading your logbook…").font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
            } else if markers.isEmpty {
                emptyState
            } else {
                ForEach(orderedCategories, id: \.self) { category in
                    categorySection(category)
                }
            }
            KernSettingsNote(text: String(localized: "Lab Book is a private notebook, not a medical service. Kern stores and lines up the numbers you confirm. It can recognise text locally for review, but it doesn't test, diagnose, or advise. Your records never leave \(Platform.deviceNounPhrase); there's no account or cloud, so it isn't \"HIPAA-covered.\" Always rely on your doctor or pharmacist to interpret results."))
            Button { showingDisclaimer = true } label: {
                Text("Read the full note").font(.kern(.footnote, .semibold)).foregroundStyle(Statement.accent)
                    .padding(.horizontal, 16).frame(minHeight: 44)
            }
            .buttonStyle(.kernPlain)
            .accessibilityLabel("Read the full Lab Book note")
        }
        .kernPage("Lab book")
        .task(id: repo.refreshSeq) { await load() }
        .refreshable { await load() }
        .sheet(isPresented: $showingEditor) {
            KernMarkerEditorView { drafts in await save(drafts) }
                .environmentObject(repo)
        }
        .sheet(item: detailBinding) { key in
            KernMarkerDetailView(markerKey: key.id, readings: readings(for: key.id),
                                 onDelete: { id in await delete(id) })
                .environmentObject(repo)
        }
        .sheet(isPresented: $showingDisclaimer) { KernLabBookDisclaimerView() }
        .sheet(isPresented: $showingReportReview) {
            KernLabReportReviewView(candidates: reportCandidates) { date, candidates in
                await saveReportCandidates(candidates, on: date)
            }
        }
    }

    // MARK: The head: the count, the two ways in, what just happened

    private var headCard: some View {
        StatementCard(lifted: true) {
            VStack(alignment: .leading, spacing: 12) {
                Text(countLine).font(.kern(.headline)).foregroundStyle(Statement.text)
                Text("It's a notebook, not a lab. Kern can help you review recognised text, but it doesn't test or judge your readings. Not medical advice.")
                    .font(.kern(.subheadline)).foregroundStyle(Statement.body)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button { showingEditor = true } label: { Label("Add a reading", systemImage: "plus") }
                        .buttonStyle(KernButtonStyle(kind: .primary))
                        .accessibilityLabel("Add a marker reading")
                    Menu {
                        Button { presentCsvImporter() } label: { Label("Choose CSV…", systemImage: "tray.and.arrow.down") }
                        Button { presentReportImporter() } label: { Label("Review PDF or photo…", systemImage: "doc.text.magnifyingglass") }
                    } label: {
                        HStack(spacing: 6) {
                            if csvImporting || reportImporting { ProgressView().controlSize(.small) }
                            Label(csvImporting ? "Importing…" : (reportImporting ? "Reading…" : "Import"),
                                  systemImage: "square.and.arrow.down")
                        }
                        .font(.kern(.body, .semibold)).foregroundStyle(Statement.accent).lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(Statement.raised, in: RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous))
                    }
                    .disabled(csvImporting || reportImporting)
                    .accessibilityLabel("Import readings from a CSV, a PDF or a photo")
                }
                if let s = lastNotice {
                    Text(s).font(.kern(.footnote))
                        .foregroundStyle(lastNoticeFailed ? Statement.energy : Statement.good)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let s = reportSummary {
                    Text(s).font(.kern(.footnote))
                        .foregroundStyle(reportFailed ? Statement.energy : Statement.good)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(String(localized: "A markers CSV has date, marker, value and unit; names that match the catalog fold onto your markers, anything else comes in as a custom marker, and rows that can't be read are skipped and counted, never guessed. A biomarker export from the strap's own app is read as it is. From a lab PDF or photo Kern finds recognisable values locally and shows them for your approval; it does not interpret the report or upload it. Everything stays on \(Platform.deviceNounPhrase)."))
                    .font(.kern(.caption)).foregroundStyle(Statement.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Statement.dim)
            TextField("Search", text: $query).font(.kern(.subheadline))
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
        .background(Statement.raised, in: RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous))
    }

    private var countLine: String {
        let keys = Set(markers.map(\.markerKey)).count
        switch (keys == 1, markers.count == 1) {
        case (true, true):   return String(localized: "1 marker tracked · 1 reading")
        case (true, false):  return String(localized: "1 marker tracked · \(markers.count) readings")
        case (false, true):  return String(localized: "\(keys) markers tracked · 1 reading")
        case (false, false): return String(localized: "\(keys) markers tracked · \(markers.count) readings")
        }
    }

    private var emptyState: some View {
        StatementCard {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: "square.and.pencil").font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Statement.vitals).accessibilityHidden(true)
                Text("Keep your own numbers here").font(.kern(.headline))
                Text(String(localized: "Type in a blood-pressure reading or a cholesterol value from your last appointment. It stays on \(Platform.deviceNounPhrase), and over time you'll see how it lines up with your sleep, heart rate and recovery."))
                    .font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)
        }
    }

    // MARK: Categories and markers

    private static let categoryOrder: [LabMarkerCategory] = [
        .bloodPanel, .bloodPressure, .bodyMeasurement, .imaging, .appointmentNote, .other,
    ]

    private var orderedCategories: [LabMarkerCategory] {
        let present = Set(markers.compactMap { LabMarkerCategory(rawValue: $0.category) })
        return Self.categoryOrder.filter { present.contains($0) }
    }

    @ViewBuilder private func categorySection(_ category: LabMarkerCategory) -> some View {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        let keys = markerKeys(in: category).filter {
            trimmed.isEmpty || displayName(for: $0).localizedCaseInsensitiveContains(trimmed)
        }
        if !keys.isEmpty {
            HStack(alignment: .firstTextBaseline) {
                StatementSectionLabel(text: category.displayName)
                Spacer()
                Text(keys.count == 1 ? String(localized: "1 marker") : String(localized: "\(keys.count) markers"))
                    .font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 8).padding(.horizontal, 4)
            }
            StatementCard {
                ForEach(Array(keys.enumerated()), id: \.element) { index, key in
                    if index > 0 { StatementRule() }
                    markerRow(key)
                }
            }
        }
    }

    private func markerKeys(in category: LabMarkerCategory) -> [String] {
        let keys = Set(markers.filter { $0.category == category.rawValue }.map(\.markerKey))
        return keys.sorted { displayName(for: $0) < displayName(for: $1) }
    }

    private func markerRow(_ key: String) -> some View {
        let series = readings(for: key)
        let numeric = series.compactMap(\.value)
        let latest = series.last
        let range = latest.flatMap { LabReferenceRanges.range(markerKey: key, unit: $0.unit, referenceText: $0.referenceText) }
        let status = latest?.value.flatMap { range?.status(of: $0) }
        return Button { detailKey = key } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: String.LocalizationValue(displayName(for: key))))
                        .font(.kern(.subheadline, .medium)).foregroundStyle(Statement.text)
                        .multilineTextAlignment(.leading)
                    Text(range.flatMap { LabBookFormat.rangeCaption($0, key: key, unit: latest?.unit ?? "") } ?? lastTakenCaption(latest))
                        .font(.kern(.caption)).foregroundStyle(Statement.dim).lineLimit(1)
                }
                Spacer(minLength: 8)
                if numeric.count > 1 {
                    KernSpark(values: numeric, color: Statement.vitals).frame(width: 56, height: 24)
                }
                VStack(alignment: .trailing, spacing: 3) {
                    Text(UnitFormatter.localizedMark(latestLabel(latest, key: key)))
                        .font(.kern(.subheadline, .semibold)).monospacedDigit().foregroundStyle(Statement.text).lineLimit(1)
                    if let status { KernLabStatusChip(status: status) }
                }
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Statement.faint)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 9)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.kernPlain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(displayName(for: key)), latest \(latestLabel(latest, key: key)), \(series.count) readings")
    }

    private func displayName(for key: String) -> String {
        MarkerCatalog.definition(for: key)?.displayName ?? LabBookView.humanise(key)
    }

    private func readings(for key: String) -> [LabMarkerRow] { markers.filter { $0.markerKey == key } }

    private func latestLabel(_ row: LabMarkerRow?, key: String) -> String {
        guard let row else { return "—" }
        if let v = row.value { return "\(LabBookFormat.value(v, key: key)) \(row.unit)" }
        return row.valueText ?? "—"
    }

    private func lastTakenCaption(_ row: LabMarkerRow?) -> String {
        guard let row else { return String(localized: "no readings yet") }
        return String(localized: "last taken \(LabBookFormat.day(row.takenAt))")
    }

    private var detailBinding: Binding<KernLabMarkerKeyID?> {
        Binding(get: { detailKey.map(KernLabMarkerKeyID.init) }, set: { detailKey = $0?.id })
    }

    // MARK: Imports (the original's calls, unchanged)

    private func presentCsvImporter() {
        Task {
            guard let url = await DocumentPicker.importFile([.commaSeparatedText, .plainText]) else { return }
            importMarkersCsv(url: url)
        }
    }

    private func presentReportImporter() {
        Task {
            guard let url = await DocumentPicker.importFile([.pdf, .image]) else { return }
            prepareLabReport(url: url)
        }
    }

    private func prepareLabReport(url: URL) {
        reportImporting = true
        reportSummary = nil
        reportFailed = false
        Task {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let type = UTType(filenameExtension: url.pathExtension)
                let text: String
                if type?.conforms(to: .pdf) == true {
                    text = try LabReportPDFTextExtractor.text(from: url)
                } else {
                    text = try await LabReportImageTextExtractor.text(from: url)
                }
                let result = LabReportTextImport.parse(text: text)
                guard !result.textTooLarge else {
                    reportSummary = String(localized: "The extracted text is too large to review locally.")
                    reportFailed = true
                    reportImporting = false
                    return
                }
                guard !result.candidates.isEmpty else {
                    reportSummary = String(localized: "No recognisable readings were found. You can add them manually instead.")
                    reportFailed = true
                    reportImporting = false
                    return
                }
                reportCandidates = result.candidates
                showingReportReview = true
                reportSummary = String(localized: "Found \(result.candidates.count) readings to review. Nothing has been saved yet.")
            } catch {
                reportSummary = String(localized: "Couldn't read that PDF locally: \(error.localizedDescription)")
                reportFailed = true
                logImport("Lab Book PDF review failed")
            }
            reportImporting = false
        }
    }

    private func saveReportCandidates(_ candidates: [LabReportTextCandidate], on date: Date) async {
        guard !candidates.isEmpty, let store = await repo.storeHandle() else {
            reportSummary = String(localized: "Couldn't open the local store.")
            reportFailed = true
            return
        }
        let day = LabBookFormat.dayKey(date)
        let epoch = LabBookFormat.noonEpoch(day)
        let rows = candidates.map { candidate in
            LabMarkerRow(id: "\(candidate.markerKey)-\(epoch)-\(UUID().uuidString.prefix(8))",
                         deviceId: repo.deviceId, markerKey: candidate.markerKey,
                         category: candidate.category.rawValue, day: day, takenAt: epoch,
                         value: candidate.value, valueText: nil, unit: candidate.unit,
                         source: LabReportTextImport.sourceId, note: nil, referenceText: nil)
        }
        do {
            try await store.upsertLabMarkers(rows)
            await repo.refresh()
            await load()
            reportSummary = String(localized: "Saved \(rows.count) reviewed readings to your Lab Book.")
            reportFailed = false
            logImport("Lab Book PDF: \(rows.count) user-confirmed readings")
        } catch {
            reportSummary = String(localized: "Couldn't save the reviewed readings locally.")
            reportFailed = true
            logImport("Lab Book PDF save failed")
        }
    }

    private func importMarkersCsv(url: URL) {
        csvImporting = true
        lastNotice = nil
        lastNoticeFailed = false
        Task {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                let isWhoop = WhoopBiomarkerExportParser.matches(data: data)
                let result = isWhoop ? WhoopBiomarkerExportParser.parse(data: data) : LabMarkerCsvImport.parse(data: data)
                let sourceId = isWhoop ? WhoopBiomarkerExportParser.sourceId : LabMarkerCsvImport.sourceId
                guard !result.fileTooLarge else {
                    lastNotice = String(localized: "That file is too large for a markers CSV import.")
                    lastNoticeFailed = true
                    csvImporting = false
                    return
                }
                guard result.importedReadings > 0 else {
                    lastNotice = String(localized: "No usable rows found. Check the file has date, marker and value columns.")
                    lastNoticeFailed = true
                    logImport("Lab Book CSV: no usable rows (\(result.skippedRows) skipped)")
                    csvImporting = false
                    return
                }
                guard let store = await repo.storeHandle() else {
                    lastNotice = String(localized: "Couldn't open the local store.")
                    lastNoticeFailed = true
                    csvImporting = false
                    return
                }
                let rows = result.rows.map { r -> LabMarkerRow in
                    let epoch = LabBookFormat.noonEpoch(r.day)
                    return LabMarkerRow(id: "\(r.markerKey)-\(epoch)-\(UUID().uuidString.prefix(8))",
                                        deviceId: repo.deviceId, markerKey: r.markerKey,
                                        category: r.category.rawValue, day: r.day, takenAt: epoch,
                                        value: r.value, valueText: nil, unit: r.unit,
                                        source: sourceId, note: r.note, referenceText: nil)
                }
                try await store.upsertLabMarkers(rows)
                await repo.refresh()
                await load()
                var msg = String(localized: "Imported \(result.importedReadings) readings (\(result.distinctMarkers) markers)")
                if let a = result.earliestDay, let b = result.latestDay, a != b { msg += " · \(a)-\(b)" }
                if result.skippedRows > 0 {
                    msg += " · " + (result.skippedRows == 1 ? String(localized: "1 row skipped")
                                                            : String(localized: "\(result.skippedRows) rows skipped"))
                }
                if result.notMeasured > 0 {
                    msg += " · " + (result.notMeasured == 1 ? String(localized: "1 not measured")
                                                            : String(localized: "\(result.notMeasured) not measured"))
                }
                lastNotice = msg
                lastNoticeFailed = false
                logImport("Lab Book CSV: \(result.importedReadings) readings, \(result.distinctMarkers) markers, \(result.skippedRows) rejected")
            } catch {
                lastNotice = String(localized: "Import failed: \(error.localizedDescription)")
                lastNoticeFailed = true
                logImport("Lab Book CSV failed: \(error.localizedDescription)")
            }
            csvImporting = false
        }
    }

    /// Counts only, never a file name or a health value (the original's `logImport`).
    private func logImport(_ line: String) {
        live.append(log: "[\(AppModel.logTimeFormatter.string(from: Date()))] Import \(line)")
    }

    // MARK: Load, save, delete

    private func load() async {
        guard let store = await repo.storeHandle() else { return }
        var all: [LabMarkerRow] = []
        for category in LabMarkerCategory.allCases {
            let rows = (try? await store.labMarkers(deviceId: repo.deviceId, category: category.rawValue)) ?? []
            all.append(contentsOf: rows)
        }
        markers = all.sorted { $0.takenAt < $1.takenAt }
        #if DEBUG
        // As the original: `--demo-lab` shows a few blood values for screenshots; nothing is stored.
        if ProcessInfo.processInfo.arguments.contains("--demo-lab") {
            let now = Int(Date().timeIntervalSince1970)
            func row(_ key: String, _ value: Double, _ unit: String, _ age: Int, _ reference: String? = nil) -> LabMarkerRow {
                LabMarkerRow(id: "demo-\(key)-\(age)", deviceId: repo.deviceId, markerKey: key, category: "bloodPanel",
                             day: Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(now - age * 86_400))),
                             takenAt: now - age * 86_400, value: value, valueText: nil, unit: unit,
                             source: "manual", note: nil, referenceText: reference)
            }
            markers = [row("ldl", 3.9, "mmol/L", 200), row("ldl", 3.6, "mmol/L", 20), row("hba1c", 36, "mmol/mol", 20),
                       row("vitamin_d", 42, "nmol/L", 200), row("vitamin_d", 38, "nmol/L", 20),
                       row("ferritin", 120, "µg/L", 20, "30 - 200"), row("tsh", 2.1, "mIU/L", 20)]
        }
        #endif
        loaded = true
    }

    private func save(_ drafts: [LabMarkerRow]) async {
        guard !drafts.isEmpty, let store = await repo.storeHandle() else { return }
        let kept = (try? await store.upsertLabMarkers(drafts)) != nil
        if !kept {
            lastNotice = String(localized: "That reading was not saved. Note the number and try again.")
            lastNoticeFailed = true
        }
        await repo.refresh()
        await load()
    }

    private func delete(_ id: String) async {
        guard let store = await repo.storeHandle() else { return }
        _ = try? await store.deleteLabMarker(id: id)
        await repo.refresh()
        await load()
    }
}

private struct KernLabMarkerKeyID: Identifiable { let id: String }

/// Low, in range or high, as a small word in a colour that means it.
private struct KernLabStatusChip: View {
    let status: LabRangeStatus

    var body: some View {
        let color = status == .inRange ? Statement.good : KernSoft.amber
        Group {
            switch status {
            case .low: Text("low")
            case .inRange: Text("in range")
            case .high: Text("high")
            }
        }
        .font(.kern(.caption2, .semibold))
        .foregroundStyle(color)
        .padding(.horizontal, 7).padding(.vertical, 2)
        .background(color.opacity(0.16), in: Capsule())
    }
}

// MARK: - A sheet's frame: a Kern page in its own stack with Done or Cancel and Save

private struct KernLabSheet<Content: View>: View {
    let title: String
    var cancel: (() -> Void)? = nil
    var confirm: (title: String, enabled: Bool, action: () -> Void)? = nil
    var done: (() -> Void)? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        NavigationStack {
            StatementScreen { content() }
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .principal) { Text(verbatim: "") } }
                .toolbarBackground(.hidden, for: .navigationBar)
                .toolbar {
                    if let cancel {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel", action: cancel).foregroundStyle(Statement.dim)
                        }
                    }
                    if let confirm {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(confirm.title, action: confirm.action)
                                .font(.kern(.body, .semibold))
                                .foregroundStyle(confirm.enabled ? Statement.accent : Statement.dim)
                                .disabled(!confirm.enabled)
                        }
                    }
                    if let done {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done", action: done).foregroundStyle(Statement.accent)
                        }
                    }
                }
        }
        .tint(Statement.accent)
        .preferredColorScheme(.dark)
        .presentationDragIndicator(.visible)
    }
}

/// A labelled input box, as Kern's sheets draw one.
private struct KernLabField<Content: View>: View {
    let label: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.kern(.caption, .medium)).foregroundStyle(Statement.dim)
            content()
                .font(.kern(.body))
                .padding(.horizontal, 12).padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Statement.raised, in: RoundedRectangle(cornerRadius: KernRadius.small, style: .continuous))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - A marker: its course, a signal beside it, every reading

private struct KernMarkerDetailView: View {
    let markerKey: String
    let readings: [LabMarkerRow]
    let onDelete: (_ id: String) async -> Void

    @EnvironmentObject private var repo: Repository
    @Environment(\.dismiss) private var dismiss

    @State private var signal: MetricDescriptor?
    @State private var windowIndex = 1   // LabWindow.allCases: 7, 14, 30 days; 14 as the original
    @State private var pairs: [WindowedPair] = []
    @State private var correlation: Correlation?
    @State private var computing = false
    @State private var askDelete: LabMarkerRow?

    private var window: LabWindow { LabWindow.allCases[min(max(windowIndex, 0), LabWindow.allCases.count - 1)] }
    private var displayName: String {
        MarkerCatalog.definition(for: markerKey)?.displayName ?? LabBookView.humanise(markerKey)
    }
    private var unit: String { readings.last?.unit ?? MarkerCatalog.definition(for: markerKey)?.canonicalUnit ?? "" }
    private var numericReadings: [LabMarkerRow] { readings.filter { $0.value != nil } }

    var body: some View {
        KernLabSheet(title: displayName, done: { dismiss() }) {
            StatementHeader(title: displayName,
                            subtitle: readings.count == 1 ? String(localized: "1 reading · your own entries")
                                                          : String(localized: "\(readings.count) readings · your own entries"))
            trendCard
            if !numericReadings.isEmpty { compareCard }
            historyCard
            KernSettingsNote(text: String(localized: "A rating compares with your report's own range when you typed one in, otherwise with a general adult range. It can differ from your lab's and is no diagnosis. Ask your doctor about a result."))
        }
        .confirmationDialog("Delete this reading?", isPresented: Binding(get: { askDelete != nil }, set: { if !$0 { askDelete = nil } }),
                            titleVisibility: .visible, presenting: askDelete) { row in
            Button("Delete", role: .destructive) { Task { await onDelete(row.id) } }
        }
    }

    // Trend: descriptive arithmetic, never interpretation.

    private var trendCard: some View {
        StatementCard(lifted: true) {
            StatementCardTitle(title: "Trend", note: "your readings over time")
            if let last = readings.last {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(UnitFormatter.localizedMark(last.value.map { LabBookFormat.value($0, key: markerKey) } ?? (last.valueText ?? "—")))
                        .font(.kern(size: 40, .medium)).tracking(-0.5).monospacedDigit()
                    if last.value != nil { Text(last.unit).font(.kern(.subheadline)).foregroundStyle(Statement.dim) }
                    Spacer()
                    Text(LabBookFormat.day(last.takenAt)).font(.kern(.caption)).foregroundStyle(Statement.dim)
                }
            }
            let nums = numericReadings.compactMap(\.value)
            if nums.count > 1 {
                KernSpark(values: nums, color: Statement.vitals).frame(height: 64).padding(.vertical, 8)
            }
            Text(trendSentence).font(.kern(.subheadline)).foregroundStyle(Statement.body)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 4)
            if let ref = latestReferenceText {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("From your report").font(.kern(.caption2, .semibold)).foregroundStyle(Statement.dim)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Statement.raised, in: Capsule())
                    Text(ref).font(.kern(.footnote)).foregroundStyle(Statement.body)
                }
                .padding(.top, 8)
            }
        }
    }

    private var trendSentence: String {
        let nums = numericReadings
        guard let last = nums.last?.value else {
            return readings.last?.valueText.map { String(localized: "Latest entry: \($0).") } ?? String(localized: "No numeric readings yet.")
        }
        guard nums.count >= 2 else {
            return String(localized: "One reading so far: \(LabBookFormat.value(last, key: markerKey)) \(unit). Log a few more to see a trend.")
        }
        let shown = nums.suffix(3).compactMap(\.value)
        let arrowed = shown.map { LabBookFormat.value($0, key: markerKey) }.joined(separator: " → ")
        let first = shown.first ?? last
        if last > first { return String(localized: "Your last \(shown.count) readings: \(arrowed) \(unit), trending up.") }
        if last < first { return String(localized: "Your last \(shown.count) readings: \(arrowed) \(unit), trending down.") }
        return String(localized: "Your last \(shown.count) readings: \(arrowed) \(unit), holding steady.")
    }

    private var latestReferenceText: String? {
        readings.last(where: { $0.referenceText?.isEmpty == false })?.referenceText
    }

    // Compare with a signal (the original's pairing and its restrained words).

    private var compareCard: some View {
        StatementCard {
            StatementCardTitle(title: "Compare with a signal", note: String(localized: "\(window.phrase) before each reading"))
            HStack(spacing: 10) {
                signalMenu
                Spacer(minLength: 8)
                KernSegment(labels: LabWindow.allCases.map(\.label), selection: $windowIndex)
                    .fixedSize()
                    .accessibilityLabel("Trailing window")
            }
            .padding(.bottom, 8)
            if signal == nil {
                Text(String(localized: "Pick a wearable signal (resting HR, HRV, sleep, Charge, weight…) to line it up against this marker. Kern averages the signal over the \(window.phrase) before each reading."))
                    .font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                resultBlock
            }
        }
        .task(id: "\(signal?.id ?? "")|\(window.rawValue)|\(repo.refreshSeq)") { await recompute() }
    }

    private var signalMenu: some View {
        Menu {
            ForEach(LabBookSignals.options) { metric in
                Button { signal = metric } label: {
                    Label(metric.title, systemImage: signal?.id == metric.id ? "checkmark" : metric.icon)
                }
            }
            if signal != nil {
                Divider()
                Button(role: .destructive) { signal = nil } label: { Label("Clear", systemImage: "xmark") }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: signal == nil ? "plus.circle.fill" : "waveform.path.ecg")
                Text(signal?.title ?? String(localized: "Choose a signal")).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold))
            }
            .font(.kern(.subheadline, .semibold))
            .foregroundStyle(Statement.accent)
            .frame(minHeight: 44)
        }
        .accessibilityLabel("Choose a wearable signal to compare")
    }

    @ViewBuilder private var resultBlock: some View {
        let n = pairs.count
        if computing {
            Text("Lining them up…").font(.kern(.subheadline)).foregroundStyle(Statement.dim)
        } else if n < LabBookSignals.floor {
            Text(n == 0
                 ? String(localized: "No overlap yet between this marker and \(signal?.title.lowercased() ?? String(localized: "that signal")). Log a few more readings (and keep wearing your strap).")
                 : (n == 1
                    ? String(localized: "1 reading lines up so far, not enough to read a trend yet (Kern waits for \(LabBookSignals.floor)).")
                    : String(localized: "\(n) readings line up so far, not enough to read a trend yet (Kern waits for \(LabBookSignals.floor)).")))
                .font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                .fixedSize(horizontal: false, vertical: true)
        } else if let c = correlation {
            pairResult(c, n: n)
        } else {
            Text(String(localized: "\(n) readings line up, but there isn't enough variation to compute a relationship."))
                .font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func pairResult(_ c: Correlation, n: Int) -> some View {
        let tint = (c.r >= 0 ? Statement.good : Statement.heart).opacity(0.55 + 0.45 * min(abs(c.r), 1.0))
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("\(displayName) ↔ \(signal?.title ?? "")").font(.kern(.subheadline, .semibold)).lineLimit(2)
                Spacer(minLength: 6)
                Text("r = \(LabBookSignals.signedR(c.r))").font(.kern(.title3, .semibold)).monospacedDigit().foregroundStyle(tint)
            }
            KernBar(fraction: min(abs(c.r), 1), color: tint, height: 6)
            Text(LabBookSignals.insightSentence(markerName: displayName,
                                                signalName: signal?.title ?? String(localized: "the signal"), r: c.r))
                .font(.kern(.subheadline)).foregroundStyle(Statement.body)
                .fixedSize(horizontal: false, vertical: true)
            Text(String(localized: "\(n) readings used · \(LabBookSignals.strengthWord(c.r)) \(LabBookSignals.directionWord(c.r)) association. This is your own data sitting side by side. It's not a medical finding, and it shows association, not cause."))
                .font(.kern(.caption)).foregroundStyle(Statement.dim)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    // Every reading, newest first.

    private var historyCard: some View {
        StatementCard {
            StatementCardTitle(title: "History", note: "every reading you've entered")
            ForEach(Array(readings.reversed().enumerated()), id: \.element.id) { index, row in
                if index > 0 { StatementRule() }
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(valueLabel(row)).font(.kern(.subheadline, .semibold)).monospacedDigit()
                        Text(LabBookFormat.dayFromKey(row.day)).font(.kern(.caption)).foregroundStyle(Statement.dim)
                        if let note = row.note, !note.isEmpty {
                            Text(note).font(.kern(.caption)).foregroundStyle(Statement.body)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 8)
                    Button { askDelete = row } label: {
                        Image(systemName: "trash").font(.system(size: 13, weight: .semibold)).foregroundStyle(Statement.heart)
                            .frame(width: 36, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.kernPlain)
                    .accessibilityLabel("Delete this reading")
                }
                .padding(.vertical, 8)
            }
        }
    }

    private func valueLabel(_ row: LabMarkerRow) -> String {
        if let v = row.value { return "\(LabBookFormat.value(v, key: markerKey)) \(row.unit)" }
        return row.valueText ?? "—"
    }

    private func recompute() async {
        guard let signal else { pairs = []; correlation = nil; return }
        computing = true
        defer { computing = false }
        let markerSeries = await repo.series(key: markerKey, source: WhoopStore.labBookSourceId)
        let wearable = await repo.exploreSeries(key: signal.key, source: signal.source)
        let built = LabBookProjection.pairMarkerToWearable(marker: markerSeries, wearable: wearable, windowDays: window.days)
        pairs = built
        correlation = built.count >= LabBookSignals.floor
            ? CorrelationEngine.pearson(LabBookProjection.correlationInput(built))
            : nil
    }
}

// MARK: - Add a reading (the original MarkerEditorView's inputs and rows)

private struct KernMarkerEditorView: View {
    let onSave: (_ drafts: [LabMarkerRow]) async -> Void

    @EnvironmentObject private var repo: Repository
    @Environment(\.dismiss) private var dismiss

    @State private var selection: MarkerDefinition?
    @State private var customName = ""
    @State private var customUnit = ""
    @State private var addingCustom = false
    @State private var search = ""
    @State private var valueText = ""
    @State private var diastolicText = ""
    @State private var unit = ""
    @State private var unitChoice = 0
    @State private var takenAt = Date()
    @State private var note = ""
    @State private var referenceText = ""
    @State private var saving = false

    private enum Field: Hashable { case value, diastolic, note, reference, customName, customUnit }
    @FocusState private var focused: Field?

    var body: some View {
        KernLabSheet(title: "Add a reading", cancel: { dismiss() },
                     confirm: (String(localized: "Save"), !drafts.isEmpty && !saving, { save() })) {
            StatementHeader(title: "Add a reading",
                            subtitle: String(localized: "Type in a number from your own report. It stays on \(Platform.deviceNounPhrase)."))
                // Inside the sheet's stack, so the keyboard's Done shows (the decimal pad has no return key).
                .toolbar {
                    ToolbarItemGroup(placement: .keyboard) {
                        Spacer()
                        Button("Done") { focused = nil }
                    }
                }
            StatementSectionLabel(text: "Marker")
            StatementCard {
                if addingCustom {
                    customMarkerFields
                } else if let selection {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(selection.displayName).font(.kern(.headline))
                            Text(selection.category.displayName).font(.kern(.caption)).foregroundStyle(Statement.dim)
                        }
                        Spacer()
                        Button("Change") { reset() }
                            .font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.accent)
                            .buttonStyle(.kernPlain).kernReach()
                            .accessibilityLabel("Change marker")
                    }
                    .frame(minHeight: 44)
                } else {
                    catalogPicker
                }
            }
            if selection != nil || addingCustom {
                StatementSectionLabel(text: "Reading")
                StatementCard {
                    VStack(alignment: .leading, spacing: 14) {
                        if isBloodPressure { bloodPressureFields } else { valueField }
                        DatePicker("Date taken", selection: $takenAt, in: ...Date(), displayedComponents: [.date, .hourAndMinute])
                            .font(.kern(.body))
                            .accessibilityLabel("Date and time taken")
                        KernLabField(label: String(localized: "Note (optional)")) {
                            TextField("e.g. fasting, morning draw", text: $note)
                                .focused($focused, equals: .note)
                                .accessibilityLabel("Optional note")
                        }
                        KernLabField(label: String(localized: "Reference range from my report (optional)")) {
                            TextField("e.g. 2.0-5.0 (your report's own range)", text: $referenceText)
                                .focused($focused, equals: .reference)
                                .accessibilityLabel("Reference range from your own report, optional")
                        }
                        Text("Kern never fills this in. It only shows back exactly what you type from your own report.")
                            .font(.kern(.caption)).foregroundStyle(Statement.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 4)
                }
            }
            KernSettingsNote(text: String(localized: "Lab Book keeps your own numbers. It doesn't test, read, or judge them, and it's not medical advice. Everything stays on \(Platform.deviceNounPhrase)."))
            Button { save() } label: { Text(saving ? "Saving…" : "Save reading") }
                .buttonStyle(KernButtonStyle(kind: .primary))
                .disabled(drafts.isEmpty || saving)
                .accessibilityLabel("Save reading")
        }
    }

    // The catalog, searchable, with a custom marker at its foot.

    private var filteredCatalog: [MarkerDefinition] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return MarkerCatalog.builtIn }
        return MarkerCatalog.builtIn.filter { $0.displayName.lowercased().contains(q) || $0.key.contains(q) }
    }

    @ViewBuilder private var catalogPicker: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Statement.dim)
            TextField("Search markers (e.g. LDL, ferritin)", text: $search).font(.kern(.subheadline))
                .accessibilityLabel("Search markers")
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .background(Statement.raised, in: RoundedRectangle(cornerRadius: KernRadius.small, style: .continuous))
        .padding(.bottom, 6)
        let list = filteredCatalog
        ForEach(Array(list.enumerated()), id: \.element.key) { index, def in
            if index > 0 { StatementRule() }
            Button { choose(def) } label: {
                KernRow(label: def.displayName, detail: def.category.displayName, stacked: true) {
                    Text(def.canonicalUnit).font(.kern(.caption)).monospacedDigit().foregroundStyle(Statement.dim)
                }
            }
            .buttonStyle(.kernPlain)
            .accessibilityLabel("\(def.displayName), \(def.canonicalUnit)")
        }
        if list.isEmpty {
            Text("No match. Add it as a custom marker below.").font(.kern(.caption)).foregroundStyle(Statement.dim)
                .padding(.vertical, 8)
        }
        StatementRule()
        Button { addingCustom = true; focused = .customName } label: {
            HStack(spacing: 10) {
                Image(systemName: "plus.circle.fill").font(.system(size: 18)).foregroundStyle(Statement.accent)
                Text("Add a custom marker").font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.accent)
                Spacer()
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.kernPlain)
    }

    private var customMarkerFields: some View {
        VStack(alignment: .leading, spacing: 12) {
            KernLabField(label: String(localized: "Name")) {
                TextField("e.g. Magnesium", text: $customName)
                    .focused($focused, equals: .customName)
                    .accessibilityLabel("Custom marker name")
            }
            KernLabField(label: String(localized: "Unit")) {
                TextField("e.g. mmol/L", text: $customUnit)
                    .focused($focused, equals: .customUnit)
                    .accessibilityLabel("Custom marker unit")
            }
            Button("Back to the marker list") { addingCustom = false }
                .font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.accent)
                .buttonStyle(.kernPlain).kernReach()
        }
        .padding(.vertical, 4)
    }

    private var valueField: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Value").font(.kern(.caption, .medium)).foregroundStyle(Statement.dim)
                Spacer()
                if unitOptions.count > 1 {
                    KernSegment(labels: unitOptions, selection: $unitChoice).fixedSize().accessibilityLabel("Unit")
                }
            }
            HStack(spacing: 8) {
                TextField("e.g. 3.1", text: $valueText)
                    .font(.kern(.title3, .semibold)).monospacedDigit()
                    .keyboardType(.decimalPad)
                    .focused($focused, equals: .value)
                Text(activeUnit).font(.kern(.footnote)).foregroundStyle(Statement.dim)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(Statement.raised, in: RoundedRectangle(cornerRadius: KernRadius.small, style: .continuous))
            if unitOptions.count > 1 {
                Text(String(localized: "Stored as \(MarkerUnits.canonicalUnit(for: markerKey, fallback: unit)). \(conversionNote)"))
                    .font(.kern(.caption)).foregroundStyle(Statement.dim)
            }
        }
    }

    private var bloodPressureFields: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                numberBox(String(localized: "Systolic"), placeholder: String(localized: "e.g. 120"), text: $valueText, field: .value)
                    .accessibilityLabel("Systolic blood pressure in mmHg")
                numberBox(String(localized: "Diastolic"), placeholder: String(localized: "e.g. 80"), text: $diastolicText, field: .diastolic)
                    .accessibilityLabel("Diastolic blood pressure in mmHg")
            }
            Text("Entered together; stored as two markers so each lines up cleanly against your signals.")
                .font(.kern(.caption)).foregroundStyle(Statement.dim)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func numberBox(_ label: String, placeholder: String, text: Binding<String>, field: Field) -> some View {
        KernLabField(label: label) {
            HStack(spacing: 6) {
                TextField(placeholder, text: text)
                    .font(.kern(.title3, .semibold)).monospacedDigit()
                    .keyboardType(.decimalPad)
                    .focused($focused, equals: field)
                Text("mmHg").font(.kern(.footnote)).foregroundStyle(Statement.dim)
            }
        }
    }

    private func choose(_ def: MarkerDefinition) {
        selection = def
        unit = def.canonicalUnit
        unitChoice = 0
        focused = .value
    }

    private func reset() {
        selection = nil
        valueText = ""
        diastolicText = ""
        unitChoice = 0
        search = ""
    }

    private var markerKey: String {
        if let selection { return selection.key }
        return MarkerUnits.slug(customName)
    }

    private var category: LabMarkerCategory { selection?.category ?? .other }
    private var isBloodPressure: Bool { markerKey == LabBookProjection.bpSystolicKey }

    private var unitOptions: [String] {
        if addingCustom { return [customUnit.isEmpty ? "" : customUnit] }
        return MarkerUnits.options(for: markerKey, canonical: unit)
    }

    private var activeUnit: String {
        guard unitOptions.indices.contains(unitChoice) else { return unit }
        return unitOptions[unitChoice]
    }

    private var conversionNote: String {
        guard unitOptions.count > 1, activeUnit != MarkerUnits.canonicalUnit(for: markerKey, fallback: unit),
              let factor = MarkerUnits.factorToCanonical(markerKey: markerKey, from: activeUnit) else { return "" }
        return String(localized: "× \(MarkerUnits.factorLabel(factor)) on save.")
    }

    private var drafts: [LabMarkerRow] {
        if addingCustom {
            guard !customName.trimmingCharacters(in: .whitespaces).isEmpty,
                  !customUnit.trimmingCharacters(in: .whitespaces).isEmpty,
                  let v = parsed(valueText) else { return [] }
            return [row(key: markerKey, category: .other, value: v, unit: customUnit)]
        }
        guard selection != nil else { return [] }
        if isBloodPressure {
            guard let sys = parsed(valueText), let dia = parsed(diastolicText) else { return [] }
            return [row(key: LabBookProjection.bpSystolicKey, category: .bloodPressure, value: sys, unit: "mmHg"),
                    row(key: LabBookProjection.bpDiastolicKey, category: .bloodPressure, value: dia, unit: "mmHg")]
        }
        guard let raw = parsed(valueText) else { return [] }
        let canonical = MarkerUnits.canonicalUnit(for: markerKey, fallback: unit)
        let stored = MarkerUnits.toCanonical(markerKey: markerKey, value: raw, from: activeUnit)
        return [row(key: markerKey, category: category, value: stored, unit: canonical)]
    }

    private func row(key: String, category: LabMarkerCategory, value: Double, unit: String) -> LabMarkerRow {
        let trimmedNote = note.trimmingCharacters(in: .whitespaces)
        let trimmedRef = referenceText.trimmingCharacters(in: .whitespaces)
        let epoch = Int(takenAt.timeIntervalSince1970)
        return LabMarkerRow(id: "\(key)-\(epoch)-\(UUID().uuidString.prefix(8))", deviceId: repo.deviceId,
                            markerKey: key, category: category.rawValue, day: LabBookFormat.dayKey(takenAt),
                            takenAt: epoch, value: value, valueText: nil, unit: unit, source: "manual",
                            note: trimmedNote.isEmpty ? nil : trimmedNote,
                            referenceText: trimmedRef.isEmpty ? nil : trimmedRef)
    }

    private func parsed(_ s: String) -> Double? { Double(s.trimmingCharacters(in: .whitespaces)) }

    private func save() {
        let rows = drafts
        guard !rows.isEmpty else { return }
        saving = true
        Task {
            await onSave(rows)
            dismiss()
        }
    }
}

// MARK: - Review what a report gave (nothing is saved until confirmed)

private struct KernLabReportReviewView: View {
    let candidates: [LabReportTextCandidate]
    let onSave: (Date, [LabReportTextCandidate]) async -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedIDs: Set<String>
    @State private var reportDate = Date()
    @State private var saving = false

    init(candidates: [LabReportTextCandidate], onSave: @escaping (Date, [LabReportTextCandidate]) async -> Void) {
        self.candidates = candidates
        self.onSave = onSave
        _selectedIDs = State(initialValue: Set(candidates.map(\.id)))
    }

    private var selected: [LabReportTextCandidate] { candidates.filter { selectedIDs.contains($0.id) } }

    private var saveTitle: String {
        saving ? String(localized: "Saving…")
            : (selected.count == 1 ? String(localized: "Save 1 reading") : String(localized: "Save \(selected.count) readings"))
    }

    var body: some View {
        KernLabSheet(title: "Review report readings", cancel: { dismiss() },
                     confirm: (String(localized: "Save"), !selected.isEmpty && !saving, { save() })) {
            StatementHeader(title: "Review report readings", subtitle: "Nothing is saved until you confirm.")
            KernSettingsNote(text: String(localized: "These are local text matches from the PDF, not medical interpretations. Check each value against your report and deselect anything you do not want to keep."))
            StatementCard {
                DatePicker("Report date", selection: $reportDate, displayedComponents: .date)
                    .font(.kern(.body)).frame(minHeight: 44)
            }
            StatementCard {
                ForEach(Array(candidates.enumerated()), id: \.element.id) { index, candidate in
                    if index > 0 { StatementRule() }
                    KernSettingsToggle(title: MarkerCatalog.definition(for: candidate.markerKey)?.displayName ?? candidate.markerKey,
                                       detail: "\(LabBookFormat.value(candidate.value, key: candidate.markerKey)) \(candidate.unit)",
                                       isOn: Binding(get: { selectedIDs.contains(candidate.id) },
                                                     set: { included in
                                                         if included { selectedIDs.insert(candidate.id) }
                                                         else { selectedIDs.remove(candidate.id) }
                                                     }))
                }
            }
            Button(saveTitle) { save() }
                .buttonStyle(KernButtonStyle(kind: .primary))
                .disabled(selected.isEmpty || saving)
        }
    }

    private func save() {
        saving = true
        Task {
            await onSave(reportDate, selected)
            saving = false
            dismiss()
        }
    }
}

// MARK: - What Lab Book is (and isn't)

private struct KernLabBookDisclaimerView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        KernLabSheet(title: "About Lab Book", done: { dismiss() }) {
            StatementHeader(title: "About Lab Book", subtitle: "A private notebook, not a medical service.")
            StatementCard {
                VStack(alignment: .leading, spacing: 12) {
                    bullet(String(localized: "Kern stores and lines up the numbers you confirm yourself. It can recognise text locally for review, but does not give medical advice or diagnose anything."))
                    bullet(String(localized: "Anything you see here (including any side-by-side trend) is your own information shown back to you. It's an association, never a cause, and never a medical finding."))
                    bullet(String(localized: "Kern never decides whether a value is \"normal,\" \"high,\" or \"low.\" Any reference range shown is exactly what you typed from your own report."))
                    bullet(String(localized: "Your records never leave \(Platform.deviceNounPhrase). There's no account, no cloud, no Kern server. Because Kern is an independent app you run yourself (not a healthcare provider), it isn't \"HIPAA-covered,\" and that protection doesn't apply here; the safety comes from the data being local-only and yours."))
                    bullet(String(localized: "Always rely on your doctor, pharmacist, or a qualified professional to interpret results and make decisions. If a number worries you, talk to them, not to an app."))
                }
                .padding(.vertical, 4)
            }
            Button("Got it") { dismiss() }.buttonStyle(KernButtonStyle(kind: .primary))
        }
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Circle().fill(Statement.vitals).frame(width: 6, height: 6).padding(.top, 7).accessibilityHidden(true)
            Text(text).font(.kern(.subheadline)).foregroundStyle(Statement.body)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
