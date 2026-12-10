import SwiftUI
import StrandDesign

// LOCAL PATCH 212 (not upstream): the original training editors, sheets and lists that Kern's Workouts page
// opens, in Kern's look on iOS (`kernForm`, StrandiOS/Statement/KernForm.swift). Applied at each screen's own
// root rather than where it is presented, because a screen pushed from inside an editor is not a descendant
// of the presenter and kept the system's grouped grey. macOS compiles these files too and keeps its look.
extension View {
    @ViewBuilder func kernTrainingForm() -> some View {
        #if os(iOS)
        // Inline: the system's large title is the one heading on these screens not in Kern's type.
        kernForm().navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }
}

/// LOCAL PATCH 214: the colour the training editors pick things out with. `kernForm` tints the system's
/// controls in Kern's accent, but the editors named the original blue themselves (`StrandPalette.accent`,
/// `forgeAccent`): the selected weekday chips, "Being followed", the start buttons, the focused set. On iOS
/// they take Kern's accent; macOS keeps the original.
enum KernTrainingTint {
    static var accent: Color {
        #if os(iOS)
        Statement.accent
        #else
        StrandPalette.accent
        #endif
    }

    /// Text and icons on an `accent` fill.
    static var onAccent: Color {
        #if os(iOS)
        Statement.ground
        #else
        StrandPalette.forgeOnAccent
        #endif
    }
}
