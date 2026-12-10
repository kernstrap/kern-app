import SwiftUI
import MapKit
import Charts
import CoreLocation
import StrandCore
import StrandAnalytics
import StrandDesign
import StrandTraining
import StrandImport
import WhoopStore

// LOCAL PATCH 91 (not upstream): workouts in Kern's look. The engine underneath is upstream's
// (`AppModel.startWorkout` … `endWorkout`: GPS route, pauses, laps, zones, Apple Health); these are the
// screens on top, plus the phone's live step counter (`KernWorkoutPedometer`) and live energy
// (`AppModel.workoutLiveKcal`).

// MARK: - Shared pieces

enum KernWorkoutUnits {
    static func clock(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        return s >= 3_600
            ? String(format: "%d:%02d:%02d", s / 3_600, (s % 3_600) / 60, s % 60)
            : String(format: "%02d:%02d", s / 60, s % 60)
    }

    /// km with two decimals, or "–".
    static func km(_ meters: Double?) -> String {
        guard let meters, meters > 0 else { return "–" }
        return String(format: "%.2f", locale: .current, meters / 1_000)
    }

    static func pace(_ secondsPerKm: Double?) -> String {
        guard let p = secondsPerKm, p.isFinite, p > 0, p < 3_600 else { return "–" }
        let s = Int(p.rounded())
        return "\(s / 60)'\(String(format: "%02d", s % 60))\""
    }

    static func speed(_ kmh: Double?) -> String {
        guard let kmh, kmh.isFinite, kmh > 0 else { return "–" }
        return String(format: "%.1f", locale: .current, kmh)
    }

    static func whole(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "–" }
        return Int(value.rounded()).formatted(.number)
    }
}

/// One figure: a small label over a large value with its unit.
struct KernWorkoutTile: View {   // LOCAL PATCH 105: shared with KernWorkoutOverview
    let label: String
    let value: String
    var unit: String? = nil
    var tint: Color = Statement.text

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.kern(.caption)).foregroundStyle(Statement.dim)   // LOCAL PATCH 184: shared size
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.kern(size: 26, .semibold))
                    .monospacedDigit()
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if let unit { Text(unit).font(.kern(.footnote)).foregroundStyle(Statement.dim) }   // LOCAL PATCH 184: shared size
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Statement.surface, in: RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous))   // LOCAL PATCH 184: shared size
        .accessibilityElement(children: .combine)
    }
}

/// The route so far (or the finished route) on a map.
private struct KernRouteMap: View {
    let segments: [[CLLocationCoordinate2D]]
    let followsUser: Bool
    @State private var position: MapCameraPosition = .userLocation(fallback: .automatic)

    var body: some View {
        Map(position: $position, interactionModes: followsUser ? [.zoom] : [.zoom, .pan]) {
            ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                if segment.count > 1 {
                    MapPolyline(coordinates: segment)
                        .stroke(Statement.energy, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                }
            }
            if !followsUser, let first = segments.first?.first {
                Annotation("", coordinate: first) {
                    Circle().fill(Statement.good).frame(width: 12, height: 12)
                        .overlay(Circle().stroke(.white, lineWidth: 2))
                }
            }
            if followsUser { UserAnnotation() }
        }
        .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
        .mapControlVisibility(.hidden)
        .onAppear { if !followsUser { position = .automatic } }
        .clipShape(RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous))   // LOCAL PATCH 184: shared size
    }
}

// MARK: - 1 · Start

struct KernWorkoutStartSheet: View {
    @EnvironmentObject private var session: ActiveSessionController
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var picked: Choice.ID = Choice.all[0].id
    @State private var showAll = false
    /// LOCAL PATCH 98: an activity picked from the full list, shown first beside the five.
    @State private var extra: Choice?
    /// LOCAL PATCH 198: the activity whose start page (`KernCardioStartView`) is open.
    @State private var opened: Choice?
    @State private var locationStatus = CLLocationManager().authorizationStatus

    struct Choice: Identifiable, Equatable {
        let sport: String
        let gps: Bool
        let symbol: String
        var id: String { "\(sport)|\(gps)" }
        var title: String { KernWorkoutTitle.title(sport: sport, gps: gps) }

        static let all: [Choice] = [
            Choice(sport: "Walking", gps: true, symbol: "figure.walk"),
            Choice(sport: "Running", gps: true, symbol: "figure.run"),
            Choice(sport: "Cycling", gps: true, symbol: "figure.outdoor.cycle"),
            Choice(sport: "Hiking", gps: true, symbol: "figure.hiking"),
            Choice(sport: "Walking", gps: false, symbol: "figure.walk.treadmill"),
        ]
    }

    /// The five, the most recently used first (`RecentSportsPrefs`), the rest in their fixed order.
    private var choices: [Choice] {
        let recent = RecentSportsPrefs.recent()
        let fixed = Choice.all.enumerated().sorted { a, b in
            let ra = recent.firstIndex(of: a.element.sport) ?? Int.max
            let rb = recent.firstIndex(of: b.element.sport) ?? Int.max
            return ra != rb ? ra < rb : a.offset < b.offset
        }.map(\.element)
        guard let extra else { return fixed }
        return [extra] + fixed.filter { $0.id != extra.id }
    }

    private var gpsLine: (text: String, ok: Bool) {
        switch locationStatus {
        case .authorizedWhenInUse, .authorizedAlways: return (String(localized: "GPS ready"), true)
        case .denied, .restricted: return (String(localized: "Location off"), false)
        default: return (String(localized: "GPS asks first"), true)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                              spacing: 10) {
                        ForEach(choices) { choice in
                            // LOCAL PATCH 198: a tile opens the activity's start page, with its target.
                            Button { picked = choice.id; opened = choice } label: { tile(choice) }
                                .buttonStyle(.kernPlain)
                        }
                        Button { showAll = true } label: { otherTile }
                            .buttonStyle(.kernPlain)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 100)
            }
            .background(Statement.ground.ignoresSafeArea())
            .navigationTitle("Workout")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            // LOCAL PATCH 198: Start, the countdown and the target are on the activity's own page now.
            .navigationDestination(isPresented: Binding(get: { opened != nil }, set: { if !$0 { opened = nil } })) {
                if let opened {
                    KernCardioStartView(choice: opened) { zone in
                        RecentSportsPrefs.recordSelection(opened.sport)
                        dismiss()
                        session.requestCardio(sport: opened.sport, targetZone: zone, gpsEnabled: opened.gps, closingSheet: true)
                    }
                }
            }
            .sheet(isPresented: $showAll) {
                // LOCAL PATCH 98: every other activity in Kern's look. A pick joins the tiles and is
                // started from here with the countdown; strength starts straight from the list.
                KernSportListSheet(offersStrength: true) { sport in
                    let gps = sport.supportsRoute && WorkoutStartSettings.remembered(for: sport).valid(for: sport).gpsEnabled
                    let choice = Choice(sport: sport.name, gps: gps,
                                        symbol: WorkoutTypeIconography.systemSymbolName(for: sport.name))
                    extra = choice
                    picked = choice.id
                    opened = choice   // LOCAL PATCH 198
                }
            }
            .onChange(of: model.activeWorkout != nil) { _, running in
                if running, showAll { showAll = false; dismiss() }
            }
            // LOCAL PATCH 203: the same for strength started from the full list (Freestyle, a routine). Closing
            // only the list left this sheet up, the logger could not cover it, and the session ran with
            // nothing on screen ("There's a free style one that does absolutely nothing", 7 Dec 2026).
            .onChange(of: session.strength != nil) { _, running in
                if running, showAll { showAll = false; dismiss() }
            }
        }
    }

    private func tile(_ choice: Choice) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Image(systemName: choice.symbol)
                .font(.kern(size: 17, .semibold))
                .foregroundStyle(Statement.energy)
                .frame(width: 36, height: 36)
                .background(Statement.energy.opacity(0.2), in: Circle())
            Spacer(minLength: 8)
            Text(choice.title).font(.kern(.callout, .semibold)).foregroundStyle(Statement.text)   // LOCAL PATCH 184: shared size
                .lineLimit(1).minimumScaleFactor(0.8)
            if choice.gps {
                HStack(spacing: 4) {
                    Circle().fill(gpsLine.ok ? Statement.good : Statement.heart).frame(width: 6, height: 6)
                    Text(gpsLine.text)
                }
                .font(.kern(.caption))   // LOCAL PATCH 184: shared size
                .foregroundStyle(gpsLine.ok ? Statement.good : Statement.heart)
            } else {
                Text("Steps, no GPS").font(.kern(.caption)).foregroundStyle(Statement.dim)   // LOCAL PATCH 184: shared size
            }
        }
        .frame(maxWidth: .infinity, minHeight: 104, alignment: .leading)
        .padding(12)
        .background(Statement.surface, in: RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous))   // LOCAL PATCH 184: shared size
        .overlay {
            RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous)   // LOCAL PATCH 184: shared size
                .stroke(Statement.energy, lineWidth: picked == choice.id ? 2 : 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(picked == choice.id ? .isSelected : [])
    }

    private var otherTile: some View {
        VStack(alignment: .leading, spacing: 0) {
            Image(systemName: "plus")
                .font(.kern(size: 17, .semibold))
                .foregroundStyle(Statement.dim)
                .frame(width: 36, height: 36)
                .background(Statement.raised, in: Circle())
            Spacer(minLength: 8)
            Text("Other").font(.kern(.callout, .semibold)).foregroundStyle(Statement.text)   // LOCAL PATCH 184: shared size
            Text("Every other activity").font(.kern(.caption)).foregroundStyle(Statement.dim)   // LOCAL PATCH 184: shared size
        }
        .frame(maxWidth: .infinity, minHeight: 104, alignment: .leading)
        .padding(12)
        .background(Statement.surface, in: RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous))   // LOCAL PATCH 184: shared size
    }

    // LOCAL PATCH 207: the countdown and its start were dead since patch 198 moved them to the activity's own
    // page (`KernCardioStartView`); removed.
}

// MARK: - 2 · During

struct KernWorkoutLiveView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var session: ActiveSessionController
    @ObservedObject private var pedometer: KernWorkoutPedometer
    @ObservedObject private var gps: GpsWorkoutRecorder
    let onClose: () -> Void

    @AppStorage("workoutKeepScreenOn") private var keepScreenOn = false
    @State private var showEndConfirm = false
    @State private var showDiscardConfirm = false
    @State private var page = 0

    init(model: AppModel, onClose: @escaping () -> Void) {
        _pedometer = ObservedObject(wrappedValue: model.workoutPedometer)
        _gps = ObservedObject(wrappedValue: model.gpsRecorder)
        self.onClose = onClose
    }

    private var workout: AppModel.ActiveWorkout? { model.activeWorkout }
    private var isPaused: Bool { workout?.isPaused == true }
    private var sport: String { workout?.sport ?? "" }
    private var speedSport: Bool { WorkoutCatalog.usesSpeedReadout(for: sport) }
    private var onFoot: Bool { WorkoutCatalog.isOnFoot(sport) }
    private var usesGPS: Bool { model.activeWorkoutUsesGPS }

    var body: some View {
        VStack(spacing: 0) {
            header
            TabView(selection: $page) {
                metricsPage.tag(0)
                LiveWorkoutZonesPage().tag(1)
                LiveWorkoutSectionsPage().tag(2)
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { controls }
        .background(Statement.ground.ignoresSafeArea())
        .foregroundStyle(Statement.text)
        .onChange(of: model.activeWorkout == nil) { _, gone in
            if gone, model.workoutCompletion == nil { onClose() }
        }
        .onChange(of: session.endConfirmationRequested) { _, requested in
            if requested { requestEnd() }
        }
        .onAppear {
            model.startRealtimeHR()
            if keepScreenOn { ScreenIdle.keepAwake(true) }
            if session.endConfirmationRequested { requestEnd() }
        }
        .onDisappear {
            model.stopRealtimeHR()
            ScreenIdle.keepAwake(false)
        }
        .alert("End this workout?", isPresented: $showEndConfirm) {
            Button("Cancel", role: .cancel) { }
            if isShortRecording {
                Button("Save short recording") { model.endWorkout() }
                Button("Discard workout", role: .destructive) { model.discardWorkout(); onClose() }
            } else {
                Button("End workout") { model.endWorkout() }
            }
        } message: {
            Text(isShortRecording
                 ? "Less than one minute recorded. Save it if this was intentional, or discard it."
                 : "This stops recording and saves it.")
        }
        .alert("Discard this workout?", isPresented: $showDiscardConfirm) {
            Button("Cancel", role: .cancel) { }
            Button("Discard workout", role: .destructive) { model.discardWorkout(); onClose() }
        } message: {
            Text("Nothing from this session is saved.")
        }
    }

    private var isShortRecording: Bool {
        workout.map { AppModel.isTooShortToSave(elapsedSeconds: $0.elapsed(at: .now)) } ?? false
    }

    private func requestEnd() {
        session.endConfirmationRequested = false
        showEndConfirm = true
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button(action: onClose) {
                Image(systemName: "chevron.down")
                    .font(.kern(size: 15, .semibold))
                    .frame(width: 34, height: 34)
                    .background(Statement.surface, in: Circle())
            }
            .accessibilityLabel("Minimise")
            Label(KernWorkoutTitle.title(sport: sport, gps: usesGPS),
                  systemImage: WorkoutTypeIconography.systemSymbolName(for: sport))
                .font(.kern(.subheadline, .semibold))   // LOCAL PATCH 184: shared size
                .lineLimit(1)
            Spacer()
            if usesGPS { gpsBadge }
            Menu {
                Button { model.markWorkoutLapNow() } label: { Label("Mark lap", systemImage: "flag") }
                    .disabled(isPaused)
                Button(role: .destructive) { showDiscardConfirm = true } label: {
                    Label("Discard workout", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.kern(size: 15, .semibold))
                    .frame(width: 34, height: 34)
                    .background(Statement.surface, in: Circle())
            }
        }
        .foregroundStyle(Statement.text)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private var gpsBadge: some View {
        let (text, color): (String, Color) = {
            switch gps.state {
            case .recording: return (String(localized: "GPS"), Statement.good)
            case .denied: return (String(localized: "Location off"), Statement.heart)
            case .paused: return (String(localized: "GPS"), Statement.dim)
            default: return (String(localized: "Finding GPS"), Statement.dim)
            }
        }()
        return HStack(spacing: 4) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text)
        }
        .font(.kern(.caption, .medium))   // LOCAL PATCH 184: shared size
        .foregroundStyle(color)
    }

    private var metricsPage: some View {
        ScrollView {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(KernWorkoutUnits.clock(workout?.elapsed(at: context.date) ?? 0))
                            .font(.kern(size: 60, .semibold))
                            .monospacedDigit()
                            .foregroundStyle(isPaused ? Statement.dim : Statement.energy)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                        if isPaused {
                            Text(model.workoutAutomaticallyPaused ? "Auto-paused" : "Paused")
                                .font(.kern(.subheadline, .semibold))   // LOCAL PATCH 184: shared size
                                .foregroundStyle(Statement.dim)
                        }
                    }
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)],
                              spacing: 8) {
                        ForEach(Array(tiles(at: context.date).enumerated()), id: \.offset) { _, tile in tile }
                    }
                    if usesGPS {
                        KernRouteMap(segments: liveSegments, followsUser: true)
                            .frame(height: 170)
                    }
                    if let warning = model.workoutWarning, context.date.timeIntervalSince(warning.date) < 8 {
                        Label(warning.text, systemImage: "exclamationmark.circle")
                            .font(.kern(.footnote))   // LOCAL PATCH 184: shared size
                            .foregroundStyle(Statement.energy)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 36)
            }
        }
    }

    private var liveSegments: [[CLLocationCoordinate2D]] {
        _ = gps.pointCount   // redraws as fixes arrive
        var out: [[CLLocationCoordinate2D]] = []
        var current: [CLLocationCoordinate2D] = []
        var segment: Int?
        for point in gps.measuredPoints {
            if point.segment != segment, !current.isEmpty { out.append(current); current = [] }
            segment = point.segment
            current.append(CLLocationCoordinate2D(latitude: point.lat, longitude: point.lon))
        }
        if !current.isEmpty { out.append(current) }
        return out
    }

    private func distanceM() -> Double? {
        if usesGPS { return gps.distanceM > 0 ? gps.distanceM : nil }
        return pedometer.distanceM
    }

    /// LOCAL PATCH 196: the phone's pedometer leads; when it has nothing (the phone is not carried) and the strap is
    /// streaming Live Steps, the strap's count since the start, labelled as the strap's.
    private var stepsTile: KernWorkoutTile {
        if let phone = pedometer.steps {
            return KernWorkoutTile(label: String(localized: "Steps"), value: phone.formatted(.number))
        }
        if let start = workout?.start,
           let strap = model.live.liveStepsSince(Int(start.timeIntervalSince1970), ticksPerStep: model.profile.stepTicksPerStep) {
            return KernWorkoutTile(label: String(localized: "Strap steps"), value: strap.formatted(.number))
        }
        return KernWorkoutTile(label: String(localized: "Steps"), value: "–")
    }

    private func tiles(at now: Date) -> [KernWorkoutTile] {
        let elapsed = workout?.elapsed(at: now) ?? 0
        let meters = distanceM()
        let average: Double? = meters.flatMap { $0 >= 50 && elapsed > 0 ? $0 / elapsed : nil }   // m/s
        let current: Double? = usesGPS ? model.workoutCurrentSpeed(at: now) : nil
        // The strap's readings arrive every 1-10 s and a steady rate adds no new sample, so the shared 5 s
        // gate showed "–" for much of the walk of 26 Nov 2026. Fresh here means within 15 s.
        let bpm: Int? = isPaused ? nil : WorkoutFreshReading.resolve(
            model.bpm.map(Double.init), observedAt: workout?.samples.last.map { Double($0.ts) },
            now: now.timeIntervalSince1970, paused: false, maxAge: 15).map { Int($0) }
        let heart = KernWorkoutTile(label: String(localized: "Heart rate"), value: bpm.map(String.init) ?? "–",
                                    unit: "bpm", tint: Statement.heart)
        let kcal = KernWorkoutTile(label: String(localized: "Active kcal"), value: KernWorkoutUnits.whole(model.workoutLiveKcal))
        let distance = KernWorkoutTile(label: String(localized: "Distance"), value: KernWorkoutUnits.km(meters), unit: "km")
        if speedSport {
            return [
                distance,
                KernWorkoutTile(label: String(localized: "Speed"),
                                value: KernWorkoutUnits.speed((current ?? average).map { $0 * 3.6 }), unit: "km/h"),
                heart,
                kcal,
                KernWorkoutTile(label: String(localized: "Avg speed"),
                                value: KernWorkoutUnits.speed(average.map { $0 * 3.6 }), unit: "km/h"),
                KernWorkoutTile(label: String(localized: "Strain"),
                                value: KernWorkoutUnits.whole(workout?.liveStrain)),
            ]
        }
        if onFoot {
            let pace = (current ?? average).map { 1_000 / $0 }
            return [
                distance,
                KernWorkoutTile(label: String(localized: current != nil ? "Pace" : "Avg pace"),
                                value: KernWorkoutUnits.pace(pace), unit: "/km"),
                stepsTile,
                heart,
                kcal,
                KernWorkoutTile(label: String(localized: "Cadence"),
                                value: KernWorkoutUnits.whole(pedometer.cadence(at: now)), unit: "spm"),
            ]
        }
        var out = [heart, kcal,
                   KernWorkoutTile(label: String(localized: "Avg heart rate"),
                                   value: (workout?.avgHr).flatMap { $0 > 0 ? String($0) : nil } ?? "–", unit: "bpm"),
                   KernWorkoutTile(label: String(localized: "Strain"), value: KernWorkoutUnits.whole(workout?.liveStrain))]
        if usesGPS { out.insert(distance, at: 0) }
        return out
    }

    private var controls: some View {
        HStack(spacing: 10) {
            Button { model.toggleWorkoutPause() } label: {
                Label(isPaused ? "Resume" : "Pause", systemImage: isPaused ? "play.fill" : "pause.fill")
                    .font(.kern(.body, .semibold))   // LOCAL PATCH 184: shared size
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .foregroundStyle(Statement.energy)
                    .background(Statement.energy.opacity(0.2), in: RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous))   // LOCAL PATCH 184: shared size
            }
            Button(action: requestEnd) {
                Label("End", systemImage: "stop.fill")
                    .font(.kern(.body, .semibold))   // LOCAL PATCH 184: shared size
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .foregroundStyle(Statement.heart)
                    .background(Statement.heart.opacity(0.2), in: RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous))   // LOCAL PATCH 184: shared size
            }
        }
        .buttonStyle(.kernPlain)
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .background(Statement.ground)
    }
}

// MARK: - 5 · Summary

struct KernWorkoutSummaryView: View {
    let completion: WorkoutCompletion
    /// Opened later from the Energy page rather than right after End.
    var fromHistory = false
    let onDone: () -> Void
    // LOCAL PATCH (Kern 1.1.5): read, not watched. It publishes with every heartbeat and nothing here shows that (KernWatch).
    private var model: AppModel { KernWatched.model }

    private var row: WorkoutRow { completion.recording.row }
    private var route: WorkoutRoute? { completion.recording.route }
    private var timeline: WorkoutRecordingTimeline { completion.recording.timeline }
    private var speedSport: Bool { WorkoutCatalog.usesSpeedReadout(for: row.sport) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    // LOCAL PATCH 105: map on top, then the Fitness-style overview (weather, kcal, climb, Effort).
                    let mapSegments = (route?.segments ?? []).map { $0.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) } }
                    if !mapSegments.isEmpty {
                        KernRouteMap(segments: mapSegments, followsUser: false).frame(height: 220)
                    }
                    KernWorkoutOverview(row: row, title: KernWorkoutTitle.title(row: row, gps: route != nil),
                                        sourceName: "Kern", routeStart: mapSegments.first?.first,
                                        recordedAscentM: timeline.ascentM, status: statusLine)
                    if !splits.isEmpty {
                        Text("Splits").font(.kern(.footnote)).foregroundStyle(Statement.dim)   // LOCAL PATCH 184: shared size
                            .padding(.top, 6).padding(.leading, 4)
                        VStack(spacing: 0) {
                            ForEach(Array(splits.enumerated()), id: \.offset) { index, split in
                                if index > 0 { Rectangle().fill(Statement.rule).frame(height: 1) }
                                splitRow(split)
                            }
                        }
                        .padding(.horizontal, 14)
                        .background(Statement.surface, in: RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous))   // LOCAL PATCH 184: shared size
                    }
                    if completion.status == .failed {
                        Button("Try saving again") { model.retryWorkoutCompletion() }
                            .font(.kern(.callout, .semibold))   // LOCAL PATCH 184: shared size
                            .foregroundStyle(Statement.accent)
                            .padding(.top, 6)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 30)
            }
            .background(Statement.ground.ignoresSafeArea())
            .foregroundStyle(Statement.text)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: onDone).disabled(completion.status == .saving)
                }
                if completion.status == .failed {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") { model.session.minimize() }
                    }
                }
            }
        }
    }

    private var statusLine: String? {
        if fromHistory { return nil }
        switch completion.status {
        case .saving: return String(localized: "Saving…")
        case .saved: return String(localized: "Saved, goes to Apple Health with the next sync")
        case .failed: return String(localized: "Not saved yet")
        }
    }

    private var splits: [WorkoutRecordingTimeline.Section] {
        timeline.sections(at: row.durationS ?? 0).filter { ($0.distanceM ?? 0) >= 100 }
    }

    private func splitRow(_ split: WorkoutRecordingTimeline.Section) -> some View {
        let readings = timeline.readings.filter { $0.seconds >= split.startSeconds && $0.seconds < split.endSeconds }
        let bpm = readings.isEmpty ? nil : readings.map(\.bpm).reduce(0, +) / readings.count
        let speed = split.speedMps
        let label = split.partial
            ? String(format: "%.2f km", locale: .current, (split.distanceM ?? 0) / 1_000)
            : "km \(split.index)"
        return HStack {
            Text(label).foregroundStyle(Statement.dim).frame(width: 80, alignment: .leading)
            Spacer()
            Text(speedSport ? "\(KernWorkoutUnits.speed(speed.map { $0 * 3.6 })) km/h"
                            : KernWorkoutUnits.pace(speed.map { 1_000 / $0 }))
            Spacer()
            HStack(spacing: 3) {
                Image(systemName: "heart.fill").font(.kern(size: 11)).foregroundStyle(Statement.heart)
                Text(bpm.map(String.init) ?? "–")
            }
            .frame(width: 60, alignment: .trailing)
        }
        .font(.kern(.subheadline))   // LOCAL PATCH 184: shared size
        .monospacedDigit()
        .padding(.vertical, 9)
    }
}

// MARK: - LOCAL PATCH 98: every other activity, in Kern's look

/// The whole catalogue, searchable, recent first. A tap hands the sport back to the start sheet, which
/// starts it with its own countdown; GPS follows the sport's default and can be changed there.
struct KernSportListSheet: View {
    let title: String
    /// Strength from the plan on top (today's plan, freestyle, the saved routines), as upstream's list had.
    let offersStrength: Bool
    let onPick: (WorkoutCatalog.Sport) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    init(title: String = "Activities", offersStrength: Bool = false,
         onPick: @escaping (WorkoutCatalog.Sport) -> Void) {
        self.title = title
        self.offersStrength = offersStrength
        self.onPick = onPick
    }

    private var recent: [WorkoutCatalog.Sport] {
        guard query.isEmpty else { return [] }
        return RecentSportsPrefs.recent().compactMap { name in WorkoutCatalog.all.first { $0.name == name } }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if offersStrength, query.isEmpty {
                        StatementSectionLabel(text: "Strength")
                        KernStrengthStartList { dismiss() }
                    }
                    if !recent.isEmpty {
                        StatementSectionLabel(text: "Recent")
                        list(recent)
                    }
                    let all = WorkoutCatalog.matching(query)
                    if all.isEmpty {
                        Text("No activity called \u{201C}\(query)\u{201D}")
                            .font(.kern(.subheadline)).foregroundStyle(Statement.dim).padding(.horizontal, 16).padding(.top, 20)
                    } else {
                        StatementSectionLabel(text: query.isEmpty ? "All activities" : "Matching")
                        list(all)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 30)
            }
            .scrollDismissesKeyboard(.immediately)
            .background(Statement.ground.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
        }
    }

    private func list(_ sports: [WorkoutCatalog.Sport]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(sports.enumerated()), id: \.element.id) { index, sport in
                if index > 0 { Rectangle().fill(Statement.rule).frame(height: 1).padding(.leading, 46) }
                Button {
                    onPick(sport)
                    dismiss()
                } label: { row(sport) }
                .buttonStyle(.kernPlain)
            }
        }
        .padding(.horizontal, 14)
        .background(Statement.surface, in: RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous))   // LOCAL PATCH 184: shared size
    }

    private func row(_ sport: WorkoutCatalog.Sport) -> some View {
        HStack(spacing: 12) {
            Image(systemName: WorkoutTypeIconography.systemSymbolName(for: sport.name))
                .font(.kern(size: 15, .semibold))   // LOCAL PATCH 184: shared size
                .foregroundStyle(Statement.energy)
                .frame(width: 32, height: 32)
                .background(Statement.energy.opacity(0.18), in: Circle())
            Text(sport.displayName).font(.kern(.body)).foregroundStyle(Statement.text)
            Spacer(minLength: 8)
            Text(Self.tag(sport)).font(.kern(.footnote)).foregroundStyle(Statement.dim)
        }
        .padding(.vertical, 9)
        .contentShape(Rectangle())
    }

    static func tag(_ sport: WorkoutCatalog.Sport) -> String {
        if sport.supportsRoute { return sport.defaultGpsEnabled ? "GPS" : "GPS optional" }
        switch sport.environment {
        case .indoor: return "Indoor"
        case .outdoor: return "Outdoor"
        case .either: return ""
        }
    }
}

/// Today's plan, freestyle and the saved routines, each started at once through the shared session.
private struct KernStrengthStartList: View {
    let onStarted: () -> Void
    @EnvironmentObject private var session: ActiveSessionController
    @State private var showsAll = false

    private var today: [TrainingRoutine] {
        let date = Date()
        return session.context.plan.routines(day: TrainingHubModel.dayString(date),
                                             weekday: TrainingHubModel.weekday(date))
    }

    private var others: [TrainingRoutine] {
        let ids = Set(today.map(\.id))
        return session.context.plan.routines.filter { !ids.contains($0.id) }
    }

    var body: some View {
        let shown = showsAll ? others : Array(others.prefix(3))
        VStack(spacing: 0) {
            if !today.isEmpty {
                row(String(localized: "Today's plan"), today.map(\.title).joined(separator: " · "), "calendar", Statement.energy) { start(today) }
                divider
            }
            row(String(localized: "Freestyle"), String(localized: "Add exercises as you go"), "dumbbell.fill", Statement.accent) { start([]) }
            if !session.contextLoaded {
                divider
                HStack(spacing: 8) { ProgressView(); Text("Loading routines").foregroundStyle(Statement.dim) }
                    .font(.kern(.subheadline)).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(shown) { routine in
                divider
                row(routine.title, String(localized: "\(routine.exercises.count) exercises"), "dumbbell.fill", Statement.accent) { start([routine]) }
            }
            if others.count > 3, !showsAll {
                divider
                Button("Show all \(others.count) routines") { showsAll = true }
                    .font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.accent)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
        }
        .padding(.horizontal, 14)
        .background(Statement.surface, in: RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous))   // LOCAL PATCH 184: shared size
        .task { await session.loadContextIfNeeded() }
    }

    private var divider: some View { Rectangle().fill(Statement.rule).frame(height: 1).padding(.leading, 46) }

    private func row(_ title: String, _ note: String, _ symbol: String, _ tint: Color,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.kern(size: 15, .semibold)).foregroundStyle(tint)   // LOCAL PATCH 184: shared size
                    .frame(width: 32, height: 32).background(tint.opacity(0.18), in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.kern(.body)).foregroundStyle(Statement.text)
                    Text(note).font(.kern(.footnote)).foregroundStyle(Statement.dim).lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: "play.fill").font(.kern(.footnote)).foregroundStyle(Statement.dim)
            }
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.kernPlain)
    }

    private func start(_ routines: [TrainingRoutine]) {
        session.requestStrength(routines: routines, closingSheet: true)
        onStarted()
    }
}

// MARK: - LOCAL PATCH 98: a workout Kern did not record

/// A detected, imported or hand-logged workout in Kern's look: figures, route, heart rate, zones and
/// recovery, as upstream's `WorkoutDetailView` reads them, and the actions the old list offered by source
/// (a detected bout: change the sport or say it was not a workout; one you logged: delete).
struct KernWorkoutDetailView: View {
    let row: WorkoutRow

    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    // LOCAL PATCH (Kern 1.1.5): read, not watched. It publishes with every heartbeat and nothing here shows that (KernWatch).
    private var model: AppModel { KernWatched.model }
    @Environment(\.dismiss) private var dismiss

    @State private var segments: [[CLLocationCoordinate2D]] = []
    @State private var hr: [HRBucket] = []
    @State private var zones: [Double]?
    @State private var zonesImported = false
    @State private var recovery: HeartRateRecovery.Result?
    @State private var relabel = false
    @State private var confirmDismiss = false
    @State private var confirmDelete = false
    /// LOCAL PATCH 121: a workout without a route marked as outdoors.
    @State private var outdoor = false

    private var source: WorkoutSource { WorkoutSource.classify(row.source) }
    private var speedSport: Bool { WorkoutCatalog.usesSpeedReadout(for: row.sport) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                // LOCAL PATCH 105: map on top, then the Fitness-style overview (weather, kcal, climb, Effort).
                if !segments.isEmpty {
                    KernRouteMap(segments: segments, followsUser: false).frame(height: 220)
                }
                KernWorkoutOverview(row: row, title: KernWorkoutTitle.title(sport: row.sport, gps: !segments.isEmpty || outdoor),
                                    sourceName: sourceName, routeStart: segments.first?.first,
                                    avgHr: avgHr, maxHr: maxHr)
                if hr.count > 1 { heartCard }
                if let zones, zones.reduce(0, +) > 0 { zonesCard(zones) }
                if let recovery { recoveryCard(recovery) }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 30)
        }
        .background(Statement.ground.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        // Upstream's export: GPX and FIT with a route, FIT from the heart rate without.
                        if segments.contains(where: { $0.count >= 2 }) {
                            Button { export(.gpx) } label: { Label("Export GPX", systemImage: "square.and.arrow.up") }
                        }
                        if !segments.isEmpty || !hr.isEmpty {
                            Button { export(.fit) } label: { Label("Export FIT", systemImage: "square.and.arrow.up") }
                        }
                        // LOCAL PATCH 121: without a route, the wearer says whether it was outdoors.
                        if segments.isEmpty, KernWorkoutPlace.hasPlace(row.sport) {
                            Button {
                                outdoor.toggle()
                                KernWorkoutPlace.set(startTs: row.startTs, sport: row.sport, outdoor: outdoor)
                            } label: {
                                Label(outdoor ? "Mark as indoor" : "Mark as outdoor",
                                      systemImage: outdoor ? "house" : "tree")
                            }
                        }
                        if source == .detected {
                            Button { relabel = true } label: { Label("Change the sport", systemImage: "pencil") }
                            Button(role: .destructive) { confirmDismiss = true } label: {
                                Label("Not a workout", systemImage: "xmark.circle")
                            }
                        } else if source.isWearerLogged {
                            Button(role: .destructive) { confirmDelete = true } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    } label: { Image(systemName: "ellipsis.circle") }
                    .accessibilityLabel("More")                       // LOCAL PATCH 195: a name of its own,
                    .accessibilityIdentifier("kern-workout-more")     // and one the tests can tell from a Back
            }
        }
        .sheet(isPresented: $relabel) {
            KernSportListSheet(title: "Change the sport") { sport in
                Task {
                    await repo.relabelDetected(row, sport: sport.name)
                    dismiss()
                }
            }
        }
        .alert("Not a workout?", isPresented: $confirmDismiss) {
            Button("Not a workout", role: .destructive) {
                Task { await repo.dismissDetected(row); dismiss() }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Kern stops counting it as a workout. Its heart rate stays in your day.") }
        .alert("Delete this workout?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) {
                RouteStore.remove(startTs: row.startTs, sport: row.sport)
                Task {
                    await repo.deleteWorkout(row)
                    await model.intelligence.analyzeRecent(allowDayReuse: false)
                    dismiss()
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .task { outdoor = KernWorkoutPlace.isOutdoor(row); await load() }
    }

    private var sourceName: String {
        switch source {
        case .detected: return String(localized: "found by Kern")
        case .confirmed: return String(localized: "found by Kern, confirmed")
        case .manual: return String(localized: "logged by you")
        case .apple: return "Apple Health"
        case .whoop: return String(localized: "strap app import")
        case .hevy: return "Hevy"
        case .lifting: return String(localized: "lifting log")
        case .activityFile: return String(localized: "imported file")
        case .oura: return "Oura"
        }
    }

    /// The row's own figures, else the curve's.
    private var avgHr: Int? {
        row.avgHr ?? (hr.isEmpty ? nil : Int((hr.map(\.bpm).reduce(0, +) / Double(hr.count)).rounded()))
    }
    private var maxHr: Int? { row.maxHr ?? hr.map(\.maxBpm).max().map { Int($0.rounded()) } }

    private var heartCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Heart rate").font(.kern(.footnote)).foregroundStyle(Statement.dim)   // LOCAL PATCH 184: shared size
            Chart(Array(hr.enumerated()), id: \.offset) { _, bucket in
                LineMark(x: .value("Time", Date(timeIntervalSince1970: TimeInterval(bucket.ts))),
                         y: .value("bpm", bucket.bpm))
                    .foregroundStyle(Statement.heart)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.monotone)
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisValueLabel(format: .dateTime.hour().minute()).foregroundStyle(Statement.dim)
                }
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                    AxisGridLine().foregroundStyle(Statement.rule)
                    AxisValueLabel().foregroundStyle(Statement.dim)
                }
            }
            .frame(height: 140)
        }
        .padding(14)
        .background(Statement.surface, in: RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous))   // LOCAL PATCH 184: shared size
    }

    private static let zoneColors: [Color] = Array(Statement.zoneColors.dropFirst())   // LOCAL PATCH 190: one set

    private func zonesCard(_ minutes: [Double]) -> some View {
        let total = max(minutes.reduce(0, +), 0.0001)
        return VStack(alignment: .leading, spacing: 8) {
            Text(zonesImported ? "Zones, from the import" : "Zones").font(.kern(.footnote)).foregroundStyle(Statement.dim)   // LOCAL PATCH 184: shared size
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(0..<minutes.count, id: \.self) { i in
                        Rectangle().fill(Self.zoneColors[min(i, 4)])
                            .frame(width: max(0, geo.size.width * minutes[i] / total - 2))
                    }
                }
            }
            .frame(height: 10)
            .clipShape(Capsule())
            ForEach(Array(minutes.enumerated()).reversed(), id: \.offset) { i, value in
                HStack {
                    Circle().fill(Self.zoneColors[min(i, 4)]).frame(width: 8, height: 8)
                    Text("Zone \(i + 1)").font(.kern(.subheadline))
                    Spacer()
                    Text("\(Int(value.rounded())) min · \(Int((value / total * 100).rounded())) %")
                        .font(.kern(.subheadline)).monospacedDigit().foregroundStyle(Statement.dim)
                }
            }
        }
        .padding(14)
        .background(Statement.surface, in: RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous))   // LOCAL PATCH 184: shared size
    }

    private func recoveryCard(_ r: HeartRateRecovery.Result) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Heart rate recovery").font(.kern(.footnote)).foregroundStyle(Statement.dim)   // LOCAL PATCH 184: shared size
            HStack(spacing: 8) {
                ForEach([("1 min", r.after1Minute), ("2 min", r.after2Minutes), ("5 min", r.after5Minutes)], id: \.0) { label, value in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(label).font(.kern(.caption)).foregroundStyle(Statement.dim)
                        Text(value.map { $0 > 0 ? "−\($0)" : "\(-$0)" } ?? "–").font(.kern(.title3, .semibold)).monospacedDigit()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Text("Beats per minute down from \(r.endHR) at the end").font(.kern(.caption)).foregroundStyle(Statement.dim)
        }
        .padding(14)
        .background(Statement.surface, in: RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous))   // LOCAL PATCH 184: shared size
    }

    private func export(_ format: RouteExporter.Format) {
        let repo = repo, row = row
        Task.detached(priority: .userInitiated) {
            guard let file = await WorkoutFileExport.build(format, row: row, repo: repo) else { return }
            let url = NoopScratch.file(file.name)
            do { try file.data.write(to: url) } catch { return }
            await MainActor.run { FileExport.exportFile(at: url, suggestedName: file.name) }
        }
    }

    private func load() async {
        let recordings = (try? await repo.workoutRecordings(for: row)) ?? []
        var routeSegments = recordings.flatMap { $0.route?.segments ?? [] }
            .map { $0.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) } }
        if routeSegments.isEmpty, let stored = RouteStore.load(startTs: row.startTs, sport: row.sport) {
            let points = RouteMath.decode(stored.polyline)
            if points.count >= 2 { routeSegments = [points.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }] }
        }
        segments = routeSegments
        hr = await repo.workoutHrBuckets(from: row.startTs, to: row.endTs, source: row.source)
        if let pct = WorkoutZones.percents(row.zonesJSON) {
            let minutes = (row.durationS ?? Double(row.endTs - row.startTs)) / 60
            if minutes > 0 { zones = pct.map { minutes * $0 / 100 }; zonesImported = true }
        }
        if zones == nil {
            zones = await repo.workoutZoneMinutes(from: row.startTs, to: row.endTs, zoneSet: profile.hrZoneSet,
                                                  source: row.source)
        }
        recovery = await repo.workoutHeartRateRecovery(from: row.startTs, to: row.endTs,
                                                       maxHR: Double(profile.hrMax), source: row.source)
    }
}
