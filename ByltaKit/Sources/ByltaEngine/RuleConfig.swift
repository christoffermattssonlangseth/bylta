import Foundation

/// Every tunable threshold in one place. Temperatures are "effective" °C:
/// wind chill at child height plus the child's learned offset.
public struct RuleConfig: Sendable, Codable, Equatable {
    // MARK: Phase: snow or rain?
    /// Wet-bulb temperature where precipitation is equally likely to be liquid or frozen.
    public var wetBulbRainCenter = 0.6
    /// Logistic width (°C) of the snow→rain transition.
    public var wetBulbRainScale = 0.4
    /// Log-odds weights when pooling SMHI's frozen part with our wet-bulb estimate.
    /// Both are below 1 because the two sources are not independent.
    public var smhiPhaseWeight = 0.7
    public var wetBulbPhaseWeight = 0.6
    /// How much wet snow at T > `wetSnowAbove` soaks clothing, relative to rain.
    public var wetSnowWetting = 0.6
    public var drySnowWetting = 0.1
    public var wetSnowAbove = -0.5

    // MARK: How wet does it get?
    /// Conditional precipitation (mm/h given that it rains) at which ~63 % of hours count as "wetting".
    public var soakingScaleMM = 0.5
    /// 0 = hours are fully correlated (one storm), 1 = independent.
    public var hourIndependence = 0.3

    // MARK: Ground
    public var groundBaseLogOdds = -2.0
    public var groundPerMMRain = 0.8
    public var groundRainCapMM = 5.0
    public var groundSnowMeltBoost = 2.5
    public var groundThawBoost = 0.8
    public var groundPuddleBoost = 3.0
    public var groundFrozenPenalty = -4.0
    public var groundNearZeroPenalty = -1.5
    /// mm of snow water in the last 24 h that we take as "snow on the ground".
    public var snowCoverFromRecentMM = 2.0

    // MARK: Wind and forecast uncertainty
    /// SMHI wind is at 10 m; preschoolers are at about 1 m.
    public var windHeightFactor = 0.7
    /// Air temperature minus wind chill above which we call the wind "strong".
    public var strongWindChillDelta = 4.0
    /// Standard deviation (°C) of temperature forecast error, used in the scenarios.
    public var forecastTemperatureSD = 1.0

    // MARK: Outerwear zones (the rules)
    /// At or below this effective temperature, with a dry/frozen ground and snow or nothing falling → winter overall.
    public var winterOverallAtOrBelow = -2.0
    /// P(wet) at or above this → rain gear.
    public var wetDecisionThreshold = 0.5
    /// P(wet) at or below this counts as "dry" for the winter-overall rule.
    public var dryDecisionThreshold = 0.2
    /// Below this the rain gear must be lined.
    public var unlinedRainGearFrom = 6.0

    // MARK: Outerwear comfort costs (discomfort points)
    /// The overall is comfortable up to +3 °C; together with lined rain gear from +3 °C the switch on dry days
    /// lands at about +3 °C, matching preschool practice and the +3…+5 °C shell/overall switch in Swedish guides.
    public var winterOverallWarmFrom = 3.0
    public var winterOverallWarmCostPerDegree = 0.6
    /// Lined rain gear is comfortable from +3 °C (preschool teachers' practice; Swedish guides put the
    /// shell/overall switch at +3…+5 °C on dry days). Below it the cool cost starts.
    public var linedRainGearCoolFrom = 3.0
    public var linedRainGearCoolCostPerDegree = 0.6
    public var linedRainGearColdFrom = -5.0
    public var linedRainGearColdCostPerDegree = 1.5
    public var linedRainGearWarmFrom = 10.0
    public var unlinedRainGearCoolCostPerDegree = 0.8
    public var warmCostPerDegree = 0.4
    /// Cost of a soaked winter overall, multiplied by P(wet from above) and P(wet ground).
    public var overallWetFromAboveCost = 5.0
    /// The rain rule ("rain → rain gear") needs real rain: drizzle is left to the expected-cost decision.
    public var realRainMMPerHour = 0.5
    /// …and wet ground needs to be clearly wet to force rain gear on its own.
    public var wetGroundRuleFrom = 0.75
    /// Reima agrees with the shape: "Water-repellent outerwear is enough for shorter outings", while
    /// "puddle-jumpers should wear rain pants or a Reimatec outfit" (ground contact is what soaks through).
    /// A winter overall's leak from above grows with rain intensity: 1 − exp(−mm/h ÷ scale). 1.16 gives ≈ 0.35 at 0.5 mm/h.
    public var overallLeakScaleMMPerHour = 1.16
    /// Sitting and kneeling in the wet pushes water through far more easily than rain does.
    public var overallGroundLeak = 0.7
    /// The water column the leak priors assume (mm); a child's own overall rescales them.
    public var overallReferenceWaterColumn = 10_000.0

    /// How much of the wet gets through a garment, from above (at `mmPerHour`) and from ground contact.
    public func leak(_ o: Outerwear, mmPerHour: Double, waterColumn: Double?) -> (above: Double, ground: Double) {
        guard [.winterOverall, .overallRainPants, .midseasonOverall].contains(o) else { return (o.wetExposure, o.wetExposure) }
        let m = min(2, max(0.4, overallReferenceWaterColumn / max(1000, waterColumn ?? overallReferenceWaterColumn)))
        let above = min(1, (1 - exp(-max(0, mmPerHour) / overallLeakScaleMMPerHour)) * m)
        let ground = o == .overallRainPants ? overallRainPantsGroundLeak : min(1, overallGroundLeak * m.squareRoot())
        return (above, ground)
    }
    public var overallWetGroundCost = 4.0
    /// Regret (loss units, vs the best outfit in hindsight) still counted as "good enough".
    /// `confidence` is P(regret of the choice ≤ this); `backupNeed` is P(the backup beats the choice by more than this).
    public var acceptableRegret = 0.5
    /// The other set goes in the bag when its backup need is at least this.
    public var packOtherScenarioShare = 0.25
    /// On borderline days the other set is packed unless its backup need is below this (the model is all but certain).
    public var packOtherBorderlineShare = 0.05
    /// Changing outerwear at lunch must save at least this much discomfort to be suggested.
    public var lunchSwapMinGain = 1.0

    // MARK: Spring, summer, autumn
    /// From this effective temperature (and not wet/winter) the day is "mild": lighter outerwear is weighed,
    /// and the other set is only packed when the scenarios call for it.
    public var mildFrom = 5.0
    /// Rain above this effective temperature no longer forces rain gear; it is weighed instead.
    public var warmRainFrom = 16.0
    public var unlinedRainGearWarmFrom = 18.0
    /// Shell clothing (skalkläder) is as warm as what's under it (Skidjacka.se; Polarn O. Pyret's layer principle):
    /// over fleece +5…+15 °C, over thick wool 0…+10 °C, over an insulated mid-layer −10…+3 °C.
    /// `bulk` is a small cost for heavier layers, so the lightest sufficient one is chosen.
    public struct ShellLayer: Sendable, Codable, Equatable {
        public var mid: MidLayer
        public var from: Double
        public var to: Double
        public var bulk: Double
    }
    public var shellLayers: [ShellLayer] = [
        ShellLayer(mid: .fleece, from: 5, to: 15, bulk: 0),
        ShellLayer(mid: .thickWool, from: 0, to: 10, bulk: 0.1),
        ShellLayer(mid: .insulated, from: -10, to: 3, bulk: 0.3),
    ]
    public var softshellCoolFrom: Double { shellLayers.map(\.from).min() ?? 5 }
    public var softshellWarmFrom: Double { shellLayers.map(\.to).max() ?? 15 }

    /// Shell clothing lets snow in at the waist when children sit in it, and Skidjacka.se recommends an overall
    /// rather than a shell for children under about 4–5.
    public var shellSnowCost = 0.6
    public var shellMinimumAge = 4
    public var shellYoungChildCost = 0.4

    /// Cost of shell clothing worn over a given middle layer at effective temperature e.
    public func shellCost(mid: MidLayer, effective e: Double) -> Double {
        guard let l = shellLayers.first(where: { $0.mid == mid }) ?? shellLayers.first else { return 0 }
        return max(0, l.from - e) * coolCostPerDegree + max(0, e - l.to) * warmCostPerDegree + l.bulk
    }

    /// The best middle layer under shell clothing at effective temperature e, and its cost.
    public func shellOption(effective e: Double) -> (mid: MidLayer, cost: Double) {
        shellLayers.map { l in
            (l.mid, max(0, l.from - e) * coolCostPerDegree + max(0, e - l.to) * warmCostPerDegree + l.bulk)
        }.min { $0.1 < $1.1 } ?? (.fleece, 0)
    }
    public var lightJacketCoolFrom = 12.0
    public var lightJacketWarmFrom = 21.0
    public var noJacketCoolFrom = 18.0
    /// Rain gear doesn't breathe: discomfort per °C above `rainGearSweatFrom` (lined gear sweats more).
    public var rainGearSweatFrom = 4.0
    public var rainGearSweatPerDegree = 0.08
    public var linedRainGearSweatPerDegree = 0.12
    public var coolCostPerDegree = 0.7
    /// Getting wet hurts less when it's warm: wet costs scale linearly down to this floor at `wetHarmlessFrom`.
    public var wetHarmlessFrom = 22.0
    public var warmWetCostFloor = 0.25
    /// Mean cloud cover (oktas) at or below which a window counts as sunny.
    public var sunnyMaxOktas = 3.0
    public var sunHatFrom = 15.0
    public var thinGlovesFrom = 3.0
    public var sneakersFrom = 8.0
    public var sandalsFrom = 20.0
    public var waterBottleFrom = 22.0

    // MARK: Layers and accessories (effective °C)
    public var woolBaseBelow = 10.0
    public var overallFleeceBelow = -8.0
    public var overallThickMidBelow = -15.0
    public var linedRainGearThickMidBelow = 1.0
    public var unlinedRainGearFleeceBelow = 8.0
    public var thickHatBelow = -2.0
    /// Reima: "When the temperature drops below +10 °C, it is good to start wearing a light beanie and gloves",
    /// and as it gets colder, thin merino mittens under warmer ones (our wool + waterproof). Applied to the felt
    /// temperature (wind, raw cold, the child's offset), which Reima also asks for ("wind makes it feel colder").
    public var thinHatBelow = 10.0
    /// Norwegian guidance on time outdoors, by effective (wind-chill) temperature. Bergen kommune (Miljørettet
    /// helsevern, 2023): under 3 years, not outdoors at −10 or colder; older children down to −15 for shorter
    /// periods. Helsenorge: −10 to −15, especially with wind, calls for extra attention. NHI: many use −10.
    public var coldWatchAtOrBelow = -10.0
    public var coldUnder3IndoorsAtOrBelow = -10.0
    public var coldShortOutingsAtOrBelow = -15.0
    public var woolMittensBelow = -6.0
    public var mittensBelow = 10.0
    public var winterBootsAtOrBelow = -5.0
    public var linedBootsBelow = 4.0
    public var dryLayerIfWetAbove = 0.3

    // MARK: Raw cold ("rått", "ruggigt")
    /// Effective temperature is lowered by ρ·r, where r ∈ [0, 1] is how raw a window is (near-saturated air under
    /// an overcast sky, a few degrees either side of zero). ρ is learned; this is its prior (°C at full rawness),
    /// motivated by thermal-comfort models that account for humidity and missing solar radiation (UTCI).
    public var rawnessPriorMean = 1.5
    public var rawnessPriorSD = 1.0

    /// How raw a window is, from 0 to 1.
    public func rawness(temperature t: Double, humidity rh: Double?, cloudOktas: Double?) -> Double {
        guard let rh else { return 0 }
        let temp: Double = t < -3 || t > 7 ? 0 : (t < -1 ? (t + 3) / 2 : (t > 5 ? (7 - t) / 2 : 1))
        let humid = min(1, max(0, (rh - 75) / 20))
        let overcast = cloudOktas.map { min(1, max(0, ($0 - 4) / 4)) } ?? 0.5
        return temp * humid * (0.5 + 0.5 * overcast)
    }

    // MARK: Learning
    /// Prior SD (°C) of a child's comfort offset.
    public var offsetPriorSD = 1.5
    /// Ordinal feedback model: "just right" covers latent comfort within ±tau °C.
    public var feedbackTau = 1.5
    /// "Most of the other kids wore X": a "just right in X" report for a typical child (θ = 0), heavily discounted,
    /// since other parents guess too and tend to overdress.
    public var peerNoise = 2.0
    public var peerWeight = 0.5
    /// Hierarchical comfort model: θ_child = δ_family + ε_child. Marginal prior SD is √(1.0² + 1.12²) ≈ 1.5.
    public var familyShiftSD = 1.0
    public var individualSD = 1.12
    /// Prior SD (°C) of how much warmer (+) or colder (−) each outerwear performs than its nominal band.
    public var outfitShiftSD = 1.0
    /// No published range for a midseason overall (Reima gives none; reviews say "cool April days, mornings
    /// around zero with wool under"), so 0…+10 °C with a wide prior that the family's reports narrow.
    public var midseasonOverallCoolFrom = 0.0
    public var midseasonOverallWarmFrom = 10.0
    public var midseasonOverallPriorSD = 2.0
    /// Rain trousers over the overall: a little warmer and a little more to put on.
    public var overallRainPantsWarmer = 0.5
    public var overallRainPantsBulk = 0.5
    /// What still gets through from the ground with rain trousers over (cuffs, the jacket's hem).
    public var overallRainPantsGroundLeak = 0.1
    /// "The younger the children, the warmer they should be dressed" (Reima; NHI: "one layer more").
    /// Prior mean of a child's offset θ by age (°C, negative = runs colder); reports overrule it.
    public func agePriorMean(ageYears: Int) -> Double { ageYears <= 1 ? -1.0 : (ageYears == 2 ? -0.5 : 0) }
    /// Prior knowledge about garments' comfort limits, from several sources (clothing guides, the preschool's
    /// rule, …). Combined by precision weighting in `outfitPrior(_:)`. Empty by default: the engine is neutral,
    /// and the app supplies its sources.
    public var priorSources: [PriorSource] = []
    /// SD (°C) and dependence weight used for a preschool rule entered by the user.
    public var preschoolRuleSD = 0.75
    public var preschoolRuleWeight = 0.7

    /// The prior on a garment's shift β_o: the precision-weighted combination of every source about it,
    /// or Normal(0, outfitShiftSD) if there is none.
    ///
    /// Each source says "comfortable from ℓ_k ± s_k" with weight w_k ∈ (0, 1] (w < 1 for sources that are
    /// not independent of the others). Treating them as Gaussian evidence about the limit ℓ,
    ///     precision  = Σ w_k / s_k²,   mean ℓ̄ = Σ (w_k / s_k²) ℓ_k / precision,
    /// and the shift is β = L_o − ℓ̄ (a garment that needs it warmer than nominal performs colder).
    public func outfitPrior(_ o: Outerwear) -> (mean: Double, sd: Double) {
        guard let c = combinedLowerLimit(o) else { return (0, o == .midseasonOverall ? midseasonOverallPriorSD : outfitShiftSD) }
        return (band(o).0 - c.mean, c.sd)
    }

    /// The combined lower comfort limit for a garment from all prior sources, or nil if there are none.
    public func combinedLowerLimit(_ o: Outerwear) -> (mean: Double, sd: Double)? {
        let sources = priorSources.filter { $0.outerwear == o }
        guard !sources.isEmpty else { return nil }
        let precision = sources.reduce(0) { $0 + $1.weight / ($1.sd * $1.sd) }
        let mean = sources.reduce(0) { $0 + $1.weight / ($1.sd * $1.sd) * $1.lowerLimit } / precision
        return (mean, (1 / precision).squareRoot())
    }

    /// Adds, replaces or (with nil) removes the preschool's rule for a garment.
    public mutating func setLowerLimitRule(_ o: Outerwear, from limit: Double?) {
        priorSources.removeAll { $0.kind == .preschool && $0.outerwear == o }
        if let limit {
            priorSources.append(PriorSource(kind: .preschool, outerwear: o, lowerLimit: limit,
                                            sd: preschoolRuleSD, weight: preschoolRuleWeight))
        }
    }

    public init() {}
    public static let `default` = RuleConfig()

    /// The built-in published guidance for Swedish preschool clothing: shell/lined rain gear is used from about
    /// +3…+5 °C on dry days (Utebarn, Test.se, Bergans, Familjeliv; see the paper), so +4 ± 1.5 °C.
    public static let swedishClothingGuides = PriorSource(kind: .guides, outerwear: .linedRainGear,
                                                          lowerLimit: 4, sd: 1.5, weight: 1)

    /// The effective-temperature band in which an outerwear is comfortable (layers adapted).
    public func band(_ o: Outerwear) -> (Double, Double) {
        switch o {
        case .winterOverall: return (-40, winterOverallWarmFrom)
        case .overallRainPants: return (-40, winterOverallWarmFrom - overallRainPantsWarmer)
        case .midseasonOverall: return (midseasonOverallCoolFrom, midseasonOverallWarmFrom)
        case .linedRainGear: return (linedRainGearCoolFrom, linedRainGearWarmFrom)
        case .rainGear: return (unlinedRainGearFrom, unlinedRainGearWarmFrom)
        case .softshell: return (softshellCoolFrom, softshellWarmFrom)
        case .lightJacket: return (lightJacketCoolFrom, lightJacketWarmFrom)
        case .noJacket: return (noJacketCoolFrom, 45)
        }
    }

    /// Signed distance (°C) from the outerwear's comfort band: + too warm, − too cold, 0 inside.
    public func comfortMargin(_ o: Outerwear, effective e: Double) -> Double {
        let (lo, hi) = band(o)
        return e < lo ? e - lo : (e > hi ? e - hi : 0)
    }
}

/// One piece of prior knowledge about a garment's lower comfort limit.
public struct PriorSource: Sendable, Codable, Equatable {
    public enum Kind: String, Sendable, Codable { case guides, preschool, parent, other }
    public var kind: Kind
    public var outerwear: Outerwear
    /// "Comfortable from this effective temperature" (°C).
    public var lowerLimit: Double
    /// How uncertain the source is (°C).
    public var sd: Double
    /// Dependence weight in (0, 1]: 1 for an independent source, less when it likely shares information
    /// with another source (teachers who have read the same guides).
    public var weight: Double

    public init(kind: Kind, outerwear: Outerwear, lowerLimit: Double, sd: Double, weight: Double = 1) {
        self.kind = kind
        self.outerwear = outerwear
        self.lowerLimit = lowerLimit
        self.sd = sd
        self.weight = weight
    }
}
