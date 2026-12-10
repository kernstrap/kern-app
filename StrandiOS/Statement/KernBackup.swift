import SwiftUI
import StrandDesign
import StrandCore

// LOCAL PATCH 108 (not upstream): "Backup on this phone" in Kern's look. The same FolderBackup calls as
// upstream's BackupSyncView: choose or change the folder, Kern's own folder when the picker will not
// select, move out of Kern's folder to iCloud Drive or save one copy, daily backup and how many to keep,
// the stale warning, back up now, and restore from the folder behind a list and a confirmation. The
// one-file export, import and CSV export stay upstream's card, linked at the bottom. Upstream's page
// opens from there too.

/// LOCAL PATCH 209: the debug page's name for the one Backup and dashboard page.
struct KernBackupView: View {
    var body: some View { KernBackupSettingsView() }
}

/// LOCAL PATCH 209: a section of the one Backup and dashboard page, no longer a page behind a chooser.
/// LOCAL PATCH 230: rebuilt for the two places and the lock: where backups go and a second copy on the phone,
/// how they are locked, back up now, restore (asking for the code or password when this phone lacks the key), a
/// new recovery code, how many to keep.
struct KernPhoneBackupSection: View {
    // LOCAL PATCH (Kern 1.1.5): read, not watched. It publishes with every heartbeat and nothing here shows that (KernWatch).
    private var model: AppModel { KernWatched.model }

    @State private var auto = FolderBackup.autoEnabled
    @State private var folderLabel = FolderBackup.folderLabel()
    @State private var lastMs = FolderBackup.lastBackupMs
    @State private var keep = FolderBackup.keepCount
    @State private var busy = false
    @State private var placement = FolderBackup.placement()
    @State private var alsoOnPhone = FolderBackup.alsoOnPhone
    @State private var lockMode = KernBackupKeys.mode
    @State private var locked = KernBackupKeys.isLocked

    @State private var alertTitle = ""
    @State private var alertMessage = ""
    @State private var showAlert = false

    @State private var showRestoreSheet = false
    @State private var snapshots: [FolderBackup.Snapshot] = []
    @State private var pendingRestore: FolderBackup.Snapshot?
    @State private var confirmRestore = false
    @State private var askSecretFor: FolderBackup.Snapshot?
    @State private var secretMode: KernBackupLock.Mode = .recoveryCode

    @State private var setup: SetupSheet?
    @State private var confirmNewCode = false

    enum SetupSheet: String, Identifiable {
        case places, lock, newCode
        var id: String { rawValue }
    }

    private var stale: Bool {
        auto && folderLabel != nil && lastMs > 0
            && BackupSync.isBackupStale(lastBackupMs: lastMs, nowMs: Int(Date().timeIntervalSince1970 * 1000.0))
    }
    private var offPhone: Bool { folderLabel != nil && placement == .elsewhere }
    private var inICloud: Bool { offPhone && (folderLabel ?? "").hasPrefix(String(localized: "iCloud Drive")) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            StatementSectionLabel(text: "Where backups go")
            StatementCard {
                Button { setup = .places } label: {
                    HStack(spacing: 12) {
                        icon(inICloud ? "icloud.fill" : (offPhone ? "folder.fill" : "exclamationmark.triangle.fill"),
                             offPhone ? Statement.accent : Statement.heart)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(offPhone ? (folderLabel ?? "") : String(localized: "Only on this iPhone"))
                                .font(.kern(.body)).foregroundStyle(Statement.text)
                            Text(offPhone ? (lastMs > 0 ? String(localized: "Last \(relativeTime(lastMs))") : String(localized: "No backup yet"))
                                          : String(localized: "Deleting Kern deletes them. Tap to choose iCloud Drive."))
                                .font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.kern(.footnote, .semibold)).foregroundStyle(Statement.dim)
                    }
                    .frame(minHeight: 56).contentShape(Rectangle())
                }
                .buttonStyle(.kernPlain)
                if offPhone {
                    StatementRule()
                    Toggle(isOn: $alsoOnPhone) {
                        HStack(spacing: 12) {
                            icon("iphone", Statement.accent)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("On this iPhone too").font(.kern(.body)).foregroundStyle(Statement.text)
                                Text("Files › On My iPhone › Kern › Backups").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                            }
                        }
                    }
                    .tint(Statement.good).frame(minHeight: 56)
                    .onChange(of: alsoOnPhone) { _, on in UserDefaults.standard.set(on, forKey: FolderBackup.alsoOnPhoneKey) }
                }
                StatementRule()
                Button { setup = .lock } label: {
                    HStack(spacing: 12) {
                        icon(locked ? "lock.fill" : "lock.open.fill", locked ? Statement.good : Statement.heart)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(locked ? String(localized: "Locked") : String(localized: "Not locked"))
                                .font(.kern(.body)).foregroundStyle(Statement.text)
                            Text(lockDetail).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.kern(.footnote, .semibold)).foregroundStyle(Statement.dim)
                    }
                    .frame(minHeight: 56).contentShape(Rectangle())
                }
                .buttonStyle(.kernPlain)
            }

            Button(action: backupNow) {
                HStack(spacing: 8) {
                    if busy { ProgressView() }
                    Label(busy ? "Working…" : "Back up now", systemImage: "icloud.and.arrow.up")
                }
            }
            .buttonStyle(KernButtonStyle())   // LOCAL PATCH 184
            .disabled(folderLabel == nil || busy)
            .padding(.horizontal, 16)

            StatementCard {
                actionRow("Restore a backup…", "Replaces everything on this phone", "arrow.uturn.backward", Statement.heart) {
                    openRestorePicker()
                }
                .disabled(folderLabel == nil || busy)
                if lockMode == .recoveryCode && locked {
                    StatementRule()
                    actionRow("New recovery code", "Locks backups from now on with a new code", "key.fill", Statement.text) {
                        confirmNewCode = true
                    }
                    .disabled(busy)
                }
                StatementRule()
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Keep").font(.kern(.body)).foregroundStyle(Statement.text)
                        Text("Older ones are removed, oldest first").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                    }
                    Spacer()
                    Picker("Keep", selection: $keep) {
                        ForEach(FolderBackup.keepOptions, id: \.self) { n in Text("\(n) newest").tag(n) }
                    }
                    .labelsHidden().pickerStyle(.menu).tint(Statement.dim)
                    .onChange(of: keep) { _, n in FolderBackup.keepCount = n }
                }
                .frame(minHeight: 50)
                StatementRule()
                Toggle(isOn: $auto) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Daily backup").font(.kern(.body)).foregroundStyle(Statement.text)
                        Text("About once a day, when you open Kern").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                    }
                }
                .tint(Statement.good).frame(minHeight: 50)
                .disabled(folderLabel == nil)
                .onChange(of: auto) { _, on in FolderBackup.autoEnabled = on }
                if stale {
                    Text("The daily backup hasn't run for a few days. Check the folder is still there: a moved or disconnected cloud folder stops backups without a message.")
                        .font(.kern(.footnote)).foregroundStyle(Statement.heart)
                        .fixedSize(horizontal: false, vertical: true).padding(.bottom, 10)
                }
            }
            Text(locked ? "Each backup is locked before it leaves Kern. Backups made before locking stay readable; delete them from the folder if that matters."
                        : "These backups are not locked. Anyone who gets one of the files can read it.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 16)
                .fixedSize(horizontal: false, vertical: true)
        }
        .alert(alertTitle, isPresented: $showAlert) {
            Button("OK", role: .cancel) {}
        } message: { Text(alertMessage) }
        .sheet(isPresented: $showRestoreSheet) {
            KernRestorePicker(snapshots: snapshots, label: absoluteTime) { chosen in
                showRestoreSheet = false
                pendingRestore = chosen
                if chosen != nil { confirmRestore = true }
            }
        }
        .sheet(item: $askSecretFor) { snap in
            KernUnlockSheet(mode: secretMode) { typed in
                askSecretFor = nil
                if let typed { runRestore(snap, typed: typed) }
            }
        }
        .sheet(item: $setup, onDismiss: refresh) { which in
            switch which {
            case .places: KernBackupSetup(onCancel: { setup = nil }, onDone: { setup = nil })
            case .lock: KernBackupSetup(startAtLock: true, onCancel: { setup = nil }, onDone: { setup = nil })
            case .newCode: KernNewCodeSheet(onDone: { setup = nil })
            }
        }
        .alert("Make a new recovery code?", isPresented: $confirmNewCode) {
            Button("New code") { setup = .newCode }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Backups from now on are locked with the new code. Backups made before keep the old one, so keep the old code until they are gone.")
        }
        .alert("Restore this backup?", isPresented: $confirmRestore, presenting: pendingRestore) { snap in
            Button("Replace all data", role: .destructive) { startRestore(snap) }
            Button("Cancel", role: .cancel) { pendingRestore = nil }
        } message: { snap in
            Text(snap.timeMs > 0
                 ? "Replace all current data with the backup from \(absoluteTime(snap.timeMs))? This cannot be undone."
                 : "Replace all current data with the backup \(snap.name)? This cannot be undone.")
        }
    }

    private var lockDetail: String {
        guard locked else { return String(localized: "Tap to lock them with a key this iPhone keeps, or a password") }
        return lockMode == .password ? String(localized: "With your password") : String(localized: "This iPhone keeps the key")
    }

    private func refresh() {
        folderLabel = FolderBackup.folderLabel()
        placement = FolderBackup.placement()
        lastMs = FolderBackup.lastBackupMs
        auto = FolderBackup.autoEnabled
        alsoOnPhone = FolderBackup.alsoOnPhone
        lockMode = KernBackupKeys.mode
        locked = KernBackupKeys.isLocked
    }

    // MARK: Pieces

    private func icon(_ symbol: String, _ tint: Color) -> some View {
        Image(systemName: symbol).font(.kern(size: 15, .semibold)).foregroundStyle(tint)   // LOCAL PATCH 184: shared size
            .frame(width: 32, height: 32).background(tint.opacity(0.18), in: Circle())
    }

    private func actionRow(_ title: LocalizedStringKey, _ detail: LocalizedStringKey, _ symbol: String, _ tint: Color,
                           _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack(spacing: 12) {
                icon(symbol, tint)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.kern(.body)).foregroundStyle(tint)
                    Text(detail).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                }
                Spacer()
            }
            .frame(minHeight: 50).contentShape(Rectangle())
        }
        .buttonStyle(.kernPlain)
    }

    // MARK: Actions

    private func backupNow() {
        busy = true
        Task {
            defer { busy = false }
            let repo = model.repo
            let ok = await FolderBackup.backupNow(checkpoint: { @Sendable in await repo.checkpointForBackup() })
            lastMs = FolderBackup.lastBackupMs
            alertTitle = ok ? String(localized: "Backed up") : String(localized: "Backup problem")
            alertMessage = ok ? KernBackupPlaces.summary()
                              : String(localized: "Backup failed - re-pick the folder and try again.")
            showAlert = true
        }
    }

    private func openRestorePicker() {
        snapshots = FolderBackup.listSnapshots()
        if snapshots.isEmpty {
            alertTitle = String(localized: "No backups found")
            alertMessage = String(localized: "There are no Kern backups in your folder yet. Use Back up now first.")
            showAlert = true
        } else {
            showRestoreSheet = true
        }
    }

    /// A locked backup this phone has no key for asks for the code or password first.
    private func startRestore(_ snap: FolderBackup.Snapshot) {
        pendingRestore = nil
        if let header = FolderBackup.lockHeader(snapshotNamed: snap.name), KernBackupKeys.storedKey(for: header) == nil {
            secretMode = header.mode
            askSecretFor = snap
        } else {
            runRestore(snap, typed: nil)
        }
    }

    private func runRestore(_ snap: FolderBackup.Snapshot, typed: String?) {
        busy = true
        Task {
            defer { busy = false }
            let result = await Task.detached(priority: .userInitiated) {
                FolderBackup.restore(snapshotNamed: snap.name, typed: typed)
            }.value
            switch result {
            case .imported:
                alertTitle = String(localized: "Restored")
                alertMessage = String(localized: "Fully quit and reopen Kern to load it.")
            case .failure(let m):
                alertTitle = String(localized: "Restore problem"); alertMessage = m
            case .restoreTooLarge(let name, let limit):
                // #1807: recoverable through the one-file import, which asks to confirm a large backup.
                let cap = ByteCountFormatter.string(fromByteCount: limit, countStyle: .file)
                alertTitle = String(localized: "Backup problem")
                alertMessage = String(localized: "\(name) is larger than the \(cap) Kern restores without asking. You can still restore it under One file › Import, which will ask you to confirm.")
            case .cancelled, .exported, .exportedOversize:
                alertTitle = String(localized: "Restore problem"); alertMessage = String(localized: "Couldn't restore that backup.")
            }
            showAlert = true
        }
    }

    private func relativeTime(_ ms: Int) -> String {
        RelativeDateTimeFormatter().localizedString(for: Date(timeIntervalSince1970: Double(ms) / 1000.0), relativeTo: Date())
    }

    private func absoluteTime(_ ms: Int) -> String {
        let f = DateFormatter()
        f.locale = AppClock.formattingLocale
        f.dateStyle = .medium
        f.timeStyle = .short
        return f.string(from: Date(timeIntervalSince1970: Double(ms) / 1000.0))
    }
}

/// LOCAL PATCH 230: the code or password for a locked backup this phone has no key for.
private struct KernUnlockSheet: View {
    let mode: KernBackupLock.Mode
    let onDone: (String?) -> Void
    @State private var typed = ""

    var body: some View {
        KernSetupPage(eyebrow: String(localized: "Restore"),
                      title: mode == .password ? String(localized: "Type the password") : String(localized: "Type the recovery code")) {
            KernSecretField(mode: mode, text: $typed)
        } actions: {
            Button(String(localized: "Restore")) { onDone(typed) }.buttonStyle(KernButtonStyle()).disabled(typed.isEmpty)
            KernSetupLink(String(localized: "Cancel")) { onDone(nil) }
        }
    }
}

/// LOCAL PATCH 230: a new recovery code, shown once.
private struct KernNewCodeSheet: View {
    let onDone: () -> Void
    @State private var code: String?
    @State private var copied = false

    var body: some View {
        KernSetupPage(eyebrow: String(localized: "Backups"), title: String(localized: "Your new recovery code"),
                      subtitle: String(localized: "Backups from now on are locked with it. Keep it somewhere that is not this phone.")) {
            if let code {
                KernRecoveryCodeCard(code: code, copied: $copied)
            } else {
                Text("The iCloud Keychain did not take the new key. Nothing changed.")
                    .font(.kern(.body)).foregroundStyle(Statement.heart)
            }
        } actions: {
            Button(code == nil ? String(localized: "Close") : String(localized: "I saved it"), action: onDone)
                .buttonStyle(KernButtonStyle())
        }
        .onAppear { if code == nil { code = KernBackupKeys.setUpRecoveryCode() } }
    }
}

// MARK: - LOCAL PATCH 209: one file

/// The whole database as one file, out and back in, and a CSV of the days: the original Settings' "Backup &
/// restore" card with its calls (`DataBackup`, `CsvExport`), messages and the confirmation for a large backup.
/// It was the one part of backing up that only an original page did.
struct KernBackupFileSection: View {
    // LOCAL PATCH (Kern 1.1.5): read, not watched. It publishes with every heartbeat and nothing here shows that (KernWatch).
    private var model: AppModel { KernWatched.model }
    @State private var busy = false
    @State private var alertTitle = ""
    @State private var alertMessage = ""
    @State private var showAlert = false
    @State private var oversizeMessage = ""
    @State private var showOversize = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            StatementSectionLabel(text: "One file")
            StatementCard {
                row("Export a backup", "Everything in one .noopbak file, to copy to another phone", "square.and.arrow.up", Statement.text) {
                    run { await DataBackup.runExport(checkpoint: { await model.repo.checkpointForBackup() }) }
                }
                StatementRule()
                row("Import a backup…", "Replaces everything on this phone with the file", "square.and.arrow.down", Statement.heart) {
                    importFile(allowOversize: false)
                }
                StatementRule()
                row("Export a CSV", "Days, sleeps, workouts and journal as a zip in the strap app's export format", "tablecells", Statement.text) {
                    csv()
                }
                if busy {
                    StatementRule()
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Working…").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                    }
                    .padding(.vertical, 10)
                }
            }
            KernSettingsNote(text: "The file is a plain zip that anyone who gets it can open. An import keeps your old data in a side file and needs Kern quit and reopened. The CSV re-imports into Kern as a strap app export; figures Kern worked out are marked APPROXIMATE.")
        }
        .alert(alertTitle, isPresented: $showAlert) {
            Button("OK", role: .cancel) {}
        } message: { Text(alertMessage) }
        .alert("Backup problem", isPresented: $showOversize) {
            Button("Restore") { importFile(allowOversize: true) }
            Button("Cancel", role: .cancel) {}
        } message: { Text(oversizeMessage) }
    }

    private func row(_ title: String, _ detail: String, _ symbol: String, _ tint: Color,
                     _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.kern(size: 15, .semibold)).foregroundStyle(tint)
                    .frame(width: 32, height: 32).background(tint.opacity(0.14), in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.kern(.body)).foregroundStyle(tint)
                    Text(detail).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 50).contentShape(Rectangle())
        }
        .buttonStyle(.kernPlain)
        .disabled(busy)
        .opacity(busy ? 0.5 : 1)
    }

    private func run(_ work: @escaping () async -> DataBackup.BackupResult) {
        busy = true
        Task {
            let result = await work()
            handle(result)
        }
    }

    private func importFile(allowOversize: Bool) {
        run { await DataBackup.runImport(allowOversize: allowOversize) }
    }

    private func csv() {
        busy = true
        Task {
            let result = await CsvExport.run(repo: model.repo)
            busy = false
            switch result {
            case .cancelled:
                return
            case .exported(let url):
                alertTitle = String(localized: "CSV exported")
                alertMessage = String(localized: "Saved to \(url.lastPathComponent). The zip re-imports into Kern (Sources › Strap app export) on any Mac, iPhone, or Android device.")
            case .failure(let message):
                alertTitle = String(localized: "Export problem")
                alertMessage = message
            }
            showAlert = true
        }
    }

    /// The original card's words for each outcome.
    private func handle(_ result: DataBackup.BackupResult) {
        busy = false
        switch result {
        case .cancelled:
            return
        case .exported(let url):
            alertTitle = String(localized: "Backup exported")
            alertMessage = String(localized: "Saved to \(url.lastPathComponent). Copy this file to your other \(Platform.deviceNoun) and use Import there to restore everything.")
        case .exportedOversize(let url, let bytes, let limit):
            let size = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
            let cap = ByteCountFormatter.string(fromByteCount: limit, countStyle: .file)
            alertTitle = String(localized: "Backup exported")
            alertMessage = String(localized: "Saved to \(url.lastPathComponent). Your database is \(size), over the \(cap) Kern restores without asking. The backup is complete and valid, and restoring it will ask you to confirm once.")
        case .restoreTooLarge(let name, let limit):
            let cap = ByteCountFormatter.string(fromByteCount: limit, countStyle: .file)
            oversizeMessage = String(localized: "\(name) is larger than the \(cap) Kern restores without asking. That limit guards against a malicious archive expanding to fill this \(Platform.deviceNoun): a backup you exported yourself is not that. Restoring it needs the space the database will take. You'll be asked to choose the file again.")
            showOversize = true
            return
        case .imported:
            alertTitle = String(localized: "Backup imported")
            alertMessage = String(localized: "Your data has been restored. Quit and reopen Kern for it to take effect.")
        case .failure(let message):
            alertTitle = String(localized: "Backup problem")
            alertMessage = message
        }
        showAlert = true
    }
}

/// The folder's backups, newest first; choosing one hands it back for the confirmation.
private struct KernRestorePicker: View {
    let snapshots: [FolderBackup.Snapshot]
    let label: (Int) -> String
    let onChoose: (FolderBackup.Snapshot?) -> Void

    var body: some View {
        NavigationStack {
            StatementScreen {
                StatementCard {
                    ForEach(Array(snapshots.enumerated()), id: \.element.id) { index, snap in
                        if index > 0 { StatementRule() }
                        Button { onChoose(snap) } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 1) {
                                    // A hand-named file without a date shows its name, never 1 January 1970.
                                    Text(snap.timeMs > 0 ? label(snap.timeMs) : snap.name)
                                        .font(.kern(.body)).foregroundStyle(Statement.text)
                                    if snap.timeMs > 0 {
                                        Text(snap.name).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                                    }
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.kern(.footnote, .semibold)).foregroundStyle(Statement.dim)
                            }
                            .frame(minHeight: 50).contentShape(Rectangle())
                        }
                        .buttonStyle(.kernPlain)
                    }
                }
            }
            .navigationTitle("Choose a backup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { onChoose(nil) } }
            }
        }
    }
}
