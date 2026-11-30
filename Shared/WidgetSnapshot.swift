import Foundation
import SwiftUI
#if canImport(ActivityKit)
import ActivityKit
#endif

/// What the widgets and the Live Activity show. The app pre-formats everything (and localises it),
/// so the extension needs no engine and stays tiny.
struct WidgetSnapshot: Codable, Hashable {
    struct Kid: Codable, Hashable, Identifiable {
        var id: String { "\(name)|\(outerwear)|\(items.joined())" }
        var name: String
        var outerwear: String
        var symbol: String
        /// Two hex colours for the outerwear tile.
        var tint: [UInt32]
        var confidence: Double
        /// Short "emoji name" items, most important first.
        var items: [String]
        var pack: [String]
        var changeAtLunch: String?
    }

    struct Day: Codable, Hashable {
        var date: Date
        var title: String          // "Idag" / "Imorgon"
        var summary: String        // "2° → 4° · känns −1°"
        var symbol: String         // weather symbol for the day
        var mood: [UInt32]         // three background colours
        var kids: [Kid]
        /// "−2°" (wind + raw cold, coldest window) and "2° → 4°". Optional so older snapshots still decode.
        var feels: String? = nil
        var range: String? = nil
        /// "känns som" / "feels like", localised by the app (the extension has no string catalog).
        var feelsLabel: String? = nil
    }

    var today: Day?
    var tomorrow: Day?
    var updated: Date
    var packLabel: String
    /// Localised by the app ("Idag"/"Today", "Imorgon"/"Tomorrow"); optional so older snapshots still decode.
    var todayLabel: String?
    var tomorrowLabel: String?

    static let appGroup = "group.se.bylta.app.7R6QL53THM"

    static var fileURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?.appending(path: "snapshot.json")
    }

    static func load() -> WidgetSnapshot? {
        guard let url = fileURL, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }

    func save() {
        guard let url = Self.fileURL, let data = try? JSONEncoder().encode(self) else { return }
        try? data.write(to: url, options: .atomic)
    }

    /// Before 16:00 the widgets show the current day; after that, the next day, for laying out clothes in the
    /// evening. Days are matched by *date* (a snapshot made yesterday still works after midnight) and relabelled
    /// relative to `date`. A snapshot that has neither day returns nil rather than showing an old day.
    func day(at date: Date) -> Day? {
        let cal = Calendar.current
        let wanted = cal.component(.hour, from: date) >= 16 ? cal.date(byAdding: .day, value: 1, to: date)! : date
        guard var d = [today, tomorrow].compactMap({ $0 }).first(where: { cal.isDate($0.date, inSameDayAs: wanted) })
        else { return nil }
        d.title = cal.isDate(d.date, inSameDayAs: date) ? (todayLabel ?? "Idag") : (tomorrowLabel ?? "Imorgon")
        return d
    }

    static let placeholder = WidgetSnapshot(
        today: Day(date: .now, title: "Idag", summary: "1° → 3° · känns −2°", symbol: "cloud.sleet.fill",
                   mood: [0x172238, 0x141C2C, 0x1C2A40],
                   kids: [
                    Kid(name: "Alva", outerwear: "Fodrade galonkläder", symbol: "umbrella.fill", tint: [0x3F8A84, 0x386F8F],
                        confidence: 0.82, items: ["🐑 Ull", "🧶 Fleece", "🧤 Vantar"], pack: ["🧦 Ullstrumpor"], changeAtLunch: nil),
                    Kid(name: "Ville", outerwear: "Vinteroverall", symbol: "snowflake", tint: [0x5873A8, 0x4E5791],
                        confidence: 0.64, items: ["🐑 Ull", "🧢 Tjock mössa", "🥾 Kängor"], pack: ["🧥 Galonkläder"], changeAtLunch: nil),
                   ], feels: "−2°", range: "1° → 3°"),
        tomorrow: nil, updated: .now, packLabel: "I väskan")
}

extension Color {
    static func widgetHex(_ v: UInt32) -> Color {
        Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}

#if canImport(ActivityKit)
/// The morning Live Activity: from waking up until drop-off.
struct MorningActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var day: WidgetSnapshot.Day
    }
    var packLabel: String
}
#endif
