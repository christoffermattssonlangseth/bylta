package se.bylta.app.data

import se.bylta.engine.ChildProfile
import se.bylta.engine.ChildRecommendation
import se.bylta.engine.DaySignals
import se.bylta.engine.FamilyModel
import se.bylta.engine.FeedbackAnswer
import se.bylta.engine.FeedbackDay
import se.bylta.engine.FeedbackReport
import se.bylta.engine.FeedbackSource
import se.bylta.engine.LearningStep
import se.bylta.engine.Outerwear
import se.bylta.engine.RecommendationEngine
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId
import java.util.UUID

/** Turns the stored feedback into the family's Bayesian fit, and writes feedback and day records. */
object LearningService {
    @Volatile private var generation = 0
    private var cache: Pair<Int, FamilyModel.Fit>? = null
    private var historyCache: Pair<Int, FamilyModel.Fit>? = null

    /** Bumped by every write, so the fit is recomputed only when something changed. */
    fun invalidate() { generation += 1 }

    private fun report(f: FeedbackRecord): FeedbackReport? {
        val s = FeedbackSource.entries.firstOrNull { it.name == f.sourceRaw } ?: return null
        val a = FeedbackAnswer.entries.firstOrNull { it.name == f.answerRaw } ?: return null
        return FeedbackReport(id = UUID.fromString(f.id), date = Instant.ofEpochMilli(f.createdAt), source = s, answer = a, note = f.note)
    }

    fun feedbackDays(child: ChildRecord, data: AppData): List<FeedbackDay> {
        val byDay = data.feedback.filter { it.childID == child.id && it.peersWore == null }.groupBy { it.day }
        // "What the other kids wore" is one observation per day for the family, whichever child it was saved under.
        val peers = data.feedback.filter { it.peersWore != null }.groupBy { it.day }
            .mapValues { (_, v) -> v.maxBy { it.createdAt }.peersWore }
        return data.days.filter { it.childID == child.id }.mapNotNull { d ->
            val r = byDay[d.day].orEmpty().mapNotNull(::report)
            val p = peers[d.day]
            if (r.isEmpty() && p == null) null else FeedbackDay(exposure = d.exposure, reports = r, peersWore = p)
        }
    }

    private fun members(data: AppData) = data.children.sortedBy { it.sortOrder }
        .map { FamilyModel.Member(child = it.baseProfile(), days = feedbackDays(it, data)) }

    @Synchronized
    fun fit(data: AppData = Store.data.value): FamilyModel.Fit {
        val g = generation
        cache?.let { if (it.first == g) return it.second }
        val f = FamilyModel(config = Settings.ruleConfig).current(members(data))
        cache = g to f
        return f
    }

    @Synchronized
    fun fitWithHistory(data: AppData = Store.data.value): FamilyModel.Fit {
        val g = generation
        historyCache?.let { if (it.first == g) return it.second }
        val f = FamilyModel(config = Settings.ruleConfig).fit(members(data))
        historyCache = g to f
        return f
    }

    fun engine(): RecommendationEngine {
        val f = fit()
        return RecommendationEngine(config = Settings.ruleConfig, outfitShifts = f.outfitShiftMeans, rawnessEffect = f.rawness.mean)
    }

    fun profile(child: ChildRecord): ChildProfile = fit().profiles[child.uuid] ?: child.baseProfile()

    fun history(child: ChildRecord): Pair<ChildProfile, List<LearningStep>> {
        val f = fitWithHistory()
        return (f.profiles[child.uuid] ?: child.baseProfile()) to (f.steps[child.uuid] ?: emptyList())
    }

    /**
     * Saves today's recommendation so feedback can be read against it later. Write-once: it may be refreshed
     * until the first outdoor window starts, but never after that and never once feedback exists for the day.
     */
    fun record(rec: ChildRecommendation, signals: DaySignals, day: LocalDate) {
        val key = Store.dayKey(day)
        val data = Store.data.value
        val id = rec.childID.toString()
        val existing = data.days.firstOrNull { it.childID == id && it.day == key }
        if (existing != null) {
            val graded = data.feedback.any { it.childID == id && it.day == key }
            val firstWindow = day.atTime(LocalTime.ofSecondOfDay(Settings.morningStart * 60L)).atZone(ZoneId.systemDefault()).toInstant()
            if (graded || Instant.now() >= firstWindow || existing.exposure == rec.exposure) return
        }
        Store.update { d -> d.copy(days = d.days.filterNot { it.childID == id && it.day == key } + DayRecord(id, key, rec.exposure, signals)) }
    }

    fun addFeedback(child: ChildRecord, source: FeedbackSource, answer: FeedbackAnswer, note: String?) {
        Store.update { d -> d.copy(feedback = d.feedback + FeedbackRecord(childID = child.id, day = Store.today(),
                                                                          sourceRaw = source.name, answerRaw = answer.name, note = note)) }
    }

    /** What most of the other kids wore today, replacing any earlier answer for the day (for the whole family). */
    fun setPeers(o: Outerwear, child: ChildRecord) {
        val today = Store.today()
        Store.update { d -> d.copy(feedback = d.feedback.filterNot { it.day == today && it.sourceRaw == FeedbackRecord.PEERS } +
            FeedbackRecord(childID = child.id, day = today, sourceRaw = FeedbackRecord.PEERS, answerRaw = o.name)) }
    }

    fun removeFeedback(f: FeedbackRecord) { Store.update { d -> d.copy(feedback = d.feedback.filterNot { it.id == f.id }) } }
}
