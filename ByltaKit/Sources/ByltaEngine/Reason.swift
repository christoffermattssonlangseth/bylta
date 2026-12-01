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
    /// Norwegian cold-exposure guidance, at the coldest effective temperature (wind chill) of the day.
    case coldLimit(effective: Double, advice: ColdAdvice)
}

/// What Norwegian health guidance says about time outdoors at an effective (wind-chill) temperature.
public enum ColdAdvice: String, Sendable, Codable, Equatable {
    /// −10 to −15 °C effective: keep an eye on them (Helsenorge).
    case watch
    /// Under 3 at −10 °C effective or colder: stay indoors (Bergen kommune, Miljørettet helsevern).
    case indoorsUnder3
    /// −15 °C effective or colder: outdoors only for shorter periods, even for older children (Bergen).
    case shortOutings
}
