import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandCore
import StrandTraining
import WhoopProtocol

// LOCAL PATCH 110 (not upstream): Training settings in Kern's look. The same stored settings and calls as
// SettingsView's trainingCard and guidedTrainingCard: set effort, session rating (refreshing the rating
// reminders), weight unit and step, sets for a new exercise, rest times, what happens when a timer ends,
// the strap double-tap, workout view and exercise media, offline media and equipment, keeping the screen
// on, guided training, activity detection with walks, how often and notifications, and the donation page.

struct KernTrainingSettingsView: View {
    // LOCAL PATCH (Kern 1.1.5): read, not watched. It publishes with every heartbeat and nothing here shows that (KernWatch).
    private var model: AppModel { KernWatched.model }
    @EnvironmentObject private var profile: ProfileStore

    @AppStorage(TrainingPreferences.effortKey) private var effortRaw = TrainingEffortPreference.rpe.rawValue
    @AppStorage(TrainingPreferences.sessionRatingPromptKey) private var ratingPromptRaw = SessionRatingPrompt.whenUseful.rawValue
    @AppStorage(TrainingPreferences.defaultRestKey) private var restSeconds = TrainingPreferences.defaultRestSeconds
    @AppStorage(TrainingPreferences.warmupRestKey) private var warmupRestSeconds = TrainingPreferences.defaultWarmupRestSeconds
    @AppStorage(TrainingPreferences.restPauseKey) private var restPauseSeconds = TrainingPreferences.defaultRestPauseSeconds
    @AppStorage(TrainingPreferences.weightIncrementKey) private var weightIncrement = TrainingPreferences.defaultWeightIncrementKg
    @AppStorage(TrainingPreferences.imperialWeightIncrementKey) private var imperialWeightIncrement = TrainingPreferences.defaultImperialWeightIncrementKg
    @AppStorage(TrainingPreferences.weightUnitKey) private var weightUnitRaw = TrainingWeightUnit.kilograms.rawValue
    @AppStorage(TrainingPreferences.mediaPresentationKey) private var mediaRaw = TrainingMediaPresentation.large.rawValue
    @AppStorage(TrainingPreferences.soundKey) private var sound = true
    @AppStorage(TrainingPreferences.hapticsKey) private var haptics = true
    @AppStorage(TrainingPreferences.timerFeedbackKey) private var timerFeedback = true
    @AppStorage(TrainingPreferences.strapDoubleTapKey) private var strapDoubleTap = true
    @AppStorage(StrengthMotionRecorder.enabledKey) private var recordStrengthMotion = true   // LOCAL PATCH 205
    @AppStorage(HapticPrefs.liftRest) private var strapRestBuzz = true
    @AppStorage(TrainingPreferences.activeLayoutKey) private var layoutRaw = "list"
    @AppStorage(TrainingPreferences.newExerciseSetsKey) private var newExerciseSets = TrainingPreferences.defaultNewExerciseSets
    @AppStorage("workoutKeepScreenOn") private var keepScreenOn = false
    @AppStorage(LiveSessionPrefs.betaKey) private var guidedTraining = true
    @AppStorage(PuffinExperiment.autoDetectWorkoutsKey) private var detectActivities = false
    @AppStorage(ActivitySuggestions.walksKey) private var detectWalks = true
    @AppStorage(ActivitySuggestions.levelKey) private var activityLevelRaw = ActivityCandidates.Level.balanced.rawValue
    @AppStorage(ActivitySuggestions.notificationsKey) private var activityNotifications = true
    @AppStorage("selectedWhoopModel") private var selectedWhoopModelRaw = WhoopModel.whoop4.rawValue


    private var weightUnit: TrainingWeightUnit { TrainingWeightUnit(rawValue: weightUnitRaw) ?? .kilograms }
    private var weightStep: Binding<Double> { weightUnit == .pounds ? $imperialWeightIncrement : $weightIncrement }

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Training settings", subtitle: "")   // LOCAL PATCH 184
            StatementSectionLabel(text: "Logging sets")
            StatementCard {
                picker(String(localized: "Set effort"), $effortRaw) {
                    Text("Off").tag(TrainingEffortPreference.off.rawValue)
                    Text("RIR").tag(TrainingEffortPreference.rir.rawValue)
                    Text("RPE").tag(TrainingEffortPreference.rpe.rawValue)
                }
                note("RIR counts the repetitions left in reserve; RPE rates the set from 1 to 10. Off hides it and keeps ratings already logged.")
                StatementRule()
                picker(String(localized: "Session rating"), $ratingPromptRaw) {
                    Text("Off").tag(SessionRatingPrompt.off.rawValue)
                    Text("When useful").tag(SessionRatingPrompt.whenUseful.rawValue)
                    Text("Always").tag(SessionRatingPrompt.always.rawValue)
                }
                .onChange(of: ratingPromptRaw) { _, _ in Task { await model.repo.refreshSessionRatingReminders() } }
                note("A rating helps the load estimate when heart rate misses muscular effort. \u{201C}When useful\u{201D} asks after strength, swimming and other hard sessions.")
                StatementRule()
                picker(String(localized: "Weight unit"), $weightUnitRaw) {
                    ForEach(TrainingWeightUnit.allCases) { unit in Text(unit.label).tag(unit.rawValue) }
                }
                note("Weights stay saved in kilograms, so switching never rewrites a workout.")
                StatementRule()
                picker(String(localized: "Weight step"), weightStep) {
                    ForEach(weightUnit == .pounds ? TrainingPreferences.imperialWeightIncrementChoicesKg
                                                  : TrainingPreferences.weightIncrementChoices, id: \.self) { value in
                        Text(TrainingPreferences.formattedWeight(value, unit: weightUnit)).tag(value)
                    }
                }
                note("For the − and + buttons on dumbbells, machines and cables. Barbells step by two of the smallest plates in the plate calculator.")
                StatementRule()
                stepper(String(localized: "Sets for a new exercise"), "\(newExerciseSets)", $newExerciseSets, 1...6, 1)
            }

            StatementSectionLabel(text: "Rest times")
            StatementCard {
                stepper(String(localized: "Default rest"), seconds(restSeconds), $restSeconds, 0...600, 15)
                StatementRule()
                stepper(String(localized: "Warm-up rest"), seconds(warmupRestSeconds), $warmupRestSeconds, 0...300, 15)
                StatementRule()
                stepper(String(localized: "Rest-pause"), seconds(restPauseSeconds), $restPauseSeconds, 5...60, 5)
            }

            StatementSectionLabel(text: "When a timer ends")
            StatementCard {
                toggle(String(localized: "Show a notification"), $timerFeedback)
                StatementRule()
                toggle(String(localized: "Play a sound"), $sound).disabled(!timerFeedback).opacity(timerFeedback ? 1 : 0.5)
                StatementRule()
                toggle(String(localized: "Vibration"), $haptics)
                StatementRule()
                toggle(String(localized: "Buzz the strap 5 seconds early"), $strapRestBuzz)
                StatementRule()
                link(String(localized: "Lock Screen display"), String(localized: "Sets and rest countdown, under Notifications"), .notifications)
            }
            footnote("With the workout open, a timer ends with the sound only. Minimised, the notification shows as usual. Vibration also confirms each finished set.")

            StatementSectionLabel(text: "Strap")
            StatementCard {
                toggle(String(localized: "Double-tap completes a set"), $strapDoubleTap)
                // LOCAL PATCH 205, check 7: off means the motion stream is never asked for.
                StatementRule()
                toggle(String(localized: "Record wrist motion during strength workouts"), $recordStrengthMotion)
                note("Gen 5 only. The strap streams motion while a live strength workout runs, for counting reps later; it stops when the workout ends, after 3 hours, or below 10% battery.")
                // LOCAL PATCH 227: sharing goes to Kern's server, only in a build that carries a share key. It replaces
                // "Help teach the app" (sport recordings to the NOOP Forge relay), which is no longer offered.
                if KernStrengthSharing.available {
                    StatementRule()
                    link(String(localized: "Share strength workouts"), String(localized: "Send your lifts so Kern can learn to count reps"), .strengthSharing)
                }
            }
            footnote("During strength training a double-tap on the strap logs the next prepared set, and one buzz confirms it. A quick second tap is ignored.")

            StatementSectionLabel(text: "During a workout")
            StatementCard {
                picker(String(localized: "Workout view"), $layoutRaw) {
                    Text("Focus").tag("focus"); Text("List").tag("list"); Text("Compact").tag("compact")
                }
                StatementRule()
                picker(String(localized: "Exercise media"), $mediaRaw) {
                    Text("Large").tag(TrainingMediaPresentation.large.rawValue)
                    Text("Small").tag(TrainingMediaPresentation.small.rawValue)
                    Text("Hidden").tag(TrainingMediaPresentation.hidden.rawValue)
                }
                StatementRule()
                link(String(localized: "Offline exercise media"), String(localized: "Manage what is kept for offline use"), .original(.exerciseMedia))
                StatementRule()
                link(String(localized: "Available equipment"), String(localized: "The equipment you have"), .original(.equipment))
                StatementRule()
                toggle(String(localized: "Keep the screen on"), $keepScreenOn)
                note("Only while a workout records. Uses more battery and leaves the unlocked screen visible.")
            }

            StatementSectionLabel(text: "Guided training")
            StatementCard {
                toggle(String(localized: "Guided training"), $guidedTraining)
                note("A start button on Home, in Coach and in More. During the session the strap buzzes only when you leave your heart-rate range. Beta.")
            }

            StatementSectionLabel(text: "Finding activities")
            StatementCard {
                toggle(String(localized: "Detect activities"), $detectActivities)
                    .onChange(of: detectActivities) { _, on in
                        guard on else { return }
                        ActivitySuggestionNotifier.requestAuthorization()
                        Task { await model.repo.refreshActivitySuggestions(hrMax: profile.maxHeartRate.wholeBpm) }
                    }
                note("After a sync Kern looks for walks and stretches of raised heart rate and asks what they were. Nothing is saved until you answer; times that already have a workout are skipped. Beta.")
                if detectActivities {
                    let noSteps = !model.kernStrapIsFiveMG(stored: selectedWhoopModelRaw)   // LOCAL PATCH 193
                    StatementRule()
                    toggle(String(localized: "Detect walks"), noSteps ? .constant(false) : $detectWalks)
                        .disabled(noSteps).opacity(noSteps ? 0.5 : 1)
                    if noSteps { note("This strap does not count steps.") }
                    StatementRule()
                    picker(String(localized: "How often to ask"), $activityLevelRaw) {
                        Text("Detect more").tag(ActivityCandidates.Level.more.rawValue)
                        Text("Balanced").tag(ActivityCandidates.Level.balanced.rawValue)
                        Text("Only clear ones").tag(ActivityCandidates.Level.onlyClear.rawValue)
                    }
                    StatementRule()
                    toggle(String(localized: "Notify me"), $activityNotifications)
                    note("At most two a day, never at night.")
                }
            }
            footnote("Body weight, distance and temperature units are under Units and language.")
        }
        .kernPage("Training settings")   // LOCAL PATCH 184: one page title, in the page
    }

    // MARK: Pieces

    private func seconds(_ s: Int) -> String { String(localized: "\(s) s") }

    private func note(_ text: String) -> some View {
        Text(text).font(.kern(.footnote)).foregroundStyle(Statement.dim)
            .fixedSize(horizontal: false, vertical: true).padding(.bottom, 8)
    }

    private func footnote(_ text: String) -> some View {
        Text(text).font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 16)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func toggle(_ title: String, _ isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) { Text(title).font(.kern(.body)).foregroundStyle(Statement.text) }
            .tint(Statement.good).frame(minHeight: 48)
    }

    private func picker<V: Hashable, C: View>(_ title: String, _ selection: Binding<V>,
                                               @ViewBuilder _ options: () -> C) -> some View {
        HStack {
            Text(title).font(.kern(.body)).foregroundStyle(Statement.text)
            Spacer(minLength: 8)
            Picker(title, selection: selection, content: options).labelsHidden().pickerStyle(.menu).tint(Statement.dim)
        }
        .frame(minHeight: 48)
    }

    private func stepper(_ title: String, _ value: String, _ binding: Binding<Int>, _ range: ClosedRange<Int>,
                         _ step: Int) -> some View {
        Stepper(value: binding, in: range, step: step) {
            HStack {
                Text(title).font(.kern(.body)).foregroundStyle(Statement.text)
                Spacer()
                Text(value).font(.kern(.body).monospacedDigit()).foregroundStyle(Statement.dim)
            }
        }
        .frame(minHeight: 48)
    }

    /// LOCAL PATCH 193: by value, as every settings page.
    private func link(_ title: String, _ detail: String, _ route: KernSettingsRoute) -> some View {
        KernSettingsLink(route, title, detail: detail)
    }
}
