import Darwin
import Foundation
import MicaCore
import NoBadgeCore

public struct BadgeStatus: Equatable, Sendable {
    public var active: Set<String>?
    public var modes: [NoBadgeFocusSelection] = []
    public var hidden = 0
    public init() {}
}

struct BadgePlatform: Sendable {
    let version: OperatingSystemVersion
    let build: String
    let architecture: String

    static func current() throws -> Self {
        var size = 0
        guard sysctlbyname("kern.osversion", nil, &size, nil, 0) == 0, size > 1 else { throw BackendError.incompatible }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctlbyname("kern.osversion", &bytes, &size, nil, 0) == 0 else { throw BackendError.incompatible }
        #if arch(arm64)
        let architecture = "arm64"
        #else
        let architecture = "x86_64"
        #endif
        return Self(version: ProcessInfo.processInfo.operatingSystemVersion,
                    build: String(decoding: bytes.dropLast(), as: UTF8.self), architecture: architecture)
    }
}

@MainActor
protocol FocusSource {
    func checkAccess() throws
    func read() throws -> FocusObservation
    func observe(_ callback: @escaping Callback) throws -> Cancel
}

extension FocusSource {
    // A missing Focus snapshot does not revoke access to the notification
    // store. Keep the observer alive, but still require a valid read to act.
    var accessible: Bool {
        do { try checkAccess(); return true }
        catch BackendError.invalidSnapshot { return true }
        catch { return false }
    }
}

struct DiskFocus: FocusSource {
    let directory: URL
    let notificationURL: URL

    init(directory: URL, notificationURL: URL = FileNotificationStore.currentURL) {
        self.directory = directory
        self.notificationURL = notificationURL
    }

    func checkAccess() throws {
        guard access(notificationURL.path, R_OK) == 0 else { throw BackendError.setup(.fullDiskAccess) }
        guard access(directory.appendingPathComponent("Assertions.json").path, R_OK) == 0 else {
            // A replace can briefly leave no assertions file. Access denied
            // still follows the normal permission and recovery path.
            if errno == ENOENT { throw BackendError.invalidSnapshot }
            throw BackendError.setup(.fullDiskAccess)
        }
    }

    func read() throws -> FocusObservation {
        let data = try Data(contentsOf: directory.appendingPathComponent("Assertions.json"))
        let config = directory.appendingPathComponent("ModeConfigurations.json")
        let modes = FileManager.default.fileExists(atPath: config.path) ? try Data(contentsOf: config) : nil
        return FocusDecoder.decode(assertions: data, configurations: modes)
    }

    func observe(_ callback: @escaping Callback) throws -> Cancel {
        try FileChangeWatch.observe(directory, callback)
    }
}

@MainActor
final class BadgeCoordinator: BadgeService {
    private let engine: BadgeEngine
    private let compatible: Bool
    private let focus: any FocusSource
    private var watcher: Cancel?
    private var configuration: NoBadgeConfiguration?
    private var revision = UUID()
    private var change: Task<Void, Never>?
    private var requested = UUID()
    private(set) var status = BadgeStatus()

    init(platform: BadgePlatform, store: any NotificationStore, journal: any JournalPersistence,
         refresher: any DaemonRefreshing, focus: any FocusSource, delay: Duration, interval: TimeInterval) throws {
        guard let resource = Bundle.module.url(forResource: "Compatibility", withExtension: "json")
        else { throw BackendError.incompatible }
        let manifest = try JSONDecoder().decode(CompatibilityManifest.self, from: Data(contentsOf: resource))
        compatible = manifest.profile(for: platform.version, osBuild: platform.build, architecture: platform.architecture) != nil
        self.focus = focus
        engine = BadgeEngine(store: store, journals: journal, refresher: refresher,
                             version: "Mica-1", osBuild: platform.build, verificationDelay: delay,
                             refreshInterval: interval,
                             compatibleRecoveryBuildPrefixes: manifest.recoveryBuildPrefixes(architecture: platform.architecture))
    }

    func pending() async throws -> Bool {
        // A live suppression session has a journal too. It needs recovery only
        // after the owner stops or a transaction fails.
        if configuration != nil { return false }
        return try await engine.pendingRecovery()
    }

    func restore() async throws {
        guard compatible else { throw BackendError.incompatible }
        guard try await engine.pendingRecovery() else { return }
        guard focus.accessible else { throw BackendError.setup(.fullDiskAccess) }
        do {
            _ = try await engine.restore()
            status.hidden = 0
        } catch { throw BackendError.recoveryPending }
    }

    func start(_ preferences: MicaPreferences,
               report: @escaping @MainActor @Sendable (ServiceEvent) -> Void) async throws {
        try await restore()
        let token = revision
        configuration = preferences.noBadge
        watcher = try focus.observe { [weak self] in
            guard let self, self.revision == token else { return }
            self.requested = UUID()
            // Invalidate a pending cooldown, but never cancel a write between
            // the journal and verification. The loop consumes only the latest intent.
            Task { await self.engine.invalidatePendingSuppression() }
            guard self.change == nil else { return }
            self.change = Task {
                defer { self.change = nil }
                while self.revision == token {
                    let request = self.requested
                    do {
                        try await Task.sleep(for: .milliseconds(100))
                        guard self.revision == token else { return }
                        if self.requested != request { continue }
                        try await self.refresh()
                        guard self.revision == token else { return }
                        if self.requested != request { continue }
                        report(.recovered)
                    } catch BackendError.invalidSnapshot {
                        guard self.revision == token else { return }
                        if self.requested != request { continue }
                        // The Focus files can change mid-read. Preserve the last
                        // valid state until another file notification arrives.
                        report(.notice(.invalidSnapshot))
                    } catch {
                        guard self.revision == token else { return }
                        report(.failed(error as? BackendError ?? .recoveryPending))
                    }
                    return
                }
            }
        }
        try await refresh()
    }

    func refresh() async throws {
        guard let config = configuration, compatible else { throw BackendError.incompatible }
        try focus.checkAccess()
        let observation: FocusObservation
        do { observation = try focus.read() }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            throw BackendError.invalidSnapshot
        }
        var settings = UserSettings()
        settings.setupRevision = UserSettings.currentSetupRevision
        settings.onboardingComplete = true
        settings.automationEnabled = true
        settings.selectedFocusIDs = Set(config.selectedFocuses.map(\.identifier))
        if settings.selectedFocusIDs?.contains("doNotDisturb") == true {
            settings.selectedFocusIDs?.insert("com.apple.donotdisturb.mode.default")
        }
        let desired = PolicyReducer.desired(settings: settings, focus: observation, now: .now,
                                             capable: true, recoveryPending: false)
        guard desired != .unknown else { throw BackendError.invalidSnapshot }
        let ids = Set(config.managedApplications.map(\.bundleIdentifier))
        let result = try await engine.reconcile(hidden: desired == .hidden && !ids.isEmpty,
                                                eligibleIDs: ids, qualified: compatible)
        status.active = observation.activeIDs
        status.modes = observation.modes.map { .init(identifier: $0.id, displayName: $0.name) }
        status.hidden = result.hiddenCount
    }

    func stop() async throws {
        revision = UUID()
        watcher?()
        watcher = nil
        configuration = nil
        await engine.invalidatePendingSuppression()
        await change?.value
        change = nil
        // No live Focus observation survives stop, even if checking or
        // restoring the journal fails. The journal owns pending recovery.
        status = BadgeStatus()
        if try await engine.pendingRecovery() { try await restore() }
    }
}
