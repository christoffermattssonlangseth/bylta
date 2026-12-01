package se.bylta.app.data

import android.content.Context
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import se.bylta.engine.ChildProfile
import se.bylta.engine.DayExposure
import se.bylta.engine.DaySignals
import se.bylta.engine.Garment
import se.bylta.engine.Outerwear
import java.io.File
import java.time.LocalDate
import java.time.ZoneId
import java.util.UUID

/** A child as the parent set it up (the learned beliefs are refit from feedback, never stored). */
@Serializable
data class ChildRecord(
    val id: String = UUID.randomUUID().toString(),
    val name: String,
    val ageYears: Int,
    /** The parent's own "runs warm (+) / cold (−)" setting in °C. */
    val baseOffset: Double = 0.0,
    /** Garment keys ("outerwear:winterOverall", …); null = the default wardrobe. */
    val ownedItems: List<String>? = null,
    /** The winter overall's water column in mm, if known. */
    val overallWaterColumn: Double? = null,
    val sortOrder: Int = 0,
) {
    val uuid: UUID get() = UUID.fromString(id)
    val owned: Set<Garment>? get() = ownedItems?.mapNotNull { Garment.fromKey(it) }?.toSet()

    /** Profile before learning; `LearningService` refits feedback on top of it. */
    fun baseProfile() = ChildProfile(id = uuid, name = name, ageYears = ageYears, baseOffset = baseOffset,
                                     ownedItems = owned, overallWaterColumn = overallWaterColumn)
}

/**
 * One grading ("too cold", from a teacher) or, with source "peers", what most of the other kids wore that day
 * (the answer is then an outerwear). Same shape as the iPhone app's FeedbackRecord.
 */
@Serializable
data class FeedbackRecord(
    val id: String = UUID.randomUUID().toString(),
    val childID: String,
    /** Local date, yyyy-MM-dd. */
    val day: String,
    val createdAt: Long = System.currentTimeMillis(),
    val sourceRaw: String,
    val answerRaw: String,
    val note: String? = null,
) {
    val peersWore: Outerwear? get() = if (sourceRaw == PEERS) Outerwear.entries.firstOrNull { it.name == answerRaw } else null

    companion object { const val PEERS = "peers" }
}

/** What we recommended for a child on a day, with the weather behind it (write-once once graded). */
@Serializable
data class DayRecord(val childID: String, val day: String, val exposure: DayExposure, val signals: DaySignals)

@Serializable
data class AppData(
    val children: List<ChildRecord> = emptyList(),
    val feedback: List<FeedbackRecord> = emptyList(),
    val days: List<DayRecord> = emptyList(),
)

/** All family data in one small JSON file; every change is saved at once. */
object Store {
    val json = Json { ignoreUnknownKeys = true; encodeDefaults = true; explicitNulls = false }
    private lateinit var file: File
    private val _data = MutableStateFlow(AppData())
    val data: StateFlow<AppData> = _data

    fun init(context: Context) {
        file = File(context.filesDir, "bylta.json")
        _data.value = runCatching { json.decodeFromString(AppData.serializer(), file.readText()) }.getOrDefault(AppData())
    }

    @Synchronized
    fun update(f: (AppData) -> AppData) {
        val next = f(_data.value)
        _data.value = next
        LearningService.invalidate()
        runCatching {
            val tmp = File(file.parentFile, "bylta.json.tmp")
            tmp.writeText(json.encodeToString(AppData.serializer(), next))
            tmp.renameTo(file)
        }
    }

    fun dayKey(date: LocalDate): String = date.toString()
    fun today(): String = dayKey(LocalDate.now(ZoneId.systemDefault()))
}
