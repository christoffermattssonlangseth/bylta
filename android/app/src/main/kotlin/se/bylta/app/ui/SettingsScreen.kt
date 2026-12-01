package se.bylta.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Add
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Slider
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import se.bylta.app.data.ChildRecord
import se.bylta.app.data.Settings
import se.bylta.app.data.Settings.t
import se.bylta.app.data.Store
import se.bylta.app.data.WeatherRepository
import se.bylta.engine.ForecastSource

@Composable
fun Screen(title: String, onBack: () -> Unit, content: @Composable () -> Unit) {
    Column(Modifier.fillMaxSize().background(Mood.unknown.brush).statusBarsPadding().navigationBarsPadding()) {
        Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.padding(8.dp)) {
            IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, t("Tillbaka", "Back"), tint = Color.White) }
            Text(title, color = Color.White, fontSize = 22.sp, fontWeight = FontWeight.Bold)
        }
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = 16.dp, vertical = 4.dp),
               verticalArrangement = Arrangement.spacedBy(14.dp)) { content(); Spacer(Modifier.size(24.dp)) }
    }
}

@Composable
fun Section(title: String, footer: String? = null, content: @Composable () -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(title.uppercase(), color = Color.White.copy(alpha = 0.55f), fontSize = 12.sp, fontWeight = FontWeight.SemiBold, letterSpacing = 1.sp)
        Column(Modifier.fillMaxWidth().glass(18.dp).padding(14.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) { content() }
        footer?.let { Text(it, color = Color.White.copy(alpha = 0.5f), fontSize = 12.sp) }
    }
}

@Composable
fun SettingRow(label: String, value: String? = null, onClick: (() -> Unit)? = null, trailing: @Composable (() -> Unit)? = null) {
    Row(Modifier.fillMaxWidth().let { if (onClick != null) it.clickable(onClick = onClick) else it }.padding(vertical = 2.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Text(label, color = Color.White, modifier = Modifier.weight(1f))
        value?.let { Text(it, color = Color.White.copy(alpha = 0.6f)) }
        trailing?.invoke()
    }
}

private fun hm(m: Int) = "%02d:%02d".format(m / 60, m % 60)

@Composable
fun SettingsScreen(onBack: () -> Unit, onChild: (ChildRecord?) -> Unit) {
    val data by Store.data.collectAsState()
    val version by Settings.version.collectAsState()
    val weather by WeatherRepository.state.collectAsState()
    val scope = rememberCoroutineScope()
    @Suppress("UNUSED_EXPRESSION") version
    Screen(t("Inställningar", "Settings"), onBack) {
        Section(t("Barn", "Children")) {
            data.children.sortedBy { it.sortOrder }.forEach { c ->
                SettingRow(c.name, t("${c.ageYears} år", "${c.ageYears} yrs"), onClick = { onChild(c) }) {
                    Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, tint = Color.White.copy(alpha = 0.5f))
                }
            }
            Row(Modifier.clickable { onChild(null) }, verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Filled.Add, null, tint = Color.White); Text(t("Lägg till barn", "Add child"), color = Color.White)
            }
        }
        Section(t("Utetider", "Outdoor times"), t("Bylta klär för de här tiderna. Dra för att ändra i kvartar.", "Bylta dresses for these times. Drag to change in quarter hours.")) {
            TimeSlider(t("Förmiddag från", "Morning from"), Settings.morningStart, 6 * 60..12 * 60) { Settings.morningStart = it }
            TimeSlider(t("Förmiddag till", "Morning until"), Settings.morningEnd, 7 * 60..13 * 60) { Settings.morningEnd = it }
            TimeSlider(t("Eftermiddag från", "Afternoon from"), Settings.afternoonStart, 12 * 60..17 * 60) { Settings.afternoonStart = it }
            TimeSlider(t("Eftermiddag till", "Afternoon until"), Settings.afternoonEnd, 13 * 60..18 * 60) { Settings.afternoonEnd = it }
        }
        Section(t("Plats", "Location"), weather.cache.placeName?.let { t("Prognosen gäller nu: $it", "Forecast now for: $it") }) {
            listOf(t("Min plats (annars förskolan)", "My location (else the preschool)"), t("Alltid förskolan", "Always the preschool")).forEachIndexed { i, label ->
                Row(Modifier.clickable { Settings.locationMode = i; scope.launch { WeatherRepository.refresh() } }, verticalAlignment = Alignment.CenterVertically) {
                    RadioButton(selected = Settings.locationMode == i, onClick = { Settings.locationMode = i; scope.launch { WeatherRepository.refresh() } })
                    Text(label, color = Color.White)
                }
            }
            val lat = weather.cache.latitude; val lon = weather.cache.longitude
            TextButton(enabled = lat != null && lon != null, onClick = { if (lat != null && lon != null) Settings.preschool = lat to lon }) {
                Text(if (Settings.preschool == null) t("Spara nuvarande plats som förskolan", "Save the current place as the preschool")
                     else t("Flytta förskolan hit", "Move the preschool here"))
            }
        }
        Section(t("Snö på marken", "Snow on the ground"), t("Automatiskt räknar Bylta från senaste dygnets väder.", "Automatic uses the last day's weather.")) {
            listOf(t("Automatiskt", "Automatic"), t("Ja", "Yes"), t("Nej", "No")).forEachIndexed { i, label ->
                Row(Modifier.clickable { Settings.snowOnGround = i }, verticalAlignment = Alignment.CenterVertically) {
                    RadioButton(selected = Settings.snowOnGround == i, onClick = { Settings.snowOnGround = i }); Text(label, color = Color.White)
                }
            }
        }
        Section(t("Förskolans regler", "Preschool rules"),
                t("Pedagogernas egen regel vägs in som en expertbedömning i Bayes-modellen, tillsammans med publicerade klädguider. Era egna svar väger tyngre med tiden.",
                  "The teachers' own rule is weighed in as an expert prior in the Bayesian model, with published guides. Your own answers count for more over time.")) {
            val rule = Settings.preschoolLinedFrom
            SettingRow(t("Fodrade galonkläder från", "Lined rain gear from")) {
                Switch(checked = rule != null, onCheckedChange = { Settings.preschoolLinedFrom = if (it) 3.0 else null })
            }
            if (rule != null) {
                Text(Look.shortTemp(rule), color = Color.White, fontWeight = FontWeight.SemiBold)
                Slider(rule.toFloat(), { Settings.preschoolLinedFrom = (Math.round(it * 2) / 2.0) }, valueRange = -2f..8f, steps = 19)
            }
        }
        Section(t("Vädertjänster", "Weather services"), t("Vägs ihop efter hur rätt de haft mot SMHI:s mätstationer här.", "Blended by how right they've been against SMHI's stations here.")) {
            ForecastSource.entries.forEach { s ->
                val rmse = weather.cache.skill.rmse(s)
                SettingRow(s.displayName, (if (s in weather.sources) "✓ " else t("ej tillgänglig ", "not available ")) +
                                          (rmse?.let { "± %.1f °C".format(it) } ?: ""))
            }
        }
    }
}

@Composable
private fun TimeSlider(label: String, value: Int, range: IntRange, onChange: (Int) -> Unit) {
    Column {
        SettingRow(label, hm(value))
        Slider(value.toFloat(), { onChange((Math.round(it / 15f) * 15)) }, valueRange = range.first.toFloat()..range.last.toFloat(),
               steps = (range.last - range.first) / 15 - 1)
    }
}
