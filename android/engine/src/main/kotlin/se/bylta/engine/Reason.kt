package se.bylta.engine

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/** A structured "why". `kind` is the Swift case name. */
@Serializable
sealed interface Reason {
    val kind: String

    @Serializable data class WetFromAbove(val window: OutdoorWindow, val probability: Double, val millimetres: Double, @SerialName("precipitationType") val type: PrecipitationType) : Reason { override val kind get() = "wetFromAbove" }
    @Serializable data class WetSnow(val temperature: Double, val wetBulb: Double) : Reason { override val kind get() = "wetSnow" }
    @Serializable data class WetGround(val window: OutdoorWindow, val state: GroundState, val maxTemperature: Double, val recentRainMM: Double, val recentSnowMM: Double) : Reason { override val kind get() = "wetGround" }
    @Serializable data class Thaw(val from: Double, val to: Double) : Reason { override val kind get() = "thaw" }
    @Serializable data class FrozenGround(val maxTemperature: Double) : Reason { override val kind get() = "frozenGround" }
    @Serializable data object SnowOnGround : Reason { override val kind get() = "snowOnGround" }
    @Serializable data object Icy : Reason { override val kind get() = "icy" }
    @Serializable data class ColdAndDry(val maxTemperature: Double) : Reason { override val kind get() = "coldAndDry" }
    @Serializable data class WindChill(val air: Double, val feelsLike: Double) : Reason { override val kind get() = "windChill" }
    @Serializable data class TooWarmForOverall(val temperature: Double) : Reason { override val kind get() = "tooWarmForOverall" }
    @Serializable data class Uncertain(val confidence: Double, val alternative: Outerwear) : Reason { override val kind get() = "uncertain" }
    @Serializable data class ChangeAtLunch(val from: Outerwear, val to: Outerwear) : Reason { override val kind get() = "changeAtLunch" }
    @Serializable data class NotOwned(val wanted: Garment, val using: Garment?) : Reason { override val kind get() = "notOwned" }
    @Serializable data class ChildOffset(val offset: Double) : Reason { override val kind get() = "childOffset" }
    @Serializable data object WoolUnderRainGear : Reason { override val kind get() = "woolUnderRainGear" }
    @Serializable data class Cold(val feelsLike: Double) : Reason { override val kind get() = "cold" }
    @Serializable data class PackOther(val outerwear: Outerwear) : Reason { override val kind get() = "packOther" }
    @Serializable data class DryLayer(val probability: Double) : Reason { override val kind get() = "dryLayer" }
    @Serializable data object SpareMittens : Reason { override val kind get() = "spareMittens" }
    @Serializable data object NoRecentObservations : Reason { override val kind get() = "noRecentObservations" }
    @Serializable data class Mild(val maxTemperature: Double) : Reason { override val kind get() = "mild" }
    @Serializable data class WarmRain(val temperature: Double) : Reason { override val kind get() = "warmRain" }
    @Serializable data class Sun(val temperature: Double) : Reason { override val kind get() = "sun" }
    @Serializable data class RawCold(val temperature: Double, val humidity: Double, val feelsColderBy: Double) : Reason { override val kind get() = "rawCold" }
    /** Only drizzle: a winter overall keeps most of it out. */
    @Serializable data class DrizzleInOverall(val mmPerHour: Double, val leak: Double) : Reason { override val kind get() = "drizzleInOverall" }
    /** Norwegian outdoor-time guidance at the coldest wind-chill temperature of the day. */
    @Serializable data class ColdLimit(val effective: Double, val advice: ColdAdvice) : Reason { override val kind get() = "coldLimit" }
}

@Serializable
enum class ColdAdvice { watch, indoorsUnder3, shortOutings; val raw: String get() = name }
