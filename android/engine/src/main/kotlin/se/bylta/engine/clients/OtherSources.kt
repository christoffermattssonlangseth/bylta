package se.bylta.engine.clients

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import se.bylta.engine.ForecastSource
import se.bylta.engine.HourlyForecast
import se.bylta.engine.ObservedHour
import se.bylta.engine.PrecipitationType
import se.bylta.engine.RecentWeather
import se.bylta.engine.SourceForecast
import se.bylta.engine.cFormat
import java.time.Instant
import java.time.LocalDateTime
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import kotlin.math.min

/** Yr (MET Norway Locationforecast 2.0). MET's terms require a User-Agent identifying the app and its maker. */
class YrClient(private val transport: Transport = HttpTransport()) {

    fun forecast(at: Coordinate): SourceForecast = parse(transport.get(url(at), mapOf("User-Agent" to userAgent)))

    companion object {
        const val userAgent = "Bylta/0.1 github.com/christoffermattssonlangseth/bylta"

        /** MET asks for at most 4 decimals. */
        fun url(c: Coordinate): String =
            "https://api.met.no/weatherapi/locationforecast/2.0/complete?lat=${cFormat(c.latitude, 4)}&lon=${cFormat(c.longitude, 4)}"

        /** `next_1_hours` covers [t, t+1h]; it is moved to t+1h, so precipitation is for the hour ending at `time`. */
        fun parse(data: ByteArray): SourceForecast {
            try {
                val steps = parseJson(data).jsonObject["properties"]!!.jsonObject["timeseries"]!!.jsonArray.map { it.jsonObject }
                val times = steps.map { parseInstant(it["time"]!!.jsonPrimitive.content) }
                val hours = ArrayList<HourlyForecast>()
                for (i in steps.indices) {
                    val sData = steps[i]["data"]!!.jsonObject
                    val d = details(sData["instant"]!!.jsonObject["details"])
                    val t = d["air_temperature"] ?: continue
                    val prev = if (i > 0 && times[i - 1].plusSeconds(3600) == times[i])
                        steps[i - 1]["data"]!!.jsonObject["next_1_hours"] as? JsonObject else null
                    if (i > 0 && prev == null) break
                    val pd = details(prev?.get("details"))
                    val symbol = ((prev?.get("summary") as? JsonObject)?.get("symbol_code") as? JsonPrimitive)?.content ?: ""
                    val p10 = d["air_temperature_percentile_10"]
                    val p90 = d["air_temperature_percentile_90"]
                    val spread = if (p10 != null && p90 != null) (p90 - p10) / 2.563 else null
                    hours.add(
                        HourlyForecast(
                            time = times[i], temperature = t, relativeHumidity = d["relative_humidity"],
                            windSpeed = d["wind_speed"] ?: 0.0, windGust = d["wind_speed_of_gust"],
                            precipitationMean = pd["precipitation_amount"] ?: 0.0, precipitationMax = pd["precipitation_amount_max"],
                            probabilityOfPrecipitation = pd["probability_of_precipitation"]?.let { it / 100 },
                            frozenFraction = frozenFraction(symbol), precipitationType = type(symbol),
                            cloudCover = d["cloud_area_fraction"]?.let { it / 100 * 8 },
                            temperatureSpread = spread,
                        ),
                    )
                }
                return SourceForecast(ForecastSource.yr, hours)
            } catch (e: SMHIError) {
                throw e
            } catch (e: Exception) {
                throw SMHIError.Decoding(e.toString())
            }
        }

        private fun details(el: kotlinx.serialization.json.JsonElement?): Map<String, Double> {
            val o = el as? JsonObject ?: return emptyMap()
            val out = HashMap<String, Double>()
            for ((k, v) in o) v.doubleOrNullValue()?.let { out[k] = it }
            return out
        }

        fun frozenFraction(symbol: String): Double? = when {
            symbol.contains("sleet") -> 0.5
            symbol.contains("snow") -> 0.95
            symbol.contains("rain") -> 0.0
            else -> null
        }

        fun type(symbol: String): PrecipitationType = when {
            symbol.contains("sleet") -> PrecipitationType.rainSnowMix
            symbol.contains("snow") -> PrecipitationType.snow
            symbol.contains("rain") -> PrecipitationType.rain
            else -> PrecipitationType.none
        }
    }
}

/** Open-Meteo (ECMWF, DWD ICON and others; free, no key). */
class OpenMeteoClient(private val transport: Transport = HttpTransport()) {

    fun forecast(at: Coordinate): SourceForecast = parse(transport.get(url(at), emptyMap()))

    /** The last 24 hours as the models computed them at this exact point. */
    fun hindcast(at: Coordinate, now: Instant = Instant.now()): RecentWeather =
        parseHindcast(transport.get(hindcastURL(at), emptyMap()), now)

    companion object {
        fun url(c: Coordinate): String {
            val vars = "temperature_2m,relative_humidity_2m,precipitation,precipitation_probability,snowfall,rain,cloud_cover,wind_speed_10m,weather_code"
            return "https://api.open-meteo.com/v1/forecast?latitude=${cFormat(c.latitude, 4)}&longitude=${cFormat(c.longitude, 4)}&hourly=$vars&wind_speed_unit=ms&timezone=GMT&forecast_days=3"
        }

        fun hindcastURL(c: Coordinate): String =
            "https://api.open-meteo.com/v1/forecast?latitude=${cFormat(c.latitude, 4)}&longitude=${cFormat(c.longitude, 4)}&hourly=temperature_2m,precipitation&past_days=1&forecast_days=1&timezone=GMT"

        fun parseHindcast(data: ByteArray, now: Instant): RecentWeather {
            val f = parse(data)
            val from = now.minusSeconds(24 * 3600)
            val hours = f.hours.filter { it.time <= now && it.time > from }
                .map { ObservedHour(it.time, it.temperature, it.precipitationMean) }
            return RecentWeather(hours, null)
        }

        private val fmt = DateTimeFormatter.ofPattern("yyyy-MM-dd'T'HH:mm")

        /** Precipitation is the preceding hour's sum; snowfall in cm, 7 cm of snow = 10 mm of water. */
        fun parse(data: ByteArray): SourceForecast {
            try {
                val h = parseJson(data).jsonObject["hourly"]!!.jsonObject
                fun arr(k: String): List<Double?>? = (h[k] as? JsonArray)?.map { it.doubleOrNullValue() }
                val time = h["time"]!!.jsonArray.map { it.jsonPrimitive.content }
                val temp = arr("temperature_2m") ?: throw SMHIError.Decoding("temperature_2m")
                val rh = arr("relative_humidity_2m")
                val precip = arr("precipitation")
                val pop = arr("precipitation_probability")
                val snowfall = arr("snowfall")
                val cloud = arr("cloud_cover")
                val wind = arr("wind_speed_10m")
                fun at(a: List<Double?>?, i: Int): Double? = a?.let { if (i < it.size) it[i] else null }
                val hours = time.indices.mapNotNull { i ->
                    val t = runCatching { LocalDateTime.parse(time[i], fmt).toInstant(ZoneOffset.UTC) }.getOrNull() ?: return@mapNotNull null
                    val temperature = at(temp, i) ?: return@mapNotNull null
                    val p = at(precip, i) ?: 0.0
                    val snowWater = (at(snowfall, i) ?: 0.0) * 10 / 7
                    val frozen = if (p > 0) min(1.0, snowWater / p) else null
                    HourlyForecast(
                        time = t, temperature = temperature, relativeHumidity = at(rh, i),
                        windSpeed = at(wind, i) ?: 0.0, precipitationMean = p,
                        probabilityOfPrecipitation = at(pop, i)?.let { it / 100 },
                        frozenFraction = frozen,
                        precipitationType = frozen?.let { if (it > 0.8) PrecipitationType.snow else if (it > 0.2) PrecipitationType.rainSnowMix else PrecipitationType.rain }
                            ?: PrecipitationType.none,
                        cloudCover = at(cloud, i)?.let { it / 100 * 8 },
                    )
                }
                return SourceForecast(ForecastSource.openMeteo, hours)
            } catch (e: SMHIError) {
                throw e
            } catch (e: Exception) {
                throw SMHIError.Decoding(e.toString())
            }
        }
    }
}
