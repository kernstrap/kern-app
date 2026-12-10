#if os(iOS)
import SwiftUI
import AppIntents

// LOCAL PATCH 198 (not upstream): a running strength session on the Lock Screen and in the Dynamic Island, in
// Kern's look: the exercise and the set up next, its weight and reps, the rest counting down as a bar, and
// −15, +15, Skip and Set done as buttons. The buttons are the original app's intents
// (`CompleteStrengthSetIntent`, `AdjustStrengthRestIntent`), which name the exact set and the exact rest they
// were drawn for, so a late tap cannot touch a newer one. Here, in the shared folder, rather than with the
// widgets, so that a Debug page in the app can draw the same banner for a screenshot.

/// Kern's colours for what the system draws outside the app, where `Statement` is not compiled.
/// LOCAL PATCH 198: moved here from `KernWorkoutActivity.swift` (patch 91) so the app can draw it too; `charge`
/// and `track` added.
enum KernActivityColor {
    private static func pair(_ light: (Double, Double, Double), _ dark: (Double, Double, Double)) -> Color {
        Color(UIColor { trait in
            let c = trait.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: c.0 / 255, green: c.1 / 255, blue: c.2 / 255, alpha: 1)
        })
    }
    static let energy = pair((255, 112, 20), (255, 149, 40))
    static let heart = pair((255, 45, 85), (255, 69, 96))
    static let dim = pair((107, 107, 115), (152, 152, 159))
    static let text = pair((17, 17, 20), (245, 245, 247))
    static let ground = pair((255, 255, 255), (28, 28, 30))
    static let charge = pair((36, 170, 92), (52, 211, 153))
    static let track = pair((229, 229, 234), (58, 64, 73))
}

extension NOOPActivityAttributes.Workout {
    /// LOCAL PATCH 268: past its end a rest is over, also when Kern was asleep and could not say so. The banner is
    /// marked stale a second after the rest's end (`LiveActivityController.updateWorkout`), which makes iOS draw it
    /// again; this drops the rest from that drawing, so the bar, its countdown and −15 / +15 / Skip go away and the
    /// next set's Set done takes the row.
    func restSettled(now: Date = Date()) -> Self {
        guard let end = restEndsAt, end <= now else { return self }
        var copy = self
        copy.restEndsAt = nil
        copy.restStartedAt = nil
        return copy
    }
}

/// The elapsed time of a strength session: counted by the system while it runs, frozen while paused.
struct KernStrengthClock: View {
    let workout: NOOPActivityAttributes.Workout

    var body: some View {
        if let paused = workout.pausedElapsedSeconds {
            Text(Self.clock(paused))
        } else {
            Text(timerInterval: workout.elapsedAnchor...Date.distantFuture, countsDown: false)
        }
    }

    static func clock(_ seconds: Int) -> String {
        let s = max(0, seconds)
        return s >= 3_600 ? String(format: "%d:%02d:%02d", s / 3_600, (s % 3_600) / 60, s % 60)
            : String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// The rest as a bar that empties, and the time left beside it; both counted by the system.
struct KernStrengthRest: View {
    let end: Date
    let start: Date?

    var body: some View {
        let from = min(start ?? end.addingTimeInterval(-120), end.addingTimeInterval(-1))
        HStack(spacing: 10) {
            ProgressView(timerInterval: from...end, countsDown: true) { EmptyView() } currentValueLabel: { EmptyView() }
                .progressViewStyle(.linear)
                .tint(KernActivityColor.charge)
            Text(timerInterval: from...end, countsDown: true)
                .font(.system(size: 13, weight: .semibold)).monospacedDigit()
                .foregroundStyle(KernActivityColor.dim)
                .frame(width: 44, alignment: .trailing)
        }
    }
}

/// −15, +15 and Skip while a rest runs, and Set done for the set up next.
struct KernStrengthButtons: View {
    let workout: NOOPActivityAttributes.Workout
    var height: CGFloat = 40

    var body: some View {
        if workout.pausedElapsedSeconds == nil, let session = workout.strengthSessionId {
            HStack(spacing: 6) {
                if let end = workout.restEndsAt {
                    rest("−15", "Fifteen seconds less rest", session: session, end: end, seconds: -15)
                    rest("+15", "Fifteen seconds more rest", session: session, end: end, seconds: 15)
                    rest("Skip", "Skip the rest", session: session, end: end, seconds: 0)
                }
                if let next = workout.nextSet, next.canComplete {
                    Button(intent: CompleteStrengthSetIntent(sessionId: session, setId: next.id)) {
                        Text("Set done").font(.system(size: 14, weight: .semibold))
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .padding(.horizontal, 14)
                            .frame(minWidth: 96, maxWidth: workout.restEndsAt == nil ? .infinity : nil, minHeight: height)
                            .foregroundStyle(Color.black)
                            .background(KernActivityColor.text, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func rest(_ title: String, _ label: String, session: String, end: Date, seconds: Int) -> some View {
        Button(intent: AdjustStrengthRestIntent(sessionId: session, expectedEnd: Int(end.timeIntervalSince1970),
                                                seconds: seconds, restSetId: workout.restSetId)) {   // LOCAL PATCH 268
            Text(title).font(.system(size: 14, weight: .semibold)).monospacedDigit()
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: height)
                .foregroundStyle(KernActivityColor.text)
                .background(Color.white.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// The Lock Screen banner.
struct KernStrengthBanner: View {
    let workout: NOOPActivityAttributes.Workout
    let bpm: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("Kern · \(workout.title)").foregroundStyle(KernActivityColor.energy).lineLimit(1)
                Spacer(minLength: 6)
                KernStrengthClock(workout: workout).monospacedDigit().foregroundStyle(KernActivityColor.dim)
                    .frame(maxWidth: 64, alignment: .trailing)
                if let bpm {
                    Label("\(bpm)", systemImage: "heart.fill").labelStyle(.titleAndIcon)
                        .monospacedDigit().foregroundStyle(KernActivityColor.heart)
                }
            }
            .font(.system(size: 12, weight: .semibold))
            if let next = workout.nextSet {
                Text("\(next.exercise) · \(next.label.lowercased())")
                    .font(.system(size: 18, weight: .semibold)).foregroundStyle(KernActivityColor.text).lineLimit(1)
                Text(detail(next)).font(.system(size: 13)).foregroundStyle(KernActivityColor.dim).lineLimit(1)
            } else if (workout.setsTotal ?? 0) == 0 {
                // LOCAL PATCH 203: a freestyle session with nothing in it yet is not "every set ticked".
                Text("No exercises yet").font(.system(size: 18, weight: .semibold)).foregroundStyle(KernActivityColor.text)
                Text("Add one in Kern to start logging.").font(.system(size: 13)).foregroundStyle(KernActivityColor.dim)
            } else {
                Text("Every set is ticked").font(.system(size: 18, weight: .semibold)).foregroundStyle(KernActivityColor.text)
                Text("Finish in Kern to save the session.").font(.system(size: 13)).foregroundStyle(KernActivityColor.dim)
            }
            if workout.pausedElapsedSeconds != nil {
                Text("Paused").font(.system(size: 13, weight: .semibold)).foregroundStyle(KernActivityColor.dim)
            } else if let end = workout.restEndsAt {
                KernStrengthRest(end: end, start: workout.restStartedAt).padding(.top, 2)
            }
            KernStrengthButtons(workout: workout).padding(.top, 2)
            if let notice = workout.notice {
                Label { Text(verbatim: notice) } icon: { Image(systemName: "hand.tap") }
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(KernActivityColor.energy).lineLimit(2)
            }
        }
    }

    private func detail(_ next: NOOPActivityAttributes.Workout.NextSet) -> String {
        var parts: [String] = []
        if let target = next.target { parts.append(target) }
        if let done = workout.setsDone, let total = workout.setsTotal { parts.append("\(done) of \(total) sets") }
        return parts.isEmpty ? next.heading : parts.joined(separator: " · ")
    }
}

/// The Dynamic Island's parts for a strength session, used by the widget's `DynamicIsland` builder.
enum KernStrengthIslandParts {
    /// "Bench press 3", short enough for the leading corner.
    static func setLine(_ workout: NOOPActivityAttributes.Workout) -> String {
        guard let next = workout.nextSet else { return workout.title }
        return "\(next.exercise) · \(next.label.lowercased())"
    }
}
#endif
