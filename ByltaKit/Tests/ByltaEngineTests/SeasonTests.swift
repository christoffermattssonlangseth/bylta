import Testing
import Foundation
@testable import ByltaEngine

/// Bylta isn't only for winter: spring, summer and autumn days.
@Suite struct SeasonTests {

    @Test func crispDrySpringMorning() {
        // April, +9 to +12 °C, light wind, dry ground, partly cloudy.
        let day = DayInput(
            date: local(2027, 4, 20, 7),
            forecast: forecastDay(2027, 4, 20) { h in H(t: h < 12 ? 9 : 12, rh: 60, wind: 2, cloud: 4) },
            recent: observedNight(2027, 4, 20) { _ in (t: 5, mm: 0) })
        let r = recommend(day, shellChild)
        #expect(r.zone == .mild)
        #expect(r.outerwear == .softshell)
        #expect(!r.packOther)
        #expect(r.boots == .sneakers)
        #expect(r.mittens == .thin, "Reima: light beanie and gloves below +10 °C")
        #expect(r.hat == .thin)
        #expect(r.outerwearWhy.contains { if case .mild = $0 { true } else { false } })
    }

    @Test func sunnySummerDay() {
        let day = DayInput(
            date: local(2027, 7, 8, 7),
            forecast: forecastDay(2027, 7, 8) { h in H(t: h < 12 ? 21 : 25, rh: 55, wind: 2, cloud: 1) },
            recent: observedNight(2027, 7, 8) { _ in (t: 16, mm: 0) })
        let r = recommend(day)
        #expect(r.zone == .mild)
        #expect(r.outerwear == .noJacket)
        #expect(r.hat == .sun)
        #expect(r.boots == .sandals)
        #expect(r.base == .none && r.mid == .none)
        #expect(r.pack.contains(.sunscreen))
        #expect(r.pack.contains(.waterBottle))
        #expect(r.layersWhy.contains { if case .sun = $0 { true } else { false } })
    }

    @Test func overcastSummerDayNeedsNoSunHat() {
        let day = DayInput(
            date: local(2027, 7, 9, 7),
            forecast: forecastDay(2027, 7, 9) { _ in H(t: 19, rh: 70, wind: 3, cloud: 8) })
        let r = recommend(day)
        #expect(r.hat != .sun)
        #expect(!r.pack.contains(.sunscreen))
    }

    @Test func sunInDecemberIsNotUVSeason() {
        // A bright, freakishly warm December day: still no sunscreen.
        let day = DayInput(
            date: local(2026, 12, 18, 7),
            forecast: forecastDay(2026, 12, 18) { _ in H(t: 16, rh: 60, cloud: 0) })
        #expect(!recommend(day).pack.contains(.sunscreen))
    }

    @Test func warmSummerShowerKeepsItLightButPacksRainGear() {
        let day = DayInput(
            date: local(2027, 7, 12, 7),
            forecast: forecastDay(2027, 7, 12) { _ in H(t: 21, rh: 85, wind: 2, mm: 0.8, pop: 0.7, frozen: 0, type: .rain, cloud: 7) },
            recent: observedNight(2027, 7, 12) { _ in (t: 17, mm: 0) })
        let r = recommend(day)
        #expect(r.zone == .mild)
        #expect(!r.outerwear.isWaterproof)
        #expect(r.packOther)
        #expect(r.alternative == .rainGear)
        #expect(r.outerwearWhy.contains { if case .warmRain = $0 { true } else { false } })
        #expect(r.boots == .rubberBoots, "wet ground still means boots")
    }

    @Test func rainyAutumnDayIsRainGear() {
        // October, +8 °C and rain all day.
        let day = DayInput(
            date: local(2027, 10, 14, 7),
            forecast: forecastDay(2027, 10, 14) { _ in H(t: 8, rh: 95, wind: 3, mm: 1.2, pop: 0.9, frozen: 0, type: .rain, cloud: 8) },
            recent: observedNight(2027, 10, 14) { _ in (t: 7, mm: 0.5) })
        let r = recommend(day)
        #expect(r.zone == .wet)
        #expect(r.outerwear == .rainGear || r.outerwear == .linedRainGear)
        #expect(r.boots == .rubberBoots || r.boots == .linedRubberBoots)
        #expect(r.mittens == .linedWaterproof)
        #expect(r.pack.contains(.dryLayer))
    }

    @Test func coolDryAutumnMorningGetsThinGloves() {
        let day = DayInput(
            date: local(2027, 10, 5, 7),
            forecast: forecastDay(2027, 10, 5) { h in H(t: h < 12 ? 6 : 10, rh: 70, wind: 1, cloud: 5) },
            recent: observedNight(2027, 10, 5) { _ in (t: 4, mm: 0) })
        let r = recommend(day)
        #expect(r.zone == .mild)
        #expect(r.mittens == .thin)
        #expect(r.hat == .thin)
    }

    @Test func lateSpringAfternoonWarmsUp() {
        // May: +11 in the morning, +19 after lunch.
        let day = DayInput(
            date: local(2027, 5, 18, 7),
            forecast: forecastDay(2027, 5, 18) { h in H(t: h < 12 ? 11 : 19, rh: 55, wind: 2, cloud: 3) })
        let r = recommend(day)
        #expect(r.zone == .mild)
        #expect([Outerwear.softshell, .lightJacket].contains(r.outerwear))
    }

    @Test func comfortMarginWorksForEveryOuterwear() {
        let e = RecommendationEngine()
        for o in Outerwear.allCases {
            let (lo, hi) = e.band(o)
            #expect(e.comfortMargin(o, effective: (lo + min(hi, lo + 5)) / 2) == 0)
            #expect(e.comfortMargin(o, effective: lo - 2) == -2)
        }
    }
}
