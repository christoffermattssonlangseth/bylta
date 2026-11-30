import Foundation

/// Fuses station observations with a model hindcast at the exact point where the kids are.
///
/// Both are noisy measurements of the true weather at the preschool. Each gets an error variance:
///
///     station:  σ²(d) = σ₀² + (d / L)²     representativeness error grows with distance d
///     model:    σ²_m                         the hindcast's own error, independent of distance
///
/// and every hour is the precision-weighted mean (the posterior mean under Normal errors, with a flat prior).
/// The length scale L differs per variable: temperature is smooth over tens of kilometres,
/// showers are not. At 15 km a station dominates temperature; at 18 km the model dominates precipitation.
public struct ObservationFusion: Sendable {
    public struct ErrorModel: Sendable {
        public var stationBase: Double     // σ₀², measurement error at the station itself
        public var lengthKm: Double        // L
        public var model: Double           // σ²_m, relative to the same units
        public init(stationBase: Double, lengthKm: Double, model: Double) {
            self.stationBase = stationBase
            self.lengthKm = lengthKm
            self.model = model
        }

        public func stationVariance(km d: Double) -> Double { stationBase + pow(d / lengthKm, 2) }

        /// The station's share of the fused value at distance d.
        public func stationWeight(km d: Double) -> Double {
            let ps = 1 / stationVariance(km: d), pm = 1 / model
            return ps / (ps + pm)
        }
    }

    /// Temperature (°C²): a 15 km station still beats the model hindcast.
    public var temperature = ErrorModel(stationBase: 0.1, lengthKm: 20, model: 1.0)
    /// Precipitation (relative units): showers decorrelate within a few km.
    public var precipitation = ErrorModel(stationBase: 0.1, lengthKm: 6, model: 1.0)

    public init() {}

    public func fuse(station: RecentWeather, point: RecentWeather,
                     temperatureStation: RecentWeather.StationRef?,
                     precipitationStation: RecentWeather.StationRef?) -> RecentWeather {
        let wT = temperatureStation.map { temperature.stationWeight(km: $0.distanceKm) } ?? 1
        let wP = precipitationStation.map { precipitation.stationWeight(km: $0.distanceKm) } ?? 1
        let s = Dictionary(station.hours.map { ($0.time, $0) }, uniquingKeysWith: { a, _ in a })
        let m = Dictionary(point.hours.map { ($0.time, $0) }, uniquingKeysWith: { a, _ in a })

        func blend(_ a: Double?, _ b: Double?, _ w: Double) -> Double? {
            switch (a, b) {
            case let (x?, y?): return w * x + (1 - w) * y
            case let (x?, nil): return x
            case let (nil, y?): return y
            default: return nil
            }
        }

        let times = Set(s.keys).union(m.keys).sorted()
        let hours = times.map { t in
            ObservedHour(time: t,
                         temperature: blend(s[t]?.temperature, m[t]?.temperature, wT),
                         precipitation: blend(s[t]?.precipitation, m[t]?.precipitation, wP))
        }
        var out = RecentWeather(hours: hours, stationName: station.stationName)
        out.provenance = .init(
            temperatureStation: temperatureStation, precipitationStation: precipitationStation,
            temperatureStationWeight: station.hours.contains { $0.temperature != nil } ? (point.hasData ? wT : 1) : 0,
            precipitationStationWeight: station.hours.contains { $0.precipitation != nil } ? (point.hasData ? wP : 1) : 0,
            hasPointModel: point.hasData)
        return out
    }
}
