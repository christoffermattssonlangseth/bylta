package se.bylta.engine

import kotlinx.serialization.Serializable
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt

/** Every tunable threshold in one place. Temperatures are "effective" °C. Mirrors ByltaKit's RuleConfig. */
@Serializable
data class RuleConfig(
    // Phase
    var wetBulbRainCenter: Double = 0.6,
    var wetBulbRainScale: Double = 0.4,
    var smhiPhaseWeight: Double = 0.7,
    var wetBulbPhaseWeight: Double = 0.6,
    var wetSnowWetting: Double = 0.6,
    var drySnowWetting: Double = 0.1,
    var wetSnowAbove: Double = -0.5,
    // How wet
    var soakingScaleMM: Double = 0.5,
    var hourIndependence: Double = 0.3,
    // Ground
    var groundBaseLogOdds: Double = -2.0,
    var groundPerMMRain: Double = 0.8,
    var groundRainCapMM: Double = 5.0,
    var groundSnowMeltBoost: Double = 2.5,
    var groundThawBoost: Double = 0.8,
    var groundPuddleBoost: Double = 3.0,
    var groundFrozenPenalty: Double = -4.0,
    var groundNearZeroPenalty: Double = -1.5,
    var snowCoverFromRecentMM: Double = 2.0,
    // Wind and forecast uncertainty
    var windHeightFactor: Double = 0.7,
    var strongWindChillDelta: Double = 4.0,
    var forecastTemperatureSD: Double = 1.0,
    // Zones
    var winterOverallAtOrBelow: Double = -2.0,
    var wetDecisionThreshold: Double = 0.5,
    var dryDecisionThreshold: Double = 0.2,
    var unlinedRainGearFrom: Double = 6.0,
    // Comfort costs
    var winterOverallWarmFrom: Double = 3.0,
    var winterOverallWarmCostPerDegree: Double = 0.6,
    var linedRainGearCoolFrom: Double = 3.0,
    var linedRainGearCoolCostPerDegree: Double = 0.6,
    var linedRainGearColdFrom: Double = -5.0,
    var linedRainGearColdCostPerDegree: Double = 1.5,
    var linedRainGearWarmFrom: Double = 10.0,
    var unlinedRainGearCoolCostPerDegree: Double = 0.8,
    var warmCostPerDegree: Double = 0.4,
    var overallWetFromAboveCost: Double = 5.0,
    var realRainMMPerHour: Double = 0.5,
    var wetGroundRuleFrom: Double = 0.75,
    var overallLeakScaleMMPerHour: Double = 1.16,
    var overallGroundLeak: Double = 0.7,
    var overallReferenceWaterColumn: Double = 10_000.0,
    var overallWetGroundCost: Double = 4.0,
    var acceptableRegret: Double = 0.5,
    var packOtherScenarioShare: Double = 0.25,
    var packOtherBorderlineShare: Double = 0.05,
    var lunchSwapMinGain: Double = 1.0,
    // Seasons
    var mildFrom: Double = 5.0,
    var warmRainFrom: Double = 16.0,
    var unlinedRainGearWarmFrom: Double = 18.0,
    var shellLayers: List<ShellLayer> = listOf(
        ShellLayer(MidLayer.fleece, 5.0, 15.0, 0.0),
        ShellLayer(MidLayer.thickWool, 0.0, 10.0, 0.1),
        ShellLayer(MidLayer.insulated, -10.0, 3.0, 0.3),
    ),
    var shellSnowCost: Double = 0.6,
    var shellMinimumAge: Int = 4,
    var shellYoungChildCost: Double = 0.4,
    var lightJacketCoolFrom: Double = 12.0,
    var lightJacketWarmFrom: Double = 21.0,
    var noJacketCoolFrom: Double = 18.0,
    var rainGearSweatFrom: Double = 4.0,
    var rainGearSweatPerDegree: Double = 0.08,
    var linedRainGearSweatPerDegree: Double = 0.12,
    var coolCostPerDegree: Double = 0.7,
    var wetHarmlessFrom: Double = 22.0,
    var warmWetCostFloor: Double = 0.25,
    var sunnyMaxOktas: Double = 3.0,
    var sunHatFrom: Double = 15.0,
    var thinGlovesFrom: Double = 3.0,
    var sneakersFrom: Double = 8.0,
    var sandalsFrom: Double = 20.0,
    var waterBottleFrom: Double = 22.0,
    // Layers and accessories
    var woolBaseBelow: Double = 10.0,
    var overallFleeceBelow: Double = -8.0,
    var overallThickMidBelow: Double = -15.0,
    var linedRainGearThickMidBelow: Double = 1.0,
    var unlinedRainGearFleeceBelow: Double = 8.0,
    var thickHatBelow: Double = -2.0,
    var thinHatBelow: Double = 10.0,
    var coldWatchAtOrBelow: Double = -10.0,
    var coldUnder3IndoorsAtOrBelow: Double = -10.0,
    var coldShortOutingsAtOrBelow: Double = -15.0,
    var woolMittensBelow: Double = -6.0,
    var mittensBelow: Double = 10.0,
    var winterBootsAtOrBelow: Double = -5.0,
    var linedBootsBelow: Double = 4.0,
    var dryLayerIfWetAbove: Double = 0.3,
    // Raw cold
    var rawnessPriorMean: Double = 1.5,
    var rawnessPriorSD: Double = 1.0,
    // Learning
    var offsetPriorSD: Double = 1.5,
    var feedbackTau: Double = 1.5,
    var peerNoise: Double = 2.0,
    var peerWeight: Double = 0.5,
    var familyShiftSD: Double = 1.0,
    var individualSD: Double = 1.12,
    var outfitShiftSD: Double = 1.0,
    var midseasonOverallCoolFrom: Double = 0.0,
    var midseasonOverallWarmFrom: Double = 10.0,
    var midseasonOverallPriorSD: Double = 2.0,
    var overallRainPantsWarmer: Double = 0.5,
    var overallRainPantsBulk: Double = 0.5,
    var overallRainPantsGroundLeak: Double = 0.1,
    var priorSources: List<PriorSource> = emptyList(),
    var preschoolRuleSD: Double = 0.75,
    var preschoolRuleWeight: Double = 0.7,
) {
    @Serializable
    data class ShellLayer(val mid: MidLayer, val from: Double, val to: Double, val bulk: Double)

    data class Leak(val above: Double, val ground: Double)

    /** How much of the wet gets through a garment, from above (at `mmPerHour`) and from ground contact. */
    fun leak(o: Outerwear, mmPerHour: Double, waterColumn: Double?): Leak {
        if (o != Outerwear.winterOverall && o != Outerwear.overallRainPants && o != Outerwear.midseasonOverall)
            return Leak(o.wetExposure, o.wetExposure)
        val m = min(2.0, max(0.4, overallReferenceWaterColumn / max(1000.0, waterColumn ?: overallReferenceWaterColumn)))
        val above = min(1.0, (1 - exp(-max(0.0, mmPerHour) / overallLeakScaleMMPerHour)) * m)
        val ground = if (o == Outerwear.overallRainPants) overallRainPantsGroundLeak else min(1.0, overallGroundLeak * sqrt(m))
        return Leak(above, ground)
    }

    val softshellCoolFrom: Double get() = shellLayers.minOfOrNull { it.from } ?: 5.0
    val softshellWarmFrom: Double get() = shellLayers.maxOfOrNull { it.to } ?: 15.0

    /** Cost of shell clothing worn over a given middle layer at effective temperature e. */
    fun shellCost(mid: MidLayer, effective: Double): Double {
        val l = shellLayers.firstOrNull { it.mid == mid } ?: shellLayers.firstOrNull() ?: return 0.0
        val e = effective
        return max(0.0, l.from - e) * coolCostPerDegree + max(0.0, e - l.to) * warmCostPerDegree + l.bulk
    }

    data class ShellOption(val mid: MidLayer, val cost: Double)

    /** The best middle layer under shell clothing at effective temperature e, and its cost. */
    fun shellOption(effective: Double): ShellOption {
        val e = effective
        return shellLayers.map { l ->
            ShellOption(l.mid, max(0.0, l.from - e) * coolCostPerDegree + max(0.0, e - l.to) * warmCostPerDegree + l.bulk)
        }.firstMinBy { a, b -> a.cost < b.cost } ?: ShellOption(MidLayer.fleece, 0.0)
    }

    /** How raw a window is, from 0 to 1. */
    fun rawness(temperature: Double, humidity: Double?, cloudOktas: Double?): Double {
        val rh = humidity ?: return 0.0
        val t = temperature
        val temp = if (t < -3 || t > 7) 0.0 else if (t < -1) (t + 3) / 2 else if (t > 5) (7 - t) / 2 else 1.0
        val humid = min(1.0, max(0.0, (rh - 75) / 20))
        val overcast = cloudOktas?.let { min(1.0, max(0.0, (it - 4) / 4)) } ?: 0.5
        return temp * humid * (0.5 + 0.5 * overcast)
    }

    /** Prior mean of a child's offset θ by age (the youngest run colder). */
    fun agePriorMean(ageYears: Int): Double = if (ageYears <= 1) -1.0 else if (ageYears == 2) -0.5 else 0.0

    data class Normal(val mean: Double, val sd: Double)

    /** The prior on a garment's shift β_o, from all prior sources by precision weighting. */
    fun outfitPrior(o: Outerwear): Normal {
        val c = combinedLowerLimit(o)
            ?: return Normal(0.0, if (o == Outerwear.midseasonOverall) midseasonOverallPriorSD else outfitShiftSD)
        return Normal(band(o).first - c.mean, c.sd)
    }

    fun combinedLowerLimit(o: Outerwear): Normal? {
        val sources = priorSources.filter { it.outerwear == o }
        if (sources.isEmpty()) return null
        var precision = 0.0
        for (s in sources) precision += s.weight / (s.sd * s.sd)
        var mean = 0.0
        for (s in sources) mean += s.weight / (s.sd * s.sd) * s.lowerLimit
        mean /= precision
        return Normal(mean, sqrt(1 / precision))
    }

    /** Adds, replaces or (with null) removes the preschool's rule for a garment. */
    fun setLowerLimitRule(o: Outerwear, from: Double?) {
        val kept = priorSources.filterNot { it.kind == PriorSource.Kind.preschool && it.outerwear == o }
        priorSources = if (from != null) kept + PriorSource(PriorSource.Kind.preschool, o, from, preschoolRuleSD, preschoolRuleWeight) else kept
    }

    /** The effective-temperature band in which an outerwear is comfortable. */
    fun band(o: Outerwear): Pair<Double, Double> = when (o) {
        Outerwear.winterOverall -> -40.0 to winterOverallWarmFrom
        Outerwear.overallRainPants -> -40.0 to (winterOverallWarmFrom - overallRainPantsWarmer)
        Outerwear.midseasonOverall -> midseasonOverallCoolFrom to midseasonOverallWarmFrom
        Outerwear.linedRainGear -> linedRainGearCoolFrom to linedRainGearWarmFrom
        Outerwear.rainGear -> unlinedRainGearFrom to unlinedRainGearWarmFrom
        Outerwear.softshell -> softshellCoolFrom to softshellWarmFrom
        Outerwear.lightJacket -> lightJacketCoolFrom to lightJacketWarmFrom
        Outerwear.noJacket -> noJacketCoolFrom to 45.0
    }

    /** Signed distance (°C) from the outerwear's comfort band: + too warm, − too cold, 0 inside. */
    fun comfortMargin(o: Outerwear, effective: Double): Double {
        val (lo, hi) = band(o)
        val e = effective
        return if (e < lo) e - lo else if (e > hi) e - hi else 0.0
    }

    companion object {
        val default: RuleConfig get() = RuleConfig()

        /** Swedish preschool clothing guides: lined rain gear from about +4 ± 1.5 °C on dry days. */
        val swedishClothingGuides = PriorSource(PriorSource.Kind.guides, Outerwear.linedRainGear, 4.0, 1.5, 1.0)
    }
}

/** One piece of prior knowledge about a garment's lower comfort limit. */
@Serializable
data class PriorSource(
    val kind: Kind,
    val outerwear: Outerwear,
    /** "Comfortable from this effective temperature" (°C). */
    val lowerLimit: Double,
    val sd: Double,
    val weight: Double = 1.0,
) {
    @Serializable
    enum class Kind { guides, preschool, parent, other; val raw: String get() = name }
}
