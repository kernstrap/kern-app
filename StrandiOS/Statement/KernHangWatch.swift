import Foundation
import UIKit

// LOCAL PATCH 236: where Kern stutters.
//
// - "perf: main thread blocked 640 ms on Sleep 2026-12-05": a watcher off the main thread pings it every 50 ms;
//   a ping answered 250 ms or more late is a freeze the wearer felt. One ping is out at a time, so a long freeze
//   is one line with its whole length. At most one line every two seconds.
// - "perf: Heart load 2026-12-05 took 1.2 s": a page's load for a day, when it took 300 ms or more.
// Nothing runs while Kern is in the background (the main queue is not pinged then: `active` is false).
final class KernHangWatch: @unchecked Sendable {
    static let shared = KernHangWatch()
    static let threshold: UInt64 = 250_000_000
    private let queue = DispatchQueue(label: "kern.hangwatch", qos: .utility)
    private var timer: DispatchSourceTimer?
    private let lock = NSLock()
    private var outstanding = false
    private var lastLine: UInt64 = 0
    /// What is on screen, set by the pages (main thread only).
    nonisolated(unsafe) static var page = "–"
    nonisolated(unsafe) static var active = true
    private var sink: (@MainActor (String) -> Void)?

    func start(sink: @escaping @MainActor (String) -> Void) {
        guard timer == nil else { return }
        self.sink = sink
        // Launched in the background for the strap: nothing is on screen to freeze until it comes forward.
        Self.active = MainActor.assumeIsolated { UIApplication.shared.applicationState != .background }
        // LOCAL PATCH 267: every 200 ms with a loose leeway instead of every 50 ms, and the timer itself stops in
        // the background. Before, it went on waking the phone 20 times a second all day while Kern stayed alive for
        // the strap, only to skip the ping.
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 2, repeating: .milliseconds(200), leeway: .milliseconds(100))
        timer.setEventHandler { [weak self] in self?.ping() }
        self.timer = timer
        if Self.active { timer.resume(); running = true }
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            Self.active = false
            self?.setRunning(false)
        }
        center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            Self.active = true
            self?.setRunning(true)
        }
    }

    /// Main thread only. A dispatch timer must be resumed as often as it was suspended, so this keeps count.
    private var running = false
    private func setRunning(_ on: Bool) {
        guard let timer, on != running else { return }
        if on { timer.resume() } else { timer.suspend() }
        running = on
    }

    private func ping() {
        lock.lock()
        guard !outstanding, Self.active else { lock.unlock(); return }
        outstanding = true
        lock.unlock()
        let sent = DispatchTime.now().uptimeNanoseconds
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let now = DispatchTime.now().uptimeNanoseconds
            let late = now &- sent
            self.lock.lock()
            self.outstanding = false
            let report = late >= Self.threshold && now &- self.lastLine >= 2_000_000_000
            if report { self.lastLine = now }
            self.lock.unlock()
            guard report else { return }
            let line = "perf: main thread blocked \(late / 1_000_000) ms on \(Self.page)"
            MainActor.assumeIsolated { self.sink?(line) }
        }
    }

    /// Times a page's load for one day and logs it when it was slow.
    @MainActor
    static func timed<T>(_ what: String, _ body: () async -> T) async -> T {
        let start = DispatchTime.now().uptimeNanoseconds
        let result = await body()
        let took = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9
        if took >= 0.3 { shared.sink?(String(format: "perf: %@ took %.2f s", what, took)) }
        return result
    }
}
