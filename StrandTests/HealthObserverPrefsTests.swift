import XCTest
@testable import Strand

/// LOCAL PATCH 274: the quiet-observers fallback decision, pinned without HealthKit.
///
/// HealthKit has no simulator support and the predicate-on-observer behavior cannot be verified
/// off-device, so the bridge arms a once-per-process safety net: an observer delivery WITH an error
/// while the predicate is armed most likely means HealthKit rejected the query, and the bridge falls
/// back to the historical nil-predicate observers instead of silently losing background ingestion.
/// These are the edges of that decision. The expensive half is that it can only fire ONCE.
final class HealthObserverPrefsTests: XCTestCase {

    /// The fallback fires only on the exact combination: an error, delivered by a predicated query,
    /// with the fallback not yet spent.
    func testFallbackFiresOnlyOnErrorWhilePredicatedAndUnused() {
        let err = NSError(domain: HKErrorTestDomain, code: 1)
        XCTAssertTrue (HealthObserverPrefs.fallsBackToUnpredicatedObservers(
            error: err, armedWithPredicate: true, fallbackAlreadyUsed: false))
        // No error: a healthy predicated delivery must NEVER tear anything down.
        XCTAssertFalse(HealthObserverPrefs.fallsBackToUnpredicatedObservers(
            error: nil, armedWithPredicate: true, fallbackAlreadyUsed: false))
    }

    /// A transient error on an UNpredicated observer (the behavior every build has always had) must
    /// not trigger the fallback. There is nothing to fall back FROM, and tearing down healthy
    /// historical observers on a hiccup would be a regression worse than the hiccup.
    func testUnpredicatedObserversNeverFallBack() {
        let err = NSError(domain: HKErrorTestDomain, code: 1)
        XCTAssertFalse(HealthObserverPrefs.fallsBackToUnpredicatedObservers(
            error: err, armedWithPredicate: false, fallbackAlreadyUsed: false))
    }

    /// The fallback fires at most once per process: a SECOND error (even on a still-predicated
    /// query) is treated as noise, not as a rejection. Without this the observers would flap on
    /// every transient error.
    func testFallbackIsSpentAfterOneUse() {
        let err = NSError(domain: HKErrorTestDomain, code: 1)
        XCTAssertFalse(HealthObserverPrefs.fallsBackToUnpredicatedObservers(
            error: err, armedWithPredicate: true, fallbackAlreadyUsed: true))
    }

    /// LOCAL PATCH 280: a locked phone (HealthKit's database-inaccessible error) is not a rejection of
    /// the predicate and must never spend the fallback. Overnight that would turn quiet mode off on
    /// the first locked wake.
    func testLockedDatabaseNeverFallsBack() {
        let locked = NSError(domain: HealthObserverPrefs.healthKitErrorDomain,
                             code: HealthObserverPrefs.databaseInaccessibleCode)
        XCTAssertFalse(HealthObserverPrefs.fallsBackToUnpredicatedObservers(
            error: locked, armedWithPredicate: true, fallbackAlreadyUsed: false))
        // Any other HealthKit error on a predicated query still falls back.
        let invalid = NSError(domain: HealthObserverPrefs.healthKitErrorDomain, code: 3)
        XCTAssertTrue(HealthObserverPrefs.fallsBackToUnpredicatedObservers(
            error: invalid, armedWithPredicate: true, fallbackAlreadyUsed: false))
        XCTAssertEqual(HealthObserverPrefs.fallbackTag(invalid), "HK3")
    }
}

/// A domain constant standing in for `HKError`'s: the decision only ever sees "an error or not",
/// never HealthKit's domain, so the test must not import HealthKit (which StrandTests does not link
/// for macOS runs).
private let HKErrorTestDomain = "noop.test.healthkit"