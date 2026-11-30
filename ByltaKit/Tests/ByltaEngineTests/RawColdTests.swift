import Testing
import Foundation
@testable import ByltaEngine

/// "Rått" / "ruggigt": damp, overcast air a few degrees above zero feels colder than the thermometer.
@Suite struct RawColdTests {
    let config = RuleConfig.default

    @Test func rawnessIndex() {
        #expect(config.rawness(temperature: 2, humidity: 95, cloudOktas: 8) == 1, "a classic raw November day")
        #expect(config.rawness(temperature: 2, humidity: 60, cloudOktas: 8) == 0, "dry air is not raw")
        #expect(config.rawness(temperature: 2, humidity: 95, cloudOktas: 0) == 0.5, "sunshine halves it")
        #expect(config.rawness(temperature: -10, humidity: 95, cloudOktas: 8) == 0, "deep cold is a different kind of cold")
        #expect(config.rawness(temperature: 15, humidity: 95, cloudOktas: 8) == 0)
        #expect(config.rawness(temperature: 6, humidity: 95, cloudOktas: 8) == 0.5, "tapers off towards +7 °C")
        #expect(config.rawness(temperature: 2, humidity: nil, cloudOktas: 8) == 0)
    }

    func day(_ rh: Double, cloud: Double) -> DayInput {
        DayInput(date: local(2026, 12, 15, 7),
                 forecast: forecastDay(2026, 12, 15) { _ in H(t: 3.5, rh: rh, wind: 1, cloud: cloud) },
                 recent: observedNight(2026, 12, 15) { _ in (t: 2, mm: 0) })
    }

    @Test func aRawDayIsDressedWarmer() {
        let crisp = recommend(day(60, cloud: 1))
        let raw = recommend(day(96, cloud: 8))
        #expect(crisp.outerwear == .linedRainGear)
        #expect(raw.outerwear == .winterOverall, "+3.5 °C but damp and grey: the overall")
        #expect(raw.outerwearWhy.contains { if case .rawCold = $0 { true } else { false } })
        #expect(!crisp.outerwearWhy.contains { if case .rawCold = $0 { true } else { false } })
        #expect((raw.exposure.rawness ?? 0) > 0.9)
        #expect(raw.exposure.coldestFeelsLike == crisp.exposure.coldestFeelsLike, "wind chill and rawness are stored apart")
    }

    @Test func feelsLikeForKidsIncludesRawCold() {
        let raw = recommend(day(96, cloud: 8)), crisp = recommend(day(60, cloud: 1))
        #expect(raw.rawColdEffect > 1.2, "about ρ·r = 1.5 on a fully raw day")
        #expect(abs(raw.feelsLikeForKids - (raw.exposure.coldestFeelsLike - raw.rawColdEffect)) < 1e-9)
        #expect(crisp.rawColdEffect == 0)
        #expect(crisp.feelsLikeForKids == crisp.exposure.coldestFeelsLike)
        let e = RecommendationEngine()
        let w = e.signals(for: day(96, cloud: 8)).windows[0]
        #expect(e.feelsForKids(w) < w.feelsLike)
    }

    @Test func noLearnedEffectMeansNoDifference() {
        let e = RecommendationEngine(rawnessEffect: 0)
        let a = e.recommend(for: day(60, cloud: 1), child: child)!, b = e.recommend(for: day(96, cloud: 8), child: child)!
        #expect(a.outerwear == b.outerwear)
    }

    /// Feedback learns how much rawness matters: "too cold" on raw days, "just right" on crisp days at the same
    /// temperature, in the same outfit, can only be explained by rawness.
    @Test func feedbackLearnsTheRawEffect() {
        func days(raw: Double, answer: FeedbackAnswer, start: Int) -> [FeedbackDay] {
            (0..<20).map { i in
                let date = local(2026, 11, 1, 16).addingTimeInterval(Double(start + i) * 86400)
                return FeedbackDay(exposure: DayExposure(date: date, outerwear: .linedRainGear, comfortMargin: 0, coldestFeelsLike: 4,
                                                         warmestTemperature: 5, probabilityWet: 0.1, rawness: raw),
                                   reports: [FeedbackReport(date: date, source: .teacher, answer: answer)])
            }
        }
        let fit = FamilyModel().current([.init(child: child, days: days(raw: 1, answer: .tooCold, start: 0)
                                                                + days(raw: 0, answer: .justRight, start: 30))])
        #expect(fit.rawness.mean > config.rawnessPriorMean + 0.5, "the family's kids feel raw days more than average")
        #expect(fit.rawness.sd < config.rawnessPriorSD)
        let none = FamilyModel().current([.init(child: child, days: [])])
        #expect(abs(none.rawness.mean - config.rawnessPriorMean) < 0.05, "no evidence: the prior")
    }
}
