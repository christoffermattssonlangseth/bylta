package se.bylta.app.data

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.location.Geocoder
import android.location.Location
import android.location.LocationManager
import android.os.Build
import android.os.CancellationSignal
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.Serializable
import se.bylta.engine.DayInput
import se.bylta.engine.ForecastBlender
import se.bylta.engine.ForecastSource
import se.bylta.engine.HourlyForecast
import se.bylta.engine.ObservationFusion
import se.bylta.engine.RecentWeather
import se.bylta.engine.SourceForecast
import se.bylta.engine.SourceSkill
import se.bylta.engine.clients.Coordinate
import se.bylta.engine.clients.OpenMeteoClient
import se.bylta.engine.clients.SMHIClient
import se.bylta.engine.clients.YrClient
import java.io.File
import java.time.Duration
import java.time.Instant
import java.time.ZoneId
import java.util.Locale
import kotlin.coroutines.resume

@Serializable
data class WeatherCache(
    val hours: List<HourlyForecast> = emptyList(),
    val recent: RecentWeather = RecentWeather(hours = emptyList()),
    val fetchedAtMillis: Long? = null,
    val latitude: Double? = null,
    val longitude: Double? = null,
    val usedDeviceLocation: Boolean = false,
    val placeName: String? = null,
    val sources: List<String> = emptyList(),
    val skill: SourceSkill = SourceSkill(),
    /** Each provider's own last forecast, kept so it can be scored once the hours have been observed. */
    val lastSources: List<SourceForecast> = emptyList(),
    val lastSourcesLat: Double? = null,
    val lastSourcesLon: Double? = null,
)

data class WeatherState(val cache: WeatherCache = WeatherCache(), val loading: Boolean = false, val error: String? = null) {
    val fetchedAt: Instant? get() = cache.fetchedAtMillis?.let(Instant::ofEpochMilli)
    val sources: List<ForecastSource> get() = cache.sources.mapNotNull { s -> ForecastSource.entries.firstOrNull { it.name == s } }
    val isStale: Boolean get() = fetchedAt?.let { Duration.between(it, Instant.now()).toHours() >= 3 } ?: true
}

/** SMHI as the backbone, Yr and Open-Meteo blended in, stations fused with the model at your point. Cached for offline use. */
object WeatherRepository {
    /** Stockholm, used only if we have neither a location nor a saved preschool. */
    private val fallback = Coordinate(latitude = 59.3293, longitude = 18.0686)
    private lateinit var file: File
    private lateinit var app: Context
    private val mutex = Mutex()
    private val _state = MutableStateFlow(WeatherState())
    val state: StateFlow<WeatherState> = _state

    fun init(context: Context) {
        app = context.applicationContext
        file = File(context.filesDir, "weather.json")
        val c = runCatching { Store.json.decodeFromString(WeatherCache.serializer(), file.readText()) }.getOrNull()
        if (c != null) _state.value = WeatherState(c)
    }

    suspend fun refreshIfStale() { if (_state.value.isStale || _state.value.cache.sources.isEmpty()) refresh() }

    suspend fun refresh() = mutex.withLock {
        _state.value = _state.value.copy(loading = true)
        val old = _state.value.cache
        try {
            var fromDevice = false
            val coordinate = (if (Settings.locationMode == 0) deviceLocation() else null)
                ?.let { fromDevice = true; Coordinate(it.latitude, it.longitude) }
                ?: Settings.preschool?.let { Coordinate(it.first, it.second) }
                ?: fallback
            val next = withContext(Dispatchers.IO) {
                coroutineScope {
                    val smhi = SMHIClient()
                    val fc = async { smhi.forecast(coordinate) }
                    val yr = async { runCatching { YrClient().forecast(coordinate) }.getOrNull() }
                    val om = async { runCatching { OpenMeteoClient().forecast(coordinate) }.getOrNull() }
                    val st = async { runCatching { smhi.stationObservations(coordinate) }.getOrNull() }
                    val pt = async { runCatching { OpenMeteoClient().hindcast(coordinate) }.getOrNull() }
                    val forecast = fc.await().forecast
                    val others = listOfNotNull(yr.await(), om.await())
                    val stations = st.await()
                    val stationWeather = stations?.weather ?: RecentWeather(hours = emptyList())
                    val recent = ObservationFusion().fuse(station = stationWeather, point = pt.await() ?: RecentWeather(hours = emptyList()),
                                                          temperatureStation = stations?.temperatureStation,
                                                          precipitationStation = stations?.precipitationStation)
                    // Score earlier forecasts against real station measurements only, for (roughly) this place.
                    val sameSpot = old.lastSourcesLat != null && old.lastSourcesLon != null &&
                        Coordinate(old.lastSourcesLat, old.lastSourcesLon).distance(coordinate) < 10
                    var skill = old.skill
                    if (stationWeather.hasData && old.lastSources.isNotEmpty() && sameSpot) skill = skill.updated(old.lastSources, stationWeather)
                    val all = listOf(SourceForecast(source = ForecastSource.smhi, hours = forecast.hours)) + others
                    var hours = ForecastBlender(skill).blend(all)
                    val now = Instant.now()
                    val lastSources = all.map { sf -> sf.copy(hours = sf.hours.filter { it.time > now && Duration.between(now, it.time).toHours() < 36 }) }
                    // Keep today's earlier hours from the previous fetch, so passed windows still have data at pickup.
                    hours.firstOrNull()?.time?.let { first ->
                        hours = old.hours.filter { it.time < first && it.time > first.minus(Duration.ofHours(30)) } + hours
                    }
                    WeatherCache(hours = hours, recent = recent, fetchedAtMillis = System.currentTimeMillis(),
                                 latitude = coordinate.latitude, longitude = coordinate.longitude, usedDeviceLocation = fromDevice,
                                 placeName = placeName(coordinate) ?: old.placeName, sources = all.map { it.source.name },
                                 skill = skill, lastSources = lastSources,
                                 lastSourcesLat = coordinate.latitude, lastSourcesLon = coordinate.longitude)
                }
            }
            runCatching { file.writeText(Store.json.encodeToString(WeatherCache.serializer(), next)) }
            _state.value = WeatherState(next)
        } catch (e: Exception) {
            _state.value = _state.value.copy(loading = false,
                error = Settings.t("Kunde inte hämta prognosen. Visar senast sparade.", "Couldn't fetch the forecast. Showing the last saved one."))
        }
    }

    fun dayInput(date: Instant): DayInput? {
        val c = _state.value.cache
        if (c.hours.isEmpty()) return null
        return DayInput(date = date, timeZone = ZoneId.systemDefault(), forecast = c.hours, recent = c.recent,
                        ground = Settings.ground, windows = Settings.windows)
    }

    fun hasLocationPermission() =
        app.checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED

    /** One-shot coarse location; null on denial, error or timeout (callers fall back to the preschool). */
    @SuppressLint("MissingPermission")
    private suspend fun deviceLocation(): Location? {
        if (!hasLocationPermission()) return null
        val lm = app.getSystemService(LocationManager::class.java) ?: return null
        val provider = listOf(LocationManager.NETWORK_PROVIDER, LocationManager.FUSED_PROVIDER, LocationManager.GPS_PROVIDER)
            .firstOrNull { runCatching { lm.isProviderEnabled(it) }.getOrDefault(false) } ?: return null
        val last = runCatching { lm.getLastKnownLocation(provider) }.getOrNull()
        if (last != null && Duration.ofMillis(System.currentTimeMillis() - last.time).toMinutes() < 30) return last
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return last
        return withTimeoutOrNull(8_000) {
            suspendCancellableCoroutine { cont ->
                val cancel = CancellationSignal()
                cont.invokeOnCancellation { cancel.cancel() }
                lm.getCurrentLocation(provider, cancel, app.mainExecutor) { l -> if (cont.isActive) cont.resume(l ?: last) }
            }
        } ?: last
    }

    /** A neighbourhood or town name from Android's geocoder (nothing is sent to the weather services). */
    @Suppress("DEPRECATION")
    private fun placeName(c: Coordinate): String? = runCatching {
        Geocoder(app, Locale.getDefault()).getFromLocation(c.latitude, c.longitude, 1)?.firstOrNull()
            ?.let { it.subLocality ?: it.locality ?: it.featureName }
    }.getOrNull()
}
