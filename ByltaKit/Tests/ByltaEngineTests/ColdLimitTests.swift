import Testing
import Foundation
@testable import ByltaEngine

/// Norwegian outdoor-time guidance by wind-chill temperature (Bergen kommune; Helsenorge).
@Suite struct ColdLimitTests {
    func day(_ t: Double, wind: Double) -> DayInput {
        DayInput(date: local(2027, 1, 15, 7), forecast: forecastDay(2027, 1, 15) { _ in H(t: t, rh: 70, wind: wind, cloud: 2) },
                 recent: observedNight(2027, 1, 15) { _ in (t: t, mm: 0) })
    }
    func advice(_ r: ChildRecommendation) -> ColdAdvice? {
        for w in r.outerwearWhy { if case let .coldLimit(_, a) = w { return a } }
        return nil
    }

    @Test func mildColdHasNoWarning() {
        #expect(advice(recommend(day(-5, wind: 1))) == nil)
    }

    @Test func minusTenEffectiveIsWatchForOlderAndIndoorsForUnderThree() {
        let d = day(-6, wind: 6)   // about −11 with the wind at child height
        let feels = RecommendationEngine().signals(for: d).windows.map(\.feelsLike).min()!
        #expect(feels <= -10 && feels > -15)
        #expect(advice(recommend(d)) == .watch)
        #expect(advice(recommend(d, ChildProfile(name: "Liten", ageYears: 2))) == .indoorsUnder3)
    }

    @Test func minusFifteenEffectiveMeansShortOutingsForEveryone() {
        let r = recommend(day(-14, wind: 5))
        #expect(advice(r) == .shortOutings)
        #expect(!ReasonFormatter(language: .sv).text(r.outerwearWhy[0]).isEmpty)
    }
}
