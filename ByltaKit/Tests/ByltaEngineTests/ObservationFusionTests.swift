import Testing
import Foundation
@testable import ByltaEngine

@Suite struct ObservationFusionTests {
    let fusion = ObservationFusion()
    let t0 = local(2026, 12, 1, 0)

    func weather(_ temps: [Double?], _ precip: [Double?]) -> RecentWeather {
        RecentWeather(hours: zip(temps, precip).enumerated().map { i, v in
            ObservedHour(time: t0.addingTimeInterval(Double(i) * 3600), temperature: v.0, precipitation: v.1)
        })
    }

    @Test func nearbyStationDominatesFarStationDoesNot() {
        #expect(fusion.temperature.stationWeight(km: 2) > 0.85)
        #expect(fusion.temperature.stationWeight(km: 15) > 0.55, "Arlanda-like distance: still mostly the station")
        #expect(fusion.temperature.stationWeight(km: 60) < 0.15)
        #expect(fusion.precipitation.stationWeight(km: 18) < 0.15, "showers decorrelate fast")
        #expect(fusion.precipitation.stationWeight(km: 2) > 0.65)
    }

    @Test func weightsFallWithDistance() {
        let ds = [0.0, 5, 10, 20, 40]
        let w = ds.map { fusion.precipitation.stationWeight(km: $0) }
        #expect(zip(w, w.dropFirst()).allSatisfy { $0 > $1 })
    }

    @Test func fusesHourByHour() {
        let station = weather([0, 0], [4, 4])
        let model = weather([2, 2], [0, 0])
        let out = fusion.fuse(station: station, point: model,
                              temperatureStation: .init(name: "Arlanda", distanceKm: 15),
                              precipitationStation: .init(name: "Observatoriekullen", distanceKm: 18))
        let wT = fusion.temperature.stationWeight(km: 15), wP = fusion.precipitation.stationWeight(km: 18)
        #expect(abs(out.hours[0].temperature! - (1 - wT) * 2) < 1e-9)
        #expect(abs(out.hours[0].precipitation! - wP * 4) < 1e-9)
        #expect(out.hours[0].precipitation! < 0.6, "a city shower 18 km away barely wets Täby")
        #expect(out.provenance?.temperatureStation?.name == "Arlanda")
        #expect(out.provenance?.hasPointModel == true)
    }

    @Test func missingSourcesFallBackToTheOther() {
        let station = weather([1, nil], [nil, 0.5])
        let model = weather([3, 3], [0.2, 0.2])
        let out = fusion.fuse(station: station, point: model, temperatureStation: .init(name: "S", distanceKm: 15),
                              precipitationStation: .init(name: "S", distanceKm: 18))
        #expect(out.hours[1].temperature == 3)
        #expect(out.hours[0].precipitation == 0.2)
        let onlyStation = fusion.fuse(station: station, point: .unknown, temperatureStation: .init(name: "S", distanceKm: 15),
                                      precipitationStation: nil)
        #expect(onlyStation.hours[0].temperature == 1)
        #expect(onlyStation.provenance?.temperatureStationWeight == 1)
    }

    @Test func noStationMeansModelOnly() {
        let out = fusion.fuse(station: .unknown, point: weather([2], [1]), temperatureStation: nil, precipitationStation: nil)
        #expect(out.hours.count == 1)
        #expect(out.hours[0].precipitation == 1)
        #expect(out.provenance?.temperatureStationWeight == 0)
    }
}
