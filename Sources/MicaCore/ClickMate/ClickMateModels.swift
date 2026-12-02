import Foundation

public struct ClickMateShortcutModifiers: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: UInt8

    public static let command = ClickMateShortcutModifiers(rawValue: 1 << 0)
    public static let control = ClickMateShortcutModifiers(rawValue: 1 << 1)
    public static let option = ClickMateShortcutModifiers(rawValue: 1 << 2)
    public static let shift = ClickMateShortcutModifiers(rawValue: 1 << 3)

    public init(rawValue: UInt8) {
        self.rawValue = rawValue
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.init(rawValue: try container.decode(UInt8.self))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

public struct ClickMateKeyboardShortcut: Codable, Equatable, Hashable, Sendable {
    public var keyCode: UInt16
    public var modifiers: ClickMateShortcutModifiers

    public init(keyCode: UInt16, modifiers: ClickMateShortcutModifiers) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    public static let finderCutDefault = ClickMateKeyboardShortcut(keyCode: 7, modifiers: .command)
    public static let screenshotDefault = ClickMateKeyboardShortcut(
        keyCode: 1,
        modifiers: [.command, .control]
    )
}

public struct ClickMateFeatureToggles: Codable, Equatable, Sendable {
    public var finderTools: Bool
    public var finderCut: Bool
    public var screenshots: Bool

    public init(finderTools: Bool = false, finderCut: Bool = false, screenshots: Bool = false) {
        self.finderTools = finderTools
        self.finderCut = finderCut
        self.screenshots = screenshots
    }

    public subscript(feature: ClickMateFeatureID) -> Bool {
        get {
            switch feature {
            case .finderTools: finderTools
            case .finderCut: finderCut
            case .screenshots: screenshots
            }
        }
        set {
            switch feature {
            case .finderTools: finderTools = newValue
            case .finderCut: finderCut = newValue
            case .screenshots: screenshots = newValue
            }
        }
    }

    private enum CodingKeys: String, CodingKey {
        case finderTools, finderCut, screenshots
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        finderTools = try container.decodeIfPresent(Bool.self, forKey: .finderTools) ?? false
        finderCut = try container.decodeIfPresent(Bool.self, forKey: .finderCut) ?? false
        screenshots = try container.decodeIfPresent(Bool.self, forKey: .screenshots) ?? false
    }
}

public struct ClickMateScreenshotSettings: Codable, Equatable, Sendable {
    public var copiesToClipboard: Bool
    public var savesToDesktop: Bool

    public init(copiesToClipboard: Bool = true, savesToDesktop: Bool = false) {
        self.copiesToClipboard = copiesToClipboard
        self.savesToDesktop = savesToDesktop
    }

    private enum CodingKeys: String, CodingKey {
        case copiesToClipboard, savesToDesktop
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        copiesToClipboard = try container.decodeIfPresent(Bool.self, forKey: .copiesToClipboard) ?? true
        savesToDesktop = try container.decodeIfPresent(Bool.self, forKey: .savesToDesktop) ?? false
    }
}

public struct ClickMateMigrationPayload: Codable, Equatable, Sendable {
    public var sourceSchemaVersion: Int?
    public var menuCommandIDs: [String]
    public var selectedFolderReferences: [String]

    public init(
        sourceSchemaVersion: Int? = nil,
        menuCommandIDs: [String] = [],
        selectedFolderReferences: [String] = []
    ) {
        self.sourceSchemaVersion = sourceSchemaVersion
        self.menuCommandIDs = menuCommandIDs
        self.selectedFolderReferences = selectedFolderReferences
    }

    private enum CodingKeys: String, CodingKey {
        case sourceSchemaVersion, menuCommandIDs, selectedFolderReferences
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sourceSchemaVersion = try container.decodeIfPresent(Int.self, forKey: .sourceSchemaVersion)
        menuCommandIDs = try container.decodeIfPresent([String].self, forKey: .menuCommandIDs) ?? []
        selectedFolderReferences = try container.decodeIfPresent(
            [String].self,
            forKey: .selectedFolderReferences
        ) ?? []
    }
}

public struct ClickMateConfiguration: Codable, Equatable, Sendable {
    public var features: ClickMateFeatureToggles
    public var finderCutShortcut: ClickMateKeyboardShortcut
    public var screenshotShortcut: ClickMateKeyboardShortcut
    public var screenshotSettings: ClickMateScreenshotSettings
    public var migration: ClickMateMigrationPayload

    public init(
        features: ClickMateFeatureToggles = ClickMateFeatureToggles(),
        finderCutShortcut: ClickMateKeyboardShortcut = .finderCutDefault,
        screenshotShortcut: ClickMateKeyboardShortcut = .screenshotDefault,
        screenshotSettings: ClickMateScreenshotSettings = ClickMateScreenshotSettings(),
        migration: ClickMateMigrationPayload = ClickMateMigrationPayload()
    ) {
        self.features = features
        self.finderCutShortcut = finderCutShortcut
        self.screenshotShortcut = screenshotShortcut
        self.screenshotSettings = screenshotSettings
        self.migration = migration
    }

    public static let defaults = ClickMateConfiguration()

    private enum CodingKeys: String, CodingKey {
        case features, finderCutShortcut, screenshotShortcut, screenshotSettings, migration
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        features = try container.decodeIfPresent(ClickMateFeatureToggles.self, forKey: .features)
            ?? ClickMateFeatureToggles()
        finderCutShortcut = try container.decodeIfPresent(
            ClickMateKeyboardShortcut.self,
            forKey: .finderCutShortcut
        ) ?? .finderCutDefault
        screenshotShortcut = try container.decodeIfPresent(
            ClickMateKeyboardShortcut.self,
            forKey: .screenshotShortcut
        ) ?? .screenshotDefault
        screenshotSettings = try container.decodeIfPresent(
            ClickMateScreenshotSettings.self,
            forKey: .screenshotSettings
        ) ?? ClickMateScreenshotSettings()
        migration = try container.decodeIfPresent(ClickMateMigrationPayload.self, forKey: .migration)
            ?? ClickMateMigrationPayload()
    }
}

public enum ClickMateBackendAction: Equatable, Sendable {
    case applyConfiguration(ClickMateConfiguration)
    case stop(ClickMateFeatureID)
    case start(ClickMateFeatureID)
}

public protocol ClickMateCoreAdapter {
    func actions(for configuration: ClickMateConfiguration) -> [ClickMateBackendAction]
}
