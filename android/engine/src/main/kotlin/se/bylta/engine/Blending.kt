package se.bylta.engine

import kotlinx.serialization.Serializable
import java.time.Instant
import kotlin.math.max
import kotlin.math.pow
import kotlin.math.sqrt

@Serializable
enum class ForecastSource {
    smhi, yr, openMeteo;

    val raw: String get() = name
    val displayName: String get() = when (this) { smhi -> "SMHI"; yr -> "Yr"; openMeteo -> "Open-Meteo" }
}

/** One provider's forecast, normalised to `HourlyForecast` (precipitation for the hour ending at `time`). */
@Serializable
data class SourceForecast(val source: ForecastSource, val hours: List<HourlyForecast>)

/** How well each source forecasts temperature near you: Normal–Inverse-Gamma, with forgetting. */
@Serializable
data class SourceSkill(val entries: Map<ForecastSource, Posterior> = emptyMap()) {
    @Serializable
    data class Posterior(val alpha: Double, val beta: Double, val samples: Int) {
        /** E[σ²] = β / (α − 1). */
        val expectedVariance: Double get() = beta / max(alpha - 1, 1e-6)
        /** E[1/σ²] = α / β. */
        val expectedPrecision: Double get() = alpha / beta
    }

    fun posterior(s: ForecastSource): Posterior = entries[s] ?: prior

    /** Blend weight: the posterior mean precision. */
    fun weight(s: ForecastSource): Double = posterior(s).expectedPrecision

    /** Expected RMSE in °C, or null before any scoring. */
    fun rmse(s: ForecastSource): Double? = entries[s]?.let { sqrt(it.expectedVariance) }

    /** Approximate 80 % credible interval for the RMSE (Wilson–Hilferty). */
    fun rmseInterval(s: ForecastSource): Pair<Double, Double> {
        val p = posterior(s)
        val k = 2 * p.alpha
        fun chi2(z: Double) = k * (1 - 2 / (9 * k) + z * sqrt(2 / (9 * k))).pow(3)
        return sqrt(2 * p.beta / chi2(1.2816)) to sqrt(2 * p.beta / max(chi2(-1.2816), 1e-6))
    }

    /** Scores what each source forecast for hours that have since been observed. */
    fun updated(previous: List<SourceForecast>, observed: RecentWeather): SourceSkill {
        val out = LinkedHashMap(entries)
        val obs = HashMap<Instant, Double>()
        for (h in observed.hours) { val t = h.temperature ?: continue; if (!obs.containsKey(h.time)) obs[h.time] = t }
        for (sf in previous) {
            val errors = sf.hours.mapNotNull { h -> obs[h.time]?.let { sq(h.temperature - it) } }
            if (errors.isEmpty()) continue
            val p = out[sf.source] ?: prior
            var sum = 0.0
            for (e in errors) sum += e
            out[sf.source] = Posterior(
                alpha = prior.alpha + forgetting * (p.alpha - prior.alpha) + hourWeight * errors.size / 2,
                beta = prior.beta + forgetting * (p.beta - prior.beta) + hourWeight * sum / 2,
                samples = p.samples + errors.size,
            )
        }
        return SourceSkill(out)
    }

    companion object {
        /** α = 3, β = 3.4: E[σ²] = 1.7 °C². */
        val prior = Posterior(3.0, 3.4, 0)
        val priorMSE: Double get() = prior.expectedVariance
        const val hourWeight = 0.25
        const val forgetting = 0.97
    }
}

/** Blends several providers into one forecast per hour. */
class ForecastBlender(val skill: SourceSkill = SourceSkill()) {
    fun blend(sources: List<SourceForecast>): List<HourlyForecast> {
        val usable = sources.filter { it.hours.isNotEmpty() }
        val base = usable.firstOrNull { it.source == ForecastSource.smhi } ?: usable.firstOrNull() ?: return emptyList()
        val lookup = usable.map { sf ->
            val d = HashMap<Instant, HourlyForecast>()
            for (h in sf.hours) if (!d.containsKey(h.time)) d[h.time] = h
            sf.source to d
        }
        return base.hours.map { b ->
            val members = lookup.mapNotNull { (src, dict) -> dict[b.time]?.let { skill.weight(src) to it } }
            if (members.size <= 1) return@map b
            var wSum = 0.0
            for (m in members) wSum += m.first
            fun mean(f: (HourlyForecast) -> Double?): Double? {
                val xs = members.mapNotNull { m -> f(m.second)?.let { m.first to it } }
                if (xs.isEmpty()) return null
                var num = 0.0
                var den = 0.0
                for (x in xs) num += x.first * x.second
                for (x in xs) den += x.first
                return num / den
            }
            var tNum = 0.0
            for (m in members) tNum += m.first * m.second.temperature
            val t = tNum / wSum
            var v = 0.0
            for (m in members) v += m.first * (sq(m.second.temperatureSpread ?: 0.0) + sq(m.second.temperature - t))
            val variance = v / wSum + 1 / wSum
            b.copy(
                temperature = t,
                temperatureSpread = sqrt(variance),
                relativeHumidity = mean { it.relativeHumidity } ?: b.relativeHumidity,
                windSpeed = mean { it.windSpeed } ?: b.windSpeed,
                windGust = mean { it.windGust } ?: b.windGust,
                precipitationMean = mean { it.precipitationMean } ?: b.precipitationMean,
                precipitationMax = members.mapNotNull { it.second.precipitationMax }.maxOrNull() ?: b.precipitationMax,
                probabilityOfPrecipitation = mean { it.probabilityOfPrecipitation } ?: b.probabilityOfPrecipitation,
                frozenFraction = mean { it.frozenFraction } ?: b.frozenFraction,
                cloudCover = mean { it.cloudCover } ?: b.cloudCover,
                sources = members.size,
            )
        }
    }
}
