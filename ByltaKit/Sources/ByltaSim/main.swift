// Simulation study for the Bylta paper. Every number in paper/ comes from here, run against the real engine.
//   swift run -c debug ByltaSim ../paper/data
/// Simulated families own every sourced garment (incl. shell clothing); the midseason overall has no published range.
let simWardrobe = Garment.all.subtracting([.outerwear(.midseasonOverall)])
// Deterministic: a fixed-seed SplitMix64 generator. Simulated families own every garment (incl. shell clothing).
import Foundation
@testable import ByltaEngine

// MARK: - Utilities

struct RNG {
    var s: UInt64
    mutating func next() -> UInt64 {
        s &+= 0x9E37_79B9_7F4A_7C15
        var z = s
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func uniform() -> Double { Double(next() >> 11) / Double(1 << 53) }
    mutating func uniform(_ a: Double, _ b: Double) -> Double { a + (b - a) * uniform() }
    mutating func normal() -> Double {
        let u1 = max(uniform(), 1e-12), u2 = uniform()
        return (-2 * log(u1)).squareRoot() * cos(2 * .pi * u2)
    }
    mutating func bernoulli(_ p: Double) -> Bool { uniform() < p }
    mutating func logistic() -> Double { let u = min(max(uniform(), 1e-12), 1 - 1e-12); return log(u / (1 - u)) }
}

let outDir = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "paper/data")
try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

func write(_ name: String, _ header: [String], _ rows: [[Double]]) {
    var s = header.joined(separator: ",") + "\n"
    for r in rows { s += r.map { String(format: "%.6g", $0) }.joined(separator: ",") + "\n" }
    try! s.write(to: outDir.appending(path: name), atomically: true, encoding: .utf8)
    print("wrote \(name) (\(rows.count) rows)")
}

let tz = TimeZone(identifier: "Europe/Stockholm")!
let cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Stockholm")!; return c }()
let day0 = cal.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 7))!

/// A synthetic day: flat temperature T, optional precipitation with SMHI-like phase and wet ground.
func makeDay(_ i: Int, T: Double, pop: Double = 0, mm: Double = 0, wind: Double = 1) -> DayInput {
    let date = day0.addingTimeInterval(Double(i) * 86400)
    let start = cal.startOfDay(for: date)
    let frozen: Double? = mm > 0 ? (T <= -1 ? 0.95 : (T >= 2 ? 0 : 0.5)) : nil
    let type: PrecipitationType = mm > 0 ? (T <= -1 ? .snow : (T >= 2 ? .rain : .wetSnow)) : .none
    let fc = (0..<24).map { h in
        HourlyForecast(time: start.addingTimeInterval(Double(h) * 3600), temperature: T, relativeHumidity: 85,
                       windSpeed: wind, precipitationMean: mm, probabilityOfPrecipitation: pop,
                       frozenFraction: frozen, precipitationType: type)
    }
    let recent = RecentWeather(hours: (1...24).map { h in
        ObservedHour(time: start.addingTimeInterval(Double(-h) * 3600), temperature: T, precipitation: 0)
    })
    return DayInput(date: date, timeZone: tz, forecast: fc, recent: recent)
}

let config = RuleConfig.default
/// ONLY=e3 runs a single experiment.
let only = ProcessInfo.processInfo.environment["ONLY"]
func runs(_ e: String) -> Bool { only == nil || only == e }
let tau = config.feedbackTau

/// Draws an answer from the ordinal probit: latent y = u + s·ε; cold below −τ, warm above τ.
/// `logisticNoise` and `tauTrue` let us simulate feedback the model does *not* assume.
func answer(u: Double, noise s: Double, rng: inout RNG, logisticNoise: Bool = false, tauTrue: Double = tau) -> FeedbackAnswer {
    let eps = logisticNoise ? rng.logistic() * (3.0.squareRoot() / .pi) : rng.normal()
    let y = u + s * eps
    return y < -tauTrue ? .tooCold : (y > tauTrue ? .tooWarm : .justRight)
}

func covers(_ b: ComfortBelief, _ truth: Double, mass: Double = 0.8) -> Bool {
    b.quantile((1 - mass) / 2) <= truth && truth <= b.quantile(1 - (1 - mass) / 2)
}

// MARK: - E1: learning one child's offset, closed loop

if runs("e1") {
    let engine = RecommendationEngine()
    let truths = [-2.0, 0.0, 2.0]
    let reps = 200, days = 40
    var rows: [[Double]] = []
    var snapshots: [[Double]] = []
    for (ti, theta) in truths.enumerated() {
        for variant in 0..<2 where variant == 0 || theta == -2 {   // variant 1: misspecified feedback
            var err = Array(repeating: 0.0, count: days + 1), sd = err, cov = err
            for rep in 0..<reps {
                var rng = RNG(s: UInt64(1000 * ti + rep + 77 * variant))
                var child = ChildProfile(name: "c", ageYears: 4, ownedItems: simWardrobe)
                err[0] += abs(child.learned.mean - theta); sd[0] += child.learned.sd; cov[0] += covers(child.learned, theta) ? 1 : 0
                for d in 1...days {
                    let T = rng.uniform(-8, 6)
                    if let rec = engine.recommend(for: makeDay(d, T: T), child: child), rng.bernoulli(0.85) {
                        let a = answer(u: rec.exposure.comfortMargin + theta, noise: 1.5, rng: &rng,
                                       logisticNoise: variant == 1, tauTrue: variant == 1 ? 1.0 : tau)
                        child = Learner().apply([FeedbackReport(date: rec.exposure.date, source: .parent, answer: a)],
                                                exposure: rec.exposure, to: child).0
                    }
                    err[d] += abs(child.learned.mean - theta); sd[d] += child.learned.sd
                    cov[d] += covers(child.learned, theta) ? 1 : 0
                    if rep == 0, variant == 0, theta == -2, [0, 3, 10, 30].contains(d) || d == 1 && false {
                        for (k, x) in ComfortBelief.grid.enumerated() where abs(x) <= 6 {
                            snapshots.append([Double(d), x, child.learned.weights[k] / 0.25])
                        }
                    }
                }
            }
            for d in 0...days {
                rows.append([theta, Double(variant), Double(d), err[d] / Double(reps), sd[d] / Double(reps), cov[d] / Double(reps)])
            }
        }
    }
    // Day-0 snapshot (the prior) for the density figure.
    for (k, x) in ComfortBelief.grid.enumerated() where abs(x) <= 6 {
        snapshots.append([0, x, ComfortBelief().weights[k] / 0.25])
    }
    write("e1_learning.csv", ["theta", "misspec", "day", "abserr", "sd", "cover80"], rows)
    write("e1_density.csv", ["day", "x", "density"], snapshots.sorted { ($0[0], $0[1]) < ($1[0], $1[1]) })
}

// MARK: - E2: siblings share strength (hierarchical vs independent)

if runs("e2") {
    let model = FamilyModel(learnOutfitShifts: false)
    let reps = 300, maxK = 15
    var rows: [[Double]] = []
    for (si, spread) in [0.5, 1.5].enumerated() {
        var hier = Array(repeating: 0.0, count: maxK + 1), indep = hier, prior = hier
        for rep in 0..<reps {
            var rng = RNG(s: UInt64(50_000 + 1000 * si + rep))
            let delta = rng.normal() * 1.0
            let thetas = (0..<3).map { _ in delta + spread * rng.normal() }
            func days(_ theta: Double, _ n: Int, _ offset: Int) -> [FeedbackDay] {
                (0..<n).map { i in
                    let T = rng.uniform(-8, 0)
                    let date = day0.addingTimeInterval(Double(offset + i) * 86400)
                    let m = config.comfortMargin(.winterOverall, effective: T)
                    let e = DayExposure(date: date, outerwear: .winterOverall, comfortMargin: m,
                                        coldestFeelsLike: T, warmestTemperature: T + 2, probabilityWet: 0.1)
                    return FeedbackDay(exposure: e, reports: [FeedbackReport(date: date, source: .parent,
                                                                             answer: answer(u: m + theta, noise: 1.5, rng: &rng))])
                }
            }
            let older = [days(thetas[0], 30, 0), days(thetas[1], 30, 100)]
            let newAll = days(thetas[2], maxK, 200)
            let kids = (0..<3).map { ChildProfile(name: "k\($0)", ageYears: 3 + $0, ownedItems: simWardrobe) }
            for k in 0...maxK {
                let newDays = Array(newAll.prefix(k))
                let fit = model.current([.init(child: kids[0], days: older[0]), .init(child: kids[1], days: older[1]),
                                         .init(child: kids[2], days: newDays)])
                let h = fit.profiles[kids[2].id]!.learned.mean
                let i = Learner().replay(newDays, for: kids[2]).0.learned.mean
                hier[k] += pow(h - thetas[2], 2); indep[k] += pow(i - thetas[2], 2); prior[k] += pow(thetas[2], 2)
            }
        }
        for k in 0...maxK {
            rows.append([spread, Double(k), (hier[k] / Double(reps)).squareRoot(), (indep[k] / Double(reps)).squareRoot(),
                         (prior[k] / Double(reps)).squareRoot()])
        }
    }
    write("e2_hierarchy.csv", ["spread", "k", "rmse_hier", "rmse_indep", "rmse_zero"], rows)
}

// MARK: - E3: learning an outfit's limit, and what it does to the decision

if runs("e3") {
    let betaTrue: [Outerwear: Double] = [.linedRainGear: -2, .winterOverall: 0]
    var rng = RNG(s: 31_337)
    let kids = [ChildProfile(name: "A", ageYears: 4, ownedItems: simWardrobe), ChildProfile(name: "B", ageYears: 5, ownedItems: simWardrobe)]
    let thetas = [0.3, -0.4]
    var log: [[FeedbackDay]] = [[], []]
    var rows: [[Double]] = []
    var learned: [Outerwear: Double] = [:]
    for d in 1...40 {
        for c in 0..<2 {
            let lined = d % 2 == 0
            let o: Outerwear = lined ? .linedRainGear : .winterOverall
            let T = lined ? rng.uniform(-3, 4) : rng.uniform(-8, -1)
            let date = day0.addingTimeInterval(Double(d) * 86400)
            let u = config.comfortMargin(o, effective: T + (betaTrue[o] ?? 0)) + thetas[c]
            let e = DayExposure(date: date, outerwear: o, comfortMargin: config.comfortMargin(o, effective: T),
                                coldestFeelsLike: T, warmestTemperature: T + 2, probabilityWet: 0.1)
            log[c].append(FeedbackDay(exposure: e, reports: [FeedbackReport(date: date, source: .parent,
                                                                              answer: answer(u: u, noise: 1.5, rng: &rng))]))
        }
        if [1, 2, 5, 10, 20, 30, 40].contains(d) {
            let fit = FamilyModel().current([.init(child: kids[0], days: log[0]), .init(child: kids[1], days: log[1])])
            let b = fit.outfitShifts[.linedRainGear]!, w = fit.outfitShifts[.winterOverall]!
            rows.append([Double(d), b.mean, b.quantile(0.1), b.quantile(0.9), w.mean, w.quantile(0.1), w.quantile(0.9)])
            learned = fit.outfitShiftMeans
        }
    }
    write("e3_outfit_shift.csv", ["day", "lined_mean", "lined_q10", "lined_q90", "overall_mean", "overall_q10", "overall_q90"], rows)

    var curve: [[Double]] = []
    let before = RecommendationEngine(), after = RecommendationEngine(outfitShifts: learned)
    let child = ChildProfile(name: "c", ageYears: 4, ownedItems: simWardrobe)
    // A showery day: the lined rain gear and the overall genuinely compete.
    for T in stride(from: -6.0, through: 6.0, by: 0.25) {
        let day = makeDay(0, T: T, pop: 0.35, mm: 0.3)
        let a = before.recommend(for: day, child: child)!, b = after.recommend(for: day, child: child)!
        curve.append([T, a.scenarioShares[.linedRainGear] ?? 0, b.scenarioShares[.linedRainGear] ?? 0,
                      a.scenarioShares[.winterOverall] ?? 0, b.scenarioShares[.winterOverall] ?? 0])
    }
    write("e3_decision_shift.csv", ["T", "lined_before", "lined_after", "overall_before", "overall_after"], curve)
    print("learned shifts:", learned)
}

// MARK: - E4: wet calibration recovery

if runs("e4") {
    struct Truth { var a: Double; var b: Double; var name: Double }
    let truths = [Truth(a: 1.0, b: 1.0, name: 1), Truth(a: -1.2, b: 0.8, name: 2)]
    var curves: [[Double]] = []
    var errs: [[Double]] = []
    let ps = stride(from: 0.02, through: 0.98, by: 0.02).map { $0 }
    func truthP(_ t: Truth, _ p: Double) -> Double { Physics.logistic(t.a + t.b * Physics.logit(p)) }
    for t in truths {
        // One trajectory for the curves.
        var rng = RNG(s: UInt64(4000 + Int(t.name)))
        var w = WetCalibration()
        for n in 1...90 {
            let p = rng.uniform(0.03, 0.8)
            w.update(predicted: p, gotWet: rng.bernoulli(truthP(t, p)), weight: 1)
            if [10, 30, 90].contains(n) {
                for p in ps { let b = w.band(p); curves.append([t.name, Double(n), p, w.calibrate(p), b.lo, b.hi, truthP(t, p)]) }
            }
        }
        for p in ps { let b = WetCalibration().band(p); curves.append([t.name, 0, p, p, b.lo, b.hi, truthP(t, p)]) }
        // Average calibration error over many trajectories.
        var mace = Array(repeating: 0.0, count: 91)
        let reps = 100
        for rep in 0..<reps {
            var rng = RNG(s: UInt64(9000 + 100 * Int(t.name) + rep))
            var w = WetCalibration()
            func m() -> Double { ps.reduce(0) { $0 + abs(w.calibrate($1) - truthP(t, $1)) } / Double(ps.count) }
            mace[0] += m()
            for n in 1...90 {
                let p = rng.uniform(0.03, 0.8)
                w.update(predicted: p, gotWet: rng.bernoulli(truthP(t, p)), weight: 1)
                mace[n] += m()
            }
        }
        for n in 0...90 { errs.append([t.name, Double(n), mace[n] / Double(reps)]) }
    }
    write("e4_calibration_curves.csv", ["truth", "n", "p", "cal", "lo", "hi", "true"], curves)
    write("e4_calibration_error.csv", ["truth", "n", "mace"], errs)
}

// MARK: - E5: conjugate source skill and the blend

if runs("e5") {
    let sigmas: [ForecastSource: Double] = [.smhi: 0.6, .yr: 0.9, .openMeteo: 1.4]
    let order: [ForecastSource] = [.smhi, .yr, .openMeteo]
    let reps = 100, days = 60
    var wShare = Array(repeating: Array(repeating: 0.0, count: 3), count: days + 1)
    var rmse = wShare, lo = wShare, hi = wShare
    var blendErr = Array(repeating: Array(repeating: 0.0, count: 3), count: days + 1)   // learned, equal, best single
    for rep in 0..<reps {
        var rng = RNG(s: UInt64(70_000 + rep))
        var skill = SourceSkill()
        func record(_ d: Int) {
            let tot = order.reduce(0) { $0 + skill.weight($1) }
            for (j, s) in order.enumerated() {
                wShare[d][j] += skill.weight(s) / tot
                rmse[d][j] += skill.posterior(s).expectedVariance.squareRoot()
                let ci = skill.rmseInterval(s); lo[d][j] += ci.lo; hi[d][j] += ci.hi
            }
        }
        record(0)
        for d in 1...days {
            let start = day0.addingTimeInterval(Double(d) * 86400)
            let times = (0..<24).map { start.addingTimeInterval(Double($0) * 3600) }
            // AR(1) hourly errors (ρ = 0.8): one day's hours are far from independent.
            var forecasts: [SourceForecast] = []
            for s in order {
                var e = rng.normal() * sigmas[s]!
                let hours = times.map { t -> HourlyForecast in
                    defer { e = 0.8 * e + (1 - 0.64).squareRoot() * sigmas[s]! * rng.normal() }
                    return HourlyForecast(time: t, temperature: e)
                }
                forecasts.append(SourceForecast(source: s, hours: hours))
            }
            // Blend today's forecasts with yesterday's skill, then score.
            let learned = ForecastBlender(skill: skill).blend(forecasts)
            let equal = ForecastBlender().blend(forecasts)
            func mse(_ hs: [HourlyForecast]) -> Double { hs.reduce(0) { $0 + $1.temperature * $1.temperature } / Double(hs.count) }
            blendErr[d][0] += mse(learned); blendErr[d][1] += mse(equal); blendErr[d][2] += mse(forecasts[0].hours)
            let observed = RecentWeather(hours: times.map { ObservedHour(time: $0, temperature: 0, precipitation: 0) })
            skill = skill.updated(previous: forecasts, observed: observed)
            record(d)
        }
    }
    var rows: [[Double]] = []
    for d in 0...days {
        var r: [Double] = [Double(d)]
        for j in 0..<3 { r += [wShare[d][j] / Double(reps), rmse[d][j] / Double(reps), lo[d][j] / Double(reps), hi[d][j] / Double(reps)] }
        r += d == 0 ? [0, 0, 0] : blendErr[d].map { ($0 / Double(reps)).squareRoot() }
        rows.append(r)
    }
    write("e5_sources.csv", ["day", "w_smhi", "rmse_smhi", "lo_smhi", "hi_smhi", "w_yr", "rmse_yr", "lo_yr", "hi_yr",
                             "w_om", "rmse_om", "lo_om", "hi_om", "blend_learned", "blend_equal", "best_single"], rows)
}

// MARK: - E6: the decision posterior across temperatures

if runs("e6") {
    let engine = RecommendationEngine()
    let child = ChildProfile(name: "c", ageYears: 4, ownedItems: simWardrobe)
    var rows: [[Double]] = []
    for (wi, wet) in [false, true].enumerated() {
        for T in stride(from: -10.0, through: 22.0, by: 0.25) {
            let day = wet ? makeDay(0, T: T, pop: 0.8, mm: 1.0) : makeDay(0, T: T)
            let r = engine.recommend(for: day, child: child)!
            let s = r.scenarioShares
            rows.append([Double(wi), T] + Outerwear.allCases.map { s[$0] ?? 0 } + [r.confidence, r.probabilityWet])
        }
    }
    write("e6_decision_map.csv", ["wet", "T"] + Outerwear.allCases.map(\.rawValue) + ["confidence", "pwet"], rows)
}

// MARK: - E7: regret against an oracle, vs. an unpersonalised rule

if runs("e7") {
    let engine = RecommendationEngine()
    let reps = 150, days = 60
    var rows: [[Double]] = []
    func realisedCost(_ r: ChildRecommendation, signals: DaySignals, theta: Double, wet: Bool) -> Double {
        let o = r.outerwear
        var c = 0.0
        for w in signals.windows {
            let e = w.feelsLike - engine.rawnessEffect * (w.rawness ?? 0) + theta
            c += engine.thermalCost(o, effective: e, shellMid: o == .softshell ? r.mid : nil)
            if wet && !o.isWaterproof { c += (config.overallWetFromAboveCost + config.overallWetGroundCost) / 2 * o.wetExposure * engine.wetHarm(effective: e) }
        }
        return c
    }
    for theta in [-2.0, 1.5] {
        var cumFixed = Array(repeating: 0.0, count: days + 1), cumBylta = cumFixed
        for rep in 0..<reps {
            var rng = RNG(s: UInt64(123_000 + rep + Int(theta * 10)))
            var learner = ChildProfile(name: "b", ageYears: 4, ownedItems: simWardrobe)
            let fixed = ChildProfile(name: "f", ageYears: 4, learned: ComfortBelief(mean: 0, sd: 0.05), ownedItems: simWardrobe)
            let oracle = ChildProfile(name: "o", ageYears: 4, learned: ComfortBelief(mean: theta, sd: 0.05), ownedItems: simWardrobe)
            var accF = 0.0, accB = 0.0
            for d in 1...days {
                let T = rng.uniform(-8, 12)
                let rainy = rng.bernoulli(0.4)
                let day = rainy ? makeDay(d, T: T, pop: 0.7, mm: 0.8) : makeDay(d, T: T)
                let signals = engine.signals(for: day)
                guard let rb = engine.recommend(signals: signals, date: day.date, child: learner),
                      let rf = engine.recommend(signals: signals, date: day.date, child: fixed),
                      let ro = engine.recommend(signals: signals, date: day.date, child: oracle) else { continue }
                let wet = rng.bernoulli(ro.probabilityWet)
                let co = realisedCost(ro, signals: signals, theta: theta, wet: wet)
                accF += realisedCost(rf, signals: signals, theta: theta, wet: wet) - co
                accB += realisedCost(rb, signals: signals, theta: theta, wet: wet) - co
                cumFixed[d] += accF; cumBylta[d] += accB
                if rng.bernoulli(0.85) {
                    let a = answer(u: rb.exposure.comfortMargin + theta, noise: 1.5, rng: &rng)
                    learner = Learner().apply([FeedbackReport(date: rb.exposure.date, source: .parent, answer: a)],
                                              exposure: rb.exposure, to: learner).0
                }
            }
        }
        for d in 0...days { rows.append([theta, Double(d), cumFixed[d] / Double(reps), cumBylta[d] / Double(reps)]) }
    }
    write("e7_regret.csv", ["theta", "day", "fixed", "bylta"], rows)
}

print("done")
