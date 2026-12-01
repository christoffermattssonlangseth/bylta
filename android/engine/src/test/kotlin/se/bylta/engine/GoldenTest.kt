package se.bylta.engine

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.double
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.fail
import org.junit.Test
import java.time.Instant
import java.time.ZoneId
import java.util.UUID
import kotlin.math.abs
import kotlin.math.floor

/**
 * The Kotlin port must reproduce the Swift engine exactly. golden.json is written by
 * ByltaKit/Sources/ByltaGolden (swift run ByltaGolden ../android/engine/src/test/resources/golden.json).
 */
class GoldenTest {
    private val root: JsonObject by lazy {
        val text = javaClass.classLoader.getResource("golden.json")!!.readText()
        Json.parseToJsonElement(text).jsonObject
    }

    private fun JsonElement?.isNull() = this == null || this is JsonNull
    private fun JsonElement?.d(): Double? = if (isNull()) null else this!!.jsonPrimitive.double
    private fun JsonElement?.s(): String? = if (isNull()) null else this!!.jsonPrimitive.content
    private fun instant(x: Double): Instant {
        val sec = floor(x)
        return Instant.ofEpochSecond(sec.toLong(), Math.round((x - sec) * 1e9))
    }

    private fun child(o: JsonObject): ChildProfile {
        val wet = o["wetness"]!!.jsonObject
        return ChildProfile(
            id = UUID.fromString(o["id"].s()),
            name = o["name"].s()!!,
            ageYears = o["ageYears"]!!.jsonPrimitive.int,
            baseOffset = o["baseOffset"].d()!!,
            learned = ComfortBelief(o["learnedWeights"]!!.jsonArray.map { it.jsonPrimitive.double }),
            wetness = WetCalibration(
                weights = wet["weights"]!!.jsonArray.map { it.jsonPrimitive.double },
                wetInRainGear = wet["wetInRainGear"].d()!!,
                observations = wet["observations"].d()!!,
            ),
            ownedItems = if (o["ownedItems"].isNull()) null else o["ownedItems"]!!.jsonArray.map { Garment.fromKey(it.s()!!)!! }.toSet(),
            overallWaterColumn = o["overallWaterColumn"].d(),
        )
    }

    private fun hour(o: JsonObject) = HourlyForecast(
        time = instant(o["time"].d()!!),
        intervalStart = instant(o["intervalStart"].d()!!),
        temperature = o["temperature"].d()!!,
        relativeHumidity = o["relativeHumidity"].d(),
        windSpeed = o["windSpeed"].d()!!,
        windGust = o["windGust"].d(),
        precipitationMean = o["precipitationMean"].d()!!,
        precipitationMax = o["precipitationMax"].d(),
        probabilityOfPrecipitation = o["probabilityOfPrecipitation"].d(),
        frozenFraction = o["frozenFraction"].d(),
        precipitationType = PrecipitationType.fromSmhiCode(o["precipitationType"]!!.jsonPrimitive.int),
        cloudCover = o["cloudCover"].d(),
        temperatureSpread = o["temperatureSpread"].d(),
        sources = if (o["sources"].isNull()) null else o["sources"]!!.jsonPrimitive.int,
    )

    private class Checker(val case: String) {
        val failures = ArrayList<String>()
        fun num(field: String, expected: Double?, actual: Double?, tol: Double = 1e-9) {
            if (expected == null && actual == null) return
            if (expected == null || actual == null || abs(expected - actual) > tol) failures += "$case.$field: expected $expected, got $actual"
        }
        fun eq(field: String, expected: Any?, actual: Any?) {
            if (expected != actual) failures += "$case.$field: expected $expected, got $actual"
        }
    }

    private val tiedCases = ArrayList<String>()

    private fun dominantTypeTie(day: DayInput, w: WindowSignals): Boolean {
        val hours = day.forecast.filter { h -> h.time == w.start || (h.intervalStart < w.end && h.time > w.start) }
        val counts = hours.map { it.precipitationType }
            .filter { it != PrecipitationType.none && it != PrecipitationType.unknown }
            .groupingBy { it }.eachCount()
        val top = counts.values.maxOrNull() ?: return false
        return counts.values.count { it == top } > 1
    }

    @Test
    fun recommendationsMatchSwift() {
        val failures = ArrayList<String>()
        val cases = root["recommendations"]!!.jsonArray
        for (el in cases) {
            val c = el.jsonObject
            val name = c["name"].s()!!
            val ck = Checker(name)
            val recent = c["recent"].let { r ->
                if (r.isNull()) RecentWeather.unknown else RecentWeather(
                    r!!.jsonObject["hours"]!!.jsonArray.map { h ->
                        val o = h.jsonObject
                        ObservedHour(instant(o["time"].d()!!), o["temperature"].d(), o["precipitation"].d())
                    },
                    r.jsonObject["stationName"].s(),
                )
            }
            val g = c["ground"]!!.jsonObject
            val day = DayInput(
                date = instant(c["date"].d()!!),
                timeZone = ZoneId.of(c["timeZone"].s()),
                forecast = c["forecast"]!!.jsonArray.map { hour(it.jsonObject) },
                recent = recent,
                ground = GroundObservation(
                    if (g["snowOnGround"].isNull()) null else g["snowOnGround"]!!.jsonPrimitive.boolean,
                    if (g["puddles"].isNull()) null else g["puddles"]!!.jsonPrimitive.boolean,
                ),
            )
            val shifts = c["outfitShifts"]!!.jsonObject.mapKeys { Outerwear.valueOf(it.key) }.mapValues { it.value.d()!! }
            val engine = RecommendationEngine(outfitShifts = shifts, rawnessEffect = c["rawnessEffect"].d())
            val signals = engine.signals(day)
            val exp = c["expected"]!!.jsonObject
            val ew = exp["windows"]!!.jsonArray
            ck.eq("windows.count", ew.size, signals.windows.size)
            for ((i, wEl) in ew.withIndex()) {
                val w = signals.windows.getOrNull(i) ?: break
                val e = wEl.jsonObject
                val p = "w$i"
                ck.eq("$p.start", e["start"]!!.jsonPrimitive.int, w.window.startMinute)
                ck.eq("$p.end", e["end"]!!.jsonPrimitive.int, w.window.endMinute)
                for ((k, v) in listOf(
                    "minTemperature" to w.minTemperature, "maxTemperature" to w.maxTemperature, "meanTemperature" to w.meanTemperature,
                    "feelsLike" to w.feelsLike, "probabilityWetFromAbove" to w.probabilityWetFromAbove,
                    "probabilityWetGround" to w.probabilityWetGround, "probabilityLiquid" to w.probabilityLiquid,
                    "expectedPrecipitationMM" to w.expectedPrecipitationMM, "rawness" to w.rawness, "precipitationRate" to w.precipitationRate,
                )) ck.num("$p.$k", e[k].d(), v)
                ck.eq("$p.ground", e["ground"].s(), w.ground.name)
            }
            ck.num("trend", exp["trend"].d(), signals.trend)
            ck.eq("crossesZero", exp["crossesZero"]!!.jsonPrimitive.boolean, signals.crossesZero)
            ck.eq("hasRecentObservations", exp["hasRecentObservations"]!!.jsonPrimitive.boolean, signals.hasRecentObservations)

            val er = exp["recommendation"]?.takeIf { !it.isNull() }?.jsonObject
            val r = engine.recommend(signals, day.date, child(c["child"]!!.jsonObject))
            if (er == null || r == null) {
                ck.eq("recommendation.present", er != null, r != null)
            } else {
                ck.eq("zone", er["zone"].s(), r.zone.name)
                ck.eq("outerwear", er["outerwear"].s(), r.outerwear.name)
                ck.num("confidence", er["confidence"].d(), r.confidence)
                ck.eq("alternative", er["alternative"].s(), r.alternative?.name)
                ck.eq("packOther", er["packOther"]!!.jsonPrimitive.boolean, r.packOther)
                ck.eq("changeAtLunchTo", er["changeAtLunchTo"].s(), r.changeAtLunchTo?.name)
                ck.eq("base", er["base"].s(), r.base.name)
                ck.eq("mid", er["mid"].s(), r.mid.name)
                ck.eq("hat", er["hat"].s(), r.hat.name)
                ck.eq("mittens", er["mittens"].s(), r.mittens.name)
                ck.eq("boots", er["boots"].s(), r.boots.name)
                ck.eq("pack", er["pack"]!!.jsonArray.map { it.s() }, r.pack.map { it.name })
                for ((k, v) in listOf(
                    "probabilityWetFromAbove" to r.probabilityWetFromAbove, "probabilityWetGround" to r.probabilityWetGround,
                    "probabilityWet" to r.probabilityWet, "feelsLikeForKids" to r.feelsLikeForKids,
                    "rawColdEffect" to r.rawColdEffect, "backupNeed" to r.backupNeed,
                )) ck.num(k, er[k].d(), v)
                val es = er["scenarioShares"]!!.jsonObject.filter { it.value.d()!! > 1e-12 }
                val rs = r.scenarioShares.filter { it.value > 1e-12 }
                ck.eq("scenarioShares.keys", es.keys.toSortedSet(), rs.keys.map { it.name }.toSortedSet())
                for ((k, v) in es) ck.num("scenarioShares.$k", v.d(), rs[Outerwear.valueOf(k)])
                val ex = er["exposure"]!!.jsonObject
                ck.eq("exposure.outerwear", ex["outerwear"].s(), r.exposure.outerwear.name)
                for ((k, v) in listOf(
                    "comfortMargin" to r.exposure.comfortMargin, "coldestFeelsLike" to r.exposure.coldestFeelsLike,
                    "warmestTemperature" to r.exposure.warmestTemperature, "probabilityWet" to r.exposure.probabilityWet,
                    "rawness" to r.exposure.rawness,
                )) ck.num("exposure.$k", ex[k].d(), v)
                val why = r.outerwearWhy + r.layersWhy + r.packWhy
                ck.eq("whyKinds", er["whyKinds"]!!.jsonArray.map { it.s() }, why.map { it.kind })
                val sv = ReasonFormatter(Language.sv)
                val en = ReasonFormatter(Language.en)
                ck.eq("whySv", er["whySv"]!!.jsonArray.map { it.s() }, why.map { sv.text(it) })
                ck.eq("whyEn", er["whyEn"]!!.jsonArray.map { it.s() }, why.map { en.text(it) })
            }
            failures += ck.failures
        }
        if (failures.isNotEmpty()) fail("${failures.size} mismatches in ${cases.size} cases:\n" + failures.take(60).joinToString("\n"))
        println("Golden: ${cases.size} recommendation cases match, reason texts included")
    }

    @Test
    fun familyFitsMatchSwift() {
        val failures = ArrayList<String>()
        val cases = root["fits"]!!.jsonArray
        for (el in cases) {
            val c = el.jsonObject
            val ck = Checker(c["name"].s()!!)
            val members = c["members"]!!.jsonArray.map { mEl ->
                val m = mEl.jsonObject
                FamilyModel.Member(
                    child(m["child"]!!.jsonObject),
                    m["days"]!!.jsonArray.map { dEl ->
                        val d = dEl.jsonObject
                        val e = d["exposure"]!!.jsonObject
                        FeedbackDay(
                            exposure = DayExposure(
                                date = instant(e["date"].d()!!), outerwear = Outerwear.valueOf(e["outerwear"].s()!!),
                                comfortMargin = e["comfortMargin"].d()!!, coldestFeelsLike = e["coldestFeelsLike"].d()!!,
                                warmestTemperature = e["warmestTemperature"].d()!!, probabilityWet = e["probabilityWet"].d()!!,
                                rawness = e["rawness"].d(),
                            ),
                            reports = d["reports"]!!.jsonArray.map { rEl ->
                                val r = rEl.jsonObject
                                FeedbackReport(
                                    date = instant(r["date"].d()!!), source = FeedbackSource.valueOf(r["source"].s()!!),
                                    answer = FeedbackAnswer.valueOf(r["answer"].s()!!),
                                )
                            },
                            peersWore = d["peersWore"].s()?.let { Outerwear.valueOf(it) },
                        )
                    },
                )
            }
            val fit = FamilyModel().fit(members)
            val exp = c["expected"]!!.jsonObject
            for ((i, chEl) in exp["children"]!!.jsonArray.withIndex()) {
                val e = chEl.jsonObject
                val id = members[i].child.id
                val p = fit.profiles[id]!!
                ck.num("c$i.learnedMean", e["learnedMean"].d(), p.learned.mean)
                ck.num("c$i.learnedSD", e["learnedSD"].d(), p.learned.sd)
                ck.num("c$i.wet03", e["wet03"].d(), p.wetness.calibrate(0.3))
                ck.num("c$i.wet07", e["wet07"].d(), p.wetness.calibrate(0.7))
                val es = e["steps"]!!.jsonArray
                val rs = fit.steps[id] ?: emptyList()
                ck.eq("c$i.steps.count", es.size, rs.size)
                for ((k, sEl) in es.withIndex()) {
                    val s = sEl.jsonObject
                    val r = rs.getOrNull(k) ?: break
                    ck.num("c$i.step$k.offsetBefore", s["offsetBefore"].d(), r.offsetBefore)
                    ck.num("c$i.step$k.offsetAfter", s["offsetAfter"].d(), r.offsetAfter)
                    ck.num("c$i.step$k.sdAfter", s["sdAfter"].d(), r.sdAfter)
                    ck.eq("c$i.step$k.leaky", s["leaky"]!!.jsonPrimitive.boolean, r.leakyRainGearSuspected)
                }
            }
            ck.num("familyMean", exp["familyMean"].d(), fit.family.mean)
            ck.num("familySD", exp["familySD"].d(), fit.family.sd)
            for ((k, v) in exp["outfitShifts"]!!.jsonObject) {
                val b = fit.outfitShifts[Outerwear.valueOf(k)]
                ck.num("shift.$k.mean", v.jsonObject["mean"].d(), b?.mean)
                ck.num("shift.$k.sd", v.jsonObject["sd"].d(), b?.sd)
            }
            ck.num("rawnessMean", exp["rawnessMean"].d(), fit.rawness.mean)
            ck.num("rawnessSD", exp["rawnessSD"].d(), fit.rawness.sd)
            ck.eq("days", exp["days"]!!.jsonPrimitive.int, fit.days)
            failures += ck.failures
        }
        if (failures.isNotEmpty()) fail("${failures.size} mismatches in ${cases.size} fits:\n" + failures.take(60).joinToString("\n"))
    }
}
