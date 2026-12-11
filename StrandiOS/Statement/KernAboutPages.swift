import SwiftUI
import StrandDesign
import StrandCore

// LOCAL PATCH 216 (not upstream): the About area's sheets and page in Kern's own parts. They replace the original
// pages Kern's About and Diagnostics opened on its ground (`kernForm`): the acknowledgements
// (`AcknowledgementsView`), the release notes (`WhatsNewView`), the iPhone's environment for a bug report
// (`DiagnosticsSheet`) and the original Settings' About card (`SettingsView(sections: [.about])`, "Updates and
// source"). The lists, the update check and the links are the originals' own; the credits stay as upstream wrote them.

/// A sheet of the About area: its own stack, the page, and Done.
private struct KASheet<Content: View>: View {
    let title: String
    let onClose: () -> Void
    @ViewBuilder var content: () -> Content

    var body: some View {
        NavigationStack {
            content()
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .principal) { Text(verbatim: "") } }
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done", action: onClose).foregroundStyle(Statement.accent)
                    }
                }
                .toolbarBackground(.hidden, for: .navigationBar)
        }
        .environment(\.colorScheme, .dark)
        .tint(Statement.accent)
        .presentationDragIndicator(.visible)
    }
}

/// A name, a grey line under it, and a link when there is one.
private struct KAEntry: View {
    let title: String
    let detail: String
    var link: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.text)
            Text(detail).font(.kern(.caption)).foregroundStyle(Statement.dim)
                .fixedSize(horizontal: false, vertical: true)
            if let link, let url = URL(string: link) {
                Link(destination: url) {
                    Text(verbatim: link).font(.kern(.caption)).foregroundStyle(Statement.accent)
                        .multilineTextAlignment(.leading)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 10)
    }
}

// MARK: - Acknowledgements

/// Third-party content Kern uses under its own licence, and the people whose work NOOP Forge adopted.
/// Replaces `AcknowledgementsView(onClose:)`; the lists are that view's own (`contributors`, `bundledLicenses`).
struct KernAcknowledgementsView: View {
    let onClose: () -> Void

    private static let attributionURL = URL(string: "https://github.com/DX23876/noop/blob/main/ATTRIBUTION.md")!

    var body: some View {
        KASheet(title: String(localized: "Acknowledgements"), onClose: onClose) {
            StatementScreen {
                StatementHeader(title: "Acknowledgements", subtitle: "Third-party content Kern uses under its own licence")
                KernSettingsNote(text: "Kern uses the following third-party content under its own licence. A licence in one domain (code, data, media) is not treated as a licence in another.")
                StatementSectionLabel(text: "Data and drawings")
                StatementCard {
                    KAEntry(title: "MuscleMap body geometry",
                            detail: "Used for the Exercise Library's muscle picker. melihcolpan / repository contributors, MIT licence.",
                            link: "https://github.com/melihcolpan/MuscleMap")
                    StatementRule()
                    KAEntry(title: "react-native-body-highlighter body geometry",
                            detail: "Used for the Strength screen's muscle load map. Copyright (c) 2022 ELABBASSI Hicham, MIT licence.",
                            link: "https://github.com/HichamELBSI/react-native-body-highlighter")
                    StatementRule()
                    KAEntry(title: "ExerciseDB v1 exercise data",
                            detail: "Exercise names, body parts, equipment, targets, muscle groups and instructions via hasaneyldrm/exercises-dataset. MIT licence.",
                            link: "https://github.com/hasaneyldrm/exercises-dataset")
                    StatementRule()
                    KAEntry(title: ExerciseDBProviderClient.defaultAttribution,
                            detail: String(localized: "Optional exercise metadata. Provider terms apply; media downloads are separate."),
                            link: ExerciseDBProviderClient.defaultDocumentation)
                    StatementRule()
                    KAEntry(title: "Exercise media (images and animations)",
                            detail: "© Gym visual: gymvisual.com. Not licensed to Kern: cloning the exercises-dataset repository is not a licence to its media. Kern never bundles these files; downloading them is an explicit, disclosed, opt-in action, and the credit line appears under every animation.")
                }
                StatementSectionLabel(text: "Libraries and models")
                StatementCard {
                    ForEach(Array(AcknowledgementsView.bundledLicenses.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { StatementRule() }
                        KAEntry(title: item.title, detail: item.detail, link: item.link)
                        // The licence text ships with the app; it opens in this sheet's own stack.
                        NavigationLink {
                            KALicenseText(title: item.title, resource: item.resource)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "doc.text").font(.system(size: 11, weight: .semibold))
                                Text(verbatim: item.fileLabel).font(.kern(.caption, .medium))
                                Spacer()
                                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(Statement.faint)
                            }
                            .foregroundStyle(Statement.accent)
                            .frame(minHeight: 32).contentShape(Rectangle())
                        }
                        .buttonStyle(.kernPlain)
                        .padding(.bottom, 6)
                    }
                }
                // LOCAL PATCH: Kern is credited as built on NOOP by ryanbr; NOOP Forge (DX23876), whose code Kern
                // started from, keeps one line here so the lineage and the licence notices stay true.
                StatementSectionLabel(text: "People whose work Kern carries")
                StatementCard {
                    Text("Kern is built on NOOP by ryanbr and its contributors, with changes from NOOP Forge (DX23876). These people's fixes and features were taken in directly, from their own forks or their pull requests. ATTRIBUTION.md lists the sources.")
                        .font(.kern(.subheadline)).foregroundStyle(Statement.body)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, 6)
                    ForEach(AcknowledgementsView.contributors) { person in
                        StatementRule()
                        KAEntry(title: person.handle, detail: person.work)
                    }
                    StatementRule()
                    Link(destination: Self.attributionURL) {
                        Text(verbatim: Self.attributionURL.absoluteString).font(.kern(.caption)).foregroundStyle(Statement.accent)
                            .multilineTextAlignment(.leading)
                    }
                    .padding(.vertical, 10)
                }
            }
        }
    }
}

/// One bundled licence text, verbatim.
private struct KALicenseText: View {
    let title: String
    let resource: String

    private var text: String {
        guard let url = Bundle.main.url(forResource: resource, withExtension: "txt"),
              let body = try? String(contentsOf: url, encoding: .utf8) else { return resource + ".txt" }
        return body
    }

    var body: some View {
        StatementScreen {
            StatementHeader(title: title, subtitle: "")
            StatementCard {
                Text(verbatim: text)
                    .font(.system(.footnote, design: .monospaced)).foregroundStyle(Statement.body)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .kernPage(title)
    }
}

// MARK: - What's new

/// Kern's own release notes, with what to expect under them. Shown after an update and from About.
/// Replaces `WhatsNewView(onClose:)`. LOCAL PATCH (Kern 1.0.3): Kern's version and notes, not NOOP Forge's.
struct KernWhatsNewView: View {
    let onClose: () -> Void

    var body: some View {
        KASheet(title: String(localized: "What's new"), onClose: onClose) {
            StatementScreen {
                StatementHeader(title: "What's new", subtitle: KernVersion.display)
                ForEach(Array(KernReleaseNotes.releases.enumerated()), id: \.element.version) { index, release in
                    StatementCard(lifted: index == 0) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(verbatim: "Kern \(release.version)").font(.kern(.caption, .semibold)).monospacedDigit()
                                .foregroundStyle(index == 0 ? Statement.accent : Statement.dim)
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background((index == 0 ? Statement.accent : Statement.dim).opacity(0.15), in: Capsule())
                            Spacer(minLength: 6)
                            Text(verbatim: release.date).font(.kern(.caption)).foregroundStyle(Statement.faint)
                        }
                        .padding(.bottom, 4)
                        ForEach(release.items, id: \.self) { item in
                            HStack(alignment: .top, spacing: 8) {
                                Circle().fill(Statement.accent).frame(width: 5, height: 5).padding(.top, 7)
                                Text(item).font(.kern(.subheadline)).foregroundStyle(Statement.body)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.vertical, 3)
                        }
                    }
                }
                StatementSectionLabel(text: "What to expect")
                StatementCard {
                    ForEach(Array(AppChangelog.expectations.enumerated()), id: \.element.id) { index, e in
                        if index > 0 { StatementRule() }
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: e.icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(Statement.accent)
                                .frame(width: 22).padding(.top, 2).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(e.title).font(.kern(.subheadline, .semibold))
                                Text(e.body).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(.vertical, 10)
                    }
                }
                // LOCAL PATCH 231: upstream NOOP Forge's release list is not shown; it names the strap's brand throughout.
                Button("Got it", action: onClose).buttonStyle(KernButtonStyle()).padding(.top, 6)
            }
        }
    }

    private func releaseCard(_ release: AppChangelog.Release, isLatest: Bool) -> some View {
        StatementCard(lifted: isLatest) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: "v\(release.version)").font(.kern(.caption, .semibold)).monospacedDigit()
                    .foregroundStyle(isLatest ? Statement.accent : Statement.dim)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background((isLatest ? Statement.accent : Statement.dim).opacity(0.15), in: Capsule())
                // Markdown and the String Catalog, as the original (`**Lead.** rest`).
                Text(LocalizedStringKey(release.title)).font(.kern(.body, .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                Text(release.date).font(.kern(.caption)).foregroundStyle(Statement.faint)
            }
            .padding(.bottom, 6)
            ForEach(Array(release.items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .top, spacing: 8) {
                    Circle().fill(Statement.accent).frame(width: 5, height: 5).padding(.top, 7)
                    Text(LocalizedStringKey(item)).font(.kern(.subheadline)).foregroundStyle(Statement.body)
                        .tint(Statement.accent)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 4)
            }
            if let link = release.link {
                Button { follow(link) } label: {
                    Label(LocalizedStringKey(link.title), systemImage: "arrow.right.circle.fill")
                        .font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.accent)
                }
                .buttonStyle(.kernPlain)
                .padding(.top, 8)
            }
        }
    }

    /// The original's link: close the sheet, then route once it has gone.
    private func follow(_ link: AppChangelog.Link) {
        onClose()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            NotificationCenter.default.post(name: NavRouter.changelogLinkNotification, object: link.target)
        }
    }
}

/// LOCAL PATCH (Kern 1.0.3): Kern's own release notes for the What's new sheet, newest first.
enum KernReleaseNotes {
    struct Release { let version: String; let date: String; let items: [String] }

    /// The version the What's new sheet was last shown for is compared with this; a new Kern version shows it once.
    static var currentVersion: String { KernVersion.version ?? releases[0].version }

    static let releases: [Release] = [
        // LOCAL PATCH (Kern 1.1.4): 1.1.3 and 1.1.4 were missing here.
        Release(version: "1.1.12", date: "December 2026", items: [
            String(localized: "Step correction is easier to find: Settings › Sources, next to \"Steps from\"."),
            String(localized: "Calibrate calories against Apple Watch, under Settings › Sources › Apple Health › Calories. Kern asks first, and everything is worked out on this iPhone. Nothing is sent anywhere."),
            String(localized: "Setup no longer gets stuck on \"Keep your data safe\" when iOS won't hand Kern a folder. \"Not now\" keeps backups on this iPhone, and you can choose a folder later in Settings › Backup and dashboard."),
            String(localized: "Problem reports blank score, sleep and calorie figures in the log too, not only heart figures."),
            String(localized: "If you sync to your own server, a token you type is kept in the iPhone's keychain, and backups sent there are sealed so pieces of two backups can't be mixed."),
        ]),
        Release(version: "1.1.11", date: "December 2026", items: [
            String(localized: "Low-power sync has a choice of interval: every 15 minutes, 30 minutes or an hour, under Settings › Battery. 30 minutes is the default, and today's scores are worked out in the background at the same pace. Opening Kern still syncs at once."),
            String(localized: "Recalculate all history, under Settings › Scores and calculations › Repair scores, works out every day again from the raw data."),
        ]),
        Release(version: "1.1.10", date: "December 2026", items: [
            String(localized: "When the strap drops and the first reconnect fails, Kern no longer stays disconnected until you open it again."),
            String(localized: "No \"strain target reached\" notification on a rest day, when the target is close to zero."),
        ]),
        Release(version: "1.1.9", date: "December 2026", items: [
            String(localized: "Sleep stages from a model trained on sleep lab recordings. Tested on 122 people it never saw, it matched the lab more closely than Kern's own staging and no longer puts deep sleep in the first minutes of the night. Your past nights are staged again once; bed and wake times you corrected stay as they are. Kern's own staging is still there under Settings › Scores and calculations › Calculations."),
            String(localized: "Syncing at night with Low-power sync on: a strap that reconnects after 15 minutes or more now syncs, where before nothing synced until you opened Kern. When the strap sends nothing, Kern reconnects once and asks again, and Home says \"Strap not answering\" instead of \"Syncing\"."),
        ]),
        Release(version: "1.1.8", date: "December 2026", items: [
            String(localized: "Look around with example data: a choice on the first screen that fills Kern with made-up weeks, so you can see everything before your strap arrives. \"Set up Kern\" at the top removes it again."),
            String(localized: "A fresh install no longer connects to a strap or asks for your location before you have set it up."),
        ]),
        Release(version: "1.1.7", date: "December 2026", items: [
            String(localized: "A new icon: four ring segments around a dot."),
            String(localized: "Clearer text throughout the app."),
            String(localized: "Steps say where they come from: \"Counted from your strap\" when Kern counted them itself."),
        ]),
        Release(version: "1.1.6", date: "December 2026", items: [
            String(localized: "Sent reports can be deleted: tap the bin next to one in Send a report and it is removed from your phone and from the developer's server."),
            String(localized: "The sky on Home is drawn more lightly, which should make scrolling smoother on older iPhones."),
            String(localized: "The ECG page says plainly that it is not a diagnosis."),
        ]),
        Release(version: "1.1.5", date: "December 2026", items: [
            String(localized: "Home, Health and most of Settings no longer redraw with every heartbeat while the strap streams, which saves battery and keeps scrolling smooth."),
            String(localized: "Send a report can include the freezes and crashes iOS recorded about Kern, so they can be traced to what the app was doing."),
        ]),
        Release(version: "1.1.4", date: "December 2026", items: [
            String(localized: "Send a report (Settings › Help): tell the developer what went wrong, with the strap log for 24 hours, 3 days or 7 days. You see exactly what goes before you send it."),
            String(localized: "The AI coach's smarter memory is now an optional 344 MB download on the coach's Memory page, so Kern itself is much smaller."),
            String(localized: "Stress reads your heart rate against your own calm daytime pulse, so an ordinary hour no longer shows as high."),
            String(localized: "Home: \"Up to date\" only shows after a recent sync, and \"2 new ›\" on the sync line opens what Kern noticed."),
            String(localized: "Settings and Experiments no longer slow down while the strap streams heart rate."),
        ]),
        Release(version: "1.1.3", date: "December 2026", items: [
            String(localized: "Falling asleep: choose how restless you are, or let \"Find my setting\" test it on your past nights."),
            String(localized: "A heart in the top bar while live heart rate is on, with a way to turn it off."),
            String(localized: "Strain target: Kern's formula or a personal one (experimental), with ways to get there."),
            String(localized: "Settings › Battery: phone battery saving in one place, and the search box at the top."),
        ]),
        Release(version: "1.1.2", date: "December 2026", items: [
            String(localized: "Seven more tiles (exercise, stand hours, wake-ups, resting calories, step goal, sleep debt, weight), and Steps, Calories and Heart rate can go wide with a chart of the day."),
            String(localized: "New sections for Home: Rings, Quick actions, this week's Goals, Last night's journal, Weight and Training load."),
            String(localized: "Sleep and Heart can be one line each, and Vitals can show just the top three."),
            String(localized: "Gauges: move Strain, Charge and Sleep, hide them, or add a fourth for your step, Move or Exercise goal."),
            String(localized: "Start from a layout, or save your own (up to ten) with their tiles, gauges and quick actions; rename, update or delete them with ⋯."),
            String(localized: "Look: Compact Home, Evening Home (Sleep first from the hour you pick until 4:00), and switches for the weather line, week strip and sync line."),
            String(localized: "What's new no longer comes back after you swipe it away."),
        ]),
        Release(version: "1.1.1", date: "December 2026", items: [
            String(localized: "Edit Home on Home itself: move or take off the real cards, and see each card you can add, with today's figures, before you add it."),
            String(localized: "Your tiles: take a tile off or move it right on Home; the tile picker shows every tile with today's value."),
            String(localized: "Settings is tidier: Help now holds the guides and diagnostics, with one Test Centre and no rows that went nowhere."),
        ]),
        Release(version: "1.1.0", date: "December 2026", items: [
            String(localized: "Home your way: choose which sections Home shows and in which order (Edit Home at the bottom of Home, or Settings › App › Home screen)."),
            String(localized: "Your tiles: pick up to eight single figures, such as steps, HRV or the strap's battery."),
            String(localized: "Home loads in the shape you set it up in, and its cards no longer grow or appear while you look at them."),
            String(localized: "The weather switch moved to the Home screen page."),
        ]),
        Release(version: "1.0.3", date: "December 2026", items: [
            String(localized: "Kern says Kern everywhere, and names NOOP by ryanbr as what it is built on."),
            String(localized: "What's new shows Kern's own version and notes."),
        ]),
        Release(version: "1.0.2", date: "December 2026", items: [
            String(localized: "Delete a period: remove strap and/or Apple Health data between two times, with everything worked out from it (Settings › Sources › Remove)."),
            String(localized: "Reset strap data also removes the days and nights Kern worked out from the strap."),
        ]),
        Release(version: "1.0.1", date: "December 2026", items: [
            String(localized: "The screen stays on during an ECG reading, and while syncing (on by default)."),
            String(localized: "Reset strap data, for a strap that brings someone else's or unworn history."),
            String(localized: "A 5/MG strap lying unworn no longer makes nights: cold skin counts as off the wrist."),
            String(localized: "\"Strap fully charged\" comes once per charge, not five times."),
            String(localized: "Setup asks whether you want the weather on Home."),
            String(localized: "The ECG notice scrolls again."),
        ]),
        Release(version: "1.0.0", date: "December 2026", items: [
            String(localized: "Kern has its own version number, shown in About."),
        ]),
    ]
}

// MARK: - This iPhone (diagnostics)

/// A read-only environment dump for a bug report, with Copy. Replaces `DiagnosticsSheet(onClose:)`.
struct KernDiagnosticsSheet: View {
    let onClose: () -> Void
    /// Captured once at presentation; a snapshot, not a live monitor.
    private let lines: [String] = IOSDiagnostics.capture().summaryLines()
    @State private var copied = false

    var body: some View {
        KASheet(title: String(localized: "This iPhone"), onClose: onClose) {
            StatementScreen {
                StatementHeader(title: "This iPhone", subtitle: "Attach this to a bug report.")
                StatementCard {
                    if lines.isEmpty {
                        Text("No iOS diagnostics available.").font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                    } else {
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                            Text(line).font(.system(size: 12, design: .monospaced)).foregroundStyle(Statement.body)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                                .padding(.vertical, 3)
                        }
                    }
                }
                Button {
                    PlatformPasteboard.copy(lines.joined(separator: "\n"))
                    copied = true
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(KernButtonStyle())
                .disabled(lines.isEmpty)
            }
        }
    }
}

// MARK: - Version and source

/// Kern's version and the projects it is built on. LOCAL PATCH (Kern 1.0.0): this was "Updates and source",
/// which showed NOOP Forge's version and checked NOOP Forge's GitHub releases for updates. Kern is built from
/// its own source, so an upstream release is not an update for it (installing one would drop Kern's
/// changes): the check is gone and the page shows Kern's own version from the build stamp.
struct KernUpdatesAndSourceView: View {
    @Environment(\.openURL) private var openURL
    private static let noopRepository = URL(string: "https://github.com/ryanbr/noop")!

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Version and source", subtitle: "Kern's version and what it is built on")
            StatementCard {
                StatementRow(label: String(localized: "Installed"), value: KernVersion.display)
                if let build = KernVersion.build {
                    StatementRule()
                    StatementRow(label: String(localized: "Build"), value: build)
                }
            }
            .textSelection(.enabled)
            KernSettingsNote(text: "Kern is built from source and installed by hand. It does not check for updates.")

            StatementSectionLabel(text: "Built on")
            StatementCard {
                // LOCAL PATCH: NOOP by ryanbr is the base Kern names; the Ko-fi row for NOOP Forge is gone.
                Link(destination: Self.noopRepository) {
                    KernSettingsRowLabel(title: "NOOP by ryanbr", detail: "The open-source app Kern is built on, on GitHub.",
                                         symbol: "chevron.left.forwardslash.chevron.right", tint: Statement.accent, chevron: false)
                        .overlay(alignment: .trailing) {
                            Image(systemName: "arrow.up.right").font(.kern(.footnote, .semibold)).foregroundStyle(Statement.dim)
                        }
                }
                .buttonStyle(.kernPlain)
                .accessibilityLabel("NOOP on GitHub")
                StatementRule()
                attribution("johnmiddleton12/my-whoop", String(localized: "Gen 4 strap protocol"))
                StatementRule()
                attribution("b-nnett/goose", String(localized: "Gen 5 strap protocol"))
            }
            KernSettingsNote(text: "Kern is built on NOOP by ryanbr, with changes from NOOP Forge (DX23876). The strap protocols come from open-source Bluetooth reverse-engineering work. Thank you.")

            KernSettingsNote(text: "A standalone companion for your strap. Everything stays on this device: your history, your live stream, your numbers. Kern is an independent, experimental project, not the strap's own app.")

            StatementCard {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 13))
                        .foregroundStyle(KernSoft.amber).padding(.top, 2).accessibilityHidden(true)
                    Text("Kern is not a medical device. It is for informational and personal-insight purposes only and is not intended to diagnose, treat, cure or prevent any condition. Talk to a clinician for medical advice.")
                        .font(.kern(.footnote)).foregroundStyle(Statement.body)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .kernPage("Version and source")
    }

    private func attribution(_ repo: String, _ note: String) -> some View {
        HStack(spacing: 8) {
            Text(repo).font(.system(size: 13, design: .monospaced)).foregroundStyle(Statement.text)
            Spacer(minLength: 8)
            Text(note).font(.kern(.footnote)).foregroundStyle(Statement.dim)
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }
}
