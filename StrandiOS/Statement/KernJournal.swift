import SwiftUI
import StrandDesign
import StrandAnalytics

// LOCAL PATCH 214 (not upstream): the journal in Kern's look, its one home. The "Log journal" shortcut, the
// journal widget and the + sheet opened the original "What works" page, whose top card was the journal. This
// page logs the same answers, the same way: `noop-journal` rows through the repository, the wake-day convention,
// the catalog (`JournalCatalogStore`) with its groups, numbers, own questions, renames and hidden starters. A
// night's tags on the Sleep page are journal answers too, so they show here on their day. What the answers do
// (the effect ranking, experiments, mood and caffeine, the correlations) is the analysis page one row down: the
// original page without its journal card, in Kern's ground.

struct KernJournalView: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var router: NavRouter
    // LOCAL PATCH (Kern 1.1.5): read, not watched. It publishes with every heartbeat and nothing here shows that (KernWatch).
    private var model: AppModel { KernWatched.model }
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var catalog = JournalCatalogStore()

    /// Days back from today; -1 is tomorrow (logging ahead), as the original card.
    @State private var dayOffset = 0
    @State private var anchor = Repository.localDayKey(Date())
    @State private var answers: [String: Bool] = [:]
    @State private var numbers: [String: Double] = [:]
    @State private var imported: [String] = []
    @State private var grouped: [JournalGroup: [JournalCatalogItem]] = [:]
    @State private var editing = false
    @State private var draft = ""
    @State private var draftIsNumber = 0
    @State private var draftGroup: JournalGroup = .other
    @State private var renaming: JournalCatalogItem?
    @State private var renameText = ""
    @State private var editingNumber: JournalCatalogItem?
    @State private var numberText = ""
    @AppStorage("journal.collapsedGroups") private var collapsedRaw = JournalGroup.displayOrder
        .dropFirst().map(\.rawValue).joined(separator: ",")

    private static let offsets: [Int] = Array((-1...6).reversed())

    private var dayKey: String {
        Repository.localDayKey(Calendar.current.date(byAdding: .day, value: -dayOffset, to: Date()) ?? Date())
    }

    private var collapsed: Set<String> { Set(collapsedRaw.split(separator: ",").map(String.init)) }

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Journal", subtitle: subtitle) {
                Button(editing ? "Done" : "Edit") { withAnimation(.snappy) { editing.toggle() } }
                    .font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.accent)
                    .buttonStyle(.kernPlain)
                    .frame(minHeight: 44)
            }
            if !editing { dayChips }
            KernSettingsNote(text: editing
                ? "Rename, regroup or remove a question. A renamed question keeps its history, so a strap app import still lines up. Your own questions are deleted; the built-in ones are hidden and can be brought back here."
                : dayOffset == -1
                ? "Logging ahead: what you do today shows in tomorrow's Charge. These answers belong to tomorrow morning."
                : "Answers are about the night and day leading into this morning, as a strap app export counts them.")
            ForEach(JournalGroup.displayOrder, id: \.self) { group in
                groupSection(group, items: grouped[group] ?? [])
            }
            addCard
            StatementSectionLabel(text: "What your answers do")
            KernMoreList {
                KernPageLink("journal-analysis") {
                    KernInsightsView()   // LOCAL PATCH 216: Kern's page
                } label: {
                    KernMoreRow(icon: "chart.bar.xaxis", color: Statement.accent, title: "What works",
                                detail: "Each answer against Charge, HRV, Rest and resting HR; experiments, mood, caffeine")
                }
                KernPageLink("noticed") { KernNoticedView() } label: {
                    KernMoreRow(icon: "exclamationmark.bubble.fill", color: Statement.energy, title: "Noticed",
                                detail: "Patterns from your night tags")
                }
            }
            .buttonStyle(.kernPlain)
        }
        .kernPage("Journal")
        .task(id: "\(dayOffset)|\(anchor)") { await loadDay() }
        .task {
            let questions = await repo.importedJournalEntries().map(\.question)
            imported = Array(Set(questions)).sorted()
            refreshGrouped()
        }
        .onAppear {
            anchor = Repository.localDayKey(Date())
            refreshGrouped()
            // A day the journal widget asked for (as the original page took it).
            if let day = router.pendingJournalDayOffset {
                dayOffset = day
                router.pendingJournalDayOffset = nil
            }
        }
        .onChange(of: scenePhase) { _, phase in if phase == .active { anchor = Repository.localDayKey(Date()) } }
        .onChange(of: editing) { _, _ in refreshGrouped() }
        .onChange(of: catalog.items) { _, _ in refreshGrouped() }
        .alert("Rename question", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $renameText)
            Button("Cancel", role: .cancel) { renaming = nil }
            Button("Save") {
                if let item = renaming { catalog.rename(item.canonical, to: renameText) }
                renaming = nil
            }
        } message: {
            Text("The history stays under the original question, so strap app imports still line up.")
        }
        .alert(editingNumber?.display ?? "", isPresented: Binding(get: { editingNumber != nil }, set: { if !$0 { editingNumber = nil } })) {
            TextField("Value", text: $numberText).keyboardType(.decimalPad)
            Button("Cancel", role: .cancel) { editingNumber = nil }
            Button("Save") {
                if let item = editingNumber, let value = Double(numberText.replacingOccurrences(of: ",", with: ".")) {
                    commitNumber(item.canonical, value)
                }
                editingNumber = nil
            }
        }
    }

    private var subtitle: String {
        switch dayOffset {
        case -1: return "Tomorrow"
        case 0: return "Today"
        case 1: return "Yesterday"
        default:
            let date = Calendar.current.date(byAdding: .day, value: -dayOffset, to: Date()) ?? Date()
            return date.formatted(.dateTime.weekday(.wide).day().month(.wide))
        }
    }

    private func refreshGrouped() {
        grouped = JournalLogCard.itemsByGroup(catalog.resolvedItems(imported: imported, includeHidden: editing))
    }

    private func loadDay() async {
        let key = dayKey
        let a = await repo.nativeJournalAnswers(day: key)
        let n = await repo.nativeJournalNumeric(day: key)
        guard key == dayKey else { return }
        answers = a
        numbers = n
    }

    // MARK: Days

    private var dayChips: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(Self.offsets, id: \.self) { offset in
                        Button { withAnimation(.snappy) { dayOffset = offset } } label: {
                            chip(label(offset), on: dayOffset == offset)
                        }
                        .buttonStyle(.kernPlain)
                        .accessibilityAddTraits(dayOffset == offset ? .isSelected : [])
                        .id(offset)
                    }
                }
                .padding(.horizontal, 4)
            }
            .scrollIndicators(.hidden)
            .onAppear { DispatchQueue.main.async { proxy.scrollTo(-1, anchor: .trailing) } }
        }
    }

    private func label(_ offset: Int) -> String {
        switch offset {
        case -1: return "Tomorrow"
        case 0: return "Today"
        case 1: return "Yesterday"
        default:
            let date = Calendar.current.date(byAdding: .day, value: -offset, to: Date()) ?? Date()
            return date.formatted(.dateTime.weekday(.abbreviated).day())
        }
    }

    private func chip(_ title: String, on: Bool, tint: Color = Statement.accent) -> some View {
        Text(title)
            .font(.kern(.footnote, on ? .semibold : .medium))
            .foregroundStyle(on ? tint : Statement.dim)
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(on ? tint.opacity(0.22) : Color.white.opacity(0.06), in: Capsule())
            .contentShape(Capsule())
    }

    // MARK: Questions

    @ViewBuilder private func groupSection(_ group: JournalGroup, items: [JournalCatalogItem]) -> some View {
        if !items.isEmpty || editing {
            let closed = collapsed.contains(group.rawValue) && !editing
            let answered = items.filter { answers[$0.canonical] != nil || numbers[$0.canonical] != nil }.count
            Button { toggle(group) } label: {
                HStack(alignment: .firstTextBaseline) {
                    StatementSectionLabel(text: group.title)
                    Spacer()
                    Text(answered > 0 ? "\(answered) of \(items.count)" : "\(items.count)")
                        .font(.kern(.caption)).monospacedDigit().foregroundStyle(Statement.dim)
                    Image(systemName: closed ? "chevron.down" : "chevron.up").font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Statement.dim).padding(.trailing, 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.kernPlain)
            .disabled(editing)
            .accessibilityLabel("\(group.title), \(closed ? "collapsed" : "expanded")")
            if !closed {
                StatementCard {
                    if items.isEmpty {
                        Text("Nothing here yet").font(.kern(.subheadline)).foregroundStyle(Statement.dim).frame(minHeight: 44)
                    }
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { StatementRule() }
                        row(item)
                    }
                }
            }
        }
    }

    private func toggle(_ group: JournalGroup) {
        var set = collapsed
        if set.contains(group.rawValue) { set.remove(group.rawValue) } else { set.insert(group.rawValue) }
        collapsedRaw = set.sorted().joined(separator: ",")
    }

    private func row(_ item: JournalCatalogItem) -> some View {
        HStack(spacing: 10) {
            Text(verbatim: item.display)
                .font(.kern(.subheadline))
                .foregroundStyle(item.hidden ? Statement.dim : Statement.text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if editing {
                editControls(item)
            } else if item.kind.isNumeric {
                numberControls(item)
            } else {
                answerChip("Yes", item.canonical, true)
                answerChip("No", item.canonical, false)
            }
        }
        .frame(minHeight: 48)
    }

    private func answerChip(_ title: String, _ question: String, _ value: Bool) -> some View {
        let on = answers[question] == value
        return Button {
            let day = dayKey
            answers[question] = on ? nil : value
            StrandHaptic.selection.play()
            Task {
                if on { await repo.clearJournalAnswer(day: day, question: question) }
                else { await repo.saveJournalAnswer(day: day, question: question, answeredYes: value) }
            }
            tagChanged(question, day: day)
        } label: {
            chip(title, on: on, tint: value ? Statement.accent : Statement.body)
        }
        .buttonStyle(.kernPlain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func numberControls(_ item: JournalCatalogItem) -> some View {
        let current = numbers[item.canonical]
        return HStack(spacing: 6) {
            stepButton("minus", item, current)
            Button {
                numberText = current.map(Self.format) ?? ""
                editingNumber = item
            } label: {
                HStack(spacing: 3) {
                    Text(current.map(Self.format) ?? "–").font(.kern(.subheadline, .semibold)).monospacedDigit()
                    if let unit = item.kind.unitLabel, !unit.isEmpty {
                        Text(verbatim: unit).font(.kern(.caption)).foregroundStyle(Statement.dim)
                    }
                }
                .frame(minWidth: 44, minHeight: 32)
            }
            .buttonStyle(.kernPlain)
            .accessibilityLabel("\(item.display), \(current.map(Self.format) ?? "not logged")")
            stepButton("plus", item, current)
            if current != nil {
                Button {
                    let day = dayKey
                    numbers[item.canonical] = nil
                    answers[item.canonical] = nil
                    Task { await repo.clearJournalAnswer(day: day, question: item.canonical) }
                    tagChanged(item.canonical, day: day)
                } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 15)).foregroundStyle(Statement.dim)
                        .frame(width: 28, height: 32)
                }
                .buttonStyle(.kernPlain)
                .accessibilityLabel("Clear \(item.display)")
            }
        }
    }

    private func stepButton(_ symbol: String, _ item: JournalCatalogItem, _ current: Double?) -> some View {
        Button {
            let base = current ?? 0
            commitNumber(item.canonical, max(0, symbol == "plus" ? base + 1 : base - 1))
        } label: {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(Statement.text)
                .frame(width: 32, height: 32)
                .background(Color.white.opacity(0.08), in: Circle())
        }
        .buttonStyle(.kernPlain)
        .accessibilityLabel(symbol == "plus" ? "More" : "Less")
    }

    private func commitNumber(_ question: String, _ value: Double) {
        let day = dayKey
        numbers[question] = value
        answers[question] = true   // a number is stored with answeredYes, as the original card does (#322)
        Task { await repo.saveJournalNumeric(day: day, question: question, value: value) }
        tagChanged(question, day: day)
    }

    /// An answer to a night tag's question that keeps the day out of Charge's baselines (alcohol, feeling
    /// ill) changes that set and scores the days after it again, as the tag on the Sleep page does.
    private func tagChanged(_ question: String, day: String) {
        guard KernNightTag.from(question: question)?.leavesBaseline == true else { return }
        Task {
            try? await Task.sleep(nanoseconds: 300_000_000)   // after the write above
            await KernRoughNight.refreshExclusions(repo: repo, rescoreFrom: day, appModel: model)
        }
    }

    private static func format(_ v: Double) -> String {
        v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v)
    }

    // MARK: Editing the questions

    @ViewBuilder private func editControls(_ item: JournalCatalogItem) -> some View {
        if item.hidden {
            Button("Bring back") { catalog.restore(item.canonical) }
                .font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.accent).buttonStyle(.kernPlain)
        } else {
            Menu {
                Button("Rename", systemImage: "pencil") {
                    renameText = item.displayName ?? item.canonical
                    renaming = item
                }
                Menu("Group") {
                    ForEach(JournalGroup.displayOrder, id: \.self) { g in
                        Button(g.title) { catalog.setGroup(item.canonical, to: g) }
                    }
                }
                if item.kind.isNumeric {
                    Button("Answer with yes or no") { catalog.setKind(item.canonical, to: .bool) }
                } else {
                    Button("Answer with a number") { catalog.setKind(item.canonical, to: .numeric(unitLabel: nil)) }
                }
                if !item.aliases.isEmpty {
                    Menu("Separate") {
                        ForEach(item.aliases, id: \.self) { alias in
                            Button { catalog.unmerge(alias) } label: { Text(verbatim: alias) }
                        }
                    }
                }
                Divider()
                Button(item.custom ? "Delete" : "Hide", systemImage: item.custom ? "trash" : "eye.slash", role: .destructive) {
                    catalog.remove(item.canonical)
                }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold)).foregroundStyle(Statement.dim)
                    .frame(width: 36, height: 36)
                    .background(Color.white.opacity(0.07), in: Circle())
            }
            .accessibilityLabel("Change \(item.display)")
        }
    }

    // MARK: A question of your own

    private var addCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            StatementSectionLabel(text: "A question of your own")
            StatementCard {
                TextField("Took a nap, cold shower, …", text: $draft)
                    .font(.kern(.body))
                    .frame(minHeight: 44)
                StatementRule()
                HStack {
                    KernSegment(labels: ["Yes or no", "Number"], selection: $draftIsNumber)
                    Spacer(minLength: 8)
                    Menu {
                        ForEach(JournalGroup.displayOrder, id: \.self) { g in
                            Button(g.title) { draftGroup = g }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(draftGroup.title).font(.kern(.subheadline))
                            Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold))
                        }
                        .foregroundStyle(Statement.dim)
                        .frame(minHeight: 44)
                    }
                }
                .padding(.vertical, 6)
                StatementRule()
                Button {
                    let text = draft.trimmingCharacters(in: .whitespaces)
                    guard !text.isEmpty else { return }
                    catalog.addCustom(text, kind: draftIsNumber == 1 ? .numeric(unitLabel: nil) : .bool, group: draftGroup)
                    collapsedRaw = collapsed.subtracting([draftGroup.rawValue]).sorted().joined(separator: ",")
                    draft = ""
                } label: {
                    HStack {
                        Image(systemName: "plus.circle.fill").font(.system(size: 18))
                        Text("Add question").font(.kern(.subheadline, .semibold))
                        Spacer()
                    }
                    .foregroundStyle(draft.trimmingCharacters(in: .whitespaces).isEmpty ? Statement.dim : Statement.accent)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.kernPlain)
                .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }
}
