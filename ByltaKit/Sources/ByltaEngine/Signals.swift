import Foundation

/// A time window when the kids are outside, in local wall-clock minutes after midnight.
public struct OutdoorWindow: Sendable, Codable, Hashable {
    public var startMinute: Int
    public var endMinute: Int
    public init(startMinute: Int, endMinute: Int) {
        self.startMinute = startMinute
        self.endMinute = endMinute
    }
    public init(from startHour: Int, to endHour: Int) {
        self.init(startMinute: startHour * 60, endMinute: endHour * 60)
    }
    public static let morning = OutdoorWindow(from: 9, to: 11)
    public static let afternoon = OutdoorWindow(from: 14, to: 16)
    public static let defaults = [morning, afternoon]
    public var isMorning: Bool { startMinute < 12 * 60 }
}

public enum GroundState: String, Sendable, Codable, CaseIterable {
    case frozenOrDry   // frusen/torr
    case snowCovered   // snötäckt
    case slushyWet     // slaskig/blöt
    case muddy         // lerig
    public var isWet: Bool { self == .slushyWet || self == .muddy }
}

/// Everything the rule engine needs for one day.
public struct DayInput: Sendable {
    public var date: Date
    public var timeZone: TimeZone
    public var forecast: [HourlyForecast]
    public var recent: RecentWeather
    public var ground: GroundObservation
    public var windows: [OutdoorWindow]

    public init(date: Date, timeZone: TimeZone = TimeZone(identifier: "Europe/Stockholm")!,
                forecast: [HourlyForecast], recent: RecentWeather = .unknown,
                ground: GroundObservation = .none, windows: [OutdoorWindow] = OutdoorWindow.defaults) {
        self.date = date
        self.timeZone = timeZone
        self.forecast = forecast.sorted { $0.time < $1.time }
        self.recent = recent
        self.ground = ground
        self.windows = windows
    }
}

public struct WindowSignals: Sendable, Codable, Equatable {
    public var window: OutdoorWindow
    public var start: Date
    public var end: Date
    public var minTemperature: Double
    public var maxTemperature: Double
    public var meanTemperature: Double
    public var minWetBulb: Double
    /// Coldest wind chill at child height.
    public var feelsLike: Double
    public var strongWind: Bool
    /// P(precipitation in the window is liquid, given that some falls).
    public var probabilityLiquid: Double
    /// P(the child gets wet from what falls), with correlated hours.
    public var probabilityWetFromAbove: Double
    public var expectedPrecipitationMM: Double
    public var dominantType: PrecipitationType
    public var ground: GroundState
    public var probabilityWetGround: Double
    public var icy: Bool
    public var snowOnGround: Bool
    /// Antecedent (24 h before the window start) rain and snow, mm.
    public var antecedentRainMM: Double
    public var antecedentSnowMM: Double
    public var antecedentMinTemperature: Double?
    /// Mean cloud cover in oktas; nil if SMHI didn't say.
    public var meanCloudCover: Double?
    /// Largest forecast temperature spread (°C) in the window, when several sources were blended.
    public var temperatureSpread: Double?
    /// How raw the window is (0–1): damp, overcast, near zero. Optional so older snapshots still decode.
    public var rawness: Double?
    public var meanHumidity: Double?
    /// Hourly forecast steps summed into `expectedPrecipitationMM` (for mm per hour). Optional for older snapshots.
    public var precipitationHours: Int? = nil

    /// Precipitation intensity (mm/h); wet snow and sleet count, they soak like rain.
    public var precipitationRate: Double {
        expectedPrecipitationMM / Double(max(1, precipitationHours ?? (window.endMinute - window.startMinute) / 60 + 1))
    }

    public func isSunny(maxOktas: Double) -> Bool { (meanCloudCover ?? 8) <= maxOktas && probabilityWetFromAbove < 0.3 }
    /// April–September, when the sun is high enough for UV to matter in Sweden.
    public func isUVSeason(in timeZone: TimeZone) -> Bool {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        return (4...9).contains(cal.component(.month, from: start))
    }
}

public struct DaySignals: Sendable, Codable, Equatable {
    public var windows: [WindowSignals]
    /// Mean temperature of the last window minus the first.
    public var trend: Double
    public var crossesZero: Bool
    public var hasRecentObservations: Bool
    /// Time zone the windows were computed in (for season checks). Optional for older snapshots.
    public var timeZoneIdentifier: String?
}

public struct SignalAnalyzer: Sendable {
    public var config: RuleConfig
    public init(config: RuleConfig = .default) { self.config = config }

    public func analyze(_ day: DayInput) -> DaySignals {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = day.timeZone
        let dayStart = cal.startOfDay(for: day.date)

        let windows: [WindowSignals] = day.windows.compactMap { w in
            // Set the wall-clock time: adding minutes to midnight is off by an hour on DST days.
            func at(_ minute: Int) -> Date? {
                minute >= 24 * 60
                    ? cal.date(byAdding: .day, value: 1, to: dayStart)
                    : cal.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: dayStart)
            }
            guard let start = at(w.startMinute), let end = at(w.endMinute) else { return nil }
            let hours = day.forecast.filter { h in
                h.time == start || (h.intervalStart < end && h.time > start)
            }
            guard !hours.isEmpty else { return nil }
            return windowSignals(w, start: start, end: end, hours: hours, day: day)
        }
        let trend = (windows.last?.meanTemperature ?? 0) - (windows.first?.meanTemperature ?? 0)
        let temps = windows.flatMap { [$0.minTemperature, $0.maxTemperature] }
        let crosses = (temps.min() ?? 0) < 0 && (temps.max() ?? 0) > 0
        return DaySignals(windows: windows, trend: trend, crossesZero: crosses, hasRecentObservations: day.recent.hasData,
                          timeZoneIdentifier: day.timeZone.identifier)
    }

    // MARK: Per-hour physics

    func wetBulb(_ h: HourlyForecast) -> Double {
        Physics.wetBulbStull(temperature: h.temperature, relativeHumidity: h.relativeHumidity ?? 90)
    }

    /// P(liquid | precipitation): SMHI's frozen part (or type) pooled in log-odds with a wet-bulb logistic.
    public func probabilityLiquid(_ h: HourlyForecast) -> Double {
        let wb = Physics.logistic((wetBulb(h) - config.wetBulbRainCenter) / config.wetBulbRainScale)
        let smhi = h.frozenFraction.map { 1 - $0 } ?? h.precipitationType.liquidHint
        guard let smhi else { return wb }
        return Physics.logistic(config.smhiPhaseWeight * Physics.logit(smhi) + config.wetBulbPhaseWeight * Physics.logit(wb))
    }

    func probabilityOfPrecipitation(_ h: HourlyForecast) -> Double {
        if let p = h.probabilityOfPrecipitation { return p }
        if h.precipitationMean >= 0.1 { return 0.9 }
        return h.precipitationMean > 0 ? 0.3 : 0.02
    }

    /// P(this hour wets a child in non-waterproof clothes).
    func probabilityWetting(_ h: HourlyForecast) -> Double {
        let pop = probabilityOfPrecipitation(h)
        guard pop > 0 else { return 0 }
        let conditionalMM = max(h.precipitationMean, 0) / max(pop, 0.05)
        let intensity = 1 - exp(-conditionalMM / config.soakingScaleMM)
        let pLiquid = probabilityLiquid(h)
        var snowWetting = h.temperature > config.wetSnowAbove ? config.wetSnowWetting : config.drySnowWetting
        if h.precipitationType == .wetSnow { snowWetting = max(snowWetting, config.wetSnowWetting) }
        return min(1, pop * intensity * (pLiquid + (1 - pLiquid) * snowWetting))
    }

    /// Combines hourly probabilities while treating hours in one weather system as partly correlated.
    func combineCorrelated(_ ps: [Double], independence: Double) -> Double {
        guard !ps.isEmpty else { return 0 }
        let n = Double(ps.count)
        let rho = (1 + (n - 1) * independence) / n
        let logDry = ps.reduce(0) { $0 + log(max(1 - $1, 1e-9)) }
        return 1 - exp(rho * logDry)
    }

    // MARK: Window

    func windowSignals(_ w: OutdoorWindow, start: Date, end: Date, hours: [HourlyForecast], day: DayInput) -> WindowSignals {
        let temps = hours.map(\.temperature)
        let minT = temps.min()!, maxT = temps.max()!
        let meanT = temps.reduce(0, +) / Double(temps.count)
        let feels = hours.map { Physics.windChill(temperature: $0.temperature, windSpeed: $0.windSpeed * config.windHeightFactor) }.min()!
        let strongWind = hours.contains {
            $0.temperature - Physics.windChill(temperature: $0.temperature, windSpeed: $0.windSpeed * config.windHeightFactor) >= config.strongWindChillDelta
        }
        let wettings = hours.map(probabilityWetting)
        let pAbove = combineCorrelated(wettings, independence: config.hourIndependence)
        let precipWeights = hours.map { probabilityOfPrecipitation($0) * max($0.precipitationMean, 0.01) }
        let weightSum = precipWeights.reduce(0, +)
        let pLiquid = zip(hours, precipWeights).reduce(0) { $0 + probabilityLiquid($1.0) * $1.1 } / max(weightSum, 1e-9)
        let expectedMM = hours.reduce(0) { $0 + max($1.precipitationMean, 0) }
        let types = hours.map(\.precipitationType).filter { $0 != .none && $0 != .unknown }
        // Most frequent type; ties go to the one that appears first (deterministic, unlike dictionary order).
        let counts = Dictionary(grouping: types, by: { $0 }).mapValues(\.count)
        let dominant = types.reduce(PrecipitationType?.none) { best, t in
            guard let b = best else { return t }
            return counts[t]! > counts[b]! ? t : b
        } ?? .none

        // Antecedent conditions: observations, then forecast hours to fill the gap up to the window start.
        // Rain counts for 24 h. Snow counts for the whole span we know about, because it stays on the ground.
        let since = start.addingTimeInterval(-24 * 3600)
        let snowSince = start.addingTimeInterval(-48 * 3600)
        let allObs = day.recent.hours.filter { $0.time > snowSince && $0.time <= start }
        let obs = allObs.filter { $0.time > since }
        let lastObs = allObs.last?.time ?? since
        let fill = day.forecast.filter { $0.time > max(lastObs, snowSince) && $0.time <= start }
        var rain = 0.0, snow = 0.0
        for o in allObs {
            guard let p = o.precipitation, p > 0 else { continue }
            if (o.temperature ?? 1) > 0.5 { if o.time > since { rain += p } } else { snow += p }
        }
        for h in fill {
            let liquid = probabilityLiquid(h)
            if h.time > since { rain += max(h.precipitationMean, 0) * liquid }
            snow += max(h.precipitationMean, 0) * (1 - liquid)
        }
        // Rain that falls while they are outside also wets the ground.
        let rainInWindow = hours.reduce(0) { $0 + max($1.precipitationMean, 0) * probabilityLiquid($1) }
        let antecedentMin = (obs.compactMap(\.temperature) + fill.map(\.temperature)).min()

        let snowOnGround = day.ground.snowOnGround ?? (snow >= config.snowCoverFromRecentMM)
        var score = config.groundBaseLogOdds
        score += config.groundPerMMRain * min(rain + rainInWindow, config.groundRainCapMM)
        if snowOnGround && maxT > 0.5 { score += config.groundSnowMeltBoost }
        if let m = antecedentMin, m < 0, maxT > 0.5 { score += config.groundThawBoost }
        if day.ground.puddles == true { score += config.groundPuddleBoost }
        if maxT <= -1 { score += config.groundFrozenPenalty } else if maxT <= 0.5 { score += config.groundNearZeroPenalty }
        let pGround = Physics.logistic(score)

        let ground: GroundState
        if pGround >= 0.5 {
            let thawed = (antecedentMin ?? 1) < 0 && maxT > 0.5
            ground = snowOnGround ? .slushyWet : ((thawed || rain >= 3) && maxT > 2 ? .muddy : .slushyWet)
        } else {
            ground = snowOnGround ? .snowCovered : .frozenOrDry
        }
        let icy = rain >= 1 && maxT <= 0 && (antecedentMin ?? 0) < 0

        return WindowSignals(
            window: w, start: start, end: end,
            minTemperature: minT, maxTemperature: maxT, meanTemperature: meanT,
            minWetBulb: hours.map(wetBulb).min()!, feelsLike: feels, strongWind: strongWind,
            probabilityLiquid: weightSum > 0 ? pLiquid : probabilityLiquid(hours[0]),
            probabilityWetFromAbove: pAbove, expectedPrecipitationMM: expectedMM, dominantType: dominant,
            ground: ground, probabilityWetGround: pGround, icy: icy, snowOnGround: snowOnGround,
            antecedentRainMM: rain, antecedentSnowMM: snow, antecedentMinTemperature: antecedentMin,
            meanCloudCover: { let c = hours.compactMap(\.cloudCover); return c.isEmpty ? nil : c.reduce(0, +) / Double(c.count) }(),
            temperatureSpread: hours.compactMap(\.temperatureSpread).max(),
            rawness: {
                let rh = hours.compactMap(\.relativeHumidity)
                let cc = hours.compactMap(\.cloudCover)
                return config.rawness(temperature: meanT, humidity: rh.isEmpty ? nil : rh.reduce(0, +) / Double(rh.count),
                                      cloudOktas: cc.isEmpty ? nil : cc.reduce(0, +) / Double(cc.count))
            }(),
            meanHumidity: { let rh = hours.compactMap(\.relativeHumidity); return rh.isEmpty ? nil : rh.reduce(0, +) / Double(rh.count) }(),
            precipitationHours: hours.count)
    }
}
