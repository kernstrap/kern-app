import SwiftUI
import AppIntents   // LOCAL PATCH 209: ShortcutsLink on the Siri page
import StrandDesign
import WhoopStore

// LOCAL PATCH 104 (not upstream): the Help, Import and About pages of Settings in Kern's look. They are hubs
// over upstream's screens, with the same destinations and calls as SettingsView's Guides, Apple Health &
// imports, Diagnostics (raw sensor CSV, This iPhone) and About cards. The screens they open (Test Centre, the
// guides themselves) are still upstream's; Data Sources and Storage are Kern's since patch 106.

private struct KernHubLabel: View {
    let title: String
    var detail: String? = nil
    var symbol: String? = nil
    var tint: Color = Statement.accent

    var body: some View {
            HStack(spacing: 12) {
                if let symbol {
                    Image(systemName: symbol).font(.kern(size: 15, .semibold)).foregroundStyle(tint)   // LOCAL PATCH 184: shared size
                        .frame(width: 32, height: 32).background(tint.opacity(0.18), in: Circle())
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.kern(.body)).foregroundStyle(Statement.text)
                    if let detail {
                        Text(detail).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.kern(.footnote, .semibold)).foregroundStyle(Statement.dim)
            }
            // LOCAL PATCH 193: room above and below; a row whose line under the name runs to three lines
            // (Guides) was taller than the 50 points and touched the next row.
            .padding(.vertical, 6)
            .frame(minHeight: 50).contentShape(Rectangle())
    }
}

/// A row that opens a sheet or runs something.
private struct KernHubRow: View {
    let title: String
    var detail: String? = nil
    var symbol: String? = nil
    var tint: Color = Statement.accent
    let action: () -> Void

    var body: some View {
        Button(action: action) { KernHubLabel(title: title, detail: detail, symbol: symbol, tint: tint) }
            .buttonStyle(.kernPlain)
    }
}

/// LOCAL PATCH 193: a row that opens a page, by value (`KernSettingsRoute`).
private struct KernHubLink: View {
    let route: KernSettingsRoute
    let title: String
    var detail: String? = nil
    var symbol: String? = nil
    var tint: Color = Statement.accent

    var body: some View {
        NavigationLink(value: route) { KernHubLabel(title: title, detail: detail, symbol: symbol, tint: tint) }
            .buttonStyle(.kernPlain)
    }
}

// MARK: - Guides

struct KernGuidesView: View {
    @State private var howItWorks = false
    @State private var scoring = false

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Guides", subtitle: "")   // LOCAL PATCH 184
            StatementCard {
                KernHubRow(title: "How Kern works", detail: "Sleep sorting, scores, recording, and where your numbers come from",
                           symbol: "questionmark", tint: Statement.accent) { howItWorks = true }
                StatementRule()
                KernHubRow(title: "How your scores work", detail: "Charge, Strain and Rest, and how they differ from the strap maker's scores",
                           symbol: "function", tint: Statement.sleep) { scoring = true }
                StatementRule()
                KernHubLink(route: .original(.watchData), title: "About Apple Watch data",
                            detail: "What a watch alone does well, and where it is lighter than a strap",
                            symbol: "applewatch", tint: Statement.heart)
                StatementRule()
                KernHubLink(route: .original(.strapLimits), title: "What each strap can do", detail: "Gen 4 compared with Gen 5",
                            symbol: "list.bullet.rectangle", tint: Statement.good)
            }
        }
        .kernPage("Guides")   // LOCAL PATCH 184: one page title, in the page
        // LOCAL PATCH 213: the original guides in Kern's ground, type and dark scheme.
        .sheet(isPresented: $howItWorks) { KernHowNoopWorksView(onClose: { howItWorks = false }) }   // LOCAL PATCH 216
        .sheet(isPresented: $scoring) { KernScoringGuideView(onClose: { scoring = false }) }   // LOCAL PATCH 216
    }
}

// LOCAL PATCH 193: the "Imports and connections" hub is gone. It was three rows (Data sources, Apple Health,
// Storage) behind a page of one row; Settings' first page opens Data sources itself, which links Storage.

// MARK: - Diagnostics

struct KernDiagnosticsView: View {
    var body: some View {
        StatementScreen {
            StatementHeader(title: "Diagnostics", subtitle: "")   // LOCAL PATCH 184
            KernDiagnosticsSections()
        }
        .kernPage("Diagnostics")   // LOCAL PATCH 184: one page title, in the page
    }
}

/// LOCAL PATCH (Kern 1.1.1): Diagnostics' cards, shown on the Help page itself (Help and diagnostics was a page of
/// four links, two of them to pages of their own). `testCentre` adds the Test Centre row to the first card.
struct KernDiagnosticsSections: View {
    var testCentre = false
    // LOCAL PATCH (Kern 1.1.5): read, not watched. It publishes with every heartbeat and nothing here shows that (KernWatch).
    private var model: AppModel { KernWatched.model }
    @State private var csvBusy = false
    @State private var csvError: String?
    @State private var deviceSheet = false

    var body: some View {
        let diag = IOSDiagnostics.capture()
        let expiry = diag.expiryDaysRemaining()
        // One stack at StatementScreen's own spacing, so the sheet below is attached once (on a Group it would be
        // attached to every card).
        VStack(alignment: .leading, spacing: 14) {
            StatementSectionLabel(text: testCentre ? "When something is wrong" : "For a bug report")
            StatementCard {
                if testCentre {
                    // LOCAL PATCH (Kern 1.1.4): a report with the log, to the developer's own page.
                    KernPageLink("report") { KernReportView() } label: {
                        KernHubLabel(title: "Send a report", detail: "Tell the developer what went wrong, with the strap log",
                                     symbol: "exclamationmark.bubble", tint: Statement.accent)
                    }
                    .buttonStyle(.kernPlain)
                    StatementRule()
                    KernSettingsLink(KernSettingsRoute.testCentre, "Test Centre",
                                     detail: "Strap log, console, guided tests of the strap and the connection")
                    StatementRule()
                }
                Button(action: exportCSV) {
                    HStack(spacing: 12) {
                        Image(systemName: "square.and.arrow.up").font(.kern(size: 15, .semibold))   // LOCAL PATCH 184: shared size
                            .foregroundStyle(Statement.accent)
                            .frame(width: 32, height: 32).background(Statement.accent.opacity(0.18), in: Circle())
                        VStack(alignment: .leading, spacing: 1) {
                            Text(csvBusy ? "Exporting…" : "Export raw sensor data").font(.kern(.body)).foregroundStyle(Statement.text)
                            Text("The last 24 hours of decoded streams as one CSV").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        }
                        Spacer()
                        if csvBusy { ProgressView() }
                    }
                    .frame(minHeight: 50).contentShape(Rectangle())
                }
                .buttonStyle(.kernPlain)
                .disabled(csvBusy)
                StatementRule()
                KernHubRow(title: "This iPhone", detail: "Device, iOS build, Data Protection and sideload status",
                           symbol: "iphone", tint: Statement.dim) { deviceSheet = true }
            }
            if let csvError {
                Text(csvError).font(.kern(.footnote)).foregroundStyle(Statement.heart).padding(.horizontal, 16)
            }
            Text("Heart rate, R-R, motion, steps, SpO₂, skin temperature, respiration and events, read from what Kern already stores. Nothing is written to the strap and nothing is uploaded; you choose where the file goes.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 16)
                .fixedSize(horizontal: false, vertical: true)

            StatementSectionLabel(text: "Kern on iPhone")
            StatementCard {
                VStack(alignment: .leading, spacing: 10) {
                    if let days = expiry {
                        Label(expiryMessage(days), systemImage: days <= 3 ? "exclamationmark.triangle.fill" : "clock.badge.checkmark")
                            .font(.kern(.subheadline, .semibold))
                            .foregroundStyle(days <= 3 ? Statement.heart : Statement.text)
                    }
                    line("This build is installed outside the App Store and needs re-signing from time to time.")
                    line("After the iPhone restarts, unlock it once. Until then iOS keeps Kern's files locked, so new history can't be written or synced.")
                    line("iOS can pause Kern in the background, so keep it open while a fresh strap syncs.")
                    line("On a beta of iOS, things can break that work on the release.")
                }
                .padding(.vertical, 8)
            }
        }
        .sheet(isPresented: $deviceSheet) { KernDiagnosticsSheet(onClose: { deviceSheet = false }) }   // LOCAL PATCH 216: Kern's sheet
    }

    private func line(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Circle().fill(Statement.dim).frame(width: 5, height: 5).padding(.top, 7)
            Text(text).font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func expiryMessage(_ days: Int) -> String {
        if days < 0 {
            let expired = -days
            return expired == 1
                ? String(localized: "This sideloaded build expired 1 day ago. Re-sign it to keep it running.")
                : String(localized: "This sideloaded build expired \(expired) days ago. Re-sign it to keep it running.")
        }
        return days == 1
            ? String(localized: "This sideloaded build expires in 1 day. Re-sign to keep it running.")
            : String(localized: "This sideloaded build expires in \(days) days. Re-sign to keep it running.")
    }

    /// Upstream's `exportRawSensorCSV`: the active strap's id from the repo, the last 24 hours, the share sheet.
    private func exportCSV() {
        csvBusy = true
        csvError = nil
        let strapId = model.repo.deviceId
        Task {
            let since = Date().timeIntervalSince1970 - 24 * 60 * 60
            guard let store = await model.repo.storeHandle() else {
                csvBusy = false
                csvError = String(localized: "Couldn't open the local store.")
                return
            }
            do {
                let url = try await store.exportRawCSV(deviceId: strapId, since: since)
                csvBusy = false
                FileExport.exportFile(at: url)
            } catch {
                csvBusy = false
                csvError = error.localizedDescription
            }
        }
    }
}

// MARK: - About

struct KernAboutView: View {
    @State private var acknowledgements = false
    @State private var whatsNew = false

    var body: some View {
        StatementScreen {
            StatementHeader(title: "About", subtitle: "")   // LOCAL PATCH 184
            VStack(spacing: 6) {
                Text("Kern").font(.kern(size: 40, .bold))
                Text("Your strap, on your phone, and nowhere else").font(.kern(.subheadline)).foregroundStyle(Statement.dim)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)

            StatementCard {
                // LOCAL PATCH (Kern 1.0.0): Kern's own version from the build stamp, not NOOP Forge's number.
                StatementRow(label: "Version", value: KernVersion.display)
                if let build = KernVersion.build {
                    StatementRule()
                    StatementRow(label: "Build", value: build)
                }
                StatementRule()
                StatementRow(label: "Based on", value: "NOOP by ryanbr")   // LOCAL PATCH
            }
            .textSelection(.enabled)

            StatementCard {
                KernHubRow(title: "Acknowledgements", detail: "Third-party content Kern uses under its own licence",
                           symbol: "doc.text.magnifyingglass", tint: Statement.accent) { acknowledgements = true }
                StatementRule()
                KernHubRow(title: "What's new", detail: "What changed in each Kern version",   // LOCAL PATCH
                           symbol: "sparkles", tint: Statement.energy) { whatsNew = true }
                StatementRule()
                KernHubLink(route: .updatesAndSource,   // LOCAL PATCH 216: Kern's page
                            title: "Version and source", detail: "Kern's version and what it is built on",   // LOCAL PATCH (Kern 1.0.0)
                            symbol: "info", tint: Statement.dim)
            }
            Text("Kern is built on NOOP by ryanbr, with changes from NOOP Forge (DX23876). Scores are computed on this phone; the only thing that leaves it is the sync to your own server, when that is set up.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 16)
                .fixedSize(horizontal: false, vertical: true)
        }
        .kernPage("About")   // LOCAL PATCH 184: one page title, in the page
        // LOCAL PATCH 213: in Kern's ground, type and dark scheme.
        .sheet(isPresented: $acknowledgements) { KernAcknowledgementsView(onClose: { acknowledgements = false }) }   // LOCAL PATCH 216
        .sheet(isPresented: $whatsNew) { KernWhatsNewView(onClose: { whatsNew = false }) }   // LOCAL PATCH 216
    }
}

// MARK: - LOCAL PATCH 209: Siri and Shortcuts

/// Siri and Shortcuts in Kern's look: what Kern answers to (the App Intents `NOOPShortcuts` registers, as the
/// original page listed them) and the Shortcuts app's own link, scoped to Kern. It was an original page behind
/// Help › "Show its pages". The Shortcuts file export for Apple Health is on the Apple Health page.
struct KernSiriView: View {
    private static let actions: [(String, String, String, Color)] = [
        ("bolt.fill", "What's my Charge?", "Today's score, read aloud", Statement.good),
        ("arrow.triangle.2.circlepath", "Sync my strap", "Pulls the latest from the strap", Statement.vitals),
        ("waveform", "Buzz my strap", "The strap vibrates", Statement.energy),
        ("mappin", "Mark a moment", "A marker on today's timeline", Statement.sleep),
        ("target", "How are my goals?", "Where your goals stand", Statement.accent)
    ]

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Siri and Shortcuts", subtitle: "Kern's actions by voice, from Spotlight or in a Shortcut")
            StatementSectionLabel(text: "Kern answers to")
            StatementCard {
                ForEach(Array(Self.actions.enumerated()), id: \.offset) { index, action in
                    if index > 0 { StatementRule() }
                    HStack(spacing: 12) {
                        Image(systemName: action.0).font(.kern(size: 15, .semibold)).foregroundStyle(action.3)
                            .frame(width: 32, height: 32).background(action.3.opacity(0.18), in: Circle())
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: "\u{201C}\(action.1)\u{201D}").font(.kern(.body))
                            Text(action.2).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 50)
                }
            }
            KernSettingsNote(text: "Say \u{201C}Hey Siri\u{201D} and the words, or find them in Spotlight. Nothing to set up.")
            StatementSectionLabel(text: "Your own")
            StatementCard {
                Text("Put Kern's actions on a Back Tap, a Focus automation or a longer Shortcut: a double tap on the back of the iPhone can buzz the strap.")
                    .font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                    .fixedSize(horizontal: false, vertical: true).padding(.vertical, 6)
                ShortcutsLink()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
            }
        }
        .kernPage("Siri and Shortcuts")
    }
}

/// LOCAL PATCH (Kern 1.0.0): Kern's release version, read from the build stamp `kern-release` writes
/// ("Kern 1.0.0 (3145952)"). The bundle's own version (13.0.0) is the upstream one and is left alone. A build
/// without a Kern stamp shows the raw stamp, or "Not stamped".
enum KernVersion {
    /// "1.0.0" from "Kern 1.0.0 (3145952)"; nil for any other stamp.
    static func version(fromStamp stamp: String?) -> String? {
        guard let stamp, stamp.hasPrefix("Kern ") else { return nil }
        let rest = stamp.dropFirst(5)
        let v = rest.prefix { $0 != " " }
        return v.isEmpty ? nil : String(v)
    }

    /// "3145952" from "Kern 1.0.0 (3145952)"; nil when there is no bracketed build.
    static func build(fromStamp stamp: String?) -> String? {
        guard let stamp, version(fromStamp: stamp) != nil,
              let open = stamp.firstIndex(of: "("), let close = stamp.lastIndex(of: ")"), open < close else { return nil }
        let b = stamp[stamp.index(after: open)..<close]
        return b.isEmpty ? nil : String(b)
    }

    static var version: String? { version(fromStamp: LiveState.buildStamp) }
    static var build: String? { build(fromStamp: LiveState.buildStamp) }

    /// "Kern 1.0.0", else the stamp as it is, else "Not stamped".
    static var display: String {
        if let v = version { return "Kern \(v)" }
        return LiveState.buildStamp ?? String(localized: "Not stamped")
    }
}
