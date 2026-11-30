import Foundation

/// Belief about how much warmer (+) or colder (−) a child runs than the rules assume,
/// learned from feedback. A discrete grid posterior: simple, exact and easy to show.
public struct ComfortBelief: Sendable, Codable, Equatable {
    public static let grid: [Double] = stride(from: -8.0, through: 8.0, by: 0.25).map { $0 }
    /// Normalised probabilities, one per grid point.
    public private(set) var weights: [Double]

    public init(mean: Double = 0, sd: Double = RuleConfig.default.offsetPriorSD) {
        let w = Self.grid.map { x in exp(-0.5 * pow((x - mean) / sd, 2)) }
        weights = Self.normalise(w)
    }

    public var mean: Double { zip(Self.grid, weights).reduce(0) { $0 + $1.0 * $1.1 } }
    public var sd: Double {
        let m = mean
        return zip(Self.grid, weights).reduce(0) { $0 + pow($1.0 - m, 2) * $1.1 }.squareRoot()
    }

    /// Multiplies in a likelihood, raised to `power` (a weight in 0…1+ for less reliable reports).
    mutating func update(power: Double = 1, likelihood: (Double) -> Double) {
        let w = zip(Self.grid, weights).map { x, p in p * pow(max(likelihood(x), 1e-12), power) }
        weights = Self.normalise(w)
    }

    private static func normalise(_ w: [Double]) -> [Double] {
        let s = w.reduce(0, +)
        return s > 0 ? w.map { $0 / s } : Array(repeating: 1 / Double(w.count), count: w.count)
    }
}

/// Beta belief about how often this child gets wet inside a non-waterproof outfit
/// (sitting in slush, sandlådan, puddles), compared with what the weather predicts.
public struct WetnessBelief: Sendable, Codable, Equatable {
    public var alpha: Double
    public var beta: Double
    /// Reports of getting wet inside rain gear. Usually a leaking seam or a jacket over the trousers.
    public var wetInRainGear: Double = 0

    public init(alpha: Double = RuleConfig.default.wetPriorAlpha, beta: Double = RuleConfig.default.wetPriorBeta) {
        self.alpha = alpha
        self.beta = beta
    }

    public var mean: Double { alpha / (alpha + beta) }

    /// Log-odds shift applied to P(wet ground) for this child. It is 0 while the belief equals the prior.
    public func logOddsShift(config: RuleConfig) -> Double {
        let prior = config.wetPriorAlpha / (config.wetPriorAlpha + config.wetPriorBeta)
        return Physics.logit(mean) - Physics.logit(prior)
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
    public var wetness: WetnessBelief
    /// Clothes the family owns. Nil means "assume we have everything".
    public var ownedItems: Set<Garment>?

    public init(id: UUID = UUID(), name: String, ageYears: Int, baseOffset: Double = 0,
                learned: ComfortBelief = ComfortBelief(), wetness: WetnessBelief = WetnessBelief(),
                ownedItems: Set<Garment>? = nil) {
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

    func owns(_ g: Garment) -> Bool { ownedItems?.contains(g) ?? true }
}
