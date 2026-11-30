import Foundation
import ByltaEngine

/// Small settings live in UserDefaults (via @AppStorage in views and these helpers).
enum SettingsKey {
    static let preschoolLat = "preschoolLat"
    static let preschoolLon = "preschoolLon"
    static let morningStart = "morningStart"     // minutes after midnight
    static let morningEnd = "morningEnd"
    static let afternoonStart = "afternoonStart"
    static let afternoonEnd = "afternoonEnd"
    static let snowOnGround = "snowOnGround"     // 0 = auto, 1 = yes, 2 = no
    static let locationMode = "locationMode"     // 0 = my location (fallback: preschool), 1 = always the preschool
}

enum AppSettings {
    static var defaults: UserDefaults { .standard }

    static var windows: [OutdoorWindow] {
        func v(_ k: String, _ d: Int) -> Int { defaults.object(forKey: k) as? Int ?? d }
        return [OutdoorWindow(startMinute: v(SettingsKey.morningStart, 540), endMinute: v(SettingsKey.morningEnd, 660)),
                OutdoorWindow(startMinute: v(SettingsKey.afternoonStart, 840), endMinute: v(SettingsKey.afternoonEnd, 960))]
    }

    static var preschool: (lat: Double, lon: Double)? {
        guard let lat = defaults.object(forKey: SettingsKey.preschoolLat) as? Double,
              let lon = defaults.object(forKey: SettingsKey.preschoolLon) as? Double else { return nil }
        return (lat, lon)
    }

    static var ground: GroundObservation {
        switch defaults.integer(forKey: SettingsKey.snowOnGround) {
        case 1: GroundObservation(snowOnGround: true)
        case 2: GroundObservation(snowOnGround: false)
        default: .none
        }
    }

    static var language: ReasonFormatter.Language {
        Locale.current.language.languageCode?.identifier == "en" ? .en : .sv
    }
}
