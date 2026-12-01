package se.bylta.engine

import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import java.time.Instant

/** Precipitation type at the surface; raw values are SMHI snow1g's category codes. Serialised as the code. */
@Serializable(with = PrecipitationTypeSerializer::class)
enum class PrecipitationType(val raw: Int) {
    none(0), rain(1), freezingRain(3), snow(5), wetSnow(6), rainSnowMix(7), icePellets(8), graupel(9), hail(10),
    drizzle(11), freezingDrizzle(12), unknown(-1);

    /** A rough hint about the liquid fraction implied by the type alone, or null. */
    val liquidHint: Double?
        get() = when (this) {
            rain, drizzle, freezingRain, freezingDrizzle -> 0.95
            rainSnowMix -> 0.5
            wetSnow -> 0.3
            snow, icePellets, graupel, hail -> 0.05
            none, unknown -> null
        }

    companion object {
        fun fromSmhiCode(code: Int?): PrecipitationType =
            if (code == null) unknown else entries.firstOrNull { it.raw == code } ?: unknown
    }
}

object PrecipitationTypeSerializer : KSerializer<PrecipitationType> {
    override val descriptor = PrimitiveSerialDescriptor("se.bylta.PrecipitationType", PrimitiveKind.INT)
    override fun serialize(encoder: Encoder, value: PrecipitationType) = encoder.encodeInt(value.raw)
    override fun deserialize(decoder: Decoder) = PrecipitationType.fromSmhiCode(decoder.decodeInt())
}

/** One forecast step. `time` is the end of the precipitation interval and an instant for temperature/wind. */
@Serializable
data class HourlyForecast(
    @Serializable(with = InstantSerializer::class) var time: Instant,
    @Serializable(with = InstantSerializer::class) var intervalStart: Instant = time.minusSeconds(3600),
    var temperature: Double,
    /** Percent, 0…100. */
    var relativeHumidity: Double? = 90.0,
    /** m/s at 10 m height. */
    var windSpeed: Double = 2.0,
    var windGust: Double? = null,
    /** mm per hour (ensemble mean, includes dry members). */
    var precipitationMean: Double = 0.0,
    var precipitationMax: Double? = null,
    /** 0…1. */
    var probabilityOfPrecipitation: Double? = null,
    /** 0…1. Null when there is no precipitation. */
    var frozenFraction: Double? = null,
    var precipitationType: PrecipitationType = PrecipitationType.none,
    /** Oktas (0–8). */
    var cloudCover: Double? = null,
    /** SD of the temperature forecast (°C). */
    var temperatureSpread: Double? = null,
    /** How many sources this hour was blended from (null = one). */
    var sources: Int? = null,
)

@Serializable
data class ObservedHour(
    @Serializable(with = InstantSerializer::class) var time: Instant,
    var temperature: Double?,
    /** mm during the hour ending at `time`. */
    var precipitation: Double?,
)

/** The last ~24 h of observations, used to judge the ground. Hours are kept sorted by time. */
@Serializable
data class RecentWeather(
    var hours: List<ObservedHour>,
    var stationName: String? = null,
    var provenance: Provenance? = null,
) {
    init { hours = hours.sortedBy { it.time } }

    @Serializable
    data class StationRef(val name: String, val distanceKm: Double)

    @Serializable
    data class Provenance(
        val temperatureStation: StationRef?,
        val precipitationStation: StationRef?,
        val temperatureStationWeight: Double,
        val precipitationStationWeight: Double,
        val hasPointModel: Boolean,
    )

    fun liquidPrecipitation(rainAbove: Double = 0.5): Double {
        var sum = 0.0
        for (h in hours) {
            val p = h.precipitation ?: continue
            if (p <= 0) continue
            if ((h.temperature ?: 1.0) > rainAbove) sum += p
        }
        return sum
    }

    fun frozenPrecipitation(rainAbove: Double = 0.5): Double {
        var sum = 0.0
        for (h in hours) {
            val p = h.precipitation ?: continue
            if (p <= 0) continue
            val t = h.temperature ?: continue
            if (t <= rainAbove) sum += p
        }
        return sum
    }

    val minTemperature: Double? get() = hours.mapNotNull { it.temperature }.minOrNull()
    val maxTemperature: Double? get() = hours.mapNotNull { it.temperature }.maxOrNull()
    val latestTemperature: Double? get() = hours.lastOrNull { it.temperature != null }?.temperature
    val hasData: Boolean get() = hours.isNotEmpty()

    companion object {
        val unknown = RecentWeather(emptyList())
    }
}

/** Facts about the yard the forecast can't know. */
@Serializable
data class GroundObservation(val snowOnGround: Boolean? = null, val puddles: Boolean? = null) {
    companion object { val none = GroundObservation() }
}
