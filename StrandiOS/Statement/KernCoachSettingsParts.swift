import SwiftUI
import PhotosUI
import StrandDesign

// LOCAL PATCH 218 (not upstream): the Kern parts the coach's settings pages use on iOS.
// `KernChoiceSegment` stands in for the segmented `Picker`s of CoachSettingsView (reply length, proactive
// messages, coaching style, check-in timing); `KernModelSearchSheet` replaces `ModelSearchSheet` (a system
// List with a search bar) and `KernCoachIdentityEditor` replaces `CoachIdentityEditor` (Strand/Screens), both
// opened from CoachSettingsView on iOS. Same bindings, same store calls; macOS keeps the originals.

/// A segmented choice over any hashable value, drawn as Kern's segment across the card's width.
struct KernChoiceSegment<Value: Hashable>: View {
    let options: [(value: Value, label: String)]
    @Binding var selection: Value

    var body: some View {
        KernSegment(labels: options.map(\.label),
                    selection: Binding(get: { options.firstIndex { $0.value == selection } ?? 0 },
                                       set: { index in
                                           if options.indices.contains(index) { selection = options[index].value }
                                       }),
                    fill: true)
    }
}

/// `ModelSearchSheet` in Kern's parts: a search field, the typed id offered when nothing matches, and the
/// catalogue as rows with the current pick ticked. Picking (or using the typed id) sets the binding and closes.
struct KernModelSearchSheet: View {
    let models: [String]
    @Binding var selection: String
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var filtered: [String] {
        guard !query.isEmpty else { return models }
        let q = query.lowercased()
        return models.filter { $0.lowercased().contains(q) }
    }

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var offersTypedEntry: Bool {
        !trimmedQuery.isEmpty && !models.contains(trimmedQuery)
    }

    var body: some View {
        NavigationStack {
            StatementScreen {
                StatementHeader(title: String(localized: "Choose a model"), subtitle: "")
                StatementCard {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass").foregroundStyle(Statement.dim)
                        TextField("Search models", text: $query)
                            .font(.kern(.body))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .frame(minHeight: 44)
                    }
                }
                if offersTypedEntry {
                    StatementCard {
                        Button {
                            selection = trimmedQuery
                            dismiss()
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "square.and.pencil").foregroundStyle(Statement.accent)
                                Text("Use \"\(query)\"").font(.kern(.body)).foregroundStyle(Statement.text)
                                Spacer(minLength: 0)
                            }
                            .frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.kernPlain)
                    }
                }
                if !filtered.isEmpty {
                    StatementCard {
                        ForEach(Array(filtered.enumerated()), id: \.element) { index, candidate in
                            if index > 0 { StatementRule() }
                            Button {
                                selection = candidate
                                dismiss()
                            } label: {
                                HStack {
                                    Text(candidate).font(.kern(.body)).foregroundStyle(Statement.text).lineLimit(1)
                                    Spacer(minLength: 8)
                                    if candidate == selection {
                                        Image(systemName: "checkmark").foregroundStyle(Statement.accent)
                                            .accessibilityHidden(true)
                                    }
                                }
                                .frame(minHeight: 44).contentShape(Rectangle())
                            }
                            .buttonStyle(.kernPlain)
                            .accessibilityLabel(candidate == selection
                                                ? String(localized: "\(candidate), selected") : candidate)
                        }
                    }
                }
            }
            .kernPage(String(localized: "Choose a model"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.foregroundStyle(Statement.accent)
                }
            }
        }
        .presentationBackground(Statement.ground)
        .environment(\.colorScheme, .dark)
    }
}

/// `CoachIdentityEditor` in Kern's parts: the preview, the Svea / Marv presets, the name, the picture (symbols,
/// an uploaded photo, removing it) and the tone. Same `CoachIdentityStore` calls as the original.
struct KernCoachIdentityEditor: View {
    @ObservedObject private var store = CoachIdentityStore.shared
    @State private var nameDraft: String = ""
    @State private var photoItem: PhotosPickerItem?

    private let columns = [GridItem(.adaptive(minimum: 52), spacing: 12)]

    var body: some View {
        StatementScreen {
            StatementHeader(title: String(localized: "Coach identity"), subtitle: "")
            VStack(spacing: 8) {
                CoachAvatarView(size: 88)
                Text(nameDraft.isEmpty ? store.identity.name : nameDraft)
                    .font(.kern(.title2, .semibold)).foregroundStyle(Statement.text)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)

            StatementSectionLabel(text: String(localized: "Start from a coach"))
            StatementCard {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Svea and Marv are two ready-made coaches: a name, a picture and a tone. Pick one, then change anything you like.")
                        .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 10) {
                        presetButton(.svea, label: "Svea")
                        presetButton(.marv, label: "Marv")
                    }
                }
            }

            StatementSectionLabel(text: String(localized: "Name"))
            StatementCard {
                TextField("Coach name", text: $nameDraft)
                    .font(.kern(.body))
                    .frame(minHeight: 44)
                    .onChangeCompat(of: nameDraft) { store.setName($0) }
                    .accessibilityLabel("Coach name")
            }

            StatementSectionLabel(text: String(localized: "Picture"))
            StatementCard {
                VStack(alignment: .leading, spacing: 12) {
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(CoachAvatar.presetSymbols, id: \.self) { symbolTile($0) }
                    }
                    StatementRule()
                    HStack(spacing: 10) {
                        PhotosPicker(selection: $photoItem, matching: .images) {
                            Label("Upload a photo", systemImage: "photo.on.rectangle")
                                .font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.accent)
                        }
                        Spacer(minLength: 8)
                        if case .photo = store.identity.avatar {
                            Button {
                                store.setPreset(symbol: "person.crop.circle.fill")
                            } label: {
                                Text("Remove photo").font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                            }
                            .buttonStyle(.kernPlain)
                        }
                    }
                    .frame(minHeight: 36)
                    Text("Your photo stays on \(Platform.deviceNounPhrase). The coach is never shown your picture, only its name and tone reach your provider.")
                        .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            StatementSectionLabel(text: String(localized: "Tone"))
            StatementCard {
                VStack(alignment: .leading, spacing: 8) {
                    KernChoiceSegment(options: CoachVoice.allCases.map { (value: $0, label: String(localized: String.LocalizationValue($0.label))) },
                                      selection: Binding(get: { store.identity.voice }, set: { store.setVoice($0) }))
                        .accessibilityLabel("Coach tone")
                    Text("A light lean in how the coach phrases things, on top of its coaching style. It never changes what the coach decides.")
                        .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .kernPage(String(localized: "Coach identity"))
        .onAppear { nameDraft = store.identity.name }
        .onDisappear { store.setName(nameDraft) }
        .onChangeCompat(of: photoItem) { item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    store.setPhoto(data)
                }
            }
        }
    }

    private func presetButton(_ preset: CoachIdentity, label: LocalizedStringKey) -> some View {
        Button {
            store.applyPreset(preset)
            nameDraft = preset.name
        } label: {
            HStack(spacing: 8) {
                CoachAvatarView(size: 30, identity: preset)
                Text(label).font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.text)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .frame(maxWidth: .infinity)
            .background(Statement.raised, in: RoundedRectangle(cornerRadius: KernRadius.small, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.kernPlain)
        .accessibilityLabel(Text("Use the") + Text(" ") + Text(label) + Text(" ") + Text("preset"))   // LOCAL PATCH 221: `label` is a key, not a string
    }

    private func symbolTile(_ symbol: String) -> some View {
        let selected: Bool = {
            if case .preset(let s) = store.identity.avatar { return s == symbol }
            return false
        }()
        return Button {
            store.setPreset(symbol: symbol)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(selected ? Statement.ground : Statement.accent)
                .frame(width: 52, height: 52)
                .background(selected ? Statement.accent : Statement.accent.opacity(0.14), in: Circle())
        }
        .buttonStyle(.kernPlain)
        // LOCAL PATCH 221: nine tiles all read "Avatar option"; name the picture.
        .accessibilityLabel(Text("Picture: \(symbol.replacingOccurrences(of: ".fill", with: "").replacingOccurrences(of: ".", with: " "))"))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}
