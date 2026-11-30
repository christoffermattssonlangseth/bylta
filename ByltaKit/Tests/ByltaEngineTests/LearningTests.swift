import Testing
import Foundation
@testable import ByltaEngine

@Suite struct LearningTests {
    let exposure = DayExposure(date: local(2026, 12, 1, 16), outerwear: .winterOverall, comfortMargin: 0,
                               coldestFeelsLike: -2, warmestTemperature: 0, probabilityWet: 0.1)
    let learner = Learner()

    @Test func tooColdMovesOffsetDownAndHistoryIsRecorded() {
        let (c, step) = learner.apply([FeedbackReport(date: .now, source: .parent, answer: .tooCold)], exposure: exposure, to: child)
        #expect(c.offsetMean < -0.3)
        #expect(step.offsetBefore == 0 || abs(step.offsetBefore) < 1e-9)
        #expect(step.offsetAfter == c.offsetMean)
    }

    @Test func tooWarmMovesOffsetUp() {
        let (c, _) = learner.apply([FeedbackReport(date: .now, source: .parent, answer: .tooWarm)], exposure: exposure, to: child)
        #expect(c.offsetMean > 0.3)
    }

    @Test func justRightNarrowsWithoutShifting() {
        var c = child
        for _ in 0..<10 { c = learner.apply([FeedbackReport(date: .now, source: .parent, answer: .justRight)], exposure: exposure, to: c).0 }
        #expect(abs(c.offsetMean) < 0.05)
        #expect(c.offsetSD < child.offsetSD * 0.7)
    }

    @Test func repeatedColdConvergesButStaysBounded() {
        var c = child
        for _ in 0..<15 { c = learner.apply([FeedbackReport(date: .now, source: .parent, answer: .tooCold)], exposure: exposure, to: c).0 }
        #expect(c.offsetMean < -2)
        #expect(c.offsetMean > -8)
    }

    @Test func justRightOnAColdOutfitMeansTheChildRunsWarm() {
        var cold = exposure
        cold.outerwear = .linedRainGear
        cold.comfortMargin = -4 // the outfit was 4 °C too cold for a typical child
        let (c, _) = learner.apply([FeedbackReport(date: .now, source: .teacher, answer: .justRight)], exposure: cold, to: child)
        #expect(c.offsetMean > 0.5)
    }

    @Test func teacherCountsMoreThanChild() {
        let (t, _) = learner.apply([FeedbackReport(date: .now, source: .teacher, answer: .tooCold)], exposure: exposure, to: child)
        let (k, _) = learner.apply([FeedbackReport(date: .now, source: .child, answer: .tooCold)], exposure: exposure, to: child)
        #expect(t.offsetMean < k.offsetMean)
    }

    @Test func manyReportsOnOneDayAreCapped() {
        let many = (0..<6).map { _ in FeedbackReport(date: .now, source: .parent, answer: .tooCold) }
        let (capped, _) = learner.apply(many, exposure: exposure, to: child)
        var twoDays = child
        for _ in 0..<2 { twoDays = learner.apply([FeedbackReport(date: .now, source: .parent, answer: .tooCold)], exposure: exposure, to: twoDays).0 }
        #expect(capped.offsetMean > twoDays.offsetMean, "one day's chorus counts less than two separate days")
    }

    @Test func wetnessIsBetaBinomialWithDryDenominator() {
        let wet = learner.apply([FeedbackReport(date: .now, source: .teacher, answer: .gotWet)], exposure: exposure, to: child).0
        #expect(wet.wetness.alpha == child.wetness.alpha + 1)
        #expect(wet.wetness.mean > child.wetness.mean)
        let dry = learner.apply([FeedbackReport(date: .now, source: .parent, answer: .justRight)], exposure: exposure, to: child).0
        #expect(dry.wetness.beta == child.wetness.beta + 1)
        #expect(dry.wetness.mean < child.wetness.mean)
    }

    @Test func wetInRainGearSuggestsLeakyGear() {
        var rain = exposure
        rain.outerwear = .linedRainGear
        var c = child
        var step: LearningStep?
        for _ in 0..<2 { (c, step) = learner.apply([FeedbackReport(date: .now, source: .parent, answer: .gotWet)], exposure: rain, to: c) }
        #expect(step?.leakyRainGearSuspected == true)
        #expect(c.wetness.alpha == child.wetness.alpha, "rain-gear soakings don't count as ground wetness")
    }

    @Test func learnedWetnessRaisesGroundRiskForThatChild() {
        var c = child
        for _ in 0..<5 { c = learner.apply([FeedbackReport(date: .now, source: .teacher, answer: .gotWet)], exposure: exposure, to: c).0 }
        #expect(c.wetness.logOddsShift(config: .default) > 1)
        let day = DayInput(
            date: local(2026, 12, 16, 7),
            forecast: forecastDay(2026, 12, 16) { _ in H(t: 1, rh: 85, wind: 1) },
            recent: observedNight(2026, 12, 16) { _ in (t: 1, mm: 0.1) })
        let before = recommend(day)
        let after = recommend(day, c)
        #expect(after.probabilityWetGround > before.probabilityWetGround)
    }

    @Test func learnedOffsetFeedsBackIntoRecommendations() {
        var c = ChildProfile(name: "Kall", ageYears: 3)
        for _ in 0..<8 { c = learner.apply([FeedbackReport(date: .now, source: .parent, answer: .tooCold)], exposure: exposure, to: c).0 }
        let day = DayInput(
            date: local(2026, 12, 17, 7),
            forecast: forecastDay(2026, 12, 17) { _ in H(t: 0.5, rh: 85, wind: 1) },
            recent: observedNight(2026, 12, 17) { _ in (t: 0, mm: 0) })
        #expect(recommend(day, c).outerwear == .winterOverall)
        #expect(recommend(day, c).outerwearWhy.contains { if case .childOffset = $0 { true } else { false } })
    }
}

@Suite struct ReplayTests {
    let learner = Learner()
    func day(_ d: Int, _ answers: [FeedbackAnswer], source: FeedbackSource = .parent) -> FeedbackDay {
        FeedbackDay(exposure: DayExposure(date: local(2026, 12, d, 16), outerwear: .winterOverall, comfortMargin: 0,
                                          coldestFeelsLike: -2, warmestTemperature: 0, probabilityWet: 0.1),
                    reports: answers.map { FeedbackReport(date: local(2026, 12, d, 16), source: source, answer: $0) })
    }

    @Test func replayEqualsIncrementalUpdates() {
        let days = [day(1, [.tooCold]), day(2, [.justRight]), day(3, [.tooCold])]
        var incremental = child
        for d in days { incremental = learner.apply(d.reports, exposure: d.exposure, to: incremental).0 }
        let (replayed, steps) = learner.replay(days.shuffled(), for: child)
        #expect(abs(replayed.offsetMean - incremental.offsetMean) < 1e-9)
        #expect(steps.count == 3)
        #expect(steps.map(\.date) == days.map(\.exposure.date))
    }

    @Test func deletingAReportUndoesIt() {
        let (with, _) = learner.replay([day(1, [.tooCold]), day(2, [.tooWarm])], for: child)
        let (without, _) = learner.replay([day(1, [.tooCold]), day(2, [])], for: child)
        #expect(with.offsetMean > without.offsetMean)
    }

    @Test func replayKeepsBaseOffsetAndIgnoresStaleLearnedState() {
        var c = child
        c.baseOffset = 1
        c.learned = ComfortBelief(mean: 5, sd: 0.1)
        let (r, steps) = learner.replay([], for: c)
        #expect(abs(r.offsetMean - 1) < 1e-6)
        #expect(steps.isEmpty)
    }
}
