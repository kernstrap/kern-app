import SwiftUI
import StrandDesign

// LOCAL PATCH 178 (not upstream): the live console. What the strap says on its console channel, joined
// into whole lines, as it arrives; "Everything" adds the app's own log lines, dimmed. Only listens: the
// page sends nothing to the strap. Settings › Connection diagnostics › Console.

struct KernConsoleView: View {
    @ObservedObject private var console = StrapConsole.shared
    // LOCAL PATCH (Kern 1.1.5): redraws when what it shows changes, not with every heartbeat (KernWatch).
    @StateObject private var liveWatch = KernWatched.live { [$0.connected] }
    private var live: LiveState { liveWatch.object }
    @AppStorage("local.console.everything") private var everything = false

    @State private var frozen: [StrapConsole.Entry]?
    @State private var atBottom = true

    private static let bottomID = "console.bottom"

    private var shown: [StrapConsole.Entry] {
        let all = frozen ?? console.entries
        return everything ? all : all.filter(\.fromStrap)
    }

    var body: some View {
        VStack(spacing: 0) {
            StatementHeader(title: "Console", subtitle: "")   // LOCAL PATCH 184
                .padding(.horizontal, 16).frame(maxWidth: .infinity, alignment: .leading)
            Picker("Show", selection: $everything) {
                Text("Strap only").tag(false)
                Text("Everything").tag(true)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16).padding(.vertical, 8)

            ZStack(alignment: .bottomTrailing) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 3) {
                            if shown.isEmpty && (frozen != nil || console.pending.isEmpty) { emptyNote }
                            ForEach(shown) { row($0) }
                            if frozen == nil, !console.pending.isEmpty { pendingRow }
                            Color.clear.frame(height: 1).id(Self.bottomID)
                                .onAppear { atBottom = true }
                                .onDisappear { atBottom = false }
                        }
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .textSelection(.enabled)
                    }
                    .background(Statement.ground)
                    .onAppear { proxy.scrollTo(Self.bottomID, anchor: .bottom) }
                    .onChange(of: console.revision) { _, _ in
                        if frozen == nil, atBottom { proxy.scrollTo(Self.bottomID, anchor: .bottom) }
                    }
                    .onChange(of: everything) { _, _ in proxy.scrollTo(Self.bottomID, anchor: .bottom) }
                    .overlay(alignment: .bottomTrailing) {
                        if !atBottom {
                            Button {
                                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(Self.bottomID, anchor: .bottom) }
                            } label: {
                                Image(systemName: "arrow.down").font(.kern(.subheadline, .semibold))
                                    .foregroundStyle(Statement.text).frame(width: 40, height: 40)
                                    .background(Statement.raised, in: Circle())
                            }
                            .buttonStyle(.kernPlain).padding(16)
                            .accessibilityLabel("Jump to latest")
                        }
                    }
                }
            }

            footer
        }
        .background(Statement.ground.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .kernPage("Console")   // LOCAL PATCH 184: one page title, in the page
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    frozen = frozen == nil ? console.entries : nil
                } label: {
                    Image(systemName: frozen == nil ? "pause.fill" : "play.fill")
                }
                .accessibilityLabel(frozen == nil ? "Pause" : "Resume")
                Button("Clear") { frozen = nil; console.clear() }
            }
        }
        .onAppear { console.startWatching() }
        .onDisappear { console.stopWatching() }
    }

    // MARK: Rows

    private func row(_ e: StrapConsole.Entry) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(Self.time.string(from: e.at)).foregroundStyle(Statement.dim)
            lineText(e)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(.footnote, design: .monospaced))
    }

    private func lineText(_ e: StrapConsole.Entry) -> Text {
        guard e.fromStrap else { return Text("· " + e.text).foregroundColor(Statement.dim) }
        let (head, body) = Self.splitHeader(e.text)
        var t = Text("")
        if e.cut { t = t + Text("… ").foregroundColor(Statement.dim) }
        if !head.isEmpty { t = t + Text(head).foregroundColor(Statement.dim) }
        return t + Text(body).foregroundColor(Statement.text)
    }

    private var pendingRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("  …   ").foregroundStyle(Statement.dim)
            Text(console.pending + " ▌").foregroundStyle(Statement.text.opacity(0.6))
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(.footnote, design: .monospaced))
    }

    private var emptyNote: some View {
        Text("Nothing from the strap yet. It mostly talks while it syncs, every few minutes while it is connected. Lines appear here as they arrive.")
            .font(.kern(.footnote)).foregroundStyle(Statement.dim)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 8)
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Circle().fill(live.connected ? Statement.good : Statement.dim).frame(width: 7, height: 7)
            Text(live.connected ? "Connected" : "Not connected")
            Text("·")
            Text("\(console.strapLineCount) strap lines this session")
            if frozen != nil { Text("·"); Text("Paused") }
            Spacer()
        }
        .font(.kern(.caption)).foregroundStyle(Statement.dim)
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(Statement.surface)
    }

    // MARK: Helpers

    private static let time: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; return f
    }()

    /// The strap opens each line with numbers before its tag ("19, 146552119: BLE: ..."); they are shown
    /// dimmed so the words stand out. Only leading digits, commas and spaces up to the first ": " count.
    static func splitHeader(_ s: String) -> (String, String) {
        guard let r = s.range(of: ": ") else { return ("", s) }
        let head = s[s.startIndex..<r.upperBound]
        let numbers = head.dropLast(2)
        guard !numbers.isEmpty, numbers.allSatisfy({ $0.isNumber || $0 == "," || $0 == " " }) else { return ("", s) }
        return (String(head), String(s[r.upperBound...]))
    }
}
