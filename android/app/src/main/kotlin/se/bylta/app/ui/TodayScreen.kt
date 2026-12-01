package se.bylta.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.ExpandLess
import androidx.compose.material.icons.filled.ExpandMore
import androidx.compose.material.icons.filled.Insights
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.SwapHoriz
import androidx.compose.material.icons.filled.ThumbUp
import androidx.compose.material.icons.filled.AcUnit
import androidx.compose.material.icons.filled.Groups
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import se.bylta.app.data.ChildRecord
import se.bylta.app.data.FeedbackRecord
import se.bylta.app.data.LearningService
import se.bylta.app.data.Settings
import se.bylta.app.data.Settings.t
import se.bylta.app.data.Store
import se.bylta.app.data.WeatherRepository
import se.bylta.app.widget.WidgetPublisher
import se.bylta.engine.ChildRecommendation
import se.bylta.engine.FeedbackAnswer
import se.bylta.engine.FeedbackSource
import se.bylta.engine.PackItem
import se.bylta.engine.RecommendationEngine
import se.bylta.engine.WindowSignals
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.temporal.ChronoUnit
import java.util.Locale

@Composable
fun TodayScreen(onSettings: () -> Unit, onModel: () -> Unit, onAddChild: () -> Unit) {
    val data by Store.data.collectAsState()
    val weather by WeatherRepository.state.collectAsState()
    val settingsVersion by Settings.version.collectAsState()
    var dayOffset by remember { mutableIntStateOf(0) }
    var feedbackFor by remember { mutableStateOf<ChildRecord?>(null) }
    var explain by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    val f = Settings.formatter

    LaunchedEffect(Unit) { WeatherRepository.refreshIfStale() }

    val date = Instant.now().plus(dayOffset.toLong(), ChronoUnit.DAYS)
    @Suppress("UNUSED_EXPRESSION") settingsVersion
    val engine = remember(data, weather.cache.fetchedAtMillis, settingsVersion) { LearningService.engine() }
    val signals = remember(data, weather.cache.fetchedAtMillis, settingsVersion, dayOffset) { WeatherRepository.dayInput(date)?.let(engine::signals) }
    val children = data.children.sortedBy { it.sortOrder }
    val recs = remember(data, signals) {
        children.map { c -> c to signals?.let { engine.recommend(it, date, LearningService.profile(c)) } }
    }
    // Save today's recommendation so feedback can be read against it, and refresh the widget.
    LaunchedEffect(data.children, weather.cache.fetchedAtMillis, settingsVersion) {
        val s = WeatherRepository.dayInput(Instant.now())?.let(engine::signals) ?: return@LaunchedEffect
        for (c in data.children) engine.recommend(s, Instant.now(), LearningService.profile(c))?.let {
            LearningService.record(it, s, LocalDate.now(ZoneId.systemDefault()))
        }
        WidgetPublisher.publish()
    }
    val mood = Mood.of(recs.firstNotNullOfOrNull { it.second }?.zone)

    CompositionLocalProvider(LocalExplain provides { explain = it }) {
        Box(Modifier.fillMaxSize().background(mood.brush)) {
            PullToRefreshBox(isRefreshing = weather.loading, onRefresh = { scope.launch { WeatherRepository.refresh() } }) {
                Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).statusBarsPadding().navigationBarsPadding()
                    .padding(horizontal = 16.dp, vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Header(date, onSettings, onModel)
                    DayToggle(dayOffset) { dayOffset = it }
                    weather.error?.let { Text(it, color = Color.White.copy(alpha = 0.7f), fontSize = 12.sp) }
                    signals?.let { WindowStrip(it.windows, engine) }
                    if (children.isEmpty()) {
                        Column(Modifier.fillMaxWidth().glass().clickable(onClick = onAddChild).padding(24.dp),
                               horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            Text(t("Lägg till ditt första barn", "Add your first child"), color = Color.White, fontWeight = FontWeight.SemiBold)
                            Text(t("Namn och ålder räcker. Resten lär sig Bylta.", "Name and age are enough. Bylta learns the rest."),
                                 color = Color.White.copy(alpha = 0.6f), fontSize = 13.sp)
                        }
                    }
                    for ((c, rec) in recs) {
                        if (rec == null) Text(t("Ingen prognos för ${c.name}", "No forecast for ${c.name}"), color = Color.White,
                                              modifier = Modifier.fillMaxWidth().glass().padding(24.dp))
                        else {
                            val given = if (dayOffset == 0) data.feedback.filter {
                                it.day == Store.today() && (it.childID == c.id || it.peersWore != null) } else emptyList()
                            ChildCard(rec, mood.accent, f, canGiveFeedback = dayOffset == 0, given = given,
                                      onFeedback = { feedbackFor = c }, onRemove = LearningService::removeFeedback)
                        }
                    }
                    weather.fetchedAt?.let {
                        val place = weather.cache.placeName?.let { p -> " · $p" } ?: ""
                        Text(t("Uppdaterad", "Updated") + " " + DateTimeFormatter.ofPattern("HH:mm").withZone(ZoneId.systemDefault()).format(it) +
                             place + " · " + weather.sources.joinToString(", ") { s -> s.displayName },
                             color = Color.White.copy(alpha = 0.45f), fontSize = 11.sp, modifier = Modifier.padding(vertical = 8.dp))
                    }
                }
            }
        }
        ExplainDialog(explain) { explain = null }
        feedbackFor?.let { FeedbackSheet(it) { feedbackFor = null } }
    }
}

@Composable
private fun Header(date: Instant, onSettings: () -> Unit, onModel: () -> Unit) {
    val locale = if (Settings.language.name == "en") Locale.ENGLISH else Locale.forLanguageTag("sv")
    Row(verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text(DateTimeFormatter.ofPattern("EEEE d MMMM", locale).withZone(ZoneId.systemDefault()).format(Instant.now()).uppercase(locale),
                 fontSize = 12.sp, fontWeight = FontWeight.SemiBold, color = Color.White.copy(alpha = 0.7f), letterSpacing = 1.2.sp)
            Text("Bylta", fontSize = 28.sp, fontWeight = FontWeight.Bold, color = Color.White)
        }
        IconButton(onClick = onModel, modifier = Modifier.glass(18.dp).size(40.dp)) {
            Icon(Icons.Filled.Insights, t("Modellen", "The model"), tint = Color.White)
        }
        Spacer(Modifier.width(8.dp))
        IconButton(onClick = onSettings, modifier = Modifier.glass(18.dp).size(40.dp)) {
            Icon(Icons.Filled.Settings, t("Inställningar", "Settings"), tint = Color.White)
        }
    }
}

@Composable
private fun DayToggle(selection: Int, onSelect: (Int) -> Unit) {
    Row(Modifier.fillMaxWidth().glass(20.dp).padding(3.dp)) {
        listOf(t("Idag", "Today"), t("Imorgon", "Tomorrow")).forEachIndexed { i, label ->
            Box(Modifier.weight(1f).clip(CircleShape).background(if (i == selection) Color.White.copy(alpha = 0.22f) else Color.Transparent)
                    .clickable { onSelect(i) }.padding(vertical = 8.dp), contentAlignment = Alignment.Center) {
                Text(label, color = if (i == selection) Color.White else Color.White.copy(alpha = 0.6f), fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
            }
        }
    }
}

/** One tile per outdoor window: air temperature and "feels" for the kids (wind + raw cold); tap for the breakdown. */
@Composable
private fun WindowStrip(windows: List<WindowSignals>, engine: RecommendationEngine) {
    val f = Settings.formatter
    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        for (w in windows) {
            val wind = w.feelsLike - w.minTemperature
            val raw = engine.rawColdEffect(w)
            val breakdown = buildList {
                add(t("Luften: ${f.temp(w.minTemperature)} som kallast.", "Air: ${f.temp(w.minTemperature)} at the coldest."))
                add(if (wind < -0.05) t("Vinden i barnhöjd: ${f.temp(wind)}.", "Wind at child height: ${f.temp(wind)}.")
                    else t("Nästan vindstilla i barnhöjd.", "Almost no wind at child height."))
                add(if (raw > 0.05) t("Rå kyla: ${f.temp(-raw)} (${Look.roundAway(w.meanHumidity ?: 0.0)} % luftfuktighet, mulet). Fukten gör kläderna mindre varma och solen värmer inte.",
                                      "Raw cold: ${f.temp(-raw)} (${Look.roundAway(w.meanHumidity ?: 0.0)} % humidity, overcast). Damp makes clothes less warm, and there is no sun to warm.")
                    else t("Ingen rå kyla: torr luft eller sol.", "No raw cold: dry air or sunshine."))
                add(t("Känns som ${f.temp(engine.feelsForKids(w))} för barnen, innan Bylta tar hänsyn till hur varmt varje barn går.",
                      "Feels like ${f.temp(engine.feelsForKids(w))} for the kids, before Bylta accounts for how warm each child runs."))
            }.joinToString("\n")
            Row(Modifier.weight(1f).glass(18.dp).explains(breakdown).padding(horizontal = 12.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Icon(Look.icon(w), null, tint = Color.White, modifier = Modifier.size(24.dp))
                Column {
                    Text(Look.shortTemp(w.meanTemperature), color = Color.White, fontSize = 20.sp, fontWeight = FontWeight.SemiBold)
                    val range = "%02d–%02d".format(w.window.startMinute / 60, w.window.endMinute / 60)
                    Text("$range · " + t("känns", "feels") + " " + Look.shortTemp(engine.feelsForKids(w)) +
                         if (raw >= 0.5) t(" · rått", " · raw") else "",
                         color = Color.White.copy(alpha = 0.6f), fontSize = 11.sp, maxLines = 1)
                }
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ChildCard(rec: ChildRecommendation, accent: Color, f: se.bylta.engine.ReasonFormatter, canGiveFeedback: Boolean,
                      given: List<FeedbackRecord>, onFeedback: () -> Unit, onRemove: (FeedbackRecord) -> Unit) {
    val ex = Explainer(rec, f)
    var showWhy by remember { mutableStateOf(false) }
    var removing by remember { mutableStateOf<FeedbackRecord?>(null) }
    Column(Modifier.fillMaxWidth().glass().padding(14.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            OutfitTile(rec.outerwear)
            Column(Modifier.weight(1f).explains(ex.decision)) {
                Text(rec.childName, color = Color.White.copy(alpha = 0.65f), fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                Text(f.name(rec.outerwear), color = Color.White, fontSize = 17.sp, fontWeight = FontWeight.Bold, maxLines = 1)
            }
            Box(Modifier.explains(ex.decision)) { ConfidenceRing(rec.confidence, accent) }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(5.dp)) {
            Chip(zoneName(rec.zone), Modifier.explains(ex.zone))
            Chip(Look.pct(rec.probabilityWetFromAbove), Modifier.explains(ex.wetFromAbove), emoji = "🌧️")
            Chip(Look.pct(rec.probabilityWetGround), Modifier.explains(ex.wetGround), emoji = "💦")
        }
        ex.coldLimit?.let {
            Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(Color(0xFFFF9500).copy(alpha = 0.22f)).padding(10.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Icon(Icons.Filled.AcUnit, null, tint = Color.White, modifier = Modifier.size(16.dp))
                Text(it, color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
            }
        }
        rec.changeAtLunchTo?.let { next ->
            Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(accent.copy(alpha = 0.18f)).padding(10.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Icon(Icons.Filled.SwapHoriz, null, tint = Color.White, modifier = Modifier.size(16.dp))
                Text(t("Byt till ${f.name(next).lowercase()} efter lunch", "Change to ${f.name(next).lowercase()} after lunch"),
                     color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
            }
        }
        FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            f.name(rec.base)?.let { Chip(it, Modifier.explains(ex.base), Look.emoji(rec.base)) }
            f.name(rec.mid)?.let { Chip(it, Modifier.explains(ex.mid), Look.emoji(rec.mid)) }
            f.name(rec.hat)?.let { Chip(it, Modifier.explains(ex.hat), Look.emoji(rec.hat)) }
            f.name(rec.mittens)?.let { Chip(it, Modifier.explains(ex.mittens), Look.emoji(rec.mittens)) }
            Chip(f.name(rec.boots), Modifier.explains(ex.boots), Look.emoji(rec.boots))
        }
        val alt = rec.alternative
        if (rec.packOther && rec.changeAtLunchTo == null && alt != null) {
            Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(accent.copy(alpha = 0.14f)).explains(ex.backup(alt)).padding(10.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                OutfitTile(alt, 34.dp)
                Column(Modifier.weight(1f)) {
                    Text(t("Reserv i väskan", "Backup in the bag"), color = Color.White.copy(alpha = 0.55f), fontSize = 11.sp, fontWeight = FontWeight.SemiBold)
                    Text(f.name(alt), color = Color.White, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                }
                Column(horizontalAlignment = Alignment.End) {
                    Text(Look.pct(rec.backupNeed), color = Color.White, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                    Text(t("chans att den behövs", "chance it's needed"), color = Color.White.copy(alpha = 0.6f), fontSize = 9.sp)
                }
            }
        }
        val bag = rec.pack.filter { it != PackItem.otherOuterwear }
        if (bag.isNotEmpty()) {
            Text("🎒 " + t("I väskan", "In the bag"), color = Color.White.copy(alpha = 0.55f), fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                bag.forEach { p -> Chip(f.name(p, rec.alternative), Modifier.explains(ex.pack(p)), Look.emoji(p)) }
            }
        }
        Row(verticalAlignment = Alignment.CenterVertically) {
            Row(Modifier.clip(CircleShape).background(Color.White.copy(alpha = 0.07f)).clickable { showWhy = !showWhy }
                    .padding(horizontal = 10.dp, vertical = 7.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(t("Varför?", "Why?"), color = Color.White, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                Icon(if (showWhy) Icons.Filled.ExpandLess else Icons.Filled.ExpandMore, null, tint = Color.White, modifier = Modifier.size(16.dp))
            }
            Spacer(Modifier.weight(1f))
            if (canGiveFeedback) {
                Row(Modifier.glass(14.dp, accent).clickable(onClick = onFeedback).padding(horizontal = 12.dp, vertical = 7.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                    Icon(if (given.isEmpty()) Icons.Filled.ThumbUp else Icons.Filled.Add, null, tint = Color.White, modifier = Modifier.size(14.dp))
                    Text(if (given.isEmpty()) t("Hur blev det?", "How did it go?") else t("Lägg till", "Add"),
                         color = Color.White, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                }
            }
        }
        if (given.isNotEmpty()) {
            FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp),
                    itemVerticalAlignment = Alignment.CenterVertically) {
                Text(t("Ni sa", "You said"), color = Color.White.copy(alpha = 0.6f), fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                given.sortedBy { it.createdAt }.forEach { g ->
                    val o = g.peersWore
                    val label = if (o != null) "👥 " + f.name(o) else {
                        val a = FeedbackAnswer.entries.firstOrNull { it.name == g.answerRaw }
                        val s = FeedbackSource.entries.firstOrNull { it.name == g.sourceRaw }
                        (a?.let(Look::emoji) ?: "") + " " + (s?.let(f::name) ?: "")
                    }
                    Chip(label, Modifier.clickable { removing = g })
                }
            }
        }
        if (showWhy) {
            Text(ex.decision, color = Color.White.copy(alpha = 0.85f), fontSize = 13.sp)
            DecisionPosterior(rec.scenarioShares, rec.outerwear, accent, f)
            ex.reasons.forEach { r ->
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Box(Modifier.padding(top = 7.dp).size(5.dp).clip(CircleShape).background(accent))
                    Text(r, color = Color.White.copy(alpha = 0.8f), fontSize = 13.sp)
                }
            }
        }
    }
    removing?.let { g ->
        AlertDialog(onDismissRequest = { removing = null },
            title = { Text(t("Ta bort svaret?", "Remove this answer?")) },
            text = { Text(g.note?.let { "”$it”" } ?: t("Modellen räknas om utan det.", "The model is refit without it.")) },
            confirmButton = { TextButton(onClick = { onRemove(g); removing = null }) { Text(t("Ta bort", "Remove")) } },
            dismissButton = { TextButton(onClick = { removing = null }) { Text(t("Avbryt", "Cancel")) } })
    }
}

fun zoneName(z: se.bylta.engine.DecisionZone) = when (z) {
    se.bylta.engine.DecisionZone.wet -> t("Blött", "Wet")
    se.bylta.engine.DecisionZone.winter -> t("Vinter", "Winter")
    se.bylta.engine.DecisionZone.inBetween -> t("Gränsfall", "Borderline")
    se.bylta.engine.DecisionZone.mild -> t("Milt", "Mild")
}
