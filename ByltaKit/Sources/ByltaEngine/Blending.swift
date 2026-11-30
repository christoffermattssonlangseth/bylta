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

/// How well each source forecasts temperature near you, as a conjugate Bayesian model.
///
/// Each source's hourly error is e ~ Normal(0, σ²), with σ² ~ Inverse-Gamma(α, β).
/// Observing n errors gives α += n/2 and β += Σe²/2. Hours are autocorrelated, so each counts
/// `hourWeight` of an independent observation. A forgetting factor keeps the posterior tracking the season.
/// The blend weight is the posterior mean precision E[1/σ²] = α/β.
public struct SourceSkill: Sendable, Codable, Equatable {
    public struct Posterior: Sendable, Codable, Equatable {
        public var alpha: Double
        public var beta: Double
        /// Hours scored so far (unweighted).
        public var samples: Int

        /// E[σ²] = β / (α − 1): the expected squared error.
        public var expectedVariance: Double { beta / max(alpha - 1, 1e-6) }
        /// E[1/σ²] = α / β: the expected precision.
        public var expectedPrecision: Double { alpha / beta }
    }

    public var entries: [ForecastSource: Posterior]

    /// Prior: α = 3, β = 3.4, so E[σ²] = 1.7 °C² (RMSE ≈ 1.3 °C), worth about six independent hours.
    public static let prior = Posterior(alpha: 3, beta: 3.4, samples: 0)
    /// Kept for the UI: the prior's expected squared error.
    public static let priorMSE = prior.expectedVariance
    public static let hourWeight = 0.25
    public static let forgetting = 0.97

    public init(entries: [ForecastSource: Posterior] = [:]) { self.entries = entries }

    public func posterior(_ s: ForecastSource) -> Posterior { entries[s] ?? Self.prior }

    /// Blend weight: the posterior mean precision.
    public func weight(_ s: ForecastSource) -> Double { posterior(s).expectedPrecision }

    /// Expected RMSE in °C, or nil before any scoring.
    public func rmse(_ s: ForecastSource) -> Double? { entries[s].map { $0.expectedVariance.squareRoot() } }

    /// Approximate 80 % credible interval for the RMSE, from the Inverse-Gamma posterior
    /// (Wilson–Hilferty approximation of the chi-square quantiles).
    public func rmseInterval(_ s: ForecastSource) -> (lo: Double, hi: Double) {
        let p = posterior(s)
        let k = 2 * p.alpha
        func chi2(_ z: Double) -> Double { k * pow(1 - 2 / (9 * k) + z * (2 / (9 * k)).squareRoot(), 3) }
        // σ² = 2β / χ²_{2α}
        return ((2 * p.beta / chi2(1.2816)).squareRoot(), (2 * p.beta / max(chi2(-1.2816), 1e-6)).squareRoot())
    }

    /// Scores what each source *forecast* for hours that have since been *observed*.
    public func updated(previous: [SourceForecast], observed: RecentWeather) -> SourceSkill {
        var out = self
        let obs = Dictionary(observed.hours.compactMap { h in h.temperature.map { (h.time, $0) } }, uniquingKeysWith: { a, _ in a })
        for sf in previous {
            let errors = sf.hours.compactMap { h in obs[h.time].map { pow(h.temperature - $0, 2) } }
            guard !errors.isEmpty else { continue }
            var p = out.posterior(sf.source)
            // Forget a little towards the prior, then add the new evidence.
            p.alpha = Self.prior.alpha + Self.forgetting * (p.alpha - Self.prior.alpha) + Self.hourWeight * Double(errors.count) / 2
            p.beta = Self.prior.beta + Self.forgetting * (p.beta - Self.prior.beta) + Self.hourWeight * errors.reduce(0, +) / 2
            p.samples += errors.count
            out.entries[sf.source] = p
        }
        return out
    }
}

/// Blends several providers into one forecast per hour.
/// * Continuous values: skill-weighted mean.
/// * Probabilities: a linear opinion pool (a weighted mean of probabilities).
/// * Uncertainty: `temperatureSpread` is the posterior predictive SD: disagreement between sources,
///   each source's own spread (e.g. Yr's 10/90 percentiles) and the blend's own expected error.
///   The engine widens its scenarios with it.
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
            // Predictive variance = within-source spread + between-source disagreement (the mixture),
            // plus the error variance of the precision-weighted mean itself, 1/Σ E[1/σ²].
            let variance = members.reduce(0) { acc, m in
                acc + m.w * (pow(m.h.temperatureSpread ?? 0, 2) + pow(m.h.temperature - t, 2))
            } / wSum + 1 / wSum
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
