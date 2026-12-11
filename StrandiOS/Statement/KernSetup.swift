import SwiftUI
import UIKit
import CoreBluetooth
import UserNotifications
import UniformTypeIdentifiers
import StrandCore

// LOCAL PATCH 230: Kern's first run, in Kern's look, in place of the original 12-step wizard.
//
// Welcome (or restore a backup), the strap, about you, keep your data safe (where, then the lock; cannot be
// skipped), notifications, done (the first backup runs there). The backup part is its own view
// (`KernBackupSetup`) so Settings › Backup and the one-time prompt on Home use the same screens.

// MARK: - The page every setup screen is

struct KernSetupPage<Content: View, Actions: View>: View {
    var step: Int? = nil
    var eyebrow: String? = nil
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var content: () -> Content
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let step {
                        KernEyebrow(text: String(localized: "Step \(step) of 5"), color: Statement.dim)
                    } else if let eyebrow {
                        KernEyebrow(text: eyebrow, color: Statement.dim)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text(title).font(.kern(.largeTitle, .bold)).foregroundStyle(Statement.text)
                            .fixedSize(horizontal: false, vertical: true)
                        if let subtitle {
                            Text(subtitle).font(.kern(.body)).foregroundStyle(Statement.dim)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    content()
                }
                .padding(.horizontal, 20)
                .padding(.top, 28)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            VStack(spacing: 6) { actions() }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 12)
        }
        .background(KernGround(strength: 0.7).ignoresSafeArea())
        .foregroundStyle(Statement.text)
    }
}

/// The quiet action under the main button ("Later", "Not now").
struct KernSetupLink: View {
    let title: String
    let action: () -> Void
    init(_ title: String, action: @escaping () -> Void) { self.title = title; self.action = action }
    var body: some View {
        Button(action: action) {
            Text(title).font(.kern(.body, .semibold)).foregroundStyle(Statement.dim)
                .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.kernPlain)
    }
}

/// One line of a setup card: an icon, what it is, its state, and a tick when it is done.
struct KernSetupRow: View {
    let symbol: String
    let title: String
    var detail: String? = nil
    var done = false
    var working = false
    var tint: Color = Statement.accent

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.kern(size: 15, .semibold)).foregroundStyle(tint)
                .frame(width: 32, height: 32).background(tint.opacity(0.18), in: Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.kern(.body)).foregroundStyle(Statement.text)
                if let detail {
                    Text(detail).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            if working {
                ProgressView()
            } else if done {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 20)).foregroundStyle(Statement.good)
            }
        }
        .frame(minHeight: 52)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - The flow

struct KernSetupFlow: View {
    let onFinished: () -> Void

    enum Stage { case welcome, restore, strap, about, backup, notifications, weather, done }   // LOCAL PATCH: weather
    @State private var stage: Stage = KernSetupFlow.debugStart

    var body: some View {
        ZStack {
            switch stage {
            case .welcome:
                KernSetupWelcome(onStart: { go(.strap) }, onRestore: { go(.restore) },
                                 onExample: {   // LOCAL PATCH (Kern 1.1.8)
                                     await KernExample.enter(model: KernWatched.model)
                                     onFinished()
                                 })
            case .restore:
                KernSetupRestore(onBack: { go(.welcome) }, onFinished: onFinished)
            case .strap:
                KernSetupStrap(onNext: { go(.about) })
            case .about:
                KernSetupAbout(onNext: { go(.backup) })
            case .backup:
                KernBackupSetup(step: 3, onDone: { go(.notifications) })
            case .notifications:
                KernSetupNotifications(onNext: { go(.weather) })   // LOCAL PATCH
            case .weather:
                KernSetupWeather(onNext: { go(.done) })   // LOCAL PATCH
            case .done:
                KernSetupDone(onFinished: onFinished)
            }
        }
        .transition(.opacity)
    }

    private func go(_ next: Stage) {
        withAnimation(.easeInOut(duration: 0.25)) { stage = next }
    }

    /// `-kernSetupStage strap` and so on, for screenshots.
    private static var debugStart: Stage {
        #if DEBUG
        switch UserDefaults.standard.string(forKey: "kernSetupStage") {
        case "restore": return .restore
        case "strap": return .strap
        case "about": return .about
        case "backup": return .backup
        case "notifications": return .notifications
        case "weather": return .weather   // LOCAL PATCH
        case "done": return .done
        default: return .welcome
        }
        #else
        return .welcome
        #endif
    }
}

// MARK: Welcome

private struct KernSetupWelcome: View {
    let onStart: () -> Void
    let onRestore: () -> Void
    /// LOCAL PATCH (Kern 1.1.8): "Look around with example data" (`KernExample`), for someone without a strap yet.
    let onExample: () async -> Void
    @State private var filling = false

    var body: some View {
        KernSetupPage(title: String(localized: "Your strap, on your phone"),
                      subtitle: String(localized: "Sleep, charge, strain and heart, worked out on this iPhone. No account, nothing sent anywhere you did not choose.")) {
            Image(systemName: "bolt.heart.fill")
                .font(.system(size: 54, weight: .semibold))
                .foregroundStyle(Statement.accent)
                .frame(maxWidth: .infinity, minHeight: 180)
                .accessibilityHidden(true)
        } actions: {
            Button(String(localized: "Set up Kern"), action: onStart).buttonStyle(KernButtonStyle())
                .disabled(filling)
            KernSetupLink(String(localized: "Restore from a backup"), action: onRestore)
                .disabled(filling)
            KernSetupLink(filling ? String(localized: "Filling in example data…")
                                  : String(localized: "Look around with example data")) {
                filling = true
                Task { await onExample() }
            }
            .disabled(filling)
        }
    }
}

// MARK: Restore

private struct KernSetupRestore: View {
    let onBack: () -> Void
    let onFinished: () -> Void

    @State private var listed: [FolderBackup.LockedSnapshot] = []
    @State private var looked = false
    @State private var chosen: String?
    @State private var typed = ""
    @State private var busy = false
    @State private var failure: String?
    @State private var restored = false

    private var chosenLock: KernBackupLock.Header? { listed.first { $0.snapshot.name == chosen }?.lock ?? nil }
    private var needsSecret: Bool {
        guard let lock = chosenLock else { return false }
        return KernBackupKeys.storedKey(for: lock) == nil
    }

    var body: some View {
        if restored {
            KernSetupPage(eyebrow: String(localized: "Welcome back"), title: String(localized: "Restored"),
                          subtitle: String(localized: "Close Kern and open it again to load your data. Then pair your strap in Settings › Strap.")) {
                EmptyView()
            } actions: {
                Button(String(localized: "Close Kern")) {
                    onFinished()
                    // The restored database is read at launch; the original page says the same ("quit and reopen").
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { exit(0) }
                }
                .buttonStyle(KernButtonStyle())
            }
        } else {
            KernSetupPage(eyebrow: String(localized: "Welcome back"), title: String(localized: "Restore a backup"),
                          subtitle: looked ? nil : String(localized: "In the next screen open iCloud Drive, then the Kern Backups folder (or wherever your backups are), and tap Open.")) {
                if looked {
                    if listed.isEmpty {
                        Text("No Kern backups in that folder. Choose another one.")
                            .font(.kern(.body)).foregroundStyle(Statement.dim)
                    } else {
                        StatementCard {
                            ForEach(Array(listed.prefix(8).enumerated()), id: \.element.id) { index, item in
                                if index > 0 { StatementRule() }
                                Button { chosen = item.snapshot.name; typed = ""; failure = nil } label: {
                                    HStack(spacing: 12) {
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(item.snapshot.timeMs > 0 ? when(item.snapshot.timeMs) : item.snapshot.name)
                                                .font(.kern(.body)).foregroundStyle(Statement.text)
                                            Text(item.lock == nil ? String(localized: "Not locked") : String(localized: "Locked"))
                                                .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                                        }
                                        Spacer()
                                        Image(systemName: chosen == item.snapshot.name ? "largecircle.fill.circle" : "circle")
                                            .font(.system(size: 20)).foregroundStyle(chosen == item.snapshot.name ? Statement.accent : Statement.dim)
                                    }
                                    .frame(minHeight: 52).contentShape(Rectangle())
                                }
                                .buttonStyle(.kernPlain)
                            }
                        }
                        if let lock = chosenLock {
                            if needsSecret {
                                KernSecretField(mode: lock.mode, text: $typed)
                            } else {
                                Text("This iPhone has the key from your iCloud Keychain, so nothing to type.")
                                    .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                            }
                        }
                    }
                }
                if let failure {
                    Text(failure).font(.kern(.footnote)).foregroundStyle(Statement.heart)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } actions: {
                if looked && !listed.isEmpty {
                    Button {
                        restore()
                    } label: {
                        HStack(spacing: 8) {
                            if busy { ProgressView() }
                            Text(busy ? String(localized: "Restoring…") : String(localized: "Restore"))
                        }
                    }
                    .buttonStyle(KernButtonStyle())
                    .disabled(chosen == nil || busy || (needsSecret && typed.isEmpty))
                    KernSetupLink(String(localized: "Choose another folder")) { pick() }
                } else {
                    Button(String(localized: "Choose the folder")) { pick() }.buttonStyle(KernButtonStyle()).disabled(busy)
                }
                KernSetupLink(String(localized: "Start fresh instead"), action: onBack)
            }
        }
    }

    private func pick() {
        failure = nil
        busy = true
        Task {
            defer { busy = false }
            guard await FolderBackup.pickRestoreFolder() else { return }
            listed = FolderBackup.listSnapshotsWithLock()
            looked = true
            chosen = listed.first?.snapshot.name
            typed = ""
        }
    }

    private func restore() {
        guard let name = chosen else { return }
        let lock = chosenLock
        let secret = needsSecret ? typed : nil
        busy = true
        failure = nil
        Task {
            defer { busy = false }
            let result = await Task.detached(priority: .userInitiated) {
                FolderBackup.restore(snapshotNamed: name, typed: secret)
            }.value
            switch result {
            case .imported:
                if let lock {
                    await Task.detached(priority: .userInitiated) { KernBackupKeys.adoptAfterRestore(lock, typed: secret) }.value
                }
                FolderBackup.autoEnabled = true
                restored = true
            case .failure(let message):
                failure = message
            case .restoreTooLarge:
                failure = String(localized: "This backup is larger than Kern restores without asking. Set up fresh, then restore it from Settings › Backup › One file.")
            default:
                failure = String(localized: "Couldn't restore that backup.")
            }
        }
    }

    private func when(_ ms: Int) -> String {
        Date(timeIntervalSince1970: Double(ms) / 1000).formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())
    }
}

/// Where the recovery code or the password is typed to open a locked backup.
struct KernSecretField: View {
    let mode: KernBackupLock.Mode
    @Binding var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Group {
                if mode == .password {
                    SecureField(String(localized: "Password"), text: $text)
                        .textContentType(.password)
                } else {
                    TextField(String(localized: "Recovery code"), text: $text)
                        .textInputAutocapitalization(.characters)
                        .font(.system(.body, design: .monospaced))
                }
            }
            .autocorrectionDisabled()
            .padding(.horizontal, 14).frame(minHeight: 50)
            .background(Statement.raised, in: RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous))
            Text(mode == .password
                 ? String(localized: "This iPhone does not have the key. Type the password these backups were locked with.")
                 : String(localized: "This iPhone does not have the key. Type the recovery code you saved when you set up backups."))
                .font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: Strap

private struct KernSetupStrap: View {
    let onNext: () -> Void
    // LOCAL PATCH (Kern 1.1.5): read, not watched. It publishes with every heartbeat and nothing here shows that (KernWatch).
    private var model: AppModel { KernWatched.model }
    // LOCAL PATCH (Kern 1.1.5): redraws when what it shows changes, not with every heartbeat (KernWatch).
    @StateObject private var liveWatch = KernWatched.live { [$0.advertisingName, $0.bonded, $0.connected] }
    private var live: LiveState { liveWatch.object }
    @AppStorage("selectedWhoopModel") private var selectedModelRaw = WhoopModel.whoop4.rawValue
    @State private var scanning = false
    @State private var slow = false
    @State private var bluetooth = CBManager.authorization

    private var selectedModel: WhoopModel { WhoopModel(rawValue: selectedModelRaw) ?? .whoop4 }

    var body: some View {
        KernSetupPage(step: 1, title: String(localized: "Find your strap"),
                      subtitle: String(localized: "Put it on and keep it close. Kern asks for Bluetooth once.")) {
            if !live.bonded {
                Picker(String(localized: "Strap"), selection: Binding(get: { selectedModel }, set: { switchModel($0) })) {
                    ForEach(WhoopModel.allCases) { Text($0.displayName).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            StatementCard {
                KernSetupRow(symbol: "dot.radiowaves.left.and.right", title: String(localized: "Bluetooth"),
                             detail: bluetoothDetail, done: bluetooth == .allowedAlways,
                             tint: bluetooth == .denied || bluetooth == .restricted ? Statement.heart : Statement.accent)
                StatementRule()
                KernSetupRow(symbol: "circle.circle", title: StrapDisplayName.clean(live.advertisingName) ?? selectedModel.displayName,
                             detail: strapDetail, done: live.connected || live.bonded,
                             working: scanning && !live.connected && !live.bonded)
                StatementRule()
                KernSetupRow(symbol: "lock.shield", title: String(localized: "Pairing"), detail: pairDetail,
                             done: live.bonded, working: live.connected && !live.bonded)
            }
            if slow && !live.connected {
                Text(selectedModel == .whoop5mg
                     ? String(localized: "Not found yet. Check it is charged and on your wrist. A Gen 5 strap pairs with one app at a time: unpair it in the strap's own app and close that app, then try again.")
                     : String(localized: "Not found yet. Check it is charged and on your wrist, and that the strap's own app is closed."))
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
            }
            Text("No strap yet? You can pair later from Settings › Strap.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim)
        } actions: {
            if live.bonded {
                Button(String(localized: "Continue"), action: onNext).buttonStyle(KernButtonStyle())
            } else {
                Button(scanning ? String(localized: "Looking…") : String(localized: "Find my strap")) { scan() }
                    .buttonStyle(KernButtonStyle())
                    .disabled(scanning || bluetooth == .denied || bluetooth == .restricted)
                KernSetupLink(String(localized: "Later"), action: onNext)
            }
        }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
            bluetooth = CBManager.authorization
        }
        .onDisappear { scanning = false }
    }

    private var bluetoothDetail: String {
        switch bluetooth {
        case .allowedAlways: return String(localized: "Allowed")
        case .denied, .restricted: return String(localized: "Off for Kern. Turn it on in Settings › Kern › Bluetooth.")
        default: return String(localized: "Asked when you tap Find my strap")
        }
    }

    private var strapDetail: String {
        if live.bonded || live.connected { return String(localized: "Found") }
        if scanning { return String(localized: "Looking…") }
        return String(localized: "Not looked for yet")
    }

    private var pairDetail: String {
        if live.bonded { return String(localized: "Paired") }
        if live.connected { return String(localized: "Confirm the request on screen if one appears") }
        return String(localized: "After it is found")
    }

    private func scan(_ which: WhoopModel? = nil) {
        scanning = true
        slow = false
        model.scan(model: which ?? selectedModel)
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) {
            if !live.connected && !live.bonded {
                scanning = false
                withAnimation { slow = true }
            }
        }
    }

    private func switchModel(_ next: WhoopModel) {
        selectedModelRaw = next.rawValue
        guard scanning, !live.bonded else { return }
        model.disconnect()
        scan(next)
    }
}

// MARK: About you

private struct KernSetupAbout: View {
    let onNext: () -> Void
    @EnvironmentObject private var profile: ProfileStore
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    private var unitSystem: UnitSystem { UnitSystem(rawValue: unitSystemRaw) ?? .metric }

    var body: some View {
        KernSetupPage(step: 2, title: String(localized: "About you"),
                      subtitle: String(localized: "Energy and heart zones are worked out from these. Kept on this iPhone.")) {
            StatementCard {
                DatePicker(selection: $profile.dateOfBirth, in: ProfileStore.dateOfBirthRange, displayedComponents: .date) {
                    Text("Born").font(.kern(.body))
                }
                .frame(minHeight: 52)
                StatementRule()
                Stepper(value: $profile.heightCm, in: 120...230, step: 1) {
                    HStack {
                        Text("Height").font(.kern(.body))
                        Spacer()
                        Text(UnitFormatter.heightFromCentimeters(profile.heightCm, system: unitSystem))
                            .font(.kern(.body)).foregroundStyle(Statement.dim)
                    }
                }
                .frame(minHeight: 52)
                StatementRule()
                Stepper(value: $profile.weightKg, in: 30...250, step: 0.5) {
                    HStack {
                        Text("Weight").font(.kern(.body))
                        Spacer()
                        Text(UnitFormatter.massFromKilograms(profile.weightKg, system: unitSystem))
                            .font(.kern(.body)).foregroundStyle(Statement.dim)
                    }
                }
                .frame(minHeight: 52)
                StatementRule()
                HStack {
                    Text("Sex for the formulas").font(.kern(.body))
                    Spacer()
                    Picker(String(localized: "Sex for the formulas"), selection: $profile.sex) {
                        Text("Male").tag("male")
                        Text("Female").tag("female")
                        Text("Other").tag("nonbinary")
                    }
                    .labelsHidden().pickerStyle(.menu).tint(Statement.dim)
                }
                .frame(minHeight: 52)
                StatementRule()
                HStack {
                    Text("Units").font(.kern(.body))
                    Spacer()
                    Picker(String(localized: "Units"), selection: $unitSystemRaw) {
                        Text("Metric").tag(UnitSystem.metric.rawValue)
                        Text("Imperial").tag(UnitSystem.imperial.rawValue)
                    }
                    .labelsHidden().pickerStyle(.menu).tint(Statement.dim)
                }
                .frame(minHeight: 52)
            }
            .tint(Statement.accent)
            Text("Estimated max heart rate · \(profile.hrMax) bpm")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim)
        } actions: {
            Button(String(localized: "Continue"), action: onNext).buttonStyle(KernButtonStyle())
        }
    }
}

// MARK: Notifications

private struct KernSetupNotifications: View {
    let onNext: () -> Void

    var body: some View {
        KernSetupPage(step: 4, title: String(localized: "When Kern speaks up"),
                      subtitle: String(localized: "Only for these. Each one has a switch in Settings.")) {
            StatementCard {
                KernSetupRow(symbol: "alarm", title: String(localized: "Your alarm and bedtime"))
                StatementRule()
                KernSetupRow(symbol: "battery.25", title: String(localized: "Strap battery low"))
                StatementRule()
                KernSetupRow(symbol: "externaldrive.badge.exclamationmark", title: String(localized: "A backup could not be made"))
                StatementRule()
                KernSetupRow(symbol: "moon.zzz", title: String(localized: "Morning question about your night"))
            }
        } actions: {
            Button(String(localized: "Allow notifications")) {
                UNUserNotificationCenter.current().getNotificationSettings { settings in
                    guard settings.authorizationStatus == .notDetermined else {
                        Task { @MainActor in onNext() }
                        return
                    }
                    UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in
                        Task { @MainActor in onNext() }
                    }
                }
            }
            .buttonStyle(KernButtonStyle())
            KernSetupLink(String(localized: "Not now"), action: onNext)
        }
    }
}

// MARK: Weather

/// LOCAL PATCH: the weather behind Home asks for the phone's place. Asked here, at a moment of its own; it used
/// to be asked when Home first showed, where it collided with the other first-launch prompts and was lost.
private struct KernSetupWeather: View {
    let onNext: () -> Void
    @AppStorage(KernSkyWeather.enabledKey) private var skyOn = true

    var body: some View {
        KernSetupPage(step: 5, title: String(localized: "Weather on Home"),
                      subtitle: String(localized: "The sky behind Home can show the weather where you are. You can turn it off any time in Settings › App › Home screen.")) {   // LOCAL PATCH
            StatementCard {
                KernSetupRow(symbol: "location", title: String(localized: "Your place is read once a day, to about a kilometre"))
                StatementRule()
                KernSetupRow(symbol: "cloud.sun", title: String(localized: "Only that rounded place goes to Open-Meteo, for the weather"))
                StatementRule()
                KernSetupRow(symbol: "moon.stars", title: String(localized: "Without it, the sky follows the clock"))
            }
        } actions: {
            Button(String(localized: "Show the weather")) {
                skyOn = true
                KernSkyWeather.shared.askForPlace(then: onNext)
            }
            .buttonStyle(KernButtonStyle())
            KernSetupLink(String(localized: "No weather")) {
                skyOn = false
                onNext()
            }
        }
    }
}

// MARK: Done

private struct KernSetupDone: View {
    let onFinished: () -> Void
    // LOCAL PATCH (Kern 1.1.5): read, not watched. It publishes with every heartbeat and nothing here shows that (KernWatch).
    private var model: AppModel { KernWatched.model }
    // LOCAL PATCH (Kern 1.1.5): redraws when what it shows changes, not with every heartbeat (KernWatch).
    @StateObject private var liveWatch = KernWatched.live { [$0.advertisingName, $0.bonded] }
    private var live: LiveState { liveWatch.object }
    @State private var backup: Bool? = nil   // nil while it runs

    var body: some View {
        KernSetupPage(title: String(localized: "All set")) {
            StatementCard {
                KernSetupRow(symbol: "circle.circle", title: String(localized: "Strap"),
                             detail: live.bonded ? String(localized: "\(StrapDisplayName.clean(live.advertisingName) ?? String(localized: "Your strap")) · paired")
                                                 : String(localized: "Not paired yet. Pair it in Settings › Strap."),
                             done: live.bonded)
                StatementRule()
                KernSetupRow(symbol: "externaldrive.badge.checkmark", title: String(localized: "First backup"),
                             detail: backupDetail, done: backup == true, working: backup == nil,
                             tint: backup == false ? Statement.heart : Statement.accent)
            }
            Text("Your first full night gives the first sleep score.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim)
        } actions: {
            Button(String(localized: "Open Kern"), action: onFinished).buttonStyle(KernButtonStyle())
        }
        .task {
            let repo = model.repo
            backup = await FolderBackup.backupNow(checkpoint: { @Sendable in await repo.checkpointForBackup() })
        }
    }

    private var backupDetail: String {
        switch backup {
        case nil: return String(localized: "Making it now…")
        case false?: return String(localized: "Could not be made. Try Back up now in Settings › Backup.")
        case true?: return KernBackupPlaces.summary()
        }
    }
}

/// "iCloud Drive and this iPhone · locked", from where backups go and the lock.
enum KernBackupPlaces {
    static func summary() -> String {
        let main = FolderBackup.folderLabel() ?? String(localized: "No folder")
        let both = FolderBackup.alsoOnPhone && !FolderBackup.useInternalFolder
        let places = both ? String(localized: "\(main) and this iPhone") : main
        return KernBackupKeys.isLocked ? String(localized: "\(places) · locked") : places
    }
}

// MARK: - Keep your data safe (setup, Settings and the Home prompt)

struct KernBackupSetup: View {
    var step: Int? = nil
    var startAtLock = false
    var onCancel: (() -> Void)? = nil
    let onDone: () -> Void

    enum Screen { case places, iCloudOff, lock, code, password }
    @State private var screen: Screen = .places
    @State private var started = false

    var body: some View {
        Group {
            switch screen {
            case .places: KernBackupPlacesScreen(step: step, onCancel: onCancel, onNext: { go(.lock) }, onICloudOff: { go(.iCloudOff) })
            case .iCloudOff: KernICloudOffScreen(step: step, onDone: { go(.lock) }, onBack: { go(.places) })
            case .lock: KernLockChoiceScreen(step: step, onCode: { go(.code) }, onPassword: { go(.password) })
            case .code: KernRecoveryCodeScreen(step: step, onDone: onDone, onPassword: { go(.password) })
            case .password: KernPasswordScreen(step: step, onDone: onDone, onInstead: { go(.lock) })
            }
        }
        .onAppear {
            guard !started else { return }
            started = true
            #if DEBUG
            switch UserDefaults.standard.string(forKey: "kernBackupScreen") {
            case "iCloudOff": screen = .iCloudOff
            case "lock": screen = .lock
            case "code": screen = .code
            case "password": screen = .password
            default: if startAtLock { screen = .lock }
            }
            #else
            if startAtLock { screen = .lock }
            #endif
        }
    }

    private func go(_ next: Screen) { withAnimation(.easeInOut(duration: 0.25)) { screen = next } }
}

private struct KernBackupPlacesScreen: View {
    let step: Int?
    let onCancel: (() -> Void)?
    let onNext: () -> Void
    let onICloudOff: () -> Void

    @State private var label = FolderBackup.folderLabel()
    @State private var placement = FolderBackup.placement()
    @State private var alsoOnPhone = FolderBackup.alsoOnPhone
    @State private var busy = false
    @State private var note: String?

    private var offPhone: Bool { FolderBackup.hasFolder && placement == .elsewhere }
    private var inICloud: Bool { offPhone && (label ?? "").hasPrefix(String(localized: "iCloud Drive")) }

    var body: some View {
        KernSetupPage(step: step, eyebrow: step == nil ? String(localized: "Backups") : nil,
                      title: String(localized: "Keep your data safe"),
                      subtitle: String(localized: "Your nights only live on this iPhone. Deleting Kern or losing the phone deletes them, unless there is a copy somewhere else.")) {
            StatementCard {
                KernSetupRow(symbol: inICloud ? "icloud.fill" : "folder.fill",
                             title: offPhone ? (inICloud ? String(localized: "iCloud Drive") : (label ?? "")) : String(localized: "iCloud Drive"),
                             detail: offPhone ? String(localized: "\(label ?? "") · every day, newest \(FolderBackup.keepCount)")
                                              : String(localized: "Not chosen yet"),
                             done: offPhone, working: busy)
                StatementRule()
                Toggle(isOn: $alsoOnPhone) {
                    KernSetupRow(symbol: "iphone", title: String(localized: "On this iPhone"),
                                 detail: String(localized: "Files › On My iPhone › Kern › Backups"))
                }
                .tint(Statement.good)
                .onChange(of: alsoOnPhone) { _, on in UserDefaults.standard.set(on, forKey: FolderBackup.alsoOnPhoneKey) }
            }
            if !offPhone {
                Text("In the next screen, open iCloud Drive and tap Open. Kern makes a Kern Backups folder there itself.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
            }
            if let note {
                Text(note).font(.kern(.footnote)).foregroundStyle(Statement.heart).fixedSize(horizontal: false, vertical: true)
            }
        } actions: {
            if offPhone {
                Button(String(localized: "Continue"), action: onNext).buttonStyle(KernButtonStyle())
                KernSetupLink(String(localized: "Choose another folder")) { pick(iCloud: false) }
            } else {
                Button(String(localized: "Choose iCloud Drive")) { pick(iCloud: true) }
                    .buttonStyle(KernButtonStyle()).disabled(busy)
                KernSetupLink(String(localized: "Use another folder")) { pick(iCloud: false) }
                // LOCAL PATCH (Kern 1.1.12): setup had no way past this screen when iOS hands back no folder (a
                // sideloaded build, ryanbr/noop #2356: Open does nothing). "Not now" keeps backups on this
                // iPhone, as the iCloud-off screen's "Not now" does, and goes on.
                if onCancel == nil {
                    KernSetupLink(String(localized: "Not now")) {
                        FolderBackup.useNoopFolder()
                        FolderBackup.autoEnabled = true
                        onNext()
                    }
                }
            }
            if let onCancel { KernSetupLink(String(localized: "Later"), action: onCancel) }
        }
    }

    private func pick(iCloud: Bool) {
        note = nil
        busy = true
        Task {
            defer { busy = false }
            let outcome = await FolderBackup.pickBackupFolder(startInICloud: iCloud)
            label = FolderBackup.folderLabel()
            placement = FolderBackup.placement()
            switch outcome {
            case .cancelled:
                // LOCAL PATCH (Kern 1.1.12): the sheet closing without a folder is not only iCloud Drive being off.
                if !offPhone { note = String(localized: "iOS gave Kern no folder. If iCloud Drive was not in the list, it is off on this iPhone. If you tapped Open and nothing happened, iOS is refusing the folder, which happens with apps installed through AltStore, SideStore or Feather: try Use another folder, or tap Not now (Later from Settings) and export a backup from Settings › Backup and dashboard later.") }
            case .onlyOnPhone:
                onICloudOff()
            case .iCloud, .elsewhere:
                break
            }
        }
    }
}

private struct KernICloudOffScreen: View {
    let step: Int?
    let onDone: () -> Void
    let onBack: () -> Void

    var body: some View {
        KernSetupPage(step: step, eyebrow: step == nil ? String(localized: "Backups") : nil,
                      title: String(localized: "Turn on iCloud Drive"),
                      subtitle: String(localized: "That folder is inside Kern, so it goes when Kern goes. Kern needs a place off this phone; iCloud Drive is the simplest.")) {
            StatementCard {
                KernSetupRow(symbol: "1.circle", title: String(localized: "Open Settings"), detail: String(localized: "Tap your name at the top"))
                StatementRule()
                KernSetupRow(symbol: "2.circle", title: String(localized: "iCloud › Drive"), detail: String(localized: "Turn on Sync this iPhone"))
                StatementRule()
                KernSetupRow(symbol: "3.circle", title: String(localized: "Come back here"), detail: String(localized: "Then tap Try again"))
            }
            Text("Not now: backups stay on this iPhone only. Kern reminds you once a week.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
        } actions: {
            Button(String(localized: "Try again"), action: onBack).buttonStyle(KernButtonStyle())
            KernSetupLink(String(localized: "Not now")) {
                FolderBackup.useNoopFolder()
                FolderBackup.autoEnabled = true
                onDone()
            }
        }
    }
}

private struct KernLockChoiceScreen: View {
    let step: Int?
    let onCode: () -> Void
    let onPassword: () -> Void
    @State private var usePassword = false

    var body: some View {
        KernSetupPage(step: step, eyebrow: step == nil ? String(localized: "Backups") : nil,
                      title: String(localized: "Lock your backups"),
                      subtitle: String(localized: "Anyone who gets a backup file sees nothing without the key.")) {
            StatementCard {
                choice(false, String(localized: "This iPhone keeps the key"),
                       String(localized: "Saved in your iCloud Keychain. A new iPhone on your Apple ID restores without typing. You also get a recovery code."))
                StatementRule()
                choice(true, String(localized: "A password I choose"),
                       String(localized: "Typed to restore. Forget it and the backups cannot be opened."))
            }
        } actions: {
            Button(String(localized: "Continue")) { usePassword ? onPassword() : onCode() }.buttonStyle(KernButtonStyle())
        }
    }

    private func choice(_ password: Bool, _ title: String, _ detail: String) -> some View {
        Button { usePassword = password } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: usePassword == password ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 20)).foregroundStyle(usePassword == password ? Statement.accent : Statement.dim)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.kern(.body, .semibold)).foregroundStyle(Statement.text)
                    Text(detail).font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 12).contentShape(Rectangle())
        }
        .buttonStyle(.kernPlain)
    }
}

private struct KernRecoveryCodeScreen: View {
    let step: Int?
    let onDone: () -> Void
    let onPassword: () -> Void
    @State private var code: String?
    @State private var failed = false
    @State private var copied = false

    var body: some View {
        KernSetupPage(step: step, eyebrow: step == nil ? String(localized: "Backups") : nil,
                      title: String(localized: "Your recovery code"),
                      subtitle: String(localized: "Only needed if this iPhone and your iCloud Keychain are both lost. Keep it somewhere that is not this phone.")) {
            if let code {
                KernRecoveryCodeCard(code: code, copied: $copied)
                Text("Kern cannot show it again. You can make a new one in Settings › Backup, which locks future backups with it.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
            } else if failed {
                Text("The iCloud Keychain did not take the key (\(Int(KernBackupKeys.lastStoreStatus))). Try again, or use a password instead.")
                    .font(.kern(.body)).foregroundStyle(Statement.heart).fixedSize(horizontal: false, vertical: true)
            }
        } actions: {
            if code != nil {
                Button(String(localized: "I saved it"), action: onDone).buttonStyle(KernButtonStyle())
            } else {
                Button(String(localized: "Try again")) { make() }.buttonStyle(KernButtonStyle())
                KernSetupLink(String(localized: "Use a password instead"), action: onPassword)
            }
        }
        .onAppear { if code == nil { make() } }
    }

    private func make() {
        code = KernBackupKeys.setUpRecoveryCode()
        #if DEBUG
        // The unsigned simulator build has no keychain; `-kernDebugCode YES` shows a made-up code for screenshots.
        if code == nil, UserDefaults.standard.bool(forKey: "kernDebugCode") { code = KernBackupLock.newRecoveryCode() }
        #endif
        failed = code == nil
    }
}

/// The code in large type, with Copy. Copying puts it on this phone's pasteboard only, for two minutes.
struct KernRecoveryCodeCard: View {
    let code: String
    @Binding var copied: Bool

    /// Three groups a line, so a line never ends on a dash.
    private var twoLines: String {
        let groups = code.split(separator: "-").map(String.init)
        guard groups.count == 6 else { return code }
        return groups[0..<3].joined(separator: "-") + "\n" + groups[3...].joined(separator: "-")
    }

    var body: some View {
        StatementCard {
            Text(twoLines)
                .font(.system(size: 24, weight: .semibold, design: .monospaced))
                .foregroundStyle(Statement.text)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
                .textSelection(.enabled)
                .accessibilityLabel(code.map { String($0) }.joined(separator: " "))
            StatementRule()
            Button {
                UIPasteboard.general.setItems([[UTType.plainText.identifier: code]],
                                              options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
                copied = true
            } label: {
                HStack {
                    Text(copied ? String(localized: "Copied for two minutes") : String(localized: "Copy"))
                        .font(.kern(.body)).foregroundStyle(Statement.text)
                    Spacer()
                    Image(systemName: copied ? "checkmark" : "doc.on.doc").foregroundStyle(Statement.dim)
                }
                .frame(minHeight: 50).contentShape(Rectangle())
            }
            .buttonStyle(.kernPlain)
        }
    }
}

private struct KernPasswordScreen: View {
    let step: Int?
    let onDone: () -> Void
    let onInstead: () -> Void
    @State private var first = ""
    @State private var second = ""
    @State private var busy = false
    @State private var failed = false

    private var ready: Bool { first.count >= 10 && first == second }

    var body: some View {
        KernSetupPage(step: step, eyebrow: step == nil ? String(localized: "Backups") : nil,
                      title: String(localized: "Choose a password"),
                      subtitle: String(localized: "At least 10 characters. Kern never stores it; it locks each backup with it.")) {
            VStack(spacing: 10) {
                field(String(localized: "Password"), $first)
                field(String(localized: "Again"), $second)
            }
            if !second.isEmpty && first != second {
                Text("The two do not match.").font(.kern(.footnote)).foregroundStyle(Statement.heart)
            }
            if failed {
                Text("The keychain did not take the key. Try again.").font(.kern(.footnote)).foregroundStyle(Statement.heart)
            }
            Text("If you forget it, no one can open your backups, Kern included.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
        } actions: {
            Button {
                save()
            } label: {
                HStack(spacing: 8) {
                    if busy { ProgressView() }
                    Text(String(localized: "Continue"))
                }
            }
            .buttonStyle(KernButtonStyle()).disabled(!ready || busy)
            KernSetupLink(String(localized: "Let this iPhone keep the key instead"), action: onInstead)
        }
    }

    private func field(_ title: String, _ text: Binding<String>) -> some View {
        SecureField(title, text: text)
            .textContentType(.newPassword)
            .autocorrectionDisabled()
            .padding(.horizontal, 14).frame(minHeight: 50)
            .background(Statement.raised, in: RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous))
    }

    private func save() {
        busy = true
        failed = false
        let password = first
        Task {
            let ok = await Task.detached(priority: .userInitiated) { KernBackupKeys.setUpPassword(password) }.value
            busy = false
            if ok { first = ""; second = ""; onDone() } else { failed = true }
        }
    }
}

// MARK: - The one-time prompt on Home for a phone set up before this

enum KernBackupOffer {
    private static let shownKey = "kern.backup.offerShown"

    /// Once, on a phone that was set up before: when backups stay on the phone or are not locked.
    static var due: Bool {
        guard UserDefaults.standard.bool(forKey: "noop.onboarded"),
              !KernExample.active,   // LOCAL PATCH (Kern 1.1.8): no backups of the example
              !UserDefaults.standard.bool(forKey: shownKey) else { return false }
        return FolderBackup.placement() != .elsewhere || !KernBackupKeys.isLocked
    }

    static func markShown() { UserDefaults.standard.set(true, forKey: shownKey) }
}

struct KernBackupOfferSheet: View {
    let onClose: () -> Void
    // LOCAL PATCH (Kern 1.1.5): read, not watched. It publishes with every heartbeat and nothing here shows that (KernWatch).
    private var model: AppModel { KernWatched.model }
    @State private var settingUp = false
    /// nil: not started; then the first locked backup runs (`backingUp`) and `backedUp` says how it went.
    @State private var backingUp = false
    @State private var backedUp: Bool?

    private var onPhone: Bool { FolderBackup.placement() != .elsewhere }

    var body: some View {
        Group {
            if backingUp || backedUp != nil {
                // Shown the moment "I saved it" is tapped: the whole database is zipped and locked, which takes a while.
                KernSetupPage(eyebrow: String(localized: "Backups"),
                              title: backedUp == nil ? String(localized: "Making a locked backup") : String(localized: "Done")) {
                    StatementCard {
                        KernSetupRow(symbol: "externaldrive.badge.checkmark", title: String(localized: "First locked backup"),
                                     detail: backedUp == nil ? String(localized: "This takes a minute. You can close this; it keeps going.")
                                         : (backedUp == true ? KernBackupPlaces.summary()
                                                             : String(localized: "Could not be made. Try Back up now in Settings › Backup.")),
                                     done: backedUp == true, working: backedUp == nil,
                                     tint: backedUp == false ? Statement.heart : Statement.accent)
                    }
                } actions: {
                    Button(String(localized: "Close"), action: onClose).buttonStyle(KernButtonStyle())
                }
            } else if settingUp {
                KernBackupSetup(startAtLock: !onPhone, onCancel: onClose) {
                    backingUp = true
                    let repo = model.repo
                    // Not tied to this sheet: closing it does not stop the backup.
                    Task { @MainActor in
                        let ok = await FolderBackup.backupNow(checkpoint: { @Sendable in await repo.checkpointForBackup() })
                        backedUp = ok
                        backingUp = false
                    }
                }
            } else {
                KernSetupPage(eyebrow: String(localized: "Backups"),
                              title: onPhone ? String(localized: "Your backups are only on this iPhone")
                                             : String(localized: "Your backups are not locked"),
                              subtitle: onPhone
                                ? String(localized: "Kern can keep them in iCloud Drive too, and lock them so a copy on its own shows nothing.")
                                : String(localized: "Kern can lock them so a copy on its own shows nothing.")) {
                    EmptyView()
                } actions: {
                    Button(String(localized: "Set it up")) { settingUp = true }.buttonStyle(KernButtonStyle())
                    KernSetupLink(String(localized: "Later"), action: onClose)
                }
            }
        }
        .onAppear { KernBackupOffer.markShown() }
    }
}
