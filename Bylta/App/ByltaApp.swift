import SwiftUI
import SwiftData

@main
struct ByltaApp: App {
    let container: ModelContainer
    @State private var weather: WeatherStore

    init() {
        let container = try! ModelContainer(for: ChildRecord.self, DayRecord.self, FeedbackRecord.self, CachedWeather.self)
        self.container = container
        #if DEBUG
        if CommandLine.arguments.contains("-seedDemo"),
           (try? container.mainContext.fetchCount(FetchDescriptor<ChildRecord>())) == 0 {
            container.mainContext.insert(ChildRecord(name: "Alva", ageYears: 5, baseOffset: 0.5, sortOrder: 0))
            container.mainContext.insert(ChildRecord(name: "Ville", ageYears: 3, baseOffset: -1, sortOrder: 1))
        }
        #endif
        _weather = State(initialValue: WeatherStore(context: container.mainContext))
    }

    var body: some Scene {
        WindowGroup {
            TodayView()
                .environment(weather)
        }
        .modelContainer(container)
    }
}
