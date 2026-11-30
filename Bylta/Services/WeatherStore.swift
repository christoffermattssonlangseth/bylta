import Foundation
import CoreLocation
import Observation
import SwiftData
import ByltaEngine
import SMHIClient

/// Fetches from SMHI, caches the last result in SwiftData, and serves the cache when offline.
@Observable @MainActor
final class WeatherStore {
    private(set) var forecast: Forecast?
    private(set) var recent: RecentWeather = .unknown
    private(set) var fetchedAt: Date?
    private(set) var usedDeviceLocation = false
    /// The coordinate the current forecast is for, and its place name (e.g. "Täby kyrkby").
    private(set) var coordinate: Coordinate?
    private(set) var placeName: String?
    private(set) var isLoading = false
    private(set) var lastError: String?
    /// Which providers made it into the current blend.
    private(set) var sources: [ForecastSource] = []
    /// Learned accuracy per provider (shown in settings).
    private(set) var skill: SourceSkill

    private let context: ModelContext
    private let client = SMHIClient()
    private let yr = YrClient()
    private let openMeteo = OpenMeteoClient()
    /// Each provider's own last forecast, kept so it can be scored once the hours have been observed.
    private var lastSourceForecasts: [SourceForecast]
    private let location = LocationProvider()

    /// Stockholm, used only if we have neither a location nor a saved preschool.
    static let fallback = Coordinate(latitude: 59.3293, longitude: 18.0686)

    init(context: ModelContext) {
        self.context = context
        let d = UserDefaults.standard
        skill = d.data(forKey: "weather.skill").flatMap { try? JSONDecoder().decode(SourceSkill.self, from: $0) } ?? SourceSkill()
        lastSourceForecasts = d.data(forKey: "weather.lastSources").flatMap { try? JSONDecoder().decode([SourceForecast].self, from: $0) } ?? []
        loadCache()
    }

    var isStale: Bool { fetchedAt.map { Date.now.timeIntervalSince($0) > 3 * 3600 } ?? true }

    /// Also refetches when the cache predates multi-source blending (no sources recorded).
    func refreshIfStale() async { if isStale || sources.isEmpty || recent.provenance == nil { await refresh() } }

    @ObservationIgnored private var refreshAgain = false

    func refresh() async {
        // A request during a fetch (e.g. the location mode changed) runs again afterwards instead of being dropped.
        guard !isLoading else { refreshAgain = true; return }
        defer {
            if refreshAgain { refreshAgain = false; Task { await refresh() } }
        }
        isLoading = true
        defer { isLoading = false }

        let coordinate: Coordinate
        var fromDevice = false
        let preschoolOnly = UserDefaults.standard.integer(forKey: SettingsKey.locationMode) == 1
        if !preschoolOnly, let l = await location.currentLocation() {
            coordinate = Coordinate(latitude: l.coordinate.latitude, longitude: l.coordinate.longitude)
            fromDevice = true
        } else if let p = AppSettings.preschool {
            coordinate = Coordinate(latitude: p.lat, longitude: p.lon)
        } else {
            coordinate = Self.fallback
        }

        do {
            // SMHI is the backbone; Yr and Open-Meteo are blended in when they answer.
            async let smhiResult = client.forecast(at: coordinate)
            async let yrResult = try? yr.forecast(at: coordinate)
            async let omResult = try? openMeteo.forecast(at: coordinate)
            async let stationResult = try? client.stationObservations(near: coordinate)
            async let pointResult = try? openMeteo.hindcast(at: coordinate)
            var (fc, _) = try await smhiResult
            let others = await [yrResult, omResult].compactMap { $0 }
            // Observations are nice to have; the engine copes without them.
            let stations = await stationResult
            let point = await pointResult ?? .unknown
            let stationWeather = stations?.weather ?? .unknown
            // The ground model sees stations fused with the model at your exact point.
            let rw = ObservationFusion().fuse(station: stationWeather, point: point,
                                              temperatureStation: stations?.temperatureStation,
                                              precipitationStation: stations?.precipitationStation)

            // Score earlier forecasts against real station measurements only (never against a model).
            // Only forecasts made for (roughly) this place count; each stored hour is future-only when saved,
            // so it can be scored at most once.
            let d = UserDefaults.standard
            let sameSpot = (d.object(forKey: "weather.lastSourcesLat") as? Double).map {
                Coordinate(latitude: $0, longitude: d.double(forKey: "weather.lastSourcesLon")).distance(to: coordinate) < 10
            } ?? false
            if stationWeather.hasData && !lastSourceForecasts.isEmpty && sameSpot {
                skill = skill.updated(previous: lastSourceForecasts, observed: stationWeather)
            }
            let all = [SourceForecast(source: .smhi, hours: fc.hours)] + others
            fc.hours = ForecastBlender(skill: skill).blend(all)
            sources = all.map(\.source)
            let now = Date.now
            lastSourceForecasts = all.map { sf in
                SourceForecast(source: sf.source, hours: sf.hours.filter { $0.time > now && $0.time.timeIntervalSince(now) < 36 * 3600 })
            }
            d.set(coordinate.latitude, forKey: "weather.lastSourcesLat")
            d.set(coordinate.longitude, forKey: "weather.lastSourcesLon")
            d.set(try? JSONEncoder().encode(skill), forKey: "weather.skill")
            d.set(try? JSONEncoder().encode(lastSourceForecasts), forKey: "weather.lastSources")
            d.set(sources.map(\.rawValue), forKey: "weather.sources")

            // Forecasts start at the current hour. Keep the earlier hours of today (and the last 24 h) from the
            // previous fetch, so today's outdoor windows still have data after they've passed, e.g. at pickup.
            if let first = fc.hours.first?.time, let old = forecast?.hours {
                let keep = old.filter { $0.time < first && $0.time > first.addingTimeInterval(-30 * 3600) }
                fc.hours = keep + fc.hours
            }
            forecast = fc
            recent = rw
            fetchedAt = .now
            usedDeviceLocation = fromDevice
            self.coordinate = coordinate
            placeName = await Self.placeName(for: coordinate) ?? placeName
            UserDefaults.standard.set(placeName, forKey: "weather.placeName")
            lastError = nil
            saveCache(coordinate)
        } catch {
            lastError = String(localized: "Kunde inte hämta prognosen. Visar senast sparade.")
        }
    }

    func dayInput(for date: Date) -> DayInput? {
        guard let forecast else { return nil }
        return DayInput(date: date, timeZone: .current, forecast: forecast.hours, recent: recent,
                        ground: AppSettings.ground, windows: AppSettings.windows)
    }

    /// Reverse-geocodes to a neighbourhood or town name (Apple's geocoder; nothing is sent to the weather services).
    private static func placeName(for c: Coordinate) async -> String? {
        let marks = try? await CLGeocoder().reverseGeocodeLocation(CLLocation(latitude: c.latitude, longitude: c.longitude))
        guard let m = marks?.first else { return nil }
        return m.subLocality ?? m.locality ?? m.name
    }

    // MARK: Cache

    private func loadCache() {
        let d = FetchDescriptor<CachedWeather>(sortBy: [SortDescriptor(\.fetchedAt, order: .reverse)])
        guard let c = try? context.fetch(d).first else { return }
        forecast = try? JSONDecoder().decode(Forecast.self, from: c.forecastData)
        recent = (try? JSONDecoder().decode(RecentWeather.self, from: c.recentData)) ?? .unknown
        fetchedAt = c.fetchedAt
        usedDeviceLocation = c.usedDeviceLocation
        coordinate = Coordinate(latitude: c.latitude, longitude: c.longitude)
        placeName = UserDefaults.standard.string(forKey: "weather.placeName")
        sources = (UserDefaults.standard.stringArray(forKey: "weather.sources") ?? []).compactMap(ForecastSource.init)
    }

    private func saveCache(_ c: Coordinate) {
        guard let forecast, let fData = try? JSONEncoder().encode(forecast),
              let rData = try? JSONEncoder().encode(recent) else { return }
        try? context.delete(model: CachedWeather.self)
        context.insert(CachedWeather(fetchedAt: fetchedAt ?? .now, latitude: c.latitude, longitude: c.longitude,
                                     usedDeviceLocation: usedDeviceLocation, forecastData: fData, recentData: rData))
        try? context.save()
    }
}
