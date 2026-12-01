import Foundation
import SwiftData
import ByltaEngine

/// SwiftData models. The engine types are stored as JSON blobs so the
/// engine stays free of persistence concerns and can evolve independently.

@Model final class ChildRecord {
    @Attribute(.unique) var id: UUID
    var name: String
    var ageYears: Int
    /// The parent's own "runs warm (+) / cold (−)" setting in °C.
    var baseOffset: Double
    /// JSON-encoded `Set<Garment>`; nil = assume we own everything.
    var ownedItemsData: Data?
    /// The winter overall's water column in mm, if known (nil = the 10 000 mm prior).
    var overallWaterColumn: Double?
    var sortOrder: Int

    init(name: String, ageYears: Int, baseOffset: Double = 0, sortOrder: Int = 0) {
        self.id = UUID()
        self.name = name
        self.ageYears = ageYears
        self.baseOffset = baseOffset
        self.sortOrder = sortOrder
    }

    var ownedItems: Set<Garment>? {
        get { ownedItemsData.flatMap { try? JSONDecoder().decode(Set<Garment>.self, from: $0) } }
        set { ownedItemsData = newValue.flatMap { try? JSONEncoder().encode($0) } }
    }

    /// Profile before learning; `LearningService` replays feedback on top of it.
    var baseProfile: ChildProfile {
        ChildProfile(id: id, name: name, ageYears: ageYears, baseOffset: baseOffset, ownedItems: ownedItems,
                     overallWaterColumn: overallWaterColumn)
    }
}

/// What we recommended for a child on a day, with the weather snapshot behind it.
@Model final class DayRecord {
    var childID: UUID
    /// Local start of day.
    var day: Date
    var exposureData: Data
    var signalsData: Data

    init(childID: UUID, day: Date, exposure: DayExposure?, signals: DaySignals?) {
        self.childID = childID
        self.day = day
        self.exposureData = exposure.flatMap { try? JSONEncoder().encode($0) } ?? Data()
        self.signalsData = signals.flatMap { try? JSONEncoder().encode($0) } ?? Data()
    }

    var exposure: DayExposure? { try? JSONDecoder().decode(DayExposure.self, from: exposureData) }
    var signals: DaySignals? { try? JSONDecoder().decode(DaySignals.self, from: signalsData) }
}

@Model final class FeedbackRecord {
    var id: UUID
    var childID: UUID
    var day: Date
    var createdAt: Date
    var sourceRaw: String
    var answerRaw: String
    var note: String?

    init(childID: UUID, day: Date, source: FeedbackSource, answer: FeedbackAnswer, note: String? = nil) {
        self.id = UUID()
        self.childID = childID
        self.day = day
        self.createdAt = .now
        self.sourceRaw = source.rawValue
        self.answerRaw = answer.rawValue
        self.note = note
    }

    /// "What most of the other kids wore" is stored as a feedback record with this source and the outerwear
    /// as the answer, so it syncs like any grading. It is not a report about the child.
    static let peersSource = "peers"
    var peersWore: Outerwear? { sourceRaw == Self.peersSource ? Outerwear(rawValue: answerRaw) : nil }

    var report: FeedbackReport? {
        guard let s = FeedbackSource(rawValue: sourceRaw), let a = FeedbackAnswer(rawValue: answerRaw) else { return nil }
        return FeedbackReport(id: id, date: createdAt, source: s, answer: a, note: note)
    }
}

/// The last successful fetch, for offline use.
@Model final class CachedWeather {
    var fetchedAt: Date
    var latitude: Double
    var longitude: Double
    var usedDeviceLocation: Bool
    var forecastData: Data
    var recentData: Data

    init(fetchedAt: Date, latitude: Double, longitude: Double, usedDeviceLocation: Bool, forecastData: Data, recentData: Data) {
        self.fetchedAt = fetchedAt
        self.latitude = latitude
        self.longitude = longitude
        self.usedDeviceLocation = usedDeviceLocation
        self.forecastData = forecastData
        self.recentData = recentData
    }
}
