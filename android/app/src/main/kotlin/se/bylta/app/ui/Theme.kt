package se.bylta.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AcUnit
import androidx.compose.material.icons.filled.Air
import androidx.compose.material.icons.filled.Cloud
import androidx.compose.material.icons.filled.Grain
import androidx.compose.material.icons.filled.Thermostat
import androidx.compose.material.icons.filled.Umbrella
import androidx.compose.material.icons.filled.WaterDrop
import androidx.compose.material.icons.filled.WbCloudy
import androidx.compose.material.icons.filled.WbSunny
import androidx.compose.material.icons.filled.Spa
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import se.bylta.engine.BaseLayer
import se.bylta.engine.Boots
import se.bylta.engine.DecisionZone
import se.bylta.engine.FeedbackAnswer
import se.bylta.engine.Hat
import se.bylta.engine.MidLayer
import se.bylta.engine.Mittens
import se.bylta.engine.Outerwear
import se.bylta.engine.PackItem
import se.bylta.engine.WindowSignals
import kotlin.math.abs
import kotlin.math.floor

fun hex(v: Long): Color = Color(0xFF000000 or v)

/** The whole screen takes its colours from the day's decision: dark and muted, with a tint of the mood. */
enum class Mood(val colors: List<Long>, val accentHex: Long) {
    winter(listOf(0x0D121C, 0x141C2C, 0x1E2540), 0x9DB4E0),
    wet(listOf(0x0B1316, 0x11222A, 0x172836), 0x88C4BB),
    between(listOf(0x121016, 0x1E1822, 0x332522), 0xD9B08C),
    mild(listOf(0x0E1210, 0x161E19, 0x2A2E1E), 0xA9C99A),
    unknown(listOf(0x0F1115, 0x16191F, 0x1D2128), 0xC8CDD5);

    val accent: Color get() = hex(accentHex)
    val brush: Brush get() = Brush.linearGradient(colors.map(::hex))

    companion object {
        fun of(zone: DecisionZone?) = when (zone) {
            DecisionZone.winter -> winter
            DecisionZone.wet -> wet
            DecisionZone.inBetween -> between
            DecisionZone.mild -> mild
            null -> unknown
        }
    }
}

@Composable
fun ByltaTheme(content: @Composable () -> Unit) {
    MaterialTheme(colorScheme = darkColorScheme(primary = hex(0x9DB4E0), surface = hex(0x161B24), background = hex(0x111827)),
                  content = content)
}

/** A frosted card, the Android counterpart of the iPhone's glass. */
fun Modifier.glass(radius: Dp = 24.dp, tint: Color? = null): Modifier =
    background((tint ?: Color.White).copy(alpha = if (tint != null) 0.14f else 0.06f), RoundedCornerShape(radius))
        .border(1.dp, Color.White.copy(alpha = 0.12f), RoundedCornerShape(radius))

object Look {
    /** Swift rounds half away from zero; so do we. */
    fun roundAway(x: Double): Long = if (x >= 0) floor(x + 0.5).toLong() else -floor(-x + 0.5).toLong()
    fun shortTemp(t: Double): String { val v = roundAway(t); return (if (v < 0) "−" else "") + "${abs(v)}°" }
    fun pct(p: Double): String = "${roundAway(p * 100)} %"

    fun icon(o: Outerwear): ImageVector = when (o) {
        Outerwear.winterOverall -> Icons.Filled.AcUnit
        Outerwear.overallRainPants -> Icons.Filled.Grain
        Outerwear.midseasonOverall -> Icons.Filled.Air
        Outerwear.linedRainGear -> Icons.Filled.Umbrella
        Outerwear.rainGear -> Icons.Filled.WaterDrop
        Outerwear.softshell -> Icons.Filled.WbCloudy
        Outerwear.lightJacket -> Icons.Filled.Spa
        Outerwear.noJacket -> Icons.Filled.WbSunny
    }

    fun emoji(o: Outerwear): String = when (o) {
        Outerwear.winterOverall -> "❄️"; Outerwear.overallRainPants -> "🌨️"; Outerwear.midseasonOverall -> "🌬️"
        Outerwear.linedRainGear -> "☂️"; Outerwear.rainGear -> "🌧️"; Outerwear.softshell -> "🌦️"
        Outerwear.lightJacket -> "🍃"; Outerwear.noJacket -> "☀️"
    }

    fun gradient(o: Outerwear): List<Long> = when (o) {
        Outerwear.winterOverall -> listOf(0x5873A8, 0x4E5791)
        Outerwear.overallRainPants -> listOf(0x4F7A9E, 0x4A6694)
        Outerwear.midseasonOverall -> listOf(0x7A7FA8, 0x666C95)
        Outerwear.linedRainGear -> listOf(0x3F8A84, 0x386F8F)
        Outerwear.rainGear -> listOf(0x4A86A3, 0x3F8C96)
        Outerwear.softshell -> listOf(0x6B7F95, 0x56708A)
        Outerwear.lightJacket -> listOf(0x6E8F6A, 0x5B7E63)
        Outerwear.noJacket -> listOf(0xB08A55, 0x9A7550)
    }
    fun brush(o: Outerwear) = Brush.linearGradient(gradient(o).map(::hex))

    fun icon(w: WindowSignals): ImageVector = when {
        w.probabilityWetFromAbove >= 0.3 && w.probabilityLiquid > 0.6 -> Icons.Filled.Umbrella
        w.probabilityWetFromAbove >= 0.3 && w.probabilityLiquid < 0.3 -> Icons.Filled.AcUnit
        w.probabilityWetFromAbove >= 0.3 -> Icons.Filled.Grain
        w.expectedPrecipitationMM >= 0.1 -> Icons.Filled.WaterDrop
        w.strongWind -> Icons.Filled.Air
        w.maxTemperature <= 0 -> Icons.Filled.Thermostat
        else -> Icons.Filled.Cloud
    }

    fun emoji(a: FeedbackAnswer) = when (a) {
        FeedbackAnswer.tooCold -> "🥶"; FeedbackAnswer.justRight -> "😊"; FeedbackAnswer.tooWarm -> "🥵"; FeedbackAnswer.gotWet -> "💧"
    }
    fun emoji(@Suppress("UNUSED_PARAMETER") b: BaseLayer) = "🐑"
    fun emoji(m: MidLayer) = if (m == MidLayer.insulated) "🧥" else "🧶"
    fun emoji(h: Hat) = if (h == Hat.sun) "👒" else "🧢"
    fun emoji(@Suppress("UNUSED_PARAMETER") m: Mittens) = "🧤"
    fun emoji(b: Boots) = when (b) {
        Boots.winterBoots -> "🥾"; Boots.rubberBoots, Boots.linedRubberBoots -> "👢"; Boots.sneakers -> "👟"; Boots.sandals -> "🩴"
    }
    fun emoji(p: PackItem) = when (p) {
        PackItem.spareMittens -> "🧤"; PackItem.spareSocks, PackItem.spareWoolSocks -> "🧦"; PackItem.dryLayer -> "👕"
        PackItem.spareHat -> "🧢"; PackItem.otherOuterwear -> "🧥"; PackItem.sunscreen -> "🧴"; PackItem.waterBottle -> "🚰"
    }

    fun answerColor(a: FeedbackAnswer) = when (a) {
        FeedbackAnswer.tooCold -> hex(0x60A5FA); FeedbackAnswer.justRight -> hex(0x34D399)
        FeedbackAnswer.tooWarm -> hex(0xFB923C); FeedbackAnswer.gotWet -> hex(0x22D3EE)
    }
}
