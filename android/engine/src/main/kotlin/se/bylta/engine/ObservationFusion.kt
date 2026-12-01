package se.bylta.engine

import java.time.Instant

/** Fuses station observations with a model hindcast at the exact point where the kids are (precision weighting). */
class ObservationFusion {
    data class ErrorModel(val stationBase: Double, val lengthKm: Double, val model: Double) {
        fun stationVariance(km: Double): Double = stationBase + sq(km / lengthKm)

        /** The station's share of the fused value at distance d. */
        fun stationWeight(km: Double): Double {
            val ps = 1 / stationVariance(km)
            val pm = 1 / model
            return ps / (ps + pm)
        }
    }

    var temperature = ErrorModel(0.1, 20.0, 1.0)
    var precipitation = ErrorModel(0.1, 6.0, 1.0)

    fun fuse(
        station: RecentWeather,
        point: RecentWeather,
        temperatureStation: RecentWeather.StationRef?,
        precipitationStation: RecentWeather.StationRef?,
    ): RecentWeather {
        val wT = temperatureStation?.let { temperature.stationWeight(it.distanceKm) } ?: 1.0
        val wP = precipitationStation?.let { precipitation.stationWeight(it.distanceKm) } ?: 1.0
        val s = HashMap<Instant, ObservedHour>()
        for (h in station.hours) if (!s.containsKey(h.time)) s[h.time] = h
        val m = HashMap<Instant, ObservedHour>()
        for (h in point.hours) if (!m.containsKey(h.time)) m[h.time] = h

        fun blend(a: Double?, b: Double?, w: Double): Double? = when {
            a != null && b != null -> w * a + (1 - w) * b
            a != null -> a
            b != null -> b
            else -> null
        }

        val times = (s.keys + m.keys).sorted()
        val hours = times.map { t ->
            ObservedHour(t, blend(s[t]?.temperature, m[t]?.temperature, wT), blend(s[t]?.precipitation, m[t]?.precipitation, wP))
        }
        return RecentWeather(
            hours, station.stationName,
            RecentWeather.Provenance(
                temperatureStation = temperatureStation, precipitationStation = precipitationStation,
                temperatureStationWeight = if (station.hours.any { it.temperature != null }) (if (point.hasData) wT else 1.0) else 0.0,
                precipitationStationWeight = if (station.hours.any { it.precipitation != null }) (if (point.hasData) wP else 1.0) else 0.0,
                hasPointModel = point.hasData,
            ),
        )
    }
}
