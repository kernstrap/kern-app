import SwiftUI
import StrandDesign

// LOCAL PATCH 216 (not upstream): the add-device wizard in Kern's look. Replaces `AddDeviceWizard` where a Kern
// page opens it (Devices). The wizard's state machine (type, prep, pick, confirm; the Oura gate, reset,
// pick, confirm, adopting, failed), its scanners and its `registerDevice` calls are upstream's own view:
// re-creating them here would mean copying a pairing flow that must stay exactly as written. So the
// wizard is drawn through file-private aliases in AddDeviceWizard.swift that point its palette, type,
// cards, pill and buttons at the stand-ins below (the KernCoachStyle trick of patch 116), and this
// wrapper gives it Kern's ground, accent and dark scheme. Nothing it calls changes.
// LOCAL PATCH 218: the head (Back, step count, step bars, Close, title) and the signal bars are Kern parts too
// (`kernHeader` in AddDeviceWizard.swift, `KernSignalBars` below).

/// `AddDeviceWizard`, with the same parameters, in Kern's look.
struct KernAddDeviceWizard: View {
    private let live: LiveState
    private let onClose: () -> Void
    private let startAt: (type: AddDeviceWizard.DeviceType, step: AddDeviceWizard.Step)?

    init(live: LiveState, onClose: @escaping () -> Void,
         startAt: (type: AddDeviceWizard.DeviceType, step: AddDeviceWizard.Step)? = nil) {
        self.live = live
        self.onClose = onClose
        self.startAt = startAt
    }

    var body: some View {
        AddDeviceWizard(live: live, onClose: onClose, startAt: startAt)
            .foregroundStyle(Statement.text)
            .tint(Statement.accent)
            .environment(\.colorScheme, .dark)
            .presentationBackground(Statement.ground)
    }
}

/// The colours the wizard asks StrandPalette for, as Kern's tokens.
enum KernAddDevicePalette {
    static var accent: Color { Statement.accent }
    static var forgeAccent: Color { Statement.accent }
    static var hairline: Color { Statement.rule }
    static var surfaceBase: Color { Statement.ground }
    static var surfaceInset: Color { Statement.raised }
    static var textPrimary: Color { Statement.text }
    static var textSecondary: Color { Statement.dim }
    static var textTertiary: Color { Statement.faint }
    static var statusCritical: Color { Statement.heart }
    static var statusWarning: Color { KernSoft.amber }
    static var statusWarningForeground: Color { KernSoft.amber }
    /// The device types' icon colours: WHOOP in Charge's green, a heart-rate strap in Heart's, gym
    /// equipment in Effort's, the experimental bands in the vitals blue.
    static var chargeColor: Color { Statement.good }
    static var metricRose: Color { Statement.heart }
    static var effortColor: Color { Statement.energy }
    static var metricCyan: Color { Statement.vitals }
}

/// The type the wizard asks StrandFont for, in Kern's face.
enum KernAddDeviceFont {
    static var title1: Font { .kern(size: 28, .medium) }
    static var title2: Font { .kern(.title2, .semibold) }
    static var headline: Font { .kern(.headline) }
    static var body: Font { .kern(.body) }
    static var subhead: Font { .kern(.subheadline) }
    static var footnote: Font { .kern(.footnote) }
    static var caption: Font { .kern(.caption) }
}

/// LOCAL PATCH 218: the wizard's signal strength in Kern's parts: four rounded bars rising left to right, lit
/// in the accent up to the level, the rest the rule colour. The buckets are `SignalBars.level(for:)`'s, so a
/// row and its VoiceOver label ("signal N of 4") still agree.
struct KernSignalBars: View {
    let rssi: Int

    var body: some View {
        let level = SignalBars.level(for: rssi)
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(0..<4, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(i < level ? Statement.accent : Statement.rule)
                    .frame(width: 4, height: 6 + CGFloat(i) * 4)
            }
        }
        .frame(width: 28, height: 22, alignment: .bottom)
        .accessibilityHidden(true)
    }
}

/// LOCAL PATCH 218: `StrapChoiceCard` (Strand/Screens/StrapChoiceCard.swift) in Kern's parts, for the Devices
/// section of Connection. Same observation of `ble.strapChoice`, same texts, the same two callbacks (pick a
/// strap, put the card away); each strap is a row with its signal bars instead of a bordered system button.
struct KernStrapChoiceCard: View {
    @ObservedObject var ble: BLEManager
    let onPick: ((uuid: String, name: String, rssi: Int)) -> Void
    let onDismiss: () -> Void

    var body: some View {
        if !ble.strapChoice.isEmpty {
            StatementCard {
                VStack(alignment: .leading, spacing: 4) {
                    Text("More than one strap nearby").font(.kern(.body, .semibold)).foregroundStyle(Statement.text)
                    Text("Kern has not been told which strap is yours, and the first one it connects to keeps the entry. Pick yours: the strongest signal is listed first.")
                        .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 10)
                ForEach(ble.strapChoice, id: \.uuid) { strap in
                    StatementRule()
                    Button { onPick(strap) } label: {
                        HStack(spacing: 12) {
                            KernSignalBars(rssi: strap.rssi)
                            Text(strap.name.isEmpty ? String(localized: "Unnamed strap") : strap.name)
                                .font(.kern(.body)).foregroundStyle(Statement.text)
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right").font(.kern(.footnote, .semibold)).foregroundStyle(Statement.dim)
                        }
                        .frame(minHeight: 48).contentShape(Rectangle())
                    }
                    .buttonStyle(.kernPlain)
                    .accessibilityLabel("\(strap.name.isEmpty ? String(localized: "Unnamed strap") : strap.name), signal \(SignalBars.level(for: strap.rssi)) of 4")
                }
                StatementRule()
                Button("Not now", action: onDismiss)
                    .buttonStyle(.kernPlain)
                    .font(.kern(.subheadline, .semibold))
                    .foregroundStyle(Statement.accent)
                    .frame(minHeight: 44)
            }
        }
    }
}
