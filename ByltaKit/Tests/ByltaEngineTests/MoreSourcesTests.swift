import Testing
import Foundation
@testable import ByltaEngine

/// Reima, NHI and Norwegian preschool practice.
@Suite struct MoreSourcesTests {
    @Test func theYoungestStartOutRunningColder() {
        let c = RuleConfig.default
        #expect(c.agePriorMean(ageYears: 1) < c.agePriorMean(ageYears: 2))
        #expect(c.agePriorMean(ageYears: 2) < 0 && c.agePriorMean(ageYears: 4) == 0)
        let toddler = ChildProfile(name: "Liten", ageYears: 2), big = ChildProfile(name: "Stor", ageYears: 5)
        let fit = FamilyModel().fit([.init(child: toddler, days: []), .init(child: big, days: [])])
        #expect(fit.profiles[toddler.id]!.offsetMean < fit.profiles[big.id]!.offsetMean - 0.3)
    }

    @Test func rainTrousersOverTheOverallNeedBoth() {
        #expect(ChildProfile(name: "a", ageYears: 4).owns(.outerwear(.overallRainPants)))
        let noRain = ChildProfile(name: "b", ageYears: 4,
                                  ownedItems: Garment.defaultOwned.subtracting([.outerwear(.linedRainGear), .outerwear(.rainGear)]))
        #expect(!noRain.owns(.outerwear(.overallRainPants)))
    }

    @Test func rainTrousersKeepTheSeatDry() {
        let c = RuleConfig.default
        let combo = c.leak(.overallRainPants, mmPerHour: 0, waterColumn: nil)
        #expect(combo.ground < c.leak(.winterOverall, mmPerHour: 0, waterColumn: nil).ground / 5)
    }

    @Test func rainTrousersAreNotForDryDays() {
        let dry = DayInput(date: local(2026, 12, 13, 7), forecast: forecastDay(2026, 12, 13) { _ in H(t: -3, rh: 70, wind: 1) },
                           recent: observedNight(2026, 12, 13) { _ in (t: -4, mm: 0) })
        #expect(recommend(dry).outerwear == .winterOverall)
    }

    @Test func midseasonOverallIsOptInAndFitsCoolDryDays() {
        #expect(!ChildProfile(name: "a", ageYears: 4).owns(.outerwear(.midseasonOverall)))
        let kid = ChildProfile(name: "a", ageYears: 4, ownedItems: Garment.defaultOwned.union([.outerwear(.midseasonOverall)]))
        let cool = DayInput(date: local(2027, 4, 10, 7), forecast: forecastDay(2027, 4, 10) { _ in H(t: 7, rh: 60, wind: 1, cloud: 2) },
                            recent: observedNight(2027, 4, 10) { _ in (t: 4, mm: 0) })
        #expect(recommend(cool, kid).outerwear == .midseasonOverall)
    }
}
