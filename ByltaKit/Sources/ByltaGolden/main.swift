import Foundation
import ByltaEngine

// Golden test vectors for the Kotlin port (android/engine). Inputs and the Swift engine's outputs, in a plain
// JSON format the Kotlin tests read; the port must reproduce them.
// Run: swift run ByltaGolden ../android/engine/src/test/resources/golden.json

struct RNG { var s: UInt64
    mutating func next() -> UInt64 { s &+= 0x9E3779B97F4A7C15; var z = s; z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB; return z ^ (z >> 31) }
    mutating func u() -> Double { Double(next() >> 11) / Double(1 << 53) }
    mutating func r(_ a: Double, _ b: Double) -> Double { a + (b - a) * u() }
    mutating func i(_ a: Int, _ b: Int) -> Int { a + Int(next() % UInt64(b - a + 1)) }
    mutating func p(_ q: Double) -> Bool { u() < q }
    mutating func pick<T>(_ xs: [T]) -> T { xs[i(0, xs.count - 1)] }
}
var rng = RNG(s: 20261201)
let tz = TimeZone(identifier: "Europe/Stockholm")!
var cal = Calendar(identifier: .gregorian); cal.timeZone = tz

func garmentKey(_ g: Garment) -> String {
    switch g {
    case .outerwear(let o): "outerwear:\(o.rawValue)"
    case .woolBase: "woolBase"
    case .mid(let m): "mid:\(m.rawValue)"
    case .hat(let h): "hat:\(h.rawValue)"
    case .mittens(let m): "mittens:\(m.rawValue)"
    case .boots(let b): "boots:\(b.rawValue)"
    }
}
func opt(_ x: Double?) -> Any { x ?? NSNull() }
func hourJSON(_ h: HourlyForecast) -> [String: Any] {
    ["time": h.time.timeIntervalSince1970, "intervalStart": h.intervalStart.timeIntervalSince1970, "temperature": h.temperature,
     "relativeHumidity": opt(h.relativeHumidity), "windSpeed": h.windSpeed, "windGust": opt(h.windGust),
     "precipitationMean": h.precipitationMean, "precipitationMax": opt(h.precipitationMax),
     "probabilityOfPrecipitation": opt(h.probabilityOfPrecipitation), "frozenFraction": opt(h.frozenFraction),
     "precipitationType": h.precipitationType.rawValue, "cloudCover": opt(h.cloudCover),
     "temperatureSpread": opt(h.temperatureSpread), "sources": h.sources.map { $0 as Any } ?? NSNull()]
}
func childJSON(_ c: ChildProfile) -> [String: Any] {
    ["id": c.id.uuidString, "name": c.name, "ageYears": c.ageYears, "baseOffset": c.baseOffset,
     "learnedWeights": c.learned.weights, "wetness": ["weights": c.wetness.weights, "wetInRainGear": c.wetness.wetInRainGear, "observations": c.wetness.observations],
     "ownedItems": c.ownedItems.map { $0.map(garmentKey).sorted() as Any } ?? NSNull(),
     "overallWaterColumn": opt(c.overallWaterColumn)]
}
func reasonKind(_ r: Reason) -> String { String(describing: r).split(separator: "(").first.map(String.init) ?? "" }

@MainActor func randomDay() -> DayInput {
    let month = rng.i(1, 12), day = rng.i(1, 28)
    let date = cal.date(from: DateComponents(year: rng.pick([2026, 2027]), month: month, day: day, hour: 7))!
    let start = cal.startOfDay(for: date)
    let base = rng.r(-18, 22), swing = rng.r(-6, 8), rh = rng.r(40, 100), wind = rng.r(0, 12)
    let wet = rng.p(0.45), mm = wet ? rng.r(0, 3) : 0, pop = wet ? rng.r(0.2, 1) : rng.r(0, 0.2)
    let cloud = rng.p(0.2) ? nil : rng.r(0, 8)
    let spread: Double? = rng.p(0.4) ? rng.r(0, 2.5) : nil
    let hours = (0...23).map { h -> HourlyForecast in
        let t = base + swing * Double(h) / 23 + rng.r(-0.5, 0.5)
        let frozen: Double? = mm > 0 ? min(1, max(0, (1.5 - t) / 3)) : nil
        let type: PrecipitationType = mm <= 0.05 ? .none : (frozen ?? 0) > 0.8 ? .snow : (frozen ?? 0) > 0.3 ? rng.pick([.wetSnow, .rainSnowMix]) : rng.pick([.rain, .drizzle])
        var hf = HourlyForecast(time: start.addingTimeInterval(Double(h) * 3600), temperature: t,
                                relativeHumidity: rng.p(0.05) ? nil : min(100, rh + rng.r(-5, 5)), windSpeed: max(0, wind + rng.r(-1, 1)),
                                windGust: rng.p(0.5) ? wind * 1.6 : nil, precipitationMean: mm * rng.r(0, 1.4),
                                precipitationMax: mm > 0 ? mm * 2 : nil, probabilityOfPrecipitation: rng.p(0.05) ? nil : pop,
                                frozenFraction: frozen, precipitationType: type, cloudCover: cloud)
        hf.temperatureSpread = spread
        if spread != nil { hf.sources = rng.i(1, 3) }
        return hf
    }
    let recent: RecentWeather = rng.p(0.2) ? .unknown : RecentWeather(hours: (1...24).map { k in
        ObservedHour(time: start.addingTimeInterval(Double(-k) * 3600 + 7 * 3600),
                     temperature: rng.p(0.05) ? nil : base + rng.r(-6, 3), precipitation: rng.p(0.3) ? rng.r(0, 2) : 0) }, stationName: "Test")
    let ground = GroundObservation(snowOnGround: rng.p(0.6) ? nil : rng.p(0.5), puddles: rng.p(0.8) ? nil : rng.p(0.5))
    return DayInput(date: date, timeZone: tz, forecast: hours, recent: recent, ground: ground)
}

@MainActor func randomChild() -> ChildProfile {
    let owned: Set<Garment>? = rng.pick([nil, Garment.all, Garment.defaultOwned.subtracting([.outerwear(.linedRainGear)]),
                                         Garment.defaultOwned.union([.outerwear(.midseasonOverall)]),
                                         Garment.defaultOwned.subtracting([.mid(.thickWool), .hat(.thick)])])
    var c = ChildProfile(name: "K", ageYears: rng.i(1, 6), baseOffset: rng.pick([0, -1.5, 1, 2.5]), ownedItems: owned,
                         overallWaterColumn: rng.pick([nil, 3000, 10000, 20000]))
    if rng.p(0.5) { c.learned = ComfortBelief(mean: rng.r(-2, 2), sd: rng.r(0.4, 1.5)) }
    if rng.p(0.4) { c.wetness.update(predicted: rng.r(0.05, 0.9), gotWet: rng.p(0.5), weight: 1) }
    return c
}

var recCases: [[String: Any]] = []
for k in 0..<400 {
    let day = randomDay(), child = randomChild()
    var shifts: [Outerwear: Double] = [:]
    if rng.p(0.4) { for o in [Outerwear.linedRainGear, .winterOverall, .softshell] where rng.p(0.5) { shifts[o] = rng.r(-2, 2) } }
    let rho: Double? = rng.p(0.5) ? nil : rng.r(0, 3)
    let engine = RecommendationEngine(outfitShifts: shifts, rawnessEffect: rho)
    let signals = engine.signals(for: day)
    var expected: [String: Any] = ["windows": signals.windows.map { w -> [String: Any] in
        ["start": w.window.startMinute, "end": w.window.endMinute, "minTemperature": w.minTemperature, "maxTemperature": w.maxTemperature,
         "meanTemperature": w.meanTemperature, "feelsLike": w.feelsLike, "probabilityWetFromAbove": w.probabilityWetFromAbove,
         "probabilityWetGround": w.probabilityWetGround, "ground": w.ground.rawValue, "probabilityLiquid": w.probabilityLiquid,
         "expectedPrecipitationMM": w.expectedPrecipitationMM, "rawness": opt(w.rawness), "precipitationRate": w.precipitationRate] },
        "trend": signals.trend, "crossesZero": signals.crossesZero, "hasRecentObservations": signals.hasRecentObservations]
    if let r = engine.recommend(signals: signals, date: day.date, child: child) {
        let sv = ReasonFormatter(language: .sv), en = ReasonFormatter(language: .en)
        let why = r.outerwearWhy + r.layersWhy + r.packWhy
        expected["recommendation"] = [
            "zone": r.zone.rawValue, "outerwear": r.outerwear.rawValue, "confidence": r.confidence,
            "alternative": r.alternative?.rawValue ?? NSNull(), "packOther": r.packOther,
            "changeAtLunchTo": r.changeAtLunchTo?.rawValue ?? NSNull(), "base": r.base.rawValue, "mid": r.mid.rawValue,
            "hat": r.hat.rawValue, "mittens": r.mittens.rawValue, "boots": r.boots.rawValue, "pack": r.pack.map(\.rawValue),
            "probabilityWetFromAbove": r.probabilityWetFromAbove, "probabilityWetGround": r.probabilityWetGround,
            "probabilityWet": r.probabilityWet, "scenarioShares": Dictionary(uniqueKeysWithValues: r.scenarioShares.map { ($0.key.rawValue, $0.value) }),
            "feelsLikeForKids": r.feelsLikeForKids, "rawColdEffect": r.rawColdEffect, "backupNeed": r.backupNeed,
            "exposure": ["outerwear": r.exposure.outerwear.rawValue, "comfortMargin": r.exposure.comfortMargin,
                         "coldestFeelsLike": r.exposure.coldestFeelsLike, "warmestTemperature": r.exposure.warmestTemperature,
                         "probabilityWet": r.exposure.probabilityWet, "rawness": opt(r.exposure.rawness)],
            "whyKinds": why.map(reasonKind), "whySv": why.map(sv.text), "whyEn": why.map(en.text),
            "decisionSv": NSNull()]
    }
    recCases.append(["name": "rec\(k)", "date": day.date.timeIntervalSince1970, "timeZone": tz.identifier,
                     "forecast": day.forecast.map(hourJSON),
                     "recent": day.recent.hasData ? ["hours": day.recent.hours.map { ["time": $0.time.timeIntervalSince1970, "temperature": opt($0.temperature), "precipitation": opt($0.precipitation)] }, "stationName": day.recent.stationName ?? NSNull()] as [String: Any] : NSNull(),
                     "ground": ["snowOnGround": day.ground.snowOnGround.map { $0 as Any } ?? NSNull(), "puddles": day.ground.puddles.map { $0 as Any } ?? NSNull()],
                     "child": childJSON(child),
                     "outfitShifts": Dictionary(uniqueKeysWithValues: shifts.map { ($0.key.rawValue, $0.value) }),
                     "rawnessEffect": opt(rho), "expected": expected])
}

// Family fits.
var fitCases: [[String: Any]] = []
for k in 0..<40 {
    let n = rng.i(1, 3)
    var members: [FamilyModel.Member] = []
    for _ in 0..<n {
        var c = ChildProfile(name: "K", ageYears: rng.i(1, 6), baseOffset: rng.pick([0, -1, 1.5]))
        c.learned = ComfortBelief()
        let days = (0..<rng.i(0, 25)).map { d -> FeedbackDay in
            let date = cal.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 16))!.addingTimeInterval(Double(d) * 86400)
            let o = rng.pick(Outerwear.allCases)
            let feels = rng.r(-12, 14)
            let e = DayExposure(date: date, outerwear: o, comfortMargin: RuleConfig.default.comfortMargin(o, effective: feels + c.baseOffset),
                                coldestFeelsLike: feels, warmestTemperature: feels + rng.r(0, 5), probabilityWet: rng.r(0, 1),
                                rawness: rng.p(0.5) ? rng.r(0, 1) : nil)
            let reports = (0..<rng.i(0, 3)).map { _ in FeedbackReport(date: date, source: rng.pick(FeedbackSource.allCases), answer: rng.pick(FeedbackAnswer.allCases)) }
            return FeedbackDay(exposure: e, reports: reports, peersWore: rng.p(0.15) ? rng.pick([.winterOverall, .linedRainGear]) : nil)
        }
        members.append(.init(child: c, days: days))
    }
    let fit = FamilyModel().fit(members)
    fitCases.append(["name": "fit\(k)",
        "members": members.map { m -> [String: Any] in
            ["child": childJSON(m.child), "days": m.days.map { d -> [String: Any] in
                ["exposure": ["date": d.exposure.date.timeIntervalSince1970, "outerwear": d.exposure.outerwear.rawValue, "comfortMargin": d.exposure.comfortMargin,
                              "coldestFeelsLike": d.exposure.coldestFeelsLike, "warmestTemperature": d.exposure.warmestTemperature,
                              "probabilityWet": d.exposure.probabilityWet, "rawness": opt(d.exposure.rawness)],
                 "reports": d.reports.map { ["date": $0.date.timeIntervalSince1970, "source": $0.source.rawValue, "answer": $0.answer.rawValue] },
                 "peersWore": d.peersWore?.rawValue ?? NSNull()] }] },
        "expected": [
            "children": members.map { m -> [String: Any] in
                let p = fit.profiles[m.child.id]!
                return ["learnedMean": p.learned.mean, "learnedSD": p.learned.sd, "wet03": p.wetness.calibrate(0.3), "wet07": p.wetness.calibrate(0.7),
                        "steps": (fit.steps[m.child.id] ?? []).map { ["offsetBefore": $0.offsetBefore, "offsetAfter": $0.offsetAfter, "sdAfter": $0.sdAfter, "leaky": $0.leakyRainGearSuspected] }] },
            "familyMean": fit.family.mean, "familySD": fit.family.sd,
            "outfitShifts": Dictionary(uniqueKeysWithValues: fit.outfitShifts.map { ($0.key.rawValue, ["mean": $0.value.mean, "sd": $0.value.sd]) }),
            "rawnessMean": fit.rawness.mean, "rawnessSD": fit.rawness.sd, "days": fit.days]])
}

let out = ["generatedBy": "ByltaKit/Sources/ByltaGolden", "recommendations": recCases, "fits": fitCases] as [String: Any]
let data = try JSONSerialization.data(withJSONObject: out, options: [.sortedKeys])
let path = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "golden.json"
try FileManager.default.createDirectory(at: URL(fileURLWithPath: path).deletingLastPathComponent(), withIntermediateDirectories: true)
try data.write(to: URL(fileURLWithPath: path))
print("wrote \(recCases.count) recommendation cases and \(fitCases.count) fits to \(path) (\(data.count / 1024) KiB)")
