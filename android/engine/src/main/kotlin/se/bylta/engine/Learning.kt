package se.bylta.engine

import kotlinx.serialization.Serializable
import java.time.Instant
import java.util.UUID
import kotlin.math.max

@Serializable
enum class FeedbackAnswer { tooCold, justRight, tooWarm, gotWet; val raw: String get() = name }

/** Who said it. Sources differ in how much we trust them. */
@Serializable
enum class FeedbackSource {
    parent, teacher, child;

    val raw: String get() = name
    /** Noise (°C) of the latent comfort when this source reports it. */
    val comfortNoise: Double get() = when (this) { teacher -> 1.2; parent -> 1.5; child -> 2.5 }
    /** How much one report counts. */
    val weight: Double get() = when (this) { teacher -> 1.0; parent -> 1.0; child -> 0.6 }
}

@Serializable
data class FeedbackReport(
    @Serializable(with = UUIDSerializer::class) val id: UUID = UUID.randomUUID(),
    @Serializable(with = InstantSerializer::class) val date: Instant,
    val source: FeedbackSource,
    val answer: FeedbackAnswer,
    val note: String? = null,
)

/** What the child actually faced and wore, saved with the recommendation. */
@Serializable
data class DayExposure(
    @Serializable(with = InstantSerializer::class) val date: Instant,
    val outerwear: Outerwear,
    val comfortMargin: Double,
    val coldestFeelsLike: Double,
    val warmestTemperature: Double,
    val probabilityWet: Double,
    val rawness: Double? = null,
)

@Serializable
data class LearningStep(
    @Serializable(with = InstantSerializer::class) val date: Instant,
    val reports: List<FeedbackReport>,
    val offsetBefore: Double, val offsetAfter: Double,
    val sdBefore: Double, val sdAfter: Double,
    val wetRateBefore: Double, val wetRateAfter: Double,
    val leakyRainGearSuspected: Boolean,
)

/** One day of feedback, with what the child wore and faced that day. */
@Serializable
data class FeedbackDay(
    val exposure: DayExposure,
    val reports: List<FeedbackReport>,
    /** What most of the other children wore that day (evidence about garment limits only). */
    val peersWore: Outerwear? = null,
)

class Learner(val config: RuleConfig = RuleConfig()) {

    companion object {
        const val maxWeightPerDay = 1.5

        fun comfortLikelihood(answer: FeedbackAnswer, u: Double, tau: Double, noise: Double): Double {
            val pCold = Physics.normalCDF((-tau - u) / noise)
            val pWarm = 1 - Physics.normalCDF((tau - u) / noise)
            return when (answer) {
                FeedbackAnswer.tooCold -> pCold
                FeedbackAnswer.tooWarm -> pWarm
                FeedbackAnswer.justRight -> max(1 - pCold - pWarm, 1e-9)
                FeedbackAnswer.gotWet -> 1.0
            }
        }

        fun dayScale(reports: List<FeedbackReport>): Double {
            var total = 0.0
            for (r in reports) total += r.source.weight
            return if (total > maxWeightPerDay) maxWeightPerDay / total else 1.0
        }

        /** Updates a wetness calibration with one day's outcome. Returns (updated, leaky rain gear suspected). */
        fun updateWetness(w: WetCalibration, reports: List<FeedbackReport>, exposure: DayExposure): Pair<WetCalibration, Boolean> {
            val wetReports = reports.filter { it.answer == FeedbackAnswer.gotWet }
            if (exposure.outerwear.isWaterproof) {
                val weight = wetReports.maxOfOrNull { it.source.weight }
                if (weight != null) {
                    val n = w.copy(wetInRainGear = w.wetInRainGear + weight)
                    return n to (n.wetInRainGear >= 2)
                }
            } else {
                val weight = reports.maxOfOrNull { it.source.weight }
                if (weight != null) return w.updated(exposure.probabilityWet, wetReports.isNotEmpty(), weight) to false
            }
            return w to false
        }
    }

    fun apply(reports: List<FeedbackReport>, exposure: DayExposure, to: ChildProfile): Pair<ChildProfile, LearningStep> {
        val child = to
        val before = child.learned
        val wetBefore = child.wetness.calibrate(0.3)
        val scale = dayScale(reports)
        val d = exposure.comfortMargin
        var learned = child.learned
        for (r in reports) {
            if (r.answer == FeedbackAnswer.gotWet) continue
            learned = learned.updated(r.source.weight * scale) { theta ->
                comfortLikelihood(r.answer, d + theta, config.feedbackTau, r.source.comfortNoise)
            }
        }
        val (wet, leaky) = updateWetness(child.wetness, reports, exposure)
        val updated = child.copy(learned = learned, wetness = wet)
        val step = LearningStep(
            date = exposure.date, reports = reports,
            offsetBefore = child.baseOffset + before.mean, offsetAfter = updated.offsetMean,
            sdBefore = before.sd, sdAfter = updated.learned.sd,
            wetRateBefore = wetBefore, wetRateAfter = updated.wetness.calibrate(0.3),
            leakyRainGearSuspected = leaky,
        )
        return updated to step
    }

    /** Rebuilds the child's learned beliefs from the prior by replaying every feedback day in order. */
    fun replay(days: List<FeedbackDay>, child: ChildProfile): Pair<ChildProfile, List<LearningStep>> {
        var c = child.copy(learned = ComfortBelief(0.0, config.offsetPriorSD), wetness = WetCalibration())
        val steps = ArrayList<LearningStep>()
        for (day in days.sortedBy { it.exposure.date }) {
            if (day.reports.isEmpty()) continue
            val (next, step) = apply(day.reports, day.exposure, c)
            c = next
            steps.add(step)
        }
        return c to steps
    }
}
