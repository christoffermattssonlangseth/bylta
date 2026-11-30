import Foundation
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
    private(set) var isLoading = false
    private(set) var lastError: String?

    private let context: ModelContext
    private let client = SMHIClient()
    private let location = LocationProvider()

    /// Stockholm, used only if we have neither a location nor a saved preschool.
    static let fallback = Coordinate(latitude: 59.3293, longitude: 18.0686)

    init(context: ModelContext) {
        self.context = context
        loadCache()
    }

    var isStale: Bool { fetchedAt.map { Date.now.timeIntervalSince($0) > 3 * 3600 } ?? true }

    func refreshIfStale() async { if isStale { await refresh() } }

    func refresh() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }

        let coordinate: Coordinate
        var fromDevice = false
        if let l = await location.currentLocation() {
            coordinate = Coordinate(latitude: l.coordinate.latitude, longitude: l.coordinate.longitude)
            fromDevice = true
        } else if let p = AppSettings.preschool {
            coordinate = Coordinate(latitude: p.lat, longitude: p.lon)
        } else {
            coordinate = Self.fallback
        }

        do {
            let (fc, _) = try await client.forecast(at: coordinate)
            // Observations are nice to have; the engine copes without them.
            let rw = (try? await client.recentWeather(near: coordinate).0) ?? .unknown
            forecast = fc
            recent = rw
            fetchedAt = .now
            usedDeviceLocation = fromDevice
            lastError = nil
            saveCache(coordinate)
        } catch {
            lastError = String(localized: "Kunde inte hämta prognosen. Visar senast sparade.")
        }
    }

    func dayInput(for date: Date) -> DayInput? {
        guard let forecast else { return nil }
        return DayInput(date: date, forecast: forecast.hours, recent: recent,
                        ground: AppSettings.ground, windows: AppSettings.windows)
    }

    // MARK: Cache

    private func loadCache() {
        let d = FetchDescriptor<CachedWeather>(sortBy: [SortDescriptor(\.fetchedAt, order: .reverse)])
        guard let c = try? context.fetch(d).first else { return }
        forecast = try? JSONDecoder().decode(Forecast.self, from: c.forecastData)
        recent = (try? JSONDecoder().decode(RecentWeather.self, from: c.recentData)) ?? .unknown
        fetchedAt = c.fetchedAt
        usedDeviceLocation = c.usedDeviceLocation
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
