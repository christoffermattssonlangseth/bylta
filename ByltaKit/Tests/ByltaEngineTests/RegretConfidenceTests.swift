import Testing
import Foundation
@testable import ByltaEngine

/// `confidence` = P(the choice is good enough); `backupNeed` = P(the backup is clearly better).
@Suite struct RegretConfidenceTests {

    func dryDay(_ t: Double, day d: Int = 16) -> DayInput {
        DayInput(date: local(2026, 12, d, 7),
                 forecast: forecastDay(2026, 12, d) { _ in H(t: t, rh: 85, wind: 1) },
                 recent: observedNight(2026, 12, d) { _ in (t: 0, mm: 0) })
    }

    @Test func borderlineDryDayConfidenceAndBackupAreConsistent() {
        let r = recommend(dryDay(1))
        #expect(r.zone == .inBetween)
        #expect(r.alternative != nil)
        #expect(r.confidence >= (r.scenarioShares[r.outerwear] ?? 0) - 1e-9)
        #expect(r.confidence + r.backupNeed <= 1 + 1e-9)
        #expect(r.confidence > r.backupNeed, "the chosen outfit should not look less sensible than its backup")
    }

    @Test func clearColdDryDayIsCertain() {
        let r = recommend(dryDay(-8, day: 17))
        #expect(r.outerwear == .winterOverall)
        #expect(r.confidence > 0.95)
        #expect(r.backupNeed < 0.05)
        #expect(!r.packOther)
    }

    @Test func confidencePlusBackupNeedNeverExceedsOne() {
        for t in stride(from: -10.0, through: 20.0, by: 0.5) {
            for wet in [false, true] {
                let day = DayInput(date: local(2026, 12, 18, 7),
                                   forecast: forecastDay(2026, 12, 18) { _ in
                                       wet ? H(t: t, rh: 95, mm: 0.6, pop: 0.5, frozen: 0, type: .rain) : H(t: t, rh: 85, wind: 1) })
                let r = recommend(day)
                #expect(r.confidence + r.backupNeed <= 1 + 1e-9, "at \(t) °C wet=\(wet)")
                #expect((0...1).contains(r.confidence))
                if r.alternative == nil { #expect(r.backupNeed == 0) }
            }
        }
    }

    @Test func packOtherFollowsBackupNeed() {
        // Default config: packed on the borderline day because the backup is clearly better in a real share of scenarios.
        let r = recommend(dryDay(1))
        #expect(r.changeAtLunchTo == nil)
        #expect(r.packOther == (r.backupNeed >= RuleConfig.default.packOtherBorderlineShare))
        #expect(r.packOther)

        // Raise the bar just above today's backup need: no longer packed, although the backup's
        // scenario share (strict winner) is unchanged.
        var strict = RuleConfig.default
        strict.packOtherBorderlineShare = r.backupNeed + 0.01
        strict.packOtherScenarioShare = r.backupNeed + 0.01
        let s = recommend(dryDay(1), config: strict)
        #expect(s.scenarioShares == r.scenarioShares)
        #expect(s.backupNeed == r.backupNeed)
        #expect(!s.packOther)

        // Tolerate any regret: the choice is always good enough and the backup never needed.
        var lenient = RuleConfig.default
        lenient.acceptableRegret = 1e6
        let l = recommend(dryDay(1), config: lenient)
        #expect(abs(l.confidence - 1) < 1e-9)
        #expect(l.backupNeed == 0)
        #expect(!l.packOther)
    }

    @Test func packOtherMatchesBackupNeedOnBorderlineSweep() {
        for t in stride(from: -3.0, through: 4.0, by: 0.5) {
            let r = recommend(dryDay(t, day: 19))
            guard r.zone == .inBetween, r.changeAtLunchTo == nil, r.alternative != nil else { continue }
            #expect(r.packOther == (r.backupNeed >= RuleConfig.default.packOtherBorderlineShare), "at \(t) °C")
        }
    }
}
