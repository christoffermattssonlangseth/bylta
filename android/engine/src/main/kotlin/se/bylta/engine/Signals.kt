package se.bylta.engine

import kotlinx.serialization.Serializable
import java.time.Instant
import java.time.ZoneId
import java.time.ZonedDateTime
import kotlin.math.exp
import kotlin.math.ln
import kotlin.math.max
import kotlin.math.min

/** A time window when the kids are outside, in local wall-clock minutes after midnight. */
@Serializable
data class OutdoorWindow(val startMinute: Int, val endMinute: Int) {
    val isMorning: Boolean get() = startMinute < 12 * 60

    companion object {
        fun hours(from: Int, to: Int) = OutdoorWindow(from * 60, to * 60)
        val morning = hours(9, 11)
        val afternoon = hours(14, 16)
        val defaults = listOf(morning, afternoon)
    }
}

@Serializable
enum class GroundState {
    frozenOrDry, snowCovered, slushyWet, muddy;
    val raw: String get() = name
    val isWet: Boolean get() = this == slushyWet || this == muddy
}

/** Everything the rule engine needs for one day. The forecast is kept sorted by time. */
class DayInput(
    val date: Instant,
    val timeZone: ZoneId = ZoneId.of("Europe/Stockholm"),
    forecast: List<HourlyForecast>,
    val recent: RecentWeather = RecentWeather.unknown,
    val ground: GroundObservation = GroundObservation.none,
    val windows: List<OutdoorWindow> = OutdoorWindow.defaults,
) {
    val forecast: List<HourlyForecast> = forecast.sortedBy { it.time }
}

@Serializable
data class WindowSignals(
    val window: OutdoorWindow,
    @Serializable(with = InstantSerializer::class) val start: Instant,
    @Serializable(with = InstantSerializer::class) val end: Instant,
    val minTemperature: Double,
    val maxTemperature: Double,
    val meanTemperature: Double,
    val minWetBulb: Double,
    /** Coldest wind chill at child height. */
    val feelsLike: Double,
    val strongWind: Boolean,
    val probabilityLiquid: Double,
    val probabilityWetFromAbove: Double,
    val expectedPrecipitationMM: Double,
    val dominantType: PrecipitationType,
    val ground: GroundState,
    val probabilityWetGround: Double,
    val icy: Boolean,
    val snowOnGround: Boolean,
    val antecedentRainMM: Double,
    val antecedentSnowMM: Double,
    val antecedentMinTemperature: Double?,
    val meanCloudCover: Double?,
    val temperatureSpread: Double?,
    val rawness: Double? = null,
    val meanHumidity: Double? = null,
    val precipitationHours: Int? = null,
) {
    /** Precipitation intensity (mm/h); wet snow and sleet count. */
    val precipitationRate: Double
        get() = expectedPrecipitationMM / max(1, precipitationHours ?: ((window.endMinute - window.startMinute) / 60 + 1)).toDouble()

    fun isSunny(maxOktas: Double): Boolean = (meanCloudCover ?: 8.0) <= maxOktas && probabilityWetFromAbove < 0.3

    /** April–September, when the sun is high enough for UV to matter in Sweden. */
    fun isUVSeason(timeZone: ZoneId): Boolean = start.atZone(timeZone).monthValue in 4..9
}

@Serializable
data class DaySignals(
    val windows: List<WindowSignals>,
    val trend: Double,
    val crossesZero: Boolean,
    val hasRecentObservations: Boolean,
    val timeZoneIdentifier: String? = null,
)

class SignalAnalyzer(val config: RuleConfig = RuleConfig()) {

    fun analyze(day: DayInput): DaySignals {
        val dayStart = day.date.atZone(day.timeZone).toLocalDate().atStartOfDay(day.timeZone)

        fun at(minute: Int): Instant =
            if (minute >= 24 * 60) dayStart.toLocalDate().plusDays(1).atStartOfDay(day.timeZone).toInstant()
            else ZonedDateTime.of(dayStart.toLocalDate(), java.time.LocalTime.of(minute / 60, minute % 60), day.timeZone).toInstant()

        val windows = day.windows.mapNotNull { w ->
            val start = at(w.startMinute)
            val end = at(w.endMinute)
            val hours = day.forecast.filter { h -> h.time == start || (h.intervalStart < end && h.time > start) }
            if (hours.isEmpty()) null else windowSignals(w, start, end, hours, day)
        }
        val trend = (windows.lastOrNull()?.meanTemperature ?: 0.0) - (windows.firstOrNull()?.meanTemperature ?: 0.0)
        val temps = windows.flatMap { listOf(it.minTemperature, it.maxTemperature) }
        val crosses = (temps.minOrNull() ?: 0.0) < 0 && (temps.maxOrNull() ?: 0.0) > 0
        return DaySignals(windows, trend, crosses, day.recent.hasData, day.timeZone.id)
    }

    fun wetBulb(h: HourlyForecast): Double = Physics.wetBulbStull(h.temperature, h.relativeHumidity ?: 90.0)

    /** P(liquid | precipitation): SMHI's frozen part (or type) pooled in log-odds with a wet-bulb logistic. */
    fun probabilityLiquid(h: HourlyForecast): Double {
        val wb = Physics.logistic((wetBulb(h) - config.wetBulbRainCenter) / config.wetBulbRainScale)
        val smhi = h.frozenFraction?.let { 1 - it } ?: h.precipitationType.liquidHint ?: return wb
        return Physics.logistic(config.smhiPhaseWeight * Physics.logit(smhi) + config.wetBulbPhaseWeight * Physics.logit(wb))
    }

    fun probabilityOfPrecipitation(h: HourlyForecast): Double {
        h.probabilityOfPrecipitation?.let { return it }
        if (h.precipitationMean >= 0.1) return 0.9
        return if (h.precipitationMean > 0) 0.3 else 0.02
    }

    /** P(this hour wets a child in non-waterproof clothes). */
    fun probabilityWetting(h: HourlyForecast): Double {
        val pop = probabilityOfPrecipitation(h)
        if (!(pop > 0)) return 0.0
        val conditionalMM = max(h.precipitationMean, 0.0) / max(pop, 0.05)
        val intensity = 1 - exp(-conditionalMM / config.soakingScaleMM)
        val pLiquid = probabilityLiquid(h)
        var snowWetting = if (h.temperature > config.wetSnowAbove) config.wetSnowWetting else config.drySnowWetting
        if (h.precipitationType == PrecipitationType.wetSnow) snowWetting = max(snowWetting, config.wetSnowWetting)
        return min(1.0, pop * intensity * (pLiquid + (1 - pLiquid) * snowWetting))
    }

    /** Combines hourly probabilities while treating hours in one weather system as partly correlated. */
    fun combineCorrelated(ps: List<Double>, independence: Double): Double {
        if (ps.isEmpty()) return 0.0
        val n = ps.size.toDouble()
        val rho = (1 + (n - 1) * independence) / n
        var logDry = 0.0
        for (p in ps) logDry += ln(max(1 - p, 1e-9))
        return 1 - exp(rho * logDry)
    }

    fun windowSignals(w: OutdoorWindow, start: Instant, end: Instant, hours: List<HourlyForecast>, day: DayInput): WindowSignals {
        val temps = hours.map { it.temperature }
        val minT = temps.min()
        val maxT = temps.max()
        var tSum = 0.0
        for (t in temps) tSum += t
        val meanT = tSum / temps.size
        val feels = hours.map { Physics.windChill(it.temperature, it.windSpeed * config.windHeightFactor) }.min()
        val strongWind = hours.any {
            it.temperature - Physics.windChill(it.temperature, it.windSpeed * config.windHeightFactor) >= config.strongWindChillDelta
        }
        val wettings = hours.map { probabilityWetting(it) }
        val pAbove = combineCorrelated(wettings, config.hourIndependence)
        val precipWeights = hours.map { probabilityOfPrecipitation(it) * max(it.precipitationMean, 0.01) }
        var weightSum = 0.0
        for (x in precipWeights) weightSum += x
        var pl = 0.0
        for (i in hours.indices) pl += probabilityLiquid(hours[i]) * precipWeights[i]
        val pLiquid = pl / max(weightSum, 1e-9)
        var expectedMM = 0.0
        for (h in hours) expectedMM += max(h.precipitationMean, 0.0)
        val types = hours.map { it.precipitationType }.filter { it != PrecipitationType.none && it != PrecipitationType.unknown }
        // Swift groups into a Dictionary (unordered) and takes the max count; ties broken by first appearance here.
        val counts = LinkedHashMap<PrecipitationType, Int>()
        for (t in types) counts[t] = (counts[t] ?: 0) + 1
        val dominant = counts.entries.toList().firstMaxBy { a, b -> a.value < b.value }?.key ?: PrecipitationType.none

        val since = start.minusSeconds(24 * 3600)
        val snowSince = start.minusSeconds(48 * 3600)
        val allObs = day.recent.hours.filter { it.time > snowSince && it.time <= start }
        val obs = allObs.filter { it.time > since }
        val lastObs = allObs.lastOrNull()?.time ?: since
        val fillFrom = if (lastObs > snowSince) lastObs else snowSince
        val fill = day.forecast.filter { it.time > fillFrom && it.time <= start }
        var rain = 0.0
        var snow = 0.0
        for (o in allObs) {
            val p = o.precipitation ?: continue
            if (!(p > 0)) continue
            if ((o.temperature ?: 1.0) > 0.5) { if (o.time > since) rain += p } else snow += p
        }
        for (h in fill) {
            val liquid = probabilityLiquid(h)
            if (h.time > since) rain += max(h.precipitationMean, 0.0) * liquid
            snow += max(h.precipitationMean, 0.0) * (1 - liquid)
        }
        var rainInWindow = 0.0
        for (h in hours) rainInWindow += max(h.precipitationMean, 0.0) * probabilityLiquid(h)
        val antecedentMin = (obs.mapNotNull { it.temperature } + fill.map { it.temperature }).minOrNull()

        val snowOnGround = day.ground.snowOnGround ?: (snow >= config.snowCoverFromRecentMM)
        var score = config.groundBaseLogOdds
        score += config.groundPerMMRain * min(rain + rainInWindow, config.groundRainCapMM)
        if (snowOnGround && maxT > 0.5) score += config.groundSnowMeltBoost
        if (antecedentMin != null && antecedentMin < 0 && maxT > 0.5) score += config.groundThawBoost
        if (day.ground.puddles == true) score += config.groundPuddleBoost
        if (maxT <= -1) score += config.groundFrozenPenalty else if (maxT <= 0.5) score += config.groundNearZeroPenalty
        val pGround = Physics.logistic(score)

        val ground = if (pGround >= 0.5) {
            val thawed = (antecedentMin ?: 1.0) < 0 && maxT > 0.5
            if (snowOnGround) GroundState.slushyWet else if ((thawed || rain >= 3) && maxT > 2) GroundState.muddy else GroundState.slushyWet
        } else {
            if (snowOnGround) GroundState.snowCovered else GroundState.frozenOrDry
        }
        val icy = rain >= 1 && maxT <= 0 && (antecedentMin ?: 0.0) < 0

        fun meanOf(xs: List<Double>): Double? {
            if (xs.isEmpty()) return null
            var s = 0.0
            for (x in xs) s += x
            return s / xs.size
        }
        val rhMean = meanOf(hours.mapNotNull { it.relativeHumidity })
        val ccMean = meanOf(hours.mapNotNull { it.cloudCover })

        return WindowSignals(
            window = w, start = start, end = end,
            minTemperature = minT, maxTemperature = maxT, meanTemperature = meanT,
            minWetBulb = hours.map { wetBulb(it) }.min(), feelsLike = feels, strongWind = strongWind,
            probabilityLiquid = if (weightSum > 0) pLiquid else probabilityLiquid(hours[0]),
            probabilityWetFromAbove = pAbove, expectedPrecipitationMM = expectedMM, dominantType = dominant,
            ground = ground, probabilityWetGround = pGround, icy = icy, snowOnGround = snowOnGround,
            antecedentRainMM = rain, antecedentSnowMM = snow, antecedentMinTemperature = antecedentMin,
            meanCloudCover = ccMean,
            temperatureSpread = hours.mapNotNull { it.temperatureSpread }.maxOrNull(),
            rawness = config.rawness(meanT, rhMean, ccMean),
            meanHumidity = rhMean,
            precipitationHours = hours.size,
        )
    }
}
