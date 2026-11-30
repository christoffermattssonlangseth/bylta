import Testing
@testable import ByltaEngine

@Suite struct ReasonFormatterTests {
    let sv = ReasonFormatter(language: .sv)
    let en = ReasonFormatter(language: .en)

    @Test func temperatures() {
        #expect(sv.temp(1) == "+1 °C")
        #expect(sv.temp(-0.5) == "−0,5 °C")
        #expect(en.temp(-0.5) == "−0.5 °C")
        #expect(sv.temp(0.01) == "0 °C")
    }

    @Test func slushAfterLunch() {
        let r = Reason.wetGround(window: .afternoon, state: .slushyWet, maxTemperature: 1, recentRainMM: 4, recentSnowMM: 0)
        #expect(sv.text(r) == "Räkna med slask och blöt mark efter lunch (+1 °C): 4,0 mm regn senaste dygnet.")
        #expect(en.text(r) == "Expect slush and wet ground after lunch (+1 °C): 4.0 mm of rain in the last 24 h.")
    }

    @Test func everyReasonHasTextInBothLanguages() {
        let all: [Reason] = [
            .wetFromAbove(window: .morning, probability: 0.8, millimetres: 2, type: .rain),
            .wetSnow(temperature: 0.5, wetBulb: 0.1), .thaw(from: -3, to: 2), .frozenGround(maxTemperature: -4),
            .snowOnGround, .icy, .coldAndDry(maxTemperature: -5), .windChill(air: -1, feelsLike: -7),
            .tooWarmForOverall(temperature: 4), .uncertain(confidence: 0.6, alternative: .winterOverall),
            .changeAtLunch(from: .winterOverall, to: .linedRainGear), .notOwned(wanted: .boots(.winterBoots), using: nil),
            .childOffset(offset: -1), .woolUnderRainGear, .cold(feelsLike: -6), .packOther(.linedRainGear),
            .dryLayer(probability: 0.4), .spareMittens, .noRecentObservations,
            .mild(maxTemperature: 12), .warmRain(temperature: 20), .sun(temperature: 24),
        ]
        for r in all {
            #expect(!sv.text(r).isEmpty)
            #expect(!en.text(r).isEmpty)
            #expect(sv.text(r) != en.text(r))
        }
    }
}
