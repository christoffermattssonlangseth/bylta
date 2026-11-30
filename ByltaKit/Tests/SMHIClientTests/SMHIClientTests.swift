import Testing
import Foundation
@testable import SMHIClient
import ByltaEngine

func fixture(_ name: String) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
    return try Data(contentsOf: url)
}

/// Replays recorded responses by URL suffix; everything else is a 404.
struct ReplayTransport: HTTPTransport {
    var routes: [String: String] // URL path suffix → fixture name
    func get(_ url: URL) async throws -> (Data, Int) {
        for (suffix, name) in routes where url.path.hasSuffix(suffix) { return (try fixture(name), 200) }
        return (Data("Not found".utf8), 404)
    }
}

let stockholm = Coordinate(latitude: 59.33, longitude: 18.06)
enum iso { static func date(from s: String) -> Date? { ISO8601DateFormatter().date(from: s) } }

@Suite struct ForecastParsingTests {
    @Test func parsesRecordedSnow1gResponse() throws {
        let f = try SMHIClient.parseForecast(try fixture("snow1g_stockholm"))
        #expect(f.hours.count == 88)
        #expect(f.createdTime == iso.date(from: "2026-11-30T08:03:06Z"))
        #expect(abs(f.point.latitude - 59.33036) < 1e-6)
        let first = f.hours[0]
        #expect(first.time == iso.date(from: "2026-11-30T08:00:00Z"))
        #expect(first.intervalStart == iso.date(from: "2026-11-30T07:00:00Z"))
        #expect(first.temperature == 1.9)
        #expect(first.relativeHumidity == 91)
        #expect(first.windSpeed == 4.2)
        #expect(first.precipitationMean == 0.1)
        #expect(first.probabilityOfPrecipitation == 0.23)
        #expect(first.frozenFraction == 0.47)
        #expect(first.precipitationType == .wetSnow)
        #expect(first.cloudCover == 8)
    }

    @Test func handlesMissingValuesAndNoPrecipitationSentinel() throws {
        let f = try SMHIClient.parseForecast(try fixture("snow1g_edgecases"))
        #expect(f.hours.count == 3)
        #expect(f.hours[1].relativeHumidity == nil, "9999 is SMHI's missing value")
        #expect(f.hours[2].frozenFraction == nil, "-9 means no precipitation")
        #expect(f.hours[2].precipitationType == .none)
    }

    @Test func laterStepsAreCoarser() throws {
        let f = try SMHIClient.parseForecast(try fixture("snow1g_stockholm"))
        let last = try #require(f.hours.last)
        #expect(last.time.timeIntervalSince(last.intervalStart) == 12 * 3600)
    }

    @Test func rejectsGarbage() {
        #expect(throws: SMHIError.self) { try SMHIClient.parseForecast(Data("<html>404</html>".utf8)) }
    }

    @Test func forecastURL() {
        #expect(SMHIClient.forecastURL(stockholm).absoluteString ==
                "https://opendata-download-metfcst.smhi.se/api/category/snow1g/version/1/geotype/point/lon/18.0600/lat/59.3300/data.json")
    }
}

@Suite struct ObservationParsingTests {
    @Test func picksNearestActiveStation() throws {
        let stations = try SMHIClient.parseStations(try fixture("metobs_stations_param1"))
        #expect(stations.contains { !$0.active })
        let s = try #require(SMHIClient.nearest(stations, to: stockholm, maxKm: 40))
        #expect(s.id == "98230")
        #expect(s.name == "Stockholm-Observatoriekullen A")
    }

    @Test func noStationWithinRange() throws {
        let stations = try SMHIClient.parseStations(try fixture("metobs_stations_param1"))
        // Middle of the Baltic Sea.
        #expect(SMHIClient.nearest(stations, to: Coordinate(latitude: 57.5, longitude: 20.5), maxKm: 40) == nil)
    }

    @Test func mergesTemperatureAndPrecipitation() throws {
        let w = try SMHIClient.parseObservations(temperature: try fixture("metobs_temp_latestday"),
                                                 precipitation: try fixture("metobs_precip_latestday"), stationName: "Obs")
        #expect(w.hours.count == 25)
        #expect(w.hours.first?.temperature == 2.2)
        #expect(w.hours.allSatisfy { $0.temperature != nil && $0.precipitation != nil })
        #expect(w.hours.map(\.time) == w.hours.map(\.time).sorted())
        #expect(w.latestTemperature == 1.6)
        #expect(w.liquidPrecipitation() > 0)
    }

    @Test func missingPrecipitationStationStillGivesTemperatures() throws {
        let w = try SMHIClient.parseObservations(temperature: try fixture("metobs_temp_latestday"), precipitation: nil, stationName: nil)
        #expect(w.hours.count == 25)
        #expect(w.hours.allSatisfy { $0.precipitation == nil })
    }
}

@Suite struct ClientTests {
    let transport = ReplayTransport(routes: [
        "snow1g/version/1/geotype/point/lon/18.0600/lat/59.3300/data.json": "snow1g_stockholm",
        "parameter/1.json": "metobs_stations_param1",
        "parameter/7.json": "metobs_stations_param7",
        "parameter/1/station/98230/period/latest-day/data.json": "metobs_temp_latestday",
        "parameter/7/station/98230/period/latest-day/data.json": "metobs_precip_latestday",
    ])

    @Test func fetchesForecastAndRecentWeather() async throws {
        let client = SMHIClient(transport: transport)
        let (forecast, raw) = try await client.forecast(at: stockholm)
        #expect(forecast.hours.count == 88)
        #expect(!raw.isEmpty)
        let (recent, rawObs) = try await client.recentWeather(near: stockholm)
        #expect(recent.stationName == "Stockholm-Observatoriekullen A")
        #expect(recent.hours.count == 25)
        #expect(rawObs.count == 2)
    }

    @Test func failingPrecipitationStationKeepsTemperatures() async throws {
        var routes = transport.routes
        routes.removeValue(forKey: "parameter/7/station/98230/period/latest-day/data.json") // → 404
        let client = SMHIClient(transport: ReplayTransport(routes: routes))
        let (recent, _) = try await client.recentWeather(near: stockholm)
        #expect(recent.hours.count == 25)
        #expect(recent.hours.allSatisfy { $0.temperature != nil && $0.precipitation == nil })
    }

    @Test func httpErrorsSurface() async {
        let client = SMHIClient(transport: ReplayTransport(routes: [:]))
        await #expect(throws: SMHIError.self) { try await client.forecast(at: stockholm) }
    }

    @Test func farFromStationsGivesUnknownRecentWeather() async throws {
        let client = SMHIClient(transport: transport)
        let (recent, _) = try await client.recentWeather(near: Coordinate(latitude: 57.5, longitude: 20.5))
        #expect(!recent.hasData)
    }

    @Test func recordedDataRunsThroughTheEngine() async throws {
        let client = SMHIClient(transport: transport)
        let (forecast, _) = try await client.forecast(at: stockholm)
        let (recent, _) = try await client.recentWeather(near: stockholm)
        let day = DayInput(date: iso.date(from: "2026-12-01T06:00:00Z")!, forecast: forecast.hours, recent: recent)
        let r = try #require(RecommendationEngine().recommend(for: day, child: ChildProfile(name: "Test", ageYears: 4)))
        // 1 December 2026 in Stockholm: +2–3 °C, raw, morning drizzle (≈ 0.4 mm/h). A judgement call between
        // the overall and lined rain gear, so whichever isn't chosen goes in the bag.
        #expect(r.zone != .wet)
        #expect(Set([r.outerwear, r.alternative]) == [.winterOverall, .linedRainGear])
        #expect(r.packOther)
        #expect(!ReasonFormatter(language: .sv).text(r.outerwearWhy[0]).isEmpty)
    }
}
