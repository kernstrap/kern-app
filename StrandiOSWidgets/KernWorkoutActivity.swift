import WidgetKit
import SwiftUI
import ActivityKit
import AppIntents

// LOCAL PATCH 91 (not upstream): the running cardio workout on the Lock Screen and in the Dynamic Island,
// in Kern's look. Clock in energy orange, the sport and two round buttons on top, four figures below:
// distance, steps (speed for a cycle), average pace (kcal for a cycle) and heart rate. The clock is
// counted by the system, so it runs while Kern sleeps.

// LOCAL PATCH 198: `KernActivityColor` moved to StrandiOSShared/KernStrengthActivity.swift, so the app can draw it too.

enum KernWorkoutFormat {
    static func clock(_ seconds: Int) -> String {
        let s = max(0, seconds)
        return s >= 3_600
            ? String(format: "%d:%02d:%02d", s / 3_600, (s % 3_600) / 60, s % 60)
            : String(format: "%d:%02d", s / 60, s % 60)
    }

    static func distance(_ meters: Double?) -> String {
        guard let meters, meters > 0 else { return "–" }
        if meters < 1_000 { return "\(Int(meters.rounded())) m" }
        return String(format: "%.2f km", meters / 1_000)
    }

    static func pace(_ secondsPerKm: Double?) -> String {
        guard let p = secondsPerKm, p.isFinite, p > 0, p < 3_600 else { return "–" }
        let s = Int(p.rounded())
        return "\(s / 60)'\(String(format: "%02d", s % 60))\""
    }

    static func whole(_ value: Int?) -> String {
        value.map { $0.formatted(.number) } ?? "–"
    }

    /// The four figures under the clock, as (value, label).
    static func stats(_ workout: NOOPActivityAttributes.Workout, bpm: Int?) -> [(String, String)] {
        var out: [(String, String)] = [(distance(workout.distanceM), "Distance")]
        if let speed = workout.speedKmh {
            out.append((String(format: "%.1f", speed), "km/h"))
            out.append((whole(workout.kcal), "kcal"))
        } else if workout.steps != nil {
            out.append((whole(workout.steps), "Steps"))
            out.append((pace(workout.paceSecPerKm), "Pace"))
        } else {
            out.append((pace(workout.paceSecPerKm), "Pace"))
            out.append((whole(workout.kcal), "kcal"))
        }
        out.append((bpm.map(String.init) ?? "–", "BPM"))
        return out
    }
}

/// The elapsed time: counted by the system while running, frozen while paused.
struct KernWorkoutClock: View {
    let workout: NOOPActivityAttributes.Workout
    let size: CGFloat

    var body: some View {
        Group {
            if let paused = workout.pausedElapsedSeconds {
                Text(KernWorkoutFormat.clock(paused))
            } else {
                Text(timerInterval: workout.elapsedAnchor...Date.distantFuture, countsDown: false)
            }
        }
        .font(.system(size: size, weight: .semibold))
        .monospacedDigit()
        .foregroundStyle(workout.pausedElapsedSeconds == nil ? KernActivityColor.energy : KernActivityColor.dim)
    }
}

/// Pause/Resume and the two-tap End, as round buttons.
struct KernWorkoutButtons: View {
    let workout: NOOPActivityAttributes.Workout
    var diameter: CGFloat = 42

    private var isPaused: Bool { workout.pausedElapsedSeconds != nil }
    private var armed: Bool { workout.endArmed == true }

    var body: some View {
        HStack(spacing: 8) {
            Button(intent: ToggleWorkoutPauseIntent()) {
                Image(systemName: isPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: diameter * 0.38, weight: .bold))
                    .foregroundStyle(KernActivityColor.energy)
                    .frame(width: diameter, height: diameter)
                    .background(KernActivityColor.energy.opacity(0.25), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isPaused ? "Resume" : "Pause")
            Button(intent: EndWorkoutFromLockScreenIntent()) {
                Group {
                    if armed {
                        Text("Tap to end")
                            .font(.system(size: 13, weight: .bold))
                            .padding(.horizontal, 12)
                            .frame(height: diameter)
                            .foregroundStyle(.white)
                            .background(KernActivityColor.heart, in: Capsule())
                    } else {
                        Image(systemName: "stop.fill")
                            .font(.system(size: diameter * 0.36, weight: .bold))
                            .foregroundStyle(KernActivityColor.heart)
                            .frame(width: diameter, height: diameter)
                            .background(KernActivityColor.heart.opacity(0.25), in: Circle())
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(armed ? "Tap again to end the workout" : "End")
        }
    }
}

struct KernWorkoutStats: View {
    let workout: NOOPActivityAttributes.Workout
    let bpm: Int?
    var valueSize: CGFloat = 16

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            let stats = KernWorkoutFormat.stats(workout, bpm: bpm)
            ForEach(Array(stats.enumerated()), id: \.offset) { index, stat in
                VStack(alignment: .leading, spacing: 1) {
                    Text(stat.0)
                        .font(.system(size: valueSize, weight: .semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .foregroundStyle(index == stats.count - 1 ? KernActivityColor.heart : KernActivityColor.text)
                    Text(stat.1).font(.system(size: 11)).foregroundStyle(KernActivityColor.dim)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// Lock Screen banner.
struct KernWorkoutBanner: View {
    let workout: NOOPActivityAttributes.Workout
    let bpm: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: WorkoutActivityLink.symbol(for: workout))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.black)
                    .frame(width: 28, height: 28)
                    .background(KernActivityColor.energy, in: Circle())
                Text(workout.title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(KernActivityColor.text)
                    .lineLimit(1)
                Spacer(minLength: 4)
                KernWorkoutButtons(workout: workout)
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                KernWorkoutClock(workout: workout, size: 34)
                if workout.pausedElapsedSeconds != nil {
                    Text("Paused").font(.system(size: 13, weight: .semibold)).foregroundStyle(KernActivityColor.dim)
                }
            }
            KernWorkoutStats(workout: workout, bpm: bpm)
        }
    }
}

enum KernWorkoutIsland {
    static func island(_ workout: NOOPActivityAttributes.Workout, bpm: Int?) -> DynamicIsland {
        DynamicIsland {
            DynamicIslandExpandedRegion(.leading) {
                Label {
                    Text(workout.title).lineLimit(1)
                } icon: {
                    Image(systemName: WorkoutActivityLink.symbol(for: workout))
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(KernActivityColor.energy)
            }
            DynamicIslandExpandedRegion(.trailing) {
                Label(bpm.map(String.init) ?? "–", systemImage: "heart.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(KernActivityColor.heart)
            }
            DynamicIslandExpandedRegion(.bottom) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        KernWorkoutClock(workout: workout, size: 30)
                        Spacer()
                        KernWorkoutButtons(workout: workout, diameter: 38)
                    }
                    KernWorkoutStats(workout: workout, bpm: bpm, valueSize: 15)
                }
            }
        } compactLeading: {
            Image(systemName: workout.pausedElapsedSeconds == nil ? WorkoutActivityLink.symbol(for: workout) : "pause.fill")
                .foregroundStyle(workout.pausedElapsedSeconds == nil ? KernActivityColor.energy : KernActivityColor.dim)
        } compactTrailing: {
            KernWorkoutClock(workout: workout, size: 14)
                .frame(maxWidth: 56)
        } minimal: {
            Image(systemName: WorkoutActivityLink.symbol(for: workout))
                .foregroundStyle(KernActivityColor.energy)
        }
        .widgetURL(WorkoutActivityLink.url)
    }
}
