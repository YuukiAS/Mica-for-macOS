import Foundation
import MicaCore

public enum LoginStatus: Sendable, Equatable {
    case unknown, registered, disabled, requiresApproval, unavailable
}

public enum Change: Sendable, Equatable {
    case module(MicaModuleID, Bool)
    case feature(ClickMateFeatureID, Bool)
    case login(Bool)
    case add(String), exclude(String, Bool), remove(String)
    case badges(NoBadgeConfiguration)
    case shortcut(ClickMateFeatureID, ClickMateKeyboardShortcut)
    case output(ClickMateScreenshotSettings)
    case finder(FinderSettings, revision: UInt64)
}

// Describes the same one-step reversal as undoID, without exposing old
// preferences, bookmark data or the names of individual applications.
public struct SettingUndo: Equatable, Sendable {
    public enum Target: Equatable, Sendable {
        case module(MicaModuleID), feature(ClickMateFeatureID), login, autoQuitList
        case managedApps, focus, shortcut(ClickMateFeatureID), output, folders, menu
    }

    public let id = UUID()
    public let target: Target
    public let isRedo: Bool
}

public struct BackendState: Sendable {
    public internal(set) var preferences = MicaPreferences.defaults
    public internal(set) var started = false
    public internal(set) var login = LoginStatus.unknown
    public internal(set) var running: Set<MicaFeatureID> = []
    public internal(set) var missing: [MicaFeatureID: Set<MicaSetupRequirement>] = [:]
    public internal(set) var failures: [MicaFeatureID: BackendError] = [:]
    public internal(set) var capture = CaptureState.idle
    public internal(set) var finderCoverage: FinderCoverage?
    public internal(set) var file: FileUpdate?
    public internal(set) var moves: [PendingMove] = []
    public internal(set) var checked = MicaSetupSnapshot()
    public internal(set) var badgeStatus = BadgeStatus()
    public internal(set) var recoveryPending = false
    public internal(set) var lastError: BackendError?
    public internal(set) var preferenceIssue: BackendError?
    public var canReloadPreferences: Bool {
        if case .progress = file { return false }
        return preferenceIssue != nil && !capture.isInProgress
    }
    public internal(set) var retryID: UUID?
    public internal(set) var settingUndo: SettingUndo?
    public var undoID: UUID? { settingUndo?.id }

    public var selectedFeatures: Set<ClickMateFeatureID> {
        Set(ClickMateFeatureID.allCases.filter { preferences.clickMate.features[$0] })
    }

    public var activeFeatures: Set<ClickMateFeatureID> {
        Set(selectedFeatures.filter { running.contains(.clickMate($0)) })
    }

    public enum Coverage: Sendable { case disabled, empty, blocked, partial, active }
    public var clickMate: Coverage {
        guard preferences.modules.clickMate else { return .disabled }
        guard !selectedFeatures.isEmpty else { return .empty }
        guard !activeFeatures.isEmpty else { return .blocked }
        return activeFeatures == selectedFeatures ? .active : .partial
    }
}

@MainActor
public protocol SystemSetup: AnyObject {
    func status(_ requirement: MicaSetupRequirement, preferences: MicaPreferences) -> MicaSetupStatus
    func guide(_ requirement: MicaSetupRequirement) throws
    var login: LoginStatus { get }
    func registerLogin(_ enabled: Bool) throws
}

public enum ServiceEvent: Sendable {
    case failed(BackendError), notice(BackendError), refresh, recovered
}

@MainActor
public protocol FeatureService: AnyObject {
    func start(_ preferences: MicaPreferences,
               report: @escaping @MainActor @Sendable (ServiceEvent) -> Void) async throws
    func stop() async throws
}

@MainActor
public protocol BadgeService: FeatureService {
    func pending() async throws -> Bool
    func restore() async throws
}

public enum BackendAction: Sendable {
    case start, shutdown, recheck, restoreBadges, reloadPreferences
    case change(Change), guide(MicaSetupRequirement)
    case undo(UUID), retry(UUID)
}

private extension ClickMateKeyboardShortcut {
    var baseline: KeyboardShortcut {
        KeyboardShortcut(keyCode: keyCode, modifiers: .init(rawValue: modifiers.rawValue))
    }
}

@MainActor
public final class MicaBackend {
    public private(set) var state = BackendState()
    private let writer: PreferenceWriter
    let setup: any SystemSetup
    private let badges: any BadgeService
    let services: [MicaFeatureID: any FeatureService]
    private var streams: [UUID: AsyncStream<BackendState>.Continuation] = [:]
    private var generations: [MicaFeatureID: UUID] = [:]
    private var applied: [MicaFeatureID: MicaPreferences] = [:]
    private var undo: MicaPreferences?
    private var retry: BackendAction?
    private var stopVolumes: Cancel?
    private var volumeSession = UUID()
    private var busy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    public init(store: any MicaPreferencesStore, setup: any SystemSetup,
                wheel: any FeatureService, autoQuit: any FeatureService,
                badges: any BadgeService, finder: any FeatureService,
                cut: any FeatureService, screenshots: any FeatureService) {
        writer = PreferenceWriter(store)
        self.setup = setup
        self.badges = badges
        services = [.module(.ctrlWheel): wheel, .module(.autoQuit): autoQuit,
                    .module(.noBadge): badges, .clickMate(.finderTools): finder,
                    .clickMate(.finderCut): cut, .clickMate(.screenshots): screenshots]
    }

    #if MICA_ISOLATION
    public var inspectionCounts: (unfinished: Int, streams: Int) {
        let host = services[.clickMate(.finderTools)] as? FinderHost
        let tasks = (host?.unfinished ?? 0) + waiting.count + (busy ? 1 : 0)
        return (tasks, streams.count)
    }
    #endif

    private func connectOutputs() {
        (services[.clickMate(.finderTools)] as? FinderHost)?.movesChanged = { [weak self] moves in
            self?.state.moves = moves
            self?.publish()
        }
        (services[.clickMate(.finderTools)] as? FinderHost)?.coverageChanged = { [weak self] coverage in
            self?.state.finderCoverage = coverage
            self?.publish()
        }
        (services[.clickMate(.finderTools)] as? FinderHost)?.update = { [weak self] result in
            guard let self, self.state.started, self.applied[.clickMate(.finderTools)] != nil else { return }
            self.state.file = result
            self.publish()
        }
        (services[.clickMate(.screenshots)] as? CaptureService)?.update = { [weak self] result in
            self?.state.capture = result
            self?.publish()
        }
    }

    public func updates() -> AsyncStream<BackendState> {
        let id = UUID()
        return AsyncStream(bufferingPolicy: .bufferingNewest(1)) { stream in
            streams[id] = stream
            stream.yield(state)
            stream.onTermination = { [weak self] _ in
                Task { @MainActor in self?.streams[id] = nil }
            }
        }
    }

    private func publish() {
        for stream in streams.values { stream.yield(state) }
    }

    // MainActor serializes edits, this FIFO also covers suspension in an adapter.
    private func acquire() async {
        if busy { await withCheckedContinuation { waiting.append($0) } }
        else { busy = true }
    }

    private func release() {
        if waiting.isEmpty { busy = false } else { waiting.removeFirst().resume() }
    }

    @discardableResult
    public func send(_ action: BackendAction) async throws -> BackendState {
        await acquire()
        defer { release() }
        try Task.checkCancellation()
        var request = action
        if case let .retry(id) = action {
            guard state.retryID == id, let retry else { throw BackendError.staleOperation }
            request = retry
        }
        // A passive foreground refresh must not consume a pending retry.
        let keepRetry: Bool
        if case .recheck = action { keepRetry = state.retryID != nil } else { keepRetry = false }
        if !keepRetry {
            state.retryID = nil
            retry = nil
            state.lastError = nil
        }
        do {
            try await perform(request)
            publish()
            return state
        } catch {
            let failure = error as? BackendError ?? .unavailable
            if keepRetry { throw failure }
            state.lastError = failure
            if failure != .staleOperation && failure != state.preferenceIssue {
                // A login change can fail after its preference was committed.
                // Reapply that intent, never replay a consumed undo ticket.
                retry = failure == .registration ? .change(.login(state.preferences.launchAtLogin)) : request
                state.retryID = UUID()
            }
            publish()
            throw failure
        }
    }

    private func perform(_ action: BackendAction) async throws {
        switch action {
        case .start:
            if !state.started {
                state.preferences = try writer.read()
                connectOutputs()
                state.started = true
            }
        case .shutdown:
            state.started = false
            state.preferenceIssue = nil
            watchVolumes(false)
            state.settingUndo = nil
            undo = nil
            for key in Array(applied.keys) { await stop(key) }
            await pending()
            return
        default:
            guard state.started else { throw BackendError.notStarted }
        }
        if case .reloadPreferences = action {
            guard state.canReloadPreferences else { throw BackendError.staleOperation }
            // Read again on the user's click. Never commit the rejected edit
            // or register a login item from a preference found on disk.
            do { state.preferences = try writer.read(requireExisting: true) }
            catch let failure as BackendError {
                state.preferenceIssue = failure
                throw failure
            }
            state.preferenceIssue = nil
            state.login = setup.login
            await reconcile()
            return
        }
        let old = state.preferences
        var value = old
        var nextUndo: SettingUndo?
        switch action {
        case .change(let edit):
            guard state.preferenceIssue == nil else { throw BackendError.staleOperation }
            let target = try apply(edit, to: &value)
            nextUndo = SettingUndo(target: target, isRedo: false)
        case .undo(let id):
            guard let current = state.settingUndo, current.id == id, let undo else {
                throw BackendError.staleOperation
            }
            nextUndo = SettingUndo(target: current.target, isRedo: !current.isRedo)
            value = undo
            value.revision = old.revision
        case .guide(let requirement):
            guard state.missing.values.contains(where: { $0.contains(requirement) })
                    || (state.recoveryPending && requirement == .fullDiskAccess)
            else { throw BackendError.staleOperation }
            try setup.guide(requirement)
        case .restoreBadges:
            guard state.recoveryPending else { throw BackendError.staleOperation }
            guard setup.status(.fullDiskAccess, preferences: old) == .satisfied else {
                throw BackendError.setup(.fullDiskAccess)
            }
            try await badges.restore()
        default: break
        }
        if state.capture.isInProgress && value.modules.clickMate && value.clickMate.features.screenshots {
            let click = value.clickMate
            guard click.screenshotSettings == old.clickMate.screenshotSettings,
                  click.screenshotShortcut == old.clickMate.screenshotShortcut,
                  !click.features.finderCut || !click.finderCutShortcut.baseline.conflicts(with: click.screenshotShortcut.baseline)
            else {
                throw BackendError.staleOperation
            }
        }
        if value != old {
            do { state.preferences = try writer.commit(value, replacing: old) }
            catch let failure as BackendError {
                // A failed save can retry the same edit. A changed or
                // unreadable base requires an explicit reload instead.
                if failure != .saveFailed && failure != .saveBusy {
                    state.preferenceIssue = failure
                    state.settingUndo = nil
                    undo = nil
                }
                throw failure
            }
            undo = old
            state.settingUndo = nextUndo
        }
        state.login = setup.login
        let explicitLogin: Bool
        if case .change(.login) = action { explicitLogin = true }
        else { explicitLogin = old.launchAtLogin != value.launchAtLogin }
        if explicitLogin, state.login != (value.launchAtLogin ? .registered : .disabled) {
            do { try setup.registerLogin(value.launchAtLogin) }
            catch {
                state.login = setup.login
                throw BackendError.registration
            }
            state.login = setup.login
        }
        await reconcile()
        if case .recheck = action, state.running.contains(.clickMate(.finderTools)),
           let host = services[.clickMate(.finderTools)] as? FinderHost {
            try host.publish(state.preferences.clickMate)
        }
    }

    private func apply(_ edit: Change, to value: inout MicaPreferences) throws -> SettingUndo.Target {
        switch edit {
        case let .module(id, on):
            value.modules[id] = on
            return .module(id)
        case let .feature(id, on):
            value.clickMate.features[id] = on
            return .feature(id)
        case let .login(on):
            value.launchAtLogin = on
            return .login
        case let .add(id):
            guard !id.isEmpty, id != "org.yuukias.mica.macos" else { throw BackendError.invalidConfiguration }
            value.autoQuit.allowlist.insert(id)
            return .autoQuitList
        case let .exclude(id, off):
            guard value.autoQuit.allowlist.contains(id) else { throw BackendError.staleOperation }
            if off { value.autoQuit.excluded.insert(id) } else { value.autoQuit.excluded.remove(id) }
            return .autoQuitList
        case let .remove(id):
            value.autoQuit.allowlist.remove(id)
            value.autoQuit.excluded.remove(id)
            return .autoQuitList
        case .badges(let config):
            let apps = value.noBadge.managedApplications != config.managedApplications
            let focus = value.noBadge.selectedFocuses != config.selectedFocuses
            value.noBadge = config
            if apps && focus { return .module(.noBadge) }
            return apps ? .managedApps : .focus
        case let .shortcut(feature, shortcut):
            guard shortcut.baseline.isValid, feature != .finderTools else { throw BackendError.invalidConfiguration }
            if feature == .finderCut { value.clickMate.finderCutShortcut = shortcut }
            else { value.clickMate.screenshotShortcut = shortcut }
            return .shortcut(feature)
        case .output(let settings):
            guard settings.copiesToClipboard || settings.savesToDesktop else { throw BackendError.invalidConfiguration }
            value.clickMate.screenshotSettings = settings
            return .output
        case let .finder(settings, revision):
            guard Set(settings.folders.map(\.id)).count == settings.folders.count,
                  Set(settings.templates.map(\.id)).count == settings.templates.count,
                  settings.fileTemplates.allSatisfy({ !$0.id.isEmpty && $0.validationError == nil })
            else { throw BackendError.invalidConfiguration }
            guard revision == value.revision else { throw BackendError.staleOperation }
            let changedFolders = value.clickMate.finder.folders != settings.folders
            value.clickMate.finder = settings
            return changedFolders ? .folders : .menu
        }
    }

    private func stop(_ key: MicaFeatureID) async {
        generations[key] = nil
        state.running.remove(key)
        if key == .clickMate(.finderTools) {
            state.file = nil
            state.finderCoverage = nil
        }
        guard applied.removeValue(forKey: key) != nil else { return }
        do { try await services[key]?.stop() }
        catch { state.failures[key] = error as? BackendError ?? .unavailable }
    }

    private func pending() async {
        if let service = badges as? BadgeCoordinator { state.badgeStatus = service.status }
        do { state.recoveryPending = try await badges.pending() }
        catch {
            state.recoveryPending = true
            state.failures[.module(.noBadge)] = .recoveryPending
        }
    }

    private func changed(_ id: MicaFeatureID, _ p: MicaPreferences) -> Bool {
        guard let previous = applied[id] else { return true }
        let a = previous.clickMate, b = p.clickMate
        switch id {
        case .module(.ctrlWheel): return (services[id] as? MacWheel)?.interrupted == true
        case .module(.autoQuit): return previous.autoQuit != p.autoQuit
        case .module(.noBadge): return previous.noBadge != p.noBadge
        case .clickMate(.finderTools): return a.finder != b.finder || a.features.finderCut != b.features.finderCut
        case .clickMate(.finderCut): return a.finderCutShortcut != b.finderCutShortcut
        case .clickMate(.screenshots):
            return a.screenshotShortcut != b.screenshotShortcut || a.screenshotSettings != b.screenshotSettings
        default: return false
        }
    }

    private func watchVolumes(_ on: Bool) {
        guard on else {
            volumeSession = UUID()
            stopVolumes?()
            stopVolumes = nil
            return
        }
        guard stopVolumes == nil, let observer = setup as? any VolumeEvents else { return }
        let session = volumeSession
        stopVolumes = observer.observeVolumes { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                await self.acquire()
                defer { self.release() }
                guard self.volumeSession == session, self.state.started else { return }
                await self.reconcile()
                if self.state.running.contains(.clickMate(.finderTools)),
                   let host = self.services[.clickMate(.finderTools)] as? FinderHost {
                    do { try host.publish(self.state.preferences.clickMate) }
                    catch { self.state.failures[.clickMate(.finderTools)] = .unavailable }
                }
                self.publish()
            }
        }
    }

    private func reconcile() async {
        let prefs = state.preferences
        let click = prefs.clickMate
        watchVolumes(prefs.modules.clickMate && click.features.finderTools)
        var context = MicaRuntimeContext()
        state.missing = [:]
        state.failures = [:]
        let keys: [MicaFeatureID] = [.module(.ctrlWheel), .module(.autoQuit), .module(.noBadge),
                                     .clickMate(.finderCut), .clickMate(.screenshots), .clickMate(.finderTools)]
        var wanted = Set<MicaFeatureID>()
        var inspected = Set<MicaSetupRequirement>()
        for key in keys {
            switch key {
            case .module(let id): guard prefs.modules[id] else { continue }
            case .clickMate(let id): guard prefs.modules.clickMate && click.features[id] else { continue }
            }
            if key == .clickMate(.finderTools), services[key] is MissingFinderContainer {
                state.failures[key] = .missingContainer
                continue
            }
            if key == .clickMate(.screenshots) || key == .clickMate(.finderCut) {
                let shortcut = key == .clickMate(.screenshots) ? click.screenshotShortcut : click.finderCutShortcut
                guard shortcut.baseline.isValid else { state.failures[key] = .invalidConfiguration; continue }
                if key == .clickMate(.screenshots), click.features.finderCut,
                   click.finderCutShortcut.baseline.conflicts(with: shortcut.baseline) {
                    state.failures[key] = .shortcutConflict
                    continue
                }
            }
            for need in key.requiredSetup where inspected.insert(need).inserted {
                context.setup.setStatus(setup.status(need, preferences: prefs), for: need)
            }
            let missing = context.setup.unsatisfied(in: key.requiredSetup)
            // A failed posting preflight does not imply AX is missing.
            // Keep the failure local to zoom and leave Auto Quit running.
            if key == .module(.ctrlWheel), missing.isEmpty,
               let wheel = services[key] as? MacWheel, !wheel.canPost {
                state.failures[key] = .unavailable
                continue
            }
            if missing.isEmpty { wanted.insert(key) } else { state.missing[key] = missing }
        }
        state.checked = context.setup
        for key in keys where !wanted.contains(key) || changed(key, prefs) {
            if key == .module(.autoQuit), wanted.contains(key), applied[key] != nil,
               let quit = services[key] as? AutoQuitService {
                quit.updateMonitored(prefs.autoQuit.monitored)
                applied[key] = prefs
            } else {
                await stop(key)
            }
        }
        for key in keys where wanted.contains(key) && applied[key] == nil {
            guard let service = services[key] else { state.failures[key] = .unavailable; continue }
            let generation = UUID()
            generations[key] = generation
            applied[key] = prefs
            do {
                try await service.start(prefs) { [weak self] event in
                    Task { @MainActor in await self?.receive(event, for: key, generation: generation) }
                }
                state.running.insert(key)
            } catch {
                state.failures[key] = error as? BackendError ?? .unavailable
                await stop(key)
            }
        }
        await synchronizeFinder()
        await pending()
    }

    private func synchronizeFinder() async {
        let tools = MicaFeatureID.clickMate(.finderTools)
        guard let host = services[tools] as? FinderHost else { return }
        do {
            if state.running.contains(tools) {
                try host.syncCut(state.preferences.clickMate)
            } else {
                try host.publish(nil)
            }
        } catch {
            await stop(tools)
            state.failures[tools] = .unavailable
        }
    }

    private func receive(_ event: ServiceEvent, for key: MicaFeatureID, generation: UUID) async {
        await acquire()
        defer { release() }
        guard generations[key] == generation else { return }
        switch event {
        case let .failed(error):
            await stop(key)
            state.failures[key] = error
            if key == .clickMate(.finderCut), state.running.contains(.clickMate(.finderTools)) {
                await synchronizeFinder()
            }
        case .notice(let error): state.lastError = error
        case .refresh: await reconcile()
        case .recovered:
            state.failures[key] = nil
            if key == .module(.noBadge), state.lastError == .invalidSnapshot {
                state.lastError = nil
            }
        }
        await pending()
        publish()
    }
}
