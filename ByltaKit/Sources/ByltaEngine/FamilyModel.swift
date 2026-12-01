import Foundation

/// The full Bayesian learning model for a family.
///
/// **Comfort (hierarchical).** Each child's offset is a family effect plus an individual deviation:
///
///     δ        ~ Normal(0, familyShiftSD)          how this family/yard runs compared with the rules
///     θ_i | δ  ~ Normal(δ + a(age_i), individualSD)  child i; a = age prior (the youngest run colder)
///     answer   ~ OrderedProbit(margin_i + θ_i)     each report, with the reporter's own noise
///
/// Siblings share strength through δ: a new child starts from what the others have taught the model,
/// and a child with many reports keeps their own posterior. Every posterior is an exact grid computation.
///
/// **Outfit limits (learned thresholds).** Each outerwear has a shift β_o ~ Normal(m_o, s_o), where m_o, s_o come
/// from an expert rule if given (e.g. the preschool's "lined rain gear from +5 °C") and are (0, outfitShiftSD) otherwise:
/// how much warmer (+) or colder (−) it performs than its nominal comfort band. Reports given while wearing
/// that outfit move it. β and θ are fitted by a few rounds of coordinate updates (empirical Bayes:
/// each conditions on the other's posterior mean).
///
/// **Wetness.** A Bayesian logistic calibration per child (see `WetCalibration`).
public struct FamilyModel: Sendable {
    public var config: RuleConfig
    public var learnOutfitShifts: Bool
    public var rounds: Int

    public init(config: RuleConfig = .default, learnOutfitShifts: Bool = true, rounds: Int = 2) {
        self.config = config
        self.learnOutfitShifts = learnOutfitShifts
        self.rounds = rounds
    }

    public struct Member: Sendable {
        public var child: ChildProfile
        public var days: [FeedbackDay]
        public init(child: ChildProfile, days: [FeedbackDay]) {
            self.child = child
            self.days = days
        }
    }

    public struct Fit: Sendable {
        /// Each child with `learned` = posterior over θ_i and `wetness` = calibration.
        public var profiles: [UUID: ChildProfile]
        /// Posterior over the family effect δ.
        public var family: ComfortBelief
        /// Posterior over each outerwear's shift β_o.
        public var outfitShifts: [Outerwear: ComfortBelief]
        /// Per child, one entry per feedback day: before → after.
        public var steps: [UUID: [LearningStep]]
        /// Number of feedback days the fit used.
        public var days: Int
        /// Posterior over the raw-cold effect ρ (°C at full rawness).
        public var rawness: ComfortBelief = ComfortBelief(mean: RuleConfig.default.rawnessPriorMean, sd: RuleConfig.default.rawnessPriorSD)

        public var outfitShiftMeans: [Outerwear: Double] { outfitShifts.mapValues(\.mean) }
    }

    // MARK: Public entry point

    /// Fits the model to all feedback and replays it day by day for the history.
    public func fit(_ members: [Member]) -> Fit {
        let all = members.flatMap { m in m.days.filter { !$0.reports.isEmpty }.map { (m.child.id, $0) } }
            .sorted { $0.1.exposure.date < $1.1.exposure.date }
        var steps: [UUID: [LearningStep]] = [:]
        var included: [UUID: [FeedbackDay]] = [:]
        var current = posterior(members.map { Member(child: $0.child, days: []) })

        for (childID, day) in all {
            included[childID, default: []].append(day)
            let next = posterior(members.map { Member(child: $0.child, days: included[$0.child.id] ?? []) })
            if let b = current.profiles[childID], let a = next.profiles[childID] {
                var probe = b.wetness
                let leaky = Learner.updateWetness(&probe, reports: day.reports, exposure: day.exposure)
                steps[childID, default: []].append(LearningStep(
                    date: day.exposure.date, reports: day.reports,
                    offsetBefore: b.offsetMean, offsetAfter: a.offsetMean,
                    sdBefore: b.offsetSD, sdAfter: a.offsetSD,
                    wetRateBefore: b.wetness.calibrate(0.3), wetRateAfter: a.wetness.calibrate(0.3),
                    leakyRainGearSuspected: leaky))
            }
            current = next
        }
        // Days with only a "what the others wore" observation move the garment limits but have no per-child step.
        if members.contains(where: { $0.days.contains { $0.reports.isEmpty && $0.peersWore != nil } }) {
            current = posterior(members)
        }
        current.steps = steps
        return current
    }

    // MARK: The posterior

    private static let grid = ComfortBelief.grid

    private func logNormal(_ x: Double, _ mu: Double, _ sd: Double) -> Double {
        -0.5 * pow((x - mu) / sd, 2) - log(sd)
    }

    private func logSumExp(_ xs: [Double]) -> Double {
        guard let m = xs.max(), m > -.infinity else { return -.infinity }
        return m + log(xs.reduce(0) { $0 + exp($1 - m) })
    }

    /// Log-likelihood over the θ grid for one child, given outfit shifts.
    /// Effective temperature of a day for the margin: wind chill − ρ·rawness + parent setting + garment shift.
    private func effective(_ e: DayExposure, child: ChildProfile, shift: Double, rho: Double) -> Double {
        e.coldestFeelsLike - rho * (e.rawness ?? 0) + child.baseOffset + shift
    }

    private func comfortLogLik(_ days: [FeedbackDay], child: ChildProfile, shifts: [Outerwear: Double], rho: Double) -> [Double] {
        var ll = Array(repeating: 0.0, count: Self.grid.count)
        for day in days {
            let e = day.exposure
            let d = config.comfortMargin(e.outerwear, effective: effective(e, child: child, shift: shifts[e.outerwear] ?? 0, rho: rho))
            let scale = Learner.dayScale(day.reports)
            for r in day.reports where r.answer != .gotWet {
                let power = r.source.weight * scale
                for (k, theta) in Self.grid.enumerated() {
                    let p = Learner.comfortLikelihood(r.answer, u: d + theta, tau: config.feedbackTau, noise: r.source.comfortNoise)
                    ll[k] += power * log(max(p, 1e-12))
                }
            }
        }
        return ll
    }

    /// The current posterior only (no per-day history): what the Today screen needs.
    public func current(_ members: [Member]) -> Fit { posterior(members) }

    func posterior(_ members: [Member]) -> Fit {
        let g = Self.grid
        let tau = config.individualSD
        // log N(θ_k; δ_j + a_i, τ), indexed [j][k], per child (a_i = age prior mean).
        func kernel(age: Int) -> [[Double]] {
            let a = config.agePriorMean(ageYears: age)
            return g.map { delta in g.map { theta in logNormal(theta, delta + a, tau) } }
        }
        let kernels = members.map { kernel(age: $0.child.ageYears) }
        let logPriorDelta = g.map { logNormal($0, 0, config.familyShiftSD) }

        func prior(_ o: Outerwear) -> ComfortBelief { let p = config.outfitPrior(o); return ComfortBelief(mean: p.mean, sd: p.sd) }
        var shiftPosteriors: [Outerwear: ComfortBelief] = Dictionary(uniqueKeysWithValues: Outerwear.allCases.map { ($0, prior($0)) })
        var shifts: [Outerwear: Double] = shiftPosteriors.mapValues(\.mean)
        var childPosteriors: [UUID: ComfortBelief] = [:]
        var family = ComfortBelief(mean: 0, sd: config.familyShiftSD)
        let rhoPrior = ComfortBelief(mean: config.rawnessPriorMean, sd: config.rawnessPriorSD)
        var rawness = rhoPrior
        var rho = rawness.mean

        for _ in 0..<max(1, learnOutfitShifts ? rounds : 1) {
            // 1. Child likelihoods and their marginal evidence about δ.
            let ll = members.map { comfortLogLik($0.days, child: $0.child, shifts: shifts, rho: rho) }
            let m: [[Double]] = zip(ll, kernels).map { l, k in k.map { row in logSumExp(zip(row, l).map(+)) } }
            let total = (0..<g.count).map { j in logPriorDelta[j] + m.reduce(0) { $0 + $1[j] } }
            family = ComfortBelief(logWeights: total)

            // 2. Each child: own likelihood × family prior built from the *other* children (leave-one-out).
            for (i, member) in members.enumerated() {
                let loo = ComfortBelief(logWeights: (0..<g.count).map { j in total[j] - m[i][j] })
                let logPriorTheta = g.indices.map { k in
                    logSumExp(g.indices.map { j in log(max(loo.weights[j], 1e-300)) + kernels[i][j][k] })
                }
                childPosteriors[member.child.id] = ComfortBelief(logWeights: zip(ll[i], logPriorTheta).map(+))
            }

            // 3. Outfit shifts, conditioning on each child's posterior-mean θ.
            guard learnOutfitShifts else { break }
            for o in Outerwear.allCases {
                let pr = config.outfitPrior(o)
                var lp = g.map { logNormal($0, pr.mean, pr.sd) }
                var any = false
                // What the other children wore: once per day for the family (siblings share a preschool).
                var seenPeerDays = Set<Date>()
                for member in members {
                    for day in member.days where day.peersWore == o {
                        let key = Calendar.current.startOfDay(for: day.exposure.date)
                        guard seenPeerDays.insert(key).inserted else { continue }
                        any = true
                        let typical = day.exposure.coldestFeelsLike - rho * (day.exposure.rawness ?? 0)
                        for (k, beta) in g.enumerated() {
                            let d = config.comfortMargin(o, effective: typical + beta)
                            let p = Learner.comfortLikelihood(.justRight, u: d, tau: config.feedbackTau, noise: config.peerNoise)
                            lp[k] += config.peerWeight * log(max(p, 1e-12))
                        }
                    }
                }
                for member in members {
                    let theta = childPosteriors[member.child.id]?.mean ?? 0
                    for day in member.days where day.exposure.outerwear == o {
                        let scale = Learner.dayScale(day.reports)
                        for r in day.reports where r.answer != .gotWet {
                            any = true
                            for (k, beta) in g.enumerated() {
                                let d = config.comfortMargin(o, effective: effective(day.exposure, child: member.child, shift: beta, rho: rho))
                                let p = Learner.comfortLikelihood(r.answer, u: d + theta, tau: config.feedbackTau, noise: r.source.comfortNoise)
                                lp[k] += r.source.weight * scale * log(max(p, 1e-12))
                            }
                        }
                    }
                }
                let post = any ? ComfortBelief(logWeights: lp) : prior(o)
                shiftPosteriors[o] = post
                shifts[o] = post.mean
            }

            // 4. The raw-cold effect ρ, from days with some rawness, conditioning on θ̂ and β̂.
            var lp = g.map { logNormal($0, config.rawnessPriorMean, config.rawnessPriorSD) }
            var any = false
            for member in members {
                let theta = childPosteriors[member.child.id]?.mean ?? 0
                for day in member.days where (day.exposure.rawness ?? 0) > 0.05 {
                    let scale = Learner.dayScale(day.reports)
                    for r in day.reports where r.answer != .gotWet {
                        any = true
                        for (k, rhoK) in g.enumerated() {
                            let o = day.exposure.outerwear
                            let d = config.comfortMargin(o, effective: effective(day.exposure, child: member.child,
                                                                                 shift: shifts[o] ?? 0, rho: rhoK))
                            let p = Learner.comfortLikelihood(r.answer, u: d + theta, tau: config.feedbackTau, noise: r.source.comfortNoise)
                            lp[k] += r.source.weight * scale * log(max(p, 1e-12))
                        }
                    }
                }
            }
            rawness = any ? ComfortBelief(logWeights: lp) : rhoPrior
            rho = rawness.mean
        }

        var profiles: [UUID: ChildProfile] = [:]
        for member in members {
            var c = member.child
            c.learned = childPosteriors[c.id] ?? ComfortBelief(mean: config.agePriorMean(ageYears: c.ageYears),
                                                               sd: (pow(config.familyShiftSD, 2) + pow(tau, 2)).squareRoot())
            c.wetness = WetCalibration()
            for day in member.days.sorted(by: { $0.exposure.date < $1.exposure.date }) {
                _ = Learner.updateWetness(&c.wetness, reports: day.reports, exposure: day.exposure)
            }
            profiles[c.id] = c
        }
        return Fit(profiles: profiles, family: family, outfitShifts: shiftPosteriors, steps: [:],
                   days: members.reduce(0) { $0 + $1.days.count }, rawness: rawness)
    }
}
