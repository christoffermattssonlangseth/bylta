import Foundation

/// A discrete posterior over a temperature shift (°C), e.g. how much warmer (+) or colder (−) a child
/// runs than the rules assume. Grid posteriors are exact, need no sampling and are easy to draw.
public struct ComfortBelief: Sendable, Codable, Equatable {
    public static let grid: [Double] = stride(from: -8.0, through: 8.0, by: 0.25).map { $0 }
    /// Normalised probabilities, one per grid point.
    public private(set) var weights: [Double]

    /// Normal prior.
    public init(mean: Double = 0, sd: Double = RuleConfig.default.offsetPriorSD) {
        weights = Self.normalise(Self.grid.map { x in exp(-0.5 * pow((x - mean) / sd, 2)) })
    }

    /// From unnormalised log-probabilities (stable: subtracts the max first).
    public init(logWeights: [Double]) {
        let m = logWeights.max() ?? 0
        weights = Self.normalise(logWeights.map { exp($0 - m) })
    }

    public var mean: Double { zip(Self.grid, weights).reduce(0) { $0 + $1.0 * $1.1 } }
    public var sd: Double {
        let m = mean
        return zip(Self.grid, weights).reduce(0) { $0 + pow($1.0 - m, 2) * $1.1 }.squareRoot()
    }

    /// The value below which a fraction `p` of the posterior lies.
    public func quantile(_ p: Double) -> Double {
        var acc = 0.0
        for (x, w) in zip(Self.grid, weights) {
            acc += w
            if acc >= p { return x }
        }
        return Self.grid.last!
    }

    /// Multiplies in a likelihood, raised to `power` (a weight in 0…1+ for less reliable reports).
    mutating func update(power: Double = 1, likelihood: (Double) -> Double) {
        let w = zip(Self.grid, weights).map { x, p in p * pow(max(likelihood(x), 1e-12), power) }
        weights = Self.normalise(w)
    }

    static func normalise(_ w: [Double]) -> [Double] {
        let s = w.reduce(0, +)
        return s > 0 ? w.map { $0 / s } : Array(repeating: 1 / Double(w.count), count: w.count)
    }
}

/// Bayesian logistic calibration of "does this child get wet?".
///
/// P(gets wet in a non-waterproof outfit) = σ(a + b · logit(p)), where p is what the weather
/// model predicted. The prior is centred on a = 0, b = 1 (trust the model). A child who sits in every
/// puddle pushes `a` up; a child who stays dry even on risky days pushes it down; `b` learns whether
/// the model's confidence itself is over- or under-stated. Exact 2-D grid posterior.
public struct WetCalibration: Sendable, Codable, Equatable {
    public static let aGrid: [Double] = stride(from: -3.0, through: 3.0, by: 0.25).map { $0 }
    /// Symmetric around the prior mean b = 1, so the prior is exactly "trust the weather model".
    public static let bGrid: [Double] = stride(from: 0.0, through: 2.0, by: 0.125).map { $0 }
    /// Normalised probabilities, row-major [a][b].
    public private(set) var weights: [Double]
    /// Reports of getting wet inside rain gear. Usually a leaking seam or a jacket over the trousers.
    public var wetInRainGear: Double = 0
    /// Days observed (weighted).
    public private(set) var observations: Double = 0

    public init(aSD: Double = 0.7, bMean: Double = 1, bSD: Double = 0.35) {
        var w: [Double] = []
        for a in Self.aGrid {
            for b in Self.bGrid {
                w.append(exp(-0.5 * pow(a / aSD, 2) - 0.5 * pow((b - bMean) / bSD, 2)))
            }
        }
        weights = ComfortBelief.normalise(w)
    }

    private func forEach(_ f: (Double, Double, Double) -> Void) {
        var i = 0
        for a in Self.aGrid { for b in Self.bGrid { f(a, b, weights[i]); i += 1 } }
    }

    public var meanA: Double { var m = 0.0; forEach { a, _, w in m += a * w }; return m }
    public var meanB: Double { var m = 0.0; forEach { _, b, w in m += b * w }; return m }

    /// Plug-in calibration with the posterior-mean parameters (the identity under the prior).
    public func calibrate(_ p: Double) -> Double {
        Physics.logistic(meanA + meanB * Physics.logit(p))
    }

    /// Posterior predictive P(wet) and a central credible interval, for charts.
    public func band(_ p: Double, mass: Double = 0.8) -> (mean: Double, lo: Double, hi: Double) {
        var pts: [(Double, Double)] = []
        var mean = 0.0
        forEach { a, b, w in
            let q = Physics.logistic(a + b * Physics.logit(p))
            pts.append((q, w))
            mean += q * w
        }
        pts.sort { $0.0 < $1.0 }
        let tail = (1 - mass) / 2
        var acc = 0.0, lo = pts.first!.0, hi = pts.last!.0, foundLo = false
        for (q, w) in pts {
            acc += w
            if !foundLo && acc >= tail { lo = q; foundLo = true }
            if acc >= 1 - tail { hi = q; break }
        }
        return (mean, lo, hi)
    }

    /// One day's outcome, weighted by how reliable the reporter is.
    public mutating func update(predicted p: Double, gotWet: Bool, weight: Double) {
        var i = 0
        var w = weights
        let lp = Physics.logit(min(max(p, 0.01), 0.99))
        for a in Self.aGrid {
            for b in Self.bGrid {
                let q = Physics.logistic(a + b * lp)
                w[i] *= pow(max(gotWet ? q : 1 - q, 1e-12), weight)
                i += 1
            }
        }
        weights = ComfortBelief.normalise(w)
        observations += weight
    }
}

public struct ChildProfile: Sendable, Codable, Equatable, Identifiable {
    public var id: UUID
    public var name: String
    public var ageYears: Int
    /// The parent's own setting: + runs warm, − runs cold (°C). Shifts every threshold.
    public var baseOffset: Double
    /// What feedback has taught us on top of `baseOffset`.
    public var learned: ComfortBelief
    public var wetness: WetCalibration
    /// Clothes the family owns. Nil means `Garment.defaultOwned` (everything except shell clothing and a down vest).
    public var ownedItems: Set<Garment>?
    /// The winter overall's water column (mm) if the parent entered it; nil uses the 10 000 mm prior.
    public var overallWaterColumn: Double?

    public init(id: UUID = UUID(), name: String, ageYears: Int, baseOffset: Double = 0,
                learned: ComfortBelief = ComfortBelief(), wetness: WetCalibration = WetCalibration(),
                ownedItems: Set<Garment>? = nil, overallWaterColumn: Double? = nil) {
        self.overallWaterColumn = overallWaterColumn
        self.id = id
        self.name = name
        self.ageYears = ageYears
        self.baseOffset = baseOffset
        self.learned = learned
        self.wetness = wetness
        self.ownedItems = ownedItems
    }

    public var offsetMean: Double { baseOffset + learned.mean }
    public var offsetSD: Double { learned.sd }

    func owns(_ g: Garment) -> Bool {
        // Overall + rain trousers is not a garment of its own: it needs an overall and a pair of rain trousers.
        if g == .outerwear(.overallRainPants) {
            return owns(.outerwear(.winterOverall)) && (owns(.outerwear(.linedRainGear)) || owns(.outerwear(.rainGear)))
        }
        return (ownedItems ?? Garment.defaultOwned).contains(g)
    }
}
