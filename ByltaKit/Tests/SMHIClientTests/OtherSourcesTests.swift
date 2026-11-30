import Testing
import Foundation
@testable import SMHIClient
import ByltaEngine

@Suite struct YrTests {
    @Test func parsesRecordedResponse() throws {
        let f = try YrClient.parse(try fixture("yr_stockholm"))
        #expect(f.source == .yr)
        #expect(f.hours.count >= 20)
        let first = try #require(f.hours.first)
        #expect(first.time == iso.date(from: "2026-11-30T09:00:00Z"))
        #expect(first.temperature == 2.0)
        #expect(first.relativeHumidity == 88.5)
        #expect(abs((first.cloudCover ?? 0) - 95.8 / 100 * 8) < 1e-9)
        // 10/90 percentiles 1.2 and 2.8 → σ ≈ 0.62
        #expect(abs((first.temperatureSpread ?? 0) - 1.6 / 2.563) < 1e-6)
    }

    @Test func precipitationIsShiftedToTheHourItEnds() throws {
        let f = try YrClient.parse(try fixture("yr_stockholm"))
        // The fixture forecasts 0.2 mm of light rain for 06:00–07:00Z on 1 Dec, which lands on the 07:00 step.
        let h = try #require(f.hours.first { $0.time == iso.date(from: "2026-12-01T07:00:00Z") })
        #expect(h.precipitationMean == 0.2)
        #expect(h.frozenFraction == 0)
        #expect(h.precipitationType == .rain)
    }

    @Test func symbolCodes() {
        #expect(YrClient.frozenFraction(symbol: "heavysnowshowers_day") == 0.95)
        #expect(YrClient.frozenFraction(symbol: "lightsleet") == 0.5)
        #expect(YrClient.frozenFraction(symbol: "rain") == 0)
        #expect(YrClient.frozenFraction(symbol: "cloudy") == nil)
    }

    @Test func urlUsesFourDecimals() {
        #expect(YrClient.url(Coordinate(latitude: 59.329323, longitude: 18.068581)).absoluteString ==
                "https://api.met.no/weatherapi/locationforecast/2.0/complete?lat=59.3293&lon=18.0686")
    }

    @Test func identifiesItselfToMET() {
        #expect(YrClient.userAgent.hasPrefix("Bylta/"))
        #expect(YrClient.userAgent.contains("github.com"))
    }
}

@Suite struct OpenMeteoTests {
    @Test func parsesRecordedResponse() throws {
        let f = try OpenMeteoClient.parse(try fixture("openmeteo_stockholm"))
        #expect(f.source == .openMeteo)
        #expect(f.hours.count == 72)
        let h = try #require(f.hours.first { $0.time == iso.date(from: "2026-11-30T08:00:00Z") })
        #expect(h.temperature == 1.9)
        #expect(h.precipitationMean == 0.5)
        #expect(h.frozenFraction == 0, "rain, no snowfall")
    }
}

@Suite struct HindcastTests {
    @Test func keepsOnlyThePast24Hours() throws {
        let now = iso.date(from: "2026-11-30T09:30:00Z")!
        let w = try OpenMeteoClient.parseHindcast(try fixture("openmeteo_hindcast_stockholm"), now: now)
        #expect(w.hours.count == 24)
        #expect(w.hours.last!.time == iso.date(from: "2026-11-30T09:00:00Z"))
        #expect(w.hours.allSatisfy { $0.temperature != nil && $0.precipitation != nil })
        let h = try #require(w.hours.first { $0.time == iso.date(from: "2026-11-29T22:00:00Z") })
        #expect(h.temperature == 3.9)
    }

    @Test func hindcastURLAsksForThePastDay() {
        #expect(OpenMeteoClient.hindcastURL(Coordinate(latitude: 59.5, longitude: 18.07)).absoluteString.contains("past_days=1"))
    }
}

@Suite struct StationRefTests {
    @Test func reportsStationsAndDistances() async throws {
        let client = SMHIClient(transport: ClientTests().transport)
        let o = try await client.stationObservations(near: stockholm)
        #expect(o.temperatureStation?.name == "Stockholm-Observatoriekullen A")
        #expect((o.temperatureStation?.distanceKm ?? 99) < 2)
        #expect(o.weather.hours.count == 25)
    }
}

@Suite struct BlendingTests {
    @Test func recordedSourcesBlendIntoOneForecast() throws {
        let smhi = SourceForecast(source: .smhi, hours: try SMHIClient.parseForecast(try fixture("snow1g_stockholm")).hours)
        let yr = try YrClient.parse(try fixture("yr_stockholm"))
        let om = try OpenMeteoClient.parse(try fixture("openmeteo_stockholm"))
        let blended = ForecastBlender().blend([smhi, yr, om])
        #expect(blended.count == smhi.hours.count)
        let h = try #require(blended.first { $0.time == iso.date(from: "2026-11-30T10:00:00Z") })
        #expect(h.sources == 3)
        #expect(h.temperatureSpread != nil)
    }
}
