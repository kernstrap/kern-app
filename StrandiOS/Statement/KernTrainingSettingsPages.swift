import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandTraining

// LOCAL PATCH 215 (not upstream): three training pages the iPhone still opened as the original app's forms, rebuilt
// from Kern's parts with the same stores and calls: the equipment the wearer has (`TrainingEquipmentSettingsView`),
// the optional exercise media (`ExerciseMediaManagementView` and its disclosure), and a cardio session's plan
// (`WorkoutPlanEditorView`, with `WorkoutPhaseEditorRow`). The originals stay for the Mac app.

// MARK: - Equipment

/// The equipment the wearer can use, one switch each, saved as each one changes (as the original did).
struct KernEquipmentPage: View {
    @State private var selected = TrainingPreferences.availableEquipment

    var body: some View {
        KernEditorPage(title: String(localized: "Available equipment"),
                       subtitle: selected.isEmpty ? String(localized: "Nothing chosen: every exercise is shown")
                                                  : String(localized: "\(selected.count) chosen")) {
            StatementCard {
                ForEach(Array(TrainingPreferences.knownEquipment.enumerated()), id: \.element) { index, equipment in
                    if index > 0 { Divider().overlay(Color.white.opacity(0.06)) }
                    KernSettingsToggle(title: TrainingDisplayNames.equipment(equipment), isOn: Binding(
                        get: { selected.contains(equipment) },
                        set: { enabled in
                            if enabled { selected.insert(equipment) } else { selected.remove(equipment) }
                            TrainingPreferences.setEquipment(selected)
                        }))
                }
            }
            KernSettingsNote(text: String(localized: "Choose the equipment you can use. The exercise library can then show matching exercises. If nothing is selected, every exercise remains available."))
        }
    }
}

// MARK: - Exercise media

/// The optional exercise pictures: what is downloaded, where from, and the controls, as the original page.
struct KernExerciseMediaPage: View {
    @ObservedObject private var media = ExerciseMediaStore.shared
    @State private var showingDisclosure = false
    /// Set when the disclosure was opened to replace the installed pack: its confirmation deletes the old files
    /// first, so cancelling the sheet leaves the working pack in place.
    @State private var replacingPack = false
    @State private var manifest: MediaManifest?

    var body: some View {
        KernEditorPage(title: String(localized: "Exercise media"),
                       subtitle: String(localized: "Optional pictures of how each exercise is done")) {
            StatementCard {
                KernEyebrow(text: String(localized: "On this iPhone"), icon: "photo.on.rectangle", tint: Statement.energy)
                stateRow.padding(.top, 8)
                Text("Exercise logging, routines and analytics work without media. Kern does not bundle, host or mirror these files.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 8)
            }
            StatementCard {
                KernEyebrow(text: String(localized: "Source and rights"), icon: "doc.text", tint: Statement.vitals)
                fact(String(localized: "Source"), media.provider.source.host ?? media.provider.source.absoluteString)
                fact(String(localized: "Rights holder"), media.provider.rightsHolder)
                if let manifest {
                    fact(String(localized: "Downloaded files"), manifest.fileCount.formatted())
                    fact(String(localized: "Archive checksum"), String(manifest.archiveSHA256.prefix(16)))
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(media.provider.attribution).font(.kern(.caption))
                    Text(media.provider.rightsStatus).font(.kern(.caption)).foregroundStyle(Statement.dim)
                    Text("A user-initiated download does not create any additional licence through Kern.")
                        .font(.kern(.caption)).foregroundStyle(Statement.dim)
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
            }
            StatementCard {
                KernEyebrow(text: String(localized: "Controls"), icon: "slider.horizontal.3", tint: Statement.accent)
                if media.isWithdrawn {
                    Label("Kern has withdrawn this media provider. Exercises, routines and analytics are unaffected.",
                          systemImage: "nosign")
                        .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.top, 8)
                } else {
                    KernSettingsToggle(title: String(localized: "Disable this media provider"),
                                       isOn: Binding(get: { media.isDisabled }, set: { media.setDisabled($0) }))
                }
                VStack(spacing: 8) {
                    if media.isAvailable, !media.isDisabled {
                        Button("Delete and download again") {
                            replacingPack = true
                            showingDisclosure = true
                        }
                        .buttonStyle(KernButtonStyle(kind: .secondary, tint: Statement.text))
                    } else if !media.isDisabled {
                        Button(media.canResumeDownload ? "Resume download" : "Download media") {
                            replacingPack = false
                            showingDisclosure = true
                        }
                        .buttonStyle(KernButtonStyle())
                    }
                    if case .downloading = media.state {
                        Button("Cancel download") { media.cancel() }
                            .buttonStyle(KernButtonStyle(kind: .secondary, tint: Statement.text))
                    }
                    // Also offered for a failed or half-finished transfer, which otherwise had no way back to a
                    // clean start.
                    if media.hasDownloadedData {
                        Button("Delete downloaded media", role: .destructive) { media.deleteMedia() }
                            .buttonStyle(KernButtonStyle(kind: .secondary, tint: Statement.heart))
                    }
                }
                .padding(.top, 10)
            }
        }
        .task(id: media.state) { manifest = media.installedManifest() }
        .sheet(isPresented: $showingDisclosure) {
            KernMediaDisclosure(provider: media.provider) {
                showingDisclosure = false
                if replacingPack { media.deleteMedia() }
                media.download()
            }
        }
    }

    private func fact(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).font(.kern(.subheadline)).foregroundStyle(Statement.dim)
            Spacer(minLength: 12)
            Text(value).font(.kern(.subheadline, .semibold)).multilineTextAlignment(.trailing).lineLimit(2)
        }
        .padding(.top, 8)
    }

    @ViewBuilder private var stateRow: some View {
        switch media.state {
        case .unavailable:
            Label("Not downloaded", systemImage: "arrow.down.circle").font(.kern(.subheadline, .semibold))
        case .ready(let bytes):
            Label(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file), systemImage: "checkmark.circle")
                .font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.good)
        case .downloading(let progress):
            VStack(alignment: .leading, spacing: 6) {
                Text("Downloading").font(.kern(.subheadline, .semibold))
                KernBar(fraction: progress, color: Statement.accent)
            }
        case .installing:
            HStack(spacing: 8) {
                ProgressView()
                Text("Checking and installing").font(.kern(.subheadline, .semibold))
            }
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle").font(.kern(.subheadline)).foregroundStyle(Statement.heart)
        case .disabled:
            Label("Provider disabled", systemImage: "nosign").font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.dim)
        }
    }
}

/// Everything the wearer must see before an external media download starts. The download begins only from this
/// sheet's explicit confirmation, as with the original's.
struct KernMediaDisclosure: View {
    @Environment(\.dismiss) private var dismiss
    let provider: ExerciseMediaStore.Provider
    let onDownload: () -> Void

    var body: some View {
        KernSheetPage(title: String(localized: "Download external media?")) {
            StatementCard {
                KernEyebrow(text: String(localized: "Source and rights"), icon: "doc.text", tint: Statement.vitals)
                Text("Download endpoint").font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 8)
                Text(provider.source.absoluteString).font(.kern(.caption)).textSelection(.enabled)
                Text("Rights holder").font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 8)
                Text(provider.rightsHolder).font(.kern(.subheadline, .semibold))
                Text(provider.attribution).font(.kern(.caption)).padding(.top, 8)
                Text(provider.rightsStatus).font(.kern(.caption)).foregroundStyle(KernSoft.amber).padding(.top, 6)
            }
            .fixedSize(horizontal: false, vertical: true)
            StatementCard {
                KernEyebrow(text: String(localized: "Download"),
                            trailing: ByteCountFormatter.string(fromByteCount: provider.approximateBytes, countStyle: .file),
                            icon: "arrow.down.circle", tint: Statement.accent)
                VStack(alignment: .leading, spacing: 8) {
                    Text("The files are downloaded directly from this external source into private storage on this device and are excluded from backups. A network connection is required.")
                    Text("Kern does not bundle, host, mirror or proxy these files. A download you start does not create any additional licence through Kern.")
                    Text("Training, routines, workout logging and analytics work fully without media. You can delete the downloaded files at any time.")
                }
                .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
            }
            Button("Download from external source", action: onDownload)
                .buttonStyle(KernButtonStyle())
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        }
    }
}

// MARK: - Cardio plan

/// A cardio session's plan: follow phases (from a saved template or built here), or, with GPS and no plan, the
/// pacer. The same preferences as `WorkoutPlanEditorView`; only future sessions use a saved edit.
struct KernCardioPlanEditor: View {
    let gpsEnabled: Bool
    @Environment(\.dismiss) private var dismiss
    @AppStorage(WorkoutGuidancePreferences.enabledKey) private var enabled = false
    @AppStorage(WorkoutGuidancePreferences.pacerKey) private var pacer = false
    @AppStorage(WorkoutGuidancePreferences.pacerMetersKey) private var pacerMeters = 5000.0
    @AppStorage(WorkoutGuidancePreferences.pacerSecondsKey) private var pacerSeconds = 1800.0
    @State private var phases: [WorkoutGuidance.Phase] = [
        .init(kind: .warmup, seconds: 300), .init(kind: .work, seconds: 180),
        .init(kind: .recovery, seconds: 120), .init(kind: .cooldown, seconds: 300)
    ]
    @State private var templates: [WorkoutGuidancePreferences.Template] = []
    @State private var templateName = ""
    @State private var deletingTemplate: WorkoutGuidancePreferences.Template?
    @AppStorage(UnitPrefs.systemKey) private var units = UnitSystem.metric.rawValue
    @AppStorage(UnitPrefs.distanceSystemKey) private var distanceUnits = ""
    private var system: UnitSystem {
        UnitPrefs.resolveDistance(system: UnitSystem(rawValue: units) ?? .metric, override: distanceUnits)
    }

    var body: some View {
        NavigationStack {
            List {
                Group {
                    StatementHeader(title: String(localized: "Training plan"),
                                    subtitle: String(localized: "Only future sessions use a saved edit"))
                        .kernListRow(top: 8)
                    StatementCard {
                        KernSettingsToggle(title: String(localized: "Follow a training plan"),
                                           detail: String(localized: "The plan guides you through each phase. Recording continues when the plan ends."),
                                           isOn: $enabled)
                    }
                    .kernListRow(top: 12)
                }
                if enabled {
                    planRows
                } else if gpsEnabled {
                    pacerCard.kernListRow(top: 12)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 0)
            .kernEditorLook(String(localized: "Training plan"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply plan", action: applyPlan).disabled(enabled && !valid).fontWeight(.semibold)
                }
            }
            .task { load() }
            .confirmationDialog("Delete this template?", isPresented: Binding(get: { deletingTemplate != nil },
                                                                              set: { if !$0 { deletingTemplate = nil } }),
                                titleVisibility: .visible) {
                Button("Delete template", role: .destructive) {
                    if let deletingTemplate {
                        WorkoutGuidancePreferences.deleteTemplates(ids: [deletingTemplate.id])
                        templates = WorkoutGuidancePreferences.templates()
                    }
                    deletingTemplate = nil
                }
                Button("Cancel", role: .cancel) { deletingTemplate = nil }
            }
        }
        .presentationBackground(Statement.ground)
    }

    @ViewBuilder private var planRows: some View {
        if !templates.isEmpty {
            StatementCard {
                KernEyebrow(text: String(localized: "Saved templates"), icon: "square.on.square", tint: Statement.energy)
                KernFlow(spacing: 8) {
                    ForEach(templates) { template in
                        let blocked = !gpsEnabled && template.phases.contains { $0.meters != nil }
                        Button {
                            // Fresh identities reset each row's local target state.
                            phases = template.phases.map { .init(kind: $0.kind, seconds: $0.seconds, meters: $0.meters) }
                        } label: {
                            KernFocusChip(title: template.name, on: false, neutral: true)
                        }
                        .buttonStyle(.kernPlain)
                        .disabled(blocked)
                        .opacity(blocked ? 0.4 : 1)
                        .contextMenu {
                            Button(role: .destructive) { deletingTemplate = template } label: {
                                Label("Delete template", systemImage: "trash")
                            }
                        }
                    }
                }
                .padding(.top, 10)
                Text("Tap one to use its phases. Hold one to delete it.")
                    .font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 8)
            }
            .kernListRow(top: 12)
        }
        KernEyebrow(text: String(localized: "Training phases"), trailing: "\(phases.count)", icon: "list.number", tint: Statement.energy)
            .kernListRow(top: 18)
        ForEach($phases) { $phase in
            KernPhaseRow(phase: $phase, gpsEnabled: gpsEnabled, system: system)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .kernPane(cornerRadius: KernRadius.small)
                .kernListRow(top: 8)
                .swipeActions(edge: .trailing) {
                    Button(role: .destructive) {
                        phases.removeAll { $0.id == phase.id }
                    } label: { Label("Remove", systemImage: "trash") }
                }
        }
        .onMove { phases.move(fromOffsets: $0, toOffset: $1) }
        Button(action: addIntervals) { Label("Add work and recovery", systemImage: "plus") }
            .buttonStyle(KernButtonStyle(kind: .secondary, tint: Statement.text))
            .disabled(phases.count > 62)
            .kernListRow(top: 10)
        KernSettingsNote(text: String(localized: "Time targets use active workout time. Distance targets require GPS and wait during signal loss. Swipe a phase to remove it; hold and drag to reorder."))
            .kernListRow(top: 8)
        if !valid {
            KernSettingsNote(text: String(localized: "Add at least one valid phase. Distance targets need GPS."), color: KernSoft.amber)
                .kernListRow(top: 6)
        }
        StatementCard {
            KernTextRow(label: String(localized: "Save template"), prompt: String(localized: "Template name"), text: $templateName)
            Button("Save template", action: saveTemplate)
                .buttonStyle(KernButtonStyle(kind: .secondary, tint: Statement.text, compact: true))
                .disabled(templateName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !valid)
                .padding(.top, 4)
        }
        .kernListRow(top: 14)
    }

    private var pacerCard: some View {
        StatementCard {
            KernSettingsToggle(title: String(localized: "Pacer"),
                               detail: String(localized: "Compares measured GPS distance with your goal time. Separate from interval plans; pauses do not count."),
                               isOn: $pacer)
            if pacer {
                KernStepRow(label: String(localized: "Distance"),
                            value: UnitFormatter.distanceFromMeters(pacerMeters, system: system),
                            canLess: pacerMeters > 1000, canMore: pacerMeters < 100000,
                            less: { pacerMeters = max(1000, pacerMeters - 1000) },
                            more: { pacerMeters = min(100000, pacerMeters + 1000) })
                KernStepRow(label: String(localized: "Goal time"),
                            value: WorkoutAnnouncementText.duration(Int(pacerSeconds)),
                            canLess: pacerSeconds > 600, canMore: pacerSeconds < 21600,
                            less: { pacerSeconds = max(600, pacerSeconds - 60) },
                            more: { pacerSeconds = min(21600, pacerSeconds + 60) })
            }
        }
    }

    private var valid: Bool {
        let plan = WorkoutGuidance(phases: phases)
        return plan.isValid && (!plan.requiresGPS || gpsEnabled)
    }

    private func load() {
        if !pacerMeters.isFinite || !(1000...100000).contains(pacerMeters) { pacerMeters = 5000 }
        if !pacerSeconds.isFinite || !(600...21600).contains(pacerSeconds) { pacerSeconds = 1800 }
        templates = WorkoutGuidancePreferences.templates()
        if let plan = WorkoutGuidancePreferences.storedPlan() { phases = plan.phases }
    }
    private func addIntervals() {
        let insertAt = phases.last?.kind == .cooldown ? phases.count - 1 : phases.count
        phases.insert(contentsOf: [.init(kind: .work, seconds: 180), .init(kind: .recovery, seconds: 120)], at: insertAt)
    }
    private func saveTemplate() {
        WorkoutGuidancePreferences.saveTemplate(name: templateName, plan: WorkoutGuidance(phases: phases))
        templates = WorkoutGuidancePreferences.templates()
        templateName = ""
    }
    private func applyPlan() {
        if enabled { WorkoutGuidancePreferences.save(WorkoutGuidance(phases: phases)) }
        dismiss()
    }
}

/// One phase of a cardio plan: its kind, time or distance, and the amount, as `WorkoutPhaseEditorRow` steps it.
private struct KernPhaseRow: View {
    @Binding var phase: WorkoutGuidance.Phase
    let gpsEnabled: Bool
    let system: UnitSystem
    @State private var usesDistance: Bool
    @State private var amount: Double

    init(phase: Binding<WorkoutGuidance.Phase>, gpsEnabled: Bool, system: UnitSystem) {
        _phase = phase
        self.gpsEnabled = gpsEnabled
        self.system = system
        _usesDistance = State(initialValue: phase.wrappedValue.meters != nil)
        _amount = State(initialValue: phase.wrappedValue.meters ?? phase.wrappedValue.seconds ?? 60)
    }

    private static let kinds: [(WorkoutGuidance.Phase.Kind, String)] = [
        (.warmup, String(localized: "Warm-up")), (.work, String(localized: "Work interval")),
        (.recovery, String(localized: "Recovery interval")), (.cooldown, String(localized: "Cool-down"))
    ]

    private var tint: Color {
        switch phase.kind {
        case .warmup: KernSoft.amber
        case .work: Statement.heart
        case .recovery: Statement.vitals
        case .cooldown: Statement.sleep
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 2).fill(tint).frame(width: 4, height: 30)
                KernPickRow(label: String(localized: "Phase"), options: Self.kinds, selection: $phase.kind)
            }
            if gpsEnabled || usesDistance {
                KernSegment(labels: [String(localized: "Duration"), String(localized: "Distance")],
                            selection: Binding(get: { usesDistance ? 1 : 0 },
                                               set: { usesDistance = $0 == 1 && gpsEnabled }), fill: true)
            }
            KernStepRow(label: usesDistance ? String(localized: "Distance") : String(localized: "Duration"),
                        value: usesDistance ? UnitFormatter.distanceFromMeters(amount, system: system) : ActiveWorkoutClock.clock(Int(amount)),
                        canLess: amount > (usesDistance ? 50 : 30), canMore: amount < (usesDistance ? 10000 : 3600),
                        less: { amount = max(usesDistance ? 50 : 30, amount - (usesDistance ? 50 : 30)) },
                        more: { amount = min(usesDistance ? 10000 : 3600, amount + (usesDistance ? 50 : 30)) })
        }
        .onChange(of: usesDistance) { _, _ in
            amount = usesDistance ? 400 : 60
            updatePhase()
        }
        .onChange(of: amount) { _, _ in updatePhase() }
    }

    private func updatePhase() {
        phase.seconds = usesDistance ? nil : amount
        phase.meters = usesDistance ? amount : nil
    }
}
