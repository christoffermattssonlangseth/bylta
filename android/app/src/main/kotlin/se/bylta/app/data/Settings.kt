package se.bylta.app.data

import android.content.Context
import android.content.SharedPreferences
import kotlinx.coroutines.flow.MutableStateFlow
import se.bylta.engine.GroundObservation
import se.bylta.engine.Language
import se.bylta.engine.OutdoorWindow
import se.bylta.engine.Outerwear
import se.bylta.engine.ReasonFormatter
import se.bylta.engine.RuleConfig
import java.util.Locale

/** Small settings, same keys and meanings as the iPhone app. */
object Settings {
    private lateinit var prefs: SharedPreferences
    /** Bumped on every change, so screens and the learning cache can react. */
    val version = MutableStateFlow(0)

    fun init(context: Context) { prefs = context.getSharedPreferences("settings", Context.MODE_PRIVATE) }

    private fun int(k: String, d: Int) = prefs.getInt(k, d)
    private fun set(f: SharedPreferences.Editor.() -> Unit) {
        prefs.edit().apply(f).apply()
        version.value += 1
        LearningService.invalidate()
    }

    var morningStart: Int get() = int("morningStart", 540); set(v) = set { putInt("morningStart", v) }
    var morningEnd: Int get() = int("morningEnd", 660); set(v) = set { putInt("morningEnd", v) }
    var afternoonStart: Int get() = int("afternoonStart", 840); set(v) = set { putInt("afternoonStart", v) }
    var afternoonEnd: Int get() = int("afternoonEnd", 960); set(v) = set { putInt("afternoonEnd", v) }
    /** 0 = auto, 1 = yes, 2 = no. */
    var snowOnGround: Int get() = int("snowOnGround", 0); set(v) = set { putInt("snowOnGround", v) }
    /** 0 = my location (fallback: preschool), 1 = always the preschool. */
    var locationMode: Int get() = int("locationMode", 0); set(v) = set { putInt("locationMode", v) }

    var preschool: Pair<Double, Double>?
        get() = if (prefs.contains("preschoolLat")) prefs.getFloat("preschoolLat", 0f).toDouble() to prefs.getFloat("preschoolLon", 0f).toDouble() else null
        set(v) = set {
            if (v == null) { remove("preschoolLat"); remove("preschoolLon") }
            else { putFloat("preschoolLat", v.first.toFloat()); putFloat("preschoolLon", v.second.toFloat()) }
        }

    /** The preschool's own rule ("lined rain gear from +3 °C"), if set. */
    var preschoolLinedFrom: Double?
        get() = if (prefs.contains("preschoolLinedFrom")) prefs.getFloat("preschoolLinedFrom", 3f).toDouble() else null
        set(v) = set { if (v == null) remove("preschoolLinedFrom") else putFloat("preschoolLinedFrom", v.toFloat()) }

    val windows: List<OutdoorWindow>
        get() = listOf(OutdoorWindow(morningStart, morningEnd), OutdoorWindow(afternoonStart, afternoonEnd))

    val ground: GroundObservation
        get() = when (snowOnGround) {
            1 -> GroundObservation(snowOnGround = true)
            2 -> GroundObservation(snowOnGround = false)
            else -> GroundObservation()
        }

    /** Engine configuration with the published guidance and the preschool's rule as expert priors. */
    val ruleConfig: RuleConfig
        get() {
            val c = RuleConfig()
            c.priorSources = listOf(RuleConfig.swedishClothingGuides)
            c.setLowerLimitRule(Outerwear.linedRainGear, preschoolLinedFrom)
            return c
        }

    val language: Language get() = if (Locale.getDefault().language == "en") Language.en else Language.sv
    val formatter: ReasonFormatter get() = ReasonFormatter(language)

    /** Swedish or English UI text (the engine's formatter does the same for reasons). */
    fun t(sv: String, en: String) = if (language == Language.en) en else sv
}
