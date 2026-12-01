package se.bylta.engine.clients

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.longOrNull
import se.bylta.engine.HourlyForecast
import se.bylta.engine.InstantSerializer
import se.bylta.engine.ObservedHour
import se.bylta.engine.PrecipitationType
import se.bylta.engine.RecentWeather
import se.bylta.engine.cFormat
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URI
import java.time.Instant
import kotlin.math.asin
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sqrt

/** Abstracts the network so tests can replay recorded JSON. Blocking; call it off the main thread. */
fun interface Transport {
    /** Returns the body; throws `SMHIError.Http` for non-2xx responses. */
    fun get(url: String, headers: Map<String, String>): ByteArray
}

/** java.net transport. */
class HttpTransport(private val timeoutMs: Int = 20_000) : Transport {
    override fun get(url: String, headers: Map<String, String>): ByteArray {
        val c = URI(url).toURL().openConnection() as HttpURLConnection
        try {
            c.connectTimeout = timeoutMs
            c.readTimeout = timeoutMs
            headers.forEach { (k, v) -> c.setRequestProperty(k, v) }
            val status = c.responseCode
            if (status !in 200..299) throw SMHIError.Http(status, url)
            return c.inputStream.use { it.readBytes() }
        } finally {
            c.disconnect()
        }
    }
}

sealed class SMHIError(message: String) : IOException(message) {
    class Http(val status: Int, val url: String) : SMHIError("HTTP $status for $url")
    class Decoding(val detail: String) : SMHIError("Decoding: $detail")
}

@Serializable
data class Coordinate(val latitude: Double, val longitude: Double) {
    /** Great-circle distance in km. */
    fun distance(to: Coordinate): Double {
        val o = to
        val r = 6371.0
        val rad = Math.PI / 180
        val dLat = (o.latitude - latitude) * rad
        val dLon = (o.longitude - longitude) * rad
        val a = sin(dLat / 2) * sin(dLat / 2) + cos(latitude * rad) * cos(o.latitude * rad) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * r * asin(min(1.0, sqrt(a)))
    }
}

@Serializable
data class Forecast(
    @Serializable(with = InstantSerializer::class) val createdTime: Instant,
    @Serializable(with = InstantSerializer::class) val referenceTime: Instant,
    /** The grid point SMHI answered for. */
    val point: Coordinate,
    val hours: List<HourlyForecast>,
)

@Serializable
data class Station(val id: String, val name: String, val coordinate: Coordinate, val active: Boolean)

internal val json = Json { ignoreUnknownKeys = true }

internal fun parseJson(data: ByteArray): JsonElement =
    try { json.parseToJsonElement(data.decodeToString()) } catch (e: Exception) { throw SMHIError.Decoding(e.message ?: "invalid JSON") }

internal fun JsonElement?.doubleOrNullValue(): Double? = (this as? JsonPrimitive)?.takeIf { it !is JsonNull }?.doubleOrNull

internal fun parseInstant(s: String): Instant =
    try { Instant.parse(s) } catch (e: Exception) { throw SMHIError.Decoding("date $s") }

/**
 * SMHI open data: snow1g v1 point forecast, and metobs hourly air temperature (parameter 1) and precipitation
 * (parameter 7) from the nearest active station, period `latest-day`.
 */
class SMHIClient(
    private val transport: Transport = HttpTransport(),
    /** Stations further away than this are not representative. */
    val maxStationDistanceKm: Double = 40.0,
) {
    private val stationCache = HashMap<Int, List<Station>>()

    data class StationObservations(
        val weather: RecentWeather,
        val temperatureStation: RecentWeather.StationRef?,
        val precipitationStation: RecentWeather.StationRef?,
    )

    data class FetchedForecast(val forecast: Forecast, val raw: ByteArray)
    data class FetchedRecent(val weather: RecentWeather, val raw: List<ByteArray>)

    private fun fetch(url: String): ByteArray = transport.get(url, emptyMap())

    fun forecast(at: Coordinate): FetchedForecast {
        val data = fetch(forecastURL(at))
        return FetchedForecast(parseForecast(data), data)
    }

    @Synchronized
    fun stations(parameter: Int): List<Station> {
        stationCache[parameter]?.let { return it }
        val list = parseStations(fetch(stationsURL(parameter)))
        stationCache[parameter] = list
        return list
    }

    /** Like `recentWeather`, but says which stations were used and their distances, for fusion. */
    fun stationObservations(near: Coordinate): StationObservations {
        val w = recentWeather(near).weather
        fun ref(s: Station?) = s?.let { RecentWeather.StationRef(it.name, it.coordinate.distance(near)) }
        val t = nearest(stations(1), near, maxStationDistanceKm)
        val p = nearest(stations(7), near, maxStationDistanceKm)
        return StationObservations(w, ref(t), ref(p))
    }

    /** Last ~24 h from the nearest active stations; `RecentWeather.unknown` if none is close enough. */
    fun recentWeather(near: Coordinate): FetchedRecent {
        val tempStation = nearest(stations(1), near, maxStationDistanceKm)
        val precStation = nearest(stations(7), near, maxStationDistanceKm)
        if (tempStation == null && precStation == null) return FetchedRecent(RecentWeather.unknown, emptyList())
        val tData = tempStation?.let { runCatching { fetch(observationsURL(1, it.id)) }.getOrNull() }
        val pData = precStation?.let { runCatching { fetch(observationsURL(7, it.id)) }.getOrNull() }
        if (tData == null && pData == null) return FetchedRecent(RecentWeather.unknown, emptyList())
        val weather = parseObservations(tData, pData, tempStation?.name ?: precStation?.name)
        return FetchedRecent(weather, listOfNotNull(tData, pData))
    }

    companion object {
        const val forecastBase = "https://opendata-download-metfcst.smhi.se/api/category/snow1g/version/1/geotype/point"
        const val metobsBase = "https://opendata-download-metobs.smhi.se/api/version/1.0/parameter"
        const val missing = 9999.0

        fun forecastURL(c: Coordinate): String =
            "$forecastBase/lon/${cFormat(c.longitude, 4)}/lat/${cFormat(c.latitude, 4)}/data.json"

        fun stationsURL(parameter: Int) = "$metobsBase/$parameter.json"

        fun observationsURL(parameter: Int, station: String) = "$metobsBase/$parameter/station/$station/period/latest-day/data.json"

        fun parseForecast(data: ByteArray): Forecast {
            val root = parseJson(data) as? JsonObject ?: throw SMHIError.Decoding("not an object")
            try {
                val coords = root["geometry"]!!.jsonObject["coordinates"]!!.jsonArray.map { it.jsonPrimitive.doubleOrNull!! }
                if (coords.size < 2) throw SMHIError.Decoding("geometry")
                val hours = root["timeSeries"]!!.jsonArray.mapNotNull { stepEl ->
                    val s = stepEl.jsonObject
                    val time = parseInstant(s["time"]!!.jsonPrimitive.content)
                    val intervalStart = (s["intervalParametersStartTime"] as? JsonPrimitive)?.takeIf { it !is JsonNull }?.content?.let(::parseInstant)
                    val d = s["data"]!!.jsonObject
                    fun v(k: String): Double? = d[k].doubleOrNullValue()?.takeIf { it != missing }
                    val t = v("air_temperature") ?: return@mapNotNull null
                    val frozen = v("precipitation_frozen_part")?.let { if (it < 0) null else it / 100 }
                    HourlyForecast(
                        time = time,
                        intervalStart = intervalStart ?: time.minusSeconds(3600),
                        temperature = t,
                        relativeHumidity = v("relative_humidity"),
                        windSpeed = v("wind_speed") ?: 0.0,
                        windGust = v("wind_speed_of_gust"),
                        precipitationMean = max(0.0, v("precipitation_amount_mean") ?: 0.0),
                        precipitationMax = v("precipitation_amount_max"),
                        probabilityOfPrecipitation = v("probability_of_precipitation")?.let { min(max(it / 100, 0.0), 1.0) },
                        frozenFraction = frozen,
                        precipitationType = PrecipitationType.fromSmhiCode(v("predominant_precipitation_type_at_surface")?.toInt()),
                        cloudCover = v("cloud_area_fraction"),
                    )
                }
                return Forecast(
                    createdTime = parseInstant(root["createdTime"]!!.jsonPrimitive.content),
                    referenceTime = parseInstant(root["referenceTime"]!!.jsonPrimitive.content),
                    point = Coordinate(coords[1], coords[0]),
                    hours = hours,
                )
            } catch (e: SMHIError) {
                throw e
            } catch (e: Exception) {
                throw SMHIError.Decoding(e.toString())
            }
        }

        fun parseStations(data: ByteArray): List<Station> {
            try {
                val root = parseJson(data).jsonObject
                return root["station"]!!.jsonArray.map {
                    val s = it.jsonObject
                    Station(
                        id = s["key"]!!.jsonPrimitive.content,
                        name = s["name"]!!.jsonPrimitive.content,
                        coordinate = Coordinate(s["latitude"]!!.jsonPrimitive.doubleOrNull!!, s["longitude"]!!.jsonPrimitive.doubleOrNull!!),
                        active = s["active"]!!.jsonPrimitive.booleanOrNull!!,
                    )
                }
            } catch (e: SMHIError) {
                throw e
            } catch (e: Exception) {
                throw SMHIError.Decoding(e.toString())
            }
        }

        fun nearest(stations: List<Station>, to: Coordinate, maxKm: Double): Station? {
            var best: Pair<Station, Double>? = null
            for (s in stations) {
                if (!s.active) continue
                val d = s.coordinate.distance(to)
                if (d > maxKm) continue
                if (best == null || d < best.second) best = s to d
            }
            return best?.first
        }

        fun parseObservations(temperature: ByteArray?, precipitation: ByteArray?, stationName: String?): RecentWeather {
            fun values(d: ByteArray?): Map<Instant, Double> {
                if (d == null) return emptyMap()
                val out = LinkedHashMap<Instant, Double>()
                try {
                    val root = parseJson(d).jsonObject
                    val arr = root["value"] as? JsonArray ?: return out
                    for (el in arr) {
                        val o = el.jsonObject
                        val date = o["date"]!!.jsonPrimitive.longOrNull!!
                        val x = o["value"]!!.jsonPrimitive.content.toDoubleOrNull() ?: continue
                        out[Instant.ofEpochMilli(date)] = x
                    }
                } catch (e: SMHIError) {
                    throw e
                } catch (e: Exception) {
                    throw SMHIError.Decoding(e.toString())
                }
                return out
            }
            val t = values(temperature)
            val p = values(precipitation)
            val hours = (t.keys + p.keys).map { ObservedHour(it, t[it], p[it]) }
            return RecentWeather(hours, stationName)
        }
    }
}
