import Foundation
import CloudKit
import SwiftData
import Observation
import UIKit

/// Shares one family (kids, feedback, day snapshots, settings) between parents through iCloud.
///
/// * Everything lives in a custom zone, "Family", in the owner's private database.
/// * The owner shares the whole zone with a zone-wide `CKShare`. The other parent accepts the
///   invite link and then reads and writes the same zone through their shared database.
/// * `CKSyncEngine` (iOS 17) handles change tokens, batching, retries and push.
/// * SwiftData stays the local store. Records are mapped by hand below, and remote changes
///   show up in the UI through `@Query`.
/// * Conflicts: last writer wins per record. Feedback reports are immutable, so the learning log
///   never conflicts. It's simply the union of both parents' reports.
@MainActor @Observable
final class FamilySync {
    enum Role: String { case solo, owner, participant }

    static var shared: FamilySync?

    private(set) var role: Role { didSet { defaults.set(role.rawValue, forKey: Keys.role) } }
    private(set) var iCloudAvailable = false
    private(set) var participants: [String] = []
    private(set) var ownerName: String?
    private(set) var lastSync: Date?
    private(set) var lastError: String?
    private(set) var isWorking = false
    /// An invite waiting for the user to confirm, since joining replaces this phone's kids.
    var pendingInvite: CKShare.Metadata?

    @ObservationIgnored private let context: ModelContext
    @ObservationIgnored private lazy var container = CKContainer.default()
    @ObservationIgnored private var privateEngine: CKSyncEngine?
    @ObservationIgnored private var sharedEngine: CKSyncEngine?
    @ObservationIgnored private var applyingRemote = false
    @ObservationIgnored private var systemFields: [String: Data]
    @ObservationIgnored private var sharingDelegate: SharingDelegate?
    @ObservationIgnored private let defaults = UserDefaults.standard

    private enum Keys {
        static let role = "family.role"
        static let sharedOwner = "family.sharedOwner"
        static let sharedZone = "family.sharedZone"
        static let privateState = "family.state.private"
        static let sharedState = "family.state.shared"
        static let systemFields = "family.systemFields"
    }

    static let zoneName = "Family"

    init(context: ModelContext) {
        self.context = context
        role = UserDefaults.standard.string(forKey: Keys.role).flatMap(Role.init) ?? .solo
        systemFields = (UserDefaults.standard.dictionary(forKey: Keys.systemFields) as? [String: Data]) ?? [:]
    }

    // MARK: Zones

    private var ownZoneID: CKRecordZone.ID { CKRecordZone.ID(zoneName: Self.zoneName, ownerName: CKCurrentUserDefaultName) }

    private var sharedZoneID: CKRecordZone.ID? {
        guard let owner = defaults.string(forKey: Keys.sharedOwner) else { return nil }
        return CKRecordZone.ID(zoneName: defaults.string(forKey: Keys.sharedZone) ?? Self.zoneName, ownerName: owner)
    }

    private var activeZoneID: CKRecordZone.ID { role == .participant ? (sharedZoneID ?? ownZoneID) : ownZoneID }
    private var activeEngine: CKSyncEngine? { role == .participant ? sharedEngine : privateEngine }

    // MARK: Lifecycle

    @ObservationIgnored private var startTask: Task<Void, Never>?

    /// Idempotent: concurrent callers (cold launch from an invite) share one start.
    func start() async {
        if let startTask { return await startTask.value }
        let task = Task { await self.doStart() }
        startTask = task
        await task.value
        if privateEngine == nil { startTask = nil } // e.g. no iCloud yet: allow a later retry
    }

    private func doStart() async {
        guard privateEngine == nil else { return }
        do { iCloudAvailable = try await container.accountStatus() == .available } catch { iCloudAvailable = false }
        guard iCloudAvailable else { return }

        let firstRun = defaults.data(forKey: Keys.privateState) == nil
        privateEngine = CKSyncEngine(CKSyncEngine.Configuration(
            database: container.privateCloudDatabase, stateSerialization: loadState(Keys.privateState), delegate: self))
        sharedEngine = CKSyncEngine(CKSyncEngine.Configuration(
            database: container.sharedCloudDatabase, stateSerialization: loadState(Keys.sharedState), delegate: self))
        if firstRun && role != .participant {
            privateEngine?.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: ownZoneID))])
            enqueueAll()
        }
        await refreshShareInfo()
    }

    func syncNow() async {
        guard let engine = activeEngine else { return }
        do {
            try await engine.fetchChanges()
            try await engine.sendChanges()
            lastSync = .now
            lastError = nil
        } catch {
            lastError = Self.describe(error)
        }
    }

    // MARK: Local changes → CloudKit

    func childChanged(_ id: UUID) { enqueueSave("child.\(id.uuidString)") }
    func childDeleted(_ id: UUID) { enqueueDelete("child.\(id.uuidString)") }
    func feedbackAdded(_ id: UUID) { enqueueSave("feedback.\(id.uuidString)") }
    func feedbackDeleted(_ id: UUID) { enqueueDelete("feedback.\(id.uuidString)") }
    func dayRecorded(child: UUID, day: Date) { enqueueSave("day.\(child.uuidString).\(Self.dayKey(day))") }
    func settingsChanged() { enqueueSave("settings") }

    private func enqueueSave(_ name: String) {
        guard !applyingRemote, let engine = activeEngine else { return }
        engine.state.add(pendingRecordZoneChanges: [.saveRecord(CKRecord.ID(recordName: name, zoneID: activeZoneID))])
    }

    private func enqueueDelete(_ name: String) {
        guard !applyingRemote, let engine = activeEngine else { return }
        engine.state.add(pendingRecordZoneChanges: [.deleteRecord(CKRecord.ID(recordName: name, zoneID: activeZoneID))])
    }

    private func enqueueAll() {
        let children = (try? context.fetch(FetchDescriptor<ChildRecord>())) ?? []
        let feedback = (try? context.fetch(FetchDescriptor<FeedbackRecord>())) ?? []
        let days = (try? context.fetch(FetchDescriptor<DayRecord>())) ?? []
        children.forEach { childChanged($0.id) }
        feedback.forEach { feedbackAdded($0.id) }
        days.forEach { dayRecorded(child: $0.childID, day: $0.day) }
        settingsChanged()
    }

    // MARK: Sharing

    /// Owner: creates (or reuses) the zone-wide share and shows Apple's sharing sheet.
    func startSharing() async {
        guard role != .participant else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            let db = container.privateCloudDatabase
            _ = try await db.modifyRecordZones(saving: [CKRecordZone(zoneID: ownZoneID)], deleting: [])
            enqueueAll()
            try? await privateEngine?.sendChanges()
            let shareID = CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: ownZoneID)
            let share: CKShare
            if let existing = try? await db.record(for: shareID) as? CKShare {
                share = existing
            } else {
                let new = CKShare(recordZoneID: ownZoneID)
                new[CKShare.SystemFieldKey.title] = String(localized: "Bylta: vår familj")
                new.publicPermission = .none
                let (saved, _) = try await db.modifyRecords(saving: [new], deleting: [])
                share = (try saved[new.recordID]?.get() as? CKShare) ?? new
            }
            role = .owner
            presentSharingController(share)
        } catch {
            lastError = Self.describe(error)
        }
    }

    /// Called by the scene delegate when an invite link is opened.
    func receivedInvite(_ metadata: CKShare.Metadata) {
        guard metadata.participantRole != .owner else { return }
        pendingInvite = metadata
    }

    /// Participant: joins the family. This phone's own kids are replaced by the family's.
    func acceptInvite() async {
        guard let metadata = pendingInvite else { return }
        pendingInvite = nil
        isWorking = true
        defer { isWorking = false }
        do {
            _ = try await container.accept(metadata)
            let zone = metadata.share.recordID.zoneID
            defaults.set(zone.ownerName, forKey: Keys.sharedOwner)
            defaults.set(zone.zoneName, forKey: Keys.sharedZone)
            wipeLocal()
            systemFields = [:]
            saveSystemFields()
            role = .participant
            if sharedEngine == nil { await start() }
            try await sharedEngine?.fetchChanges()
            lastSync = .now
            await refreshShareInfo()
        } catch {
            lastError = Self.describe(error)
        }
    }

    /// Participant: leaves the family but keeps a local copy, which becomes this phone's own data.
    func leaveFamily() async {
        guard role == .participant, let zone = sharedZoneID else { return }
        isWorking = true
        defer { isWorking = false }
        _ = try? await container.sharedCloudDatabase.modifyRecordZones(saving: [], deleting: [zone])
        becomeSolo()
    }

    private func becomeSolo() {
        // Drop anything still queued for the family's zone; it no longer exists for us.
        if let shared = sharedEngine {
            shared.state.remove(pendingRecordZoneChanges: shared.state.pendingRecordZoneChanges)
        }
        role = .solo
        defaults.removeObject(forKey: Keys.sharedOwner)
        defaults.removeObject(forKey: Keys.sharedZone)
        participants = []
        ownerName = nil
        systemFields = [:]
        saveSystemFields()
        privateEngine?.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: ownZoneID))])
        enqueueAll()
    }

    func refreshShareInfo() async {
        guard iCloudAvailable else { return }
        let formatter = PersonNameComponentsFormatter()
        func name(_ p: CKShare.Participant) -> String {
            p.userIdentity.nameComponents.map { formatter.string(from: $0) } ?? p.userIdentity.lookupInfo?.emailAddress ?? "?"
        }
        switch role {
        case .participant:
            guard let zone = sharedZoneID,
                  let share = try? await container.sharedCloudDatabase.record(
                    for: CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: zone)) as? CKShare else { return }
            ownerName = name(share.owner)
        case .owner, .solo:
            if let share = try? await container.privateCloudDatabase.record(
                for: CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: ownZoneID)) as? CKShare {
                participants = share.participants.filter { $0.role != .owner && $0.acceptanceStatus == .accepted }.map(name)
                role = .owner
            } else if role == .owner {
                role = .solo
                participants = []
            }
        }
    }

    private func presentSharingController(_ share: CKShare) {
        let controller = UICloudSharingController(share: share, container: container)
        controller.availablePermissions = [.allowReadWrite, .allowPrivate]
        let delegate = SharingDelegate { [weak self] in
            Task { await self?.refreshShareInfo() }
        }
        sharingDelegate = delegate
        controller.delegate = delegate
        guard let root = UIApplication.shared.connectedScenes
            .compactMap({ ($0 as? UIWindowScene)?.keyWindow?.rootViewController }).first else { return }
        var top = root
        while let presented = top.presentedViewController { top = presented }
        top.present(controller, animated: true)
    }

    // MARK: Mapping SwiftData ⇄ CKRecord

    private static func dayKey(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    private static func date(fromKey k: String) -> Date? {
        let p = k.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: p[0], month: p[1], day: p[2]))
    }

    private func baseRecord(type: String, id: CKRecord.ID) -> CKRecord {
        if let data = systemFields[id.recordName],
           let coder = try? NSKeyedUnarchiver(forReadingFrom: data) {
            coder.requiresSecureCoding = true
            if let r = CKRecord(coder: coder), r.recordID.zoneID == id.zoneID { return r }
        }
        return CKRecord(recordType: type, recordID: id)
    }

    private func remember(_ r: CKRecord) {
        let coder = NSKeyedArchiver(requiringSecureCoding: true)
        r.encodeSystemFields(with: coder)
        systemFields[r.recordID.recordName] = coder.encodedData
        saveSystemFields()
    }

    private func saveSystemFields() { defaults.set(systemFields, forKey: Keys.systemFields) }

    /// Builds the outgoing record for a pending save, or nil if the local object is gone.
    private func record(for id: CKRecord.ID) -> CKRecord? {
        let parts = id.recordName.split(separator: ".", maxSplits: 2).map(String.init)
        switch parts.first {
        case "child":
            guard parts.count == 2, let uuid = UUID(uuidString: parts[1]), let c = fetchChild(uuid) else { return nil }
            let r = baseRecord(type: "Child", id: id)
            r["name"] = c.name
            r["ageYears"] = c.ageYears
            r["baseOffset"] = c.baseOffset
            r["sortOrder"] = c.sortOrder
            r["ownedItems"] = c.ownedItemsData
            r["overallWaterColumn"] = c.overallWaterColumn
            return r
        case "feedback":
            guard parts.count == 2, let uuid = UUID(uuidString: parts[1]), let f = fetchFeedback(uuid) else { return nil }
            let r = baseRecord(type: "Feedback", id: id)
            r["childID"] = f.childID.uuidString
            r["day"] = f.day
            r["createdAt"] = f.createdAt
            r["source"] = f.sourceRaw
            r["answer"] = f.answerRaw
            r["note"] = f.note
            return r
        case "day":
            guard parts.count == 3, let child = UUID(uuidString: parts[1]), let day = Self.date(fromKey: parts[2]),
                  let d = fetchDay(child: child, day: day) else { return nil }
            let r = baseRecord(type: "Day", id: id)
            r["childID"] = child.uuidString
            r["day"] = d.day
            r["exposure"] = d.exposureData
            r["signals"] = d.signalsData
            return r
        case "settings":
            let r = baseRecord(type: "Settings", id: id)
            for k in [SettingsKey.morningStart, SettingsKey.morningEnd, SettingsKey.afternoonStart, SettingsKey.afternoonEnd, SettingsKey.snowOnGround] {
                r[k] = defaults.object(forKey: k) as? Int
            }
            r[SettingsKey.preschoolLinedFrom] = defaults.object(forKey: SettingsKey.preschoolLinedFrom) as? Double
            r[SettingsKey.preschoolLat] = defaults.object(forKey: SettingsKey.preschoolLat) as? Double
            r[SettingsKey.preschoolLon] = defaults.object(forKey: SettingsKey.preschoolLon) as? Double
            return r
        default:
            return nil
        }
    }

    private func apply(_ r: CKRecord) {
        remember(r)
        let parts = r.recordID.recordName.split(separator: ".", maxSplits: 2).map(String.init)
        switch r.recordType {
        case "Child":
            guard parts.count == 2, let uuid = UUID(uuidString: parts[1]) else { return }
            let c = fetchChild(uuid) ?? {
                let n = ChildRecord(name: "", ageYears: 4)
                n.id = uuid
                context.insert(n)
                return n
            }()
            c.name = r["name"] as? String ?? c.name
            c.ageYears = r["ageYears"] as? Int ?? c.ageYears
            c.baseOffset = r["baseOffset"] as? Double ?? c.baseOffset
            c.sortOrder = r["sortOrder"] as? Int ?? c.sortOrder
            c.ownedItemsData = r["ownedItems"] as? Data
            c.overallWaterColumn = r["overallWaterColumn"] as? Double
        case "Feedback":
            guard parts.count == 2, let uuid = UUID(uuidString: parts[1]), fetchFeedback(uuid) == nil,
                  let child = (r["childID"] as? String).flatMap(UUID.init(uuidString:)),
                  let day = r["day"] as? Date, let source = r["source"] as? String, let answer = r["answer"] as? String
            else { return }
            let f = FeedbackRecord(childID: child, day: day, source: .init(rawValue: source) ?? .parent,
                                   answer: .init(rawValue: answer) ?? .justRight, note: r["note"] as? String)
            f.id = uuid
            f.createdAt = r["createdAt"] as? Date ?? f.createdAt
            // Keep the raw values, so "what the other kids wore" (source "peers") survives the round trip.
            f.sourceRaw = source
            f.answerRaw = answer
            context.insert(f)
        case "Day":
            guard let child = (r["childID"] as? String).flatMap(UUID.init(uuidString:)), let day = r["day"] as? Date,
                  let exposure = r["exposure"] as? Data, let signals = r["signals"] as? Data else { return }
            if let d = fetchDay(child: child, day: day) {
                d.exposureData = exposure
                d.signalsData = signals
            } else {
                let d = DayRecord(childID: child, day: day, exposure: nil, signals: nil)
                d.exposureData = exposure
                d.signalsData = signals
                context.insert(d)
            }
        case "Settings":
            for k in [SettingsKey.morningStart, SettingsKey.morningEnd, SettingsKey.afternoonStart, SettingsKey.afternoonEnd, SettingsKey.snowOnGround] {
                if let v = r[k] as? Int { defaults.set(v, forKey: k) }
            }
            if let rule = r[SettingsKey.preschoolLinedFrom] as? Double {
                defaults.set(rule, forKey: SettingsKey.preschoolLinedFrom)
            } else {
                defaults.removeObject(forKey: SettingsKey.preschoolLinedFrom)
            }
            if let lat = r[SettingsKey.preschoolLat] as? Double, let lon = r[SettingsKey.preschoolLon] as? Double {
                defaults.set(lat, forKey: SettingsKey.preschoolLat)
                defaults.set(lon, forKey: SettingsKey.preschoolLon)
            }
        default:
            break // e.g. the cloudkit.share record
        }
    }

    private func applyDeletion(_ id: CKRecord.ID) {
        systemFields.removeValue(forKey: id.recordName)
        let parts = id.recordName.split(separator: ".", maxSplits: 2).map(String.init)
        switch parts.first {
        case "child": if parts.count == 2, let u = UUID(uuidString: parts[1]), let c = fetchChild(u) { context.delete(c) }
        case "feedback": if parts.count == 2, let u = UUID(uuidString: parts[1]), let f = fetchFeedback(u) { context.delete(f) }
        case "day":
            if parts.count == 3, let u = UUID(uuidString: parts[1]), let day = Self.date(fromKey: parts[2]),
               let d = fetchDay(child: u, day: day) { context.delete(d) }
        default: break
        }
    }

    private func fetchChild(_ id: UUID) -> ChildRecord? {
        try? context.fetch(FetchDescriptor<ChildRecord>(predicate: #Predicate { $0.id == id })).first
    }
    private func fetchFeedback(_ id: UUID) -> FeedbackRecord? {
        try? context.fetch(FetchDescriptor<FeedbackRecord>(predicate: #Predicate { $0.id == id })).first
    }
    private func fetchDay(child: UUID, day: Date) -> DayRecord? {
        let start = Calendar.current.startOfDay(for: day)
        return try? context.fetch(FetchDescriptor<DayRecord>(predicate: #Predicate { $0.childID == child && $0.day == start })).first
    }

    private func wipeLocal() {
        applyingRemote = true
        defer { applyingRemote = false }
        try? context.delete(model: ChildRecord.self)
        try? context.delete(model: FeedbackRecord.self)
        try? context.delete(model: DayRecord.self)
        try? context.save()
    }

    // MARK: Errors

    /// Turns CloudKit errors into something a parent can act on.
    static func describe(_ error: Error) -> String {
        guard let ck = error as? CKError else { return error.localizedDescription }
        switch ck.code {
        case .requestRateLimited, .serviceUnavailable, .zoneBusy:
            let minutes = max(1, Int(((ck.retryAfterSeconds ?? 60) / 60).rounded(.up)))
            return String(localized: "iCloud är upptaget just nu. Bylta försöker igen automatiskt om ungefär \(minutes) min.")
        case .networkUnavailable, .networkFailure:
            return String(localized: "Ingen anslutning till iCloud. Synkar när du är online igen.")
        case .notAuthenticated:
            return String(localized: "Logga in på iCloud i Inställningar för att synka.")
        case .quotaExceeded:
            return String(localized: "Din iCloud-lagring är full.")
        default:
            return ck.localizedDescription
        }
    }

    // MARK: State persistence

    private func loadState(_ key: String) -> CKSyncEngine.State.Serialization? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(CKSyncEngine.State.Serialization.self, from: $0) }
    }

    // MARK: Engine events

    fileprivate func handle(_ event: CKSyncEngine.Event, engine: CKSyncEngine) {
        let isPrivate = engine === privateEngine
        // Only the active database feeds the local store.
        let isActive = (role == .participant) != isPrivate

        switch event {
        case .stateUpdate(let e):
            if let data = try? JSONEncoder().encode(e.stateSerialization) {
                defaults.set(data, forKey: isPrivate ? Keys.privateState : Keys.sharedState)
            }

        case .accountChange(let e):
            switch e.changeType {
            case .signIn: if isPrivate { enqueueAll() }
            case .signOut, .switchAccounts:
                defaults.removeObject(forKey: isPrivate ? Keys.privateState : Keys.sharedState)
                systemFields = [:]
                saveSystemFields()
            @unknown default: break
            }

        case .fetchedDatabaseChanges(let e):
            for d in e.deletions {
                if !isPrivate, role == .participant, d.zoneID == sharedZoneID {
                    becomeSolo() // the owner stopped sharing; keep the local copy
                } else if isPrivate, d.zoneID == ownZoneID, role != .participant {
                    systemFields = [:]
                    saveSystemFields()
                    privateEngine?.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: ownZoneID))])
                    enqueueAll()
                }
            }

        case .fetchedRecordZoneChanges(let e):
            guard isActive else { return }
            applyingRemote = true
            for m in e.modifications { apply(m.record) }
            for d in e.deletions { applyDeletion(d.recordID) }
            applyingRemote = false
            try? context.save()
            LearningService.invalidate()
            lastSync = .now
            lastError = nil

        case .sentRecordZoneChanges(let e):
            e.savedRecords.forEach(remember)
            var resend: [CKRecord.ID] = []
            for failure in e.failedRecordSaves {
                let id = failure.record.recordID
                switch failure.error.code {
                case .serverRecordChanged:
                    // Last writer wins: adopt the server's change tag, then send our values again.
                    if let server = failure.error.serverRecord { remember(server) }
                    resend.append(id)
                case .zoneNotFound:
                    // Only our own zone can be recreated; a missing shared zone means we've been removed.
                    if isPrivate {
                        engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: id.zoneID))])
                        systemFields.removeValue(forKey: id.recordName)
                        resend.append(id)
                    } else {
                        engine.state.remove(pendingRecordZoneChanges: [.saveRecord(id)])
                    }
                case .unknownItem:
                    systemFields.removeValue(forKey: id.recordName)
                    resend.append(id)
                case .networkFailure, .networkUnavailable, .serviceUnavailable, .requestRateLimited,
                     .zoneBusy, .notAuthenticated, .operationCancelled:
                    break // CKSyncEngine retries these
                default:
                    lastError = Self.describe(failure.error)
                }
            }
            if !resend.isEmpty { engine.state.add(pendingRecordZoneChanges: resend.map { .saveRecord($0) }) }
            lastSync = .now

        default:
            break
        }
    }

    fileprivate func outgoing(_ id: CKRecord.ID) -> CKRecord? { record(for: id) }
}

extension FamilySync: CKSyncEngineDelegate {
    nonisolated func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        await handle(event, engine: syncEngine)
    }

    nonisolated func nextRecordZoneChangeBatch(_ context: CKSyncEngine.SendChangesContext,
                                               syncEngine: CKSyncEngine) async -> CKSyncEngine.RecordZoneChangeBatch? {
        let pending = syncEngine.state.pendingRecordZoneChanges.filter { context.options.scope.contains($0) }
        guard !pending.isEmpty else { return nil }
        return await CKSyncEngine.RecordZoneChangeBatch(pendingChanges: pending) { id in
            await self.outgoing(id)
        }
    }
}

/// Keeps the share info fresh after the owner adds people or stops sharing.
private final class SharingDelegate: NSObject, UICloudSharingControllerDelegate {
    let onChange: () -> Void
    init(onChange: @escaping () -> Void) { self.onChange = onChange }

    func cloudSharingController(_ c: UICloudSharingController, failedToSaveShareWithError error: Error) { onChange() }
    func itemTitle(for c: UICloudSharingController) -> String? { String(localized: "Bylta: vår familj") }
    func cloudSharingControllerDidSaveShare(_ c: UICloudSharingController) { onChange() }
    func cloudSharingControllerDidStopSharing(_ c: UICloudSharingController) { onChange() }
}
