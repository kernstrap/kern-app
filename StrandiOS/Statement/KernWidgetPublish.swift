import Foundation
import WidgetKit
import StrandDesign
import WhoopStore

// LOCAL PATCH (not upstream): hands the Kern widgets the day the app is showing.
@MainActor
enum KernWidgetPublish {
    private static var last: KernWidgetSnapshot?

    static func publish(_ day: StatementDay, usualActive: Double? = nil) {
        guard day.loaded, day.isToday else { return }
        var snapshot = KernWidgetSnapshot(updated: day.now.timeIntervalSince1970, day: Repository.localDayKey(day.now))
        snapshot.active = day.active
        snapshot.resting = day.resting
        snapshot.total = day.total
        snapshot.usualActive = usualActive ?? last?.usualActive
        snapshot.hourly = day.hourly
        snapshot.steps = day.steps
        if let night = day.night {
            snapshot.asleepMin = night.stages.asleep
            snapshot.inBedMin = night.stages.total
            snapshot.deepMin = night.stages.deep
            snapshot.remMin = night.stages.rem
            snapshot.lightMin = night.stages.light
            snapshot.awakeMin = night.stages.awake
            snapshot.bedTs = night.session.effectiveStartTs
            snapshot.wakeTs = night.session.endTs
            snapshot.nightOpen = day.nightOpen ? true : nil   // LOCAL PATCH 119
        }
        snapshot.rest = day.rest
        snapshot.restingHr = day.restingHr
        snapshot.hrv = day.hrv
        snapshot.latestBpm = day.latestHr
        snapshot.latestAt = day.newestAt?.timeIntervalSince1970
        snapshot.hrLow = day.hrLow
        snapshot.hrHigh = day.hrHigh
        snapshot.curve = curve(day)
        snapshot.charge = day.charge

        // Only what changed is worth a redraw: iOS meters how often a widget may reload.
        var compared = snapshot
        compared.updated = last?.updated ?? 0
        if let last, compared == last, snapshot.updated - last.updated < 900 { return }
        guard snapshot.save() else { return }
        last = snapshot
        for kind in KernWidgetSnapshot.kinds { WidgetCenter.shared.reloadTimelines(ofKind: kind) }
    }

    /// The day's heart rate as 48 half-hour means, 0 for a half hour with no reading.
    private static func curve(_ day: StatementDay) -> [Double] {
        var sums = [Double](repeating: 0, count: 48), counts = [Double](repeating: 0, count: 48)
        let start = Int(day.dayStart.timeIntervalSince1970)
        for bucket in day.hr {
            let slot = (bucket.ts - start) / 1_800
            guard sums.indices.contains(slot) else { continue }
            sums[slot] += bucket.bpm
            counts[slot] += 1
        }
        return zip(sums, counts).map { $1 > 0 ? ($0 / $1).rounded() : 0 }
    }
}
