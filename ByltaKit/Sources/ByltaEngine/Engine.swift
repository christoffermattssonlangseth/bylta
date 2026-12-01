import Foundation

public enum DecisionZone: String, Sendable, Codable {
    case wet          // rain, sleet or slush → rain gear
    case winter       // ≤ −2 °C, dry/frozen ground, snow or nothing falling → winter overall
    case inBetween    // weighed by expected discomfort; the other set always goes in the bag
    case mild         // spring/summer/autumn: lighter outerwear weighed; other set only if needed
}

public struct ChildRecommendation: Sendable, Codable, Equatable {
    public var childID: UUID
    public var childName: String
    public var zone: DecisionZone
    public var outerwear: Outerwear
    /// P(this outerwear is good enough): the posterior weight of the scenarios (offset × forecast error × wet/dry day)
    /// in which its regret against the best outfit is at most `RuleConfig.acceptableRegret`.
    public var confidence: Double
    public var alternative: Outerwear?
    public var packOther: Bool
    /// Set when a lunchtime change of outerwear is clearly better.
    public var changeAtLunchTo: Outerwear?
    public var base: BaseLayer
    public var mid: MidLayer
    public var hat: Hat
    public var mittens: Mittens
    public var boots: Boots
    public var pack: [PackItem]
    public var outerwearWhy: [Reason]
    public var layersWhy: [Reason]
    public var packWhy: [Reason]
    public var probabilityWetFromAbove: Double
    public var probabilityWetGround: Double
    public var probabilityWet: Double
    public var exposure: DayExposure
    /// Posterior over outfits: the share of scenarios in which each outerwear is the best choice.
    public var scenarioShares: [Outerwear: Double]
    /// Coldest window as it feels for the kids: wind chill at child height plus raw cold (before the child's own offset).
    public var feelsLikeForKids: Double = 0
    /// How much colder raw cold made the coldest-feeling window (°C, ≥ 0).
    public var rawColdEffect: Double = 0
    /// P(the backup `alternative` is clearly better than `outerwear` today): the "chance it's needed".
    /// The posterior weight of scenarios where the alternative costs more than `RuleConfig.acceptableRegret` less.
    public var backupNeed: Double
}

public struct RecommendationEngine: Sendable {
    public var config: RuleConfig
    /// Posterior-mean outfit shifts (°C) learned by `FamilyModel`: + the outfit performs warmer than its nominal band.
    public var outfitShifts: [Outerwear: Double]
    /// Learned raw-cold effect ρ (°C at full rawness); the prior mean when nothing has been learned.
    public var rawnessEffect: Double
    public init(config: RuleConfig = .default, outfitShifts: [Outerwear: Double] = [:], rawnessEffect: Double? = nil) {
        self.config = config
        self.outfitShifts = outfitShifts
        self.rawnessEffect = rawnessEffect ?? config.rawnessPriorMean
    }

    /// Gauss–Hermite nodes and weights (5 points) for integrating over a Normal.
    static let ghNodes = [-2.020182870456086, -0.9585724646138185, 0, 0.9585724646138185, 2.020182870456086]
    static let ghWeights = [0.01995324205904591, 0.3936193231522412, 0.9453087204829419, 0.3936193231522412, 0.01995324205904591]
        .map { $0 / Double.pi.squareRoot() }

    public func signals(for day: DayInput) -> DaySignals { SignalAnalyzer(config: config).analyze(day) }

    /// How cold a window feels for the kids: wind chill at child height plus the learned raw-cold effect.
    public func feelsForKids(_ w: WindowSignals) -> Double { w.feelsLike - rawColdEffect(w) }
    /// The raw-cold part alone (°C, ≥ 0).
    public func rawColdEffect(_ w: WindowSignals) -> Double { max(0, rawnessEffect * (w.rawness ?? 0)) }

    /// Nil when the forecast doesn't cover any outdoor window.
    public func recommend(for day: DayInput, child: ChildProfile) -> ChildRecommendation? {
        recommend(signals: signals(for: day), date: day.date, child: child)
    }

    public func recommend(signals: DaySignals, date: Date, child: ChildProfile) -> ChildRecommendation? {
        let ws = signals.windows
        guard !ws.isEmpty else { return nil }

        // Per-child probabilities.
        // The weather says how wet the yard gets; this child's calibration says how wet *they* get.
        let pAbove = ws.map(\.probabilityWetFromAbove)
        let pGround = ws.map { child.wetness.calibrate($0.probabilityWetGround) }
        let pWindow = zip(pAbove, pGround).map { 1 - (1 - $0) * (1 - $1) }
        let pDay = SignalAnalyzer(config: config).combineCorrelated(pWindow, independence: 0.5)
        let pAboveDay = 1 - pAbove.reduce(1) { $0 * (1 - $1) }
        let pGroundDay = 1 - pGround.reduce(1) { $0 * (1 - $1) }

        let mu = child.offsetMean
        // Forecast uncertainty: the larger of the typical error and the sources' disagreement.
        let forecastSD = max(config.forecastTemperatureSD, ws.compactMap(\.temperatureSpread).max() ?? 0)
        let sigma = (pow(child.offsetSD, 2) + pow(forecastSD, 2)).squareRoot()
        // Raw cold: damp, overcast air near zero feels colder than wind chill alone says.
        let rawFeels = ws.map { $0.feelsLike - rawnessEffect * ($0.rawness ?? 0) }
        let feelsMin = rawFeels.min()!
        let maxRawness = ws.compactMap(\.rawness).max() ?? 0
        let eMin = feelsMin + mu
        // Only what the family owns competes; otherwise confidence would be measured against clothes they don't have.
        let owned = Outerwear.allCases.filter { child.owns(.outerwear($0)) }
        // Rain trousers over the overall is the Norwegian answer to wet snow and slush, not an everyday outfit:
        // it only competes on days with clearly wet ground (below).
        let candidates: [Outerwear] = (owned.isEmpty ? Outerwear.allCases : owned).filter { $0 != .overallRainPants }

        // Scenarios: offset/forecast error (Gauss–Hermite) × day wet or dry.
        struct Scenario { var weight: Double; var theta: Double; var wet: Bool }
        var scenarios: [Scenario] = []
        for (x, w) in zip(Self.ghNodes, Self.ghWeights) {
            let theta = mu + 2.0.squareRoot() * sigma * x
            scenarios.append(Scenario(weight: w * pDay, theta: theta, wet: true))
            scenarios.append(Scenario(weight: w * (1 - pDay), theta: theta, wet: false))
        }
        // The layer under shell clothing is put on in the morning from what we believe, not re-chosen per scenario;
        // otherwise shells would look like free insurance against every uncertainty.
        let rate = ws.map(\.precipitationRate)
        let shellMid = config.shellOption(effective: eMin + (outfitShifts[.softshell] ?? 0)).mid
        func windowCost(_ o: Outerwear, _ i: Int, theta: Double, wet: Bool) -> Double {
            let e = rawFeels[i] + theta
            var c = thermalCost(o, effective: e, shellMid: shellMid)
            if o == .softshell {
                // Snow gets in at the waist when children sit in it, and the youngest are better off in an overall.
                if ws[i].ground == .snowCovered { c += config.shellSnowCost }
                if child.ageYears < config.shellMinimumAge { c += config.shellYoungChildCost }
            }
            if wet && !o.isWaterproof && pDay > 0 {
                let leak = config.leak(o, mmPerHour: rate[i], waterColumn: child.overallWaterColumn)
                let soak = config.overallWetFromAboveCost * min(1, pAbove[i] / pDay) * leak.above
                    + config.overallWetGroundCost * min(1, pGround[i] / pDay) * leak.ground
                c += soak * wetHarm(effective: e)
            }
            return c
        }
        func dayCost(_ o: Outerwear, _ s: Scenario) -> Double {
            ws.indices.reduce(0) { $0 + windowCost(o, $1, theta: s.theta, wet: s.wet) }
        }
        func expected(_ o: Outerwear, windows: [Int]? = nil) -> Double {
            scenarios.reduce(0) { acc, s in
                acc + s.weight * (windows ?? Array(ws.indices)).reduce(0) { $0 + windowCost(o, $1, theta: s.theta, wet: s.wet) }
            }
        }
        var share: [Outerwear: Double] = [:]
        for s in scenarios {
            let best = candidates.min { dayCost($0, s) < dayCost($1, s) }!
            share[best, default: 0] += s.weight
        }
        let ranked = candidates.sorted { expected($0) < expected($1) }

        // The explicit rules come first; expected cost decides in between.
        // Clearly wet ground only; a damp yard is weighed by the overall's ground leak in the expected cost.
        let anyWetGround = ws.contains { $0.ground.isWet && $0.probabilityWetGround >= config.wetGroundRuleFrom }
        // Real rain only: drizzle that a winter overall shrugs off is left to the expected-cost decision.
        let liquidFalling = ws.indices.contains { ws[$0].probabilityWetFromAbove >= config.wetDecisionThreshold && rate[$0] >= config.realRainMMPerHour }
        let warmestAir = ws.map(\.maxTemperature).max()! + mu
        let snowOrNothing = ws.allSatisfy { $0.expectedPrecipitationMM < 0.1 || $0.probabilityLiquid < 0.3 }
        let zone: DecisionZone
        var outerwear: Outerwear
        if (liquidFalling || anyWetGround) && eMin < config.warmRainFrom {
            zone = .wet
            outerwear = eMin >= config.unlinedRainGearFrom ? .rainGear : .linedRainGear
            // Wet underfoot but not real rain from above: rain trousers over the overall keep the seat dry
            // and stay warm (Norwegian preschools); the expected cost decides between that and rain gear.
            if !liquidFalling, child.owns(.outerwear(.overallRainPants)), expected(.overallRainPants) < expected(outerwear) {
                outerwear = .overallRainPants
            }
        } else if warmestAir <= config.winterOverallAtOrBelow, pDay <= config.dryDecisionThreshold, snowOrNothing {
            zone = .winter
            outerwear = .winterOverall
        } else if eMin >= config.mildFrom {
            zone = .mild
            outerwear = ranked[0]
        } else {
            zone = .inBetween
            outerwear = ranked[0]
        }

        // Is a lunchtime change clearly better?
        var changeTo: Outerwear?
        if ws.count >= 2 {
            let firstIdx = [0], restIdx = Array(ws.indices.dropFirst())
            let bestFirst = candidates.min { expected($0, windows: firstIdx) < expected($1, windows: firstIdx) }!
            let bestRest = candidates.min { expected($0, windows: restIdx) < expected($1, windows: restIdx) }!
            if bestFirst != bestRest {
                let gain = expected(outerwear) - expected(bestFirst, windows: firstIdx) - expected(bestRest, windows: restIdx)
                // Allowed when undecided, or when it's wet but the morning itself is dry.
                let morningDry = pWindow[0] < config.dryLayerIfWetAbove && !ws[0].ground.isWet
                if gain >= config.lunchSwapMinGain && (zone == .inBetween || (zone == .wet && morningDry)) {
                    outerwear = bestFirst
                    changeTo = bestRest
                }
            }
        }

        var outerWhy: [Reason] = []
        var layersWhy: [Reason] = []
        var packWhy: [Reason] = []

        // Owned clothes: fall back to the cheapest owned alternative.
        if !child.owns(.outerwear(outerwear)) {
            let fallback = ranked.first { child.owns(.outerwear($0)) }
            outerWhy.append(.notOwned(wanted: .outerwear(outerwear), using: fallback.map { .outerwear($0) }))
            if let fallback { outerwear = fallback }
        }
        if let c = changeTo, !child.owns(.outerwear(c)) { changeTo = nil }

        // "The other set" means the other *kind*: waterproof vs winter overall.
        let alternative = changeTo ?? ranked.first { o in
            o.isWaterproof != outerwear.isWaterproof && child.owns(.outerwear(o))
                && (o != .rainGear || eMin >= config.unlinedRainGearFrom - 2)
                && (o != .noJacket && o != .lightJacket || zone == .mild)
        }
        // Confidence: P(the final choice is good enough), i.e. its regret against the
        // best outfit in hindsight is within `acceptableRegret`.
        // Backup need: P(the alternative is clearly better), i.e. it beats the choice by more than that.
        // The events are disjoint: if the alternative wins by > ε, the choice's regret is > ε.
        var confidence = 0.0
        var backupNeed = 0.0
        for s in scenarios {
            let chosen = dayCost(outerwear, s)
            let best = candidates.map { dayCost($0, s) }.min()!
            if chosen - best <= config.acceptableRegret { confidence += s.weight }
            if let alt = alternative, chosen - dayCost(alt, s) > config.acceptableRegret { backupNeed += s.weight }
        }
        // The quadrature weights sum to 1 only up to rounding.
        confidence = min(1, confidence)
        backupNeed = min(1 - confidence, backupNeed)
        let warmRainDay = zone == .mild && pDay >= config.wetDecisionThreshold && !outerwear.isWaterproof
        // Borderline days pack the other set unless the model is all but certain; other days only when it's a real contender.
        let packOther = alternative != nil
            && ((zone == .inBetween && backupNeed >= config.packOtherBorderlineShare) || changeTo != nil || warmRainDay
                || backupNeed >= config.packOtherScenarioShare)

        // Why: outerwear.
        let morning = ws.first!, afternoon = ws.last!
        for (i, w) in ws.enumerated() where pAbove[i] >= 0.25 {
            outerWhy.append(.wetFromAbove(window: w.window, probability: pAbove[i], millimetres: w.expectedPrecipitationMM, type: w.dominantType))
        }
        if let w = ws.first(where: { $0.dominantType == .wetSnow || ($0.probabilityLiquid < 0.6 && $0.probabilityLiquid > 0.15 && $0.expectedPrecipitationMM >= 0.1) }) {
            outerWhy.append(.wetSnow(temperature: w.meanTemperature, wetBulb: w.minWetBulb))
        }
        for w in ws where w.ground.isWet {
            outerWhy.append(.wetGround(window: w.window, state: w.ground, maxTemperature: w.maxTemperature,
                                       recentRainMM: w.antecedentRainMM, recentSnowMM: w.antecedentSnowMM))
        }
        if signals.crossesZero && ws.count >= 2 && afternoon.meanTemperature > morning.meanTemperature {
            outerWhy.append(.thaw(from: morning.minTemperature, to: afternoon.maxTemperature))
        }
        if ws.contains(where: \.icy) { outerWhy.append(.icy) }
        if zone == .winter {
            outerWhy.append(.coldAndDry(maxTemperature: ws.map(\.maxTemperature).max()!))
            if ws.contains(where: \.snowOnGround) { outerWhy.append(.snowOnGround) } else { outerWhy.append(.frozenGround(maxTemperature: ws.map(\.maxTemperature).max()!)) }
        }
        let windiest = ws.min { ($0.feelsLike - $0.minTemperature) < ($1.feelsLike - $1.minTemperature) }!
        let strongWind = ws.contains(where: \.strongWind)
        if strongWind { outerWhy.append(.windChill(air: windiest.minTemperature, feelsLike: windiest.feelsLike)) }
        if outerwear == .winterOverall && eMin > config.winterOverallWarmFrom + 1 {
            outerWhy.append(.tooWarmForOverall(temperature: ws.map(\.maxTemperature).max()!))
        }
        if let c = changeTo { outerWhy.append(.changeAtLunch(from: outerwear, to: c)) }
        if zone == .inBetween, let alt = alternative { outerWhy.append(.uncertain(confidence: confidence, alternative: alt)) }
        let tz = signals.timeZoneIdentifier.flatMap(TimeZone.init(identifier:)) ?? .current
        let sunny = ws.contains { $0.isSunny(maxOktas: config.sunnyMaxOktas) && $0.isUVSeason(in: tz) }
        if zone == .mild {
            if pDay >= config.wetDecisionThreshold, !outerwear.isWaterproof {
                outerWhy.append(.warmRain(temperature: ws.map(\.meanTemperature).max()!))
            } else if pDay < config.dryLayerIfWetAbove {
                outerWhy.append(.mild(maxTemperature: ws.map(\.maxTemperature).max()!))
            }
        }
        if maxRawness >= 0.5, let w = ws.max(by: { ($0.rawness ?? 0) < ($1.rawness ?? 0) }) {
            outerWhy.append(.rawCold(temperature: w.meanTemperature, humidity: w.meanHumidity ?? 90,
                                     feelsColderBy: rawnessEffect * maxRawness))
        }
        if outerwear == .winterOverall, let i = ws.indices.filter({ pAbove[$0] >= 0.3 }).max(by: { rate[$0] < rate[$1] }),
           rate[i] < config.realRainMMPerHour {
            outerWhy.append(.drizzleInOverall(mmPerHour: rate[i],
                                              leak: config.leak(.winterOverall, mmPerHour: rate[i], waterColumn: child.overallWaterColumn).above))
        }
        // Norwegian outdoor-time guidance uses the wind-chill temperature itself (not raw cold or the child's offset).
        let windChillMin = ws.map(\.feelsLike).min()!
        if windChillMin <= config.coldShortOutingsAtOrBelow {
            outerWhy.insert(.coldLimit(effective: windChillMin, advice: .shortOutings), at: 0)
        } else if child.ageYears < 3 && windChillMin <= config.coldUnder3IndoorsAtOrBelow {
            outerWhy.insert(.coldLimit(effective: windChillMin, advice: .indoorsUnder3), at: 0)
        } else if windChillMin <= config.coldWatchAtOrBelow {
            outerWhy.insert(.coldLimit(effective: windChillMin, advice: .watch), at: 0)
        }
        if abs(mu) >= 0.5 { outerWhy.append(.childOffset(offset: mu)) }
        if !signals.hasRecentObservations { outerWhy.append(.noRecentObservations) }

        // Layers.
        let base: BaseLayer = (outerwear == .linedRainGear || eMin < config.woolBaseBelow) ? .wool : .none
        if outerwear == .linedRainGear { layersWhy.append(.woolUnderRainGear) }
        var mid: MidLayer
        switch outerwear {
        case .linedRainGear: mid = eMin < config.linedRainGearThickMidBelow ? .thickWool : .fleece
        case .winterOverall, .overallRainPants:
            mid = eMin < config.overallThickMidBelow ? .thickWool : (eMin < config.overallFleeceBelow ? .fleece : .none)
        case .midseasonOverall:
            mid = eMin < config.midseasonOverallCoolFrom ? .thickWool : (eMin < config.midseasonOverallCoolFrom + 4 ? .fleece : .none)
        case .rainGear: mid = eMin < config.unlinedRainGearFleeceBelow ? .fleece : .none
        case .softshell: mid = config.shellOption(effective: eMin + (outfitShifts[.softshell] ?? 0)).mid
        case .lightJacket: mid = eMin < config.lightJacketCoolFrom + 2 ? .fleece : .none
        case .noJacket: mid = .none
        }
        if strongWind {
            mid = mid.warmer
            layersWhy.append(.windChill(air: windiest.minTemperature, feelsLike: windiest.feelsLike))
        }
        let snowy = ws.contains { $0.ground == .snowCovered }
        let hat: Hat
        if eMin < config.thickHatBelow || (strongWind && eMin < config.thinHatBelow) { hat = .thick }
        else if eMin < config.thinHatBelow { hat = .thin }
        else if sunny && eMin >= config.sunHatFrom { hat = .sun }
        else { hat = .none }
        if hat == .sun { layersWhy.append(.sun(temperature: ws.map(\.maxTemperature).max()!)) }
        let mittens: Mittens
        if eMin <= config.woolMittensBelow || (snowy && eMin < 0 && pDay < config.wetDecisionThreshold) {
            mittens = .woolPlusWaterproof
        } else if eMin < config.thinGlovesFrom || (eMin < config.mittensBelow && pDay >= config.dryLayerIfWetAbove)
                    || (pDay >= config.wetDecisionThreshold && eMin < config.warmRainFrom) {
            mittens = .linedWaterproof
        } else if eMin < config.mittensBelow {
            mittens = .thin
        } else {
            mittens = .none
        }
        let boots: Boots
        if outerwear == .winterOverall && (eMin <= config.winterBootsAtOrBelow || snowy) && pGroundDay < 0.5 {
            boots = .winterBoots
        } else if eMin < config.linedBootsBelow {
            boots = .linedRubberBoots
        } else if pGroundDay >= 0.3 || pDay >= config.dryLayerIfWetAbove {
            boots = .rubberBoots
        } else if eMin >= config.sandalsFrom {
            boots = .sandals
        } else if eMin >= config.sneakersFrom {
            boots = .sneakers
        } else {
            boots = .rubberBoots
        }
        if eMin < 0 { layersWhy.append(.cold(feelsLike: eMin)) }
        let (fMid, fHat, fMittens, fBoots) = substitute(child: child, mid: mid, hat: hat, mittens: mittens, boots: boots, why: &layersWhy)

        // Pack list.
        var pack: [PackItem] = []
        if packOther, let alt = alternative { pack.append(.otherOuterwear); packWhy.append(.packOther(alt)) }
        if fMittens != .none || eMin < config.mittensBelow { pack.append(.spareMittens); packWhy.append(.spareMittens) }
        pack.append(eMin < 5 ? .spareWoolSocks : .spareSocks)
        if pDay >= config.dryLayerIfWetAbove || ws.contains(where: { $0.ground.isWet }) {
            pack.append(.dryLayer)
            packWhy.append(.dryLayer(probability: pDay))
        }
        if pDay >= config.wetDecisionThreshold && eMin < 3 { pack.append(.spareHat) }
        if sunny && eMin >= config.sunHatFrom - 3 { pack.append(.sunscreen) }
        if ws.map(\.feelsLike).max()! + mu >= config.waterBottleFrom { pack.append(.waterBottle) }

        let margin = comfortMargin(outerwear, effective: feelsMin + child.baseOffset)
        // Store wind chill and rawness separately, so learning can tell the two apart.
        // What the wetness calibration learns from: the chance the child gets wet *through* what they wore,
        // so a 💧 in a good overall on a drizzly day counts for more than one in a downpour.
        let leakWorn = config.leak(outerwear, mmPerHour: rate.max() ?? 0, waterColumn: child.overallWaterColumn)
        let pThrough = outerwear.isWaterproof ? pDay : 1 - (1 - pAboveDay * leakWorn.above) * (1 - pGroundDay * leakWorn.ground)
        let exposure = DayExposure(date: date, outerwear: outerwear, comfortMargin: margin,
                                   coldestFeelsLike: ws.map(\.feelsLike).min()!, warmestTemperature: ws.map(\.maxTemperature).max()!,
                                   probabilityWet: pThrough, rawness: maxRawness)

        let coldest = ws.min { feelsForKids($0) < feelsForKids($1) }!
        var result = ChildRecommendation(
            childID: child.id, childName: child.name, zone: zone, outerwear: outerwear, confidence: confidence,
            alternative: alternative, packOther: packOther, changeAtLunchTo: changeTo,
            base: base, mid: fMid, hat: fHat, mittens: fMittens, boots: fBoots, pack: pack,
            outerwearWhy: outerWhy, layersWhy: layersWhy, packWhy: packWhy,
            probabilityWetFromAbove: pAboveDay, probabilityWetGround: pGroundDay, probabilityWet: pDay,
            exposure: exposure, scenarioShares: share,
            backupNeed: backupNeed)
        result.feelsLikeForKids = feelsForKids(coldest)
        result.rawColdEffect = rawColdEffect(coldest)
        return result
    }

    // MARK: Costs

    /// Thermal discomfort (points) of an outerwear at an effective temperature, layers adapted.
    /// The family's learned outfit shift moves the whole curve (a warmer-than-assumed overall is comfortable colder).
    /// `shellMid`: the middle layer chosen under shell clothing (chosen in the morning, from the belief);
    /// nil picks the best one for `eIn`, which is only right when the temperature is known.
    func thermalCost(_ o: Outerwear, effective eIn: Double, shellMid: MidLayer? = nil) -> Double {
        let c = config
        let e = eIn + (outfitShifts[o] ?? 0)
        switch o {
        case .winterOverall:
            return max(0, e - c.winterOverallWarmFrom) * c.winterOverallWarmCostPerDegree
        case .overallRainPants:
            return max(0, e + c.overallRainPantsWarmer - c.winterOverallWarmFrom) * c.winterOverallWarmCostPerDegree
                + c.overallRainPantsBulk
        case .midseasonOverall:
            return max(0, c.midseasonOverallCoolFrom - e) * c.coolCostPerDegree
                + max(0, e - c.midseasonOverallWarmFrom) * c.warmCostPerDegree
        case .linedRainGear:
            let cool = max(0, min(c.linedRainGearCoolFrom - e, c.linedRainGearCoolFrom - c.linedRainGearColdFrom)) * c.linedRainGearCoolCostPerDegree
            let cold = max(0, c.linedRainGearColdFrom - e) * c.linedRainGearColdCostPerDegree
            let warm = max(0, e - c.linedRainGearWarmFrom) * c.warmCostPerDegree
            let sweat = max(0, e - c.rainGearSweatFrom) * c.linedRainGearSweatPerDegree
            return cool + cold + warm + sweat
        case .rainGear:
            return max(0, c.unlinedRainGearFrom - e) * c.unlinedRainGearCoolCostPerDegree
                + max(0, e - c.unlinedRainGearWarmFrom) * c.warmCostPerDegree
                + max(0, e - c.rainGearSweatFrom) * c.rainGearSweatPerDegree
        case .softshell:
            // Breathable, so no sweat cost; as warm as the middle layer under it.
            return shellMid.map { c.shellCost(mid: $0, effective: e) } ?? c.shellOption(effective: e).cost
        case .lightJacket, .noJacket:
            let (lo, hi) = band(o)
            return max(0, lo - e) * c.coolCostPerDegree + max(0, e - hi) * c.warmCostPerDegree
        }
    }

    func band(_ o: Outerwear) -> (Double, Double) { config.band(o) }

    /// Getting wet is miserable when it's cold and harmless when it's warm.
    func wetHarm(effective e: Double) -> Double {
        let span = config.wetHarmlessFrom - 10
        return min(1, max(config.warmWetCostFloor, (config.wetHarmlessFrom - e) / span))
    }

    /// Signed distance (°C) from the outerwear's comfort band: + too warm, − too cold.
    func comfortMargin(_ o: Outerwear, effective e: Double) -> Double { config.comfortMargin(o, effective: e) }

    func substitute(child: ChildProfile, mid: MidLayer, hat: Hat, mittens: Mittens, boots: Boots,
                    why: inout [Reason]) -> (MidLayer, Hat, Mittens, Boots) {
        func pick<T>(_ wanted: T, _ order: [T], _ g: (T) -> Garment) -> T {
            if child.owns(g(wanted)) { return wanted }
            let using = order.first { child.owns(g($0)) }
            why.append(.notOwned(wanted: g(wanted), using: using.map(g)))
            return using ?? wanted
        }
        let m = mid == .none ? mid : pick(mid, mid == .thickWool ? [.fleece] : [.thickWool], { .mid($0) })
        let hatOrder: [Hat] = switch hat {
        case .thick: [.thin]
        case .thin: [.thick]
        case .sun, .none: [.thin]
        }
        let h = hat == .none ? hat : pick(hat, hatOrder, { .hat($0) })
        let mittenOrder: [Mittens] = switch mittens {
        case .woolPlusWaterproof: [.linedWaterproof]
        case .linedWaterproof: [.woolPlusWaterproof, .thin]
        case .thin, .none: [.linedWaterproof]
        }
        let mt = mittens == .none ? mittens : pick(mittens, mittenOrder, { .mittens($0) })
        let bootOrder: [Boots] = switch boots {
        case .winterBoots: [.linedRubberBoots, .rubberBoots]
        case .linedRubberBoots: [.winterBoots, .rubberBoots]
        case .rubberBoots: [.linedRubberBoots, .sneakers, .winterBoots]
        case .sneakers: [.rubberBoots, .sandals]
        case .sandals: [.sneakers, .rubberBoots]
        }
        let b = pick(boots, bootOrder, { .boots($0) })
        return (m, h, mt, b)
    }
}
