package se.bylta.app.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Slider
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import se.bylta.app.data.ChildRecord
import se.bylta.app.data.FeedbackRecord
import se.bylta.app.data.LearningService
import se.bylta.app.data.Settings
import se.bylta.app.data.Settings.t
import se.bylta.app.data.Store
import se.bylta.engine.FeedbackAnswer
import se.bylta.engine.FeedbackSource
import se.bylta.engine.Garment
import se.bylta.engine.MidLayer
import se.bylta.engine.Outerwear
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle

/** Edit (or, with null, add) a child: name, age, what they own, the parent's own judgement, and the history. */
@Composable
fun ChildEditScreen(initial: ChildRecord?, onBack: () -> Unit) {
    val data by Store.data.collectAsState()
    val id = remember { initial?.id ?: ChildRecord(name = "", ageYears = 4).id }
    val child = data.children.firstOrNull { it.id == id } ?: initial ?: ChildRecord(id = id, name = "", ageYears = 4, sortOrder = data.children.size)
    val f = Settings.formatter
    fun save(c: ChildRecord) = Store.update { d -> d.copy(children = d.children.filterNot { it.id == c.id } + c) }
    var confirmDelete by remember { mutableStateOf(false) }

    Screen(child.name.ifBlank { t("Nytt barn", "New child") }, onBack) {
        Section(t("Barnet", "The child")) {
            OutlinedTextField(child.name, { save(child.copy(name = it)) }, Modifier.fillMaxWidth(), label = { Text(t("Namn", "Name")) }, singleLine = true)
            SettingRow(t("Ålder: ${child.ageYears} år", "Age: ${child.ageYears}")) {
                TextButton(onClick = { save(child.copy(ageYears = (child.ageYears - 1).coerceAtLeast(1))) }) { Text("−") }
                TextButton(onClick = { save(child.copy(ageYears = (child.ageYears + 1).coerceAtMost(7))) }) { Text("+") }
            }
        }
        if (child.name.isBlank()) return@Screen
        val owned = child.owned ?: Garment.defaultOwned
        fun toggle(g: Garment, on: Boolean) {
            val set = (child.owned ?: Garment.defaultOwned).toMutableSet().apply { if (on) add(g) else remove(g) }
            save(child.copy(ownedItems = if (set == Garment.defaultOwned) null else set.map { it.key }.sorted()))
        }
        Section(t("Ytterkläder som finns", "Outerwear we have"),
                t("Bylta föreslår bara det ni har. Skalkläder värms av lagret under: fleece från +5 °C, tjock ull från 0 °C, dunväst ner mot −10 °C. Vattenpelaren står på lappen i overallen; den avgör hur mycket duggregn Bylta tror att den klarar.",
                  "Bylta only suggests what you have. Shell clothing is as warm as the layer under it: fleece from +5 °C, thick wool from 0 °C, a down vest down to −10 °C. The water column is on the overall's label; it sets how much drizzle Bylta thinks it can take.")) {
            Outerwear.entries.filter { it != Outerwear.overallRainPants }.forEach { o ->
                SettingRow(Look.emoji(o) + "  " + f.name(o)) { Switch(owned.contains(Garment.Outer(o)), { toggle(Garment.Outer(o), it) }) }
            }
            SettingRow("🧥  " + (f.name(MidLayer.insulated) ?: "")) { Switch(owned.contains(Garment.Mid(MidLayer.insulated)), { toggle(Garment.Mid(MidLayer.insulated), it) }) }
            if (owned.contains(Garment.Outer(Outerwear.winterOverall))) {
                var open by remember { mutableStateOf(false) }
                SettingRow(t("Overallens vattenpelare", "Overall's water column"),
                           child.overallWaterColumn?.let { "${it.toInt()} mm" } ?: t("Vet inte", "Don't know"), onClick = { open = true })
                DropdownMenu(open, { open = false }) {
                    DropdownMenuItem({ Text(t("Vet inte", "Don't know")) }, { save(child.copy(overallWaterColumn = null)); open = false })
                    listOf(3000.0, 5000.0, 8000.0, 10000.0, 15000.0, 20000.0).forEach { mm ->
                        DropdownMenuItem({ Text("${mm.toInt()} mm") }, { save(child.copy(overallWaterColumn = mm)); open = false })
                    }
                }
            }
        }
        Section(t("Din bedömning", "Your judgement"), t("Flyttar alla temperaturgränser för det här barnet.", "Moves every temperature limit for this child.")) {
            Text(t("Fryser lätt ← ${f.temp(child.baseOffset)} → Går varmt", "Runs cold ← ${f.temp(child.baseOffset)} → Runs warm"), color = Color.White)
            Slider(child.baseOffset.toFloat(), { save(child.copy(baseOffset = Math.round(it * 2) / 2.0)) }, valueRange = -3f..3f, steps = 11)
        }
        val (profile, steps) = remember(data) { LearningService.history(child) }
        Section(t("Vad appen har lärt sig", "What the app has learned"),
                t("Bayesiansk uppdatering: varje svar flyttar och smalnar av uppskattningen. Pedagogers svar väger tyngst, barnens lättast.",
                  "Bayesian updating: every answer moves and narrows the estimate. Teachers' answers count most, the children's least.")) {
            SettingRow(t("Justering totalt", "Total adjustment"), "${f.temp(profile.offsetMean)} ± ${"%.1f".format(profile.offsetSD)}")
            SettingRow(t("Inlärt från feedback", "Learned from feedback"), f.temp(profile.learned.mean))
            SettingRow(t("Blir blöt en dag med 30 % risk", "Gets wet on a 30 % day"), Look.pct(profile.wetness.calibrate(0.3)))
        }
        // History: one section per graded day, newest first.
        val mine = data.feedback.filter { it.childID == child.id || it.peersWore != null }
        val days = mine.groupBy { it.day }.toSortedMap(compareByDescending { it })
        if (days.isEmpty()) Section(t("Historik", "History")) { Text(t("Ingen feedback ännu.", "No feedback yet."), color = Color.White.copy(alpha = 0.6f)) }
        val rho = remember(data) { LearningService.fit().rawness.mean }
        var removing by remember { mutableStateOf<FeedbackRecord?>(null) }
        days.forEach { (day, reports) ->
            val exposure = data.days.firstOrNull { it.childID == child.id && it.day == day }?.exposure
            val step = steps.lastOrNull { it.date.atZone(java.time.ZoneId.systemDefault()).toLocalDate().toString() == day }
            Section(LocalDate.parse(day).format(DateTimeFormatter.ofLocalizedDate(FormatStyle.FULL)),
                    t("Tryck på ett svar för att ta bort det.", "Tap an answer to remove it.")) {
                exposure?.let { e ->
                    SettingRow(Look.emoji(e.outerwear) + "  " + f.name(e.outerwear),
                               t("känns ", "feels ") + f.temp(e.coldestFeelsLike - rho * (e.rawness ?: 0.0)))
                }
                reports.sortedBy { it.createdAt }.forEach { r ->
                    Column(Modifier.fillMaxWidth().clickable { removing = r }) {
                        val o = r.peersWore
                        if (o != null) Text("👥  " + t("De flesta andra: ", "Most others: ") + f.name(o).lowercase(), color = Color.White.copy(alpha = 0.7f))
                        else {
                            val a = FeedbackAnswer.entries.firstOrNull { it.name == r.answerRaw }
                            val s = FeedbackSource.entries.firstOrNull { it.name == r.sourceRaw }
                            Text("${a?.let(Look::emoji) ?: ""}  ${a?.let(f::name) ?: ""} · ${s?.let(f::name) ?: ""}", color = Color.White)
                            r.note?.let { Text("”$it”", color = Color.White.copy(alpha = 0.6f), fontSize = 12.sp, fontStyle = FontStyle.Italic) }
                        }
                    }
                }
                step?.let {
                    Text(t("Inlärt: ", "Learned: ") + "${f.temp(it.offsetBefore)} → ${f.temp(it.offsetAfter)}  (± ${"%.1f".format(it.sdAfter)})",
                         color = Color.White.copy(alpha = 0.55f), fontSize = 12.sp)
                    if (it.leakyRainGearSuspected) Text(t("Blöt trots galonkläder flera gånger: kolla sömmar och att jackan går utanpå byxorna.",
                                                          "Wet despite rain gear several times: check the seams and that the jacket goes over the trousers."),
                                                        color = Color(0xFFFF9500), fontSize = 12.sp)
                }
            }
        }
        TextButton(onClick = { confirmDelete = true }) { Text(t("Ta bort ${child.name}", "Remove ${child.name}"), color = Color(0xFFFF6B6B)) }
        removing?.let { r ->
            AlertDialog(onDismissRequest = { removing = null }, title = { Text(t("Ta bort svaret?", "Remove this answer?")) },
                text = { Text(t("Modellen räknas om utan det.", "The model is refit without it.")) },
                confirmButton = { TextButton(onClick = { LearningService.removeFeedback(r); removing = null }) { Text(t("Ta bort", "Remove")) } },
                dismissButton = { TextButton(onClick = { removing = null }) { Text(t("Avbryt", "Cancel")) } })
        }
        if (confirmDelete) AlertDialog(onDismissRequest = { confirmDelete = false },
            title = { Text(t("Ta bort ${child.name}?", "Remove ${child.name}?")) },
            text = { Text(t("All feedback för barnet tas också bort.", "All of the child's feedback is removed too.")) },
            confirmButton = { TextButton(onClick = {
                Store.update { d -> d.copy(children = d.children.filterNot { it.id == child.id },
                                           feedback = d.feedback.filterNot { it.childID == child.id },
                                           days = d.days.filterNot { it.childID == child.id }) }
                confirmDelete = false; onBack() }) { Text(t("Ta bort", "Remove")) } },
            dismissButton = { TextButton(onClick = { confirmDelete = false }) { Text(t("Avbryt", "Cancel")) } })
    }
}
