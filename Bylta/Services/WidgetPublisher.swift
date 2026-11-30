import Foundation
import SwiftData
import WidgetKit
import ActivityKit
import ByltaEngine

/// Writes today's/tomorrow's recommendations for the widgets and runs the morning Live Activity.
@MainActor
enum WidgetPublisher {
    static let autoMorningKey = "morningLiveActivity"

    static func publish(weather: WeatherStore, children: [ChildRecord], context: ModelContext) {
        let engine = LearningService.engine(in: context)
        let f = ReasonFormatter(language: AppSettings.language)
        let cal = Calendar.current
        func day(_ offset: Int, title: String) -> WidgetSnapshot.Day? {
            let date = cal.date(byAdding: .day, value: offset, to: .now)!
            guard let input = weather.dayInput(for: date) else { return nil }
            let signals = engine.signals(for: input)
            guard let first = signals.windows.first, let last = signals.windows.last else { return nil }
            var mood: DecisionZone?
            let kids: [WidgetSnapshot.Kid] = children.compactMap { c in
                let (profile, _) = LearningService.profile(for: c, in: context)
                guard let r = engine.recommend(signals: signals, date: date, child: profile) else { return nil }
                if mood == nil { mood = r.zone }
                var items: [String] = []
                if let s = f.name(r.base) { items.append("\(Look.emoji(r.base)) \(s)") }
                if let s = f.name(r.mid) { items.append("\(Look.emoji(r.mid)) \(s)") }
                if let s = f.name(r.hat) { items.append("\(Look.emoji(r.hat)) \(s)") }
                if let s = f.name(r.mittens) { items.append("\(Look.emoji(r.mittens)) \(s)") }
                items.append("\(Look.emoji(r.boots)) \(f.name(r.boots))")
                return WidgetSnapshot.Kid(
                    name: c.name, outerwear: f.name(r.outerwear), symbol: Look.symbol(r.outerwear),
                    tint: Look.gradientHex(r.outerwear), confidence: r.confidence, items: items,
                    // The other set first (it's what matters at the door), named plainly: "In the bag: 🧥 Lined rain gear".
                    pack: r.pack.filter { $0 != .spareSocks && $0 != .spareWoolSocks }
                        .sorted { ($0 == .otherOuterwear ? 0 : 1) < ($1 == .otherOuterwear ? 0 : 1) }
                        .map { p in
                            if p == .otherOuterwear, let alt = r.alternative { return "\(Look.emoji(p)) \(f.name(alt))" }
                            return "\(Look.emoji(p)) \(f.name(p, other: r.alternative))"
                        },
                    changeAtLunch: r.changeAtLunchTo.map { String(localized: "Byt till \(f.name($0).lowercased()) efter lunch") })
            }
            let mesh = WeatherMood(zone: mood).meshHex
            return WidgetSnapshot.Day(
                date: date, title: title,
                summary: "\(Look.shortTemp(first.meanTemperature)) → \(Look.shortTemp(last.meanTemperature)) · " +
                    String(localized: "känns \(Look.shortTemp(signals.windows.map(engine.feelsForKids).min()!))"),
                symbol: Look.symbol(for: first), mood: [mesh[0], mesh[4], mesh[8]], kids: kids,
                feels: Look.shortTemp(signals.windows.map(engine.feelsForKids).min()!),
                range: "\(Look.shortTemp(first.meanTemperature)) → \(Look.shortTemp(last.meanTemperature))",
                feelsLabel: String(localized: "känns som"))
        }
        let snapshot = WidgetSnapshot(today: day(0, title: String(localized: "Idag")),
                                      tomorrow: day(1, title: String(localized: "Imorgon")),
                                      updated: .now, packLabel: String(localized: "I väskan"),
                                      todayLabel: String(localized: "Idag"), tomorrowLabel: String(localized: "Imorgon"))
        snapshot.save()
        WidgetCenter.shared.reloadAllTimelines()
        updateMorningActivity(with: snapshot)
    }

    // MARK: Live Activity

    /// Drop-off time: the activity goes stale and is ended after this.
    static var dropOff: Date { Calendar.current.date(bySettingHour: 9, minute: 30, second: 0, of: .now)! }

    /// Weekday mornings only (preschool days).
    static var isMorning: Bool {
        let cal = Calendar.current
        let h = cal.component(.hour, from: .now)
        return !cal.isDateInWeekend(.now) && h >= 5 && Date.now < dropOff
    }

    private static let lastStartKey = "morningLiveActivity.lastStart"

    static func updateMorningActivity(with snapshot: WidgetSnapshot) {
        let auto = UserDefaults.standard.object(forKey: autoMorningKey) as? Bool ?? true
        let running = Activity<MorningActivityAttributes>.activities
        guard isMorning, let today = snapshot.today, !today.kids.isEmpty else {
            endMorningActivities()
            return
        }
        let content = ActivityContent(state: MorningActivityAttributes.ContentState(day: today), staleDate: dropOff)
        if !running.isEmpty {
            Task { @MainActor in
                for activity in Activity<MorningActivityAttributes>.activities { await activity.update(content) }
            }
        } else if auto, ActivityAuthorizationInfo().areActivitiesEnabled {
            // Once per morning: if the user swiped it away, don't bring it back every time the app opens.
            let d = UserDefaults.standard
            if let last = d.object(forKey: lastStartKey) as? Date, Calendar.current.isDateInToday(last) { return }
            if (try? Activity.request(attributes: MorningActivityAttributes(packLabel: snapshot.packLabel), content: content)) != nil {
                d.set(Date.now, forKey: lastStartKey)
            }
        }
    }

    static func endMorningActivities() {
        Task { @MainActor in
            for a in Activity<MorningActivityAttributes>.activities { await a.end(nil, dismissalPolicy: .immediate) }
        }
    }
}
