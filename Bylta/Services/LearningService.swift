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
        // "What the other kids wore" is one observation per day for the family, whichever child it was saved under.
        let peers = (try? context.fetch(FetchDescriptor<FeedbackRecord>(predicate: #Predicate { $0.sourceRaw == "peers" }))) ?? []
        let peersByDay = Dictionary(grouping: peers, by: \.day).compactMapValues { $0.max { $0.createdAt < $1.createdAt }?.peersWore }
        return days.compactMap { d in
            guard let e = d.exposure else { return nil }
            let r = (byDay[d.day] ?? []).compactMap(\.report)
            let p = peersByDay[d.day]
            guard !r.isEmpty || p != nil else { return nil }
            return FeedbackDay(exposure: e, reports: r, peersWore: p)
        }
    }

    /// Cache: the fit only changes when feedback, day records or the kids' settings change.
    private static var cache: (key: String, fit: FamilyModel.Fit)?
    private static var historyCache: (key: String, fit: FamilyModel.Fit)?
    /// Bumped by every write path (local or synced), so in-place updates also invalidate the cache.
    private static var generation = 0
    static func invalidate() { generation &+= 1 }

    private static func members(in context: ModelContext) -> (key: String, members: [FamilyModel.Member]) {
        let children = (try? context.fetch(FetchDescriptor<ChildRecord>(sortBy: [SortDescriptor(\.sortOrder)]))) ?? []
        let feedbackCount = (try? context.fetchCount(FetchDescriptor<FeedbackRecord>())) ?? 0
        let dayCount = (try? context.fetchCount(FetchDescriptor<DayRecord>())) ?? 0
        let key = "\(generation)-\(feedbackCount)-\(dayCount)-\(AppSettings.preschoolLinedFrom ?? .nan)-" + children.map {
            "\($0.id)|\($0.name)|\($0.ageYears)|\($0.baseOffset)|\($0.ownedItemsData?.hashValue ?? 0)|\($0.overallWaterColumn ?? 0)"
        }.joined(separator: ";")
        return (key, children.map { .init(child: $0.baseProfile, days: feedbackDays(for: $0, in: context)) })
    }

    /// The family's current posterior: hierarchical comfort, learned outfit limits, wet calibration.
    static func fit(in context: ModelContext) -> FamilyModel.Fit {
        let (key, m) = members(in: context)
        if let c = cache, c.key == key { return c.fit }
        let f = FamilyModel(config: AppSettings.ruleConfig).current(m)
        cache = (key, f)
        return f
    }

    /// The same, replayed day by day for the history views (slower; computed on demand).
    static func fitWithHistory(in context: ModelContext) -> FamilyModel.Fit {
        let (key, m) = members(in: context)
        if let c = historyCache, c.key == key { return c.fit }
        let f = FamilyModel(config: AppSettings.ruleConfig).fit(m)
        historyCache = (key, f)
        return f
    }

    /// An engine that knows what the family has learned about each outfit.
    static func engine(in context: ModelContext) -> RecommendationEngine {
        let f = fit(in: context)
        return RecommendationEngine(config: AppSettings.ruleConfig, outfitShifts: f.outfitShiftMeans, rawnessEffect: f.rawness.mean)
    }

    static func profile(for child: ChildRecord, in context: ModelContext) -> (ChildProfile, [LearningStep]) {
        (fit(in: context).profiles[child.id] ?? child.baseProfile, [])
    }

    static func history(for child: ChildRecord, in context: ModelContext) -> (ChildProfile, [LearningStep]) {
        let f = fitWithHistory(in: context)
        return (f.profiles[child.id] ?? child.baseProfile, f.steps[child.id] ?? [])
    }

    /// Saves today's recommendation so that feedback can be read against it later.
    ///
    /// Write-once: the record is what the child actually wore. It may be refreshed until the first outdoor
    /// window starts (the forecast can change at breakfast), but never after that and never once feedback
    /// exists for the day. Otherwise feedback would re-score against an outfit recomputed *from* that
    /// feedback, and the model would over-correct itself.
    static func record(_ rec: ChildRecommendation, signals: DaySignals, day: Date, in context: ModelContext, now: Date = .now) {
        let start = dayStart(day), id = rec.childID
        let existing = (try? context.fetch(FetchDescriptor<DayRecord>(predicate: #Predicate { $0.childID == id && $0.day == start }))) ?? []
        if !existing.isEmpty {
            let feedbackToday = (try? context.fetchCount(FetchDescriptor<FeedbackRecord>(
                predicate: #Predicate { $0.childID == id && $0.day == start }))) ?? 0
            let m = AppSettings.windows.first?.startMinute ?? 540
            let firstWindow = Calendar.current.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: start) ?? start
            if feedbackToday > 0 || now >= firstWindow { return }
        }
        existing.forEach(context.delete)
        context.insert(DayRecord(childID: id, day: start, exposure: rec.exposure, signals: signals))
        try? context.save()
        invalidate()
        FamilySync.shared?.dayRecorded(child: id, day: start)
    }

    static func addFeedback(child: UUID, day: Date, source: FeedbackSource, answer: FeedbackAnswer, note: String?, in context: ModelContext) {
        let record = FeedbackRecord(childID: child, day: dayStart(day), source: source, answer: answer, note: note)
        context.insert(record)
        try? context.save()
        invalidate()
        FamilySync.shared?.feedbackAdded(record.id)
    }

    /// Saves what most of the other kids wore today, replacing any earlier answer for the day (for the whole family).
    static func setPeers(_ o: Outerwear, child: UUID, day: Date, in context: ModelContext) {
        let start = dayStart(day), src = FeedbackRecord.peersSource
        let old = (try? context.fetch(FetchDescriptor<FeedbackRecord>(predicate: #Predicate { $0.sourceRaw == src && $0.day == start }))) ?? []
        for f in old { FamilySync.shared?.feedbackDeleted(f.id); context.delete(f) }
        let record = FeedbackRecord(childID: child, day: start, source: .parent, answer: .justRight)
        record.sourceRaw = src
        record.answerRaw = o.rawValue
        context.insert(record)
        try? context.save()
        invalidate()
        FamilySync.shared?.feedbackAdded(record.id)
    }

    /// Removes a grading (a mis-tap); the model refits without it.
    static func removeFeedback(_ record: FeedbackRecord, in context: ModelContext) {
        let id = record.id
        context.delete(record)
        try? context.save()
        invalidate()
        FamilySync.shared?.feedbackDeleted(id)
    }
}
