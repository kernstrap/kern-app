import SwiftUI

// LOCAL PATCH (Kern 1.1.8): the example data's pill and its leave sheet. The pill sits above every tab while
// `KernExample.active`; "Set up Kern" asks once, then empties the example and the first screen of setup comes back.

/// The pill while the example is on, nothing otherwise.
struct KernExampleInset: View {
    @AppStorage("kern.example.active") private var on = false
    var body: some View { if on { KernExamplePill() } }
}

struct KernExamplePill: View {
    @State private var asking = false

    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(Statement.energy).frame(width: 8, height: 8).accessibilityHidden(true)
            Text("Example data").font(.kern(.subheadline, .medium)).foregroundStyle(Statement.text)
            Spacer(minLength: 8)
            Button { asking = true } label: {
                Text("Set up Kern").font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.ground)
                    .padding(.horizontal, 14).frame(minHeight: 32)
                    .background(Statement.accent, in: Capsule())
            }
            .buttonStyle(.kernPlain)
        }
        .padding(.leading, 16).padding(.trailing, 6)
        .frame(minHeight: 44)
        .background(Statement.surface.opacity(0.96), in: Capsule())
        .padding(.horizontal, 16).padding(.vertical, 6)
        .sheet(isPresented: $asking) {
            KernExampleLeaveSheet(onClose: { asking = false })
                .presentationDetents([.height(300)])
                .presentationBackground(Statement.surface)
        }
    }
}

private struct KernExampleLeaveSheet: View {
    let onClose: () -> Void
    @State private var leaving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Leave the example?").font(.kern(.title2, .bold)).foregroundStyle(Statement.text)
            Text("The example data is removed. Then you set up Kern with your own strap, or restore a backup.")
                .font(.kern(.body)).foregroundStyle(Statement.dim)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 16)
            Button(leaving ? String(localized: "Removing the example…") : String(localized: "Set up Kern")) {
                leaving = true
                Task {
                    await KernExample.leave(model: KernWatched.model)
                    onClose()
                }
            }
            .buttonStyle(KernButtonStyle())
            .disabled(leaving)
            KernSetupLink(String(localized: "Keep looking"), action: onClose)
                .disabled(leaving)
        }
        .padding(.horizontal, 20).padding(.top, 28).padding(.bottom, 12)
    }
}
