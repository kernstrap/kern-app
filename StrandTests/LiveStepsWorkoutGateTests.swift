import XCTest
@testable import Strand

/// LOCAL PATCH 196 (workouts only): Live Steps (WHOOP 5.0/MG 0xA0) follows the workout. The rules live in the pure
/// `LiveStepsGate`; the display gate in `LiveState.displayedSteps`. No strap involved.
@MainActor
final class LiveStepsWorkoutGateTests: XCTestCase {
    private func inputs(workout: Bool = true, enabled: Bool = true, firmwareOK: Bool = true, connected: Bool = true,
                        gateDone: Bool = true, on: Bool = false, backfilling: Bool = false) -> LiveStepsGate.Inputs {
        LiveStepsGate.Inputs(workoutActive: workout, enabled: enabled, firmwareOK: firmwareOK, connected: connected,
                             gateDone: gateDone, onThisLink: on, backfilling: backfilling)
    }

    func testWorkoutStartSendsOn() {
        XCTAssertEqual(LiveStepsGate.action(inputs()), .sendOn)
        XCTAssertEqual(LiveStepsGate.action(inputs(on: true)), .none, "already on: nothing twice")
    }

    func testNoWorkoutNothingIsSent() {
        XCTAssertEqual(LiveStepsGate.action(inputs(workout: false)), .none)
        XCTAssertEqual(LiveStepsGate.idleStatus(inputs(workout: false)), .waitingForWorkout)
    }

    func testWorkoutEndSendsOff() {
        XCTAssertEqual(LiveStepsGate.action(inputs(workout: false, on: true)), .sendOff)
    }

    func testSettingOffSendsOffMidWorkout() {
        XCTAssertEqual(LiveStepsGate.action(inputs(enabled: false, on: true)), .sendOff)
        XCTAssertEqual(LiveStepsGate.action(inputs(enabled: false)), .none)
        XCTAssertEqual(LiveStepsGate.idleStatus(inputs(enabled: false)), .switchedOff)
    }

    func testOldOrUnknownFirmwareIsNeverSentOn() {
        XCTAssertEqual(LiveStepsGate.action(inputs(firmwareOK: false)), .none)
        XCTAssertEqual(LiveStepsGate.idleStatus(inputs(firmwareOK: false)), .firmwareTooOld)
        XCTAssertEqual(LiveStepsGate.action(inputs(gateDone: false)), .none, "firmware not known on this link yet")
        XCTAssertNil(LiveStepsGate.idleStatus(inputs(gateDone: false)))
    }

    /// A reconnect mid-workout: the new link has no ON yet; once its firmware gate ran, ON goes out again.
    func testReconnectMidWorkoutReenables() {
        XCTAssertEqual(LiveStepsGate.action(inputs(connected: false, gateDone: false)), .none)
        XCTAssertEqual(LiveStepsGate.action(inputs(gateDone: false)), .none)
        XCTAssertEqual(LiveStepsGate.action(inputs()), .sendOn)
    }

    func testOnWaitsForTheOffloadButOffDoesNot() {
        XCTAssertEqual(LiveStepsGate.action(inputs(backfilling: true)), .deferUntilOffloadEnds)
        XCTAssertEqual(LiveStepsGate.action(inputs(workout: false, on: true, backfilling: true)), .sendOff)
    }

    func testDisconnectedNeverSends() {
        XCTAssertEqual(LiveStepsGate.action(inputs(connected: false)), .none)
        XCTAssertNil(LiveStepsGate.idleStatus(inputs(connected: false)))
    }

    // MARK: display

    /// Live steps reach the day's figure only while a workout runs; outside one it is the stored total.
    func testFigureAddsLiveStepsOnlyDuringAWorkout() {
        let live = LiveState()
        live.liveStepsStatus = .requested
        for s in 0...50 { live.noteLiveStepsCounter(1_000 + 2 * s, at: 10_000 + s) }   // 100 ticks, one bout
        XCTAssertEqual(live.displayedSteps(stored: 3_000, storedThroughTs: 9_000, dayStart: 0, ticksPerStep: 1,
                                           eligible: true), 3_000, "no workout: the stored total")
        live.setLiveStepsInWorkout(true)
        XCTAssertEqual(live.displayedSteps(stored: 3_000, storedThroughTs: 9_000, dayStart: 0, ticksPerStep: 1,
                                           eligible: true), 3_100)
        XCTAssertEqual(live.displayedSteps(stored: 3_000, storedThroughTs: 9_000, dayStart: 0, ticksPerStep: 1,
                                           eligible: false), 3_000, "a phone count is shown as it is")
        XCTAssertEqual(live.displayedSteps(stored: 3_100, storedThroughTs: 10_100, dayStart: 0, ticksPerStep: 1,
                                           eligible: true), 3_100, "history covers the walk: nothing added twice")
        XCTAssertEqual(live.liveStepsSince(10_000, ticksPerStep: 1), 100)
        live.setLiveStepsInWorkout(false)
        XCTAssertNil(live.liveStepsSince(10_000, ticksPerStep: 1))
    }
}
