import SwiftUI
import CoreLocation
import StrandDesign

// LOCAL PATCH 197: the weather sky behind Home.
//
// Where: the phone's position, asked for once a day at kilometre accuracy and kept rounded to two decimals
// (about a kilometre). What: Open-Meteo's current weather for that spot, the service the workout pages already
// use, read at most every 30 minutes while Home is open. No key, no account, nothing stored off the phone.
// WeatherKit would need a new capability on the App ID and new provisioning profiles; Open-Meteo needs neither.
// Without a position or a reply the sky still follows the clock, clear.
//

/// The weather Home's sky shows.
enum KernSkyCondition: String, Codable {
    case clear, partly, cloudy, rain, storm, snow, fog, wind

    var knobs: [Double] {
        switch self {
        case .clear: return [0, 0, 0, 0, 0, 0, 0]
        case .partly: return [0.5, 0, 0, 0, 0, 0.15, 0]
        case .cloudy: return [0.97, 0.85, 0, 0, 0.1, 0.1, 0]
        case .rain: return [1, 0.95, 0.8, 0, 0.2, 0.25, 0.3]
        case .storm: return [1, 1, 1, 0, 0.15, 0.5, 1]
        case .snow: return [0.9, 0.75, 0, 0.9, 0.25, 0.1, 0]
        case .fog: return [0.35, 0.7, 0, 0, 1, 0, 0]
        case .wind: return [0.45, 0.05, 0, 0, 0, 1, 0]
        }
    }

    var word: String {
        switch self {
        case .clear: return String(localized: "Clear")
        case .partly: return String(localized: "Partly cloudy")
        case .cloudy: return String(localized: "Cloudy")
        case .rain: return String(localized: "Rain")
        case .storm: return String(localized: "Thunderstorm")
        case .snow: return String(localized: "Snow")
        case .fog: return String(localized: "Fog")
        case .wind: return String(localized: "Windy")
        }
    }

    func symbol(day: Bool) -> String {
        switch self {
        case .clear: return day ? "sun.max.fill" : "moon.stars.fill"
        case .partly: return day ? "cloud.sun.fill" : "cloud.moon.fill"
        case .cloudy: return "cloud.fill"
        case .rain: return "cloud.rain.fill"
        case .storm: return "cloud.bolt.rain.fill"
        case .snow: return "cloud.snow.fill"
        case .fog: return "cloud.fog.fill"
        case .wind: return "wind"
        }
    }

    /// WMO weather codes as Open-Meteo reports them; a strong wind under an open sky reads as windy.
    static func from(code: Int, windKmh: Double?) -> KernSkyCondition {
        switch code {
        case 0, 1: return (windKmh ?? 0) >= 35 ? .wind : .clear
        case 2: return (windKmh ?? 0) >= 35 ? .wind : .partly
        case 3: return .cloudy
        case 45, 48: return .fog
        case 51...67, 80...82: return .rain
        case 71...77, 85, 86: return .snow
        case 95...99: return .storm
        default: return .cloudy
        }
    }
}

struct KernSkyReading: Codable, Equatable {
    var condition: KernSkyCondition
    var tempC: Double?
    var sunrise: Date?
    var sunset: Date?
    var fetchedAt: Date
}

/// The phone's place (once a day) and the weather there (at most every 30 minutes).
@MainActor
final class KernSkyWeather: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = KernSkyWeather()
    static let enabledKey = "kern.homeSky"

    @Published private(set) var reading: KernSkyReading?

    private let manager = CLLocationManager()
    private var fetching = false
    private let readingKey = "kern.homeSky.reading"
    private let placeKey = "kern.homeSky.place"   // [lat, lon, time]

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        if let data = UserDefaults.standard.data(forKey: readingKey) {
            reading = try? JSONDecoder().decode(KernSkyReading.self, from: data)
        }
        #if DEBUG
        // For screenshots: `-kernDebugSky rain` fixes the weather, `-kernDebugSkyHour 22` the time of day.
        if let raw = UserDefaults.standard.string(forKey: "kernDebugSky"), let condition = KernSkyCondition(rawValue: raw) {
            let calendar = Calendar.current
            reading = KernSkyReading(condition: condition, tempC: 8,
                                     sunrise: calendar.date(bySettingHour: 7, minute: 5, second: 0, of: Date()),
                                     sunset: calendar.date(bySettingHour: 17, minute: 10, second: 0, of: Date()),
                                     fetchedAt: .distantFuture)
        }
        #endif
    }

    #if DEBUG
    private var debugHour: Double? { UserDefaults.standard.object(forKey: "kernDebugSkyHour").map { _ in UserDefaults.standard.double(forKey: "kernDebugSkyHour") } }
    #endif

    private var place: (lat: Double, lon: Double, at: Date)? {
        guard let a = UserDefaults.standard.array(forKey: placeKey) as? [Double], a.count == 3 else { return nil }
        return (a[0], a[1], Date(timeIntervalSince1970: a[2]))
    }

    /// Called whenever Home shows. Cheap when nothing is due.
    func refreshIfDue(now: Date = Date()) {
        guard UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true else { return }
        #if DEBUG
        if UserDefaults.standard.string(forKey: "kernDebugSky") != nil { return }
        #endif
        // LOCAL PATCH (Kern 1.1.8): nothing in the example data, where nothing goes out; the sky follows the clock.
        guard !KernExample.active else { return }
        let placeDue = place.map { now.timeIntervalSince($0.at) > 86_400 } ?? true
        if placeDue {
            switch manager.authorizationStatus {
            // LOCAL PATCH (Kern 1.1.8): not before setup is done. Home renders under the setup screens, so the system
            // prompt came up over the first screen with nothing said yet; setup's weather step asks.
            case .notDetermined:
                if UserDefaults.standard.bool(forKey: "noop.onboarded") { manager.requestWhenInUseAuthorization() }
            case .authorizedWhenInUse, .authorizedAlways: manager.requestLocation()
            default: break   // refused: an older place still serves, else the clock alone
            }
        }
        if let reading, now.timeIntervalSince(reading.fetchedAt) < 30 * 60 { return }
        if let place { Task { await fetch(lat: place.lat, lon: place.lon) } }
    }

    /// LOCAL PATCH: the setup's weather step. Asks for the place now (the system prompt), and calls `done`
    /// once the answer is in, or at once when it was given before.
    private var onAnswer: (() -> Void)?
    func askForPlace(then done: @escaping () -> Void) {
        guard manager.authorizationStatus == .notDetermined else { done(); refreshIfDue(); return }
        onAnswer = done
        manager.requestWhenInUseAuthorization()
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            let status = manager.authorizationStatus
            if status != .notDetermined, let done = self.onAnswer {   // LOCAL PATCH: the setup's weather step
                self.onAnswer = nil
                done()
            }
            if status == .authorizedWhenInUse || status == .authorizedAlways,
               self.place.map({ Date().timeIntervalSince($0.at) > 86_400 }) ?? true {
                manager.requestLocation()
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let last = locations.last else { return }
        let lat = (last.coordinate.latitude * 100).rounded() / 100
        let lon = (last.coordinate.longitude * 100).rounded() / 100
        Task { @MainActor in
            UserDefaults.standard.set([lat, lon, Date().timeIntervalSince1970], forKey: self.placeKey)
            await self.fetch(lat: lat, lon: lon)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}

    private struct Reply: Decodable {
        struct Current: Decodable { let temperature_2m: Double?; let weather_code: Int?; let wind_speed_10m: Double? }
        struct Daily: Decodable { let sunrise: [Int]?; let sunset: [Int]? }
        let current: Current?
        let daily: Daily?
    }

    private func fetch(lat: Double, lon: Double) async {
        guard !fetching else { return }
        fetching = true
        defer { fetching = false }
        // POSIX number format: a comma decimal separator would make a different URL.
        let place = String(format: "latitude=%.2f&longitude=%.2f", locale: Locale(identifier: "en_US_POSIX"), lat, lon)
        guard let url = URL(string: "https://api.open-meteo.com/v1/forecast?\(place)"
                            + "&current=temperature_2m,weather_code,wind_speed_10m&daily=sunrise,sunset"
                            + "&timezone=auto&timeformat=unixtime&forecast_days=1") else { return }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("Kern", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let reply = try? JSONDecoder().decode(Reply.self, from: data),
              let code = reply.current?.weather_code else { return }
        let next = KernSkyReading(
            condition: .from(code: code, windKmh: reply.current?.wind_speed_10m),
            tempC: reply.current?.temperature_2m,
            sunrise: reply.daily?.sunrise?.first.map { Date(timeIntervalSince1970: TimeInterval($0)) },
            sunset: reply.daily?.sunset?.first.map { Date(timeIntervalSince1970: TimeInterval($0)) },
            fetchedAt: Date())
        reading = next
        if let data = try? JSONEncoder().encode(next) { UserDefaults.standard.set(data, forKey: readingKey) }
    }

    /// The sun's height for the shader (-0.6 deep night, about 0 at sunrise and sunset, 0.75 at midday) and its
    /// place across the screen. Today's sunrise and sunset carried to the day asked about; 07:00 and 17:00
    /// before any reply.
    func sun(at now: Date) -> (height: Double, x: Double) {
        let calendar = Calendar.current
        var now = now
        #if DEBUG
        if let hour = debugHour, let start = calendar.date(bySettingHour: 0, minute: 0, second: 0, of: now) {
            now = start.addingTimeInterval(hour * 3600)
        }
        #endif
        func onDay(_ d: Date?, fallbackHour: Int) -> Date {
            let parts = d.map { calendar.dateComponents([.hour, .minute], from: $0) }
            return calendar.date(bySettingHour: parts?.hour ?? fallbackHour, minute: parts?.minute ?? 0, second: 0, of: now) ?? now
        }
        let rise = onDay(reading?.sunrise, fallbackHour: 7)
        let set = onDay(reading?.sunset, fallbackHour: 17)
        let length = max(3600, set.timeIntervalSince(rise))
        let fraction = now.timeIntervalSince(rise) / length
        if (0...1).contains(fraction) {
            return (0.03 + 0.72 * sin(.pi * fraction), 0.22 + 0.56 * fraction)
        }
        let minutes = min(abs(now.timeIntervalSince(rise)), abs(now.timeIntervalSince(set))) / 60
        return (max(-0.6, 0.03 - minutes / 60 * 0.3), fraction < 0 ? 0.22 : 0.78)
    }

    var isDay: Bool { sun(at: Date()).height > 0 }
}

/// The knobs eased from one weather to the next, and the lightning.
@MainActor
final class KernSkyClock {
    private var knobs: [Double]?
    private var sun: [Double]?
    private var last: Date?
    private var flashStart = Date.distantPast
    private var nextFlash = Date.distantPast
    private(set) var flashPoint = CGPoint(x: 0.5, y: 0.75)
    let born = Date()

    func step(to target: [Double], sun targetSun: [Double], at now: Date, still: Bool, storm: Bool) -> (knobs: [Double], sun: [Double], flash: Double) {
        let dt = last.map { min(0.1, now.timeIntervalSince($0)) } ?? 1
        last = now
        let k = still ? 1 : min(1, dt * 1.6)
        knobs = zip(knobs ?? target, target).map { $0 + ($1 - $0) * k }
        sun = zip(sun ?? targetSun, targetSun).map { $0 + ($1 - $0) * k }
        var flash = 0.0
        if storm && !still {
            if now > nextFlash {
                flashStart = now
                nextFlash = now.addingTimeInterval(2.5 + .random(in: 0...4.5))
                flashPoint = CGPoint(x: .random(in: 0.2...0.8), y: .random(in: 0.55...0.95))
            }
            let x = now.timeIntervalSince(flashStart)
            if x >= 0 && x <= 0.9 {
                flash = max(0, exp(-x * 9) * (1 + 0.8 * sin(x * 55))) + (x > 0.18 && x < 0.5 ? 0.6 * exp(-(x - 0.18) * 12) : 0)
            }
        }
        return (knobs ?? target, sun ?? targetSun, min(1.4, flash))
    }
}

/// The sky, full screen, behind Home.
struct KernSkyView: View {
    @ObservedObject private var weather = KernSkyWeather.shared
    @ObservedObject private var motion = NoopMotionState.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var clock = KernSkyClock()
    @State private var onScreen = false

    var body: some View {
        let still = motion.poseStill(reduceMotion)
        // 30 frames a second is plenty for drifting cloud and keeps the GPU's share down. (LOCAL PATCH 245: no
        // longer held still while the page scrolls, as 242 did: the sky froze and jumped under a moving page.)
        // LOCAL PATCH 267: the full-screen shader, and every frosted card over it, were redrawn 30 times a
        // second. Clouds drift too slowly to need that: 8 a second, and 20 while rain, snow or lightning move.
        let busy: Set<KernSkyCondition> = [.rain, .storm, .snow]
        let fps: Double = busy.contains(weather.reading?.condition ?? .clear) ? 20 : 8
        TimelineView(.animation(minimumInterval: 1.0 / fps, paused: still || !onScreen || scenePhase != .active)) { context in
            let condition = weather.reading?.condition ?? .clear
            let sun = weather.sun(at: context.date)
            let frame = clock.step(to: condition.knobs, sun: [sun.height, sun.x], at: context.date,
                                   still: still, storm: condition == .storm)
            let t = still ? 40 : context.date.timeIntervalSince(clock.born).truncatingRemainder(dividingBy: 3600)
            GeometryReader { proxy in
                let aspect = proxy.size.width / max(1, proxy.size.height)
                // LOCAL PATCH (Kern 1.1.6): the sky is drawn at half size into a picture of its own and scaled up.
                // Soft cloud and gradients look the same at a quarter of the pixels, and the picture is redrawn only
                // when a frame of the sky changes, not on every frame the page scrolls over it. The shader works in
                // fractions of its bounds.
                Rectangle()
                    .colorEffect(ShaderLibrary.kernSky(
                        .boundingRect, .float(t),
                        .float(frame.knobs[0]), .float(frame.knobs[1]), .float(frame.knobs[2]), .float(frame.knobs[3]),
                        .float(frame.knobs[4]), .float(frame.knobs[5]), .float(frame.knobs[6]),
                        .float(frame.flash), .float(frame.sun[0]), .float(frame.sun[1]),
                        .float2(clock.flashPoint.x * aspect, clock.flashPoint.y)))
                    .frame(width: proxy.size.width / 2, height: proxy.size.height / 2)
                    .drawingGroup()
                    .scaleEffect(2, anchor: .topLeading)
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            }
        }
        // A light shade under the top bar, so the date and buttons read on a bright day.
        .overlay(alignment: .top) {
            LinearGradient(colors: [.black.opacity(0.28), .black.opacity(0)], startPoint: .top, endPoint: .bottom)
                .frame(height: 220).allowsHitTesting(false)
        }
        .onAppear { onScreen = true; weather.refreshIfDue() }
        .onDisappear { onScreen = false }
        .onChange(of: scenePhase) { _, phase in if phase == .active { weather.refreshIfDue() } }
        .accessibilityHidden(true)
    }
}

/// "8° Cloudy" under Home's title, while the sky shows today's weather.
struct KernSkyLine: View {
    @ObservedObject private var weather = KernSkyWeather.shared

    var body: some View {
        if let reading = weather.reading, Date().timeIntervalSince(reading.fetchedAt) < 6 * 3600 {
            let temp = reading.tempC.map {
                Measurement(value: $0, unit: UnitTemperature.celsius)
                    .formatted(.measurement(width: .narrow, usage: .weather, numberFormatStyle: .number.precision(.fractionLength(0))))
            }
            Label([temp, reading.condition.word].compactMap { $0 }.joined(separator: " "),
                  systemImage: reading.condition.symbol(day: weather.isDay))
                .font(.kern(.footnote, .medium))
                .foregroundStyle(.white.opacity(0.85))
                .symbolRenderingMode(.multicolor)
        }
    }
}

// MARK: - Cards over the sky

private struct KernOverSkyKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// Set on Home while the sky shows: cards turn frosted so the sky reads through them.
    var kernOverSky: Bool {
        get { self[KernOverSkyKey.self] }
        set { self[KernOverSkyKey.self] = newValue }
    }
}

/// A card's fill: solid on the dark ground, frosted over the sky.
struct KernCardFill<S: InsettableShape>: View {
    let shape: S
    let color: Color
    @Environment(\.kernOverSky) private var overSky

    var body: some View {
        if overSky {
            // LOCAL PATCH 244: the frosted glass is back. 242's flat tint hid the sky over a cloudy night; the sky
            // holds still while the page scrolls instead.
            shape.fill(.ultraThinMaterial).environment(\.colorScheme, .dark)
                .overlay(shape.fill(color.opacity(0.38)))
        } else {
            shape.fill(color)
        }
    }
}
