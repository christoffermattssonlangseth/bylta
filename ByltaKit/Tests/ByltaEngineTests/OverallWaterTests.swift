import Testing
import Foundation
@testable import ByltaEngine

/// A winter overall is water-resistant, not waterproof: light rain is mostly fine, sitting in the wet is not.
@Suite struct OverallWaterTests {
    /// Morning drizzle at `mm` per hour, dry afternoon; +2.5 °C, raw and overcast (like 1 Dec 2026).
    func drizzle(_ mm: Double) -> DayInput {
        DayInput(date: local(2026, 12, 1, 7),
                 forecast: forecastDay(2026, 12, 1) { h in
                     h < 12 ? H(t: 2.4, rh: 97, wind: 4.6, mm: mm, pop: 0.85, frozen: 0, type: .rain, cloud: 8)
                            : H(t: 2.8, rh: 98, wind: 3.6, pop: 0.05, cloud: 8) },
                 recent: observedNight(2026, 12, 1) { _ in (t: 2, mm: 0) })
    }

    @Test func leakGrowsWithRainAndShrinksWithWaterColumn() {
        let c = RuleConfig.default
        let light = c.leak(.winterOverall, mmPerHour: 0.3, waterColumn: nil)
        let heavy = c.leak(.winterOverall, mmPerHour: 3, waterColumn: nil)
        #expect(abs(c.leak(.winterOverall, mmPerHour: 0.5, waterColumn: nil).above - 0.35) < 0.02)
        #expect(light.above < 0.25 && heavy.above > 0.9)
        #expect(light.ground == 0.7, "sitting in the wet leaks regardless of rain")
        let good = c.leak(.winterOverall, mmPerHour: 0.5, waterColumn: 20_000)
        let poor = c.leak(.winterOverall, mmPerHour: 0.5, waterColumn: 5_000)
        #expect(good.above < 0.35 && poor.above > 0.35 && good.ground < poor.ground)
        #expect(c.leak(.linedRainGear, mmPerHour: 5, waterColumn: nil).above == 0)
    }

    @Test func drizzleIsAJudgementCallNotTheRainRule() {
        let r = recommend(drizzle(0.3))
        #expect(r.zone != .wet, "0.3 mm/h is below real rain")
        #expect(r.scenarioShares[.winterOverall, default: 0] > 0.2, "the overall is a real contender")
    }

    @Test func realRainStillMeansRainGear() {
        let r = recommend(drizzle(1.2))
        #expect(r.zone == .wet)
        #expect(r.outerwear == .linedRainGear)
        #expect(r.mid == .thickWool, "raw, windy and below +1 °C as felt")
    }

    @Test func aBetterOverallHandlesMoreDrizzle() {
        let poor = ChildProfile(name: "a", ageYears: 4, overallWaterColumn: 3_000)
        let good = ChildProfile(name: "b", ageYears: 4, overallWaterColumn: 20_000)
        let d = drizzle(0.4)
        #expect(recommend(d, good).scenarioShares[.winterOverall, default: 0] > recommend(d, poor).scenarioShares[.winterOverall, default: 0])
    }

    @Test func wetLearningUsesTheChanceOfGettingWetThroughTheOverall() {
        let r = recommend(drizzle(0.3))
        if r.outerwear == .winterOverall { #expect(r.exposure.probabilityWet < r.probabilityWet) }
    }
}
