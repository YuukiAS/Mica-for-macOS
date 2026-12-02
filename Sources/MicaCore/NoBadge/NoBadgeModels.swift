import Foundation

public struct NoBadgeManagedApplication: Codable, Equatable, Hashable, Sendable {
    public var bundleIdentifier: String
    public var displayName: String?

    public init(bundleIdentifier: String, displayName: String? = nil) {
        self.bundleIdentifier = bundleIdentifier
        self.displayName = displayName
    }
}

public struct NoBadgeFocusSelection: Codable, Equatable, Hashable, Sendable {
    public var identifier: String
    public var displayName: String?

    public init(identifier: String, displayName: String? = nil) {
        self.identifier = identifier
        self.displayName = displayName
    }
}

public struct NoBadgeConfiguration: Codable, Equatable, Sendable {
    public var managedApplications: [NoBadgeManagedApplication]
    public var selectedFocuses: [NoBadgeFocusSelection]

    public init(
        managedApplications: [NoBadgeManagedApplication] = [],
        selectedFocuses: [NoBadgeFocusSelection] = []
    ) {
        self.managedApplications = managedApplications
        self.selectedFocuses = selectedFocuses
    }

    public static let defaults = NoBadgeConfiguration()

    public static let macMiniMigrationPreset = NoBadgeConfiguration(
        managedApplications: [
            NoBadgeManagedApplication(bundleIdentifier: "com.tencent.xinWeChat", displayName: "WeChat")
        ],
        selectedFocuses: [
            NoBadgeFocusSelection(identifier: "doNotDisturb", displayName: "Do Not Disturb")
        ]
    )

    private enum CodingKeys: String, CodingKey {
        case managedApplications, selectedFocuses
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        managedApplications = try container.decodeIfPresent(
            [NoBadgeManagedApplication].self,
            forKey: .managedApplications
        ) ?? []
        selectedFocuses = try container.decodeIfPresent(
            [NoBadgeFocusSelection].self,
            forKey: .selectedFocuses
        ) ?? []
    }
}

public struct NoBadgeFocusSnapshot: Equatable, Sendable {
    public var activeFocusIdentifiers: Set<String>

    public init(activeFocusIdentifiers: Set<String> = []) {
        self.activeFocusIdentifiers = activeFocusIdentifiers
    }
}

public enum NoBadgeAdapterAction: Equatable, Sendable {
    case reconcile(NoBadgeConfiguration, NoBadgeFocusSnapshot)
    case restoreManagedApplications
    case recoverPendingRestoration
}

public protocol NoBadgeCoreAdapter {
    func actions(
        for configuration: NoBadgeConfiguration,
        focus: NoBadgeFocusSnapshot
    ) -> [NoBadgeAdapterAction]
}
