import SwiftUI
import StrandDesign
import StrandTraining
import MuscleMap
import UniformTypeIdentifiers

// LOCAL PATCH 217 (not upstream): the exercise library as a Kern page. Until patch 216 the Workouts page's Exercises
// tab and every "Add exercise" / "Change exercise" picker opened the original app's library
// (`TrainingExerciseLibraryView`, Strand/Screens), a system `List` in Kern's colours. This is Kern's own, built from
// Kern's parts, over the same models and calls: the same modes (`ExerciseLibraryMode`), the same `onPick`,
// `onAddToWorkout` and `onSave`, the same favourites store, filters, "Done before", "Find by muscle", creating an
// exercise, the ExerciseDB source, the licensed catalogue import, the media download and "Your equipment". New here:
// the last performance on each "Done before" row, the detail page's chart, and editing or deleting an exercise the
// wearer made (`onDelete`). The original stays for the Mac app; nothing on the iPhone opens it any more.
//
// This file: the library, its bar and filters, its rows, "Find by muscle" and the media card. The exercise page,
// the editor and the ExerciseDB source are in KernExerciseDetail.swift.

struct KernExerciseLibrary: View {
    @Environment(\.dismiss) private var dismiss
    let exercises: [TrainingExercise]
    var performance: TrainingPerformanceHistory = .empty
    var mode: ExerciseLibraryMode = .browse
    /// Present only while a workout is running, so the library can add straight into it.
    var onAddToWorkout: ((TrainingExercise) -> Void)?
    /// The quick action for `mode` other than browsing.
    var onPick: ((TrainingExercise) -> Void)?
    /// Saving new, edited or imported exercises; without it the library offers no creation or import.
    var onSave: ((TrainingExercise) -> Void)?
    /// Removing an exercise the wearer made; false when something still names it.
    var onDelete: ((TrainingExercise) async -> Bool)?
    /// Shown as a tab of the Workouts page: no title or Cancel of its own, the page's head above the search.
    var embedded = false
    var head: AnyView?

    @State private var query = ""
    @State private var equipment = "all"
    @State private var region: TrainingBodyRegion?
    @State private var measurement: TrainingMeasurementMode?
    @State private var muscle: String?
    @State private var favoritesOnly = false
    @State private var selected: TrainingExercise?
    @State private var showingFilters = false
    @State private var showingNewExercise = false
    @State private var showingCatalogImporter = false
    @State private var showingExerciseDB = false
    @State private var showingMedia = false
    @State private var showingEquipment = false
    @State private var showingMusclePicker = false
    @State private var showingAllDone = false
    @State private var message: String?
    @AppStorage("training.favoriteExerciseIds") private var favoritePayload = ""
    @AppStorage(TrainingPreferences.weightUnitKey) private var weightUnitRaw = TrainingWeightUnit.kilograms.rawValue

    var body: some View {
        page
            .sheet(item: $selected) { exercise in
                NavigationStack {
                    KernExerciseDetail(
                        exercise: exercise, performance: performance,
                        isFavorite: favorites.contains(exercise.id),
                        actionTitle: mode.actionTitle ?? String(localized: "Add to workout"),
                        onAction: pickAction.map { pick -> (TrainingExercise) -> Void in
                            { value in pick(value); selected = nil }
                        },
                        onToggleFavorite: { toggleFavorite(exercise.id) },
                        onSave: onSave,
                        onDelete: onDelete)
                }
                .presentationBackground(Statement.ground)
            }
            .sheet(isPresented: $showingFilters) {
                KernExerciseFilters(region: $region, muscle: $muscle, measurement: $measurement,
                                    equipment: $equipment, favoritesOnly: $favoritesOnly,
                                    equipmentOptions: equipmentOptions, hasFavorites: !favorites.isEmpty,
                                    hasOwnEquipment: !availableEquipment.isEmpty,
                                    matching: filteredExercises.count)
            }
            .sheet(isPresented: $showingNewExercise) {
                NavigationStack {
                    KernCustomExerciseEditor(existing: nil, locked: false) { exercise in
                        onSave?(exercise)
                        showingNewExercise = false
                    }
                }
                .presentationBackground(Statement.ground)
            }
            .sheet(isPresented: $showingExerciseDB) {
                NavigationStack {
                    KernExerciseDBSource { values in
                        values.forEach { onSave?($0) }
                        message = String(localized: "The selected exercises were added.")
                        showingExerciseDB = false
                    }
                }
                .presentationBackground(Statement.ground)
            }
            .sheet(isPresented: $showingMedia) { kernSheet { KernExerciseMediaPage() } done: { showingMedia = false } }
            .sheet(isPresented: $showingEquipment) { kernSheet { KernEquipmentPage() } done: { showingEquipment = false } }
            .navigationDestination(isPresented: $showingMusclePicker) {
                KernMuscleFinder(exercises: exercises, mode: mode, favorites: favorites, onPick: pickAction,
                                 onOpen: { selected = $0 })
            }
            .fileImporter(isPresented: $showingCatalogImporter, allowedContentTypes: [.json]) { result in
                importCatalog(result)
            }
            .alert("Exercise library", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(message ?? "") }
    }

    private func kernSheet<Content: View>(@ViewBuilder _ content: () -> Content, done: @escaping () -> Void) -> some View {
        NavigationStack {
            content().toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", action: done) } }
        }
        .presentationBackground(Statement.ground)
    }

    // MARK: The page

    @ViewBuilder private var page: some View {
        let shown = filteredExercises
        let scroll = ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                // LOCAL PATCH 262: placed as Strain's other tabs place it (no side margin, 4 on top).
                if let head { head.padding(.top, 4).padding(.bottom, 14) }
                if !embedded {
                    StatementHeader(title: pageTitle, subtitle: pageSubtitle)
                        .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 4)
                }
                Section {
                    content(shown).padding(.horizontal, 16)
                } header: {
                    bar
                }
            }
            .padding(.bottom, embedded ? 110 : 40)
        }
        .scrollDismissesKeyboard(.immediately)
        .foregroundStyle(Statement.text)
        .tint(Statement.energy)
        .environment(\.colorScheme, .dark)
        if embedded {
            scroll.background(Statement.ground.ignoresSafeArea())
        } else {
            scroll.background(Statement.ground.ignoresSafeArea())
                .kernPage(pageTitle)
                .toolbarBackground(.hidden, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(mode == .browse ? "Done" : "Cancel") { dismiss() }
                    }
                }
        }
    }

    private var pageTitle: String {
        switch mode {
        case .browse: return String(localized: "Exercises")
        case .addToWorkout: return String(localized: "Add an exercise")
        case .addToRoutine: return String(localized: "Add to the routine")
        case .replace: return String(localized: "Change exercise")
        }
    }

    private var pageSubtitle: String {
        switch mode {
        case .browse: return String(localized: "\(exercises.count) exercises")
        case .replace: return String(localized: "Pick the one to do instead")
        default: return String(localized: "Tap Add, or an exercise for how it is done")
        }
    }

    // MARK: The bar: search, filters, more

    private var bar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Statement.dim)
                    TextField(String(localized: "Exercise, muscle or equipment"), text: $query)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .font(.kern(.subheadline))
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(Statement.dim)
                        }
                        .buttonStyle(.kernPlain)
                        .accessibilityLabel("Clear search")
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 40)
                .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous))
                Button { showingFilters = true } label: {
                    Image(systemName: "line.3.horizontal.decrease")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(hasActiveFilters ? Statement.ground : Statement.text)
                        .frame(width: 40, height: 40)
                        .background(hasActiveFilters ? Statement.energy : Color.white.opacity(0.07), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.kernPlain)
                .accessibilityLabel("Filter")
                .accessibilityValue(hasActiveFilters ? "On" : "Off")
                moreMenu
            }
            .padding(.horizontal, 16)
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    chip(String(localized: "All"), on: region == nil && !favoritesOnly && equipment != "available") {
                        region = nil; favoritesOnly = false
                        if equipment == "available" { equipment = "all" }
                    }
                    if !favorites.isEmpty {
                        chip(String(localized: "Favorites"), on: favoritesOnly) { favoritesOnly.toggle() }
                    }
                    if !availableEquipment.isEmpty {
                        chip(String(localized: "My equipment"), on: equipment == "available") {
                            equipment = equipment == "available" ? "all" : "available"
                        }
                    }
                    ForEach(TrainingBodyRegion.allCases.filter { $0 != .other }) { value in
                        chip(TrainingDisplayNames.region(value), on: region == value) {
                            region = region == value ? nil : value
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)
            if let summary = filterSummary {
                HStack(spacing: 6) {
                    Text(summary).font(.kern(.caption)).foregroundStyle(Statement.dim).lineLimit(1)
                    Spacer(minLength: 6)
                    Button("Clear") { clearFilters() }
                        .font(.kern(.caption, .semibold)).foregroundStyle(Statement.energy)
                        .buttonStyle(.kernPlain).kernReach(8)
                }
                .padding(.horizontal, 20)
            }
        }
        .padding(.top, 6).padding(.bottom, 10)
        .background(Statement.ground)
    }

    private func chip(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { KernFocusChip(title: title, on: on, tint: Statement.energy) }
            .buttonStyle(.kernPlain)
            .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var moreMenu: some View {
        Menu {
            if onSave != nil {
                Button { showingNewExercise = true } label: { Label("New exercise", systemImage: "plus") }
                Button { showingExerciseDB = true } label: { Label("ExerciseDB source", systemImage: "network") }
                Button { showingCatalogImporter = true } label: {
                    Label("Import licensed catalog", systemImage: "square.and.arrow.down")
                }
                Divider()
            }
            Button { showingMedia = true } label: { Label("Exercise media", systemImage: "photo.on.rectangle") }
            // The equipment the filter and the plans read, next to the library that uses it.
            Button { showingEquipment = true } label: { Label("Your equipment", systemImage: "dumbbell") }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Statement.text)
                .frame(width: 40, height: 40)
                .background(Color.white.opacity(0.07), in: Circle())
                .contentShape(Circle())
        }
        .accessibilityLabel("More")
    }

    /// The filters the chips do not show, in words, so a narrowed list says why.
    private var filterSummary: String? {
        var parts: [String] = []
        if let muscle { parts.append(TrainingDisplayNames.muscle(muscle)) }
        if let measurement { parts.append(TrainingDisplayNames.measurement(measurement)) }
        if equipment != "all", equipment != "available" { parts.append(TrainingDisplayNames.equipment(equipment)) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    // MARK: The lists

    @ViewBuilder private func content(_ shown: [TrainingExercise]) -> some View {
        let plain = query.isEmpty && !hasActiveFilters
        KernExerciseMediaCard(dismissible: true).padding(.bottom, 12)
        tools.padding(.bottom, 4)
        if plain, !favoriteExercises.isEmpty {
            group(String(localized: "Favorites"), icon: "star.fill", tint: KernSoft.amber, trailing: nil,
                  favoriteExercises) { row($0) }
        }
        if plain, !doneBefore.isEmpty {
            let limit = 6
            let rows = showingAllDone ? doneBefore : Array(doneBefore.prefix(limit))
            group(String(localized: "Done before"), icon: "clock.arrow.circlepath", tint: Statement.energy,
                  trailing: String(localized: "Your last time"), rows) { doneBeforeRow($0) }
            if doneBefore.count > limit {
                Button(showingAllDone ? String(localized: "Show fewer")
                                      : String(localized: "Show all \(doneBefore.count)")) {
                    withAnimation(.snappy) { showingAllDone.toggle() }
                }
                .font(.kern(.footnote, .semibold)).foregroundStyle(Statement.energy)
                .buttonStyle(.kernPlain)
                .padding(.horizontal, 4).padding(.top, 8)
                .kernReach(8)
            }
        }
        if shown.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 22, weight: .semibold)).foregroundStyle(Statement.dim)
                Text("No matching exercises").font(.kern(.subheadline, .semibold))
                Text("Try another search or add your own exercise.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim).multilineTextAlignment(.center)
                if hasActiveFilters {
                    Button("Clear filters") { clearFilters() }
                        .buttonStyle(KernButtonStyle(kind: .secondary, tint: Statement.energy, compact: true))
                        .frame(maxWidth: 200).padding(.top, 6)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 28)
            .kernPane()
            .padding(.top, 18)
        } else {
            group(plain ? String(localized: "All exercises") : String(localized: "Matching"), icon: "list.bullet",
                  tint: Statement.dim, trailing: shown.count.formatted(), shown) { row($0) }
        }
    }

    /// "Find by muscle" and "Create your own exercise".
    private var tools: some View {
        KernMoreList {
            Button { showingMusclePicker = true } label: {
                KernMoreRow(icon: "figure.stand", color: Statement.energy, title: String(localized: "Find by muscle"),
                            detail: String(localized: "Tap a muscle on the body"))
            }
            if onSave != nil {
                Button { showingNewExercise = true } label: {
                    KernMoreRow(icon: "plus.square.dashed", color: Statement.accent,
                                title: String(localized: "Create your own exercise"),
                                detail: String(localized: "Kept on this iPhone"))
                }
            }
        }
        .buttonStyle(.kernPlain)
    }

    /// A heading, then the rows as one card. Each row draws its own slice of the card, so a list of a thousand
    /// exercises is still built only as it scrolls into view.
    @ViewBuilder private func group<Row: View>(_ title: String, icon: String, tint: Color, trailing: String?,
                                               _ items: [TrainingExercise],
                                               @ViewBuilder row: @escaping (TrainingExercise) -> Row) -> some View {
        KernEyebrow(text: title, trailing: trailing, icon: icon, tint: tint)
            .padding(.horizontal, 4).padding(.top, 18).padding(.bottom, 8)
        let last = items.count - 1
        ForEach(Array(items.enumerated()), id: \.element.id) { index, exercise in
            row(exercise).modifier(KernLibrarySlice(first: index == 0, last: index == last))
        }
    }

    private func row(_ exercise: TrainingExercise) -> some View {
        KernExerciseRow(exercise: exercise, subtitle: KernExerciseText.metadata(exercise),
                        isFavorite: favorites.contains(exercise.id), mode: mode,
                        onOpen: { selected = exercise },
                        onAction: pickAction.map { pick in { pick(exercise) } })
    }

    /// The wearer's own last time in place of the catalogue's muscle and equipment.
    private func doneBeforeRow(_ exercise: TrainingExercise) -> some View {
        KernExerciseRow(exercise: exercise, subtitle: lastTime(exercise),
                        isFavorite: favorites.contains(exercise.id), mode: mode,
                        onOpen: { selected = exercise },
                        onAction: pickAction.map { pick in { pick(exercise) } })
    }

    private func lastTime(_ exercise: TrainingExercise) -> String {
        guard let entry = performance.latest(for: exercise.id) else { return KernExerciseText.metadata(exercise) }
        let unit = TrainingWeightUnit(rawValue: weightUnitRaw) ?? .kilograms
        let day = Date(timeIntervalSince1970: TimeInterval(entry.startTs)).formatted(.dateTime.day().month(.abbreviated))
        return "\(day) · \(KernExerciseText.summary(entry, unit: unit))"
    }

    // MARK: What is shown

    /// The row's quick action: the mode's pick, or adding to a running workout while browsing.
    private var pickAction: ((TrainingExercise) -> Void)? {
        mode == .browse ? onAddToWorkout : onPick
    }

    /// Exercises with a logged session, the most recent first.
    private var doneBefore: [TrainingExercise] {
        exercises.compactMap { exercise -> (TrainingExercise, Int)? in
            let records = performance.records(for: exercise.id, mode: exercise.mode)
            guard records.sessionCount > 0 else { return nil }
            return (exercise, records.lastPerformedTs ?? 0)
        }
        .sorted { $0.1 > $1.1 }
        .map(\.0)
    }

    private var hasActiveFilters: Bool {
        region != nil || muscle != nil || measurement != nil || equipment != "all" || favoritesOnly
    }

    private func clearFilters() {
        region = nil
        muscle = nil
        measurement = nil
        equipment = "all"
        favoritesOnly = false
    }

    /// The region and muscle come from the reviewed anatomy where there is one, as in the original library, so a
    /// filter can never disagree with the muscle map.
    private var filteredExercises: [TrainingExercise] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let own = availableEquipment
        let favorites = favorites
        return exercises.filter { exercise in
            let needsInfo = region != nil || muscle != nil
            let info = needsInfo ? TrainingLibraryPreparation.Info(exercise) : nil
            let regionMatches = region == nil || info?.region == region
            let muscleMatches = muscle.map { info?.matchesMuscle($0) ?? false } ?? true
            let measurementMatches = measurement == nil || exercise.mode == measurement
            let equipmentMatches = equipment == "all"
                || (equipment == "available" && TrainingPreferences.exercise(exercise, matches: own))
                || exercise.equipmentIds.map(TrainingDisplayNames.canonicalEquipment).contains(equipment)
            let queryMatches = needle.isEmpty
                || exercise.title.localizedCaseInsensitiveContains(needle)
                || (exercise.primaryMuscleId?.localizedCaseInsensitiveContains(needle) ?? false)
                || TrainingDisplayNames.muscle(exercise.primaryMuscleId).localizedCaseInsensitiveContains(needle)
                || exercise.equipmentIds.contains { TrainingDisplayNames.equipment($0).localizedCaseInsensitiveContains(needle) }
                || exercise.secondaryMuscleIds.contains { $0.localizedCaseInsensitiveContains(needle) }
                || exercise.equipmentIds.contains { $0.localizedCaseInsensitiveContains(needle) }
            let favoriteMatches = !favoritesOnly || favorites.contains(exercise.id)
            return regionMatches && muscleMatches && measurementMatches && equipmentMatches && queryMatches
                && favoriteMatches
        }
    }

    private var equipmentOptions: [String] {
        Array(Set(exercises.flatMap(\.equipmentIds).map(TrainingDisplayNames.canonicalEquipment))).sorted()
    }

    private var availableEquipment: Set<String> { TrainingPreferences.availableEquipment }

    private var favorites: Set<String> { Set(favoritePayload.split(separator: "\n").map(String.init)) }

    private var favoriteExercises: [TrainingExercise] { exercises.filter { favorites.contains($0.id) } }

    private func toggleFavorite(_ id: String) {
        var values = favorites
        if !values.insert(id).inserted { values.remove(id) }
        favoritePayload = values.sorted().joined(separator: "\n")
    }

    private func importCatalog(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            let values = try TrainingLibraryPreparation.importedExercises(Data(contentsOf: url))
            values.forEach { onSave?($0) }
            message = String(localized: "The exercise catalog was imported.")
        } catch TrainingLibraryPreparation.ImportError.offlineStorageNotAllowed {
            message = String(localized: "This catalog does not allow local storage.")
        } catch {
            message = String(localized: "The exercise catalog could not be imported.")
        }
    }
}

// MARK: - A row and its slice of the card

/// One row's part of a card: the card's corners on the first and last, its lit edge on the first, a hairline
/// above every other.
struct KernLibrarySlice: ViewModifier {
    let first: Bool
    let last: Bool

    func body(content: Content) -> some View {
        let radius = KernRadius.card
        let shape = UnevenRoundedRectangle(topLeadingRadius: first ? radius : 0, bottomLeadingRadius: last ? radius : 0,
                                           bottomTrailingRadius: last ? radius : 0, topTrailingRadius: first ? radius : 0,
                                           style: .continuous)
        content
            .padding(.horizontal, 14)
            .padding(.top, first ? 6 : 0).padding(.bottom, last ? 6 : 0)
            .overlay(alignment: .top) {
                if !first { Rectangle().fill(Statement.rule).frame(height: 1).padding(.leading, 82).padding(.trailing, 14) }
            }
            .background {
                shape.fill(Color(KernNight.surface))
                    .overlay {
                        if first {
                            shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.08), .white.opacity(0)],
                                                              startPoint: .top, endPoint: .center), lineWidth: 1)
                        }
                    }
            }
    }
}

/// One exercise: the body with its muscles lit (or the demonstration once the media pack is there), its name, one
/// grey line, the favourite star, and the mode's quick action or a chevron.
struct KernExerciseRow: View {
    let exercise: TrainingExercise
    let subtitle: String
    let isFavorite: Bool
    let mode: ExerciseLibraryMode
    let onOpen: () -> Void
    let onAction: (() -> Void)?

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onOpen) {
                HStack(spacing: 12) {
                    TrainingExercisePicture(exercise: exercise, side: 54)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(exercise.title).font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.text)
                                .multilineTextAlignment(.leading).lineLimit(2)
                            if isFavorite {
                                Image(systemName: "star.fill").font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(KernSoft.amber).accessibilityLabel("Favorite")
                            }
                        }
                        Text(subtitle).font(.kern(.caption)).foregroundStyle(Statement.dim).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.kernPlain)
            if let onAction, let title = mode.actionTitle ?? (mode == .browse ? String(localized: "Add") : nil) {
                Button(action: onAction) {
                    Label(title, systemImage: mode.actionSymbol)
                        .font(.kern(.caption, .semibold))
                        .padding(.horizontal, 11).frame(height: 30)
                        .background(Statement.energy.opacity(0.18), in: Capsule())
                        .foregroundStyle(Statement.energy)
                        .contentShape(Capsule())
                }
                .buttonStyle(.kernPlain)
                .accessibilityLabel(Text("\(title) \(exercise.title)"))
            } else {
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Statement.faint)
            }
        }
        .padding(.vertical, 8)
    }
}

/// How the library writes an exercise and a session.
enum KernExerciseText {
    /// "Chest · Barbell".
    static func metadata(_ exercise: TrainingExercise) -> String {
        let muscle = TrainingDisplayNames.muscle(TrainingLibraryPreparation.Info(exercise).primary.first)
        let equipment = exercise.equipmentIds.first.map(TrainingDisplayNames.equipment)
            ?? String(localized: "No equipment")
        return "\(muscle) · \(equipment)"
    }

    /// "3 sets · 80 kg × 8": the working sets and the heaviest of them.
    static func summary(_ entry: TrainingPerformanceHistory.Entry, unit: TrainingWeightUnit) -> String {
        let working = entry.workingSets
        let sets = working.count == 1 ? String(localized: "1 set") : String(localized: "\(working.count) sets")
        let top = working.max { ($0.weightKg ?? 0, $0.completedReps ?? 0) < ($1.weightKg ?? 0, $1.completedReps ?? 0) }
        guard let top else { return sets }
        var parts: [String] = []
        if let kg = top.weightKg, kg > 0 { parts.append(TrainingPreferences.formattedWeight(kg, unit: unit)) }
        if let reps = top.completedReps { parts.append("\(reps)") }
        if parts.isEmpty, let seconds = top.durationS { parts.append("\(seconds) s") }
        return parts.isEmpty ? sets : "\(sets) · \(parts.joined(separator: " × "))"
    }

    static func mode(_ mode: TrainingMeasurementMode) -> String {
        switch mode {
        case .weightReps: return String(localized: "Weight and repetitions")
        case .bodyweightReps: return String(localized: "Bodyweight repetitions")
        case .weightedBodyweight: return String(localized: "Weighted bodyweight")
        case .assistedBodyweight: return String(localized: "Assisted bodyweight")
        case .repetitions: return String(localized: "Repetitions")
        case .duration: return String(localized: "Duration")
        case .distanceDuration: return String(localized: "Distance and duration")
        case .weightDuration: return String(localized: "Weight and duration")
        case .distanceWeight: return String(localized: "Weight and distance")
        }
    }
}

// MARK: - Filters

/// Every filter of the library on one sheet: where on the body, which muscle, how it is tracked, what it needs.
struct KernExerciseFilters: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var region: TrainingBodyRegion?
    @Binding var muscle: String?
    @Binding var measurement: TrainingMeasurementMode?
    @Binding var equipment: String
    @Binding var favoritesOnly: Bool
    let equipmentOptions: [String]
    let hasFavorites: Bool
    let hasOwnEquipment: Bool
    let matching: Int

    private var active: Bool {
        region != nil || muscle != nil || measurement != nil || equipment != "all" || favoritesOnly
    }

    var body: some View {
        NavigationStack {
            page.toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDragIndicator(.visible)
        .presentationBackground(Statement.ground)
        .presentationDetents([.medium, .large])
    }

    private var page: some View {
        KernEditorPage(title: String(localized: "Filter"),
                       subtitle: matching == 1 ? String(localized: "1 exercise matches")
                                               : String(localized: "\(matching) exercises match")) {
            if hasFavorites {
                StatementCard {
                    KernSettingsToggle(title: String(localized: "Favorites only"), isOn: $favoritesOnly)
                }
            }
            card(String(localized: "Body region"), icon: "figure.stand") {
                chip(String(localized: "Any"), on: region == nil) { region = nil }
                ForEach(TrainingBodyRegion.allCases.filter { $0 != .other }) { value in
                    chip(TrainingDisplayNames.region(value), on: region == value) { region = region == value ? nil : value }
                }
            }
            card(String(localized: "Muscle"), icon: "circle.hexagongrid") {
                chip(String(localized: "Any"), on: muscle == nil) { muscle = nil }
                ForEach(TrainingMuscleCatalog.all) { item in
                    chip(TrainingDisplayNames.muscle(item.id), on: muscle == item.id) {
                        muscle = muscle == item.id ? nil : item.id
                    }
                }
            }
            card(String(localized: "Tracked as"), icon: "list.number") {
                chip(String(localized: "Any"), on: measurement == nil) { measurement = nil }
                ForEach(TrainingMeasurementMode.allCases, id: \.rawValue) { value in
                    chip(TrainingDisplayNames.measurement(value), on: measurement == value) {
                        measurement = measurement == value ? nil : value
                    }
                }
            }
            card(String(localized: "Equipment"), icon: "dumbbell") {
                chip(String(localized: "Any"), on: equipment == "all") { equipment = "all" }
                if hasOwnEquipment {
                    chip(String(localized: "My equipment"), on: equipment == "available") { equipment = "available" }
                }
                ForEach(equipmentOptions, id: \.self) { value in
                    chip(TrainingDisplayNames.equipment(value), on: equipment == value) {
                        equipment = equipment == value ? "all" : value
                    }
                }
            }
            if active {
                Button("Clear filters") {
                    region = nil; muscle = nil; measurement = nil; equipment = "all"; favoritesOnly = false
                }
                .buttonStyle(KernButtonStyle(kind: .secondary, tint: Statement.energy))
            }
        }
    }

    private func card<Content: View>(_ title: String, icon: String, @ViewBuilder _ chips: () -> Content) -> some View {
        let built = chips()
        return StatementCard {
            KernEyebrow(text: title, icon: icon, tint: Statement.energy)
            KernFlow(spacing: 6) { built }.padding(.top, 10)
        }
    }

    private func chip(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { KernFocusChip(title: title, on: on, tint: Statement.energy) }
            .buttonStyle(.kernPlain)
            .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - Find by muscle

/// Find exercises by tapping a muscle on the body, as the original picker: the tapped group is lit on both
/// figures and listed with its exercise count; the exercises that target it come first, then the ones that also
/// train it. Tapping the group again, or "Clear", shows the whole body again.
struct KernMuscleFinder: View {
    let exercises: [TrainingExercise]
    let mode: ExerciseLibraryMode
    let favorites: Set<String>
    let onPick: ((TrainingExercise) -> Void)?
    let onOpen: (TrainingExercise) -> Void
    /// A group chosen when the page opens (the debug page's shot).
    var start: ExerciseMuscleGroup? = nil
    @State private var selection: ExerciseMuscleGroup?
    @State private var query = ""
    @State private var counts: [ExerciseMuscleGroup: Int] = [:]
    @AppStorage("training.muscleMap.figure") private var figureRaw = BodyGender.male.rawValue

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                StatementHeader(title: String(localized: "Find by muscle"),
                                subtitle: selection.map { String(localized: "Exercises for \($0.title)") }
                                    ?? String(localized: "Choose a muscle to see the exercises that train it"))
                    .padding(.bottom, 14)
                StatementCard(lifted: true) {
                    HStack(spacing: 10) {
                        figure(.front)
                        figure(.back)
                    }
                    .frame(height: 300)
                    .frame(maxWidth: .infinity)
                    ScrollViewReader { proxy in
                        ScrollView(.horizontal) {
                            HStack(spacing: 6) {
                                ForEach(ExerciseMuscleGroup.allCases) { group in
                                    Button { toggle(group) } label: {
                                        KernFocusChip(title: "\(group.title) \(counts[group] ?? 0)",
                                                      on: selection == group, tint: Statement.energy)
                                    }
                                    .buttonStyle(.kernPlain)
                                    .id(group)
                                }
                            }
                        }
                        .scrollIndicators(.hidden)
                        .onChange(of: selection) { _, value in
                            if let value { withAnimation { proxy.scrollTo(value, anchor: .center) } }
                        }
                    }
                    .padding(.top, 12)
                }
                if let selection {
                    let matches = matching(selection)
                    HStack(spacing: 8) {
                        HStack(spacing: 6) {
                            Image(systemName: "magnifyingglass").font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Statement.dim)
                            TextField(String(localized: "Exercise or equipment"), text: $query)
                                .textInputAutocapitalization(.never).autocorrectionDisabled()
                                .font(.kern(.subheadline))
                        }
                        .padding(.horizontal, 12).frame(height: 38)
                        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous))
                        Button("Clear") { self.selection = nil }
                            .font(.kern(.footnote, .semibold)).foregroundStyle(Statement.energy)
                            .buttonStyle(.kernPlain).kernReach(8)
                    }
                    .padding(.top, 16)
                    if matches.primary.isEmpty && matches.secondary.isEmpty {
                        Text("No exercises match.").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                            .padding(.horizontal, 4).padding(.top, 14)
                    }
                    if !matches.primary.isEmpty {
                        rows(String(localized: "Main target"), matches.primary)
                    }
                    if !matches.secondary.isEmpty {
                        rows(String(localized: "Also trains"), matches.secondary)
                    }
                }
            }
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 48)
        }
        .scrollDismissesKeyboard(.immediately)
        .background(KernGround(strength: 0.7).ignoresSafeArea())
        .foregroundStyle(Statement.text)
        .tint(Statement.energy)
        .kernPage(String(localized: "Find by muscle"))
        .toolbarBackground(.hidden, for: .navigationBar)
        .environment(\.colorScheme, .dark)
        .task(id: exercises.count) {
            if selection == nil, let start { selection = start }
            // Every exercise is matched against every group once; keep that off the main thread.
            let all = exercises
            counts = await Task.detached(priority: .userInitiated) { ExerciseMuscleGroup.counts(all) }.value
        }
    }

    @ViewBuilder private func rows(_ title: String, _ items: [TrainingExercise]) -> some View {
        KernEyebrow(text: title, trailing: items.count.formatted(), icon: "figure.strengthtraining.traditional",
                    tint: Statement.energy)
            .padding(.horizontal, 4).padding(.top, 18).padding(.bottom, 8)
        let last = items.count - 1
        ForEach(Array(items.enumerated()), id: \.element.id) { index, exercise in
            // Equipment is left out here, as in the original: the muscle is already what narrowed the list.
            KernExerciseRow(exercise: exercise, subtitle: TrainingDisplayNames.muscle(exercise.primaryMuscleId),
                            isFavorite: favorites.contains(exercise.id), mode: mode,
                            onOpen: { onOpen(exercise) },
                            onAction: onPick.map { pick in { pick(exercise) } })
                .modifier(KernLibrarySlice(first: index == 0, last: index == last))
        }
    }

    private func figure(_ side: BodySide) -> some View {
        MuscleMap.BodyView(gender: BodyGender(rawValue: figureRaw) ?? .male, side: side,
                           style: TrainingMuscleMapAppearance.style)
            .selected(selection?.renderedMuscles ?? [])
            .showSubGroups()
            .onMuscleSelected { muscle, _ in
                if let group = ExerciseMuscleGroup.group(for: muscle) { toggle(group) }
            }
            .accessibilityLabel(Text(side == .front ? "Front of body" : "Back of body"))
    }

    private func toggle(_ group: ExerciseMuscleGroup) {
        withAnimation(.snappy) { selection = selection == group ? nil : group }
    }

    private func matching(_ group: ExerciseMuscleGroup) -> (primary: [TrainingExercise], secondary: [TrainingExercise]) {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var primary: [TrainingExercise] = [], secondary: [TrainingExercise] = []
        for exercise in exercises {
            guard needle.isEmpty
                    || exercise.title.localizedCaseInsensitiveContains(needle)
                    || exercise.equipmentIds.contains(where: {
                        TrainingDisplayNames.equipment($0).localizedCaseInsensitiveContains(needle) })
            else { continue }
            switch group.involvement(of: exercise) {
            case .primary: primary.append(exercise)
            case .secondary: secondary.append(exercise)
            case nil: break
            }
        }
        return (primary, secondary)
    }
}

// MARK: - The media card

/// Offers the optional animation pack where it is useful (the top of the library, an exercise without its
/// animation) and shows progress once started, as the original card. Hidden once the pack is installed, while the
/// provider is withdrawn or switched off, and (for the library's card) after the wearer hides it.
struct KernExerciseMediaCard: View {
    let dismissible: Bool
    @ObservedObject private var media = ExerciseMediaStore.shared
    @AppStorage("training.exerciseMedia.bannerDismissed") private var dismissed = false
    @State private var showingDisclosure = false

    var body: some View {
        if !media.isAvailable, !media.isDisabled, !(dismissible && dismissed) {
            StatementCard {
                HStack(alignment: .firstTextBaseline) {
                    KernEyebrow(text: String(localized: "Exercise animations"), icon: "figure.strengthtraining.traditional",
                                tint: Statement.energy)
                    if dismissible {
                        Button { dismissed = true } label: {
                            Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Statement.dim)
                        }
                        .buttonStyle(.kernPlain).kernReach()
                        .accessibilityLabel("Hide")
                    }
                }
                Group {
                    switch media.state {
                    case .downloading(let progress):
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Downloading").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                            KernBar(fraction: progress, color: Statement.energy)
                            Button("Cancel download") { media.cancel() }
                                .buttonStyle(KernButtonStyle(kind: .secondary, tint: Statement.text, compact: true))
                        }
                    case .installing:
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("Checking and installing").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        }
                    case .failed(let message):
                        VStack(alignment: .leading, spacing: 10) {
                            Text(message).font(.kern(.footnote)).foregroundStyle(Statement.heart)
                            downloadButton
                        }
                    default:
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Every exercise works without them. Download the optional pack once to see how each one is done.")
                                .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                                .fixedSize(horizontal: false, vertical: true)
                            downloadButton
                        }
                    }
                }
                .padding(.top, 8)
            }
            .sheet(isPresented: $showingDisclosure) {
                KernMediaDisclosure(provider: media.provider) {
                    showingDisclosure = false
                    media.download()
                }
            }
        }
    }

    private var downloadButton: some View {
        Button {
            showingDisclosure = true
        } label: {
            Label(media.canResumeDownload
                  ? String(localized: "Resume download")
                  : String(localized: "Download · \(ByteCountFormatter.string(fromByteCount: media.provider.approximateBytes, countStyle: .file))"),
                  systemImage: "arrow.down.circle")
        }
        .buttonStyle(KernButtonStyle(kind: .secondary, tint: Statement.energy, compact: true))
    }
}
