import SwiftUI
import HealthKit
import CoreLocation
import StrandAnalytics
import StrandCore
import WhoopStore

// LOCAL PATCH 105 (not upstream): the top of a workout page with the items Apple's Fitness app shows:
// the distance under the title, the day and time range with the source, the weather (temperature,
// humidity, air quality), Active and Total kcal, the climb, and Effort with its band. Shared by Kern's
// summary of a workout it recorded and its page for any other workout.
//
// Weather: an Apple Watch workout's own temperature and humidity from Apple Health first; otherwise, and
// for air quality, one look-up at Open-Meteo for the hour the workout started at its first route point,
// rounded to two decimals (about a kilometre). Only when the page is opened, only for a workout with a
// route or Health weather, and the answer is kept so it is asked once.

// MARK: - Weather

struct KernWorkoutWeather: Codable, Equatable {
    var tempC: Double?
    var humidityPct: Double?
    var europeanAqi: Int?
    var weatherCode: Int?

    var isEmpty: Bool { tempC == nil && humidityPct == nil && europeanAqi == nil }

    var symbol: String {
        switch weatherCode ?? -1 {
        case 0: return "sun.max.fill"
        case 1, 2: return "cloud.sun.fill"
        case 3: return "cloud.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51...57: return "cloud.drizzle.fill"
        case 61...67, 80...82: return "cloud.rain.fill"
        case 71...77, 85, 86: return "cloud.snow.fill"
        case 95...99: return "cloud.bolt.rain.fill"
        default: return "thermometer.medium"
        }
    }

    /// The European Air Quality Index bands Open-Meteo reports in.
    var aqiWord: String? {
        guard let aqi = europeanAqi else { return nil }
        switch aqi {
        case ..<20: return String(localized: "Good")
        case ..<40: return String(localized: "Fair")
        case ..<60: return String(localized: "Moderate")
        case ..<80: return String(localized: "Poor")
        case ..<100: return String(localized: "Very poor")
        default: return String(localized: "Extremely poor")
        }
    }
}

enum KernWeatherLookup {
    private static func cacheKey(_ startTs: Int) -> String { "kern.workoutWeather.\(startTs)" }

    @MainActor
    static func load(row: WorkoutRow, start: CLLocationCoordinate2D?) async -> KernWorkoutWeather? {
        if let data = UserDefaults.standard.data(forKey: cacheKey(row.startTs)),
           let cached = try? JSONDecoder().decode(KernWorkoutWeather.self, from: data) {
            return cached
        }
        var weather = KernWorkoutWeather()
        if WorkoutSource.classify(row.source) == .apple {
            if let fromHealth = await healthWeather(startTs: row.startTs, endTs: row.endTs) {
                weather.tempC = fromHealth.tempC
                weather.humidityPct = fromHealth.humidityPct
            }
        }
        var asked = false
        if let start {
            let lat = (start.latitude * 100).rounded() / 100
            let lon = (start.longitude * 100).rounded() / 100
            if let online = await openMeteo(lat: lat, lon: lon, startTs: row.startTs) {
                asked = true
                weather.tempC = weather.tempC ?? online.tempC
                weather.humidityPct = weather.humidityPct ?? online.humidityPct
                weather.weatherCode = online.weatherCode
                weather.europeanAqi = online.europeanAqi
            }
        }
        if weather.isEmpty { return nil }
        // Kept once Open-Meteo answered, or when there is no route to ask about; a failed look-up is
        // tried again the next time the page opens.
        if asked || start == nil, let data = try? JSONEncoder().encode(weather) {
            UserDefaults.standard.set(data, forKey: cacheKey(row.startTs))
        }
        return weather
    }

    /// The temperature and humidity Apple Watch stores with its own workout.
    private static func healthWeather(startTs: Int, endTs: Int) async -> KernWorkoutWeather? {
        guard HKHealthStore.isHealthDataAvailable() else { return nil }
        let store = HKHealthStore()
        let from = Date(timeIntervalSince1970: TimeInterval(startTs - 120))
        let to = Date(timeIntervalSince1970: TimeInterval(endTs + 120))
        let predicate = HKQuery.predicateForSamples(withStart: from, end: to, options: [])
        let workouts: [HKWorkout] = await withCheckedContinuation { continuation in
            let query = HKSampleQuery(sampleType: .workoutType(), predicate: predicate, limit: 5,
                                      sortDescriptors: nil) { _, samples, _ in
                continuation.resume(returning: (samples as? [HKWorkout]) ?? [])
            }
            store.execute(query)
        }
        guard let workout = workouts.min(by: {
            abs($0.startDate.timeIntervalSince1970 - Double(startTs)) < abs($1.startDate.timeIntervalSince1970 - Double(startTs))
        }) else { return nil }
        let temp = (workout.metadata?[HKMetadataKeyWeatherTemperature] as? HKQuantity)?
            .doubleValue(for: .degreeCelsius())
        let humidity = (workout.metadata?[HKMetadataKeyWeatherHumidity] as? HKQuantity)?
            .doubleValue(for: .percent())
        guard temp != nil || humidity != nil else { return nil }
        return KernWorkoutWeather(tempC: temp, humidityPct: humidity.map { $0 * 100 })
    }

    private struct Hourly: Decodable {
        let time: [String]
        let temperature_2m: [Double?]?
        let relative_humidity_2m: [Double?]?
        let weather_code: [Int?]?
        let european_aqi: [Double?]?
    }
    private struct Reply: Decodable { let hourly: Hourly }

    /// Open-Meteo's hourly weather and air quality at the hour the workout started (UTC).
    private static func openMeteo(lat: Double, lon: Double, startTs: Int) async -> KernWorkoutWeather? {
        guard !KernExample.active else { return nil }   // LOCAL PATCH (Kern 1.1.8): nothing goes out from the example
        let start = Date(timeIntervalSince1970: TimeInterval(startTs))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let parts = calendar.dateComponents([.year, .month, .day, .hour], from: start)
        guard let y = parts.year, let m = parts.month, let d = parts.day, let h = parts.hour else { return nil }
        let day = String(format: "%04d-%02d-%02d", y, m, d)
        let hourKey = String(format: "%@T%02d:00", day, h)
        // Recent days come from the forecast service, older ones from the archive.
        let recent = Date().timeIntervalSince(start) < 80 * 86_400
        let weatherHost = recent ? "https://api.open-meteo.com/v1/forecast" : "https://archive-api.open-meteo.com/v1/archive"
        let place = String(format: "latitude=%.2f&longitude=%.2f", locale: Locale(identifier: "en_US_POSIX"), lat, lon)   // LOCAL PATCH 197: a comma decimal separator broke the URL
        let dates = "start_date=\(day)&end_date=\(day)&timezone=GMT"
        let weatherURL = URL(string: "\(weatherHost)?\(place)&hourly=temperature_2m,relative_humidity_2m,weather_code&\(dates)")
        let airURL = URL(string: "https://air-quality-api.open-meteo.com/v1/air-quality?\(place)&hourly=european_aqi&\(dates)")

        func fetch(_ url: URL?) async -> Hourly? {
            guard let url else { return nil }
            var request = URLRequest(url: url, timeoutInterval: 15)
            request.setValue("Kern", forHTTPHeaderField: "User-Agent")
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return (try? JSONDecoder().decode(Reply.self, from: data))?.hourly
        }
        async let weatherReply = fetch(weatherURL)
        async let airReply = fetch(airURL)
        let w = await weatherReply, a = await airReply
        var out = KernWorkoutWeather()
        if let w, let i = w.time.firstIndex(of: hourKey) {
            out.tempC = w.temperature_2m?[safe: i] ?? nil
            out.humidityPct = w.relative_humidity_2m?[safe: i] ?? nil
            out.weatherCode = w.weather_code?[safe: i] ?? nil
        }
        if let a, let i = a.time.firstIndex(of: hourKey), let aqi = a.european_aqi?[safe: i] ?? nil {
            out.europeanAqi = Int(aqi.rounded())
        }
        return out.isEmpty ? nil : out
    }
}

// MARK: - Effort band

/// Four bands, drawn as Apple draws its effort: filled bars.
/// LOCAL PATCH 201: takes the STORED 0–100 Effort; `KernWorkoutEffortBand` puts it on the 0–21 axis the
/// edges are written on. It was given the stored figure as if it were 0–21, so an easy walk stored at 25
/// read "All out".
enum KernEffortBand {
    static func band(_ storedEffort: Double) -> (word: String, bars: Int, tint: Color) {
        let band = KernWorkoutEffortBand.band(stored: storedEffort)
        switch band {
        case .light: return (String(localized: "Light"), band.bars, Statement.accent)
        case .moderate: return (String(localized: "Moderate"), band.bars, Statement.good)
        case .hard: return (String(localized: "Hard"), band.bars, Statement.energy)
        case .allOut: return (String(localized: "All out"), band.bars, Statement.heart)
        }
    }
}

// MARK: - The overview

/// Title, distance, time and source, weather, figures and Effort.
struct KernWorkoutOverview: View {
    let row: WorkoutRow
    let title: String
    let sourceName: String
    /// The first route point, for the weather look-up; nil without a route.
    var routeStart: CLLocationCoordinate2D? = nil
    /// The climb a Kern recording measured itself, used when nothing is stored for the row.
    var recordedAscentM: Double? = nil
    var avgHr: Int? = nil
    var maxHr: Int? = nil
    /// The line under the time, e.g. "Saving…" right after a recording ends.
    var status: String? = nil

    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    @AppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = EffortScale.hundred.rawValue   // LOCAL PATCH 201
    @State private var weather: KernWorkoutWeather?
    @State private var ascentM: Double?
    @State private var restingKcal: Double?

    private var seconds: Double { row.durationS ?? Double(row.endTs - row.startTs) }
    private var speedSport: Bool { WorkoutCatalog.usesSpeedReadout(for: row.sport) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.kern(size: 32, .bold))
                if let meters = row.distanceM, meters > 0 {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(KernWorkoutUnits.km(meters)).font(.kern(size: 28, .semibold)).monospacedDigit()
                        Text("km").font(.kern(.body, .semibold))   // LOCAL PATCH 184: shared size
                    }
                    .foregroundStyle(Statement.energy)
                }
                Text(timeLine).font(.kern(.subheadline)).foregroundStyle(Statement.dim).padding(.top, 2)   // LOCAL PATCH 184: shared size
                if let status { Text(status).font(.kern(.footnote)).foregroundStyle(Statement.dim) }   // LOCAL PATCH 184: shared size
            }

            if let weather { weatherRow(weather) }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(Array(tiles.enumerated()), id: \.offset) { _, tile in tile }
            }

            if let effort = row.strain { effortCard(effort) }
        }
        .task(id: row.startTs) { await load() }
    }

    private var timeLine: String {
        let start = Date(timeIntervalSince1970: TimeInterval(row.startTs))
        let end = Date(timeIntervalSince1970: TimeInterval(row.endTs))
        return "\(start.formatted(.dateTime.day().month(.wide).year())), \(Statement.clock(start))–\(Statement.clock(end)) · \(sourceName)"
    }

    private func weatherRow(_ w: KernWorkoutWeather) -> some View {
        HStack(alignment: .top, spacing: 22) {
            if let t = w.tempC {
                weatherItem(w.symbol, "\(Int(t.rounded()))°", String(localized: "Weather"))
            }
            if let h = w.humidityPct {
                weatherItem("humidity.fill", "\(Int(h.rounded())) %", String(localized: "Humidity"))
            }
            if let aqi = w.europeanAqi {
                weatherItem("aqi.medium", "\(aqi)", w.aqiWord.map { String(localized: "Air · \($0)") } ?? String(localized: "Air quality"))
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private func weatherItem(_ symbol: String, _ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Image(systemName: symbol).symbolRenderingMode(.multicolor).font(.kern(size: 15))
                Text(value).font(.kern(.body, .semibold)).monospacedDigit()   // LOCAL PATCH 184: shared size
            }
            Text(label).font(.kern(.caption)).foregroundStyle(Statement.dim)   // LOCAL PATCH 184: shared size
        }
    }

    private var tiles: [KernWorkoutTile] {
        var out = [KernWorkoutTile(label: String(localized: "Workout time"), value: KernWorkoutUnits.clock(seconds),
                                   tint: Statement.energy)]
        if let meters = row.distanceM, meters > 0 {
            out.append(KernWorkoutTile(label: String(localized: "Distance"), value: KernWorkoutUnits.km(meters), unit: "km",
                                       tint: Statement.accent))
        }
        out.append(KernWorkoutTile(label: String(localized: "Active kcal"), value: KernWorkoutUnits.whole(row.energyKcal),
                                   tint: Statement.heart))
        if let active = row.energyKcal, let restingKcal {
            out.append(KernWorkoutTile(label: String(localized: "Total kcal"), value: KernWorkoutUnits.whole(active + restingKcal),
                                       tint: Statement.heart))
        }
        if let ascentM {
            out.append(KernWorkoutTile(label: String(localized: "Elevation gain"), value: Int(ascentM.rounded()).formatted(), unit: "m",
                                       tint: Statement.good))
        }
        if let meters = row.distanceM, meters >= 50, seconds > 0 {
            let speed = meters / seconds
            if speedSport {
                out.append(KernWorkoutTile(label: String(localized: "Avg speed"), value: KernWorkoutUnits.speed(speed * 3.6),
                                           unit: "km/h", tint: Statement.vitals))
            } else {
                out.append(KernWorkoutTile(label: String(localized: "Avg pace"), value: KernWorkoutUnits.pace(1_000 / speed),
                                           unit: "/km", tint: Statement.vitals))
            }
        }
        // LOCAL PATCH 195: no tile for a figure there is none of. A workout from Apple Health with no heart
        // samples showed "Avg heart rate – bpm"; the maximum beside it was already left out.
        if let mean = avgHr ?? row.avgHr, mean > 0 {
            out.append(KernWorkoutTile(label: String(localized: "Avg heart rate"), value: String(mean),
                                       unit: "bpm", tint: Statement.heart))
        }
        if let peak = maxHr ?? row.maxHr {
            out.append(KernWorkoutTile(label: String(localized: "Max heart rate"), value: String(peak), unit: "bpm"))
        }
        if let steps = row.steps {
            out.append(KernWorkoutTile(label: String(localized: "Steps"), value: steps.formatted(.number)))
        }
        return out
    }

    private func effortCard(_ effort: Double) -> some View {
        let band = KernEffortBand.band(effort)
        // LOCAL PATCH 201: the figure on the wearer's Effort scale, as every other Kern readout shows it.
        let scale = UnitPrefs.resolveEffortScale(effortScaleRaw)
        let shown = String(format: scale == .whoop ? "%.1f" : "%.0f", locale: .current,
                           UnitFormatter.effortValue(effort, scale: scale))
        return HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Strain").font(.kern(.caption)).foregroundStyle(Statement.dim)   // LOCAL PATCH 184: shared size
                HStack(spacing: 10) {
                    Text(shown)   // LOCAL PATCH 201: was the stored 0–100 figure, unconverted
                        .font(.kern(.body, .bold)).monospacedDigit()   // LOCAL PATCH 184: shared size
                        .frame(width: 44, height: 44)
                        .background(band.tint.opacity(0.22), in: Circle())
                        .foregroundStyle(band.tint)
                    Text(band.word).font(.kern(size: 28, .semibold)).foregroundStyle(band.tint)
                }
            }
            Spacer()
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(0..<4, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 3)
                        .fill(i < band.bars ? band.tint : Statement.raised)
                        .frame(width: 10, height: CGFloat(12 + i * 9))
                }
            }
        }
        .padding(14)
        .background(Statement.surface, in: RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous))   // LOCAL PATCH 184: shared size
        .accessibilityElement(children: .combine)
        .accessibilityLabel(String(localized: "Strain \(shown) of \(UnitFormatter.effortScaleMax(scale)), \(band.word)"))   // LOCAL PATCH 201
    }

    private func load() async {
        ascentM = (await repo.workoutElevation(for: row))?.ascentM ?? recordedAscentM
        restingKcal = await restingDuringWorkout()
        weather = await KernWeatherLookup.load(row: row, start: routeStart)
    }

    /// The resting energy of the workout's minutes, at the basal rate the Energy page uses for that day.
    private func restingDuringWorkout() async -> Double? {
        let start = Date(timeIntervalSince1970: TimeInterval(row.startTs))
        let dayKey = Repository.localDayKey(start)
        let back = max(0, Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: start),
                                                          to: Date()).day ?? 0)
        let summaries = await repo.energySummaries(days: back + 2, profile: Repository.analyticsProfile(profile))
        guard let basal = summaries.last(where: { $0.day == dayKey })?.basalBurnedSoFar, basal > 0 else { return nil }
        let isToday = Calendar.current.isDateInToday(start)
        let minutesCounted = isToday
            ? max(1, Date().timeIntervalSince(Calendar.current.startOfDay(for: Date())) / 60)
            : 1_440
        return basal / minutesCounted * seconds / 60
    }
}
