import Foundation

public enum FeedbackAnswer: String, Sendable, Codable, CaseIterable {
    case tooCold, justRight, tooWarm, gotWet
}

/// Who said it. Sources differ in how much we trust them.
public enum FeedbackSource: String, Sendable, Codable, CaseIterable {
    case parent     // after pickup
    case teacher    // the preschool staff saw the whole day
    case child      // "I was freezing!" Honest, but noisy

    /// Noise (°C) of the latent comfort when this source reports it.
    var comfortNoise: Double {
        switch self { case .teacher: 1.2; case .parent: 1.5; case .child: 2.5 }
    }
    /// How much one report counts.
    var weight: Double {
        switch self { case .teacher: 1.0; case .parent: 1.0; case .child: 0.6 }
    }
}

public struct FeedbackReport: Sendable, Codable, Equatable, Identifiable {
    public var id: UUID
    public var date: Date
    public var source: FeedbackSource
    public var answer: FeedbackAnswer
    public var note: String?

    public init(id: UUID = UUID(), date: Date, source: FeedbackSource, answer: FeedbackAnswer, note: String? = nil) {
        self.id = id
        self.date = date
        self.source = source
        self.answer = answer
        self.note = note
    }
}

/// What the child actually faced and wore, saved with the recommendation so later feedback can be interpreted.
public struct DayExposure: Sendable, Codable, Equatable {
    public var date: Date
    public var outerwear: Outerwear
    /// How generous the outfit was at the child's *base* offset (°C): + too warm, − too cold, 0 inside its comfort band.
    public var comfortMargin: Double
    public var coldestFeelsLike: Double
    public var warmestTemperature: Double
    public var probabilityWet: Double
    /// How raw the day was (0–1); nil for records made before raw cold was modelled.
    public var rawness: Double?

    public init(date: Date, outerwear: Outerwear, comfortMargin: Double, coldestFeelsLike: Double,
                warmestTemperature: Double, probabilityWet: Double, rawness: Double? = nil) {
        self.date = date
        self.outerwear = outerwear
        self.comfortMargin = comfortMargin
        self.coldestFeelsLike = coldestFeelsLike
        self.warmestTemperature = warmestTemperature
        self.probabilityWet = probabilityWet
        self.rawness = rawness
    }
}

/// One entry in the history shown in settings.
public struct LearningStep: Sendable, Codable, Equatable {
    public var date: Date
    public var reports: [FeedbackReport]
    public var offsetBefore: Double, offsetAfter: Double
    public var sdBefore: Double, sdAfter: Double
    /// Calibrated P(gets wet) on a day the weather model calls 30 %.
    public var wetRateBefore: Double, wetRateAfter: Double
    public var leakyRainGearSuspected: Bool
}

/// The elementary Bayesian update for one child and one day:
/// - Comfort is an ordinal probit on latent comfort u = margin + θ, where θ is the child's learned offset.
///   "Too cold" makes small θ (a child who runs cold) more likely, "too warm" the opposite, and "just right" narrows the belief.
/// - Getting wet in a non-waterproof outfit updates a Bayesian logistic calibration of the predicted P(wet).
///   Dry days count too, so it is honest about the denominator.
/// `FamilyModel` builds the full hierarchical model on top of the same likelihoods.
public struct Learner: Sendable {
    public var config: RuleConfig
    public init(config: RuleConfig = .default) { self.config = config }

    /// Most total weight one day's reports may carry. Several reports about one day are not independent.
    static let maxWeightPerDay = 1.5

    /// The ordinal comfort likelihood P(answer | latent comfort u) for one report.
    static func comfortLikelihood(_ answer: FeedbackAnswer, u: Double, tau: Double, noise s: Double) -> Double {
        let pCold = Physics.normalCDF((-tau - u) / s)
        let pWarm = 1 - Physics.normalCDF((tau - u) / s)
        switch answer {
        case .tooCold: return pCold
        case .tooWarm: return pWarm
        case .justRight: return max(1 - pCold - pWarm, 1e-9)
        case .gotWet: return 1
        }
    }

    /// Per-report power so that one day's chorus of reports is capped.
    static func dayScale(_ reports: [FeedbackReport]) -> Double {
        let total = reports.reduce(0) { $0 + $1.source.weight }
        return total > maxWeightPerDay ? maxWeightPerDay / total : 1
    }

    /// Updates a wetness calibration with one day's outcome (if it is informative).
    static func updateWetness(_ w: inout WetCalibration, reports: [FeedbackReport], exposure: DayExposure) -> Bool {
        let wetReports = reports.filter { $0.answer == .gotWet }
        if exposure.outerwear.isWaterproof {
            if let weight = wetReports.map(\.source.weight).max() {
                w.wetInRainGear += weight
                return w.wetInRainGear >= 2
            }
        } else if let weight = reports.map(\.source.weight).max() {
            w.update(predicted: exposure.probabilityWet, gotWet: !wetReports.isEmpty, weight: weight)
        }
        return false
    }

    public func apply(_ reports: [FeedbackReport], exposure: DayExposure, to child: ChildProfile) -> (ChildProfile, LearningStep) {
        var updated = child
        let before = child.learned
        let wetBefore = child.wetness.calibrate(0.3)
        let scale = Self.dayScale(reports)
        let d = exposure.comfortMargin

        for r in reports where r.answer != .gotWet {
            updated.learned.update(power: r.source.weight * scale) { theta in
                Self.comfortLikelihood(r.answer, u: d + theta, tau: config.feedbackTau, noise: r.source.comfortNoise)
            }
        }
        let leaky = Self.updateWetness(&updated.wetness, reports: reports, exposure: exposure)

        let step = LearningStep(
            date: exposure.date, reports: reports,
            offsetBefore: child.baseOffset + before.mean, offsetAfter: updated.offsetMean,
            sdBefore: before.sd, sdAfter: updated.learned.sd,
            wetRateBefore: wetBefore, wetRateAfter: updated.wetness.calibrate(0.3),
            leakyRainGearSuspected: leaky)
        return (updated, step)
    }
}

/// One day of feedback, with what the child wore and faced that day.
public struct FeedbackDay: Sendable, Codable, Equatable {
    public var exposure: DayExposure
    public var reports: [FeedbackReport]
    /// What most of the other children wore that day. Evidence about where the preschool's outfit limits lie
    /// (the garment shifts β), never about this child's own offset. Optional for older logs.
    public var peersWore: Outerwear?
    public init(exposure: DayExposure, reports: [FeedbackReport], peersWore: Outerwear? = nil) {
        self.exposure = exposure
        self.reports = reports
        self.peersWore = peersWore
    }
}

extension Learner {
    /// Rebuilds the child's learned beliefs from the prior by replaying every feedback day in order.
    /// The log is the single source of truth: deleting a mistaken report and replaying undoes it.
    public func replay(_ days: [FeedbackDay], for child: ChildProfile) -> (ChildProfile, [LearningStep]) {
        var c = child
        c.learned = ComfortBelief(mean: 0, sd: config.offsetPriorSD)
        c.wetness = WetCalibration()
        var steps: [LearningStep] = []
        for day in days.sorted(by: { $0.exposure.date < $1.exposure.date }) where !day.reports.isEmpty {
            let (next, step) = apply(day.reports, exposure: day.exposure, to: c)
            c = next
            steps.append(step)
        }
        return (c, steps)
    }
}
