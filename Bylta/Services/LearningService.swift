import Foundation
import SwiftData
import ByltaEngine

/// Glue between SwiftData and the engine's `Learner`: the learned profile is
/// always recomputed from the feedback log, never stored.
@MainActor
enum LearningService {
    static func dayStart(_ d: Date) -> Date { Calendar.current.startOfDay(for: d) }

    static func feedbackDays(for child: ChildRecord, in context: ModelContext) -> [FeedbackDay] {
        let id = child.id
        let days = (try? context.fetch(FetchDescriptor<DayRecord>(predicate: #Predicate { $0.childID == id }))) ?? []
        let reports = (try? context.fetch(FetchDescriptor<FeedbackRecord>(predicate: #Predicate { $0.childID == id }))) ?? []
        let byDay = Dictionary(grouping: reports, by: \.day)
        return days.compactMap { d in
            guard let e = d.exposure, let r = byDay[d.day], !r.isEmpty else { return nil }
            return FeedbackDay(exposure: e, reports: r.compactMap(\.report))
        }
    }

    /// Cache: the fit only changes when feedback, day records or the kids' settings change.
    private static var cache: (key: String, fit: FamilyModel.Fit)?
    private static var historyCache: (key: String, fit: FamilyModel.Fit)?

    private static func members(in context: ModelContext) -> (key: String, members: [FamilyModel.Member]) {
        let children = (try? context.fetch(FetchDescriptor<ChildRecord>(sortBy: [SortDescriptor(\.sortOrder)]))) ?? []
        let feedbackCount = (try? context.fetchCount(FetchDescriptor<FeedbackRecord>())) ?? 0
        let dayCount = (try? context.fetchCount(FetchDescriptor<DayRecord>())) ?? 0
        let key = "\(feedbackCount)-\(dayCount)-" + children.map { "\($0.id)\($0.baseOffset)" }.joined()
        return (key, children.map { .init(child: $0.baseProfile, days: feedbackDays(for: $0, in: context)) })
    }

    /// The family's current posterior: hierarchical comfort, learned outfit limits, wet calibration.
    static func fit(in context: ModelContext) -> FamilyModel.Fit {
        let (key, m) = members(in: context)
        if let c = cache, c.key == key { return c.fit }
        let f = FamilyModel().current(m)
        cache = (key, f)
        return f
    }

    /// The same, replayed day by day for the history views (slower; computed on demand).
    static func fitWithHistory(in context: ModelContext) -> FamilyModel.Fit {
        let (key, m) = members(in: context)
        if let c = historyCache, c.key == key { return c.fit }
        let f = FamilyModel().fit(m)
        historyCache = (key, f)
        return f
    }

    /// An engine that knows what the family has learned about each outfit.
    static func engine(in context: ModelContext) -> RecommendationEngine {
        RecommendationEngine(outfitShifts: fit(in: context).outfitShiftMeans)
    }

    static func profile(for child: ChildRecord, in context: ModelContext) -> (ChildProfile, [LearningStep]) {
        (fit(in: context).profiles[child.id] ?? child.baseProfile, [])
    }

    static func history(for child: ChildRecord, in context: ModelContext) -> (ChildProfile, [LearningStep]) {
        let f = fitWithHistory(in: context)
        return (f.profiles[child.id] ?? child.baseProfile, f.steps[child.id] ?? [])
    }

    /// Saves today's recommendation so that feedback can be read against it later.
    static func record(_ rec: ChildRecommendation, signals: DaySignals, day: Date, in context: ModelContext) {
        let start = dayStart(day), id = rec.childID
        let existing = try? context.fetch(FetchDescriptor<DayRecord>(predicate: #Predicate { $0.childID == id && $0.day == start }))
        existing?.forEach(context.delete)
        context.insert(DayRecord(childID: id, day: start, exposure: rec.exposure, signals: signals))
        try? context.save()
        FamilySync.shared?.dayRecorded(child: id, day: start)
    }

    static func addFeedback(child: UUID, day: Date, source: FeedbackSource, answer: FeedbackAnswer, note: String?, in context: ModelContext) {
        let record = FeedbackRecord(childID: child, day: dayStart(day), source: source, answer: answer, note: note)
        context.insert(record)
        try? context.save()
        FamilySync.shared?.feedbackAdded(record.id)
    }
}
