package se.bylta.engine

import kotlinx.serialization.Serializable
import java.util.UUID
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sqrt

/** A posterior over a temperature offset (°C), on a fixed grid −8…8 step 0.25. */
@Serializable
data class ComfortBelief(
    /** Normalised probabilities, one per grid point. */
    val weights: List<Double>,
) {
    /** Normal prior. */
    constructor(mean: Double = 0.0, sd: Double = 1.5) :
        this(normalise(grid.map { x -> exp(-0.5 * sq((x - mean) / sd)) }))

    val mean: Double
        get() {
            var m = 0.0
            for (i in grid.indices) m += grid[i] * weights[i]
            return m
        }
    val sd: Double
        get() {
            val m = mean
            var v = 0.0
            for (i in grid.indices) v += sq(grid[i] - m) * weights[i]
            return sqrt(v)
        }

    /** The value below which a fraction `p` of the posterior lies. */
    fun quantile(p: Double): Double {
        var acc = 0.0
        for (i in grid.indices) {
            acc += weights[i]
            if (acc >= p) return grid[i]
        }
        return grid.last()
    }

    /** Multiplies in a likelihood, raised to `power`. */
    fun updated(power: Double = 1.0, likelihood: (Double) -> Double): ComfortBelief =
        ComfortBelief(normalise(grid.indices.map { i -> weights[i] * max(likelihood(grid[i]), 1e-12).pow(power) }))

    companion object {
        val grid: List<Double> = (0..64).map { -8.0 + it * 0.25 }

        /** From unnormalised log-probabilities (stable: subtracts the max first). */
        fun fromLogWeights(logWeights: List<Double>): ComfortBelief {
            val m = logWeights.maxOrNull() ?: 0.0
            return ComfortBelief(normalise(logWeights.map { exp(it - m) }))
        }

        fun normalise(w: List<Double>): List<Double> {
            var s = 0.0
            for (x in w) s += x
            return if (s > 0) w.map { it / s } else List(w.size) { 1.0 / w.size }
        }
    }
}

/**
 * Bayesian logistic calibration of "does this child get wet?": P(wet) = σ(a + b · logit(p)).
 * Exact 2-D grid posterior, row-major [a][b].
 */
@Serializable
data class WetCalibration(
    val weights: List<Double>,
    /** Reports of getting wet inside rain gear. */
    var wetInRainGear: Double = 0.0,
    /** Days observed (weighted). */
    val observations: Double = 0.0,
) {
    constructor(aSD: Double = 0.7, bMean: Double = 1.0, bSD: Double = 0.35) : this(prior(aSD, bMean, bSD))

    private inline fun forEach(f: (Double, Double, Double) -> Unit) {
        var i = 0
        for (a in aGrid) for (b in bGrid) { f(a, b, weights[i]); i++ }
    }

    val meanA: Double get() { var m = 0.0; forEach { a, _, w -> m += a * w }; return m }
    val meanB: Double get() { var m = 0.0; forEach { _, b, w -> m += b * w }; return m }

    /** Plug-in calibration with the posterior-mean parameters (the identity under the prior). */
    fun calibrate(p: Double): Double = Physics.logistic(meanA + meanB * Physics.logit(p))

    data class Band(val mean: Double, val lo: Double, val hi: Double)

    /** Posterior predictive P(wet) and a central credible interval, for charts. */
    fun band(p: Double, mass: Double = 0.8): Band {
        val pts = ArrayList<Pair<Double, Double>>()
        var mean = 0.0
        forEach { a, b, w ->
            val q = Physics.logistic(a + b * Physics.logit(p))
            pts.add(q to w)
            mean += q * w
        }
        pts.sortBy { it.first }
        val tail = (1 - mass) / 2
        var acc = 0.0
        var lo = pts.first().first
        var hi = pts.last().first
        var foundLo = false
        for ((q, w) in pts) {
            acc += w
            if (!foundLo && acc >= tail) { lo = q; foundLo = true }
            if (acc >= 1 - tail) { hi = q; break }
        }
        return Band(mean, lo, hi)
    }

    /** One day's outcome, weighted by how reliable the reporter is. */
    fun updated(predicted: Double, gotWet: Boolean, weight: Double): WetCalibration {
        val w = weights.toMutableList()
        val lp = Physics.logit(min(max(predicted, 0.01), 0.99))
        var i = 0
        for (a in aGrid) for (b in bGrid) {
            val q = Physics.logistic(a + b * lp)
            w[i] *= max(if (gotWet) q else 1 - q, 1e-12).pow(weight)
            i++
        }
        return copy(weights = ComfortBelief.normalise(w), observations = observations + weight)
    }

    companion object {
        val aGrid: List<Double> = (0..24).map { -3.0 + it * 0.25 }
        val bGrid: List<Double> = (0..16).map { it * 0.125 }

        private fun prior(aSD: Double, bMean: Double, bSD: Double): List<Double> {
            val w = ArrayList<Double>()
            for (a in aGrid) for (b in bGrid) w.add(exp(-0.5 * sq(a / aSD) - 0.5 * sq((b - bMean) / bSD)))
            return ComfortBelief.normalise(w)
        }
    }
}

@Serializable
data class ChildProfile(
    @Serializable(with = UUIDSerializer::class) val id: UUID = UUID.randomUUID(),
    var name: String,
    var ageYears: Int,
    /** The parent's own setting: + runs warm, − runs cold (°C). */
    var baseOffset: Double = 0.0,
    /** What feedback has taught us on top of `baseOffset`. */
    var learned: ComfortBelief = ComfortBelief(),
    var wetness: WetCalibration = WetCalibration(),
    /** Null means `Garment.defaultOwned`. */
    var ownedItems: Set<Garment>? = null,
    /** The winter overall's water column (mm), if known. */
    var overallWaterColumn: Double? = null,
) {
    val offsetMean: Double get() = baseOffset + learned.mean
    val offsetSD: Double get() = learned.sd

    fun owns(g: Garment): Boolean {
        if (g == Garment.Outer(Outerwear.overallRainPants)) {
            return owns(Garment.Outer(Outerwear.winterOverall)) &&
                (owns(Garment.Outer(Outerwear.linedRainGear)) || owns(Garment.Outer(Outerwear.rainGear)))
        }
        return (ownedItems ?: Garment.defaultOwned).contains(g)
    }
}
