package se.bylta.app.widget

import android.content.Context
import kotlinx.serialization.Serializable
import se.bylta.app.data.LearningService
import se.bylta.app.data.Settings
import se.bylta.app.data.Settings.t
import se.bylta.app.data.Store
import se.bylta.app.data.WeatherRepository
import se.bylta.app.ui.Look
import java.io.File
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.temporal.ChronoUnit

/** What the widget shows, pre-formatted by the app (same idea as the iPhone's WidgetSnapshot). */
@Serializable
data class WidgetSnapshot(val days: List<Day> = emptyList()) {
    @Serializable
    data class Kid(val name: String, val outerwear: String, val emoji: String, val tint: List<Long>, val note: String? = null)
    @Serializable
    data class Day(val date: String, val title: String, val feels: String, val range: String, val feelsLabel: String,
                   val kids: List<Kid>, val mood: List<Long>)

    /** Before 16:00 the current day; after that the next, for laying out clothes in the evening. */
    fun current(now: java.time.ZonedDateTime = java.time.ZonedDateTime.now()): Day? {
        val wanted = if (now.hour >= 16) now.toLocalDate().plusDays(1) else now.toLocalDate()
        val d = days.firstOrNull { it.date == wanted.toString() } ?: return null
        return d.copy(title = if (wanted == now.toLocalDate()) t("Idag", "Today") else t("Imorgon", "Tomorrow"))
    }
}

object WidgetPublisher {
    private lateinit var app: Context
    fun init(context: Context) { app = context.applicationContext }
    fun file(context: Context) = File(context.filesDir, "widget.json")

    fun load(context: Context): WidgetSnapshot? =
        runCatching { Store.json.decodeFromString(WidgetSnapshot.serializer(), file(context).readText()) }.getOrNull()

    fun publish() {
        val engine = LearningService.engine()
        val f = Settings.formatter
        val children = Store.data.value.children.sortedBy { it.sortOrder }
        val days = (0..1).mapNotNull { offset ->
            val date = Instant.now().plus(offset.toLong(), ChronoUnit.DAYS)
            val signals = WeatherRepository.dayInput(date)?.let(engine::signals) ?: return@mapNotNull null
            val first = signals.windows.firstOrNull() ?: return@mapNotNull null
            val last = signals.windows.last()
            var zone: se.bylta.engine.DecisionZone? = null
            val kids = children.mapNotNull { c ->
                val r = engine.recommend(signals, date, LearningService.profile(c)) ?: return@mapNotNull null
                if (zone == null) zone = r.zone
                val note = r.changeAtLunchTo?.let { t("Byt till ${f.name(it).lowercase()} efter lunch", "Change to ${f.name(it).lowercase()} after lunch") }
                    ?: r.alternative?.takeIf { r.packOther }?.let { t("I väskan: ", "In the bag: ") + f.name(it) }
                WidgetSnapshot.Kid(c.name, f.name(r.outerwear), Look.emoji(r.outerwear), Look.gradient(r.outerwear), note)
            }
            WidgetSnapshot.Day(date = LocalDate.ofInstant(date, ZoneId.systemDefault()).toString(), title = "",
                               feels = Look.shortTemp(signals.windows.minOf { engine.feelsForKids(it) }),
                               range = "${Look.shortTemp(first.meanTemperature)} → ${Look.shortTemp(last.meanTemperature)}",
                               feelsLabel = t("känns som", "feels like"), kids = kids, mood = se.bylta.app.ui.Mood.of(zone).colors)
        }
        runCatching { file(app).writeText(Store.json.encodeToString(WidgetSnapshot.serializer(), WidgetSnapshot(days))) }
        ByltaWidget.updateAll(app)
    }
}
