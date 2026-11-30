import Foundation

/// A structured "why". The engine produces these, and `ReasonFormatter` turns them into Swedish or English.
public enum Reason: Sendable, Codable, Equatable {
    case wetFromAbove(window: OutdoorWindow, probability: Double, millimetres: Double, type: PrecipitationType)
    case wetSnow(temperature: Double, wetBulb: Double)
    case wetGround(window: OutdoorWindow, state: GroundState, maxTemperature: Double, recentRainMM: Double, recentSnowMM: Double)
    case thaw(from: Double, to: Double)
    case frozenGround(maxTemperature: Double)
    case snowOnGround
    case icy
    case coldAndDry(maxTemperature: Double)
    case windChill(air: Double, feelsLike: Double)
    case tooWarmForOverall(temperature: Double)
    case uncertain(confidence: Double, alternative: Outerwear)
    case changeAtLunch(from: Outerwear, to: Outerwear)
    case notOwned(wanted: Garment, using: Garment?)
    case childOffset(offset: Double)
    case woolUnderRainGear
    case cold(feelsLike: Double)
    case packOther(Outerwear)
    case dryLayer(probability: Double)
    case spareMittens
    case noRecentObservations
    case mild(maxTemperature: Double)
    case warmRain(temperature: Double)
    case sun(temperature: Double)
    case rawCold(temperature: Double, humidity: Double, feelsColderBy: Double)
    /// Only drizzle: a winter overall keeps most of it out (fraction that gets through, from above).
    case drizzleInOverall(mmPerHour: Double, leak: Double)
}
