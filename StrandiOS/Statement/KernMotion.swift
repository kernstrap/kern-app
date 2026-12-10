import SwiftUI

// LOCAL PATCH (not upstream): the glass, the moving ground and the draw-in every Health page shares.

/// Patch 58, a test: with `plain` on there is no real glass anywhere, the ground holds still and the
/// heart does not beat. If the phone still drops frames with this on, the look is not the cause.
enum KernLook {
    static let plain = true
}

extension View {
    /// Liquid Glass on iOS 26, the system's thin material before it. `interactive` glass answers a touch.
    @ViewBuilder func kernGlass(cornerRadius: CGFloat = 28, interactive: Bool = false) -> some View {
        if KernLook.plain {
            self.kernPane(cornerRadius: cornerRadius)
        } else if #available(iOS 26.0, *) {
            self.glassEffect(interactive ? .regular.interactive() : .regular, in: .rect(cornerRadius: cornerRadius))
        } else {
            self.background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
    }

    /// A card on a page that scrolls: glass painted, not sampled. Real glass re-reads what is behind it on
    /// every frame of a scroll, and a page of a dozen cards dropped frames on the phone. The ground behind
    /// is already soft, so a tinted pane with a lit edge reads the same.
    func kernPane(cornerRadius: CGFloat = KernRadius.card) -> some View { modifier(KernPane(cornerRadius: cornerRadius)) }
}

private struct KernPane: ViewModifier {
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        // LOCAL PATCH 185: the Soft look's card, solid, lit along its top edge and with no line around it.
        content.background {
            KernCardFill(shape: shape, color: Color(KernNight.surface))   // LOCAL PATCH 197: frosted over Home's sky
                .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.08), .white.opacity(0)],
                                                           startPoint: .top, endPoint: .center), lineWidth: 1))
        }
    }
}

/// The ground every Health page floats over: four soft lights. They drift only where asked (the Summary,
/// which fits one screen); under a page that scrolls they hold still and are drawn once. Near-black in dark,
/// near-white in light. A topic's page passes its own colour; the rest take the four below.
struct KernGround: View {
    static let mixed = [Color(red: 0.12, green: 0.82, blue: 0.54), Color(red: 0.30, green: 0.49, blue: 1.00),
                        Color(red: 0.69, green: 0.36, blue: 1.00), Color(red: 1.00, green: 0.54, blue: 0.24)]

    var colors: [Color] = KernGround.mixed
    /// How strong the lights are; a page of text takes less than the Summary.
    var strength = 1.0
    var drifts = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @State private var drifted = false

    /// LOCAL PATCH 179: the night look's ground, near-black with the page's colour washing down from the top.
    var body: some View {
        // LOCAL PATCH 185: the Soft look washes every page in the same dark blue; a topic's colour is in its
        // ring and its charts, not in the ground.
        return ZStack(alignment: .top) {
            Color(KernNight.ground)
            GeometryReader { proxy in
                Ellipse()
                    .fill(RadialGradient(colors: [KernSoft.wash, KernSoft.wash.opacity(0)],
                                         center: .top, startRadius: 0, endRadius: proxy.size.width * 0.95))
                    .frame(width: proxy.size.width * 1.6, height: 440)
                    .offset(x: -proxy.size.width * 0.3, y: -60)
            }
        }
    }

    private func light(_ index: Int, size: CGFloat, x: CGFloat, y: CGFloat, dx: CGFloat, dy: CGFloat) -> some View {
        let color = colors.isEmpty ? Color.clear : colors[index % colors.count]
        return Circle()
            .fill(RadialGradient(colors: [color.opacity((scheme == .dark ? 0.55 : 0.42) * strength), color.opacity(0)],
                                 center: .center, startRadius: 0, endRadius: size / 2))
            .frame(width: size, height: size)
            .position(x: x + (drifted ? dx : 0), y: y + (drifted ? dy : 0))
    }
}

/// Today's pages turn on a sideways swipe. A chart that is being dragged stamps the time here, and a
/// swipe that ends within half a second of that stamp is taken as the chart's.
@MainActor
enum KernSwipe {
    static var chartDragAt = Date.distantPast
    /// When a finger last moved across the page. A panel that is a button also hears the end of a swipe
    /// as a tap, so a tap this soon after movement is the swipe's and is dropped.
    static var movedAt = Date.distantPast

    /// LOCAL PATCH 193: a swipe is under way, from its first sideways movement until the finger lifts. A
    /// swipe held still for a moment before lifting is still a swipe.
    static var swiping = false

    static var tapAllowed: Bool {
        let since = Date().timeIntervalSince(movedAt)
        if swiping, since < 5 { return false }   // the five seconds: never stuck, should an end go unreported
        // The tap a travelled touch ends as arrives with its lift, so a short hold-off is enough. It was
        // 0.4 s, which since every scroll is reported here (`KernTravelWatch`) would also drop a real tap
        // made straight after a scroll.
        return since > 0.15
    }

    static func moved(ended: Bool = false) {
        movedAt = Date()
        swiping = !ended
    }
}

// LOCAL PATCH 193.
//
// - A swipe. A button fires when the finger lifts anywhere inside it, however far it travelled, and the
//   sideways swipe that changes the day does not take the touch away from the buttons under it. So a swipe
//   across a wide card ended as a tap on the card: on the Sleep tab a 140-point swipe and a 30-point one that
//   started on a button both opened it (SwipeGuard). Today's tiles asked `KernSwipe.tapAllowed` one by one;
//   since patch 189 the swipe is on Energy, Sleep and Heart too, whose buttons did not.
// - A slow scroll in a sheet. In Settings and Me a scroll at a finger's unhurried pace (150 points a second
//   and under) that started on a row opened that row, six times of six, with the system's own plain button
//   (ScrollProbe, `-kernTapStyle 2`). A tab's page did not do it; a sheet does.
//
// Both go when the button is a tap and not a press: a tap gesture gives up once the finger has travelled,
// where a button waits for the finger to lift inside it. So Kern's buttons and links are drawn by the two
// styles below (`.kernPlain` and `KernButtonStyle`), which take the tap themselves. A button still using a
// system style (a bar's Done, a bordered button) behaves as before.

/// A button's label that answers a tap, never a press: a finger that travelled (a scroll, a swipe) does
/// not fire it. `look` draws the label; `pressed` is true for a moment after a tap, in place of the dimming
/// a held button has.
struct KernTapButton<Look: View>: View {
    let configuration: PrimitiveButtonStyleConfiguration
    @ViewBuilder let look: (PrimitiveButtonStyleConfiguration.Label, Bool) -> Look
    @State private var pressed = false

    var body: some View {
        look(configuration.label, pressed)
            .contentShape(Rectangle())
            .onTapGesture {
                guard KernSwipe.tapAllowed else { return }
                pressed = true
                DispatchQueue.main.async { withAnimation(.easeOut(duration: 0.35)) { pressed = false } }
                configuration.trigger()
            }
            // One element with the label's words together, as a button is: without this each text and icon
            // of the label was a button of its own to VoiceOver ("51", an unnamed icon), found by the swipe run.
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { configuration.trigger() }
    }
}

/// `.plain` for Kern's buttons and links: the same look, and only a tap fires it.
struct KernPlainButtonStyle: PrimitiveButtonStyle {
    #if DEBUG
    static let system = UserDefaults.standard.integer(forKey: "kernTapStyle") == 2
    #else
    static let system = false
    #endif

    func makeBody(configuration: Configuration) -> some View {
        if Self.system {
            Button(configuration).buttonStyle(.plain)
        } else {
            KernTapButton(configuration: configuration) { label, pressed in label.opacity(pressed ? 0.55 : 1) }
        }
    }
}

extension PrimitiveButtonStyle where Self == KernPlainButtonStyle {
    static var kernPlain: KernPlainButtonStyle { KernPlainButtonStyle() }
}

extension View {
    /// Calls back with -1 (a swipe to the right, the page before) or 1 (to the left, the page after).
    /// Nothing before iOS 18, where the page only turns from the chips.
    @ViewBuilder func kernPageSwipe(_ turn: @escaping (Int) -> Void) -> some View {
        if #available(iOS 18.0, *) { gesture(KernPageSwipe(turn: turn)) } else { self }
    }
}

@available(iOS 18.0, *)
private struct KernPageSwipe: UIGestureRecognizerRepresentable {
    let turn: (Int) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        /// LOCAL PATCH 262: when the finger came down, so a hold is left to what is under it.
        var touchedAt: TimeInterval = 0
        /// LOCAL PATCH 263: the finger came down at the screen's left or right edge: that is always a swipe.
        var fromEdge = false
        /// The finger came down on something that scrolls sideways itself (the section bar's buttons, a row of
        /// chips): its own drag, not the page's.
        var onSideScroller = false
        /// The page's own scroll view's drag, stopped when a swipe starts so the page does not also move up or down.
        weak var pageScroll: UIGestureRecognizer?

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            touchedAt = touch.timestamp
            let x = touch.location(in: nil).x
            let width = touch.window?.bounds.width ?? 400
            fromEdge = x < 28 || x > width - 28
            onSideScroller = false
            var view = touch.view
            while let current = view {
                if let scroll = current as? UIScrollView, scroll.contentSize.width > scroll.bounds.width + 1 {
                    onSideScroller = true
                    break
                }
                view = current.superview
            }
            return true
        }

        /// Only a drag that starts clearly sideways; an up-and-down drag is never ours, so the page scrolls.
        /// LOCAL PATCH 262: only a flick that starts moving soon. A finger that rested first is reading a chart
        /// or pressing a button.
        /// LOCAL PATCH 263: from an edge any sideways drag is a swipe; elsewhere a finger may take a third of a
        /// second to start.
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
            let v = pan.velocity(in: pan.view)
            if fromEdge { return abs(v.x) > 1.2 * abs(v.y) }
            if onSideScroller { return false }
            let rested = ProcessInfo.processInfo.systemUptime - touchedAt > 0.35
            return !rested && abs(v.x) > 1.8 * abs(v.y)
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            if let scroll = other.view as? UIScrollView, other === scroll.panGestureRecognizer,
               scroll.contentSize.width <= scroll.bounds.width + 1 {
                pageScroll = other
            }
            return true
        }

        /// LOCAL PATCH 263 ("it should not go up and down if it's going to initiate the swipe"): once the swipe has
        /// begun, the page's scroll lets go (turning a recognizer off and on cancels what it is doing).
        func began() {
            guard let pageScroll, pageScroll.isEnabled else { return }
            pageScroll.isEnabled = false
            pageScroll.isEnabled = true
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        pan.cancelsTouchesInView = false
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        if pan.state == .began { context.coordinator.began() }   // LOCAL PATCH 263
        KernSwipe.moved(ended: pan.state == .ended || pan.state == .cancelled || pan.state == .failed)
        guard pan.state == .ended else { return }
        let dx = pan.translation(in: pan.view).x, dy = pan.translation(in: pan.view).y
        // LOCAL PATCH 262: a real flick, quick or long, not a slow drift.
        let vx = abs(pan.velocity(in: pan.view).x)
        let edge = context.coordinator.fromEdge   // LOCAL PATCH 263: from an edge a shorter pull will do
        guard abs(dx) > (edge ? 40 : 60), edge || vx > 250 || abs(dx) > 120, abs(dx) > 1.5 * abs(dy),
              Date().timeIntervalSince(KernSwipe.chartDragAt) > 0.5 else { return }
        turn(dx < 0 ? 1 : -1)
    }
}

// MARK: - LOCAL PATCH 193: every finger that travels, on every page

/// Tells `KernSwipe` about any touch that has travelled, wherever it is: one pan on the window, which takes
/// no touch away from anything. The day swipe told it only on the four pages that turn, and Kern's buttons ask
/// `KernSwipe.tapAllowed`; so on Browse, which does not turn, a sideways swipe that began on a row still opened
/// the row (SwipeGuard, 6 Dec 2026: nine of its drags on Browse, none on the other four tabs). A tap gesture
/// alone does not give up on a sideways drag that lifts inside the row.
struct KernTravelWatch: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let view = Probe()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}

    final class Pan: UIPanGestureRecognizer {}

    final class Probe: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let window, !(window.gestureRecognizers ?? []).contains(where: { $0 is Pan }) else { return }
            let pan = Pan(target: Target.shared, action: #selector(Target.moved(_:)))
            pan.cancelsTouchesInView = false
            pan.delaysTouchesBegan = false
            pan.delaysTouchesEnded = false
            pan.delegate = Target.shared
            window.addGestureRecognizer(pan)
        }
    }

    @MainActor final class Target: NSObject, UIGestureRecognizerDelegate {
        static let shared = Target()

        @objc func moved(_ pan: UIPanGestureRecognizer) {
            KernSwipe.moved(ended: pan.state == .ended || pan.state == .cancelled || pan.state == .failed)
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}

// MARK: - LOCAL PATCH 193: a chart read by a sideways drag

extension View {
    /// A sideways drag across a chart: `changed` gets the finger's place in the view while it moves and nil
    /// when it lifts. An up-and-down drag that starts on the chart is the page's and scrolls it.
    ///
    /// The charts had a SwiftUI `DragGesture` for this. It took every drag that started on the chart, so the
    /// page under it did not scroll from there at all. The same fault the day swipe had, and the same cure:
    /// a UIKit pan that only begins when the drag is sideways.
    @ViewBuilder func kernScrub(_ changed: @escaping (CGPoint?) -> Void) -> some View {
        if #available(iOS 18.0, *) {
            gesture(KernScrub(changed: changed))
        } else {
            self   // the charts are read on their own pages there
        }
    }
}

@available(iOS 18.0, *)
private struct KernScrub: UIGestureRecognizerRepresentable {
    let changed: (CGPoint?) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
            let v = pan.velocity(in: pan.view)
            return abs(v.x) > abs(v.y)
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        pan.cancelsTouchesInView = false
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        KernSwipe.chartDragAt = Date()   // this drag reads the chart, it does not turn the page
        switch pan.state {
        case .began, .changed: changed(context.converter.localLocation)
        default: changed(nil)
        }
    }
}

// MARK: - LOCAL PATCH 189: a change of day, the same on Today and on every topic's tab

/// A sideways swipe that changes the day shown. As in a calendar: to the right a day back, to the left a day
/// on, stopping at today (`HealthDate.set` holds it there, patch 188).
@MainActor
enum KernDaySwipe {
    /// `step` is 1 for a swipe to the left, as `kernPageSwipe` hands it over. The new day follows the finger.
    static func turn(_ step: Int, haptic: Bool = true) {
        guard step != 0 else { return }
        let selection = HealthDate.shared
        let before = selection.day
        withAnimation(.snappy(duration: 0.35)) { selection.step(step > 0 ? 1 : -1, entersFromTrailing: step > 0) }
        if haptic, selection.day != before { UISelectionFeedbackGenerator().selectionChanged() }
    }

    #if DEBUG
    private static var ranDebug = false
    /// For screenshots: `-kernDebugSwipe N` swipes back N days, 60 ms apart, six seconds after the first page
    /// that asks is up. Once per launch.
    static func debugRun(_ slide: KernDaySlide) async {
        let steps = UserDefaults.standard.integer(forKey: "kernDebugSwipe")
        guard steps > 0, !ranDebug else { return }
        ranDebug = true
        try? await Task.sleep(nanoseconds: 6_000_000_000)
        for _ in 0..<steps where !Task.isCancelled {
            Task { await slide.swipe(-1) }   // to the right: a day back
            try? await Task.sleep(nanoseconds: 60_000_000)   // quicker than a day loads, as a fast thumb is
        }
    }
    #endif
}

/// Where a day's page stands while the day changes: it slides out after the finger and fades the moment
/// another day is asked for (`leave`), and slides in from the other side once that day is on it (`arrive`).
///
/// Driven by hand with an offset. A `.transition(.move)` on the page, inside or outside its `.id`, only faded
/// the two days through each other on the spot, figures ghosting over figures (seen in slow motion in the
/// simulator, patch 187).
@MainActor
final class KernDaySlide: ObservableObject {
    /// Sideways, in points; 0 at rest.
    @Published var offset: CGFloat = 0
    /// The page has slid out and the day asked for is not on it yet.
    @Published var gone = false

    /// 1 as built; `-kernDebugSlow 8` (Debug) stretches the slide so a screenshot can catch it half way.
    private var pace: Double {
        #if DEBUG
        let slow = UserDefaults.standard.double(forKey: "kernDebugSlow")
        if slow > 0 { return slow }
        #endif
        return 1
    }

    /// How far the page travels while it fades. With Reduce Motion it only fades.
    private var travel: CGFloat {
        UIAccessibility.isReduceMotionEnabled ? 0 : 64 * (HealthDate.shared.entersFromTrailing ? 1 : -1)
    }

    /// A swipe on the page. The page slides out first, with the day it shows still on it, and only then is
    /// the other day asked for: the pages under a topic's tab read the chosen day themselves, and asked
    /// first they changed their figures while still sliding out (seen in slow motion, patch 189).
    func swipe(_ step: Int) async {
        let selection = HealthDate.shared
        guard step != 0, !(step > 0 && selection.isToday) else { return }   // nothing after today
        UISelectionFeedbackGenerator().selectionChanged()
        selection.entersFromTrailing = step > 0
        await leave()
        let before = selection.day
        KernDaySwipe.turn(step, haptic: false)
        if selection.day == before { await arrive() }   // nowhere to go after all
    }

    func leave() async {
        guard !gone else { return }
        withAnimation(.easeIn(duration: 0.12 * pace)) {
            offset = -travel
            gone = true
        }
        try? await Task.sleep(nanoseconds: UInt64(120_000_000 * pace))
    }

    /// `place` puts the new day on the page while it is out of sight.
    func arrive(place: () -> Void = {}) async {
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            place()
            offset = travel
        }
        try? await Task.sleep(nanoseconds: 20_000_000)   // a frame, so the slide starts from the far side
        withAnimation(.snappy(duration: 0.3 * pace)) {
            offset = 0
            gone = false
        }
    }
}

extension View {
    /// Puts the view where `slide` has it.
    func kernDaySlide(_ slide: KernDaySlide) -> some View {
        offset(x: slide.offset).opacity(slide.gone ? 0 : 1).allowsHitTesting(!slide.gone)
    }
}

/// Hands its content a figure that runs from 0 to 1 once, when the view appears: a ring multiplies its
/// trim by it and so draws itself in. 1 from the start with Reduce Motion.
struct KernDraw<Content: View>: View {
    var duration = 1.2
    @ViewBuilder let content: (CGFloat) -> Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var progress: CGFloat = 0

    var body: some View {
        content(progress).onAppear {
            if reduceMotion { progress = 1 } else { withAnimation(.easeOut(duration: duration)) { progress = 1 } }
        }
    }
}

/// Beats its content at the given pulse. Still with Reduce Motion or no pulse.
struct KernBeat: ViewModifier {
    let bpm: Int?
    /// How far it swells; a small mark needs more than a large one to show (LOCAL PATCH 190).
    var swell: CGFloat = 1.045
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var big = false

    func body(content: Content) -> some View {
        content.scaleEffect(big ? swell : 1)
            .task(id: bpm) {
                big = false
                guard !reduceMotion, !KernLook.plain, let bpm, bpm > 20 else { return }
                let beat = 60.0 / Double(min(200, bpm))
                withAnimation(.easeInOut(duration: beat / 2).repeatForever(autoreverses: true)) { big = true }
            }
    }
}

extension View {
    /// Debug builds only, with `-kernAutoScroll YES`: the page scrolls itself end to end, so a profiler in
    /// the simulator (which takes no touches from the command line) has a scroll to measure.
    @ViewBuilder func kernAutoScroll() -> some View {
        #if DEBUG
        if #available(iOS 18.0, *), UserDefaults.standard.bool(forKey: "kernAutoScroll") {
            modifier(KernAutoScroll())
        } else { self }
        #else
        self
        #endif
    }
}

#if DEBUG
@available(iOS 18.0, *)
private struct KernAutoScroll: ViewModifier {
    @State private var position = ScrollPosition(edge: .top)

    func body(content: Content) -> some View {
        content.scrollPosition($position).task {
            try? await Task.sleep(for: .seconds(6))
            while !Task.isCancelled {
                withAnimation(.linear(duration: 3)) { position.scrollTo(edge: .bottom) }
                try? await Task.sleep(for: .seconds(3.2))
                withAnimation(.linear(duration: 3)) { position.scrollTo(edge: .top) }
                try? await Task.sleep(for: .seconds(3.2))
            }
        }
    }
}
#endif
