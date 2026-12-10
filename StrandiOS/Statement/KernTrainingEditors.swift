import SwiftUI
import StrandDesign
import StrandTraining

// LOCAL PATCH 215 (not upstream): the training editors as Kern pages. Until patch 214 the Workouts page opened
// the original app's editors (`RoutineEditorView`, `RoutineExerciseEditor`, `TrainingRoutinePreviewView`) with
// only a Kern background. These are Kern's own, built from Kern's parts, and make the same changes through the
// same model calls: the routine goes back through `onSave` exactly as the original editor hands it over. The
// originals stay in Strand/Screens for the Mac app; nothing on the iPhone opens them any more.
//
// This file: the parts every editor shares, the routine editor (one list as the day page of patch 206: tap an
// exercise for its sheet, drag to reorder, swipe to remove or pair), the per-set table one level under the
// exercise sheet, and a routine's preview.

// MARK: - Shared parts

/// An editor's page inside its sheet: Kern's ground, a scroll of cards under the page's heading, the bar keeping
/// only its Cancel and Save.
struct KernEditorPage<Content: View>: View {
    let title: String
    var subtitle: String = ""
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                StatementHeader(title: title, subtitle: subtitle)
                content()
            }
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 48)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollDismissesKeyboard(.interactively)
        .kernEditorLook(title)
    }
}

extension View {
    /// Kern's ground, type colour, accent and dark scheme for an editor page, its title left to the page.
    func kernEditorLook(_ title: String) -> some View {
        background(KernGround(strength: 0.7).ignoresSafeArea())
            .foregroundStyle(Statement.text)
            .tint(Statement.accent)
            .kernPage(title)
            .toolbarBackground(.hidden, for: .navigationBar)
            .environment(\.colorScheme, .dark)
    }

    /// A row of a list-based editor page that draws itself: no separator, no background, the page's gutters.
    func kernListRow(top: CGFloat = 0) -> some View {
        padding(.top, top)
            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }
}

/// A figure with − and + beside it, on one line of a card.
struct KernStepRow: View {
    let label: String
    var detail: String? = nil
    let value: String
    var canLess = true
    var canMore = true
    let less: () -> Void
    let more: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(.kern(.subheadline))
                if let detail {
                    Text(detail).font(.kern(.caption)).foregroundStyle(Statement.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            KernStepButton(symbol: "minus", label: "Less \(label)", enabled: canLess, action: less)
            Text(value).font(.kern(.subheadline, .semibold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(minWidth: 58)
            KernStepButton(symbol: "plus", label: "More \(label)", enabled: canMore, action: more)
        }
        .padding(.vertical, 7)
        .accessibilityElement(children: .contain)
    }
}

/// A small round − or +.
struct KernStepButton: View {
    let symbol: String
    let label: String
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(enabled ? Statement.text : Statement.faint)
                .frame(width: 34, height: 32)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: KernRadius.small, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.kernPlain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}

/// A choice among a few named values as a row: the name, the value chosen, a menu of the others on a tap.
struct KernPickRow<Value: Hashable>: View {
    let label: String
    var detail: String? = nil
    let options: [(Value, String)]
    @Binding var selection: Value

    var body: some View {
        Menu {
            ForEach(options, id: \.0) { option in
                Button {
                    selection = option.0
                } label: {
                    if option.0 == selection { Label(option.1, systemImage: "checkmark") } else { Text(option.1) }
                }
            }
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(label).font(.kern(.subheadline)).foregroundStyle(Statement.text)
                    if let detail {
                        Text(detail).font(.kern(.caption)).foregroundStyle(Statement.dim)
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                Text(options.first { $0.0 == selection }?.1 ?? "").font(.kern(.subheadline, .semibold))
                    .foregroundStyle(Statement.accent).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Statement.dim)
            }
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.kernPlain)
    }
}

/// A text field on a card's line, its name above it in grey.
struct KernTextRow: View {
    let label: String
    let prompt: String
    @Binding var text: String
    var multiline = false
    var large = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.kern(.caption)).foregroundStyle(Statement.dim)
            Group {
                if multiline {
                    TextField(prompt, text: $text, axis: .vertical).lineLimit(1...6)
                } else {
                    TextField(prompt, text: $text)
                }
            }
            .font(large ? .kern(size: 20, .semibold) : .kern(.body))
        }
        .padding(.vertical, 8)
    }
}

/// A number typed into a small box, nil while it is empty.
struct KernNumberBox: View {
    @Binding var value: Double?
    var placeholder = "–"
    var decimals = true
    var width: CGFloat = 58

    var body: some View {
        TextField(placeholder, value: $value, format: .number.precision(.fractionLength(0...2)))
            .keyboardType(decimals ? .decimalPad : .numberPad)
            .multilineTextAlignment(.center)
            .font(.kern(.subheadline, .semibold)).monospacedDigit()
            .frame(width: width, height: 34)
            .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: KernRadius.small, style: .continuous))
    }
}

extension KernNumberBox {
    /// An optional whole number in the box.
    init(int: Binding<Int?>, placeholder: String = "–", width: CGFloat = 46) {
        _value = Binding(get: { int.wrappedValue.map(Double.init) },
                         set: { int.wrappedValue = $0.map { Int($0.rounded()) } })
        self.placeholder = placeholder
        decimals = false
        self.width = width
    }

    /// A weight stored in kilograms, typed in the wearer's unit.
    init(kilograms: Binding<Double?>, unit: TrainingWeightUnit, width: CGFloat = 58) {
        _value = Binding(get: { kilograms.wrappedValue.map { TrainingPreferences.displayWeight($0, unit: unit) } },
                         set: { kilograms.wrappedValue = $0.map { TrainingPreferences.kilograms(fromDisplay: $0, unit: unit) } })
        self.width = width
    }
}

/// The seven days as chips, Monday first, any number on.
struct KernWeekdayPicker: View {
    @Binding var selection: Set<TrainingWeekday>

    var body: some View {
        HStack(spacing: 5) {
            ForEach(TrainingWeekday.allCases, id: \.rawValue) { day in
                let on = selection.contains(day)
                Button {
                    if on { selection.remove(day) } else { selection.insert(day) }
                } label: {
                    Text(KernTrainingDays.short(day))
                        .font(.kern(.footnote, on ? .semibold : .medium))
                        .foregroundStyle(on ? Statement.energy : Statement.dim)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background(on ? Statement.energy.opacity(0.22) : Color.white.opacity(0.06), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.kernPlain)
                .accessibilityLabel(KernTrainingDays.name(day))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
    }
}

/// The seven days as small cells, the days that train filled: a plan's shape at a glance.
struct KernWeekCells: View {
    let days: Set<TrainingWeekday>
    var tint: Color = Statement.energy

    var body: some View {
        HStack(spacing: 4) {
            ForEach(TrainingWeekday.allCases, id: \.rawValue) { day in
                let on = days.contains(day)
                Text(KernTrainingDays.letter(day))
                    .font(.kern(.caption2, .semibold))
                    .foregroundStyle(on ? Statement.ground : Statement.dim)
                    .frame(maxWidth: .infinity, minHeight: 22)
                    .background(on ? tint : Color.white.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(days.isEmpty ? "No training days"
                            : TrainingWeekday.allCases.filter(days.contains).map(KernTrainingDays.name).formatted(.list(type: .and)))
    }
}

/// Weekday names for the training pages. `TrainingWeekday` counts Monday as 1; the calendar starts on Sunday.
enum KernTrainingDays {
    static func name(_ day: TrainingWeekday) -> String {
        Calendar.current.standaloneWeekdaySymbols[day.rawValue % 7]
    }

    static func short(_ day: TrainingWeekday) -> String {
        String(Calendar.current.shortStandaloneWeekdaySymbols[day.rawValue % 7].prefix(2))
    }

    static func letter(_ day: TrainingWeekday) -> String {
        Calendar.current.veryShortStandaloneWeekdaySymbols[day.rawValue % 7]
    }

    /// "Mon, Thu" for a set of days, in the week's order.
    static func list(_ days: Set<TrainingWeekday>) -> String {
        TrainingWeekday.allCases.filter(days.contains)
            .map { Calendar.current.shortStandaloneWeekdaySymbols[$0.rawValue % 7] }
            .joined(separator: ", ")
    }

    static func policy(_ policy: ProgressionPolicy) -> String {
        switch policy {
        case .off: return "Off"
        case .linear: return "Linear"
        case .doubleProgression: return "Double progression"
        case .greyskullLP: return "Greyskull LP"
        case .time: return "Time progression"
        }
    }

    static let policies: [ProgressionPolicy] = [.off, .linear, .doubleProgression, .greyskullLP, .time]
}

/// The muscles a routine works, the most worked first, each as a thin bar: what the original editor drew as a
/// figure, in Kern's own marks.
struct KernMuscleBars: View {
    let values: [String: Double]
    var limit = 6

    var body: some View {
        let top = values.filter { $0.value > 0 }
            .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .prefix(limit)
        let peak = top.first?.value ?? 1
        if top.isEmpty {
            Text("Which muscles it works shows once its exercises are mapped.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            VStack(spacing: 8) {
                ForEach(Array(top), id: \.key) { item in
                    HStack(spacing: 10) {
                        Text(TrainingDisplayNames.muscle(item.key)).font(.kern(.footnote))
                            .frame(width: 112, alignment: .leading).lineLimit(1)
                        KernBar(fraction: item.value / max(peak, 0.0001), color: Statement.energy)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(TrainingDisplayNames.muscle(item.key))
                }
            }
            .padding(.top, 4)
        }
    }
}

// MARK: - The routine editor

/// A routine as one page: its name and notes, the days it is on, its exercises as one list (tap one for its
/// sheet, drag to reorder, swipe to remove or to pair it with the next), the muscles it works and how it
/// progresses. Replaces `RoutineEditorView` and takes the same arguments and gives the same answer.
struct KernRoutineEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var routine: TrainingRoutine
    let isNew: Bool
    @State var weekdays: Set<TrainingWeekday>
    let exercises: [TrainingExercise]
    let programTitle: String?
    var performance: TrainingPerformanceHistory? = nil
    let onSave: (TrainingRoutine, Set<TrainingWeekday>) -> Void
    let onDelete: (UUID) -> Void

    @State private var editing: EntryRef?
    @State private var adding = false
    @State private var confirmingDelete = false
    @AppStorage(TrainingPreferences.newExerciseSetsKey) private var newExerciseSets = TrainingPreferences.defaultNewExerciseSets
    @AppStorage(TrainingPreferences.defaultRestKey) private var defaultRest = TrainingPreferences.defaultRestSeconds
    @AppStorage(TrainingPreferences.warmupRestKey) private var warmupRest = TrainingPreferences.defaultWarmupRestSeconds
    @AppStorage(TrainingPreferences.weightUnitKey) private var weightUnitRaw = TrainingWeightUnit.kilograms.rawValue

    private struct EntryRef: Identifiable { let id: UUID }

    private var unit: TrainingWeightUnit { TrainingWeightUnit(rawValue: weightUnitRaw) ?? .kilograms }
    private var byId: [String: TrainingExercise] {
        Dictionary(exercises.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }
    private var canSave: Bool { !routine.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        let titles = byId
        List {
            StatementHeader(title: isNew ? "New routine" : "Edit routine", subtitle: subtitle).kernListRow(top: 8)
            aboutCard.kernListRow(top: 14)
            daysCard.kernListRow(top: 14)
            HStack {
                KernEyebrow(text: "Exercises", trailing: routine.exercises.isEmpty ? nil : "Hold and drag to reorder",
                            icon: "dumbbell", tint: Statement.energy)
            }
            .padding(.horizontal, 4).kernListRow(top: 18)
            if routine.exercises.isEmpty {
                StatementCard {
                    Text("No exercises yet").font(.kern(.body, .semibold))
                    Text("Add the first one from the library.").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        .padding(.top, 2)
                }
                .kernListRow(top: 8)
            } else {
                ForEach(Array(routine.exercises.enumerated()), id: \.element.id) { index, entry in
                    exerciseRow(entry, index: index, titles: titles)
                        .listRowInsets(EdgeInsets(top: 0, leading: 32, bottom: 0, trailing: 32))
                        .listRowSeparator(.hidden)
                        .listRowBackground(KernCardSlice(first: index == 0, last: index == routine.exercises.count - 1)
                            .padding(.top, index == 0 ? 8 : 0))
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) { remove(entry.id) } label: { Label("Remove", systemImage: "trash") }
                        }
                        .swipeActions(edge: .leading) {
                            if routine.exercises.indices.contains(index + 1) {
                                Button { supersetWithNext(index) } label: { Label("Superset", systemImage: "link") }
                                    .tint(Statement.vitals)
                            }
                            if entry.supersetId != nil {
                                Button { unlink(index) } label: { Label("Unlink", systemImage: "link.badge.plus") }
                                    .tint(Statement.dim)
                            }
                        }
                }
                .onMove { from, to in RoutineEditing.move(&routine.exercises, from: from, to: to) }
            }
            Button { adding = true } label: { Label("Add exercise", systemImage: "plus") }
                .buttonStyle(KernButtonStyle(kind: .secondary, tint: Statement.energy))
                .kernListRow(top: 10)
            if !routine.exercises.isEmpty {
                Text("About \(SessionEstimate.minutes(routine)) min with the rests as set. Swipe right on an exercise to pair it with the next as a superset.")
                    .font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.horizontal, 4)
                    .fixedSize(horizontal: false, vertical: true)
                    .kernListRow(top: 6)
            }
            StatementCard {
                KernEyebrow(text: "Muscles it works", icon: "figure.strengthtraining.traditional", tint: Statement.energy)
                KernMuscleBars(values: TrainingMuscleProjection.routine(routine, exercises: titles)).padding(.top, 8)
            }
            .kernListRow(top: 14)
            progressionCard.kernListRow(top: 14)
            if !isNew {
                Button { confirmingDelete = true } label: {
                    Text("Delete routine").font(.kern(.body)).foregroundStyle(Statement.heart)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.kernPlain)
                .kernPane()
                .kernListRow(top: 14)
            }
            Color.clear.frame(height: 40).kernListRow()
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .environment(\.defaultMinListRowHeight, 1)
        .kernEditorLook(isNew ? "New routine" : "Edit routine")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    routine.updatedAt = Int(Date().timeIntervalSince1970)
                    onSave(routine, weekdays)
                    dismiss()
                }
                .fontWeight(.semibold)
                .disabled(!canSave)
            }
        }
        .sheet(item: $editing) { ref in
            let entry = routine.exercises.first { $0.id == ref.id }
            KernExerciseSheet(entry: binding(ref.id), exercise: titles[entry?.exerciseId ?? ""],
                              last: KernWeekPlan.last(performance?.latest(for: entry?.exerciseId ?? "")),
                              lastWeightKg: performance?.latest(for: entry?.exerciseId ?? "")?
                                .workingSets.compactMap(\.weightKg).filter { $0 > 0 }.max())
        }
        .sheet(isPresented: $adding) {
            NavigationStack {
                KernExerciseLibrary(exercises: exercises, mode: .addToRoutine, onPick: { exercise in   // LOCAL PATCH 217
                    // What Settings › Training says a new exercise gets, as the original editor does.
                    routine.exercises.append(.init(exerciseId: exercise.id,
                                                   sets: RoutineSetPlan.defaults(for: exercise.mode, count: newExerciseSets),
                                                   restSeconds: defaultRest, warmupRestSeconds: warmupRest))
                    adding = false
                })
            }
        }
        .confirmationDialog("Delete this routine?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete routine", role: .destructive) { onDelete(routine.id); dismiss() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Completed workouts stay in your history.")
        }
    }

    private var subtitle: String {
        var parts: [String] = []
        if !routine.exercises.isEmpty {
            parts.append(routine.exercises.count == 1 ? "1 exercise" : "\(routine.exercises.count) exercises")
            parts.append("about \(SessionEstimate.minutes(routine)) min")
        }
        if let programTitle, !programTitle.isEmpty { parts.append("in \(programTitle)") }
        return parts.joined(separator: " · ")
    }

    // MARK: Cards

    private var aboutCard: some View {
        StatementCard {
            KernTextRow(label: "Name", prompt: "Upper A", text: $routine.title, large: true)
            StatementRule()
            KernTextRow(label: "Notes", prompt: "Anything to remember for this session",
                        text: Binding(get: { routine.notes ?? "" }, set: { routine.notes = $0.isEmpty ? nil : $0 }),
                        multiline: true)
            StatementRule()
            KernSettingsToggle(title: "Leave out of progression",
                               detail: "Its weights stay where you set them instead of moving as your sets earn it",
                               isOn: $routine.excludeFromProgression)
        }
    }

    private var daysCard: some View {
        StatementCard {
            KernEyebrow(text: "Days", trailing: weekdays.isEmpty ? "None, start it by hand" : nil,
                        icon: "calendar", tint: Statement.energy)
            KernWeekdayPicker(selection: $weekdays).padding(.top, 8)
            Text("Other routines on the same days stay. A change to one date on the Plan tab still comes first.")
                .font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 6)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var progressionCard: some View {
        StatementCard {
            KernEyebrow(text: "Progression", icon: "chart.line.uptrend.xyaxis", tint: Statement.energy)
            KernPickRow(label: "Method", options: KernTrainingDays.policies.map { ($0, KernTrainingDays.policy($0)) },
                        selection: $routine.defaultProgression.policy)
            if routine.defaultProgression.policy != .off {
                StatementRule()
                KernStepRow(label: "Rep range",
                            value: "\(routine.defaultProgression.repsMin)–\(routine.defaultProgression.repsMax)",
                            canLess: routine.defaultProgression.repsMax > routine.defaultProgression.repsMin,
                            canMore: routine.defaultProgression.repsMax < 50,
                            less: { routine.defaultProgression.repsMax -= 1 },
                            more: { routine.defaultProgression.repsMax += 1 })
                StatementRule()
                KernStepRow(label: "Weight step",
                            value: TrainingPreferences.formattedWeight(routine.defaultProgression.weightIncrementKg, unit: unit),
                            canLess: displayedStep > (unit == .pounds ? 1 : 0.5),
                            canMore: displayedStep < (unit == .pounds ? 50 : 20),
                            less: { shiftStep(-1) }, more: { shiftStep(1) })
                StatementRule()
                KernStepRow(label: "Lighter after", detail: "Missed sessions in a row before the weight comes down",
                            value: "\(routine.defaultProgression.failuresBeforeDeload) misses",
                            canLess: routine.defaultProgression.failuresBeforeDeload > 1,
                            canMore: routine.defaultProgression.failuresBeforeDeload < 8,
                            less: { routine.defaultProgression.failuresBeforeDeload -= 1 },
                            more: { routine.defaultProgression.failuresBeforeDeload += 1 })
            }
        }
    }

    private var displayedStep: Double {
        TrainingPreferences.displayWeight(routine.defaultProgression.weightIncrementKg, unit: unit)
    }

    private func shiftStep(_ direction: Int) {
        let step = unit == .pounds ? 1.0 : 0.5
        let range = unit == .pounds ? 1.0...50 : 0.5...20
        let next = min(range.upperBound, max(range.lowerBound, displayedStep + Double(direction) * step))
        routine.defaultProgression.weightIncrementKg = TrainingPreferences.kilograms(fromDisplay: next, unit: unit)
    }

    // MARK: Exercises

    private func exerciseRow(_ entry: RoutineExercise, index: Int, titles: [String: TrainingExercise]) -> some View {
        let next = routine.exercises.indices.contains(index + 1) ? routine.exercises[index + 1] : nil
        let previous = index > 0 ? routine.exercises[index - 1] : nil
        let pairedNext = entry.supersetId != nil && entry.supersetId == next?.supersetId
        let pairedPrevious = entry.supersetId != nil && entry.supersetId == previous?.supersetId
        let last = KernWeekPlan.last(performance?.latest(for: entry.exerciseId))
        let detail = pairedNext ? "Superset with the next"
            : entry.note ?? last.map { "Last: \($0)" } ?? titles[entry.exerciseId]?.primaryMuscleId.map { TrainingDisplayNames.muscle($0) }
        return VStack(spacing: 0) {
            if index > 0 && !pairedPrevious { StatementRule() }
            HStack(spacing: 10) {
                Image(systemName: entry.supersetId == nil ? "line.3.horizontal" : "link")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(entry.supersetId == nil ? Statement.faint : Statement.vitals)
                    .frame(width: 16)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(titles[entry.exerciseId]?.title ?? entry.exerciseId)
                        .font(.kern(.subheadline, .semibold)).lineLimit(1)
                    if let detail {
                        Text(detail).font(.kern(.caption)).foregroundStyle(Statement.dim).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                Text(KernTrainingWeek.prescription(entry))
                    .font(.kern(.footnote, .semibold)).monospacedDigit().lineLimit(1)
                    .padding(.horizontal, 11).frame(height: 34)
                    .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .padding(.vertical, 10)
        }
        .padding(.top, index == 0 ? 12 : 0)
        .padding(.bottom, index == routine.exercises.count - 1 ? 4 : 0)
        .contentShape(Rectangle())
        .onTapGesture { editing = EntryRef(id: entry.id) }
        .contextMenu {
            Button { editing = EntryRef(id: entry.id) } label: { Label("Sets, reps and rest", systemImage: "slider.horizontal.3") }
            if routine.exercises.indices.contains(index + 1) {
                Button { supersetWithNext(index) } label: { Label("Superset with the next", systemImage: "link") }
            }
            if entry.supersetId != nil {
                Button { unlink(index) } label: { Label("Remove from superset", systemImage: "link.badge.plus") }
            }
            Button { move(index, by: -1) } label: { Label("Move up", systemImage: "arrow.up") }.disabled(index == 0)
            Button { move(index, by: 1) } label: { Label("Move down", systemImage: "arrow.down") }
                .disabled(index + 1 >= routine.exercises.count)
            Button(role: .destructive) { remove(entry.id) } label: { Label("Remove", systemImage: "trash") }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Change sets, reps, weight and rest")
    }

    private func binding(_ id: UUID) -> Binding<RoutineExercise> {
        Binding(get: { routine.exercises.first { $0.id == id } ?? RoutineExercise(exerciseId: "", sets: []) },
                set: { value in
                    guard let index = routine.exercises.firstIndex(where: { $0.id == id }) else { return }
                    routine.exercises[index] = value
                })
    }

    private func move(_ index: Int, by offset: Int) {
        let target = index + offset
        guard routine.exercises.indices.contains(index), routine.exercises.indices.contains(target) else { return }
        RoutineEditing.move(&routine.exercises, from: IndexSet(integer: index), to: offset > 0 ? target + 1 : target)
    }

    private func remove(_ id: UUID) {
        routine.exercises.removeAll { $0.id == id }
        cleanSupersets()
    }

    private func supersetWithNext(_ index: Int) {
        guard routine.exercises.indices.contains(index), routine.exercises.indices.contains(index + 1) else { return }
        let group = routine.exercises[index].supersetId ?? UUID()
        routine.exercises[index].supersetId = group
        routine.exercises[index + 1].supersetId = group
    }

    private func unlink(_ index: Int) {
        guard routine.exercises.indices.contains(index) else { return }
        routine.exercises[index].supersetId = nil
        cleanSupersets()
    }

    /// A group with one exercise left is no longer a superset, as in the original editor.
    private func cleanSupersets() {
        let counts = Dictionary(grouping: routine.exercises.compactMap(\.supersetId), by: { $0 }).mapValues(\.count)
        for index in routine.exercises.indices {
            if let group = routine.exercises[index].supersetId, counts[group, default: 0] < 2 {
                routine.exercises[index].supersetId = nil
            }
        }
    }
}

// MARK: - Each set on its own

/// One exercise of a routine set by set, as a compact table: kind, weight and reps (or time, distance) per row,
/// a ⋯ per row for its technique, copy and removal; the rest, bar, note and progression above and below it.
/// Replaces `RoutineExerciseEditor`, opened from "Edit sets" on the exercise sheet.
struct KernSetTableEditor: View {
    @Binding var entry: RoutineExercise
    let exercise: TrainingExercise?
    @AppStorage(TrainingPreferences.weightUnitKey) private var weightUnitRaw = TrainingWeightUnit.kilograms.rawValue

    private var unit: TrainingWeightUnit { TrainingWeightUnit(rawValue: weightUnitRaw) ?? .kilograms }
    private var mode: TrainingMeasurementMode { exercise?.mode ?? .weightReps }

    private var weighted: Bool {
        [.weightReps, .weightedBodyweight, .assistedBodyweight, .weightDuration, .distanceWeight].contains(mode)
    }
    private var reps: Bool { [.weightReps, .weightedBodyweight, .assistedBodyweight, .bodyweightReps, .repetitions].contains(mode) }
    private var timed: Bool { [.weightDuration, .duration, .distanceDuration].contains(mode) }
    private var distance: Bool { [.distanceWeight, .distanceDuration].contains(mode) }

    var body: some View {
        KernEditorPage(title: exercise?.title ?? "Exercise", subtitle: "Each set on its own") {
            StatementCard {
                KernStepRow(label: "Rest after each set", value: entry.restSeconds == 0 ? "Off" : KernTrainingUnits.rest(entry.restSeconds),
                            canLess: entry.restSeconds > 0, canMore: entry.restSeconds < 600,
                            less: { entry.restSeconds = max(0, entry.restSeconds - 15) },
                            more: { entry.restSeconds = min(600, entry.restSeconds + 15) })
                if entry.sets.contains(where: { $0.phase == .warmup }) {
                    StatementRule()
                    let warmup = entry.warmupRestSeconds ?? TrainingPreferences.defaultWarmupRestSeconds
                    KernStepRow(label: "Rest after a warm-up", value: warmup == 0 ? "Off" : KernTrainingUnits.rest(warmup),
                                canLess: warmup > 0, canMore: warmup < 600,
                                less: { entry.warmupRestSeconds = max(0, warmup - 15) },
                                more: { entry.warmupRestSeconds = min(600, warmup + 15) })
                }
                if mode == .weightReps {
                    StatementRule()
                    HStack {
                        Text("Bar weight").font(.kern(.subheadline))
                        Spacer(minLength: 8)
                        KernNumberBox(value: Binding(
                            get: { TrainingPreferences.displayWeight(entry.barWeightKg ?? 20, unit: unit) },
                            set: { entry.barWeightKg = $0.map { TrainingPreferences.kilograms(fromDisplay: $0, unit: unit) } }),
                                      width: 70)
                        Text(unit.symbol).font(.kern(.caption)).foregroundStyle(Statement.dim)
                    }
                    .padding(.vertical, 7)
                }
                StatementRule()
                KernTextRow(label: "Note", prompt: "Seat height, grip, cues",
                            text: Binding(get: { entry.note ?? "" }, set: { entry.note = $0.isEmpty ? nil : $0 }),
                            multiline: true)
            }
            StatementCard {
                KernEyebrow(text: "Sets", trailing: "\(entry.sets.count)", icon: "list.number", tint: Statement.energy)
                columns.padding(.top, 10).padding(.bottom, 4)
                ForEach(Array(entry.sets.enumerated()), id: \.element.id) { index, _ in
                    StatementRule()
                    setRow(index)
                }
                StatementRule()
                HStack(spacing: 18) {
                    Button {
                        let template = entry.sets.last { $0.phase == .work }
                        entry.sets.append(RoutineSetPlan(phase: .work, targetWeightKg: template?.targetWeightKg,
                                                         repsMin: template?.repsMin ?? (reps ? 8 : nil),
                                                         repsMax: template?.repsMax ?? (reps ? 12 : nil),
                                                         targetDurationS: template?.targetDurationS,
                                                         targetDistanceM: template?.targetDistanceM))
                    } label: { Label("Working set", systemImage: "plus") }
                    Button {
                        let at = entry.sets.firstIndex { $0.phase == .work } ?? entry.sets.count
                        entry.sets.insert(RoutineSetPlan(phase: .warmup, repsMin: reps ? 8 : nil, repsMax: reps ? 8 : nil), at: at)
                        if entry.warmupRestSeconds == nil { entry.warmupRestSeconds = TrainingPreferences.defaultWarmupRestSeconds }
                    } label: { Label("Warm-up", systemImage: "plus") }
                    Spacer(minLength: 0)
                }
                .font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.energy)
                .buttonStyle(.kernPlain)
                .frame(minHeight: 46)
            }
            StatementCard {
                KernPickRow(label: "Progression", detail: "For this exercise only; the routine's own unless changed",
                            options: [(Optional<ProgressionPolicy>.none, "Routine's")]
                                + KernTrainingDays.policies.map { (Optional($0), KernTrainingDays.policy($0)) },
                            selection: Binding(get: { entry.progression?.policy },
                                               set: { value in entry.progression = value.map { ProgressionConfiguration(policy: $0) } }))
            }
            KernSettingsNote(text: "A warm-up left empty takes its weight from the working weight when the session starts.")
        }
    }

    private var columns: some View {
        HStack(spacing: 6) {
            Text("Set").frame(width: 44, alignment: .leading)
            if weighted { Text(unit.symbol).frame(width: 58) }
            if reps { Text("Reps, from – to").frame(width: 112) }
            if timed { Text("Sec").frame(width: 50) }
            if distance { Text("m").frame(width: 58) }
            Spacer(minLength: 0)
        }
        .font(.kern(.caption, .medium)).foregroundStyle(Statement.dim)
    }

    private func setRow(_ index: Int) -> some View {
        let set = $entry.sets[index]
        let plan = entry.sets[index]
        return HStack(spacing: 6) {
            Text(KernTrainingUnits.setLabel(plan, number: workNumber(index)))
                .font(.kern(.footnote, .semibold))
                .foregroundStyle(plan.phase == .warmup ? KernSoft.amber : plan.intensifier == .none ? Statement.text : Statement.energy)
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(width: 44, alignment: .leading)
            if weighted { KernNumberBox(kilograms: set.targetWeightKg, unit: unit) }
            if reps {
                HStack(spacing: 4) {
                    KernNumberBox(int: set.repsMin)
                    Text("–").font(.kern(.caption)).foregroundStyle(Statement.dim)
                    KernNumberBox(int: set.repsMax)
                }
                .frame(width: 112)
            }
            if timed { KernNumberBox(int: set.targetDurationS, width: 50) }
            if distance { KernNumberBox(value: set.targetDistanceM) }
            Spacer(minLength: 0)
            Menu {
                Picker("Kind", selection: set.phase) {
                    Text("Working set").tag(TrainingSetPhase.work)
                    Text("Warm-up").tag(TrainingSetPhase.warmup)
                }
                Picker("Technique", selection: set.intensifier) {
                    ForEach(KernTrainingUnits.techniques, id: \.0) { Text($0.1).tag($0.0) }
                }
                Divider()
                Button { copyDown(index) } label: { Label("Copy to the sets below", systemImage: "arrow.down.to.line") }
                    .disabled(index + 1 >= entry.sets.count)
                Button { duplicate(index) } label: { Label("Duplicate set", systemImage: "plus.square.on.square") }
                Button(role: .destructive) { entry.sets.remove(at: index) } label: { Label("Remove set", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 13, weight: .semibold)).foregroundStyle(Statement.dim)
                    .frame(width: 34, height: 40).contentShape(Rectangle())
            }
            .accessibilityLabel("Set options")
        }
        .padding(.vertical, 5)
    }

    /// The working set's number, warm-ups not counted.
    private func workNumber(_ index: Int) -> Int {
        entry.sets.prefix(index + 1).filter { $0.phase == .work }.count
    }

    private func duplicate(_ index: Int) {
        let source = entry.sets[index]
        entry.sets.insert(RoutineSetPlan(phase: source.phase, intensifier: source.intensifier,
                                         targetWeightKg: source.targetWeightKg, repsMin: source.repsMin,
                                         repsMax: source.repsMax, targetDurationS: source.targetDurationS,
                                         targetDistanceM: source.targetDistanceM), at: index + 1)
    }

    /// The set's targets into every later set of the same kind.
    private func copyDown(_ index: Int) {
        let source = entry.sets[index]
        for later in entry.sets.indices where later > index && entry.sets[later].phase == source.phase {
            entry.sets[later].targetWeightKg = source.targetWeightKg
            entry.sets[later].repsMin = source.repsMin
            entry.sets[later].repsMax = source.repsMax
            entry.sets[later].targetDurationS = source.targetDurationS
            entry.sets[later].targetDistanceM = source.targetDistanceM
        }
    }
}

/// Words and figures the training editors share.
enum KernTrainingUnits {
    static let techniques: [(TrainingSetIntensifier, String)] = [
        (.none, "Normal"), (.dropSet, "Drop set"), (.restPause, "Rest-pause"), (.amrap, "AMRAP"), (.failure, "To failure")
    ]

    /// "W", "1", "2 drop", "3 AMRAP".
    static func setLabel(_ set: RoutineSetPlan, number: Int) -> String {
        if set.phase == .warmup { return "W" }
        switch set.intensifier {
        case .none: return "\(number)"
        case .dropSet: return "\(number) drop"
        case .restPause: return "\(number) RP"
        case .amrap: return "\(number) max"
        case .failure: return "\(number) fail"
        }
    }

    /// "90 s", "2 min", "2 min 30 s".
    static func rest(_ seconds: Int) -> String {
        guard seconds >= 60 else { return "\(seconds) s" }
        let minutes = seconds / 60, rest = seconds % 60
        return rest == 0 ? "\(minutes) min" : "\(minutes) min \(rest) s"
    }
}

// MARK: - A routine's preview

/// What a routine holds before it is started: its days, the muscles it works and each exercise with its sets,
/// and Start at the foot. Replaces `TrainingRoutinePreviewView`.
struct KernRoutinePreview: View {
    @Environment(\.dismiss) private var dismiss
    let routine: TrainingRoutine
    let exercises: [String: TrainingExercise]
    let weekdays: Set<TrainingWeekday>
    let onStart: () -> Void

    var body: some View {
        KernEditorPage(title: routine.title.isEmpty ? "Routine" : routine.title, subtitle: subtitle) {
            StatementCard {
                KernEyebrow(text: "Exercises", trailing: "\(routine.exercises.count)", icon: "dumbbell", tint: Statement.energy)
                    .padding(.bottom, 4)
                ForEach(Array(routine.exercises.enumerated()), id: \.element.id) { index, entry in
                    if index > 0 { StatementRule() }
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text("\(index + 1)").font(.kern(.footnote, .semibold)).foregroundStyle(Statement.faint)
                            .frame(width: 18, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(exercises[entry.exerciseId]?.title ?? entry.exerciseId).font(.kern(.subheadline, .semibold))
                            Text(line(entry)).font(.kern(.caption)).foregroundStyle(Statement.dim)
                        }
                        Spacer(minLength: 8)
                        Text(KernTrainingWeek.prescription(entry)).font(.kern(.footnote, .semibold)).monospacedDigit()
                    }
                    .padding(.vertical, 9)
                    .accessibilityElement(children: .combine)
                }
            }
            StatementCard {
                KernEyebrow(text: "Muscles it works", icon: "figure.strengthtraining.traditional", tint: Statement.energy)
                KernMuscleBars(values: TrainingMuscleProjection.routine(routine, exercises: exercises)).padding(.top, 8)
            }
            if let notes = routine.notes, !notes.isEmpty {
                StatementCard {
                    KernEyebrow(text: "Notes", icon: "note.text")
                    Text(notes).font(.kern(.footnote)).foregroundStyle(Statement.body).padding(.top, 6)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Button {
                dismiss()
                onStart()
            } label: { Label("Start workout", systemImage: "play.fill") }
            .buttonStyle(KernButtonStyle(tint: Statement.text))
            .padding(.top, 4)
        }
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
    }

    private var subtitle: String {
        var parts = ["about \(SessionEstimate.minutes(routine)) min"]
        if !weekdays.isEmpty { parts.append(KernTrainingDays.list(weekdays)) }
        return parts.joined(separator: " · ")
    }

    private func line(_ entry: RoutineExercise) -> String {
        var parts = ["\(KernTrainingUnits.rest(entry.restSeconds)) rest"]
        let warmups = entry.sets.filter { $0.phase == .warmup }.count
        if warmups > 0 { parts.append(warmups == 1 ? "1 warm-up" : "\(warmups) warm-ups") }
        if entry.supersetId != nil { parts.append("superset") }
        return parts.joined(separator: " · ")
    }
}
