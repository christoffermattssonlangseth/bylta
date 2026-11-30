import Foundation

/// Precipitation type at the surface.
///
/// The raw values are the category codes SMHI's snow1g API uses in
/// `predominant_precipitation_type_at_surface`. They follow ECMWF's `ptype`
/// table. SMHI's documentation page could not be fetched while building this,
/// so the mapping was checked against live data instead: code 6 came with a 47%
/// frozen part (wet snow), 5 with 88% (snow), and 1 and 11 with 0% (rain, drizzle).
public enum PrecipitationType: Int, Sendable, Codable, Equatable, CaseIterable {
    case none = 0
    case rain = 1
    case freezingRain = 3
    case snow = 5
    case wetSnow = 6
    case rainSnowMix = 7
    case icePellets = 8
    case graupel = 9
    case hail = 10
    case drizzle = 11
    case freezingDrizzle = 12
    case unknown = -1

    public init(smhiCode: Int?) {
        guard let smhiCode else { self = .unknown; return }
        self = PrecipitationType(rawValue: smhiCode) ?? .unknown
    }

    /// A rough hint about the liquid fraction implied by the type alone, or nil if the type tells us nothing.
    var liquidHint: Double? {
        switch self {
        case .rain, .drizzle, .freezingRain, .freezingDrizzle: return 0.95
        case .rainSnowMix: return 0.5
        case .wetSnow: return 0.3
        case .snow, .icePellets, .graupel, .hail: return 0.05
        case .none, .unknown: return nil
        }
    }
}

/// One forecast step. SMHI's `time` is the end of the interval for precipitation
/// and an instant for temperature/wind.
public struct HourlyForecast: Sendable, Codable, Equatable {
    public var time: Date
    public var intervalStart: Date
    public var temperature: Double
    /// Percent, 0…100. Nil if SMHI reported the missing value.
    public var relativeHumidity: Double?
    /// m/s at 10 m height.
    public var windSpeed: Double
    public var windGust: Double?
    /// mm per hour (ensemble mean, includes dry members).
    public var precipitationMean: Double
    public var precipitationMax: Double?
    /// 0…1, probability of at least 0.1 mm. Nil if missing.
    public var probabilityOfPrecipitation: Double?
    /// 0…1. Nil when there is no precipitation (SMHI sends -9).
    public var frozenFraction: Double?
    public var precipitationType: PrecipitationType
    /// Total cloud cover in oktas (0–8). Nil if unknown.
    public var cloudCover: Double?
    /// Standard deviation of the temperature forecast (°C), from source disagreement and percentiles.
    public var temperatureSpread: Double?
    /// How many forecast sources this hour was blended from (nil = one).
    public var sources: Int?

    public init(time: Date, intervalStart: Date? = nil, temperature: Double, relativeHumidity: Double? = 90,
                windSpeed: Double = 2, windGust: Double? = nil, precipitationMean: Double = 0,
                precipitationMax: Double? = nil, probabilityOfPrecipitation: Double? = nil,
                frozenFraction: Double? = nil, precipitationType: PrecipitationType = .none, cloudCover: Double? = nil) {
        self.time = time
        self.intervalStart = intervalStart ?? time.addingTimeInterval(-3600)
        self.temperature = temperature
        self.relativeHumidity = relativeHumidity
        self.windSpeed = windSpeed
        self.windGust = windGust
        self.precipitationMean = precipitationMean
        self.precipitationMax = precipitationMax
        self.probabilityOfPrecipitation = probabilityOfPrecipitation
        self.frozenFraction = frozenFraction
        self.precipitationType = precipitationType
        self.cloudCover = cloudCover
    }
}

/// One hour of observed (or analysed) weather.
public struct ObservedHour: Sendable, Codable, Equatable {
    public var time: Date
    public var temperature: Double?
    /// mm during the hour ending at `time`.
    public var precipitation: Double?

    public init(time: Date, temperature: Double?, precipitation: Double?) {
        self.time = time
        self.temperature = temperature
        self.precipitation = precipitation
    }
}

/// The last ~24 h of observations, used to judge the ground.
public struct RecentWeather: Sendable, Codable, Equatable {
    public var hours: [ObservedHour]
    public var stationName: String?
    /// Where each variable came from and how much each source counted (set by `ObservationFusion`).
    public var provenance: Provenance?

    /// A station and its distance from where the kids are.
    public struct StationRef: Sendable, Codable, Equatable {
        public var name: String
        public var distanceKm: Double
        public init(name: String, distanceKm: Double) {
            self.name = name
            self.distanceKm = distanceKm
        }
    }

    public struct Provenance: Sendable, Codable, Equatable {
        public var temperatureStation: StationRef?
        public var precipitationStation: StationRef?
        /// Share (0…1) the station had in the fused value; the rest is the model at your point.
        public var temperatureStationWeight: Double
        public var precipitationStationWeight: Double
        public var hasPointModel: Bool
    }

    public init(hours: [ObservedHour], stationName: String? = nil) {
        self.hours = hours.sorted { $0.time < $1.time }
        self.stationName = stationName
    }

    public static let unknown = RecentWeather(hours: [])

    /// Precipitation that fell as rain (the hour's temperature above `rainAbove`), in mm.
    public func liquidPrecipitation(rainAbove: Double = 0.5) -> Double {
        hours.reduce(0) { sum, h in
            guard let p = h.precipitation, p > 0 else { return sum }
            return (h.temperature ?? 1) > rainAbove ? sum + p : sum
        }
    }

    /// Precipitation that fell as snow, in mm of water.
    public func frozenPrecipitation(rainAbove: Double = 0.5) -> Double {
        hours.reduce(0) { sum, h in
            guard let p = h.precipitation, p > 0, let t = h.temperature else { return sum }
            return t <= rainAbove ? sum + p : sum
        }
    }

    public var minTemperature: Double? { hours.compactMap(\.temperature).min() }
    public var maxTemperature: Double? { hours.compactMap(\.temperature).max() }
    public var latestTemperature: Double? { hours.last(where: { $0.temperature != nil })?.temperature }
    public var hasData: Bool { !hours.isEmpty }
}

/// Facts about the yard the forecast can't know, such as snow that has been lying for a week.
public struct GroundObservation: Sendable, Codable, Equatable {
    public var snowOnGround: Bool?
    public var puddles: Bool?
    public init(snowOnGround: Bool? = nil, puddles: Bool? = nil) {
        self.snowOnGround = snowOnGround
        self.puddles = puddles
    }
    public static let none = GroundObservation()
}
