import Foundation

public enum Physics {
    /// Wet-bulb temperature, Stull (2011), "Wet-Bulb Temperature from Relative Humidity and Air Temperature".
    /// Valid for RH 5–99 % and T −20…50 °C; inputs are clamped to that range.
    public static func wetBulbStull(temperature t: Double, relativeHumidity rhIn: Double) -> Double {
        let rh = min(max(rhIn, 5), 99)
        return t * atan(0.151977 * (rh + 8.313659).squareRoot())
            + atan(t + rh) - atan(rh - 1.676331)
            + 0.00391838 * pow(rh, 1.5) * atan(0.023101 * rh)
            - 4.686035
    }

    /// Wind chill (JAG/TI, the formula SMHI and Environment Canada use). Wind in m/s.
    /// Returns the air temperature outside the formula's validity (T > 10 °C or wind < 4.8 km/h).
    public static func windChill(temperature t: Double, windSpeed ms: Double) -> Double {
        let v = ms * 3.6
        guard t <= 10, v >= 4.8 else { return t }
        let v16 = pow(v, 0.16)
        return min(t, 13.12 + 0.6215 * t - 11.37 * v16 + 0.3965 * t * v16)
    }

    public static func logistic(_ x: Double) -> Double { 1 / (1 + exp(-x)) }

    public static func logit(_ p: Double) -> Double {
        let q = min(max(p, 1e-4), 1 - 1e-4)
        return log(q / (1 - q))
    }

    /// Standard normal CDF.
    public static func normalCDF(_ x: Double) -> Double { 0.5 * erfc(-x / 2.0.squareRoot()) }
}
