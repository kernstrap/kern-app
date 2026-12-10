// LOCAL PATCH 199 (upstream 4675c8503)
import XCTest
import StrandAnalytics
@testable import Strand

final class StressStateKeeperTests: XCTestCase {
    private typealias State = StressOnsetDetector.State
    private final class Writes { var states: [State] = [] }
    private let start = Date(timeIntervalSince1970: 1_000_000)

    private func make(_ writes: Writes) -> StressStateKeeper {
        StressStateKeeper(load: { .initial }, save: { writes.states.append($0) })
    }

    func testTenMinutesOfPacketsWriteOnceAMinute() {
        let writes = Writes()
        var keeper = make(writes)
        for second in 0...600 {
            keeper.advance(to: State(baselineRMSSD: 40 + Double(second)), at: start.addingTimeInterval(Double(second)))
        }
        XCTAssertEqual(writes.states.count, 10)
        XCTAssertEqual(keeper.state.baselineRMSSD, 640)
    }

    func testANudgeIsWrittenAtOnce() {
        for earlier in [false, true] {
            let writes = Writes()
            var keeper = make(writes)
            if earlier { keeper.advance(to: State(baselineRMSSD: 40), at: start) }
            let fired = State(baselineRMSSD: 41, wasBelow: true, lastFireAt: 1_000_001)
            keeper.advance(to: fired, at: start.addingTimeInterval(1))
            XCTAssertEqual(writes.states, [fired])
        }
    }

    func testLeavingTheAppWritesTheOutstandingStateOnce() {
        let writes = Writes()
        var keeper = make(writes)
        keeper.advance(to: State(baselineRMSSD: 40), at: start)
        keeper.flush(at: start)
        keeper.flush(at: start)
        XCTAssertEqual(writes.states, [State(baselineRMSSD: 40)])
    }

    func testAnUnchangedStateIsNeverWritten() {
        let writes = Writes()
        var keeper = make(writes)
        for second in 0...200 { keeper.advance(to: .initial, at: start.addingTimeInterval(Double(second))) }
        XCTAssertTrue(writes.states.isEmpty)
    }

    func testAClockSetBackDoesNotHoldTheNextWriteOff() {
        let writes = Writes()
        var keeper = make(writes)
        keeper.advance(to: State(baselineRMSSD: 40), at: start)
        keeper.advance(to: State(baselineRMSSD: 41), at: start.addingTimeInterval(-3600))
        XCTAssertEqual(writes.states.count, 1)
    }
}
