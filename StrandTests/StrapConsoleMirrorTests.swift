import XCTest
@testable import Strand

/// Guards that the strap's own console narration actually REACHES the log.
///
/// The bug this exists for was not a decode bug and not a key bug. Both of those were right. Offload
/// frames are routed straight to the Backfiller and never reach `FrameRouter.handle`, and `CONSOLE_LOGS`
/// is an offload type, so the handler that mirrors the text only ever saw the rare console frame arriving
/// outside a sync. Every line worth having (`PullStats`, `History burst success`, `Historical Dump
/// Complete`) is emitted DURING a sync, and was routed past the code meant to surface it.
///
/// Nothing caught that, because nothing asserted the call site existed. Unit tests passed and app-build
/// was green on a feature that could not fire. So this test reads the source: the two offload branches
/// (WHOOP4 and 5/MG are separate paths) must each invoke the carve-out.
@MainActor
final class StrapConsoleMirrorTests: XCTestCase {

    private func bleManagerSource() throws -> String {
        // StrandTests/<this file> → repo root → Strand/BLE/BLEManager.swift
        let here = URL(fileURLWithPath: #filePath)
        let root = here.deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("Strand/BLE/BLEManager.swift")
        return try String(contentsOf: url, encoding: .utf8)
    }

    /// Both offload branches must mirror the console, or one family goes silent mid-sync, which is the
    /// exact shape of the original defect, just per-family instead of everywhere.
    func testBothOffloadBranchesMirrorTheStrapConsole() throws {
        let src = try bleManagerSource()
        let calls = src.components(separatedBy: "router.mirrorStrapConsoleIfPresent(frame: frame)").count - 1
        XCTAssertEqual(calls, 2,
                       "expected the console carve-out in BOTH offload branches (WHOOP4 + 5/MG); "
                       + "found \(calls). Without it the strap's narration is dropped for that family "
                       + "during exactly the sync it describes.")
    }

    /// The carve-out has to sit INSIDE the offload branch, beside the gesture one. If it drifted out to
    /// the live path it would compile, pass the count check above, and still never fire during a sync.
    func testTheCarveOutSitsBesideTheLiveGestureOne() throws {
        let src = try bleManagerSource()
        for part in src.components(separatedBy: "router.mirrorStrapConsoleIfPresent(frame: frame)").dropLast() {
            let tail = String(part.suffix(400))
            XCTAssertTrue(tail.contains("dispatchLiveGestureIfFresh"),
                          "each console carve-out must sit with the live-gesture carve-out inside the "
                          + "offload branch; one appears to have drifted to the live path, where it is "
                          + "redundant with `handle` and silent during a sync")
        }
    }

    // MARK: Ingest gate (console closed = counted, not recorded)

    private func frameRouterSource() throws -> String {
        // StrandTests/<this file> → repo root → Strand/BLE/FrameRouter.swift
        let here = URL(fileURLWithPath: #filePath)
        let root = here.deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("Strand/BLE/FrameRouter.swift")
        return try String(contentsOf: url, encoding: .utf8)
    }

    /// `isWatched` is the gate's source of truth: it must track the watcher count exactly, in both
    /// directions, because `FrameRouter` reads it per chunk.
    func testIsWatchedTracksTheWatcherCount() {
        let console = StrapConsole.shared
        let before = console.isWatched
        console.startWatching()
        XCTAssertTrue(console.isWatched, "a watching page must open the ingest gate")
        console.startWatching()
        XCTAssertTrue(console.isWatched)
        console.stopWatching()
        XCTAssertTrue(console.isWatched, "one watcher left must keep the gate open")
        console.stopWatching()
        XCTAssertEqual(console.isWatched, before,
                       "the gate must close again when the last watcher leaves")
    }

    /// The gate on the offload path must sit BEFORE the decode: parsing first would keep paying the
    /// CRC + FieldBuilder cost for every narration frame of a sync even with the page closed, which
    /// is the whole cost the gate exists to drop. The type-byte peek above it stays.
    func testTheOffloadGateSitsBeforeTheDecode() throws {
        let src = try frameRouterSource()
        let part = src.components(separatedBy: "func mirrorStrapConsoleIfPresent").dropFirst().first ?? ""
        let body = part.components(separatedBy: "\n    func ").first ?? part
        let gate = body.range(of: "StrapConsole.shared.isWatched")
        let parse = body.range(of: "parseFrame(frame, family: family)")
        XCTAssertNotNil(gate, "the mirror carve-out must check isWatched; without it the console "
                            + "ingest never stops when the page is closed")
        XCTAssertNotNil(parse, "expected the mirror carve-out to still decode when watched")
        if let g = gate, let p = parse {
            XCTAssertLessThan(g.lowerBound, p.lowerBound,
                              "the isWatched gate must sit before parseFrame, or a closed console "
                              + "still pays the decode for every narration frame of a sync")
        }
    }

    /// The single choke point (`appendStrapConsole`, the live path) must carry the same gate, and the
    /// suppressed count must be REPORTED rather than vanishing: one line when watching resumes or the
    /// link changes, so a closed console still leaves evidence of the volume it missed. A silent
    /// counter would remove the evidence that the strap was talking at all.
    func testTheLivePathGatesAndTheSuppressedCountIsReported() throws {
        let src = try frameRouterSource()
        let appendPart = src.components(separatedBy: "private func appendStrapConsole").dropFirst().first ?? ""
        let appendBody = appendPart.components(separatedBy: "\n    func ").first ?? appendPart
        XCTAssertTrue(appendBody.contains("StrapConsole.shared.isWatched"),
                      "appendStrapConsole is the one place narration reaches the log; it must gate "
                      + "on isWatched so the live path stops too")
        let flushCalls = src.components(separatedBy: "flushSuppressedConsoleCount()").count - 1
        XCTAssertGreaterThanOrEqual(flushCalls, 3,
                                    "expected the summary flush at the definition, the resume boundary "
                                    + "(first watched chunk) and the link-change boundary; found \(flushCalls)")
    }
}
