import SwiftUI
import StrandAnalytics
import StrandCore
import StrandDesign
import WhoopStore

// LOCAL PATCH 120 (not upstream): add a workout afterwards from what the strap recorded. The strap banks
// heart rate around the clock, so a session nobody started can still be logged: pick the sport, the day and
// the span on that day's heart-rate curve (upstream's `WorkoutSpanPicker`, which also shades what activity
// detection found), and Kern scores the span on save the way a live session is scored when it ends
// (`AppModel.endWorkout`): average and peak heart rate, Effort (`StrainScorer.strain` with today's resting
// rate), active kcal (`WorkoutEnergyEstimate.boutKcal`) and the phone's step count for the span. Upstream's
// own sheet saves only what is typed, so its rows carry no Effort or kcal. Stored as source "manual" through
// `Repository.saveManualWorkout`, the same path upstream's sheet uses.

/// What the strap says about a span.
struct KernPastWorkoutScore: Equatable {
    var samples = 0
    var avgHr: Int?
    var maxHr: Int?
    var strain: Double?
    var kcal: Double?
    var steps: Int?

    @MainActor
    static func score(repo: Repository, profile: ProfileStore, sport: String, start: Date, end: Date) async -> Self {
        let from = Int(start.timeIntervalSince1970), to = Int(end.timeIntervalSince1970)
        guard to > from else { return Self() }
        let samples = await repo.hrSamples(from: from, to: to)
        var out = Self(samples: samples.count)
        guard samples.count >= 2 else { return out }
        let bpms = samples.map(\.bpm)
        out.avgHr = Int((Double(bpms.reduce(0, +)) / Double(bpms.count)).rounded())
        out.maxHr = bpms.max()
        let restingHR = repo.today?.restingHr.map(Double.init) ?? StrainScorer.defaultRestingHR
        out.strain = StrainScorer.strain(samples, maxHR: Double(profile.hrMax), restingHR: restingHR,
                                         lowIntensity: .counted)
        let peakMET = repo.latestEnergyPeakMET.flatMap { latest in
            WorkoutEnergyDisplay.peakMET(on: Repository.localDayKey(start), in: [latest.day: latest.peakMET])
        }
        let kcal = WorkoutEnergyEstimate.boutKcal(samples, sport: sport, profile: Repository.analyticsProfile(profile),
                                                  hrMax: Double(profile.hrMax), restingHR: restingHR,
                                                  peakMET: peakMET, distanceM: nil)
        out.kcal = kcal > 0 ? kcal : nil
        out.steps = await WorkoutPedometer.steps(fromSec: from, toSec: to).flatMap { $0 > 0 ? $0 : nil }
        return out
    }
}

struct KernPastWorkoutSheet: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = EffortScale.hundred.rawValue

    @State private var sport: String
    @State private var day: Date
    @State private var start: Date
    @State private var end: Date
    @State private var score = KernPastWorkoutScore()
    @State private var scoring = false
    @State private var showSports = false
    /// LOCAL PATCH 121: a walk, run or ride added afterwards has no route, so the wearer says where it was.
    @State private var outdoor = true
    @State private var saving = false
    @State private var failed = false
    /// Changes when the day changes, so the span picker starts over on the new day's curve.
    @State private var pickerID = UUID()

    var onSaved: (() -> Void)? = nil
    /// LOCAL PATCH 123: a found activity being added; saving confirms it instead of logging a new one.
    private var suggestion: ActivitySuggestions.Suggestion?
    /// LOCAL PATCH 208: where the found activity was answered from (a notification, the inbox, Today).
    private var origin: ActivitySuggestionAnswer.Origin = .today

    /// LOCAL PATCH 123: opened on a found activity's span, with the sport it was saved as before.
    /// LOCAL PATCH 208: and the origin, now that the notification and the inbox open this sheet too.
    init(suggestion: ActivitySuggestions.Suggestion, sport: String, origin: ActivitySuggestionAnswer.Origin = .today,
         onSaved: (() -> Void)? = nil) {
        let start = Date(timeIntervalSince1970: TimeInterval(suggestion.start))
        _sport = State(initialValue: sport)
        _day = State(initialValue: Calendar.current.startOfDay(for: start))
        _start = State(initialValue: start)
        _end = State(initialValue: Date(timeIntervalSince1970: TimeInterval(suggestion.end)))
        self.suggestion = suggestion
        self.origin = origin
        self.onSaved = onSaved
    }

    init(day: Date = Date(), onSaved: (() -> Void)? = nil) {
        let span = Self.defaultSpan(on: day)
        _sport = State(initialValue: RecentSportsPrefs.recent().first ?? "Walking")
        _day = State(initialValue: Calendar.current.startOfDay(for: day))
        _start = State(initialValue: span.start)
        _end = State(initialValue: span.end)
        self.onSaved = onSaved
    }

    /// The last 45 minutes today; 17:00 to 17:45 on an earlier day.
    static func defaultSpan(on day: Date, now: Date = Date()) -> (start: Date, end: Date) {
        let calendar = Calendar.current
        if calendar.isDate(day, inSameDayAs: now) {
            let end = now.addingTimeInterval(-60)
            return (end.addingTimeInterval(-45 * 60), end)
        }
        let start = calendar.date(bySettingHour: 17, minute: 0, second: 0, of: day) ?? day
        return (start, start.addingTimeInterval(45 * 60))
    }

    private var minutes: Int { max(0, Int(end.timeIntervalSince(start) / 60)) }
    private var validSpan: Bool { end > start && end <= Date() && minutes >= 1 && minutes <= 24 * 60 }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    StatementSectionLabel(text: "Activity")
                    StatementCard {
                        Button { showSports = true } label: {
                            HStack(spacing: 12) {
                                Image(systemName: WorkoutTypeIconography.systemSymbolName(for: sport))
                                    .font(.kern(size: 15, .semibold)).foregroundStyle(Statement.energy)
                                    .frame(width: 34, height: 34).background(Statement.energy.opacity(0.18), in: Circle())
                                Text(KernWorkoutTitle.title(sport: sport, gps: outdoor)).font(.kern(.body, .semibold))
                                Spacer()
                                Text("Change").font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                                Image(systemName: "chevron.right").font(.kern(.footnote, .semibold)).foregroundStyle(Statement.dim)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.kernPlain)
                        if KernWorkoutPlace.hasPlace(sport) {
                            StatementRule().padding(.vertical, 10)
                            Picker("Where", selection: $outdoor) {
                                Text("Outdoor").tag(true)
                                Text("Indoor").tag(false)
                            }
                            .pickerStyle(.segmented)
                        }
                    }

                    StatementSectionLabel(text: "When")
                    StatementCard {
                        DatePicker("Day", selection: $day, in: ...Date(), displayedComponents: .date)
                            .padding(.vertical, 4)
                        StatementRule()
                        DatePicker("Start", selection: $start, in: ...Date(), displayedComponents: .hourAndMinute)
                            .padding(.vertical, 4)
                        StatementRule()
                        DatePicker("End", selection: $end, in: ...Date(), displayedComponents: .hourAndMinute)
                            .padding(.vertical, 4)
                    }
                    .tint(Statement.energy)

                    StatementCard {
                        WorkoutSpanPicker(repo: repo, start: $start, end: $end, editing: nil)
                            .id(pickerID)
                        Text("Drag on the curve to set the start and end. Shaded bands are activity Kern noticed.")
                            .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.top, 8)
                    }

                    StatementSectionLabel(text: "From the strap")
                    StatementCard { scoreBlock }

                    Text("Strain, calories and heart rate are worked out from what the strap recorded in this span, as for a workout you started. Steps come from the phone, if it was with you.")
                        .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 16)
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 100)
            }
            .background(Statement.ground.ignoresSafeArea())
            .navigationTitle(suggestion == nil ? "Add a past workout" : "Add found activity")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom) {
                Button(action: save) {
                    Text(saving ? "Saving…" : "Add \(KernWorkoutTitle.title(sport: sport, gps: outdoor))")
                        .font(.kern(.body, .semibold))   // LOCAL PATCH 184: shared size
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .foregroundStyle(.black)
                        .background(Statement.energy.opacity(canSave ? 1 : 0.35),
                                    in: RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous))   // LOCAL PATCH 184: shared size
                }
                .buttonStyle(.kernPlain)
                .disabled(!canSave)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }
            .sheet(isPresented: $showSports) {
                KernSportListSheet(title: "Activity") { picked in
                    sport = picked.name
                    showSports = false
                }
            }
            .alert("The workout was not added", isPresented: $failed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Check that it ends before now and is between one minute and a day long.")
            }
            .onChange(of: day) { _, newDay in moveSpan(to: newDay) }
            .onChange(of: start) { _, newStart in
                // The time pickers keep their own day; hold both on the chosen day, end after start.
                let fixed = Self.onDay(newStart, day)
                if fixed != newStart { start = fixed }
                if end <= start { end = min(Date(), start.addingTimeInterval(30 * 60)) }
            }
            .onChange(of: end) { _, newEnd in
                var fixed = Self.onDay(newEnd, day)
                if fixed <= start { fixed = fixed.addingTimeInterval(86_400) }   // past midnight
                if fixed != newEnd { end = fixed }
            }
            .task(id: "\(sport)|\(Int(start.timeIntervalSince1970))|\(Int(end.timeIntervalSince1970))") {
                scoring = true
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                let result = await KernPastWorkoutScore.score(repo: repo, profile: profile, sport: sport,
                                                              start: start, end: end)
                guard !Task.isCancelled else { return }
                score = result
                scoring = false
            }
        }
    }

    private var canSave: Bool { validSpan && !saving }

    @ViewBuilder private var scoreBlock: some View {
        if !validSpan {
            Text(end > Date() ? "The end is still to come." : "Set an end after the start.")
                .font(.kern(.subheadline)).foregroundStyle(Statement.dim)
        } else if score.samples < 2 && !scoring {
            Text("No heart rate from the strap in this span. It is added with its length only.")
                .font(.kern(.subheadline)).foregroundStyle(Statement.dim)
        } else {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], alignment: .leading,
                      spacing: 12) {
                cell("Time", Statement.duration(minutes: Double(minutes)), "")
                cell("Strain", effortText, "")
                cell("Active", score.kcal.map { Statement.whole($0) } ?? "–", "kcal")
                cell("Average", score.avgHr.map(String.init) ?? "–", "bpm")
                cell("Peak", score.maxHr.map(String.init) ?? "–", "bpm")
                cell("Steps", score.steps.map { $0.formatted(.number) } ?? "–", "")
            }
            .opacity(scoring ? 0.45 : 1)
            .animation(.easeOut(duration: 0.2), value: scoring)
        }
    }

    private func cell(_ label: String, _ value: String, _ unit: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.kern(.footnote)).foregroundStyle(Statement.dim)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value).font(.kern(.title3, .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                if !unit.isEmpty { Text(unit).font(.kern(.footnote)).foregroundStyle(Statement.dim) }
            }
        }
    }

    private var effortText: String {
        guard let strain = score.strain else { return "–" }
        let scale = UnitPrefs.resolveEffortScale(effortScaleRaw)
        return String(format: scale == .whoop ? "%.1f" : "%.0f", locale: .current, UnitFormatter.effortValue(strain, scale: scale))
    }

    /// The same clock time on another day.
    static func onDay(_ time: Date, _ day: Date) -> Date {
        let calendar = Calendar.current
        let parts = calendar.dateComponents([.hour, .minute], from: time)
        return calendar.date(bySettingHour: parts.hour ?? 0, minute: parts.minute ?? 0, second: 0, of: day) ?? time
    }

    private func moveSpan(to newDay: Date) {
        let length = max(60, end.timeIntervalSince(start))
        var newStart = Self.onDay(start, newDay)
        var newEnd = newStart.addingTimeInterval(length)
        if newEnd > Date() { (newStart, newEnd) = Self.defaultSpan(on: newDay) }
        start = newStart
        end = newEnd
        pickerID = UUID()
    }

    private func save() {
        guard canSave else { return }
        saving = true
        Task {
            let fresh = await KernPastWorkoutScore.score(repo: repo, profile: profile, sport: sport, start: start, end: end)
            guard let base = WorkoutSource.buildManualRowFromSpan(start: start, end: end, sport: sport,
                                                                  avgHr: fresh.avgHr, energyKcal: fresh.kcal) else {
                saving = false; failed = true; return
            }
            let row = WorkoutRow(startTs: base.startTs, endTs: base.endTs, sport: base.sport, source: base.source,
                                 durationS: base.durationS, energyKcal: base.energyKcal, avgHr: base.avgHr,
                                 maxHr: fresh.maxHr, strain: fresh.strain, distanceM: nil, zonesJSON: nil,
                                 notes: nil, steps: fresh.steps)
            if let suggestion {
                // LOCAL PATCH 123: saved under the confirmed-suggestion source with the answer pointing at it.
                await ActivitySuggestionCenter.shared.confirm(suggestion, row: row, origin: origin)   // LOCAL PATCH 208
            } else {
                await repo.saveManualWorkout(row)
            }
            KernWorkoutPlace.set(startTs: row.startTs, sport: row.sport, outdoor: outdoor && KernWorkoutPlace.hasPlace(row.sport))
            RecentSportsPrefs.recordSelection(sport)
            saving = false
            onSaved?()
            dismiss()
        }
    }
}
