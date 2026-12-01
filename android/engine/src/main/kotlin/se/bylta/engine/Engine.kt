package se.bylta.engine

import kotlinx.serialization.Serializable
import java.time.Instant
import java.time.ZoneId
import java.util.UUID
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt

@Serializable
enum class DecisionZone {
    /** Rain, sleet or slush → rain gear. */
    wet,
    /** ≤ −2 °C, dry/frozen ground, snow or nothing falling → winter overall. */
    winter,
    /** Weighed by expected discomfort; the other set goes in the bag. */
    inBetween,
    /** Spring/summer/autumn: lighter outerwear weighed. */
    mild;

    val raw: String get() = name
}

@Serializable
data class ChildRecommendation(
    @Serializable(with = UUIDSerializer::class) val childID: UUID,
    val childName: String,
    val zone: DecisionZone,
    val outerwear: Outerwear,
    /** P(this outerwear is good enough): regret within `acceptableRegret`. */
    val confidence: Double,
    val alternative: Outerwear?,
    val packOther: Boolean,
    val changeAtLunchTo: Outerwear?,
    val base: BaseLayer,
    val mid: MidLayer,
    val hat: Hat,
    val mittens: Mittens,
    val boots: Boots,
    val pack: List<PackItem>,
    val outerwearWhy: List<Reason>,
    val layersWhy: List<Reason>,
    val packWhy: List<Reason>,
    val probabilityWetFromAbove: Double,
    val probabilityWetGround: Double,
    val probabilityWet: Double,
    val exposure: DayExposure,
    /** Posterior over outfits: the share of scenarios in which each outerwear is best. */
    val scenarioShares: Map<Outerwear, Double>,
    /** Coldest window as it feels for the kids: wind chill plus raw cold. */
    val feelsLikeForKids: Double = 0.0,
    /** How much colder raw cold made the coldest-feeling window (°C, ≥ 0). */
    val rawColdEffect: Double = 0.0,
    /** P(the backup is clearly better than the choice). */
    val backupNeed: Double,
)

class RecommendationEngine(
    val config: RuleConfig = RuleConfig(),
    /** Posterior-mean outfit shifts (°C) learned by `FamilyModel`. */
    val outfitShifts: Map<Outerwear, Double> = emptyMap(),
    rawnessEffect: Double? = null,
) {
    /** Learned raw-cold effect ρ (°C at full rawness); the prior mean when nothing has been learned. */
    val rawnessEffect: Double = rawnessEffect ?: config.rawnessPriorMean

    companion object {
        val ghNodes = doubleArrayOf(-2.020182870456086, -0.9585724646138185, 0.0, 0.9585724646138185, 2.020182870456086)
        val ghWeights = doubleArrayOf(0.01995324205904591, 0.3936193231522412, 0.9453087204829419, 0.3936193231522412, 0.01995324205904591)
            .map { it / sqrt(Math.PI) }.toDoubleArray()
    }

    fun signals(day: DayInput): DaySignals = SignalAnalyzer(config).analyze(day)

    /** How cold a window feels for the kids: wind chill at child height plus the learned raw-cold effect. */
    fun feelsForKids(w: WindowSignals): Double = w.feelsLike - rawColdEffect(w)

    /** The raw-cold part alone (°C, ≥ 0). */
    fun rawColdEffect(w: WindowSignals): Double = max(0.0, rawnessEffect * (w.rawness ?: 0.0))

    /** Null when the forecast doesn't cover any outdoor window. */
    fun recommend(day: DayInput, child: ChildProfile): ChildRecommendation? = recommend(signals(day), day.date, child)

    private class Scenario(val weight: Double, val theta: Double, val wet: Boolean)

    fun recommend(signals: DaySignals, date: Instant, child: ChildProfile): ChildRecommendation? {
        val ws = signals.windows
        if (ws.isEmpty()) return null

        val pAbove = ws.map { it.probabilityWetFromAbove }
        val pGround = ws.map { child.wetness.calibrate(it.probabilityWetGround) }
        val pWindow = pAbove.indices.map { 1 - (1 - pAbove[it]) * (1 - pGround[it]) }
        val pDay = SignalAnalyzer(config).combineCorrelated(pWindow, 0.5)
        var dryA = 1.0
        for (p in pAbove) dryA *= (1 - p)
        val pAboveDay = 1 - dryA
        var dryG = 1.0
        for (p in pGround) dryG *= (1 - p)
        val pGroundDay = 1 - dryG

        val mu = child.offsetMean
        val forecastSD = max(config.forecastTemperatureSD, ws.mapNotNull { it.temperatureSpread }.maxOrNull() ?: 0.0)
        val sigma = sqrt(sq(child.offsetSD) + sq(forecastSD))
        val rawFeels = ws.map { it.feelsLike - rawnessEffect * (it.rawness ?: 0.0) }
        val feelsMin = rawFeels.min()
        val maxRawness = ws.mapNotNull { it.rawness }.maxOrNull() ?: 0.0
        val eMin = feelsMin + mu
        val owned = Outerwear.entries.filter { child.owns(Garment.Outer(it)) }
        val candidates = (if (owned.isEmpty()) Outerwear.entries.toList() else owned).filter { it != Outerwear.overallRainPants }

        val scenarios = ArrayList<Scenario>()
        for (i in ghNodes.indices) {
            val theta = mu + sqrt(2.0) * sigma * ghNodes[i]
            scenarios.add(Scenario(ghWeights[i] * pDay, theta, true))
            scenarios.add(Scenario(ghWeights[i] * (1 - pDay), theta, false))
        }
        val rate = ws.map { it.precipitationRate }
        val shellMid = config.shellOption(eMin + (outfitShifts[Outerwear.softshell] ?: 0.0)).mid

        fun windowCost(o: Outerwear, i: Int, theta: Double, wet: Boolean): Double {
            val e = rawFeels[i] + theta
            var c = thermalCost(o, e, shellMid)
            if (o == Outerwear.softshell) {
                if (ws[i].ground == GroundState.snowCovered) c += config.shellSnowCost
                if (child.ageYears < config.shellMinimumAge) c += config.shellYoungChildCost
            }
            if (wet && !o.isWaterproof && pDay > 0) {
                val leak = config.leak(o, rate[i], child.overallWaterColumn)
                val soak = config.overallWetFromAboveCost * min(1.0, pAbove[i] / pDay) * leak.above +
                    config.overallWetGroundCost * min(1.0, pGround[i] / pDay) * leak.ground
                c += soak * wetHarm(e)
            }
            return c
        }
        fun dayCost(o: Outerwear, s: Scenario): Double {
            var acc = 0.0
            for (i in ws.indices) acc += windowCost(o, i, s.theta, s.wet)
            return acc
        }
        fun expected(o: Outerwear, windows: List<Int>? = null): Double {
            val idx = windows ?: ws.indices.toList()
            var acc = 0.0
            for (s in scenarios) {
                var w = 0.0
                for (i in idx) w += windowCost(o, i, s.theta, s.wet)
                acc += s.weight * w
            }
            return acc
        }
        val share = LinkedHashMap<Outerwear, Double>()
        for (s in scenarios) {
            val best = candidates.firstMinBy { a, b -> dayCost(a, s) < dayCost(b, s) }!!
            share[best] = (share[best] ?: 0.0) + s.weight
        }
        val expectedCache = candidates.associateWith { expected(it) }
        // Swift's `<` (so −0.0 == 0.0), stable like Swift's sort.
        val ranked = candidates.sortedWith { a, b ->
            val x = expectedCache.getValue(a)
            val y = expectedCache.getValue(b)
            if (x < y) -1 else if (y < x) 1 else 0
        }

        val anyWetGround = ws.any { it.ground.isWet && it.probabilityWetGround >= config.wetGroundRuleFrom }
        val liquidFalling = ws.indices.any { ws[it].probabilityWetFromAbove >= config.wetDecisionThreshold && rate[it] >= config.realRainMMPerHour }
        val warmestAir = ws.maxOf { it.maxTemperature } + mu
        val snowOrNothing = ws.all { it.expectedPrecipitationMM < 0.1 || it.probabilityLiquid < 0.3 }
        val zone: DecisionZone
        var outerwear: Outerwear
        if ((liquidFalling || anyWetGround) && eMin < config.warmRainFrom) {
            zone = DecisionZone.wet
            outerwear = if (eMin >= config.unlinedRainGearFrom) Outerwear.rainGear else Outerwear.linedRainGear
            if (!liquidFalling && child.owns(Garment.Outer(Outerwear.overallRainPants)) &&
                expected(Outerwear.overallRainPants) < expected(outerwear)
            ) outerwear = Outerwear.overallRainPants
        } else if (warmestAir <= config.winterOverallAtOrBelow && pDay <= config.dryDecisionThreshold && snowOrNothing) {
            zone = DecisionZone.winter
            outerwear = Outerwear.winterOverall
        } else if (eMin >= config.mildFrom) {
            zone = DecisionZone.mild
            outerwear = ranked[0]
        } else {
            zone = DecisionZone.inBetween
            outerwear = ranked[0]
        }

        var changeTo: Outerwear? = null
        if (ws.size >= 2) {
            val firstIdx = listOf(0)
            val restIdx = ws.indices.drop(1)
            val bestFirst = candidates.firstMinBy { a, b -> expected(a, firstIdx) < expected(b, firstIdx) }!!
            val bestRest = candidates.firstMinBy { a, b -> expected(a, restIdx) < expected(b, restIdx) }!!
            if (bestFirst != bestRest) {
                val gain = expected(outerwear) - expected(bestFirst, firstIdx) - expected(bestRest, restIdx)
                val morningDry = pWindow[0] < config.dryLayerIfWetAbove && !ws[0].ground.isWet
                if (gain >= config.lunchSwapMinGain && (zone == DecisionZone.inBetween || (zone == DecisionZone.wet && morningDry))) {
                    outerwear = bestFirst
                    changeTo = bestRest
                }
            }
        }

        val outerWhy = ArrayList<Reason>()
        val layersWhy = ArrayList<Reason>()
        val packWhy = ArrayList<Reason>()

        if (!child.owns(Garment.Outer(outerwear))) {
            val fallback = ranked.firstOrNull { child.owns(Garment.Outer(it)) }
            outerWhy.add(Reason.NotOwned(Garment.Outer(outerwear), fallback?.let { Garment.Outer(it) }))
            if (fallback != null) outerwear = fallback
        }
        changeTo?.let { if (!child.owns(Garment.Outer(it))) changeTo = null }

        val chosen = outerwear
        val alternative = changeTo ?: ranked.firstOrNull { o ->
            o.isWaterproof != chosen.isWaterproof && child.owns(Garment.Outer(o)) &&
                (o != Outerwear.rainGear || eMin >= config.unlinedRainGearFrom - 2) &&
                ((o != Outerwear.noJacket && o != Outerwear.lightJacket) || zone == DecisionZone.mild)
        }
        var confidence = 0.0
        var backupNeed = 0.0
        for (s in scenarios) {
            val c = dayCost(outerwear, s)
            val best = candidates.map { dayCost(it, s) }.min()
            if (c - best <= config.acceptableRegret) confidence += s.weight
            if (alternative != null && c - dayCost(alternative, s) > config.acceptableRegret) backupNeed += s.weight
        }
        confidence = min(1.0, confidence)
        backupNeed = min(1 - confidence, backupNeed)
        val warmRainDay = zone == DecisionZone.mild && pDay >= config.wetDecisionThreshold && !outerwear.isWaterproof
        val packOther = alternative != null &&
            ((zone == DecisionZone.inBetween && backupNeed >= config.packOtherBorderlineShare) || changeTo != null || warmRainDay ||
                backupNeed >= config.packOtherScenarioShare)

        val morning = ws.first()
        val afternoon = ws.last()
        for ((i, w) in ws.withIndex()) {
            if (pAbove[i] >= 0.25) outerWhy.add(Reason.WetFromAbove(w.window, pAbove[i], w.expectedPrecipitationMM, w.dominantType))
        }
        ws.firstOrNull {
            it.dominantType == PrecipitationType.wetSnow ||
                (it.probabilityLiquid < 0.6 && it.probabilityLiquid > 0.15 && it.expectedPrecipitationMM >= 0.1)
        }?.let { outerWhy.add(Reason.WetSnow(it.meanTemperature, it.minWetBulb)) }
        for (w in ws) if (w.ground.isWet) {
            outerWhy.add(Reason.WetGround(w.window, w.ground, w.maxTemperature, w.antecedentRainMM, w.antecedentSnowMM))
        }
        if (signals.crossesZero && ws.size >= 2 && afternoon.meanTemperature > morning.meanTemperature) {
            outerWhy.add(Reason.Thaw(morning.minTemperature, afternoon.maxTemperature))
        }
        if (ws.any { it.icy }) outerWhy.add(Reason.Icy)
        if (zone == DecisionZone.winter) {
            outerWhy.add(Reason.ColdAndDry(ws.maxOf { it.maxTemperature }))
            if (ws.any { it.snowOnGround }) outerWhy.add(Reason.SnowOnGround) else outerWhy.add(Reason.FrozenGround(ws.maxOf { it.maxTemperature }))
        }
        val windiest = ws.firstMinBy { a, b -> (a.feelsLike - a.minTemperature) < (b.feelsLike - b.minTemperature) }!!
        val strongWind = ws.any { it.strongWind }
        if (strongWind) outerWhy.add(Reason.WindChill(windiest.minTemperature, windiest.feelsLike))
        if (outerwear == Outerwear.winterOverall && eMin > config.winterOverallWarmFrom + 1) {
            outerWhy.add(Reason.TooWarmForOverall(ws.maxOf { it.maxTemperature }))
        }
        changeTo?.let { outerWhy.add(Reason.ChangeAtLunch(outerwear, it)) }
        if (zone == DecisionZone.inBetween && alternative != null) outerWhy.add(Reason.Uncertain(confidence, alternative))
        val tz = signals.timeZoneIdentifier?.let { runCatching { ZoneId.of(it) }.getOrNull() } ?: ZoneId.systemDefault()
        val sunny = ws.any { it.isSunny(config.sunnyMaxOktas) && it.isUVSeason(tz) }
        if (zone == DecisionZone.mild) {
            if (pDay >= config.wetDecisionThreshold && !outerwear.isWaterproof) {
                outerWhy.add(Reason.WarmRain(ws.maxOf { it.meanTemperature }))
            } else if (pDay < config.dryLayerIfWetAbove) {
                outerWhy.add(Reason.Mild(ws.maxOf { it.maxTemperature }))
            }
        }
        if (maxRawness >= 0.5) {
            ws.firstMaxBy { a, b -> (a.rawness ?: 0.0) < (b.rawness ?: 0.0) }?.let { w ->
                outerWhy.add(Reason.RawCold(w.meanTemperature, w.meanHumidity ?: 90.0, rawnessEffect * maxRawness))
            }
        }
        if (outerwear == Outerwear.winterOverall) {
            val i = ws.indices.filter { pAbove[it] >= 0.3 }.firstMaxBy { a, b -> rate[a] < rate[b] }
            if (i != null && rate[i] < config.realRainMMPerHour) {
                outerWhy.add(Reason.DrizzleInOverall(rate[i], config.leak(Outerwear.winterOverall, rate[i], child.overallWaterColumn).above))
            }
        }
        val windChillMin = ws.minOf { it.feelsLike }
        if (windChillMin <= config.coldShortOutingsAtOrBelow) {
            outerWhy.add(0, Reason.ColdLimit(windChillMin, ColdAdvice.shortOutings))
        } else if (child.ageYears < 3 && windChillMin <= config.coldUnder3IndoorsAtOrBelow) {
            outerWhy.add(0, Reason.ColdLimit(windChillMin, ColdAdvice.indoorsUnder3))
        } else if (windChillMin <= config.coldWatchAtOrBelow) {
            outerWhy.add(0, Reason.ColdLimit(windChillMin, ColdAdvice.watch))
        }
        if (abs(mu) >= 0.5) outerWhy.add(Reason.ChildOffset(mu))
        if (!signals.hasRecentObservations) outerWhy.add(Reason.NoRecentObservations)

        // Layers.
        val base = if (outerwear == Outerwear.linedRainGear || eMin < config.woolBaseBelow) BaseLayer.wool else BaseLayer.none
        if (outerwear == Outerwear.linedRainGear) layersWhy.add(Reason.WoolUnderRainGear)
        var mid = when (outerwear) {
            Outerwear.linedRainGear -> if (eMin < config.linedRainGearThickMidBelow) MidLayer.thickWool else MidLayer.fleece
            Outerwear.winterOverall, Outerwear.overallRainPants ->
                if (eMin < config.overallThickMidBelow) MidLayer.thickWool else if (eMin < config.overallFleeceBelow) MidLayer.fleece else MidLayer.none
            Outerwear.midseasonOverall ->
                if (eMin < config.midseasonOverallCoolFrom) MidLayer.thickWool
                else if (eMin < config.midseasonOverallCoolFrom + 4) MidLayer.fleece else MidLayer.none
            Outerwear.rainGear -> if (eMin < config.unlinedRainGearFleeceBelow) MidLayer.fleece else MidLayer.none
            Outerwear.softshell -> config.shellOption(eMin + (outfitShifts[Outerwear.softshell] ?: 0.0)).mid
            Outerwear.lightJacket -> if (eMin < config.lightJacketCoolFrom + 2) MidLayer.fleece else MidLayer.none
            Outerwear.noJacket -> MidLayer.none
        }
        if (strongWind) {
            mid = mid.warmer
            layersWhy.add(Reason.WindChill(windiest.minTemperature, windiest.feelsLike))
        }
        val snowy = ws.any { it.ground == GroundState.snowCovered }
        val hat = if (eMin < config.thickHatBelow || (strongWind && eMin < config.thinHatBelow)) Hat.thick
        else if (eMin < config.thinHatBelow) Hat.thin
        else if (sunny && eMin >= config.sunHatFrom) Hat.sun
        else Hat.none
        if (hat == Hat.sun) layersWhy.add(Reason.Sun(ws.maxOf { it.maxTemperature }))
        val mittens = if (eMin <= config.woolMittensBelow || (snowy && eMin < 0 && pDay < config.wetDecisionThreshold)) {
            Mittens.woolPlusWaterproof
        } else if (eMin < config.thinGlovesFrom || (eMin < config.mittensBelow && pDay >= config.dryLayerIfWetAbove) ||
            (pDay >= config.wetDecisionThreshold && eMin < config.warmRainFrom)
        ) {
            Mittens.linedWaterproof
        } else if (eMin < config.mittensBelow) {
            Mittens.thin
        } else {
            Mittens.none
        }
        val boots = if (outerwear == Outerwear.winterOverall && (eMin <= config.winterBootsAtOrBelow || snowy) && pGroundDay < 0.5) {
            Boots.winterBoots
        } else if (eMin < config.linedBootsBelow) {
            Boots.linedRubberBoots
        } else if (pGroundDay >= 0.3 || pDay >= config.dryLayerIfWetAbove) {
            Boots.rubberBoots
        } else if (eMin >= config.sandalsFrom) {
            Boots.sandals
        } else if (eMin >= config.sneakersFrom) {
            Boots.sneakers
        } else {
            Boots.rubberBoots
        }
        if (eMin < 0) layersWhy.add(Reason.Cold(eMin))
        val sub = substitute(child, mid, hat, mittens, boots, layersWhy)

        // Pack list.
        val pack = ArrayList<PackItem>()
        if (packOther && alternative != null) { pack.add(PackItem.otherOuterwear); packWhy.add(Reason.PackOther(alternative)) }
        if (sub.mittens != Mittens.none || eMin < config.mittensBelow) { pack.add(PackItem.spareMittens); packWhy.add(Reason.SpareMittens) }
        pack.add(if (eMin < 5) PackItem.spareWoolSocks else PackItem.spareSocks)
        if (pDay >= config.dryLayerIfWetAbove || ws.any { it.ground.isWet }) {
            pack.add(PackItem.dryLayer)
            packWhy.add(Reason.DryLayer(pDay))
        }
        if (pDay >= config.wetDecisionThreshold && eMin < 3) pack.add(PackItem.spareHat)
        if (sunny && eMin >= config.sunHatFrom - 3) pack.add(PackItem.sunscreen)
        if (ws.maxOf { it.feelsLike } + mu >= config.waterBottleFrom) pack.add(PackItem.waterBottle)

        val margin = comfortMargin(outerwear, feelsMin + child.baseOffset)
        val leakWorn = config.leak(outerwear, rate.maxOrNull() ?: 0.0, child.overallWaterColumn)
        val pThrough = if (outerwear.isWaterproof) pDay else 1 - (1 - pAboveDay * leakWorn.above) * (1 - pGroundDay * leakWorn.ground)
        val exposure = DayExposure(
            date = date, outerwear = outerwear, comfortMargin = margin,
            coldestFeelsLike = ws.minOf { it.feelsLike }, warmestTemperature = ws.maxOf { it.maxTemperature },
            probabilityWet = pThrough, rawness = maxRawness,
        )
        val coldest = ws.firstMinBy { a, b -> feelsForKids(a) < feelsForKids(b) }!!
        return ChildRecommendation(
            childID = child.id, childName = child.name, zone = zone, outerwear = outerwear, confidence = confidence,
            alternative = alternative, packOther = packOther, changeAtLunchTo = changeTo,
            base = base, mid = sub.mid, hat = sub.hat, mittens = sub.mittens, boots = sub.boots, pack = pack,
            outerwearWhy = outerWhy, layersWhy = layersWhy, packWhy = packWhy,
            probabilityWetFromAbove = pAboveDay, probabilityWetGround = pGroundDay, probabilityWet = pDay,
            exposure = exposure, scenarioShares = share,
            feelsLikeForKids = feelsForKids(coldest), rawColdEffect = rawColdEffect(coldest),
            backupNeed = backupNeed,
        )
    }

    // MARK: Costs

    /** Thermal discomfort of an outerwear at an effective temperature. `shellMid`: the layer under shell clothing. */
    fun thermalCost(o: Outerwear, effective: Double, shellMid: MidLayer? = null): Double {
        val c = config
        val e = effective + (outfitShifts[o] ?: 0.0)
        return when (o) {
            Outerwear.winterOverall -> max(0.0, e - c.winterOverallWarmFrom) * c.winterOverallWarmCostPerDegree
            Outerwear.overallRainPants ->
                max(0.0, e + c.overallRainPantsWarmer - c.winterOverallWarmFrom) * c.winterOverallWarmCostPerDegree + c.overallRainPantsBulk
            Outerwear.midseasonOverall ->
                max(0.0, c.midseasonOverallCoolFrom - e) * c.coolCostPerDegree + max(0.0, e - c.midseasonOverallWarmFrom) * c.warmCostPerDegree
            Outerwear.linedRainGear -> {
                val cool = max(0.0, min(c.linedRainGearCoolFrom - e, c.linedRainGearCoolFrom - c.linedRainGearColdFrom)) * c.linedRainGearCoolCostPerDegree
                val cold = max(0.0, c.linedRainGearColdFrom - e) * c.linedRainGearColdCostPerDegree
                val warm = max(0.0, e - c.linedRainGearWarmFrom) * c.warmCostPerDegree
                val sweat = max(0.0, e - c.rainGearSweatFrom) * c.linedRainGearSweatPerDegree
                cool + cold + warm + sweat
            }
            Outerwear.rainGear ->
                max(0.0, c.unlinedRainGearFrom - e) * c.unlinedRainGearCoolCostPerDegree +
                    max(0.0, e - c.unlinedRainGearWarmFrom) * c.warmCostPerDegree +
                    max(0.0, e - c.rainGearSweatFrom) * c.rainGearSweatPerDegree
            Outerwear.softshell -> if (shellMid != null) c.shellCost(shellMid, e) else c.shellOption(e).cost
            Outerwear.lightJacket, Outerwear.noJacket -> {
                val (lo, hi) = c.band(o)
                max(0.0, lo - e) * c.coolCostPerDegree + max(0.0, e - hi) * c.warmCostPerDegree
            }
        }
    }

    fun band(o: Outerwear): Pair<Double, Double> = config.band(o)

    /** Getting wet is miserable when it's cold and harmless when it's warm. */
    fun wetHarm(effective: Double): Double {
        val span = config.wetHarmlessFrom - 10
        return min(1.0, max(config.warmWetCostFloor, (config.wetHarmlessFrom - effective) / span))
    }

    fun comfortMargin(o: Outerwear, effective: Double): Double = config.comfortMargin(o, effective)

    data class Substituted(val mid: MidLayer, val hat: Hat, val mittens: Mittens, val boots: Boots)

    fun substitute(child: ChildProfile, mid: MidLayer, hat: Hat, mittens: Mittens, boots: Boots, why: MutableList<Reason>): Substituted {
        fun <T> pick(wanted: T, order: List<T>, g: (T) -> Garment): T {
            if (child.owns(g(wanted))) return wanted
            val using = order.firstOrNull { child.owns(g(it)) }
            why.add(Reason.NotOwned(g(wanted), using?.let(g)))
            return using ?: wanted
        }
        val m = if (mid == MidLayer.none) mid else pick(mid, if (mid == MidLayer.thickWool) listOf(MidLayer.fleece) else listOf(MidLayer.thickWool)) { Garment.Mid(it) }
        val hatOrder = when (hat) {
            Hat.thick -> listOf(Hat.thin)
            Hat.thin -> listOf(Hat.thick)
            Hat.sun, Hat.none -> listOf(Hat.thin)
        }
        val h = if (hat == Hat.none) hat else pick(hat, hatOrder) { Garment.HatG(it) }
        val mittenOrder = when (mittens) {
            Mittens.woolPlusWaterproof -> listOf(Mittens.linedWaterproof)
            Mittens.linedWaterproof -> listOf(Mittens.woolPlusWaterproof, Mittens.thin)
            Mittens.thin, Mittens.none -> listOf(Mittens.linedWaterproof)
        }
        val mt = if (mittens == Mittens.none) mittens else pick(mittens, mittenOrder) { Garment.MittensG(it) }
        val bootOrder = when (boots) {
            Boots.winterBoots -> listOf(Boots.linedRubberBoots, Boots.rubberBoots)
            Boots.linedRubberBoots -> listOf(Boots.winterBoots, Boots.rubberBoots)
            Boots.rubberBoots -> listOf(Boots.linedRubberBoots, Boots.sneakers, Boots.winterBoots)
            Boots.sneakers -> listOf(Boots.rubberBoots, Boots.sandals)
            Boots.sandals -> listOf(Boots.sneakers, Boots.rubberBoots)
        }
        val b = pick(boots, bootOrder) { Garment.BootsG(it) }
        return Substituted(m, h, mt, b)
    }
}
