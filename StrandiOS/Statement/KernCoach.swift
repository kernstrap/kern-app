import SwiftUI
@preconcurrency import MarkdownUI

// LOCAL PATCH 216 (not upstream): the AI Coach (opt-in) as Kern opens it.
//
// The chat is upstream's `CoachView` (Strand/Screens/CoachView.swift) drawn in Kern's parts: that file now takes
// the coach's Kern aliases (KernCoachStyle.swift: colours, Geist, cards, buttons), its header and composer are
// Kern panes, its chips and time stamps Kern capsules, its replies use `Theme.kernCoach` below, the ground is
// `KernGround`, and every sheet it opens (settings, history, plan, goals, drafts) sits on Kern's ground. The
// streaming, the send/stop/voice actions, the evidence chains, memory receipts, cards and charts are the
// original's own code, unchanged. `KernCoachView` is the one name Kern's routes open it by.
struct KernCoachView: View {
    var body: some View {
        CoachView()
            .kernForm()
    }
}

extension Theme {
    /// LOCAL PATCH 216: upstream's reply theme (`Theme.strand`) with Kern's typeface, text colour and accent.
    static let kernCoach = Theme.strand
        .text {
            ForegroundColor(Statement.text)
            FontFamily(.custom(KernNight.face(.regular)))
            FontSize(16)
        }
        .link {
            ForegroundColor(Statement.accent)
        }
        .code {
            FontFamilyVariant(.monospaced)
            FontSize(.em(0.88))
            ForegroundColor(Statement.accent)
            BackgroundColor(Statement.raised)
        }
}
