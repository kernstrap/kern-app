import SwiftUI
import WhoopStore

/// LOCAL PATCH 73: ECG on the Heart page. The reading itself, its saving and its screens are upstream's
/// (`EcgReadingController`, `EcgReadingSheet`, `EcgReadingsScreen`); this is only the way in, which upstream
/// keeps on the Devices card behind an Experimental switch. The switch is on by default in this build
/// (`StrandiOSApp.init`). The strap must report itself as an MG, or nothing is sent.
struct KernEcgCard: View {
    @EnvironmentObject private var model: AppModel

    var body: some View { KernEcgCardBody(controller: model.ecgReading) }
}

private struct KernEcgCardBody: View {
    @ObservedObject var controller: EcgReadingController
    @EnvironmentObject private var repo: Repository
    @State private var readings: [EcgReadingRow] = []
    @State private var taking = false

    var body: some View {
        StatementCard {
            StatementCardTitle(title: "ECG", note: readings.isEmpty ? nil : "\(readings.count) saved")
            if let last = readings.first {
                KernPageLink("ecg-reading-\(last.id)") {
                    KernEcgReadingDetailView(reading: last)   // LOCAL PATCH 216: Kern's page
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(EcgCategoryText.title(last.category)).font(.kern(.body))
                            Text(Date(timeIntervalSince1970: TimeInterval(last.startTs)),
                                 format: .dateTime.weekday(.abbreviated).day().month().hour().minute())
                                .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        }
                        Spacer(minLength: 8)
                        if let hr = last.averageHr {
                            Text("\(hr) bpm").font(.kern(.body).monospacedDigit()).foregroundStyle(Statement.dim)
                        }
                        Image(systemName: "chevron.right").font(.kern(.footnote, .semibold)).foregroundStyle(Statement.dim)
                    }
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.kernPlain)
                StatementRule()
            }
            // LOCAL PATCH 184: the shared button look.
            Button { taking = true } label: { Label("Take an ECG", systemImage: "waveform.path.ecg") }
                .buttonStyle(KernButtonStyle(tint: Statement.heart))
                .padding(.top, 8)
            if !readings.isEmpty {
                KernPageLink("ecg") { KernEcgPage() } label: { Text("All saved ECGs") }
                    .buttonStyle(KernButtonStyle(kind: .secondary, tint: Statement.heart))
            }
            Text("Thirty seconds with a finger and thumb of the other hand on the strap's clasp. The result is the strap's own and is not a medical test.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.top, 4)
                .fixedSize(horizontal: false, vertical: true)
        }
        .sheet(isPresented: $taking) {
            KernEcgReadingSheet(controller: controller, onClose: { taking = false })   // LOCAL PATCH 216: Kern's sheet
                .environmentObject(repo)
        }
        .task(id: controller.savedRevision) {
            guard let store = await repo.storeHandle() else { return }
            readings = (try? await store.ecgReadings()) ?? []
        }
    }
}

/// LOCAL PATCH 184: Saved ECGs as a Kern page. Upstream's screen (`EcgReadingsScreen`) is a system list in the
/// system font and blue; this shows the same readings, opens the same detail pages and takes a reading with the
/// same sheet. A strap reading is deleted with a long press (upstream: a swipe). The Apple Watch part keeps
/// upstream's switch (`noopEcgAppleWatchLoaded`): once loaded, it loads by itself.
struct KernEcgPage: View {
    @EnvironmentObject private var model: AppModel
    var body: some View { KernEcgPageBody(controller: model.ecgReading) }
}

private struct KernEcgPageBody: View {
    @ObservedObject var controller: EcgReadingController
    @EnvironmentObject private var repo: Repository
    @AppStorage(PuffinExperiment.ecgKey) private var ecgEnabled = false
    @State private var readings: [EcgReadingRow] = []
    @State private var loaded = false
    @State private var taking = false
    @State private var watchToken = 0

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Saved ECGs", subtitle: "From the strap, and Apple Watch beside it")
            if ecgEnabled {
                Button { taking = true } label: { Label("Take an ECG", systemImage: "waveform.path.ecg") }
                    .buttonStyle(KernButtonStyle(tint: Statement.heart))
            }
            StatementSectionLabel(text: "Strap")   // LOCAL PATCH 192: was "WHOOP MG" in capitals beside "Apple Watch"
            StatementCard {
                if loaded && readings.isEmpty {
                    Text("No saved ECGs yet. The strap has to be connected to take one.")
                        .font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                        .fixedSize(horizontal: false, vertical: true).padding(.vertical, 8)
                }
                ForEach(Array(readings.enumerated()), id: \.element.id) { index, reading in
                    if index > 0 { StatementRule() }
                    KernPageLink("ecg-reading-\(reading.id)") { KernEcgReadingDetailView(reading: reading) } label: {   // LOCAL PATCH 216
                        KernEcgRow(reading: reading)
                    }
                    .buttonStyle(.kernPlain)
                    .contextMenu {
                        Button(role: .destructive) { delete(reading) } label: { Label("Delete", systemImage: "trash") }
                    }
                }
            }
            StatementSectionLabel(text: "Apple Watch")
            KernAppleWatchEcgCard(noopReadings: readings, refreshToken: watchToken)
            // LOCAL PATCH (Kern 1.1.6): say plainly it is not a diagnosis, and point at a doctor.
            Text("Thirty seconds with a finger and thumb of the other hand on the strap's clasp. The result is the strap's own and is not a medical test. It is not a diagnosis. If you are worried about your heart, talk to a doctor. Apple Watch readings are read from Apple Health, not stored by Kern.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 16)
                .fixedSize(horizontal: false, vertical: true)
        }
        .refreshable { await load(); watchToken &+= 1 }
        .kernPage("Saved ECGs")
        .toolbar { ToolbarItem(placement: .primaryAction) { KernEcgInfoButton() } }
        .sheet(isPresented: $taking) {
            KernEcgReadingSheet(controller: controller, onClose: { taking = false }).environmentObject(repo)   // LOCAL PATCH 216
        }
        .task(id: controller.savedRevision) { await load() }
    }

    private func load() async {
        guard let store = await repo.storeHandle() else { return }
        let rows = (try? await store.ecgReadings()) ?? []
        guard !Task.isCancelled else { return }
        readings = rows
        loaded = true
    }

    private func delete(_ reading: EcgReadingRow) {
        readings.removeAll { $0.id == reading.id }
        Task {
            guard let store = await repo.storeHandle() else { return }
            try? await store.deleteEcgReading(id: reading.id)
        }
    }
}

private struct KernEcgRow: View {
    let reading: EcgReadingRow
    @EnvironmentObject private var repo: Repository
    @State private var trace: [Double] = []

    var body: some View {
        HStack(spacing: 12) {
            EcgMiniTrace(values: trace, tint: EcgCategoryText.tint(reading.category))
                .frame(width: 84, height: 40)
                .task(id: reading.id) {
                    guard trace.isEmpty, let store = await repo.storeHandle(),
                          let packets = try? await store.ecgReadingPackets(id: reading.id) else { return }
                    trace = EcgMiniTrace.excerpt(EcgSamples.flatten(packets))
                }
            VStack(alignment: .leading, spacing: 2) {
                Text(EcgCategoryText.title(reading.category)).font(.kern(.body)).foregroundStyle(Statement.text)
                Text(Date(timeIntervalSince1970: TimeInterval(reading.startTs)),
                     format: .dateTime.weekday(.abbreviated).day().month().hour().minute())
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim)
            }
            Spacer(minLength: 8)
            if let hr = reading.averageHr {
                Text("\(hr) bpm").font(.kern(.body).monospacedDigit()).foregroundStyle(Statement.dim)
            }
            Image(systemName: "chevron.right").font(.kern(.footnote, .semibold)).foregroundStyle(Statement.dim)
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }
}

/// LOCAL PATCH 184: upstream's `AppleWatchEcgSection` as a Kern card (same source, same detail page).
private struct KernAppleWatchEcgCard: View {
    let noopReadings: [EcgReadingRow]
    var refreshToken = 0
    @State private var ecgs: [AppleWatchEcg] = []
    @State private var state: LoadState = .idle
    @AppStorage("noopEcgAppleWatchLoaded") private var loadedBefore = false
    private enum LoadState { case idle, loading, loaded, failed }

    var body: some View {
        StatementCard {
            switch state {
            case .idle:
                Button { Task { await load() } } label: { Label("Load Apple Watch ECGs", systemImage: "applewatch") }
                    .buttonStyle(KernButtonStyle(kind: .secondary, compact: true)).padding(.vertical, 6)
            case .loading:
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Reading Apple Health…").font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                }
                .padding(.vertical, 10)
            case .failed:
                Text("Apple Health did not return ECGs.").font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                    .padding(.top, 8)
                Button { Task { await load() } } label: { Text("Try again") }
                    .buttonStyle(KernButtonStyle(kind: .secondary, compact: true)).padding(.vertical, 6)
            case .loaded:
                if ecgs.isEmpty {
                    Text("No Apple Watch ECGs found, or Kern is not allowed to read them. Apple Health settings decide that.")
                        .font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                        .fixedSize(horizontal: false, vertical: true).padding(.vertical, 8)
                }
                ForEach(Array(ecgs.enumerated()), id: \.element.id) { index, ecg in
                    if index > 0 { StatementRule() }
                    KernPageLink("watch-ecg-\(ecg.id)") { KernAppleWatchEcgDetailView(ecg: ecg, noopReadings: noopReadings) } label: {   // LOCAL PATCH 216
                        HStack(spacing: 12) {
                            Image(systemName: "applewatch").font(.kern(.body)).foregroundStyle(Statement.dim).frame(width: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(AppleWatchEcgSource.title(ecg.classification)).font(.kern(.body))
                                    .foregroundStyle(Statement.text)
                                Text(ecg.start, format: .dateTime.weekday(.abbreviated).day().month().hour().minute())
                                    .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                            }
                            Spacer(minLength: 8)
                            if let hr = ecg.averageHeartRate {
                                Text("\(Int(hr.rounded())) bpm").font(.kern(.body).monospacedDigit())
                                    .foregroundStyle(Statement.dim)
                            }
                            Image(systemName: "chevron.right").font(.kern(.footnote, .semibold)).foregroundStyle(Statement.dim)
                        }
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.kernPlain)
                }
            }
        }
        .task(id: refreshToken) {
            if loadedBefore || refreshToken > 0 { await load() }
        }
    }

    private func load() async {
        guard state != .loading else { return }
        loadedBefore = true
        state = .loading
        do {
            try await AppleWatchEcgSource.requestAccess()
            ecgs = try await AppleWatchEcgSource.recent()
            state = .loaded
        } catch {
            state = .failed
        }
    }
}
