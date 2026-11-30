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

    @Test func wetnessCalibrationCountsWetAndDryDays() {
        let wet = learner.apply([FeedbackReport(date: .now, source: .teacher, answer: .gotWet)], exposure: exposure, to: child).0
        #expect(wet.wetness.calibrate(0.3) > child.wetness.calibrate(0.3))
        #expect(wet.wetness.observations == 1)
        let dry = learner.apply([FeedbackReport(date: .now, source: .parent, answer: .justRight)], exposure: exposure, to: child).0
        #expect(dry.wetness.calibrate(0.3) < child.wetness.calibrate(0.3))
    }

    @Test func calibrationStartsAsTheIdentity() {
        for p in [0.05, 0.3, 0.5, 0.9] {
            #expect(abs(WetCalibration().calibrate(p) - p) < 1e-9)
        }
        let b = WetCalibration().band(0.3)
        #expect(b.lo < 0.3 && 0.3 < b.hi, "the prior is honest about its uncertainty")
    }

    @Test func calibrationLearnsThatTheModelIsTooCautious() {
        // The model keeps saying 60 %, but the child stays dry: the curve bends down at 60 %.
        var w = WetCalibration()
        for _ in 0..<20 { w.update(predicted: 0.6, gotWet: false, weight: 1) }
        #expect(w.calibrate(0.6) < 0.35)
        let band = w.band(0.6)
        #expect(band.hi - band.lo < WetCalibration().band(0.6).hi - WetCalibration().band(0.6).lo)
    }

    @Test func wetInRainGearSuggestsLeakyGear() {
        var rain = exposure
        rain.outerwear = .linedRainGear
        var c = child
        var step: LearningStep?
        for _ in 0..<2 { (c, step) = learner.apply([FeedbackReport(date: .now, source: .parent, answer: .gotWet)], exposure: rain, to: c) }
        #expect(step?.leakyRainGearSuspected == true)
        #expect(c.wetness.observations == 0, "rain-gear soakings don't count as ground wetness")
    }

    @Test func learnedWetnessRaisesGroundRiskForThatChild() {
        var c = child
        for _ in 0..<5 { c = learner.apply([FeedbackReport(date: .now, source: .teacher, answer: .gotWet)], exposure: exposure, to: c).0 }
        #expect(c.wetness.calibrate(0.3) > 0.5)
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


@Suite struct FamilyModelTests {
    let model = FamilyModel()

    func days(_ n: Int, _ answer: FeedbackAnswer, outerwear: Outerwear = .winterOverall, feels: Double = -2,
              source: FeedbackSource = .parent, startDay: Int = 1) -> [FeedbackDay] {
        (0..<n).map { i in
            let date = local(2026, 12, 1, 16).addingTimeInterval(Double(startDay - 1 + i) * 86400)
            return FeedbackDay(exposure: DayExposure(date: date, outerwear: outerwear, comfortMargin: 0,
                                                     coldestFeelsLike: feels, warmestTemperature: feels + 2, probabilityWet: 0.1),
                               reports: [FeedbackReport(date: date, source: source, answer: answer)])
        }
    }

    @Test func noFeedbackGivesThePrior() {
        let a = ChildProfile(name: "A", ageYears: 4)
        let fit = model.fit([.init(child: a, days: [])])
        #expect(abs(fit.profiles[a.id]!.offsetMean) < 1e-6)
        #expect(abs(fit.profiles[a.id]!.offsetSD - 1.5) < 0.05, "marginal prior √(1² + 1.12²)")
        #expect(fit.days == 0)
    }

    @Test func singleChildMatchesTheElementaryLearner() {
        // With one child and fixed outfit limits, the hierarchy collapses to the plain model.
        let a = ChildProfile(name: "A", ageYears: 4)
        let d = days(5, .tooCold)
        let fixed = FamilyModel(learnOutfitShifts: false).fit([.init(child: a, days: d)])
        let plain = Learner().replay(d, for: a).0
        #expect(abs(fixed.profiles[a.id]!.offsetMean - plain.offsetMean) < 0.05)
    }

    @Test func siblingsShareStrength() {
        // An older sibling has been "too cold" all autumn; the new little one starts colder than the prior.
        let big = ChildProfile(name: "Stor", ageYears: 5)
        let small = ChildProfile(name: "Liten", ageYears: 2)
        let fit = model.fit([.init(child: big, days: days(15, .tooCold)), .init(child: small, days: [])])
        #expect(fit.family.mean < -0.5, "the family effect moved")
        #expect(fit.profiles[small.id]!.offsetMean < -0.3, "the sibling with no data borrows from the family")
        #expect(fit.profiles[small.id]!.offsetMean > fit.profiles[big.id]!.offsetMean, "but less than the child who reported")
    }

    @Test func oppositeSiblingsKeepTheirOwnPosteriors() {
        let warm = ChildProfile(name: "Varm", ageYears: 5)
        let cold = ChildProfile(name: "Kall", ageYears: 3)
        let fit = model.fit([.init(child: warm, days: days(12, .tooWarm)), .init(child: cold, days: days(12, .tooCold))])
        #expect(fit.profiles[warm.id]!.offsetMean > 1)
        #expect(fit.profiles[cold.id]!.offsetMean < -1)
        #expect(abs(fit.family.mean) < 0.5, "they cancel out at family level")
    }

    @Test func outfitLimitsAreLearnedFromWhatWasWorn() {
        // Lined rain gear at −1 °C feels like (just below its 0 °C nominal limit), and both kids say "too cold"
        // only in that outfit, while overall days are fine: the lined gear is colder than assumed.
        let a = ChildProfile(name: "A", ageYears: 4), b = ChildProfile(name: "B", ageYears: 5)
        let lined = days(8, .tooCold, outerwear: .linedRainGear, feels: -1)
        let overall = days(8, .justRight, outerwear: .winterOverall, feels: -4, startDay: 20)
        let fit = model.fit([.init(child: a, days: lined + overall), .init(child: b, days: days(8, .tooCold, outerwear: .linedRainGear, feels: -1) + days(8, .justRight, startDay: 20))])
        #expect(fit.outfitShiftMeans[.linedRainGear]! < -0.3)
        #expect(abs(fit.outfitShiftMeans[.noJacket]!) < 1e-6, "no evidence, no change")
        #expect(fit.outfitShifts[.linedRainGear]!.sd < 1.0, "the posterior narrowed")
    }

    @Test func learnedOutfitShiftChangesTheDecision() {
        // +4 °C, dry: just above the lined rain gear's limit. If the family has learned it runs cold, it's no longer chosen.
        let day = DayInput(
            date: local(2026, 12, 15, 7),
            forecast: forecastDay(2026, 12, 15) { _ in H(t: 4, rh: 85, wind: 1) },
            recent: observedNight(2026, 12, 15) { _ in (t: 0, mm: 0) })
        let neutral = RecommendationEngine().recommend(for: day, child: child)!
        let learned = RecommendationEngine(outfitShifts: [.linedRainGear: -3]).recommend(for: day, child: child)!
        #expect(neutral.outerwear == .linedRainGear)
        #expect(learned.outerwear != .linedRainGear)
    }

    @Test func historyHasOneStepPerFeedbackDay() {
        let a = ChildProfile(name: "A", ageYears: 4), b = ChildProfile(name: "B", ageYears: 5)
        let fit = model.fit([.init(child: a, days: days(3, .tooCold)), .init(child: b, days: days(2, .tooWarm, startDay: 10))])
        #expect(fit.steps[a.id]?.count == 3)
        #expect(fit.steps[b.id]?.count == 2)
        #expect(fit.steps[a.id]!.allSatisfy { $0.offsetAfter <= $0.offsetBefore + 1e-9 })
    }

    @Test func scenarioSharesAreAProbabilityDistribution() {
        let day = DayInput(date: local(2026, 12, 15, 7), forecast: forecastDay(2026, 12, 15) { _ in H(t: 0.5, rh: 85, wind: 1) })
        let r = recommend(day)
        #expect(abs(r.scenarioShares.values.reduce(0, +) - 1) < 1e-9)
        // Strictly cheapest implies good enough, so confidence is never below the chosen outfit's share.
        #expect(r.confidence >= (r.scenarioShares[r.outerwear] ?? 0) - 1e-9)
    }
}


@Suite struct ExpertPriorTests {
    @Test func preschoolRuleBecomesAPriorOnTheGarmentShift() {
        var config = RuleConfig()
        #expect(config.outfitPrior(.linedRainGear).mean == 0, "the engine is neutral without sources")
        config.setLowerLimitRule(.linedRainGear, from: 5)        // teachers: "lined rain gear from +5 °C"
        #expect(abs(config.outfitPrior(.linedRainGear).mean - (-2)) < 1e-9)  // nominal +3, so it performs 2 °C colder
        #expect(abs(config.outfitPrior(.linedRainGear).sd - config.preschoolRuleSD / config.preschoolRuleWeight.squareRoot()) < 1e-9)
        #expect(config.outfitPrior(.winterOverall).mean == 0)
        let fit = FamilyModel(config: config).current([.init(child: child, days: [])])
        #expect(abs(fit.outfitShiftMeans[.linedRainGear]! - (-2)) < 0.05, "with no feedback the posterior is the rule")
        config.setLowerLimitRule(.linedRainGear, from: nil)
        #expect(config.outfitPrior(.linedRainGear).mean == 0)
    }

    @Test func sourcesCombineByPrecision() {
        var config = RuleConfig()
        config.priorSources = [RuleConfig.swedishClothingGuides]           // +4 ± 1.5
        config.setLowerLimitRule(.linedRainGear, from: 3)                  // +3 ± 0.75, weight 0.7
        let c = config.combinedLowerLimit(.linedRainGear)!
        #expect(c.mean > 3 && c.mean < 3.5, "between the sources, closer to the more precise teachers")
        #expect(c.sd < 0.75 / 0.7.squareRoot() && c.sd < 1.5, "more certain than either source alone")
        // A source that agrees with the others narrows the prior without moving it much.
        config.priorSources.append(PriorSource(kind: .parent, outerwear: .linedRainGear, lowerLimit: c.mean, sd: 1))
        let c2 = config.combinedLowerLimit(.linedRainGear)!
        #expect(abs(c2.mean - c.mean) < 1e-9 && c2.sd < c.sd)
        // Dependence: down-weighting a source widens the result.
        var dependent = config
        dependent.priorSources = dependent.priorSources.map { var s = $0; s.weight *= 0.5; return s }
        #expect(dependent.combinedLowerLimit(.linedRainGear)!.sd > c2.sd)
    }

    @Test func ruleMovesTheDecisionAndFeedbackCanStillOverrideIt() {
        let day = DayInput(date: local(2026, 12, 15, 7),
                           forecast: forecastDay(2026, 12, 15) { _ in H(t: 4, rh: 85, wind: 1) },
                           recent: observedNight(2026, 12, 15) { _ in (t: 2, mm: 0) })
        var config = RuleConfig()
        #expect(RecommendationEngine(config: config).recommend(for: day, child: child)!.outerwear == .linedRainGear)
        config.setLowerLimitRule(.linedRainGear, from: 6)
        let prior = FamilyModel(config: config).current([.init(child: child, days: [])]).outfitShiftMeans
        let strict = RecommendationEngine(config: config, outfitShifts: prior).recommend(for: day, child: child)!
        #expect(strict.outerwear != .linedRainGear, "at +4 °C the preschool's +6 °C rule rules out lined rain gear")

        // Many "just right" reports in lined rain gear at +3 °C pull the shift back towards zero, once the
        // child's own offset is pinned by overall days (otherwise "runs warm" explains them just as well).
        let overallDays = (0..<25).map { i -> FeedbackDay in
            let date = local(2026, 11, 1, 16).addingTimeInterval(Double(i) * 86400)
            return FeedbackDay(exposure: DayExposure(date: date, outerwear: .winterOverall, comfortMargin: 0, coldestFeelsLike: -4,
                                                     warmestTemperature: -2, probabilityWet: 0.1),
                               reports: [FeedbackReport(date: date, source: .teacher, answer: .justRight)])
        }
        let linedDays = (0..<25).map { i -> FeedbackDay in
            let date = local(2026, 12, 1, 16).addingTimeInterval(Double(i) * 86400)
            return FeedbackDay(exposure: DayExposure(date: date, outerwear: .linedRainGear, comfortMargin: 0, coldestFeelsLike: 3,
                                                     warmestTemperature: 5, probabilityWet: 0.1),
                               reports: [FeedbackReport(date: date, source: .teacher, answer: .justRight)])
        }
        let learned = FamilyModel(config: config).current([.init(child: child, days: overallDays + linedDays)]).outfitShiftMeans[.linedRainGear]!
        #expect(learned > prior[.linedRainGear]! + 0.5)
    }
}
