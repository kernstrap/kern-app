import SwiftUI

// LOCAL PATCH 211 (not upstream): the original app's forms and lists, opened from Kern, in Kern's look. The
// original training editors, analyses and settings pages are system `Form`s and `List`s with the system's
// grouped grey; a Kern page opening one looked like another app. `.kernForm()` gives them Kern's ground,
// accent and dark scheme (no font: a font set on the whole form also blows section notes up to row size) without rewriting them; a page rebuilt in Kern's own parts does not need it.
extension View {
    func kernForm() -> some View {
        modifier(KernFormLook())
    }
}

private struct KernFormLook: ViewModifier {
    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .background(KernGround(strength: 0.6).ignoresSafeArea())
            .tint(Statement.accent)
            .toolbarBackground(.hidden, for: .navigationBar)
            .environment(\.colorScheme, .dark)
    }
}
