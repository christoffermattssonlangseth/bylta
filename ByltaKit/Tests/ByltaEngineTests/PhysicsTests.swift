import Testing
@testable import ByltaEngine

@Suite struct PhysicsTests {
    @Test func stullMatchesPaperExample() {
        // Stull (2011): T = 20 °C, RH = 50 % → Tw ≈ 13.7 °C.
        #expect(abs(Physics.wetBulbStull(temperature: 20, relativeHumidity: 50) - 13.7) < 0.1)
    }

    @Test func wetBulbBelowAirTemperatureWhenDry() {
        let tw = Physics.wetBulbStull(temperature: 1, relativeHumidity: 60)
        #expect(tw < 0, "1 °C air at 60 % RH has a sub-zero wet bulb: snow is likely")
    }

    @Test func windChillReferenceValue() {
        // −10 °C, 20 km/h → −17.9 °C (Environment Canada table).
        #expect(abs(Physics.windChill(temperature: -10, windSpeed: 20 / 3.6) - (-17.9)) < 0.1)
    }

    @Test func windChillOutsideValidityIsAirTemperature() {
        #expect(Physics.windChill(temperature: 12, windSpeed: 10) == 12)
        #expect(Physics.windChill(temperature: -5, windSpeed: 1) == -5)
    }

    @Test func normalCDF() {
        #expect(abs(Physics.normalCDF(0) - 0.5) < 1e-9)
        #expect(abs(Physics.normalCDF(1.96) - 0.975) < 1e-3)
    }
}
