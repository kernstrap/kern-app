#if os(iOS)
import SwiftUI
import StrandDesign
import StrandCore

/// Pushes inside the redesign's Settings sheet that are not a `MoreDestination`.
enum ForgeSettingsRoute: Hashable {
    /// The full former More index (every screen, with search). No longer listed in Settings, where the one
    /// search covers every screen; kept as a route for deep links.
    case allFeatures
    /// How Charge, Effort and Rest are scored: the guide and the model, as one page.
    case scoringGuide
    /// The grouped Strap page and the Devices and data sources page.
    case strap
    case devicesSources
}

/// The redesign's Settings (opened from the profile photo): profile and strap first, then the existing
/// Settings pages grouped as in the prototype. Every row opens a page that already exists
/// (`MoreDestination.settingsPage`), so this is a new index, not new settings.
struct ForgeSettingsView<DeviceRow: View>: View {
    @ViewBuilder var deviceRow: () -> DeviceRow

    @EnvironmentObject private var profile: ProfileStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                NavigationLink(value: MoreDestination.settingsPage(.profile)) {
                    HStack(spacing: 14) {
                        ProfileAvatarView(imageData: profile.avatarImageData, size: 64, fallbackTint: ForgeColor.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Your profile").font(.kern(.title2, .bold)).foregroundStyle(ForgeColor.text)
                            Text("Body, heart rate and fitness").font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 4)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                NavigationLink(value: ForgeRoute.search) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                        Text("Search settings and screens")
                        Spacer()
                    }
                    .font(.kern(.body))
                    .foregroundStyle(ForgeColor.secondary)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .background(RoundedRectangle(cornerRadius: ForgeRadius.inner, style: .continuous).fill(ForgeColor.fill))
                }
                .buttonStyle(.plain)

                // LOCAL PATCH: one index, every destination listed once, rows named after the page they
                // open. The Strap and "Devices and data sources" hub pages are no longer linked: their
                // rows live here directly, and the alarm, which had no row anywhere in Settings, has one.
                section("You") {
                    pageRow(.goals)
                }
                header("Strap")
                deviceRow()
                card {
                    pageRow(.strap)
                    ForgeRowDivider()
                    pageRow(.batteryRecording)
                    ForgeRowDivider()
                    pageRow(.strapActions)
                    ForgeRowDivider()
                    destinationRow(.alarms, "alarm.fill", .orange, String(localized: "Alarm"),
                                   String(localized: "Strap wake alarm and wind-down"))
                }
                section("Health data") {
                    destinationRow(.appleHealth, "heart.text.square.fill", .indigo, "Apple Health",
                                   String(localized: "Sync, history and permissions"))
                    ForgeRowDivider()
                    destinationRow(.dataSources, "arrow.triangle.branch", .indigo, String(localized: "Data sources"),
                                   String(localized: "Imports, exports and connected apps"))
                    ForgeRowDivider()
                    destinationRow(.fusedRecord, "square.stack.3d.up.fill", .indigo, String(localized: "Values by source"),
                                   String(localized: "Which device each of today's values comes from"))
                    ForgeRowDivider()
                    destinationRow(.miBand, "figure.walk.motion", .indigo, "Mi Band", String(localized: "Imported history"))
                }
                ForgeStepsSourcePicker()
                section("Notifications") {
                    pageRow(.notifications)
                    ForgeRowDivider()
                    shortcutRow(.goals, "target", String(localized: "Goal notifications"),
                                String(localized: "On the Goals page"))
                    ForgeRowDivider()
                    shortcutRow(.training, "timer", String(localized: "Training timer notifications"),
                                String(localized: "On the Training page"))
                    ForgeRowDivider()
                    shortcutRow(.coach, "sunrise.fill", String(localized: "Coach morning suggestion"),
                                String(localized: "On the AI Coach page"))
                }
                section("Sleep and scores") {
                    pageRow(.calculations)
                    ForgeRowDivider()
                    NavigationLink(value: ForgeSettingsRoute.scoringGuide) {
                        ForgeRow(systemImage: "gauge.with.dots.needle.67percent", tint: .green,
                                 title: String(localized: "How Kern scores"),
                                 subtitle: String(localized: "The three scores explained, and your own model"), compact: true)
                    }
                }
                group("Training", [.training])
                group("Display", [.todayTrends, .appearance, .languageUnits])
                group("Coach and Shortcuts", [.coach, .siri])
                group("Backup and help", [.dataBackup, .help, .lab, .about, .roadmap])
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
        }
        .background(ForgeColor.canvas.ignoresSafeArea())
        .navigationTitle(Text("Settings"))
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
    }

    private func group(_ title: LocalizedStringKey, _ pages: [SettingsPage]) -> some View {
        section(title) {
            ForEach(Array(pages.enumerated()), id: \.element) { index, page in
                if index > 0 { ForgeRowDivider() }
                pageRow(page)
            }
        }
    }

    private func pageRow(_ page: SettingsPage) -> some View {
        NavigationLink(value: MoreDestination.settingsPage(page)) {
            ForgeRow(systemImage: page.icon, tint: Self.tint(page),
                     title: String(localized: page.title), subtitle: String(localized: page.subtitle), compact: true)
        }
    }

    /// A row for a screen that is not a Settings page.
    private func destinationRow(_ destination: MoreDestination, _ image: String, _ tint: Color,
                                _ title: String, _ subtitle: String) -> some View {
        NavigationLink(value: destination) {
            ForgeRow(systemImage: image, tint: tint, title: title, subtitle: subtitle, compact: true)
        }
    }

    /// A second way in to controls that live on another page, named for what the reader is looking for.
    private func shortcutRow(_ page: SettingsPage, _ image: String, _ title: String, _ subtitle: String) -> some View {
        NavigationLink(value: MoreDestination.settingsPage(page)) {
            ForgeRow(systemImage: image, tint: Self.tint(page), title: title, subtitle: subtitle, compact: true)
        }
    }

    private func header(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.kern(.footnote, .semibold))
            .textCase(.uppercase)
            .foregroundStyle(ForgeColor.secondary)
            .padding(.leading, 16)
            .padding(.top, 8)
            .accessibilityAddTraits(.isHeader)
    }

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let rows = content()
        return ForgeGroup { rows }
            .buttonStyle(.plain)
    }

    /// An iOS Settings section: a small uppercase header over a grouped card.
    private func section<Content: View>(_ title: LocalizedStringKey?, @ViewBuilder content: () -> Content) -> some View {
        let rows = content()
        return VStack(alignment: .leading, spacing: 6) {
            if let title { header(title) }
            ForgeGroup { rows }
                .buttonStyle(.plain)
        }
    }

    /// The prototype keeps the settings tiles to three system colours, so no area shouts louder than another.
    private static func tint(_ page: SettingsPage) -> Color {
        switch page {
        case .profile, .goals, .batteryRecording, .todayTrends, .calculations: return .green
        case .strapActions, .notifications, .siri, .help, .training: return .orange
        case .roadmap, .coach, .strap, .appearance, .languageUnits, .dataBackup, .lab, .about: return .indigo
        }
    }
}
/// LOCAL PATCH: where the daily steps come from (`StepsSource`), lifted out of the former
/// "Devices and data sources" hub so it sits in the Settings index under Health data.
struct ForgeStepsSourcePicker: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var intelligence: IntelligenceEngine
    @AppStorage(StepsSource.defaultsKey) private var stepsSourceRaw = StepsSource.automatic.rawValue

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForgeGroup {
                Picker(selection: $stepsSourceRaw) {
                    Text("Automatic").tag(StepsSource.automatic.rawValue)
                    Text("Strap").tag(StepsSource.strap.rawValue)
                    Text(verbatim: "Apple Health").tag(StepsSource.phone.rawValue)
                } label: {
                    Label { Text("Steps from") } icon: { Image(systemName: "figure.walk").foregroundStyle(ForgeColor.charge) }
                }
                .tint(ForgeColor.accent)
                .padding(.horizontal, 16).padding(.vertical, 8)
            }
            Text("Automatic takes the strap's count first, then the phone's.")
                .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary).padding(.horizontal, 4)
        }
        .onChange(of: stepsSourceRaw) { _, _ in
            Task {
                if let store = await repo.storeHandle() {
                    try? await DailyAnalysis.deleteHealthspanWeeks(store: store, deviceId: repo.deviceId)
                }
                await intelligence.analyzeRecent(allowDayReuse: false)
                await repo.refresh()
            }
        }
    }
}
#endif
