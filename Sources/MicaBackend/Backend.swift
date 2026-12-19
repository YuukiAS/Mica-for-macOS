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

public struct BackendState: Sendable {
    public internal(set) var preferences = MicaPreferences.defaults
    public internal(set) var started = false
    public internal(set) var login = LoginStatus.unknown
    public internal(set) var running: Set<MicaFeatureID> = []
    public internal(set) var missing: [MicaFeatureID: Set<MicaSetupRequirement>] = [:]
    public internal(set) var failures: [MicaFeatureID: BackendError] = [:]
    public internal(set) var badgeStatus = BadgeStatus()
    public internal(set) var recoveryPending = false
    public internal(set) var lastError: BackendError?
    public internal(set) var retryID: UUID?
    public internal(set) var undoID: UUID?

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
    case failed(BackendError), refresh, recovered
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
    case start, shutdown, recheck, restoreBadges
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
    private let services: [MicaFeatureID: any FeatureService]
    private var streams: [UUID: AsyncStream<BackendState>.Continuation] = [:]
    private var generations: [MicaFeatureID: UUID] = [:]
    private var applied: [MicaFeatureID: MicaPreferences] = [:]
    private var undo: MicaPreferences?
    private var retry: BackendAction?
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
        state.retryID = nil
        retry = nil
        state.lastError = nil
        do {
            try await perform(request)
            publish()
            return state
        } catch {
            let failure = error as? BackendError ?? .unavailable
            state.lastError = failure
            if failure != .staleOperation {
                retry = request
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
                state.started = true
            }
        case .shutdown:
            state.started = false
            for key in Array(applied.keys) { await stop(key) }
            await pending()
            return
        default:
            guard state.started else { throw BackendError.notStarted }
        }
        let old = state.preferences
        var value = old
        switch action {
        case .change(let edit): try apply(edit, to: &value)
        case .undo(let id):
            guard state.undoID == id, let undo else { throw BackendError.staleOperation }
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
        if value != old {
            state.preferences = try writer.commit(value, replacing: old)
            undo = old
            state.undoID = UUID()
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
    }

    private func apply(_ edit: Change, to value: inout MicaPreferences) throws {
        switch edit {
        case let .module(id, on): value.modules[id] = on
        case let .feature(id, on): value.clickMate.features[id] = on
        case let .login(on): value.launchAtLogin = on
        case let .add(id):
            guard !id.isEmpty, id != "org.yuukias.mica.macos" else { throw BackendError.invalidConfiguration }
            value.autoQuit.allowlist.insert(id)
        case let .exclude(id, off):
            guard value.autoQuit.allowlist.contains(id) else { throw BackendError.staleOperation }
            if off { value.autoQuit.excluded.insert(id) } else { value.autoQuit.excluded.remove(id) }
        case let .remove(id):
            value.autoQuit.allowlist.remove(id)
            value.autoQuit.excluded.remove(id)
        case .badges(let config): value.noBadge = config
        case let .shortcut(feature, shortcut):
            guard shortcut.baseline.isValid, feature != .finderTools else { throw BackendError.invalidConfiguration }
            if feature == .finderCut { value.clickMate.finderCutShortcut = shortcut }
            else { value.clickMate.screenshotShortcut = shortcut }
        case .output(let settings):
            guard settings.copiesToClipboard || settings.savesToDesktop else { throw BackendError.invalidConfiguration }
            value.clickMate.screenshotSettings = settings
        case let .finder(settings, revision):
            guard revision == value.revision else { throw BackendError.staleOperation }
            value.clickMate.finder = settings
        }
    }

    private func stop(_ key: MicaFeatureID) async {
        generations[key] = nil
        state.running.remove(key)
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
        case .module(.autoQuit): return previous.autoQuit != p.autoQuit
        case .module(.noBadge): return previous.noBadge != p.noBadge
        case .clickMate(.finderTools): return a.finder != b.finder || a.features.finderCut != b.features.finderCut
        case .clickMate(.finderCut): return a.finderCutShortcut != b.finderCutShortcut
        case .clickMate(.screenshots):
            return a.screenshotShortcut != b.screenshotShortcut || a.screenshotSettings != b.screenshotSettings
        default: return false
        }
    }

    private func reconcile() async {
        let prefs = state.preferences
        let click = prefs.clickMate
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
            if missing.isEmpty { wanted.insert(key) } else { state.missing[key] = missing }
        }
        for key in keys where !wanted.contains(key) || changed(key, prefs) { await stop(key) }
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
        await pending()
    }

    private func receive(_ event: ServiceEvent, for key: MicaFeatureID, generation: UUID) async {
        await acquire()
        defer { release() }
        guard generations[key] == generation else { return }
        switch event {
        case let .failed(error):
            await stop(key)
            state.failures[key] = error
        case .refresh: await reconcile()
        case .recovered: state.failures[key] = nil
        }
        await pending()
        publish()
    }
}
