import Testing
import Foundation
@testable import ByltaEngine

/// "What did most of the other kids wear?" moves the garment limits, not the child.
@Suite struct PeerTests {
    func peerDays(_ n: Int, wore: Outerwear, feels: Double, worn: Outerwear = .linedRainGear) -> [FeedbackDay] {
        (0..<n).map { i in
            let date = local(2026, 12, 1, 16).addingTimeInterval(Double(i) * 86400)
            return FeedbackDay(exposure: DayExposure(date: date, outerwear: worn, comfortMargin: 0, coldestFeelsLike: feels,
                                                     warmestTemperature: feels + 2, probabilityWet: 0.1),
                               reports: [], peersWore: wore)
        }
    }

    @Test func othersInOverallsAtPlusFourMovesTheOverallLimit() {
        let a = ChildProfile(name: "A", ageYears: 4)
        let fit = FamilyModel().fit([.init(child: a, days: peerDays(10, wore: .winterOverall, feels: 4.5))])
        #expect(fit.outfitShiftMeans[.winterOverall]! < -0.5, "the preschool keeps overalls on warmer than nominal")
        #expect(abs(fit.profiles[a.id]!.learned.mean) < 1e-6, "says nothing about this child")
        #expect(fit.steps[a.id, default: []].isEmpty)
    }

    @Test func peerEvidenceIsDiscounted() {
        let a = ChildProfile(name: "A", ageYears: 4)
        let days = peerDays(3, wore: .winterOverall, feels: 5)
        var strong = RuleConfig.default
        strong.peerNoise = 1.2; strong.peerWeight = 1   // as if a teacher had said it
        let peers = FamilyModel().fit([.init(child: a, days: days)])
        let asTeacher = FamilyModel(config: strong).fit([.init(child: a, days: days)])
        #expect(abs(peers.outfitShiftMeans[.winterOverall]!) < abs(asTeacher.outfitShiftMeans[.winterOverall]!))
        #expect(peers.outfitShifts[.winterOverall]!.sd > asTeacher.outfitShifts[.winterOverall]!.sd)
    }

    @Test func siblingsDoNotCountTheSameDayTwice() {
        let a = ChildProfile(name: "A", ageYears: 4), b = ChildProfile(name: "B", ageYears: 5)
        let days = peerDays(4, wore: .winterOverall, feels: 4.5)
        let one = FamilyModel().fit([.init(child: a, days: days), .init(child: b, days: [])])
        let two = FamilyModel().fit([.init(child: a, days: days), .init(child: b, days: days)])
        #expect(abs(one.outfitShiftMeans[.winterOverall]! - two.outfitShiftMeans[.winterOverall]!) < 1e-9)
    }
}
