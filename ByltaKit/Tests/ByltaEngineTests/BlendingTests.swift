import Testing
import Foundation
@testable import ByltaEngine

@Suite struct ForecastBlenderTests {
    let t0 = local(2026, 12, 2, 9)

    func src(_ s: ForecastSource, _ temps: [Double], pop: Double? = nil, frozen: Double? = nil, spread: Double? = nil) -> SourceForecast {
        SourceForecast(source: s, hours: temps.enumerated().map { i, t in
            var h = HourlyForecast(time: t0.addingTimeInterval(Double(i) * 3600), temperature: t,
                                   probabilityOfPrecipitation: pop, frozenFraction: frozen)
            h.temperatureSpread = spread
            return h
        })
    }

    @Test func equalSkillGivesTheMean() {
        let b = ForecastBlender().blend([src(.smhi, [0, 1]), src(.yr, [2, 3])])
        #expect(b.map(\.temperature) == [1, 2])
        #expect(b[0].sources == 2)
    }

    @Test func disagreementBecomesSpread() {
        let agree = ForecastBlender().blend([src(.smhi, [1]), src(.yr, [1]), src(.openMeteo, [1])])
        let disagree = ForecastBlender().blend([src(.smhi, [-1]), src(.yr, [1]), src(.openMeteo, [3])])
        let blendSD = (1 / (3 * SourceSkill().weight(.smhi))).squareRoot()
        #expect(abs((agree[0].temperatureSpread ?? -1) - blendSD) < 1e-9, "only the blend's own expected error")
        #expect((disagree[0].temperatureSpread ?? 0) > 1.5)
    }

    @Test func percentileSpreadIsKeptEvenWhenMeansAgree() {
        let b = ForecastBlender().blend([src(.smhi, [1]), src(.yr, [1], spread: 1.2)])
        #expect((b[0].temperatureSpread ?? 0) > 0.8)
    }

    @Test func probabilitiesArePooled() {
        let b = ForecastBlender().blend([src(.smhi, [0], pop: 0.2, frozen: 1), src(.yr, [0], pop: 0.8, frozen: 0)])
        #expect(abs((b[0].probabilityOfPrecipitation ?? 0) - 0.5) < 1e-9)
        #expect(abs((b[0].frozenFraction ?? 0) - 0.5) < 1e-9)
    }

    @Test func missingHoursFallBackToSMHI() {
        let b = ForecastBlender().blend([src(.smhi, [0, 1, 2]), src(.yr, [4])])
        #expect(b.map(\.temperature) == [2, 1, 2])
        #expect(b[2].sources == nil)
    }

    @Test func singleSourceIsUnchanged() {
        let s = src(.smhi, [0, 1])
        #expect(ForecastBlender().blend([s]) == s.hours)
    }

    @Test func skillShiftsTheWeights() {
        var skill = SourceSkill()
        let observed = RecentWeather(hours: (0..<24).map { ObservedHour(time: t0.addingTimeInterval(Double($0) * 3600), temperature: 0, precipitation: 0) })
        let previous = [src(.smhi, Array(repeating: 0.2, count: 24)), src(.yr, Array(repeating: 2.5, count: 24))]
        for _ in 0..<10 { skill = skill.updated(previous: previous, observed: observed) }
        #expect(skill.weight(.smhi) > 2 * skill.weight(.yr))
        let b = ForecastBlender(skill: skill).blend([src(.smhi, [0]), src(.yr, [4])])
        #expect(b[0].temperature < 1.5, "pulled towards the source that has been right")
    }

    @Test func newSourcesStartAtThePrior() {
        let s = SourceSkill()
        #expect(s.weight(.smhi) == s.weight(.yr))
        #expect(s.rmse(.openMeteo) == nil)
        #expect(abs(s.posterior(.yr).expectedVariance - 1.7) < 1e-9)
    }

    @Test func conjugateUpdateNarrowsTheInterval() {
        let observed = RecentWeather(hours: (0..<24).map { ObservedHour(time: t0.addingTimeInterval(Double($0) * 3600), temperature: 0, precipitation: 0) })
        var skill = SourceSkill()
        let before = skill.rmseInterval(.smhi)
        for _ in 0..<5 { skill = skill.updated(previous: [src(.smhi, Array(repeating: 0.5, count: 24))], observed: observed) }
        let after = skill.rmseInterval(.smhi)
        #expect(after.hi - after.lo < before.hi - before.lo)
        let r = skill.rmse(.smhi)!
        #expect(after.lo < r && r < after.hi)
        #expect(r < 1.0, "pulled from the 1.3 °C prior towards the observed 0.5 °C")
    }

    @Test func spreadWidensTheScenarios() {
        // Identical mean, but sources disagree: confidence must drop on a borderline day.
        func day(spread: Double?) -> DayInput {
            let fc = forecastDay(2026, 12, 15) { _ in H(t: 2.5, rh: 60, wind: 1) }.map { h -> HourlyForecast in
                var h = h; h.temperatureSpread = spread; return h
            }
            return DayInput(date: local(2026, 12, 15, 7), forecast: fc, recent: observedNight(2026, 12, 15) { _ in (t: 0, mm: 0) })
        }
        let calm = recommend(day(spread: nil))
        let unsure = recommend(day(spread: 3))
        #expect(unsure.confidence < calm.confidence || unsure.outerwear != calm.outerwear)
    }
}
