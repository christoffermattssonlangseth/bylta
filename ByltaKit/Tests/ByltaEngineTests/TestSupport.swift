import Foundation
@testable import ByltaEngine

let stockholm = TimeZone(identifier: "Europe/Stockholm")!

/// Local time on a given day in Stockholm.
func local(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int = 0) -> Date {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = stockholm
    return cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
}

/// Specification for one forecast hour; defaults are a calm, dry, humid Swedish winter hour.
struct H {
    var t: Double
    var rh: Double? = 90
    var wind: Double = 2
    var mm: Double = 0
    var pop: Double? = 0
    var frozen: Double? = nil
    var type: PrecipitationType = .none
    var cloud: Double? = nil
}

/// 24 hourly steps for a local day. `spec(hour)` gives each hour.
func forecastDay(_ y: Int, _ m: Int, _ d: Int, _ spec: (Int) -> H) -> [HourlyForecast] {
    (0..<24).map { hour in
        let s = spec(hour)
        return HourlyForecast(time: local(y, m, d, hour), temperature: s.t, relativeHumidity: s.rh, windSpeed: s.wind,
                              precipitationMean: s.mm, probabilityOfPrecipitation: s.pop,
                              frozenFraction: s.frozen, precipitationType: s.type, cloudCover: s.cloud)
    }
}

/// The 24 h before the given day's midnight (local), as observations.
func observedNight(_ y: Int, _ m: Int, _ d: Int, _ spec: (Int) -> (t: Double, mm: Double)) -> RecentWeather {
    let midnight = local(y, m, d, 0)
    let hours = (1...24).map { back -> ObservedHour in
        let time = midnight.addingTimeInterval(Double(-24 + back) * 3600)
        let s = spec(back - 1) // index 0 = 00:00 the previous day
        return ObservedHour(time: time, temperature: s.t, precipitation: s.mm)
    }
    return RecentWeather(hours: hours, stationName: "Test")
}

/// A family without shell clothing (the original scenario tests were written for one).
let child = ChildProfile(name: "Elsa", ageYears: 4,
                         ownedItems: Garment.all.subtracting([.outerwear(.softshell), .mid(.insulated)]))
/// A family that has shell clothing too.
let shellChild = ChildProfile(name: "Sigge", ageYears: 5)

func recommend(_ day: DayInput, _ c: ChildProfile = child, config: RuleConfig = .default) -> ChildRecommendation {
    RecommendationEngine(config: config).recommend(for: day, child: c)!
}
