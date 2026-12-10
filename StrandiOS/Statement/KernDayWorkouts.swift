import SwiftUI
import Combine
import StrandCore
import StrandDesign
import WhoopStore

// LOCAL PATCH 95 (not upstream): the workouts of a span of days as one row each, shared by Energy, Summary
// and Me. A tap opens Kern's summary (map, splits) for a workout Kern recorded, Kern's workout page (patch 98)
// for any other (detected, imported).

struct KernDayWorkout: Identifiable {
    let row: WorkoutRow
    let recording: CompletedWorkoutRecording?
    var id: String { "\(row.startTs)|\(row.sport)|\(row.source)" }
}

enum KernDayWorkouts {
    /// The workouts starting in the `days` local days from `from`'s day on, newest first.
    @MainActor
    static func load(repo: Repository, from: Date, days: Int = 1) async -> [KernDayWorkout] {
        let dayStart = Calendar.current.startOfDay(for: from)
        let start = Int(dayStart.timeIntervalSince1970)
        let end = Int((Calendar.current.date(byAdding: .day, value: days, to: dayStart) ?? dayStart)
            .timeIntervalSince1970)
        let back = max(1, Calendar.current.dateComponents([.day], from: dayStart, to: Date()).day ?? 0) + 2
        let rows = await repo.workoutRows(days: back, reconcileHrCap: 0)
            .filter { $0.startTs >= start && $0.startTs < end }
            .sorted { $0.startTs > $1.startTs }
        var out: [KernDayWorkout] = []
        for row in rows {
            let recording = (try? await repo.workoutRecordings(for: row))?.first
            out.append(KernDayWorkout(row: row, recording: recording))
        }
        return out
    }
}

/// One workout: icon, name, start · length · distance · steps, kcal.
/// LOCAL PATCH 264: how hard it was at a glance. The figure on the right is the workout's Strain (kcal where it has
/// none; kcal is one tap in), and a thin bar under the line is its time in each heart zone. Lifting names its sets,
/// cardio its distance.
struct KernWorkoutListRow: View {
    let item: KernDayWorkout
    var showsDay = false
    /// LOCAL PATCH 195: under a month's heading (the Workouts page) the day of the month goes with the weekday,
    /// "Mon 30 · 11:50"; a week's list (Me) says "Mon 11:50".
    var datesDay = false
    var dim: Color = Statement.dim
    /// LOCAL PATCH 264: a lifting session's own name and its sets, from History.
    var title: String? = nil
    var extra: String? = nil
    @AppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = EffortScale.hundred.rawValue

    var body: some View {
        let row = item.row
        let start = Date(timeIntervalSince1970: TimeInterval(row.startTs))
        var parts: [String] = datesDay ? [start.formatted(.dateTime.weekday(.abbreviated).day()), Statement.clock(start)]
            : [showsDay ? start.formatted(.dateTime.weekday(.abbreviated)) + " " + Statement.clock(start) : Statement.clock(start)]
        if let seconds = row.durationS { parts.append(Statement.duration(minutes: seconds / 60)) }
        if let extra { parts.append(extra) }
        if let meters = row.distanceM, meters > 0 { parts.append(String(format: "%.2f km", locale: .current, meters / 1_000)) }
        let strain = row.strain.map { ForgeToday.effortText($0, scale: UnitPrefs.resolveEffortScale(effortScaleRaw)) }
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: WorkoutTypeIconography.systemSymbolName(for: row.sport))
                .font(.kern(size: 15, .semibold))
                .foregroundStyle(Statement.energy)
                .frame(width: 34, height: 34)
                .background(Statement.energy.opacity(0.18), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title ?? KernWorkoutTitle.title(row: row, gps: item.recording?.route != nil))
                        .font(.kern(.body, .semibold)).lineLimit(1)
                    Spacer(minLength: 8)
                    Text(strain ?? Statement.whole(row.energyKcal)).font(.kern(.body, .bold)).monospacedDigit()
                }
                HStack(alignment: .firstTextBaseline) {
                    Text(parts.joined(separator: " · ")).font(.kern(.footnote)).foregroundStyle(dim).lineLimit(1)
                    Spacer(minLength: 8)
                    Text(strain == nil ? "kcal" : "strain").font(.kern(.footnote)).foregroundStyle(dim)
                }
                KernZoneStrip(row: row).padding(.top, 5)
            }
            Image(systemName: "chevron.right").font(.kern(.footnote, .semibold)).foregroundStyle(dim)
                .padding(.top, 10)
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// LOCAL PATCH 264: a workout's minutes in each heart zone as one thin bar, the zones' own colours, nothing where
/// there is no heart rate. The imported split where the row has one, otherwise worked out from the strap, as the
/// workout's page does (`KernWorkout`); kept per workout so a list does not read them again.
struct KernZoneStrip: View {
    let row: WorkoutRow
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    @State private var minutes: [Double]?
    @MainActor private static var cache: [String: [Double]] = [:]
    private static let colors: [Color] = Array(Statement.zoneColors.dropFirst())

    private var key: String { "\(row.startTs)|\(row.endTs)|\(row.source)" }

    var body: some View {
        Group {
            if let minutes, minutes.reduce(0, +) > 0.5 {
                GeometryReader { geo in
                    let total = minutes.reduce(0, +)
                    HStack(spacing: 1.5) {
                        ForEach(minutes.indices, id: \.self) { i in
                            if minutes[i] > 0 {
                                Rectangle().fill(Self.colors[min(i, Self.colors.count - 1)])
                                    .frame(width: max(2, (geo.size.width - 6) * minutes[i] / total))
                            }
                        }
                    }
                }
                .frame(height: 5)
                .clipShape(Capsule())
                .accessibilityHidden(true)
            } else {
                Color.clear.frame(height: 5)
            }
        }
        .task(id: key) { await load() }
    }

    private func load() async {
        if let cached = Self.cache[key] { minutes = cached; return }
        var found: [Double]?
        if let pct = WorkoutZones.percents(row.zonesJSON) {
            let length = (row.durationS ?? Double(row.endTs - row.startTs)) / 60
            if length > 0 { found = pct.map { length * $0 / 100 } }
        }
        if found == nil {
            found = await repo.workoutZoneMinutes(from: row.startTs, to: row.endTs, zoneSet: profile.hrZoneSet, source: row.source)
        }
        Self.cache[key] = found ?? []
        minutes = found
    }
}

extension View {
    /// The sheet a tapped workout opens.
    /// LOCAL PATCH 208: the one detail page (`KernWorkoutDetailSheet`), which shows the sets of a lifting
    /// session and otherwise opens a recording's summary or Kern's workout page as before.
    func kernWorkoutSheet(_ item: Binding<KernDayWorkout?>) -> some View {
        sheet(item: item) { workout in
            KernWorkoutDetailSheet(item: KernHistoryItem(row: workout.row, recording: workout.recording, session: nil,
                                                         templates: [:], rowless: false)) { item.wrappedValue = nil }
        }
    }
}

/// LOCAL PATCH 267: the little the Strain pages need from `AppModel` (a running workout, the last one saved),
/// published only when that changes. `AppModel` publishes several times a second while the strap streams heart
/// rate; a page observing it whole was rebuilt that often, charts and lists included.
@MainActor
final class KernWorkoutWatch: ObservableObject {
    static let shared = KernWorkoutWatch()

    /// The running workout, refreshed when it starts, ends, pauses or resumes (its clock reads `start` itself).
    @Published private(set) var active: AppModel.ActiveWorkout?
    @Published private(set) var activeUsesGPS = false
    /// The last saved workout's start, 0 for none: the pages read their workouts again when it changes.
    @Published private(set) var lastStart = 0

    private var bound = false
    private var cancellables: Set<AnyCancellable> = []

    /// Starts following the app model; safe to call on every appear.
    func bind() {
        guard !bound, let model = AppModel.shared else { return }
        bound = true
        model.$activeWorkout
            .map { $0.map { "\($0.id)|\($0.sport)|\($0.isPaused)|\($0.pausedAt?.timeIntervalSince1970 ?? 0)" } }
            .removeDuplicates()
            .sink { [weak self, weak model] _ in
                guard let self, let model else { return }
                self.active = model.activeWorkout
                self.activeUsesGPS = model.activeWorkoutUsesGPS
            }
            .store(in: &cancellables)
        model.$lastWorkout
            .map { $0?.startTs ?? 0 }
            .removeDuplicates()
            .sink { [weak self] start in self?.lastStart = start }
            .store(in: &cancellables)
    }
}
