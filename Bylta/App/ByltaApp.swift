import SwiftUI
import SwiftData
import CloudKit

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
            container.mainContext.insert(ChildRecord(name: "Alva", ageYears: 5, baseOffset: 0.5, sortOrder: 0))
            container.mainContext.insert(ChildRecord(name: "Ville", ageYears: 3, baseOffset: -1, sortOrder: 1))
        }
        #endif
        _weather = State(initialValue: WeatherStore(context: container.mainContext))
        let family = FamilySync(context: container.mainContext)
        FamilySync.shared = family
        _family = State(initialValue: family)
    }

    var body: some Scene {
        WindowGroup {
            TodayView()
                .environment(weather)
                .environment(family)
                .task { await family.start() }
        }
        .modelContainer(container)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await family.syncNow() } }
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
