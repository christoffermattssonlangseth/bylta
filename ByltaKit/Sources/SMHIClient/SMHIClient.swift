import Foundation
import ByltaEngine

/// Abstracts the network so tests can replay recorded JSON.
public protocol HTTPTransport: Sendable {
    func get(_ url: URL) async throws -> (Data, Int)
}

extension URLSession: HTTPTransport {
    public func get(_ url: URL) async throws -> (Data, Int) {
        let (data, response) = try await data(from: url)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
}

public enum SMHIError: Error, Equatable {
    case http(status: Int, url: URL)
    case decoding(String)
}

public struct Coordinate: Sendable, Codable, Equatable, Hashable {
    public var latitude: Double
    public var longitude: Double
    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    /// Great-circle distance in km.
    public func distance(to o: Coordinate) -> Double {
        let r = 6371.0, rad = Double.pi / 180
        let dLat = (o.latitude - latitude) * rad, dLon = (o.longitude - longitude) * rad
        let a = sin(dLat / 2) * sin(dLat / 2) + cos(latitude * rad) * cos(o.latitude * rad) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * r * asin(min(1, a.squareRoot()))
    }
}

public struct Forecast: Sendable, Codable, Equatable {
    public var createdTime: Date
    public var referenceTime: Date
    /// The grid point SMHI answered for (may differ slightly from the request).
    public var point: Coordinate
    public var hours: [HourlyForecast]
}

public struct Station: Sendable, Codable, Equatable {
    public var id: String
    public var name: String
    public var coordinate: Coordinate
    public var active: Bool
}

/// SMHI open data.
/// - Forecast: snow1g v1 point forecast (pmp3g was retired and returns 404).
/// - Recent weather: metobs hourly air temperature (parameter 1) and precipitation (parameter 7)
///   from the nearest active station, period `latest-day`.
public actor SMHIClient {
    public static let forecastBase = URL(string: "https://opendata-download-metfcst.smhi.se/api/category/snow1g/version/1/geotype/point")!
    public static let metobsBase = URL(string: "https://opendata-download-metobs.smhi.se/api/version/1.0/parameter")!

    let transport: HTTPTransport
    /// Stations further away than this are not representative.
    public var maxStationDistanceKm: Double
    private var stationCache: [Int: [Station]] = [:]

    public init(transport: HTTPTransport = URLSession.shared, maxStationDistanceKm: Double = 40) {
        self.transport = transport
        self.maxStationDistanceKm = maxStationDistanceKm
    }

    // MARK: URLs

    public static func forecastURL(_ c: Coordinate) -> URL {
        // SMHI accepts at most 6 decimals.
        let lon = String(format: "%.4f", c.longitude), lat = String(format: "%.4f", c.latitude)
        return forecastBase.appending(path: "lon/\(lon)/lat/\(lat)/data.json")
    }
    public static func stationsURL(parameter: Int) -> URL { metobsBase.appending(path: "\(parameter).json") }
    public static func observationsURL(parameter: Int, station: String) -> URL {
        metobsBase.appending(path: "\(parameter)/station/\(station)/period/latest-day/data.json")
    }

    // MARK: Fetching

    private func fetch(_ url: URL) async throws -> Data {
        let (data, status) = try await transport.get(url)
        guard (200..<300).contains(status) else { throw SMHIError.http(status: status, url: url) }
        return data
    }

    public func forecast(at c: Coordinate) async throws -> (Forecast, raw: Data) {
        let data = try await fetch(Self.forecastURL(c))
        return (try Self.parseForecast(data), data)
    }

    public func stations(parameter: Int) async throws -> [Station] {
        if let cached = stationCache[parameter] { return cached }
        let list = try Self.parseStations(try await fetch(Self.stationsURL(parameter: parameter)))
        stationCache[parameter] = list
        return list
    }

    /// Station observations plus which stations they came from and how far away they are.
    public struct StationObservations: Sendable {
        public var weather: RecentWeather
        public var temperatureStation: RecentWeather.StationRef?
        public var precipitationStation: RecentWeather.StationRef?
    }

    /// Like `recentWeather`, but says which stations were used and their distances, for fusion.
    public func stationObservations(near c: Coordinate) async throws -> StationObservations {
        let (w, _) = try await recentWeather(near: c)
        func ref(_ s: Station?) -> RecentWeather.StationRef? {
            s.map { .init(name: $0.name, distanceKm: $0.coordinate.distance(to: c)) }
        }
        let t = Self.nearest(try await stations(parameter: 1), to: c, maxKm: maxStationDistanceKm)
        let p = Self.nearest(try await stations(parameter: 7), to: c, maxKm: maxStationDistanceKm)
        return StationObservations(weather: w, temperatureStation: ref(t), precipitationStation: ref(p))
    }

    /// Last ~24 h of temperature and precipitation from the nearest active stations.
    /// Returns `.unknown` if no station is close enough. The rule engine then relies on the forecast alone.
    public func recentWeather(near c: Coordinate) async throws -> (RecentWeather, raw: [Data]) {
        let tempStation = Self.nearest(try await stations(parameter: 1), to: c, maxKm: maxStationDistanceKm)
        let precStation = Self.nearest(try await stations(parameter: 7), to: c, maxKm: maxStationDistanceKm)
        guard tempStation != nil || precStation != nil else { return (.unknown, []) }
        // Each station on its own: a failing precipitation station must not throw away the temperatures.
        var tData: Data?, pData: Data?
        if let s = tempStation { tData = try? await fetch(Self.observationsURL(parameter: 1, station: s.id)) }
        if let s = precStation { pData = try? await fetch(Self.observationsURL(parameter: 7, station: s.id)) }
        guard tData != nil || pData != nil else { return (.unknown, []) }
        let weather = try Self.parseObservations(temperature: tData, precipitation: pData,
                                                 stationName: tempStation?.name ?? precStation?.name)
        return (weather, [tData, pData].compactMap { $0 })
    }

    // MARK: Parsing (static, pure, tested against fixtures)

    static let missing = 9999.0

    private struct ForecastDTO: Decodable {
        struct Geometry: Decodable { var coordinates: [Double] }
        struct Step: Decodable {
            var time: Date
            var intervalParametersStartTime: Date?
            var data: [String: Double]
        }
        var createdTime: Date
        var referenceTime: Date
        var geometry: Geometry
        var timeSeries: [Step]
    }

    public static func parseForecast(_ data: Data) throws -> Forecast {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let dto: ForecastDTO
        do { dto = try dec.decode(ForecastDTO.self, from: data) } catch { throw SMHIError.decoding(String(describing: error)) }
        guard dto.geometry.coordinates.count >= 2 else { throw SMHIError.decoding("geometry") }
        let hours: [HourlyForecast] = dto.timeSeries.compactMap { s in
            func v(_ k: String) -> Double? {
                guard let x = s.data[k], x != missing else { return nil }
                return x
            }
            guard let t = v("air_temperature") else { return nil }
            let frozen = v("precipitation_frozen_part").flatMap { $0 < 0 ? nil : $0 / 100 }
            return HourlyForecast(
                time: s.time,
                intervalStart: s.intervalParametersStartTime ?? s.time.addingTimeInterval(-3600),
                temperature: t,
                relativeHumidity: v("relative_humidity"),
                windSpeed: v("wind_speed") ?? 0,
                windGust: v("wind_speed_of_gust"),
                precipitationMean: max(0, v("precipitation_amount_mean") ?? 0),
                precipitationMax: v("precipitation_amount_max"),
                probabilityOfPrecipitation: v("probability_of_precipitation").map { min(max($0 / 100, 0), 1) },
                frozenFraction: frozen,
                precipitationType: PrecipitationType(smhiCode: v("predominant_precipitation_type_at_surface").map { Int($0) }),
                cloudCover: v("cloud_area_fraction"))
        }
        return Forecast(createdTime: dto.createdTime, referenceTime: dto.referenceTime,
                        point: Coordinate(latitude: dto.geometry.coordinates[1], longitude: dto.geometry.coordinates[0]),
                        hours: hours)
    }

    private struct StationsDTO: Decodable {
        struct S: Decodable { var key: String; var name: String; var latitude: Double; var longitude: Double; var active: Bool }
        var station: [S]
    }

    public static func parseStations(_ data: Data) throws -> [Station] {
        do {
            return try JSONDecoder().decode(StationsDTO.self, from: data).station.map {
                Station(id: $0.key, name: $0.name, coordinate: Coordinate(latitude: $0.latitude, longitude: $0.longitude), active: $0.active)
            }
        } catch { throw SMHIError.decoding(String(describing: error)) }
    }

    public static func nearest(_ stations: [Station], to c: Coordinate, maxKm: Double) -> Station? {
        stations.filter(\.active)
            .map { ($0, $0.coordinate.distance(to: c)) }
            .filter { $0.1 <= maxKm }
            .min { $0.1 < $1.1 }?.0
    }

    private struct ObservationsDTO: Decodable {
        struct V: Decodable { var date: Int64; var value: String; var quality: String? }
        var value: [V]?
    }

    public static func parseObservations(temperature: Data?, precipitation: Data?, stationName: String?) throws -> RecentWeather {
        func values(_ d: Data?) throws -> [Date: Double] {
            guard let d else { return [:] }
            let dto: ObservationsDTO
            do { dto = try JSONDecoder().decode(ObservationsDTO.self, from: d) } catch { throw SMHIError.decoding(String(describing: error)) }
            var out: [Date: Double] = [:]
            for v in dto.value ?? [] {
                guard let x = Double(v.value) else { continue }
                out[Date(timeIntervalSince1970: TimeInterval(v.date) / 1000)] = x
            }
            return out
        }
        let t = try values(temperature), p = try values(precipitation)
        let hours = Set(t.keys).union(p.keys).map { ObservedHour(time: $0, temperature: t[$0], precipitation: p[$0]) }
        return RecentWeather(hours: hours, stationName: stationName)
    }
}
