import SwiftUI
import StrandDesign

// LOCAL PATCH 254: Health, the one page for everything that is not Sleep or Strain. Charge, Heart, Stress,
// Vitals, ECG, Body, Health age and Daily rhythm were seven pages (and Stress one card on a page of its own)
// reached from four to seven places each; they are parts of this page now, in that order, and every way to one
// of them opens this page scrolled to it (`KernPartAnchor`, patch 259).

/// A part of the Health page a link can open it at.
enum KernHealthPart: String, CaseIterable {
    case top, charge, heart, stress, vitals, ecg, body
}

/// Opens Health at a part, set by the tab shell; nil where there is no shell (previews, debug pages).
private struct KernOpenHealthKey: EnvironmentKey {
    nonisolated(unsafe) static let defaultValue: ((KernHealthPart) -> Void)? = nil
}

/// True inside the Health page, so a page drawn as one of its parts leaves out its links to the other parts.
private struct KernInHealthKey: EnvironmentKey {
    static let defaultValue = false
}

/// LOCAL PATCH 256: true inside the Strain page, so Energy and Goals drawn as its parts leave out what the page
/// already shows (the workouts, the week, the Goals row) and Goals keeps its ⋯ without its title.
private struct KernInStrainKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var kernInStrain: Bool {
        get { self[KernInStrainKey.self] }
        set { self[KernInStrainKey.self] = newValue }
    }

    var kernOpenHealth: ((KernHealthPart) -> Void)? {
        get { self[KernOpenHealthKey.self] }
        set { self[KernOpenHealthKey.self] = newValue }
    }

    var kernInHealth: Bool {
        get { self[KernInHealthKey.self] }
        set { self[KernInHealthKey.self] = newValue }
    }
}

/// The parts of the Health page, top to bottom. Each part is the page it used to be, drawn without its own
/// scroll view (`statementEmbedded`), so nothing about a part changed except where it lives.
struct KernHealthSections: View {
    let day: StatementDay
    /// LOCAL PATCH 261: the one part the section bar shows; nil draws every part under its title.
    @Environment(\.kernShownPart) private var only

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            part(.charge, "Charge") {
                HealthChargeCards(day: day)
            }
            part(.heart, "Heart") {
                StatementHeartView()
            }
            part(.stress, "Stress") {
                KernStressCard(now: day.now, isToday: day.isToday)
            }
            part(.vitals, "Vitals") {
                StatementVitalsView()
            }
            part(.ecg, "ECG") {
                KernEcgCard()
                KernRhythmCard()   // LOCAL PATCH 263: out of Settings › Notifications
            }
            part(.body, "Body") {
                KernBodyView()
            }
        }
        .environment(\.statementEmbedded, true)
        .environment(\.kernInHealth, true)
    }

    @ViewBuilder private func part<Content: View>(_ which: KernHealthPart, _ title: String,
                                                  @ViewBuilder _ content: () -> Content) -> some View {
        if only == nil || only == which.rawValue {
            VStack(alignment: .leading, spacing: 14) {
                // The same section title as Home's (`KernNightSummary.sectionTitle`). LOCAL PATCH 261: shown one
                // at a time, the bar's lit button names the part.
                if only == nil {
                    Text(title).font(.kern(size: 19, .semibold)).tracking(-0.3).accessibilityAddTraits(.isHeader)
                        .padding(.horizontal, 4).padding(.top, 8)
                }
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .kernPart(which.rawValue)   // LOCAL PATCH 259: a mark the section bar jumps to
        }
    }
}

/// LOCAL PATCH 263: the rhythm picture, beat-to-beat timing, beside the ECG it is so often taken for. Its switch
/// sat in Settings › Notifications under "Experimental".
struct KernRhythmCard: View {
    @AppStorage(RhythmConsent.enabledKey) private var rhythm = false

    var body: some View {
        StatementCard {
            KernSettingsToggle(title: "Rhythm picture", detail: "Your beat-to-beat timing. Not an ECG, not a diagnosis. Experimental",
                               isOn: $rhythm)
            if rhythm {
                StatementRule()
                KernSettingsLink(MoreDestination.rhythm, "Rhythm", detail: "Open the picture")
            }
        }
    }
}

/// LOCAL PATCH 261: Health's title line holds what can be logged here: a weigh-in, a lab book entry (blood tests,
/// blood pressure, your own measurements).
struct KernHealthLogButton: View {
    @EnvironmentObject private var repo: Repository

    var body: some View {
        Menu {
            Button {
                KernPagePresenter.shared.sheet = KernShownSheet(view: AnyView(
                    KernWeighInSheet(draft: KernWeighInDraft(seedKg: nil)) { await repo.refresh() }))
            } label: { Label("Log weight", systemImage: "scalemass") }
            Button {
                KernPagePresenter.shared.page = KernShownSheet(view: AnyView(KernLabBookView()))
            } label: { Label("Lab book entry", systemImage: "books.vertical") }
        } label: {
            Label("Log", systemImage: "plus")
                .font(.kern(.footnote, .semibold)).padding(.horizontal, 14).frame(height: 34)
                .background(Color.white.opacity(0.08), in: Capsule())
                .foregroundStyle(Statement.text)
        }
        .accessibilityLabel("Log a weigh-in or a lab book entry")
    }
}
