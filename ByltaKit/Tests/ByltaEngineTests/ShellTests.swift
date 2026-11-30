import Testing
import Foundation
@testable import ByltaEngine

/// Skalkläder: as warm as the middle layer under them (Skidjacka.se; Polarn O. Pyret's layer principle).
@Suite struct ShellTests {
    func dry(_ t: Double, snow: Bool? = nil) -> DayInput {
        DayInput(date: local(2026, 12, 15, 7), forecast: forecastDay(2026, 12, 15) { _ in H(t: t, rh: 60, wind: 1, cloud: 2) },
                 recent: observedNight(2026, 12, 15) { _ in (t: t, mm: 0) }, ground: GroundObservation(snowOnGround: snow))
    }

    @Test func middleLayerFollowsTheTemperature() {
        let c = RuleConfig.default
        #expect(c.shellOption(effective: 10).mid == .fleece)
        #expect(c.shellOption(effective: 2).mid == .thickWool)
        #expect(c.shellOption(effective: -6).mid == .insulated)
        #expect(c.shellOption(effective: 10).cost == 0)
    }

    @Test func dryCoolDaysGoToShellClothing() {
        let r = recommend(dry(8), shellChild)
        #expect(r.outerwear == .softshell)
        #expect(r.mid == .fleece)
        let cooler = recommend(dry(2.5), shellChild)
        #expect(cooler.outerwear == .softshell)
        #expect(cooler.mid == .thickWool)
    }

    @Test func rainStillMeansRainGear() {
        let day = DayInput(date: local(2026, 12, 15, 7),
                           forecast: forecastDay(2026, 12, 15) { _ in H(t: 4, rh: 95, mm: 1.2, pop: 0.9, frozen: 0, type: .rain) })
        #expect(recommend(day, shellChild).outerwear.isWaterproof)
    }

    @Test func snowAndColdGoToTheOverall() {
        #expect(recommend(dry(-6, snow: true), shellChild).outerwear == .winterOverall)
    }

    @Test func youngestChildrenPreferTheOverall() {
        let toddler = ChildProfile(name: "Liten", ageYears: 2, ownedItems: Garment.all)
        #expect(recommend(dry(-2), toddler).outerwear == .winterOverall)
    }

    @Test func shellClothingIsOptIn() {
        #expect(!ChildProfile(name: "x", ageYears: 4).owns(.outerwear(.softshell)))
        #expect(!ChildProfile(name: "x", ageYears: 4).owns(.mid(.insulated)))
        #expect(ChildProfile(name: "x", ageYears: 4).owns(.outerwear(.winterOverall)))
    }

    @Test func rawNovemberDayWithoutShellsIsTheOverall() {
        // +1.9 °C, 91 % humidity, overcast, 4 m/s, dry: feels about −2.4 °C for the kids.
        let d = DayInput(date: local(2026, 12, 1, 7),
                         forecast: forecastDay(2026, 12, 1) { _ in H(t: 1.9, rh: 91, wind: 4.2, pop: 0.05, cloud: 8) },
                         recent: observedNight(2026, 12, 1) { _ in (t: 2, mm: 0) })
        let r = recommend(d)
        #expect(r.outerwear == .winterOverall)
        #expect(r.confidence > 0.9)
    }

    @Test func familiesWithoutShellsAreUnaffected() {
        let r = recommend(dry(8), child)
        #expect(r.outerwear != .softshell)
        #expect(r.scenarioShares[.softshell] == nil, "clothes the family doesn't own don't compete")
    }
}
