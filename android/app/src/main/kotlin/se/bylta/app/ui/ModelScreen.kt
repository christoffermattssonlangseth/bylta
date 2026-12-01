package se.bylta.app.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import se.bylta.app.data.LearningService
import se.bylta.app.data.Settings
import se.bylta.app.data.Settings.t
import se.bylta.app.data.Store
import se.bylta.engine.ComfortBelief
import se.bylta.engine.Outerwear

/** The Bayesian model, plainly: each child's offset, the family effect, garment limits, raw cold and wetness. */
@Composable
fun ModelScreen(onBack: () -> Unit) {
    val data by Store.data.collectAsState()
    val fit = remember(data) { LearningService.fit() }
    val f = Settings.formatter
    fun belief(b: ComfortBelief) = "${f.temp(b.mean)} ± ${"%.1f".format(b.sd)}"
    Screen(t("Modellen", "The model"), onBack) {
        Text(t("Allt i Bylta är sannolikheter. Varje svar uppdaterar fördelningarna nedan med Bayes sats; ju fler svar, desto smalare kurvor.",
               "Everything in Bylta is probabilities. Each answer updates the distributions below with Bayes' rule; the more answers, the narrower the curves."),
             color = Color.White.copy(alpha = 0.7f), fontSize = 13.sp)
        data.children.sortedBy { it.sortOrder }.forEach { c ->
            val p = fit.profiles[c.uuid] ?: c.baseProfile()
            Section(c.name, t("Hur mycket varmare (+) eller kallare (−) ${c.name} går än ett typiskt barn.",
                              "How much warmer (+) or colder (−) ${c.name} runs than a typical child.")) {
                SettingRow(t("Förskjutning θ", "Offset θ"), belief(p.learned))
                Density(p.learned)
                SettingRow(t("Blir blöt en dag med 30 % risk", "Gets wet on a 30 % day"), Look.pct(p.wetness.calibrate(0.3)))
            }
        }
        Section(t("Familjen", "The family"), t("Syskon delar gård, kläder och förälder: det de har gemensamt lär sig modellen en gång.",
                                               "Siblings share a yard, clothes and a parent: what they have in common is learned once.")) {
            SettingRow(t("Familjeeffekt δ", "Family effect δ"), belief(fit.family))
            SettingRow(t("Rå kyla ρ (helt rått)", "Raw cold ρ (fully raw)"), "−" + "%.1f".format(fit.rawness.mean) + " °C ± " + "%.1f".format(fit.rawness.sd))
        }
        Section(t("Plaggens gränser", "Garment limits"), t("Hur mycket varmare (+) eller kallare (−) varje plagg fungerar än sin nominella gräns, från era svar och från vad de andra barnen haft på.",
                                                            "How much warmer (+) or colder (−) each garment works than its nominal limit, from your answers and from what the other kids wore.")) {
            Outerwear.entries.forEach { o -> fit.outfitShifts[o]?.let { SettingRow(f.name(o), belief(it)) } }
        }
        Text(t("${fit.days} dagar med feedback.", "${fit.days} days with feedback."), color = Color.White.copy(alpha = 0.5f), fontSize = 12.sp)
    }
}

@Composable
private fun Density(b: ComfortBelief) {
    val grid = ComfortBelief.grid
    Canvas(Modifier.fillMaxWidth().height(70.dp)) {
        val max = b.weights.maxOrNull()?.takeIf { it > 0 } ?: 1.0
        val x = { v: Double -> ((v - grid.first()) / (grid.last() - grid.first()) * size.width).toFloat() }
        val path = Path()
        grid.forEachIndexed { i, g ->
            val y = (size.height * (1 - b.weights[i] / max)).toFloat()
            if (i == 0) path.moveTo(x(g), y) else path.lineTo(x(g), y)
        }
        drawLine(Color.White.copy(alpha = 0.25f), Offset(x(0.0), 0f), Offset(x(0.0), size.height))
        drawPath(path, Color(0xFF9DB4E0), style = Stroke(2.dp.toPx()))
    }
}
