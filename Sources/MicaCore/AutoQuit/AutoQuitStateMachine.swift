import Foundation

public struct AutoQuitConfiguration: Codable, Equatable, Sendable {
    public var allowlist: Set<String>
    public var excluded: Set<String> = []
    public var monitored: Set<String> { allowlist.subtracting(excluded) }

    public init(allowlist: Set<String> = []) {
        self.allowlist = allowlist
    }

    public static let migrationCandidates: Set<String> = [
        "com.apple.Preview",
        "doc.md-preview",
        "com.colliderli.iina"
    ]

    private enum CodingKeys: String, CodingKey {
        case allowlist, excluded
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        allowlist = try container.decodeIfPresent(Set<String>.self, forKey: .allowlist) ?? []
        excluded = try container.decodeIfPresent(Set<String>.self, forKey: .excluded) ?? []
    }
}

public struct AutoQuitProcessKey: Codable, Equatable, Hashable, Sendable {
    public var bundleIdentifier: String
    public var processIdentifier: Int32

    public init(bundleIdentifier: String, processIdentifier: Int32) {
        self.bundleIdentifier = bundleIdentifier
        self.processIdentifier = processIdentifier
    }
}

public struct AutoQuitWindowSnapshot: Equatable, Sendable {
    public var identifier: String
    public var isRealWindow: Bool
    public var isMinimized: Bool

    public init(identifier: String, isRealWindow: Bool = true, isMinimized: Bool = false) {
        self.identifier = identifier
        self.isRealWindow = isRealWindow
        self.isMinimized = isMinimized
    }
}

public struct AutoQuitProcessSnapshot: Equatable, Sendable {
    public var key: AutoQuitProcessKey
    public var windows: [AutoQuitWindowSnapshot]

    public init(key: AutoQuitProcessKey, windows: [AutoQuitWindowSnapshot]) {
        self.key = key
        self.windows = windows
    }

    public var realWindowCount: Int {
        windows.lazy.filter(\.isRealWindow).count
    }
}

public enum AutoQuitAction: Equatable, Sendable {
    case attach(AutoQuitProcessKey)
    case scheduleRecheck(AutoQuitProcessKey, delayMilliseconds: Int)
    case cancelRecheck(AutoQuitProcessKey)
    case requestTerminate(AutoQuitProcessKey)
    case clear(AutoQuitProcessKey)
}

public struct AutoQuitStateMachine: Sendable {
    private struct Record: Equatable, Sendable {
        var key: AutoQuitProcessKey
        var armed: Bool
        var recheckPending: Bool
        var terminationRequested: Bool
    }

    public static let recheckDelayMilliseconds = 600

    public private(set) var isEnabled: Bool
    public private(set) var allowlist: Set<String>
    private var records: [String: Record]

    public init(isEnabled: Bool = false, allowlist: Set<String> = []) {
        self.isEnabled = isEnabled
        self.allowlist = allowlist
        records = [:]
    }

    public mutating func setEnabled(
        _ enabled: Bool,
        currentProcesses: [AutoQuitProcessSnapshot] = []
    ) -> [AutoQuitAction] {
        guard enabled != isEnabled else { return [] }
        if !enabled {
            let actions = cleanupActions(for: Array(records.values))
            records.removeAll()
            isEnabled = false
            return actions
        }

        records.removeAll()
        isEnabled = true
        return synchronize(currentProcesses)
    }

    public mutating func updateAllowlist(_ newAllowlist: Set<String>) -> [AutoQuitAction] {
        allowlist = newAllowlist
        let removed = records.values.filter { !newAllowlist.contains($0.key.bundleIdentifier) }
        for record in removed {
            records.removeValue(forKey: record.key.bundleIdentifier)
        }
        return cleanupActions(for: removed)
    }

    public mutating func synchronize(_ snapshots: [AutoQuitProcessSnapshot]) -> [AutoQuitAction] {
        guard isEnabled else { return [] }
        var actions: [AutoQuitAction] = []
        for snapshot in snapshots.sorted(by: snapshotOrder) where allowlist.contains(snapshot.key.bundleIdentifier) {
            actions.append(contentsOf: processAppeared(snapshot))
        }
        return actions
    }

    public mutating func processAppeared(_ snapshot: AutoQuitProcessSnapshot) -> [AutoQuitAction] {
        guard isEnabled, allowlist.contains(snapshot.key.bundleIdentifier) else { return [] }
        var actions: [AutoQuitAction] = []
        if let existing = records[snapshot.key.bundleIdentifier] {
            if existing.key == snapshot.key {
                return []
            }
            actions.append(contentsOf: cleanupActions(for: [existing]))
        }
        records[snapshot.key.bundleIdentifier] = Record(
            key: snapshot.key,
            armed: snapshot.realWindowCount > 0,
            recheckPending: false,
            terminationRequested: false
        )
        actions.append(.attach(snapshot.key))
        return actions
    }

    public mutating func windowSnapshotChanged(_ snapshot: AutoQuitProcessSnapshot) -> [AutoQuitAction] {
        guard isEnabled, allowlist.contains(snapshot.key.bundleIdentifier) else { return [] }
        guard var record = records[snapshot.key.bundleIdentifier], record.key == snapshot.key else {
            return processAppeared(snapshot)
        }

        if snapshot.realWindowCount > 0 {
            var actions: [AutoQuitAction] = []
            if record.recheckPending {
                record.recheckPending = false
                actions.append(.cancelRecheck(snapshot.key))
            }
            record.armed = true
            record.terminationRequested = false
            records[snapshot.key.bundleIdentifier] = record
            return actions
        }

        guard record.armed, !record.recheckPending, !record.terminationRequested else { return [] }
        record.recheckPending = true
        records[snapshot.key.bundleIdentifier] = record
        return [.scheduleRecheck(snapshot.key, delayMilliseconds: Self.recheckDelayMilliseconds)]
    }

    public mutating func recheck(_ snapshot: AutoQuitProcessSnapshot) -> [AutoQuitAction] {
        guard isEnabled,
              allowlist.contains(snapshot.key.bundleIdentifier),
              var record = records[snapshot.key.bundleIdentifier],
              record.key == snapshot.key,
              record.recheckPending
        else { return [] }

        record.recheckPending = false
        if snapshot.realWindowCount > 0 {
            record.armed = true
            record.terminationRequested = false
            records[snapshot.key.bundleIdentifier] = record
            return [.cancelRecheck(snapshot.key)]
        }

        record.terminationRequested = true
        records[snapshot.key.bundleIdentifier] = record
        return [.requestTerminate(snapshot.key)]
    }

    public mutating func processExited(_ key: AutoQuitProcessKey) -> [AutoQuitAction] {
        guard let record = records[key.bundleIdentifier], record.key == key else { return [] }
        records.removeValue(forKey: key.bundleIdentifier)
        return cleanupActions(for: [record])
    }

    private func cleanupActions(for records: [Record]) -> [AutoQuitAction] {
        records.sorted(by: recordOrder).flatMap { record in
            var actions: [AutoQuitAction] = []
            if record.recheckPending { actions.append(.cancelRecheck(record.key)) }
            actions.append(.clear(record.key))
            return actions
        }
    }

    private func snapshotOrder(_ lhs: AutoQuitProcessSnapshot, _ rhs: AutoQuitProcessSnapshot) -> Bool {
        if lhs.key.bundleIdentifier != rhs.key.bundleIdentifier {
            return lhs.key.bundleIdentifier < rhs.key.bundleIdentifier
        }
        return lhs.key.processIdentifier < rhs.key.processIdentifier
    }

    private func recordOrder(_ lhs: Record, _ rhs: Record) -> Bool {
        if lhs.key.bundleIdentifier != rhs.key.bundleIdentifier {
            return lhs.key.bundleIdentifier < rhs.key.bundleIdentifier
        }
        return lhs.key.processIdentifier < rhs.key.processIdentifier
    }
}
