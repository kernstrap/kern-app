import XCTest
@testable import Strand
import WhoopProtocol

/// LOCAL PATCH 196: packet 0x29 reaches `LiveState`'s live-steps tracker, and a GET_HELLO reply hands its firmware
/// to the per-link gate. Synthetic frames in the WHOOP 5 envelope; no capture of a real strap.
@MainActor
final class FrameRouterLiveStepsTests: XCTestCase {
    private func stepsFrame(_ counter: Int) -> [UInt8] {
        var payload = [UInt8](repeating: 0, count: 21)
        payload[9] = UInt8(counter & 0xFF)
        payload[10] = UInt8((counter >> 8) & 0xFF)
        return puffinCommandFrame(cmd: 0, seq: 3, payload: payload, type: Whoop5LiveSteps.packetType)
    }

    private func helloReply(bodyLength: Int) -> [UInt8] {
        var pay = [UInt8(0x22), 1] + [UInt8](repeating: 0x20, count: bodyLength)
        pay[93] = 50; pay[94] = 44; pay[95] = 1; pay[96] = 0
        return puffinCommandFrame(cmd: 0x91, seq: 4, payload: pay, type: 0x24)
    }

    func testStepsPacketsFeedTheTracker() {
        let live = LiveState()
        live.liveStepsStatus = .requested   // Kern sent ON (a workout is running)
        let router = FrameRouter(state: live)
        router.family = .whoop5
        router.handle(frame: stepsFrame(1_000))
        XCTAssertEqual(live.liveStepsLastCounter, 1_000)
        XCTAssertEqual(live.liveStepsStatus, .streaming)
        var bad = stepsFrame(1_010); bad[20] ^= 0xFF
        router.handle(frame: bad)
        XCTAssertEqual(live.liveStepsLastCounter, 1_000, "a frame failing its CRC never reaches the tracker")
    }

    func testSwitchedOffIgnoresStragglers() {
        let live = LiveState()
        live.liveStepsStatus = .switchedOff
        let router = FrameRouter(state: live)
        router.family = .whoop5
        router.handle(frame: stepsFrame(500))
        XCTAssertNil(live.liveStepsLastCounter)
        XCTAssertEqual(live.liveStepsStatus, .switchedOff)
    }

    /// Between workouts (and before the ON on a new link) a strap still streaming is not counted.
    func testPacketsOutsideAWorkoutAreIgnored() {
        for status in [LiveStepsStatus.waitingForWorkout, .notApplicable, .firmwareTooOld] {
            let live = LiveState()
            live.liveStepsStatus = status
            let router = FrameRouter(state: live)
            router.family = .whoop5
            router.handle(frame: stepsFrame(500))
            XCTAssertNil(live.liveStepsLastCounter, "\(status)")
            XCTAssertEqual(live.liveStepsStatus, status)
        }
    }

    func testAWhoop4NeverReadsType41AsSteps() {
        let live = LiveState()
        live.liveStepsStatus = .requested
        let router = FrameRouter(state: live)
        router.family = .whoop4
        router.handle(frame: stepsFrame(500))
        XCTAssertNil(live.liveStepsLastCounter)
    }

    func testHelloReplyReportsItsFirmware() {
        let live = LiveState()
        let router = FrameRouter(state: live)
        router.family = .whoop5
        var seen: [String] = []
        router.onHelloFirmware = { seen.append($0) }
        router.handle(frame: helloReply(bodyLength: 107))
        router.handle(frame: helloReply(bodyLength: 111))
        XCTAssertEqual(seen, ["50.44.1.0", "50.44.1.0"])
        XCTAssertEqual(live.strapFirmware, "50.44.1.0")
    }
}
