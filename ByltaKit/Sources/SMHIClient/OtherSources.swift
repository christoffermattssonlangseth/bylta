import Foundation
import ByltaEngine

// MARK: - Yr (MET Norway Locationforecast 2.0)

/// MET Norway's terms require a User-Agent that identifies the app and a way to reach its maker.
/// https://api.met.no/doc/TermsOfService
public struct YrClient: Sendable {
    public static let userAgent = "Bylta/0.1 github.com/christoffermattssonlangseth/bylta"
    let transport: HTTPTransport
    public init(transport: HTTPTransport = YrTransport()) { self.transport = transport }

    public static func url(_ c: Coordinate) -> URL {
        // MET asks for at most 4 decimals, which keeps their cache effective.
        URL(string: String(format: "https://api.met.no/weatherapi/locationforecast/2.0/complete?lat=%.4f&lon=%.4f", c.latitude, c.longitude))!
    }

    public func forecast(at c: Coordinate) async throws -> SourceForecast {
        let url = Self.url(c)
        let (data, status) = try await transport.get(url)
        guard (200..<300).contains(status) else { throw SMHIError.http(status: status, url: url) }
        return try Self.parse(data)
    }

    private struct DTO: Decodable {
        struct Props: Decodable { var timeseries: [Step] }
        struct Step: Decodable {
            var time: Date
            var data: StepData
        }
        struct StepData: Decodable {
            var instant: Instant
            var next_1_hours: Next?
        }
        struct Instant: Decodable { var details: [String: Double] }
        struct Next: Decodable {
            struct Summary: Decodable { var symbol_code: String }
            var summary: Summary?
            var details: [String: Double]?
        }
        var properties: Props
    }

    /// Yr's `next_1_hours` covers [t, t+1h]; we move it to t+1h, so precipitation is for the hour *ending* at `time`.
    public static func parse(_ data: Data) throws -> SourceForecast {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let dto: DTO
        do { dto = try dec.decode(DTO.self, from: data) } catch { throw SMHIError.decoding(String(describing: error)) }
        let steps = dto.properties.timeseries
        var hours: [HourlyForecast] = []
        for (i, s) in steps.enumerated() {
            let d = s.data.instant.details
            guard let t = d["air_temperature"] else { continue }
            // Precipitation for the hour ending now comes from the previous step's next_1_hours.
            let prev = i > 0 && steps[i - 1].time.addingTimeInterval(3600) == s.time ? steps[i - 1].data.next_1_hours : nil
            if i > 0 && prev == nil { break } // past the hourly part of the forecast
            let pd = prev?.details ?? [:]
            let symbol = prev?.summary?.symbol_code ?? ""
            let spread: Double? = {
                guard let p10 = d["air_temperature_percentile_10"], let p90 = d["air_temperature_percentile_90"] else { return nil }
                return (p90 - p10) / 2.563 // 10–90 % range of a Normal is 2.563 σ
            }()
            var h = HourlyForecast(
                time: s.time, temperature: t, relativeHumidity: d["relative_humidity"],
                windSpeed: d["wind_speed"] ?? 0, windGust: d["wind_speed_of_gust"],
                precipitationMean: pd["precipitation_amount"] ?? 0, precipitationMax: pd["precipitation_amount_max"],
                probabilityOfPrecipitation: pd["probability_of_precipitation"].map { $0 / 100 },
                frozenFraction: frozenFraction(symbol: symbol), precipitationType: type(symbol: symbol),
                cloudCover: d["cloud_area_fraction"].map { $0 / 100 * 8 })
            h.temperatureSpread = spread
            hours.append(h)
        }
        return SourceForecast(source: .yr, hours: hours)
    }

    static func frozenFraction(symbol: String) -> Double? {
        if symbol.contains("sleet") { return 0.5 }
        if symbol.contains("snow") { return 0.95 }
        if symbol.contains("rain") { return 0 }
        return nil
    }

    static func type(symbol: String) -> PrecipitationType {
        if symbol.contains("sleet") { return .rainSnowMix }
        if symbol.contains("snow") { return .snow }
        if symbol.contains("rain") { return .rain }
        return .none
    }
}

/// URLSession transport that sends MET's required User-Agent.
public struct YrTransport: HTTPTransport {
    public init() {}
    public func get(_ url: URL) async throws -> (Data, Int) {
        var req = URLRequest(url: url)
        req.setValue(YrClient.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: req)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
}

// MARK: - Open-Meteo (ECMWF, DWD ICON and others; free, no key)

public struct OpenMeteoClient: Sendable {
    let transport: HTTPTransport
    public init(transport: HTTPTransport = URLSession.shared) { self.transport = transport }

    public static func url(_ c: Coordinate) -> URL {
        let vars = "temperature_2m,relative_humidity_2m,precipitation,precipitation_probability,snowfall,rain,cloud_cover,wind_speed_10m,weather_code"
        return URL(string: String(format: "https://api.open-meteo.com/v1/forecast?latitude=%.4f&longitude=%.4f&hourly=%@&wind_speed_unit=ms&timezone=GMT&forecast_days=3",
                                  c.latitude, c.longitude, vars))!
    }

    public func forecast(at c: Coordinate) async throws -> SourceForecast {
        let url = Self.url(c)
        let (data, status) = try await transport.get(url)
        guard (200..<300).contains(status) else { throw SMHIError.http(status: status, url: url) }
        return try Self.parse(data)
    }

    private struct DTO: Decodable {
        struct Hourly: Decodable {
            var time: [String]
            var temperature_2m: [Double?]
            var relative_humidity_2m: [Double?]?
            var precipitation: [Double?]?
            var precipitation_probability: [Double?]?
            var snowfall: [Double?]?
            var cloud_cover: [Double?]?
            var wind_speed_10m: [Double?]?
        }
        var hourly: Hourly
    }

    public static func hindcastURL(_ c: Coordinate) -> URL {
        URL(string: String(format: "https://api.open-meteo.com/v1/forecast?latitude=%.4f&longitude=%.4f&hourly=temperature_2m,precipitation&past_days=1&forecast_days=1&timezone=GMT",
                           c.latitude, c.longitude))!
    }

    /// The last 24 hours as the models computed them *at this exact point*: a hindcast to fuse with
    /// station observations that may be kilometres away.
    public func hindcast(at c: Coordinate, now: Date = .now) async throws -> RecentWeather {
        let url = Self.hindcastURL(c)
        let (data, status) = try await transport.get(url)
        guard (200..<300).contains(status) else { throw SMHIError.http(status: status, url: url) }
        return try Self.parseHindcast(data, now: now)
    }

    public static func parseHindcast(_ data: Data, now: Date) throws -> RecentWeather {
        let f = try parse(data)
        let hours = f.hours
            .filter { $0.time <= now && $0.time > now.addingTimeInterval(-24 * 3600) }
            .map { ObservedHour(time: $0.time, temperature: $0.temperature, precipitation: $0.precipitationMean) }
        return RecentWeather(hours: hours, stationName: nil)
    }

    /// Open-Meteo's precipitation is the sum of the *preceding* hour, the same convention as SMHI.
    /// Snowfall is in cm; Open-Meteo's water equivalent is 7 cm of snow = 10 mm of water.
    public static func parse(_ data: Data) throws -> SourceForecast {
        let dto: DTO
        do { dto = try JSONDecoder().decode(DTO.self, from: data) } catch { throw SMHIError.decoding(String(describing: error)) }
        let h = dto.hourly
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = TimeZone(identifier: "GMT")
        fmt.dateFormat = "yyyy-MM-dd'T'HH:mm"
        func at<T>(_ a: [T?]?, _ i: Int) -> T? { a.flatMap { i < $0.count ? $0[i] : nil } }

        let hours: [HourlyForecast] = h.time.indices.compactMap { i in
            guard let time = fmt.date(from: h.time[i]), let t = at(h.temperature_2m, i) else { return nil }
            let precip = at(h.precipitation, i) ?? 0
            let snowWater = (at(h.snowfall, i) ?? 0) * 10 / 7
            let frozen: Double? = precip > 0 ? min(1, snowWater / precip) : nil
            return HourlyForecast(
                time: time, temperature: t, relativeHumidity: at(h.relative_humidity_2m, i),
                windSpeed: at(h.wind_speed_10m, i) ?? 0, precipitationMean: precip,
                probabilityOfPrecipitation: at(h.precipitation_probability, i).map { $0 / 100 },
                frozenFraction: frozen,
                precipitationType: frozen.map { $0 > 0.8 ? .snow : ($0 > 0.2 ? .rainSnowMix : .rain) } ?? .none,
                cloudCover: at(h.cloud_cover, i).map { $0 / 100 * 8 })
        }
        return SourceForecast(source: .openMeteo, hours: hours)
    }
}
