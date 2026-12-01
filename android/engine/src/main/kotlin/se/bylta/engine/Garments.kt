package se.bylta.engine

import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder

@Serializable
enum class Outerwear {
    winterOverall,
    /** Vinteroverall + galonbyxor över (Norwegian preschools): owned when both are. */
    overallRainPants,
    /** Mellansäsongsoverall (Reima's midseason line). Opt-in. */
    midseasonOverall,
    linedRainGear,
    rainGear,
    /** Skalkläder: warmth from the middle layer underneath (stored name kept for compatibility). */
    softshell,
    lightJacket,
    noJacket;

    val raw: String get() = name
    val isWaterproof: Boolean get() = this == linedRainGear || this == rainGear

    /** How much of a soaking gets through: 1 = all of it, 0 = none. */
    val wetExposure: Double
        get() = when (this) {
            winterOverall, midseasonOverall -> 1.0
            overallRainPants -> 0.4
            linedRainGear, rainGear -> 0.0
            softshell -> 0.15
            lightJacket -> 0.9
            noJacket -> 0.8
        }
}

@Serializable
enum class BaseLayer { none, wool; val raw: String get() = name }

@Serializable
enum class MidLayer {
    none, fleece, thickWool,
    /** Down vest or insulated mid jacket, for shell clothing in the cold. */
    insulated;

    val raw: String get() = name
    val order: Int get() = ordinal
    val warmer: MidLayer
        get() = when (this) {
            none -> fleece
            fleece, thickWool -> thickWool
            insulated -> insulated
        }
}

@Serializable
enum class Hat { none, thin, thick, sun; val raw: String get() = name }

@Serializable
enum class Mittens { none, thin, linedWaterproof, woolPlusWaterproof; val raw: String get() = name }

@Serializable
enum class Boots { rubberBoots, linedRubberBoots, winterBoots, sneakers, sandals; val raw: String get() = name }

@Serializable
enum class PackItem {
    spareMittens, spareSocks, spareWoolSocks, dryLayer, spareHat, otherOuterwear, sunscreen, waterBottle;
    val raw: String get() = name
}

/** Anything a child can own. Serialised as its stable key ("outerwear:winterOverall", "woolBase", …). */
@Serializable(with = GarmentSerializer::class)
sealed interface Garment {
    data class Outer(val value: Outerwear) : Garment
    data class Mid(val value: MidLayer) : Garment
    data class HatG(val value: Hat) : Garment
    data class MittensG(val value: Mittens) : Garment
    data class BootsG(val value: Boots) : Garment
    data object WoolBase : Garment

    val key: String
        get() = when (this) {
            is Outer -> "outerwear:${value.name}"
            is Mid -> "mid:${value.name}"
            is HatG -> "hat:${value.name}"
            is MittensG -> "mittens:${value.name}"
            is BootsG -> "boots:${value.name}"
            WoolBase -> "woolBase"
        }

    companion object {
        fun fromKey(key: String): Garment? {
            if (key == "woolBase") return WoolBase
            val (kind, v) = key.split(":", limit = 2).takeIf { it.size == 2 } ?: return null
            return runCatching {
                when (kind) {
                    "outerwear" -> Outer(Outerwear.valueOf(v))
                    "mid" -> Mid(MidLayer.valueOf(v))
                    "hat" -> HatG(Hat.valueOf(v))
                    "mittens" -> MittensG(Mittens.valueOf(v))
                    "boots" -> BootsG(Boots.valueOf(v))
                    else -> null
                }
            }.getOrNull()
        }

        /** Every garment the app knows, for "the family owns everything except …". */
        val all: Set<Garment> by lazy {
            buildSet {
                Outerwear.entries.forEach { add(Outer(it)) }
                MidLayer.entries.filter { it != MidLayer.none }.forEach { add(Mid(it)) }
                Hat.entries.filter { it != Hat.none }.forEach { add(HatG(it)) }
                Mittens.entries.filter { it != Mittens.none }.forEach { add(MittensG(it)) }
                Boots.entries.forEach { add(BootsG(it)) }
                add(WoolBase)
            }
        }

        /** Everything except shell clothing, the midseason overall and an insulated mid layer (opt-in). */
        val defaultOwned: Set<Garment> by lazy {
            all - setOf(Outer(Outerwear.softshell), Outer(Outerwear.midseasonOverall), Mid(MidLayer.insulated))
        }
    }
}

object GarmentSerializer : KSerializer<Garment> {
    override val descriptor = PrimitiveSerialDescriptor("se.bylta.Garment", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: Garment) = encoder.encodeString(value.key)
    override fun deserialize(decoder: Decoder): Garment {
        val k = decoder.decodeString()
        return Garment.fromKey(k) ?: throw IllegalArgumentException("Unknown garment $k")
    }
}
