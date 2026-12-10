import Foundation
import WhoopProtocol

// LOCAL PATCH 178 (not upstream): the live console. Holds what the strap says on its console channel,
// joined into whole lines, beside the app's own log lines, for the Console page to show as they arrive.
// It only listens: everything here is fed from frames the strap already sent and lines the app already
// logged. Nothing is sent to the strap.
//
// Ingest gate: the strap's narration is assembled and written to the strap log ONLY while a page
// watches (`isWatched`). With the Console page closed the chunks are counted, not recorded, and the
// count is reported as one summary line when watching resumes or the link changes, so a closed
// console still leaves evidence of the volume it missed, without paying the decode-and-write cost
// that a sync's narration flood used to pay all day.

@MainActor
public final class StrapConsole: ObservableObject {
    public static let shared = StrapConsole()

    public struct Entry: Identifiable, Equatable {
        public let id: UInt64
        public let at: Date
        public let text: String
        /// True for the strap's own words, false for a line the app logged.
        public let fromStrap: Bool
        /// The line lost its start or end to a gap in the strap's numbering.
        public let cut: Bool
    }

    /// Newest last. In memory only, for this run of the app.
    public private(set) var entries: [Entry] = []
    /// The strap line still arriving, shown at the bottom until its end comes in.
    public private(set) var pending = ""
    /// Strap lines since the app started.
    public private(set) var strapLineCount = 0
    /// Ticks when there is something new to show, at most four times a second, and only while a page
    /// is watching, so the console costs nothing on screen when nobody has it open.
    @Published public private(set) var revision: UInt64 = 0

    public static let maxEntries = 3_000
    private var nextID: UInt64 = 0
    private var assembler = ConsoleTextAssembler()
    private var watchers = 0
    private var flushQueued = false

    /// True while at least one page watches. `FrameRouter` reads this to gate ingest: narration chunks
    /// that arrive while it is false are counted, not assembled or logged (see
    /// `FrameRouter.appendStrapConsole`), so a closed console costs nothing beyond the BLE frames.
    public var isWatched: Bool { watchers > 0 }   // LOCAL PATCH 269

    private init() {}

    /// One console record's text from the strap, in received order.
    func addStrapChunk(_ text: String, sequence: Int?) {
        for line in assembler.add(text, sequence: sequence) {
            append(line.text, fromStrap: true, cut: line.cut)
            strapLineCount += 1
        }
        pending = assembler.pendingText
        publish()
    }

    /// A line the app logged (already redacted by `LiveState.append`).
    func addAppLine(_ text: String) {
        append(text, fromStrap: false, cut: false)
        publish()
    }

    /// A new connection: the strap's numbering starts over, so an unfinished piece is let go.
    func connectionChanged() {
        assembler.reset()
        pending = ""
        publish()
    }

    /// Clears what the page shows. The strap log is not touched.
    public func clear() {
        entries.removeAll()
        pending = ""
        assembler.reset()
        revision &+= 1
    }

    public func startWatching() { watchers += 1; revision &+= 1 }
    public func stopWatching() { watchers = max(0, watchers - 1) }

    private func append(_ text: String, fromStrap: Bool, cut: Bool) {
        nextID &+= 1
        entries.append(Entry(id: nextID, at: Date(), text: text, fromStrap: fromStrap, cut: cut))
        if entries.count > Self.maxEntries + 256 { entries.removeFirst(entries.count - Self.maxEntries) }
    }

    private func publish() {
        guard watchers > 0, !flushQueued else { return }
        flushQueued = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard let self else { return }
            self.flushQueued = false
            self.revision &+= 1
        }
    }
}
