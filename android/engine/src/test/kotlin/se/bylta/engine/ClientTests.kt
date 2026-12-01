package se.bylta.engine

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import se.bylta.engine.clients.Coordinate
import se.bylta.engine.clients.OpenMeteoClient
import se.bylta.engine.clients.SMHIClient
import se.bylta.engine.clients.SMHIError
import se.bylta.engine.clients.Transport
import se.bylta.engine.clients.YrClient
import java.time.Instant
import kotlin.math.abs

fun fixture(name: String): ByteArray = GoldenTest::class.java.classLoader.getResource("fixtures/$name.json")!!.readBytes()

/** Replays recorded responses by URL suffix; everything else is a 404. */
class ReplayTransport(val routes: Map<String, String>) : Transport {
    override fun get(url: String, headers: Map<String, String>): ByteArray {
        for ((suffix, name) in routes) if (url.endsWith(suffix)) return fixture(name)
        throw SMHIError.Http(404, url)
    }
}

val stockholm = Coordinate(59.33, 18.06)
fun iso(s: String): Instant = Instant.parse(s)

val replay = ReplayTransport(
    mapOf(
        "snow1g/version/1/geotype/point/lon/18.0600/lat/59.3300/data.json" to "snow1g_stockholm",
        "parameter/1.json" to "metobs_stations_param1",
        "parameter/7.json" to "metobs_stations_param7",
        "parameter/1/station/98230/period/latest-day/data.json" to "metobs_temp_latestday",
        "parameter/7/station/98230/period/latest-day/data.json" to "metobs_precip_latestday",
    ),
)

class ForecastParsingTests {
    @Test fun parsesRecordedSnow1gResponse() {
        val f = SMHIClient.parseForecast(fixture("snow1g_stockholm"))
        assertEquals(88, f.hours.size)
        assertEquals(iso("2026-11-30T08:03:06Z"), f.createdTime)
        assertTrue(abs(f.point.latitude - 59.33036) < 1e-6)
        val first = f.hours[0]
        assertEquals(iso("2026-11-30T08:00:00Z"), first.time)
        assertEquals(iso("2026-11-30T07:00:00Z"), first.intervalStart)
        assertEquals(1.9, first.temperature, 0.0)
        assertEquals(91.0, first.relativeHumidity!!, 0.0)
        assertEquals(4.2, first.windSpeed, 0.0)
        assertEquals(0.1, first.precipitationMean, 0.0)
        assertEquals(0.23, first.probabilityOfPrecipitation!!, 0.0)
        assertEquals(0.47, first.frozenFraction!!, 0.0)
        assertEquals(PrecipitationType.wetSnow, first.precipitationType)
        assertEquals(8.0, first.cloudCover!!, 0.0)
    }

    @Test fun handlesMissingValuesAndNoPrecipitationSentinel() {
        val f = SMHIClient.parseForecast(fixture("snow1g_edgecases"))
        assertEquals(3, f.hours.size)
        assertNull(f.hours[1].relativeHumidity)
        assertNull(f.hours[2].frozenFraction)
        assertEquals(PrecipitationType.none, f.hours[2].precipitationType)
    }

    @Test fun laterStepsAreCoarser() {
        val last = SMHIClient.parseForecast(fixture("snow1g_stockholm")).hours.last()
        assertEquals(12L * 3600, last.time.epochSecond - last.intervalStart.epochSecond)
    }

    @Test(expected = SMHIError::class) fun rejectsGarbage() { SMHIClient.parseForecast("<html>404</html>".toByteArray()) }

    @Test fun forecastURL() {
        assertEquals(
            "https://opendata-download-metfcst.smhi.se/api/category/snow1g/version/1/geotype/point/lon/18.0600/lat/59.3300/data.json",
            SMHIClient.forecastURL(stockholm),
        )
    }
}

class ObservationParsingTests {
    @Test fun picksNearestActiveStation() {
        val stations = SMHIClient.parseStations(fixture("metobs_stations_param1"))
        assertTrue(stations.any { !it.active })
        val s = SMHIClient.nearest(stations, stockholm, 40.0)!!
        assertEquals("98230", s.id)
        assertEquals("Stockholm-Observatoriekullen A", s.name)
    }

    @Test fun noStationWithinRange() {
        val stations = SMHIClient.parseStations(fixture("metobs_stations_param1"))
        assertNull(SMHIClient.nearest(stations, Coordinate(57.5, 20.5), 40.0))
    }

    @Test fun mergesTemperatureAndPrecipitation() {
        val w = SMHIClient.parseObservations(fixture("metobs_temp_latestday"), fixture("metobs_precip_latestday"), "Obs")
        assertEquals(25, w.hours.size)
        assertEquals(2.2, w.hours.first().temperature!!, 0.0)
        assertTrue(w.hours.all { it.temperature != null && it.precipitation != null })
        assertEquals(w.hours.map { it.time }.sorted(), w.hours.map { it.time })
        assertEquals(1.6, w.latestTemperature!!, 0.0)
        assertTrue(w.liquidPrecipitation() > 0)
    }

    @Test fun missingPrecipitationStationStillGivesTemperatures() {
        val w = SMHIClient.parseObservations(fixture("metobs_temp_latestday"), null, null)
        assertEquals(25, w.hours.size)
        assertTrue(w.hours.all { it.precipitation == null })
    }
}

class ClientTests {
    @Test fun fetchesForecastAndRecentWeather() {
        val client = SMHIClient(replay)
        val f = client.forecast(stockholm)
        assertEquals(88, f.forecast.hours.size)
        assertTrue(f.raw.isNotEmpty())
        val r = client.recentWeather(stockholm)
        assertEquals("Stockholm-Observatoriekullen A", r.weather.stationName)
        assertEquals(25, r.weather.hours.size)
        assertEquals(2, r.raw.size)
    }

    @Test fun failingPrecipitationStationKeepsTemperatures() {
        val routes = replay.routes - "parameter/7/station/98230/period/latest-day/data.json"
        val r = SMHIClient(ReplayTransport(routes)).recentWeather(stockholm)
        assertEquals(25, r.weather.hours.size)
        assertTrue(r.weather.hours.all { it.temperature != null && it.precipitation == null })
    }

    @Test(expected = SMHIError::class) fun httpErrorsSurface() { SMHIClient(ReplayTransport(emptyMap())).forecast(stockholm) }

    @Test fun farFromStationsGivesUnknownRecentWeather() {
        assertFalse(SMHIClient(replay).recentWeather(Coordinate(57.5, 20.5)).weather.hasData)
    }

    @Test fun recordedDataRunsThroughTheEngine() {
        val client = SMHIClient(replay)
        val forecast = client.forecast(stockholm).forecast
        val recent = client.recentWeather(stockholm).weather
        val day = DayInput(date = iso("2026-12-01T06:00:00Z"), forecast = forecast.hours, recent = recent)
        val r = RecommendationEngine().recommend(day, ChildProfile(name = "Test", ageYears = 4))!!
        assertTrue(r.zone != DecisionZone.wet)
        assertEquals(setOf(Outerwear.winterOverall, Outerwear.linedRainGear), setOf(r.outerwear, r.alternative))
        assertTrue(r.packOther)
        assertTrue(ReasonFormatter(Language.sv).text(r.outerwearWhy[0]).isNotEmpty())
    }

    @Test fun reportsStationsAndDistances() {
        val o = SMHIClient(replay).stationObservations(stockholm)
        assertEquals("Stockholm-Observatoriekullen A", o.temperatureStation?.name)
        assertTrue((o.temperatureStation?.distanceKm ?: 99.0) < 2)
        assertEquals(25, o.weather.hours.size)
    }
}

class OtherSourceTests {
    @Test fun yrParsesRecordedResponse() {
        val f = YrClient.parse(fixture("yr_stockholm"))
        assertEquals(ForecastSource.yr, f.source)
        assertTrue(f.hours.size >= 20)
        val first = f.hours.first()
        assertEquals(iso("2026-11-30T09:00:00Z"), first.time)
        assertEquals(2.0, first.temperature, 0.0)
        assertEquals(88.5, first.relativeHumidity!!, 0.0)
        assertTrue(abs((first.cloudCover ?: 0.0) - 95.8 / 100 * 8) < 1e-9)
        assertTrue(abs((first.temperatureSpread ?: 0.0) - 1.6 / 2.563) < 1e-6)
    }

    @Test fun yrPrecipitationIsShiftedToTheHourItEnds() {
        val h = YrClient.parse(fixture("yr_stockholm")).hours.first { it.time == iso("2026-12-01T07:00:00Z") }
        assertEquals(0.2, h.precipitationMean, 0.0)
        assertEquals(0.0, h.frozenFraction!!, 0.0)
        assertEquals(PrecipitationType.rain, h.precipitationType)
    }

    @Test fun yrSymbolCodes() {
        assertEquals(0.95, YrClient.frozenFraction("heavysnowshowers_day")!!, 0.0)
        assertEquals(0.5, YrClient.frozenFraction("lightsleet")!!, 0.0)
        assertEquals(0.0, YrClient.frozenFraction("rain")!!, 0.0)
        assertNull(YrClient.frozenFraction("cloudy"))
    }

    @Test fun yrUrlUsesFourDecimals() {
        assertEquals(
            "https://api.met.no/weatherapi/locationforecast/2.0/complete?lat=59.3293&lon=18.0686",
            YrClient.url(Coordinate(59.329323, 18.068581)),
        )
        assertTrue(YrClient.userAgent.startsWith("Bylta/") && YrClient.userAgent.contains("github.com"))
    }

    @Test fun openMeteoParsesRecordedResponse() {
        val f = OpenMeteoClient.parse(fixture("openmeteo_stockholm"))
        assertEquals(ForecastSource.openMeteo, f.source)
        assertEquals(72, f.hours.size)
        val h = f.hours.first { it.time == iso("2026-11-30T08:00:00Z") }
        assertEquals(1.9, h.temperature, 0.0)
        assertEquals(0.5, h.precipitationMean, 0.0)
        assertEquals(0.0, h.frozenFraction!!, 0.0)
    }

    @Test fun hindcastKeepsOnlyThePast24Hours() {
        val w = OpenMeteoClient.parseHindcast(fixture("openmeteo_hindcast_stockholm"), iso("2026-11-30T09:30:00Z"))
        assertEquals(24, w.hours.size)
        assertEquals(iso("2026-11-30T09:00:00Z"), w.hours.last().time)
        assertTrue(w.hours.all { it.temperature != null && it.precipitation != null })
        assertEquals(3.9, w.hours.first { it.time == iso("2026-11-29T22:00:00Z") }.temperature!!, 0.0)
        assertTrue(OpenMeteoClient.hindcastURL(Coordinate(59.5, 18.07)).contains("past_days=1"))
    }

    @Test fun recordedSourcesBlendIntoOneForecast() {
        val smhi = SourceForecast(ForecastSource.smhi, SMHIClient.parseForecast(fixture("snow1g_stockholm")).hours)
        val blended = ForecastBlender().blend(listOf(smhi, YrClient.parse(fixture("yr_stockholm")), OpenMeteoClient.parse(fixture("openmeteo_stockholm"))))
        assertEquals(smhi.hours.size, blended.size)
        val h = blended.first { it.time == iso("2026-11-30T10:00:00Z") }
        assertEquals(3, h.sources)
        assertNotNull(h.temperatureSpread)
    }
}

class SerializationTests {
    @Test fun childProfileRoundTrips() {
        val c = ChildProfile(name = "Alfred", ageYears = 4, ownedItems = Garment.defaultOwned, overallWaterColumn = 8000.0)
        val j = kotlinx.serialization.json.Json.encodeToString(ChildProfile.serializer(), c)
        assertEquals(c, kotlinx.serialization.json.Json.decodeFromString(ChildProfile.serializer(), j))
    }

    @Test fun recommendationAndSignalsRoundTrip() {
        val day = DayInput(date = iso("2026-12-01T06:00:00Z"), forecast = SMHIClient.parseForecast(fixture("snow1g_stockholm")).hours)
        val engine = RecommendationEngine()
        val signals = engine.signals(day)
        val r = engine.recommend(signals, day.date, ChildProfile(name = "A", ageYears = 2, ownedItems = setOf(Garment.Outer(Outerwear.winterOverall))))!!
        val j = kotlinx.serialization.json.Json
        assertEquals(r, j.decodeFromString(ChildRecommendation.serializer(), j.encodeToString(ChildRecommendation.serializer(), r)))
        assertEquals(signals, j.decodeFromString(DaySignals.serializer(), j.encodeToString(DaySignals.serializer(), signals)))
        assertTrue(r.outerwearWhy.isNotEmpty() && r.layersWhy.any { it is Reason.NotOwned })
    }

    @Test fun garmentKeysRoundTrip() {
        for (g in Garment.all) assertEquals(g, Garment.fromKey(g.key))
    }

    @Test fun cFormatMatchesC() {
        assertEquals("0.2", cFormat(0.25, 1))
        assertEquals("0.3", cFormat(0.35, 1)) // 0.35 is 0.34999… in binary
        assertEquals("18.0600", cFormat(18.06, 4))
        assertEquals(3.0, 2.5.swiftRounded(), 0.0)
        assertEquals(-3.0, (-2.5).swiftRounded(), 0.0)
    }

    @Test fun erfcAgreesWithTheSlowReference() {
        var x = -7.0
        while (x <= 7.0) {
            val a = erfc(x)
            val b = erfcReference(x)
            assertTrue("x=$x fast=$a ref=$b", abs(a - b) <= 2e-15 * kotlin.math.max(1.0, 0.0) || abs(a - b) <= 1e-13 * abs(b))
            x += 0.001
        }
    }

    @Test fun normalCdf() {
        assertEquals(0.5, Physics.normalCDF(0.0), 1e-15)
        assertEquals(0.8413447460685429, Physics.normalCDF(1.0), 1e-15)
        assertEquals(0.022750131948179195, Physics.normalCDF(-2.0), 1e-16)
        assertEquals(2.866515718791939e-7, Physics.normalCDF(-5.0), 1e-20)
        assertEquals(1.0 - 2.866515718791939e-7, Physics.normalCDF(5.0), 1e-15)
    }
}
