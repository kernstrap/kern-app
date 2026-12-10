import Foundation
import StrandAnalytics
import StrandCore
import WhoopStore

// LOCAL PATCH (not upstream): the one place a Kern screen gets a night's sleep need from
// (`KernSleepNeed`: usual need + debt + the day's effort − its naps). The Sleep page's tile, its chart line,
// the Tonight card and Today's Summary all read it here, so no two of them can name a different need.
@MainActor
enum KernNeed {

    /// Minutes asleep in each wake day's naps, from the same grouping the Sleep page's nap card uses.
    static func napsByDay(_ presentation: SleepPresentation?) -> [String: Double] {
        guard let presentation else { return [:] }
        return SleepModel.napSleepMinutesByDay(navDays: presentation.groups,
                                               habitualMidsleepSec: presentation.habitualMidsleepSec)
    }

    /// The wake day of the night still to come: the one after today's (04:00 boundary).
    static func tonightWakeDay(now: Date = Date()) -> String {
        HealthspanWindow.dayKey(Repository.logicalDayKey(now), plus: 1)
    }

    /// The need of the night that ends on `wakeDay`. `effortBefore` is the Effort of the day before it; for a
    /// past night pass nil and the stored one is read.
    static func night(wakeDay: String, days: [DailyMetric], restTraits: RestTraitLookup,
                      napsByDay: [String: Double], effortBefore: Double? = nil) -> KernSleepNeed.Breakdown {
        let dayBefore = HealthspanWindow.dayKey(wakeDay, plus: -1)
        let before = days.filter { $0.day < wakeDay }.sorted { $0.day < $1.day }.suffix(30)
        let nights = before.map { d in
            (day: d.day, sleptMin: SleepDebt.creditedSleepMin(mainSleepMin: d.totalSleepMin,
                                                              napSleepMin: napsByDay[d.day] ?? 0))
        }
        let effort = effortBefore ?? days.first { $0.day == dayBefore }?.strain
        return KernSleepNeed.breakdown(usualMin: restTraits.needMin(forDay: wakeDay), nightsBefore: Array(nights),
                                       effortBefore: effort, napMinBefore: napsByDay[dayBefore] ?? 0)
    }

    /// Tonight's need, with today's Effort as Today shows it (`StatementDay.liveEffort`).
    /// LOCAL PATCH 242: `effort`, when given, is today's Effort as the caller already read it (`.some(nil)` = none
    /// yet); the raw heart rate behind it is then not read a second time.
    static func tonight(repo: Repository, profile: ProfileStore, sleepStore: SleepPresentationStore,
                        now: Date = Date(), effort known: Double?? = .none) async -> KernSleepNeed.Breakdown {
        let presentation = try? await sleepStore.presentation(repo: repo, revision: SleepPresentationRevision(repo: repo))
        let effort: Double?
        if let known { effort = known } else { effort = await StatementDay.liveEffort(repo: repo, profile: profile, now: now) }
        return night(wakeDay: tonightWakeDay(now: now), days: repo.days, restTraits: repo.restTraits,
                     napsByDay: napsByDay(presentation), effortBefore: effort)
    }

    /// "8 h usual, 25 m owed, 10 m for effort, 20 m napped": the parts that are not zero.
    static func parts(_ b: KernSleepNeed.Breakdown) -> String {
        var out = ["\(Statement.duration(minutes: b.usualMin)) usual"]
        if b.debtMin >= 1 { out.append("+ \(Statement.duration(minutes: b.debtMin)) owed") }
        if b.effortMin >= 1 { out.append("+ \(Statement.duration(minutes: b.effortMin)) for strain") }
        if b.napMin >= 1 { out.append("− \(Statement.duration(minutes: b.napMin)) napped") }
        return out.joined(separator: " ")
    }
}
