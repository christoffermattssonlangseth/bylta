import Foundation

public enum ForecastSource: String, Sendable, Codable, CaseIterable, Hashable {
    case smhi, yr, openMeteo

    public var displayName: String {
        switch self { case .smhi: "SMHI"; case .yr: "Yr"; case .openMeteo: "Open-Meteo" }
    }
}

/// One provider's forecast, already normalised to `HourlyForecast`. Precipitation is for the hour
/// *ending* at `time`, as with SMHI.
public struct SourceForecast: Sendable, Codable, Equatable {
    public var source: ForecastSource
    public var hours: [HourlyForecast]
    public init(source: ForecastSource, hours: [HourlyForecast]) {
        self.source = source
        self.hours = hours
    }
}

/// How well each source has matched observed temperatures near you (exponentially weighted).
public struct SourceSkill: Sendable, Codable, Equatable {
    public struct Entry: Sendable, Codable, Equatable {
        /// Mean squared temperature error, °C².
        public var mse: Double
        public var samples: Int
    }
    public var entries: [ForecastSource: Entry]

    /// Prior: every source starts at an RMSE of about 1.3 °C, so nobody is favoured before evidence.
    public static let priorMSE = 1.7
    public init(entries: [ForecastSource: Entry] = [:]) { self.entries = entries }

    /// Inverse-variance weight, shrunk towards the prior while there are few samples.
    public func weight(_ s: ForecastSource) -> Double {
        guard let e = entries[s] else { return 1 / Self.priorMSE }
        let k = 24.0 // pseudo-samples of prior
        let mse = (e.mse * Double(e.samples) + Self.priorMSE * k) / (Double(e.samples) + k)
        return 1 / max(mse, 0.1)
    }

    public func rmse(_ s: ForecastSource) -> Double? { entries[s].map { $0.mse.squareRoot() } }

    /// Scores what each source *forecast* for hours that have since been *observed*.
    /// `alpha` is the weight of the new day's errors in the running mean.
    public func updated(previous: [SourceForecast], observed: RecentWeather, alpha: Double = 0.2) -> SourceSkill {
        var out = self
        let obs = Dictionary(observed.hours.compactMap { h in h.temperature.map { (h.time, $0) } }, uniquingKeysWith: { a, _ in a })
        for sf in previous {
            let errors = sf.hours.compactMap { h in obs[h.time].map { pow(h.temperature - $0, 2) } }
            guard !errors.isEmpty else { continue }
            let mse = errors.reduce(0, +) / Double(errors.count)
            if var e = out.entries[sf.source] {
                e.mse = (1 - alpha) * e.mse + alpha * mse
                e.samples += errors.count
                out.entries[sf.source] = e
            } else {
                out.entries[sf.source] = Entry(mse: mse, samples: errors.count)
            }
        }
        return out
    }
}

/// Blends several providers into one forecast per hour.
/// * Continuous values: skill-weighted mean.
/// * Probabilities: a linear opinion pool (a weighted mean of probabilities).
/// * Uncertainty: `temperatureSpread` is the SD of the mixture, combining disagreement between
///   sources with each source's own spread (e.g. Yr's 10/90 percentiles). The engine widens its
///   scenarios with it.
public struct ForecastBlender: Sendable {
    public var skill: SourceSkill
    public init(skill: SourceSkill = SourceSkill()) { self.skill = skill }

    public func blend(_ sources: [SourceForecast]) -> [HourlyForecast] {
        let usable = sources.filter { !$0.hours.isEmpty }
        guard let base = usable.first(where: { $0.source == .smhi }) ?? usable.first else { return [] }
        let lookup = usable.map { sf in (sf.source, Dictionary(sf.hours.map { ($0.time, $0) }, uniquingKeysWith: { a, _ in a })) }

        return base.hours.map { b in
            let members: [(w: Double, h: HourlyForecast)] = lookup.compactMap { src, dict in
                dict[b.time].map { (skill.weight(src), $0) }
            }
            guard members.count > 1 else { return b }
            let wSum = members.reduce(0) { $0 + $1.w }
            func mean(_ f: (HourlyForecast) -> Double?) -> Double? {
                let xs = members.compactMap { m in f(m.h).map { (m.w, $0) } }
                guard !xs.isEmpty else { return nil }
                return xs.reduce(0) { $0 + $1.0 * $1.1 } / xs.reduce(0) { $0 + $1.0 }
            }
            var out = b
            let t = members.reduce(0) { $0 + $1.w * $1.h.temperature } / wSum
            out.temperature = t
            // Mixture variance = within-source variance + between-source variance.
            let variance = members.reduce(0) { acc, m in
                acc + m.w * (pow(m.h.temperatureSpread ?? 0, 2) + pow(m.h.temperature - t, 2))
            } / wSum
            out.temperatureSpread = variance.squareRoot()
            out.relativeHumidity = mean(\.relativeHumidity) ?? b.relativeHumidity
            out.windSpeed = mean { $0.windSpeed } ?? b.windSpeed
            out.windGust = mean(\.windGust) ?? b.windGust
            out.precipitationMean = mean { $0.precipitationMean } ?? b.precipitationMean
            out.precipitationMax = members.compactMap(\.h.precipitationMax).max() ?? b.precipitationMax
            out.probabilityOfPrecipitation = mean(\.probabilityOfPrecipitation) ?? b.probabilityOfPrecipitation
            out.frozenFraction = mean(\.frozenFraction) ?? b.frozenFraction
            out.cloudCover = mean(\.cloudCover) ?? b.cloudCover
            out.sources = members.count
            return out
        }
    }
}
