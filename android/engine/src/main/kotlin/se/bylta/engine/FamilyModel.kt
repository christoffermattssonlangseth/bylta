package se.bylta.engine

import java.time.LocalDate
import java.time.ZoneId
import java.util.UUID
import kotlin.math.exp
import kotlin.math.ln
import kotlin.math.max
import kotlin.math.sqrt

/**
 * The full Bayesian learning model for a family: hierarchical comfort offsets (δ family, θ_i children with an
 * age term), learned garment shifts β_o, the raw-cold effect ρ, and each child's wetness calibration.
 */
class FamilyModel(
    val config: RuleConfig = RuleConfig(),
    val learnOutfitShifts: Boolean = true,
    val rounds: Int = 2,
) {
    data class Member(val child: ChildProfile, val days: List<FeedbackDay>)

    data class Fit(
        val profiles: Map<UUID, ChildProfile>,
        val family: ComfortBelief,
        val outfitShifts: Map<Outerwear, ComfortBelief>,
        var steps: Map<UUID, List<LearningStep>>,
        val days: Int,
        val rawness: ComfortBelief = ComfortBelief(RuleConfig.default.rawnessPriorMean, RuleConfig.default.rawnessPriorSD),
    ) {
        val outfitShiftMeans: Map<Outerwear, Double> get() = outfitShifts.mapValues { it.value.mean }
    }

    /** Fits the model to all feedback and replays it day by day for the history. */
    fun fit(members: List<Member>): Fit {
        val all = members.flatMap { m -> m.days.filter { it.reports.isNotEmpty() }.map { m.child.id to it } }
            .sortedBy { it.second.exposure.date }
        val steps = LinkedHashMap<UUID, MutableList<LearningStep>>()
        val included = HashMap<UUID, MutableList<FeedbackDay>>()
        var current = posterior(members.map { Member(it.child, emptyList()) })

        for ((childID, day) in all) {
            included.getOrPut(childID) { ArrayList() }.add(day)
            val next = posterior(members.map { Member(it.child, included[it.child.id] ?: emptyList()) })
            val b = current.profiles[childID]
            val a = next.profiles[childID]
            if (b != null && a != null) {
                val (_, leaky) = Learner.updateWetness(b.wetness, day.reports, day.exposure)
                steps.getOrPut(childID) { ArrayList() }.add(
                    LearningStep(
                        date = day.exposure.date, reports = day.reports,
                        offsetBefore = b.offsetMean, offsetAfter = a.offsetMean,
                        sdBefore = b.offsetSD, sdAfter = a.offsetSD,
                        wetRateBefore = b.wetness.calibrate(0.3), wetRateAfter = a.wetness.calibrate(0.3),
                        leakyRainGearSuspected = leaky,
                    ),
                )
            }
            current = next
        }
        if (members.any { m -> m.days.any { it.reports.isEmpty() && it.peersWore != null } }) {
            current = posterior(members)
        }
        current.steps = steps
        return current
    }

    /** The current posterior only (no per-day history). */
    fun current(members: List<Member>): Fit = posterior(members)

    private val grid = ComfortBelief.grid

    private fun logNormal(x: Double, mu: Double, sd: Double): Double = -0.5 * sq((x - mu) / sd) - ln(sd)

    private fun logSumExp(xs: DoubleArray): Double {
        var m = Double.NEGATIVE_INFINITY
        for (x in xs) if (x > m) m = x
        if (!(m > Double.NEGATIVE_INFINITY)) return Double.NEGATIVE_INFINITY
        var s = 0.0
        for (x in xs) s += exp(x - m)
        return m + ln(s)
    }

    private fun effective(e: DayExposure, child: ChildProfile, shift: Double, rho: Double): Double =
        e.coldestFeelsLike - rho * (e.rawness ?: 0.0) + child.baseOffset + shift

    private fun comfortLogLik(days: List<FeedbackDay>, child: ChildProfile, shifts: Map<Outerwear, Double>, rho: Double): DoubleArray {
        val ll = DoubleArray(grid.size)
        for (day in days) {
            val e = day.exposure
            val d = config.comfortMargin(e.outerwear, effective(e, child, shifts[e.outerwear] ?: 0.0, rho))
            val scale = Learner.dayScale(day.reports)
            for (r in day.reports) {
                if (r.answer == FeedbackAnswer.gotWet) continue
                val power = r.source.weight * scale
                for (k in grid.indices) {
                    val p = Learner.comfortLikelihood(r.answer, d + grid[k], config.feedbackTau, r.source.comfortNoise)
                    ll[k] += power * ln(max(p, 1e-12))
                }
            }
        }
        return ll
    }

    fun posterior(members: List<Member>): Fit {
        val g = grid
        val n = g.size
        val tau = config.individualSD
        fun kernel(age: Int): Array<DoubleArray> {
            val a = config.agePriorMean(age)
            return Array(n) { j -> DoubleArray(n) { k -> logNormal(g[k], g[j] + a, tau) } }
        }
        val kernels = members.map { kernel(it.child.ageYears) }
        val logPriorDelta = DoubleArray(n) { logNormal(g[it], 0.0, config.familyShiftSD) }

        fun prior(o: Outerwear): ComfortBelief { val p = config.outfitPrior(o); return ComfortBelief(p.mean, p.sd) }
        val shiftPosteriors = LinkedHashMap<Outerwear, ComfortBelief>()
        for (o in Outerwear.entries) shiftPosteriors[o] = prior(o)
        val shifts = LinkedHashMap<Outerwear, Double>()
        for ((o, b) in shiftPosteriors) shifts[o] = b.mean
        val childPosteriors = HashMap<UUID, ComfortBelief>()
        var family = ComfortBelief(0.0, config.familyShiftSD)
        val rhoPrior = ComfortBelief(config.rawnessPriorMean, config.rawnessPriorSD)
        var rawness = rhoPrior
        var rho = rawness.mean

        val iterations = max(1, if (learnOutfitShifts) rounds else 1)
        for (round in 0 until iterations) {
            // 1. Child likelihoods and their marginal evidence about δ.
            val ll = members.map { comfortLogLik(it.days, it.child, shifts, rho) }
            val m = members.indices.map { i ->
                val l = ll[i]
                val k = kernels[i]
                DoubleArray(n) { j -> logSumExp(DoubleArray(n) { kk -> k[j][kk] + l[kk] }) }
            }
            val total = DoubleArray(n) { j ->
                var s = 0.0
                for (mi in m) s += mi[j]
                logPriorDelta[j] + s
            }
            family = ComfortBelief.fromLogWeights(total.toList())

            // 2. Each child: own likelihood × leave-one-out family prior.
            for ((i, member) in members.withIndex()) {
                val loo = ComfortBelief.fromLogWeights(List(n) { j -> total[j] - m[i][j] })
                val logLoo = DoubleArray(n) { j -> ln(max(loo.weights[j], 1e-300)) }
                val logPriorTheta = DoubleArray(n) { k -> logSumExp(DoubleArray(n) { j -> logLoo[j] + kernels[i][j][k] }) }
                childPosteriors[member.child.id] = ComfortBelief.fromLogWeights(List(n) { k -> ll[i][k] + logPriorTheta[k] })
            }

            // 3. Outfit shifts, conditioning on each child's posterior-mean θ.
            if (!learnOutfitShifts) break
            for (o in Outerwear.entries) {
                val pr = config.outfitPrior(o)
                val lp = DoubleArray(n) { logNormal(g[it], pr.mean, pr.sd) }
                var any = false
                val seenPeerDays = HashSet<LocalDate>()
                for (member in members) {
                    for (day in member.days) {
                        if (day.peersWore != o) continue
                        val key = day.exposure.date.atZone(ZoneId.systemDefault()).toLocalDate()
                        if (!seenPeerDays.add(key)) continue
                        any = true
                        val typical = day.exposure.coldestFeelsLike - rho * (day.exposure.rawness ?: 0.0)
                        for (k in g.indices) {
                            val d = config.comfortMargin(o, typical + g[k])
                            val p = Learner.comfortLikelihood(FeedbackAnswer.justRight, d, config.feedbackTau, config.peerNoise)
                            lp[k] += config.peerWeight * ln(max(p, 1e-12))
                        }
                    }
                }
                for (member in members) {
                    val theta = childPosteriors[member.child.id]?.mean ?: 0.0
                    for (day in member.days) {
                        if (day.exposure.outerwear != o) continue
                        val scale = Learner.dayScale(day.reports)
                        for (r in day.reports) {
                            if (r.answer == FeedbackAnswer.gotWet) continue
                            any = true
                            for (k in g.indices) {
                                val d = config.comfortMargin(o, effective(day.exposure, member.child, g[k], rho))
                                val p = Learner.comfortLikelihood(r.answer, d + theta, config.feedbackTau, r.source.comfortNoise)
                                lp[k] += r.source.weight * scale * ln(max(p, 1e-12))
                            }
                        }
                    }
                }
                val post = if (any) ComfortBelief.fromLogWeights(lp.toList()) else prior(o)
                shiftPosteriors[o] = post
                shifts[o] = post.mean
            }

            // 4. The raw-cold effect ρ.
            val lp = DoubleArray(n) { logNormal(g[it], config.rawnessPriorMean, config.rawnessPriorSD) }
            var any = false
            for (member in members) {
                val theta = childPosteriors[member.child.id]?.mean ?: 0.0
                for (day in member.days) {
                    if (!((day.exposure.rawness ?: 0.0) > 0.05)) continue
                    val scale = Learner.dayScale(day.reports)
                    for (r in day.reports) {
                        if (r.answer == FeedbackAnswer.gotWet) continue
                        any = true
                        for (k in g.indices) {
                            val o = day.exposure.outerwear
                            val d = config.comfortMargin(o, effective(day.exposure, member.child, shifts[o] ?: 0.0, g[k]))
                            val p = Learner.comfortLikelihood(r.answer, d + theta, config.feedbackTau, r.source.comfortNoise)
                            lp[k] += r.source.weight * scale * ln(max(p, 1e-12))
                        }
                    }
                }
            }
            rawness = if (any) ComfortBelief.fromLogWeights(lp.toList()) else rhoPrior
            rho = rawness.mean
        }

        val profiles = LinkedHashMap<UUID, ChildProfile>()
        for (member in members) {
            var wet = WetCalibration()
            for (day in member.days.sortedBy { it.exposure.date }) wet = Learner.updateWetness(wet, day.reports, day.exposure).first
            val c = member.child.copy(
                learned = childPosteriors[member.child.id]
                    ?: ComfortBelief(config.agePriorMean(member.child.ageYears), sqrt(sq(config.familyShiftSD) + sq(tau))),
                wetness = wet,
            )
            profiles[c.id] = c
        }
        var days = 0
        for (m in members) days += m.days.size
        return Fit(profiles, family, shiftPosteriors, emptyMap(), days, rawness)
    }
}
