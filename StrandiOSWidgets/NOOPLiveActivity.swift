import WidgetKit
import SwiftUI
import ActivityKit
import StrandDesign

/// Live Activity shown on the Lock Screen and in the Dynamic Island: the running workout while a session is
/// live, otherwise the plain live-HR summary.
struct NOOPLiveActivity: Widget {
    /// The heart rate to draw: none once iOS has marked the banner stale. Each push is fresh for 30 s
    /// (`LiveActivityController.staleAfter`) and NOOP re-pushes a steady number well inside that, so a stale banner
    /// means the readings stopped (the strap off the wrist, or out of reach) even while NOOP itself is asleep and
    /// cannot say so: iOS redraws the banner at the stale date on its own.
    static func shownBpm(_ context: ActivityViewContext<NOOPActivityAttributes>) -> Int? {
        context.isStale ? nil : context.state.bpm
    }

    /// The phone's "New design (preview)" switch, mirrored into the app group by the app.
    static var forgeDesign: Bool {
        UserDefaults(suiteName: WatchScoreSnapshot.appGroupId)?.bool(forKey: WatchScoreSnapshot.forgeDesignKey) ?? false
    }

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: NOOPActivityAttributes.self) { context in
            Group {
                if let workout = context.state.workout, workout.kind == .cardio, Self.forgeDesign {
                    KernWorkoutBanner(workout: workout, bpm: NOOPLiveActivity.shownBpm(context))   // LOCAL PATCH 91
                } else if let workout = context.state.workout, workout.kind == .strength, Self.forgeDesign {
                    KernStrengthBanner(workout: workout.restSettled(), bpm: NOOPLiveActivity.shownBpm(context))   // LOCAL PATCH 198, 268
                } else if let workout = context.state.workout {
                    WorkoutActivityBanner(workout: workout, bpm: NOOPLiveActivity.shownBpm(context))
                } else {
                    LiveHeartRateBanner(context: context)
                }
            }
            .padding()
            .activityBackgroundTint(Self.forgeDesign
                                    ? (context.state.workout != nil ? KernActivityColor.ground : ForgeActivityColor.canvas)   // LOCAL PATCH 198: strength too
                                    : StrandPalette.surfaceBase)
            .activitySystemActionForegroundColor(StrandPalette.textPrimary)
            .widgetURL(context.state.workout == nil ? nil : WorkoutActivityLink.url)
        } dynamicIsland: { context in
            if let workout = context.state.workout, workout.kind == .cardio, Self.forgeDesign {
                return KernWorkoutIsland.island(workout, bpm: NOOPLiveActivity.shownBpm(context))   // LOCAL PATCH 91
            }
            if let workout = context.state.workout, workout.kind == .strength, Self.forgeDesign {
                return Self.kernStrengthIsland(workout.restSettled(), bpm: NOOPLiveActivity.shownBpm(context))   // LOCAL PATCH 198, 268
            }
            if let workout = context.state.workout {
                return workoutIsland(workout, bpm: NOOPLiveActivity.shownBpm(context))
            }
            return liveHeartRateIsland(context)
        }
    }

    /// LOCAL PATCH 198: a strength session in the Dynamic Island in Kern's look: the set up next, the heart rate,
    /// the rest as a bar and its buttons when opened; the rest's countdown (or the clock) when compact.
    static func kernStrengthIsland(_ workout: NOOPActivityAttributes.Workout, bpm: Int?) -> DynamicIsland {
        DynamicIsland {
            DynamicIslandExpandedRegion(.leading) {
                Label { Text(KernStrengthIslandParts.setLine(workout)).lineLimit(1) } icon: { Image(systemName: "dumbbell.fill") }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(KernActivityColor.energy)
            }
            DynamicIslandExpandedRegion(.trailing) {
                Label(bpm.map(String.init) ?? "–", systemImage: "heart.fill")
                    .font(.system(size: 14, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(KernActivityColor.heart)
            }
            DynamicIslandExpandedRegion(.bottom) {
                VStack(alignment: .leading, spacing: 8) {
                    if let target = workout.nextSet?.target {
                        Text(target).font(.system(size: 13)).foregroundStyle(KernActivityColor.dim).lineLimit(1)
                    }
                    if let end = workout.restEndsAt, workout.pausedElapsedSeconds == nil {
                        KernStrengthRest(end: end, start: workout.restStartedAt)
                    }
                    KernStrengthButtons(workout: workout, height: 36)
                }
            }
        } compactLeading: {
            Image(systemName: workout.pausedElapsedSeconds == nil ? "dumbbell.fill" : "pause.fill")
                .foregroundStyle(workout.pausedElapsedSeconds == nil ? KernActivityColor.energy : KernActivityColor.dim)
        } compactTrailing: {
            Group {
                if let end = workout.restEndsAt, workout.pausedElapsedSeconds == nil {
                    // LOCAL PATCH 268: stops at 0:00. `.timer` style counted up again past the end, so a rest
                    // that was over looked like one still running.
                    let from = min(workout.restStartedAt ?? end.addingTimeInterval(-120), end.addingTimeInterval(-1))
                    Text(timerInterval: from...end, countsDown: true).foregroundStyle(KernActivityColor.charge)
                } else {
                    KernStrengthClock(workout: workout).foregroundStyle(KernActivityColor.energy)
                }
            }
            .monospacedDigit()
            .frame(maxWidth: 56)
        } minimal: {
            Image(systemName: "dumbbell.fill").foregroundStyle(KernActivityColor.energy)
        }
        .widgetURL(WorkoutActivityLink.url)
    }

    private func workoutIsland(_ workout: NOOPActivityAttributes.Workout, bpm: Int?) -> DynamicIsland {
        DynamicIsland {
            DynamicIslandExpandedRegion(.leading) {
                WorkoutHeartRate(bpm: bpm, zone: workout.zone, compact: false)
            }
            DynamicIslandExpandedRegion(.trailing) {
                WorkoutSecondaryStat(workout: workout).font(.headline)
            }
            DynamicIslandExpandedRegion(.center) {
                Text(workout.nextSet?.exercise ?? workout.title)
                    .font(.caption).lineLimit(1).foregroundStyle(.secondary)
            }
            DynamicIslandExpandedRegion(.bottom) {
                VStack(spacing: 8) {
                    WorkoutClock(workout: workout, style: .large)
                    if workout.kind == .cardio { WorkoutActivityControls(workout: workout) }
                    if workout.kind == .strength { StrengthActivityControls(workout: workout) }
                }
            }
        } compactLeading: {
            Image(systemName: WorkoutActivityLink.symbol(for: workout))
                .foregroundStyle(NOOPLiveActivity.forgeDesign ? ForgeActivityColor.accent : StrandPalette.accent)
        } compactTrailing: {
            WorkoutClock(workout: workout, style: .compact)
        } minimal: {
            Image(systemName: WorkoutActivityLink.symbol(for: workout))
                .foregroundStyle(NOOPLiveActivity.forgeDesign ? ForgeActivityColor.accent : StrandPalette.accent)
        }
        .widgetURL(WorkoutActivityLink.url)
    }

    private func liveHeartRateIsland(_ context: ActivityViewContext<NOOPActivityAttributes>) -> DynamicIsland {
        DynamicIsland {
            DynamicIslandExpandedRegion(.leading) {
                Label("\(NOOPLiveActivity.shownBpm(context).map(String.init) ?? "–")", systemImage: "heart.fill")
                    .foregroundStyle(StrandPalette.statusCritical)
            }
            DynamicIslandExpandedRegion(.trailing) {
                // Charge + Effort (#446): one more stat alongside the leading live HR.
                HStack(spacing: 10) {
                    if let r = context.state.recovery {
                        statColumn(label: "Charge", value: "\(r)%")
                    }
                    if let e = context.state.effort {
                        statColumn(label: "Strain", value: "\(e)")   // LOCAL PATCH 243: Strain, not Effort
                    }
                }
            }
            DynamicIslandExpandedRegion(.bottom) {
                Text(context.attributes.title).font(.caption).foregroundStyle(.secondary)
            }
        } compactLeading: {
            Image(systemName: "heart.fill").foregroundStyle(StrandPalette.statusCritical)
        } compactTrailing: {
            Text("\(NOOPLiveActivity.shownBpm(context).map(String.init) ?? "–")")
        } minimal: {
            Image(systemName: "heart.fill").foregroundStyle(StrandPalette.statusCritical)
        }
    }
}

/// Where a tap on the workout activity lands, and its symbol.
enum WorkoutActivityLink {
    static let url = URL(string: "noop://workout/active")
    /// Opens the running workout with the end confirmation up; ending is never a one-tap intent.
    static let endURL = URL(string: "noop://workout/end")

    static func symbol(for workout: NOOPActivityAttributes.Workout) -> String {
        workout.kind == .strength
            ? "dumbbell.fill"
            : workout.symbol ?? WorkoutTypeIconography.systemSymbolName(for: workout.title)
    }
}

private struct LiveHeartRateBanner: View {
    let context: ActivityViewContext<NOOPActivityAttributes>

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "waveform.path.ecg")
                .font(.title2)
                .foregroundStyle(StrandPalette.statusCritical)
            VStack(alignment: .leading, spacing: 2) {
                Text(context.attributes.title)
                    .font(.caption).foregroundStyle(StrandPalette.textSecondary)
                Text("\(NOOPLiveActivity.shownBpm(context).map(String.init) ?? "–") bpm")
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                    .foregroundStyle(StrandPalette.textPrimary)
            }
            Spacer()
            // Charge + Effort (#446) on the banner, mirroring the Dynamic Island expanded stats.
            HStack(spacing: 12) {
                if let r = context.state.recovery {
                    bannerStat(label: "Charge", value: "\(r)%")
                }
                if let e = context.state.effort {
                    bannerStat(label: "Strain", value: "\(e)")   // LOCAL PATCH 243: Strain, not Effort
                }
            }
        }
    }
}

private struct WorkoutActivityBanner: View {
    let workout: NOOPActivityAttributes.Workout
    let bpm: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            stats
            if workout.kind == .cardio { WorkoutActivityControls(workout: workout) }
            if workout.kind == .strength {
                if let next = workout.nextSet {
                    VStack(alignment: .leading, spacing: NoopMetrics.spaceHalf) {
                        HStack(spacing: NoopMetrics.space2) {
                            Text(next.heading).foregroundStyle(StrandPalette.chargeColor)
                            Text(next.label).foregroundStyle(StrandPalette.textSecondary)
                            Spacer(minLength: 0)
                            if let target = next.target {
                                Text(target).foregroundStyle(StrandPalette.textSecondary).lineLimit(1)
                            }
                        }
                        .font(.caption.monospacedDigit())
                        Text(next.exercise)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(StrandPalette.textPrimary)
                            .lineLimit(1)
                    }
                    .accessibilityElement(children: .combine)
                }
                StrengthActivityControls(workout: workout)
            }
            // Why the last strap double-tap was not logged: the missing buzz alone does not say.
            if let notice = workout.notice {
                Label { Text(verbatim: notice) } icon: { Image(systemName: "hand.tap") }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(StrandPalette.statusWarning)
                    .lineLimit(2)
            }
        }
    }

    private var stats: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: WorkoutActivityLink.symbol(for: workout))
                .font(.title2)
                .foregroundStyle(NOOPLiveActivity.forgeDesign ? ForgeActivityColor.accent : StrandPalette.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(workout.title)
                    .font(.caption).foregroundStyle(StrandPalette.textSecondary).lineLimit(1)
                WorkoutClock(workout: workout, style: .large)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 4) {
                WorkoutHeartRate(bpm: bpm, zone: workout.zone, compact: false)
                WorkoutSecondaryStat(workout: workout)
                    .font(.subheadline).foregroundStyle(StrandPalette.textSecondary)
            }
        }
    }
}

/// Elapsed time, frozen while paused, or the rest countdown while one runs. Both are counted by the system.
private struct WorkoutClock: View {
    enum Style { case large, compact }
    let workout: NOOPActivityAttributes.Workout
    let style: Style

    var body: some View {
        if let restEnds = workout.restEndsAt {
            HStack(spacing: 4) {
                if style == .large {
                    Text("Rest").font(.caption.weight(.semibold)).foregroundStyle(StrandPalette.accent)
                }
                let start = workout.restStartedAt ?? restEnds.addingTimeInterval(-1)
                if restEnds > start {
                    Text(timerInterval: start...restEnds, countsDown: true)
                        .monospacedDigit()
                        .font(font)
                        .foregroundStyle(NOOPLiveActivity.forgeDesign ? ForgeActivityColor.accent : StrandPalette.accent)
                        .frame(maxWidth: style == .compact ? 52 : nil)
                } else {
                    Text(verbatim: "0:00").monospacedDigit().font(font)
                        .foregroundStyle(NOOPLiveActivity.forgeDesign ? ForgeActivityColor.accent : StrandPalette.accent)
                }
            }
        } else if let paused = workout.pausedElapsedSeconds {
            HStack(spacing: 4) {
                Text(Self.clock(paused)).monospacedDigit().font(font)
                if style == .large {
                    Text("Paused").font(.caption.weight(.semibold)).foregroundStyle(StrandPalette.statusWarning)
                }
            }
        } else {
            Text(timerInterval: workout.elapsedAnchor...Date.distantFuture, countsDown: false)
                .monospacedDigit()
                .font(font)
                .frame(maxWidth: style == .compact ? 52 : nil)
        }
    }

    private var font: Font {
        style == .large ? .system(size: 26, weight: .bold, design: .rounded) : .caption.weight(.semibold)
    }

    static func clock(_ seconds: Int) -> String {
        let s = max(0, seconds)
        return s >= 3_600
            ? String(format: "%d:%02d:%02d", s / 3_600, (s % 3_600) / 60, s % 60)
            : String(format: "%d:%02d", s / 60, s % 60)
    }
}

private struct WorkoutHeartRate: View {
    let bpm: Int?
    let zone: Int?
    let compact: Bool

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "heart.fill")
            Text(bpm.map { "\($0)" } ?? "–").monospacedDigit()
        }
        .font(.headline)
        .foregroundStyle(zone.map { StrandPalette.hrZoneColor($0) } ?? StrandPalette.statusCritical)
    }
}

/// Distance and pace for a route, sets for strength.
private struct WorkoutSecondaryStat: View {
    let workout: NOOPActivityAttributes.Workout

    var body: some View {
        if let done = workout.setsDone, let total = workout.setsTotal {
            Text("\(done) / \(total) sets").monospacedDigit()
        } else if let meters = workout.distanceM {
            Text(Self.distance(meters, pace: workout.paceSecPerKm)).monospacedDigit()
                .lineLimit(1).fixedSize()
        }
    }

    static func distance(_ meters: Double, pace: Double?) -> String {
        // Whole metres under a kilometre, one decimal above: "140 m", "1,2 km" (the app's own format).
        let km = meters < 1_000
            ? Measurement(value: meters.rounded(), unit: UnitLength.meters)
                .formatted(.measurement(width: .abbreviated, usage: .asProvided,
                                        numberFormatStyle: .number.precision(.fractionLength(0))))
            : Measurement(value: meters / 1_000, unit: UnitLength.kilometers)
                .formatted(.measurement(width: .abbreviated, usage: .asProvided,
                                        numberFormatStyle: .number.precision(.fractionLength(1))))
        guard let pace, pace.isFinite, pace > 0 else { return km }
        let seconds = Int(pace.rounded())
        return "\(km) · \(seconds / 60):\(String(format: "%02d", seconds % 60)) /km"
    }
}

/// Lock-Screen banner stat column (label over value). File-scope because the `ActivityConfiguration`
/// content closure isn't a method of `NOOPLiveActivity`.
///
/// #759 - the label and value are CENTRE-aligned so each value sits directly under its own label. The
/// old `.trailing` alignment right-pinned both to the column's edge: when the value was narrower than
/// the label (e.g. "12" under "Effort") it drifted to the label's right edge instead of under it, which
/// read as "the number doesn't line up with its label". `fixedSize` stops either line truncating so the
/// pairing is never clipped at narrow widths.
@ViewBuilder
private func bannerStat(label: String, value: String) -> some View {
    VStack(alignment: .center, spacing: 2) {
        Text(label).font(.caption2).foregroundStyle(StrandPalette.textSecondary)
        Text(value).font(.headline).foregroundStyle(StrandPalette.textPrimary)
    }
    .multilineTextAlignment(.center)
    .fixedSize()
}

/// Dynamic Island expanded-region stat column (label over value). File-scope for the same reason as
/// `bannerStat`. #759 - centre-aligned + `fixedSize` for the same value-under-its-label fix as the banner.
@ViewBuilder
private func statColumn(label: String, value: String) -> some View {
    VStack(alignment: .center, spacing: 1) {
        Text(label).font(.caption2).foregroundStyle(.secondary)
        Text(value).font(.headline)
    }
    .multilineTextAlignment(.center)
    .fixedSize()
}

/// The redesign's colours for the Live Activity, used only while the phone's preview switch is on.
private enum ForgeActivityColor {
    static let canvas = Color(UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0x0A / 255, green: 0x0D / 255, blue: 0x12 / 255, alpha: 1)
            : UIColor(red: 0xF4 / 255, green: 0xEF / 255, blue: 0xE8 / 255, alpha: 1)
    })
    static let accent = Color(UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0xE8 / 255, green: 0xB6 / 255, blue: 0x4A / 255, alpha: 1)
            : UIColor(red: 0x9A / 255, green: 0x3E / 255, blue: 0x1C / 255, alpha: 1)
    })
}
