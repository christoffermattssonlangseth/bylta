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

    static func profile(for child: ChildRecord, in context: ModelContext) -> (ChildProfile, [LearningStep]) {
        Learner().replay(feedbackDays(for: child, in: context), for: child.baseProfile)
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
