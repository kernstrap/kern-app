import SwiftUI
import Charts
import StrandDesign

// LOCAL PATCH 218 (not upstream): the AI Coach chat's own parts in Kern's pieces. Replaces, where the chat opens
// them on iOS: `CoachChartBubble` and `CoachChartDetail` (Strand/AI/CoachChart.swift), `CoachCardBubble`
// (Strand/AI/CoachCardArtifact.swift), `CoachHistoryView` (a system List with swipe actions and `.searchable`),
// `CoachFirstUseSheet` and `CoachInfoView` (Strand/Screens/CoachInfoView.swift). Same models, same engine calls,
// same confirmations; the history's swipe actions are its context menu here (it already carried every one of
// them: rename, pin, share as text, archive, delete), and its search is a Kern field over the list.

// MARK: - Chart bubble

/// The colour a coach chart draws in: the metric's own topic colour.
private func kernCoachChartTint(_ kind: CoachChartArtifact.Kind) -> Color {
    switch kind {
    case .charge: return Statement.good
    case .effort: return Statement.energy
    case .hrv, .rhr: return Statement.heart
    case .sleep: return Statement.sleep
    case .other: return Statement.accent
    }
}

/// The line the chart bubble and its enlarged view both draw, on Kern's ground and in Geist.
private struct KernCoachChartPlot: View {
    let artifact: CoachChartArtifact
    let height: CGFloat

    var body: some View {
        let tint = kernCoachChartTint(artifact.kind)
        let format = artifact.valueFormat
        Chart {
            ForEach(Array(artifact.values.enumerated()), id: \.offset) { _, point in
                AreaMark(x: .value("Day", point.date), yStart: .value("Floor", artifact.valueRange.lowerBound),
                         yEnd: .value("Value", point.value))
                    .foregroundStyle(LinearGradient(colors: [tint.opacity(0.28), tint.opacity(0)],
                                                    startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.monotone)
                LineMark(x: .value("Day", point.date), y: .value("Value", point.value))
                    .foregroundStyle(tint)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.monotone)
            }
            if let last = artifact.values.last {
                PointMark(x: .value("Day", last.date), y: .value("Value", last.value))
                    .foregroundStyle(tint).symbolSize(36)
            }
        }
        .chartYScale(domain: artifact.valueRange)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine().foregroundStyle(Statement.rule)
                AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                    .font(.kern(.caption2)).foregroundStyle(Statement.dim)
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine().foregroundStyle(Statement.rule)
                AxisValueLabel {
                    if let v = value.as(Double.self) {
                        Text(format(v)).font(.kern(.caption2)).foregroundStyle(Statement.dim)
                    }
                }
            }
        }
        .frame(height: height)
        .accessibilityLabel(artifact.title)
    }
}

/// `CoachChartBubble` in Kern's parts: a pane with the chart, a tap enlarges it.
struct KernCoachChartBubble: View {
    let artifact: CoachChartArtifact
    @State private var showDetail = false
    @Namespace private var zoom

    var body: some View {
        HStack {
            Button { showDetail = true } label: {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Text(artifact.title).font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.text)
                        Spacer(minLength: 4)
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                    }
                    KernCoachChartPlot(artifact: artifact, height: 200)
                }
                .padding(.horizontal, 16).padding(.vertical, 14)
                .kernPane(cornerRadius: KernRadius.card)
                .frame(maxWidth: 560, alignment: .leading)
            }
            .buttonStyle(.kernPlain)
            .zoomSource(id: "coach.chart.\(artifact.title)", namespace: zoom)
            Spacer(minLength: 48)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Coach chart: \(artifact.title). Tap to enlarge.")
        .sheet(isPresented: $showDetail) {
            KernCoachChartDetail(artifact: artifact)
                .zoomDestination(id: "coach.chart.\(artifact.title)", namespace: zoom)
        }
    }
}

/// `CoachChartDetail` in Kern's parts: the chart tall enough to read closely.
struct KernCoachChartDetail: View {
    let artifact: CoachChartArtifact
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            StatementScreen {
                StatementHeader(title: artifact.title, subtitle: String(localized: "\(artifact.values.count) days"))
                StatementCard {
                    KernCoachChartPlot(artifact: artifact, height: 320).padding(.vertical, 4)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.foregroundStyle(Statement.accent)
                }
            }
        }
        .environment(\.colorScheme, .dark)
    }
}

// MARK: - Card bubble

/// `CoachCardBubble` in Kern's parts: a Kern pane with a thin rim in the card's topic colour.
struct KernCoachCardBubble: View {
    let artifact: CoachCardArtifact

    private var tint: Color {
        switch artifact.tintName {
        case "charge": return Statement.good
        case "effort": return Statement.energy
        case "rest":   return Statement.sleep
        default:       return Statement.accent
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            KernEyebrow(text: artifact.title, color: tint)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(artifact.value).font(.kern(size: 30, .medium)).monospacedDigit().foregroundStyle(Statement.text)
                if let caption = artifact.caption {
                    Text(caption).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !artifact.rows.isEmpty {
                StatementRule()
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(artifact.rows, id: \.label) { row in
                        KernRow(label: row.label, value: row.value)
                    }
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .kernPane(cornerRadius: KernRadius.card)
        .overlay {
            RoundedRectangle(cornerRadius: KernRadius.card, style: .continuous).strokeBorder(tint.opacity(0.4), lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        var parts = ["\(artifact.title): \(artifact.value)"]
        if let caption = artifact.caption { parts.append(caption) }
        parts.append(contentsOf: artifact.rows.map { "\($0.label) \($0.value)" })
        return parts.joined(separator: ", ")
    }
}

// MARK: - Conversations

/// `CoachHistoryView` as a Kern list: every saved chat, pinned first, then the live ones, then the archived.
/// A tap switches to it; a long press renames, pins, shares as text, archives or deletes it.
struct KernCoachHistoryView: View {
    @EnvironmentObject var coach: AICoachEngine
    @Environment(\.dismiss) private var dismiss

    var onPick: () -> Void = {}

    @State private var renamingID: UUID?
    @State private var renameText: String = ""
    @State private var search: String = ""

    init(onPick: @escaping () -> Void = {}) {
        self.onPick = onPick
    }

    private var matching: [CoachConversation] { coach.conversations.filter { $0.matches(search: search) } }
    private var pinnedConversations: [CoachConversation] { matching.filter { $0.pinned && !$0.archived } }
    private var activeConversations: [CoachConversation] { matching.filter { !$0.archived && !$0.pinned } }
    private var archivedConversations: [CoachConversation] { matching.filter { $0.archived } }
    private var searchFoundNothing: Bool {
        !search.trimmingCharacters(in: .whitespaces).isEmpty && matching.isEmpty
    }

    var body: some View {
        NavigationStack {
            StatementScreen {
                StatementHeader(title: String(localized: "Conversations"), subtitle: "") {
                    Button {
                        coach.newConversation()
                        onPick()
                    } label: {
                        Image(systemName: "square.and.pencil").font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(Statement.accent)
                            .frame(width: 40, height: 40).background(Statement.raised, in: Circle())
                    }
                    .buttonStyle(.kernPlain)
                    .accessibilityLabel("New chat")
                }
                if coach.conversations.isEmpty {
                    StatementCard {
                        VStack(spacing: 8) {
                            Image(systemName: "bubble.left.and.bubble.right").font(.system(size: 28))
                                .foregroundStyle(Statement.faint)
                            Text("No conversations yet").font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 24)
                    }
                } else {
                    searchField
                    if searchFoundNothing {
                        Text("No conversation contains \"\(search)\".")
                            .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 4)
                    }
                    if !pinnedConversations.isEmpty {
                        StatementSectionLabel(text: String(localized: "Pinned"))
                        group(pinnedConversations)
                    }
                    if !activeConversations.isEmpty {
                        if !pinnedConversations.isEmpty {
                            StatementSectionLabel(text: String(localized: "Conversations"))
                        }
                        group(activeConversations)
                    }
                    if !archivedConversations.isEmpty {
                        StatementSectionLabel(text: String(localized: "Archived"))
                        group(archivedConversations)
                    }
                    Text("Hold a conversation to rename, pin, share, archive or delete it.")
                        .font(.kern(.caption)).foregroundStyle(Statement.faint).padding(.horizontal, 4)
                }
            }
            .navigationTitle("Conversations")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { Text(verbatim: "") }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.foregroundStyle(Statement.accent)
                }
            }
            .alert("Rename conversation", isPresented: renameBinding) {
                TextField("Title", text: $renameText)
                Button("Cancel", role: .cancel) { renamingID = nil }
                Button("Save") {
                    if let id = renamingID { coach.renameConversation(id, to: renameText) }
                    renamingID = nil
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .tint(Statement.accent)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Statement.dim)
            TextField("Search conversations", text: $search)
                .font(.kern(.body)).foregroundStyle(Statement.text)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            if !search.isEmpty {
                Button { search = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Statement.faint)
                }
                .buttonStyle(.kernPlain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 14).frame(minHeight: 44)
        .background(Statement.raised, in: RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous))
    }

    private func group(_ conversations: [CoachConversation]) -> some View {
        StatementCard {
            ForEach(Array(conversations.enumerated()), id: \.element.id) { index, convo in
                if index > 0 { StatementRule() }
                conversationRow(convo)
            }
        }
    }

    private func conversationRow(_ convo: CoachConversation) -> some View {
        Button { coach.switchTo(convo.id); onPick() } label: { row(convo) }
            .buttonStyle(.kernPlain)
            .contextMenu {
                Button { beginRename(convo) } label: { Label("Rename", systemImage: "pencil") }
                Button { coach.setPinned(convo.id, !convo.pinned) } label: {
                    convo.pinned
                        ? Label("Unpin", systemImage: "pin.slash")
                        : Label("Pin to top", systemImage: "pin")
                }
                ShareLink(item: convo.markdownExport(coachName: CoachIdentityStore.shared.identity.name)) {
                    Label("Share as text", systemImage: "square.and.arrow.up")
                }
                if convo.archived {
                    Button { coach.setArchived(convo.id, false) } label: {
                        Label("Unarchive", systemImage: "tray.and.arrow.up")
                    }
                } else {
                    Button { coach.setArchived(convo.id, true) } label: {
                        Label("Archive", systemImage: "archivebox")
                    }
                }
                Button(role: .destructive) { coach.deleteConversation(convo.id) } label: {
                    Label("Delete", systemImage: "trash")
                }
            }
    }

    private func row(_ convo: CoachConversation) -> some View {
        HStack(spacing: 10) {
            if convo.pinned && !convo.archived {
                Image(systemName: "pin.fill").font(.system(size: 11)).foregroundStyle(Statement.dim)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(CoachView.shownTitle(convo.title))
                    .font(.kern(.subheadline, .medium)).foregroundStyle(Statement.text).lineLimit(1)
                Text(preview(convo)).font(.kern(.caption)).foregroundStyle(Statement.dim).lineLimit(1)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                if convo.id == coach.activeConversationID {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Statement.accent)
                        .accessibilityLabel("Current conversation")
                }
                Text(convo.updatedAt.formatted(.relative(presentation: .named)))
                    .font(.kern(.caption)).foregroundStyle(Statement.faint)
            }
        }
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    private func preview(_ convo: CoachConversation) -> String {
        if let last = convo.messages.last(where: { !$0.text.isEmpty }) {
            return last.text.replacingOccurrences(of: "\n", with: " ")
        }
        return String(localized: "No messages yet")
    }

    private func beginRename(_ convo: CoachConversation) {
        renameText = convo.title
        renamingID = convo.id
    }

    private var renameBinding: Binding<Bool> {
        Binding(get: { renamingID != nil }, set: { if !$0 { renamingID = nil } })
    }
}

// MARK: - First use

/// One point of the first-use note or the info page: an icon, a title, its text.
private struct KernCoachInfoPoint: View {
    let icon: String
    let title: LocalizedStringKey
    let text: Text

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(Statement.accent)
                .frame(width: 32, height: 32).background(Statement.accent.opacity(0.16), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.text)
                text.font(.kern(.footnote)).foregroundStyle(Statement.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }
}

/// `CoachFirstUseSheet` in Kern's parts: the honest heads-up before the first chat. Must be acknowledged.
struct KernCoachFirstUseSheet: View {
    @EnvironmentObject var coach: AICoachEngine
    let onAcknowledge: () -> Void
    @State private var showInfo = false
    @AppStorage(ForgeDesignPrefs.previewKey) private var forgePreview = ForgeDesignPrefs.defaultPreview
    private var forgeDesign: Bool { forgePreview || ForgeDesignPrefs.launchOverride }

    init(onAcknowledge: @escaping () -> Void) {
        self.onAcknowledge = onAcknowledge
    }

    var body: some View {
        NavigationStack {
            StatementScreen {
                StatementHeader(title: String(localized: "Before you talk to your coach"),
                                subtitle: String(localized: "A quick, honest heads-up, not fine print."))
                StatementCard {
                    KernCoachInfoPoint(icon: "cpu", title: "It's only as good as its model",
                                       text: Text("The coach's judgement is the model's judgement. A small or cheap model gives shallow, generic answers; a capable one reasons well over your numbers."))
                    StatementRule()
                    KernCoachInfoPoint(icon: "hand.thumbsup", title: "It's support, not the last word",
                                       text: Text("Treat its answers as a helpful second opinion. Don't follow them blindly: keep using your own judgement."))
                    StatementRule()
                    KernCoachInfoPoint(icon: "cross.case", title: "It's not a doctor, therapist or trainer",
                                       text: Text("For anything medical, or anything that really matters, talk to a qualified professional. The coach can be wrong and can miss context you didn't share."))
                    StatementRule()
                    KernCoachInfoPoint(icon: "arrow.up.forward.app",
                                       title: coach.dataConsent ? "It works with your data" : "It needs your data, off by default",
                                       text: dataText)
                }
                Button { showInfo = true } label: {
                    Label("How it works, and exactly what's shared", systemImage: "info.circle")
                        .font(.kern(.footnote, .semibold)).foregroundStyle(Statement.accent)
                }
                .buttonStyle(.kernPlain)
                .kernReach()
                .padding(.horizontal, 4)
                Button(action: onAcknowledge) { Label("Got it", systemImage: "checkmark") }
                    .buttonStyle(KernButtonStyle())
                    .padding(.top, 4)
            }
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showInfo) { KernCoachInfoView().environmentObject(coach) }
        }
        .environment(\.colorScheme, .dark)
        .tint(Statement.accent)
        .interactiveDismissDisabled(true)   // must be acknowledged, not swiped away
    }

    private var dataText: Text {
        if coach.dataConsent {
            return forgeDesign
                ? Text("To answer well, it sends a short summary of your relevant metrics to the provider you chose, using your own key. That happens when you ask, and for its short notes after a workout and in the evening: at most three a day, never between 22:00 and 07:00, and each kind can be turned off. Nothing is sent otherwise.")
                : Text("To answer well, it sends a short summary of your relevant metrics to the provider you chose: using your own key, and only when you ask. Nothing is sent otherwise.")
        }
        return Text("Data sharing is OFF right now, so answers stay generic. Turn on \"Let the coach use my data\" in Settings → Privacy & data to have it answer from your real metrics: using your own key, and only when you ask.")
    }
}

// MARK: - How Coach works

/// `CoachInfoView` in Kern's parts: how the coach works, what is sent, the provider and model, its limits.
struct KernCoachInfoView: View {
    @EnvironmentObject var coach: AICoachEngine
    @Environment(\.dismiss) private var dismiss
    @AppStorage(ForgeDesignPrefs.previewKey) private var forgePreview = ForgeDesignPrefs.defaultPreview
    private var forgeDesign: Bool { forgePreview || ForgeDesignPrefs.launchOverride }

    init() {}

    private var providerName: String { coach.provider.displayName }

    var body: some View {
        NavigationStack {
            StatementScreen {
                StatementHeader(title: String(localized: "How Coach works"), subtitle: "")
                section("How it works", icon: "sparkles") {
                    para("Kern first interprets your question locally. Its local data planner checks which categories you allowed and prepares only the relevant compact context: for example recovery, workouts, a journal pattern or a long-term aggregate. The provider never gets direct access to your database.")
                    para("On iPhone, Nomic can also find related text in your approved memories, your own chat messages and journal notes. This semantic search runs entirely on the iPhone. It does not embed raw sensor streams or numerical health histories, and it falls back to keyword search if the local model is not ready.")
                    para("The model then writes the answer in plain language. When a specific number is needed, it can use a permitted tool; Kern checks that tool locally before returning a result.")
                }
                section("What stays here, what's sent", icon: "lock.shield") {
                    para("Everything is computed on \(Platform.deviceNounPhrase). The coach is the ONE feature in Kern that talks to the internet.")
                    para("When you ask a question with data sharing on, it sends a short text summary or a permitted tool result to your chosen provider, never raw sensor streams or unrestricted database access. With data sharing off, it sends only your question. Nothing leaves until you ask or opt into a Coach automation.")
                    if forgeDesign {
                        para("In the new design the coach also writes short notes on its own: one after a workout and an evening recap. Each sends the same kind of short summary, at most three coach notes a day, never between 22:00 and 07:00, and only with data sharing on. They use the cheaper model for card reads, or your provider's own cheaper model. Each kind can be turned off from the note itself.")
                    }
                    para("Deep historical questions use on-device aggregates, not years of daily rows. Sensitive journal information is excluded unless you separately allow it in Data access for an explicitly sensitive question.")
                }
                section("Provider & model", icon: "server.rack") {
                    para("You bring your own API key. The provider (right now \(providerName)) is who actually receives your data, so it's the real privacy choice: pick one you trust, and check how they handle it.")
                    para("Nomic is not the coaching model. It only retrieves relevant local text and is loaded on demand, then released after inactivity, a memory warning or a privacy change. The selected provider model still reasons over the compact context and writes the reply.")
                    para("The coaching model runs the conversation. Background models for chat summaries or card reads are optional and off unless you set them up (Settings → Connection & model). Kern never sends more personal data than a request needs.")
                }
                section("Why the model matters", icon: "cpu") {
                    para("The coach is only as sharp as the model behind it. A stronger model reasons better over your data and gives advice worth acting on; a weak or very cheap one tends to be shallow or generic. That's why the default coaching model is a capable one, not a mini one. A bad first answer is a bad first impression for no reason you chose.")
                }
                section("Its limits", icon: "exclamationmark.triangle") {
                    para("It's a support tool, not a medical or clinical authority. It can be wrong, it can miss context you didn't tell it, and it never replaces professional advice. Use it to think, not to obey.")
                }
                section("Turn it off any time", icon: "power") {
                    para("More → AI Coach lets you disable the whole feature. Its buttons, Today entries and check-ins disappear, while your on-device chats and health data remain saved unless you remove them yourself.")
                }
            }
            .navigationTitle("How Coach works")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { Text(verbatim: "") }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.foregroundStyle(Statement.accent)
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .tint(Statement.accent)
    }

    private func section<Content: View>(_ title: LocalizedStringKey, icon: String,
                                        @ViewBuilder _ content: () -> Content) -> some View {
        let inner = content()
        return StatementCard {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(Statement.accent)
                    .frame(width: 30, height: 30).background(Statement.accent.opacity(0.16), in: Circle())
                    .accessibilityHidden(true)
                Text(title).font(.kern(.headline)).foregroundStyle(Statement.text)
                    .accessibilityAddTraits(.isHeader)
            }
            .padding(.bottom, 6)
            VStack(alignment: .leading, spacing: 8) { inner }
        }
    }

    private func para(_ text: LocalizedStringKey) -> some View {
        Text(text).font(.kern(.subheadline)).foregroundStyle(Statement.dim)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - No draft waiting

/// The chat's "No draft waiting" sheet (a draft opened after it was already decided), in Kern's parts.
struct KernCoachNoDraftSheet: View {
    let detail: String
    let onDone: () -> Void

    init(detail: String, onDone: @escaping () -> Void) {
        self.detail = detail
        self.onDone = onDone
    }

    var body: some View {
        NavigationStack {
            StatementScreen {
                StatementHeader(title: String(localized: "No draft waiting"), subtitle: "")
                StatementCard {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "checkmark.circle").font(.system(size: 22)).foregroundStyle(Statement.accent)
                            .accessibilityHidden(true)
                        Text(detail).font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: onDone).foregroundStyle(Statement.accent)
                }
            }
        }
        .environment(\.colorScheme, .dark)
    }
}
