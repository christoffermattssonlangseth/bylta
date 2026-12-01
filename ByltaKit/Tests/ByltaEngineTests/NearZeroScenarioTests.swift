import Testing
import Foundation
@testable import ByltaEngine

/// The four scenarios from the spec, plus the edge cases from the design review.
@Suite struct NearZeroScenarioTests {

    // MARK: Spec scenarios

    @Test func wetSnowAtHalfADegree() {
        let day = DayInput(
            date: local(2026, 12, 2, 7),
            forecast: forecastDay(2026, 12, 2) { _ in H(t: 0.5, rh: 96, mm: 0.8, pop: 0.9, frozen: 0.7, type: .wetSnow) },
            recent: observedNight(2026, 12, 2) { _ in (t: -1, mm: 0) })
        let r = recommend(day)
        #expect(r.zone == .wet)
        #expect(r.outerwear == .linedRainGear)
        #expect(r.base == .wool)
        #expect(r.mid >= .fleece)
        #expect(r.probabilityWetFromAbove > 0.7)
        #expect(r.outerwearWhy.contains { if case .wetSnow = $0 { true } else { false } })
        #expect(r.pack.contains(.dryLayer))
    }

    @Test func frozenMorningThawingAfternoon() {
        // Snow fell yesterday at −2; today −3 in the morning, +2 after lunch, dry.
        let day = DayInput(
            date: local(2026, 12, 3, 7),
            forecast: forecastDay(2026, 12, 3) { h in H(t: h < 12 ? -3 : 2, rh: 85) },
            recent: observedNight(2026, 12, 3) { h in (t: -2, mm: (10...15).contains(h) ? 0.6 : 0) })
        let signals = RecommendationEngine().signals(for: day)
        #expect(signals.windows[0].ground == .snowCovered)
        #expect(signals.windows[1].ground == .slushyWet)
        #expect(signals.crossesZero)
        #expect(signals.trend == 5)

        let r = recommend(day)
        // Snow in the morning, slush after lunch: rain trousers over the overall all day (Norwegian preschools),
        // warm enough for the frozen morning and dry at the seat in the slush, with no change at lunch.
        #expect(r.outerwear == .overallRainPants)
        #expect(r.changeAtLunchTo == nil)
        #expect(r.outerwearWhy.contains { if case .thaw = $0 { true } else { false } })
        #expect(r.outerwearWhy.contains { if case .wetGround(_, .slushyWet, _, _, _) = $0 { true } else { false } })
    }

    @Test func dryMinusOneWithStrongWind() {
        let day = DayInput(
            date: local(2026, 12, 4, 7),
            forecast: forecastDay(2026, 12, 4) { _ in H(t: -1, rh: 70, wind: 9) },
            recent: observedNight(2026, 12, 4) { _ in (t: -2, mm: 0) })
        let r = recommend(day)
        #expect(r.zone == .inBetween, "−1 °C is above the −2 °C rule, so it is weighed")
        #expect(r.outerwear == .winterOverall, "wind chill pushes it well below zero")
        #expect(r.confidence > 0.8)
        #expect(r.alternative == .linedRainGear)
        // The backup is packed only if it has a real chance of being clearly the better choice.
        #expect(r.packOther == (r.backupNeed >= RuleConfig.default.packOtherBorderlineShare))
        #expect(r.confidence + r.backupNeed <= 1 + 1e-9)
        #expect(r.hat == .thick)
        #expect(r.mid >= .fleece, "strong wind bumps the mid layer")
        #expect(r.mittens == .woolPlusWaterproof)
        #expect(r.outerwearWhy.contains { if case .windChill = $0 { true } else { false } })
    }

    @Test func rainAtPlusThreeAfterColdNight() {
        let day = DayInput(
            date: local(2026, 12, 5, 7),
            forecast: forecastDay(2026, 12, 5) { _ in H(t: 3, rh: 95, wind: 3, mm: 1.5, pop: 0.9, frozen: 0, type: .rain) },
            recent: observedNight(2026, 12, 5) { _ in (t: -4, mm: 0) })
        let r = recommend(day)
        #expect(r.zone == .wet)
        #expect(r.outerwear == .linedRainGear)
        #expect(r.base == .wool && r.mid == .thickWool, "raw and windy: feels below +1 °C under the rain gear")
        #expect(r.boots == .linedRubberBoots)
        #expect(r.mittens == .linedWaterproof)
        #expect(r.probabilityWet > 0.9)
        #expect(r.changeAtLunchTo == nil)
        let s = RecommendationEngine().signals(for: day)
        #expect(s.windows[1].ground == .muddy, "frost coming out of the ground plus rain")
    }

    // MARK: Edge cases

    @Test func coldDrySnowIsClearlyWinter() {
        let day = DayInput(
            date: local(2026, 12, 6, 7),
            forecast: forecastDay(2026, 12, 6) { _ in H(t: -8, rh: 85, mm: 0.3, pop: 0.6, frozen: 1, type: .snow) },
            recent: observedNight(2026, 12, 6) { _ in (t: -9, mm: 0.2) })
        let r = recommend(day)
        #expect(r.zone == .winter)
        #expect(r.outerwear == .winterOverall)
        #expect(r.confidence > 0.95)
        #expect(!r.packOther)
        #expect(r.boots == .winterBoots)
        #expect(r.mittens == .woolPlusWaterproof)
    }

    @Test func traceDrizzleVersusSoakingBurst() {
        let analyzer = SignalAnalyzer()
        let drizzle = HourlyForecast(time: .now, temperature: 4, precipitationMean: 0.03, probabilityOfPrecipitation: 0.3, frozenFraction: 0, precipitationType: .drizzle)
        let burst = HourlyForecast(time: .now, temperature: 4, precipitationMean: 3, probabilityOfPrecipitation: 0.95, frozenFraction: 0, precipitationType: .rain)
        #expect(analyzer.probabilityWetting(drizzle) < 0.1)
        #expect(analyzer.probabilityWetting(burst) > 0.9)
    }

    @Test func persistentRainHoursAreCorrelated() {
        let a = SignalAnalyzer()
        let independent = 1 - 1.0 / 64
        let correlated = a.combineCorrelated(Array(repeating: 0.5, count: 6), independence: 0.3)
        #expect(correlated < independent)
        #expect(correlated > 0.5, "still more than a single hour")
        #expect(a.combineCorrelated([0.4], independence: 0.3) == 0.4)
    }

    @Test func phaseFollowsWetBulbWhenSMHIIsSilent() {
        let a = SignalAnalyzer()
        func h(_ t: Double, _ rh: Double) -> HourlyForecast {
            HourlyForecast(time: .now, temperature: t, relativeHumidity: rh, precipitationMean: 1, probabilityOfPrecipitation: 1, precipitationType: .unknown)
        }
        #expect(a.probabilityLiquid(h(2, 60)) < 0.5, "dry air: evaporative cooling gives snow at +2")
        #expect(a.probabilityLiquid(h(2, 98)) > 0.8)
        #expect(a.probabilityLiquid(h(-1, 95)) < 0.1)
    }

    @Test func freezingRainBelowZeroMeansRainGear() {
        let day = DayInput(
            date: local(2026, 12, 7, 7),
            forecast: forecastDay(2026, 12, 7) { _ in H(t: -2, rh: 95, mm: 0.7, pop: 0.85, frozen: 0, type: .freezingRain) },
            recent: observedNight(2026, 12, 7) { _ in (t: -3, mm: 0) })
        let r = recommend(day)
        #expect(r.zone == .wet)
        #expect(r.outerwear == .linedRainGear)
        #expect(r.mid == .thickWool, "lined rain gear at −2 needs a thick mid layer")
    }

    @Test func oldSnowWithoutRecentPrecipitationNeedsTheManualFlag() {
        let forecast = forecastDay(2026, 12, 8) { _ in H(t: 1.5, rh: 90) }
        let recent = observedNight(2026, 12, 8) { _ in (t: -1, mm: 0) }
        let unknown = RecommendationEngine().signals(for: DayInput(date: local(2026, 12, 8, 7), forecast: forecast, recent: recent))
        #expect(unknown.windows[0].ground != .slushyWet, "no evidence of snow from 24 h of data")
        let known = RecommendationEngine().signals(for: DayInput(date: local(2026, 12, 8, 7), forecast: forecast, recent: recent,
                                                                 ground: GroundObservation(snowOnGround: true)))
        #expect(known.windows[0].ground == .slushyWet)
        let r = recommend(DayInput(date: local(2026, 12, 8, 7), forecast: forecast, recent: recent, ground: GroundObservation(snowOnGround: true)))
        #expect(r.outerwear == .overallRainPants, "slush underfoot at about 0 °C as felt: rain trousers over the overall")
    }

    @Test func overnightRefreezeAfterRainIsIcyNotWet() {
        let day = DayInput(
            date: local(2026, 12, 9, 7),
            forecast: forecastDay(2026, 12, 9) { _ in H(t: -3, rh: 80) },
            recent: observedNight(2026, 12, 9) { h in h < 12 ? (t: 2, mm: 0.5) : (t: -4, mm: 0) })
        let s = RecommendationEngine().signals(for: day)
        #expect(s.windows.allSatisfy { $0.ground == .frozenOrDry })
        #expect(s.windows[0].icy)
        let r = recommend(day)
        #expect(r.zone == .winter)
        #expect(r.outerwear == .winterOverall)
        #expect(r.outerwearWhy.contains(.icy))
    }

    @Test func missingFieldsDoNotCrash() {
        let day = DayInput(
            date: local(2026, 12, 10, 7),
            forecast: forecastDay(2026, 12, 10) { _ in H(t: 0, rh: nil, mm: 0.5, pop: nil, frozen: nil, type: .unknown) })
        let r = recommend(day)
        #expect(r.outerwearWhy.contains(.noRecentObservations))
        #expect((0...1).contains(r.confidence))
    }

    @Test func noForecastForTheDayGivesNil() {
        let day = DayInput(date: local(2026, 12, 20, 7), forecast: forecastDay(2026, 12, 10) { _ in H(t: 0) })
        #expect(RecommendationEngine().recommend(for: day, child: child) == nil)
    }

    @Test func windowsUseLocalTimeAcrossDST() {
        // 2026-03-29: Sweden moves to summer time (UTC+2). 09:00 local = 07:00 UTC.
        let fc = forecastDay(2026, 3, 29) { h in H(t: Double(h)) } // temperature = local hour
        let s = SignalAnalyzer().analyze(DayInput(date: local(2026, 3, 29, 12), forecast: fc))
        #expect(s.windows[0].minTemperature == 9)
        #expect(s.windows[0].maxTemperature == 11)
        #expect(s.windows[1].minTemperature == 14)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        #expect(utc.component(.hour, from: s.windows[0].start) == 7)
    }

    @Test func customWindowsAreRespected() {
        let fc = forecastDay(2026, 12, 11) { h in H(t: Double(h)) }
        let s = SignalAnalyzer().analyze(DayInput(date: local(2026, 12, 11, 7), forecast: fc,
                                                  windows: [OutdoorWindow(startMinute: 10 * 60 + 30, endMinute: 12 * 60)]))
        #expect(s.windows.count == 1)
        #expect(s.windows[0].minTemperature == 11)
        #expect(s.windows[0].maxTemperature == 12)
    }

    @Test func coarseForecastStepsStillCoverTheWindows() {
        // Late in the forecast SMHI only has 12-hour steps.
        let t0 = local(2026, 12, 12, 0)
        let fc = [HourlyForecast(time: local(2026, 12, 12, 12), intervalStart: t0, temperature: -4),
                  HourlyForecast(time: local(2026, 12, 13, 0), intervalStart: local(2026, 12, 12, 12), temperature: -6)]
        let s = SignalAnalyzer().analyze(DayInput(date: t0, forecast: fc))
        #expect(s.windows.count == 2)
    }

    // MARK: The child matters

    @Test func runsWarmVersusRunsCold() {
        // +1 °C: a child who runs warm (+3) is at +4 → rain gear; one who runs cold (−3) is at −2 → overall.
        let fc = forecastDay(2026, 12, 13) { _ in H(t: 1, rh: 85, wind: 0.5) }
        let day = DayInput(date: local(2026, 12, 13, 7), forecast: fc, recent: observedNight(2026, 12, 13) { _ in (t: -2, mm: 0) })
        let warm = recommend(day, ChildProfile(name: "Varm", ageYears: 5, baseOffset: 3, ownedItems: child.ownedItems))
        let cold = recommend(day, ChildProfile(name: "Kall", ageYears: 3, baseOffset: -3, ownedItems: child.ownedItems))
        #expect(warm.outerwear == .linedRainGear)
        #expect(cold.outerwear == .winterOverall)
        #expect(cold.hat != .none)
    }

    @Test func notOwnedClothesAreSubstituted() {
        let day = DayInput(
            date: local(2026, 12, 14, 7),
            forecast: forecastDay(2026, 12, 14) { _ in H(t: 3, rh: 95, mm: 1.5, pop: 0.9, frozen: 0, type: .rain) })
        var c = child
        c.ownedItems = [.outerwear(.rainGear), .outerwear(.winterOverall), .boots(.rubberBoots), .mittens(.linedWaterproof), .hat(.thin), .mid(.fleece)]
        let r = recommend(day, c)
        #expect(r.outerwear == .rainGear)
        #expect(r.boots == .rubberBoots)
        #expect(r.outerwearWhy.contains(.notOwned(wanted: .outerwear(.linedRainGear), using: .outerwear(.rainGear))))
    }

    @Test func backupIsOnlyPackedWhenItIsAContender() {
        for t in stride(from: -3.0, through: 4.0, by: 0.5) {
            let day = DayInput(date: local(2026, 12, 18, 7),
                               forecast: forecastDay(2026, 12, 18) { _ in H(t: t, rh: 85, wind: 1) },
                               recent: observedNight(2026, 12, 18) { _ in (t: t, mm: 0) })
            let r = recommend(day)
            if r.packOther, let alt = r.alternative, r.changeAtLunchTo == nil {
                #expect(r.backupNeed >= 0.05, "packed a backup \(alt) with almost no chance of being needed at \(t) °C")
            }
        }
    }

    @Test func borderlineDayIsHonestAboutUncertainty() {
        // +0.5 °C, dry, calm, nothing on the ground: either set works.
        let day = DayInput(
            date: local(2026, 12, 15, 7),
            forecast: forecastDay(2026, 12, 15) { _ in H(t: 2.5, rh: 85, wind: 1) },
            recent: observedNight(2026, 12, 15) { _ in (t: 0, mm: 0) })
        let r = recommend(day)
        #expect(r.zone == .inBetween)
        #expect(r.confidence < 0.9)
        #expect(r.backupNeed >= RuleConfig.default.packOtherBorderlineShare)
        #expect(r.packOther)
        #expect(r.outerwearWhy.contains { if case .uncertain = $0 { true } else { false } })
    }
}
