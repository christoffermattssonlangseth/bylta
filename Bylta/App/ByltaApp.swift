import SwiftUI
import SwiftData
import CloudKit
import ByltaEngine

@main
struct ByltaApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase
    let container: ModelContainer
    @State private var weather: WeatherStore
    @State private var family: FamilySync

    init() {
        // Local store only: family sync is done by FamilySync (CKSyncEngine), because SwiftData's own
        // CloudKit mirroring can't share between Apple IDs.
        let config = ModelConfiguration(cloudKitDatabase: .none)
        let container = try! ModelContainer(for: ChildRecord.self, DayRecord.self, FeedbackRecord.self, CachedWeather.self,
                                            configurations: config)
        self.container = container
        #if DEBUG
        if CommandLine.arguments.contains("-seedDemo"),
           (try? container.mainContext.fetchCount(FetchDescriptor<ChildRecord>())) == 0 {
            let alva = ChildRecord(name: "Alva", ageYears: 5, baseOffset: 0.5, sortOrder: 0)
            let ville = ChildRecord(name: "Ville", ageYears: 3, baseOffset: -1, sortOrder: 1)
            container.mainContext.insert(alva)
            container.mainContext.insert(ville)
            // Two weeks of demo feedback so the model screen has something to show.
            let cal = Calendar.current
            for i in 1...14 {
                let day = cal.startOfDay(for: cal.date(byAdding: .day, value: -i, to: .now)!)
                let outer: Outerwear = i % 3 == 0 ? .linedRainGear : .winterOverall
                for (c, answer) in [(alva, i % 4 == 0 ? FeedbackAnswer.justRight : .tooWarm),
                                    (ville, i % 5 == 0 ? FeedbackAnswer.gotWet : .tooCold)] {
                    let e = DayExposure(date: day.addingTimeInterval(16 * 3600), outerwear: outer, comfortMargin: 0,
                                        coldestFeelsLike: outer == .linedRainGear ? -1 : -4, warmestTemperature: 1, probabilityWet: 0.3)
                    container.mainContext.insert(DayRecord(childID: c.id, day: day, exposure: e, signals: nil))
                    container.mainContext.insert(FeedbackRecord(childID: c.id, day: day, source: i % 2 == 0 ? .teacher : .parent, answer: answer))
                }
            }
        }
        #endif
        _weather = State(initialValue: WeatherStore(context: container.mainContext))
        let family = FamilySync(context: container.mainContext)
        FamilySync.shared = family
        _family = State(initialValue: family)
    }

    @ViewBuilder private var root: some View {
        #if DEBUG
        if CommandLine.arguments.contains("-showModel") {
            NavigationStack { ModelView() }
        } else {
            TodayView()
        }
        #else
        TodayView()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            root
                .environment(weather)
                .environment(family)
                .task { await family.start() }
        }
        .modelContainer(container)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await weather.refreshIfStale() }
                Task { await family.syncNow() }
            }
        }
    }
}

/// Routes iCloud share invites (opened from Messages, Mail …) to FamilySync.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        application.registerForRemoteNotifications() // CKSyncEngine uses pushes for changes from the other parent
        return true
    }

    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: nil, sessionRole: session.role)
        config.delegateClass = SceneDelegate.self
        return config
    }
}

final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    /// Cold launch from an invite link.
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        if let metadata = options.cloudKitShareMetadata { FamilySync.shared?.receivedInvite(metadata) }
    }

    /// Invite link opened while running.
    func windowScene(_ windowScene: UIWindowScene, userDidAcceptCloudKitShareWith metadata: CKShare.Metadata) {
        FamilySync.shared?.receivedInvite(metadata)
    }
}
