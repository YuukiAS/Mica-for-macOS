import Foundation

public struct MicaModuleToggles: Codable, Equatable, Sendable {
    public var ctrlWheel: Bool
    public var autoQuit: Bool
    public var noBadge: Bool
    public var clickMate: Bool

    public init(
        ctrlWheel: Bool = false,
        autoQuit: Bool = false,
        noBadge: Bool = false,
        clickMate: Bool = false
    ) {
        self.ctrlWheel = ctrlWheel
        self.autoQuit = autoQuit
        self.noBadge = noBadge
        self.clickMate = clickMate
    }

    public subscript(module: MicaModuleID) -> Bool {
        get {
            switch module {
            case .ctrlWheel: ctrlWheel
            case .autoQuit: autoQuit
            case .noBadge: noBadge
            case .clickMate: clickMate
            }
        }
        set {
            switch module {
            case .ctrlWheel: ctrlWheel = newValue
            case .autoQuit: autoQuit = newValue
            case .noBadge: noBadge = newValue
            case .clickMate: clickMate = newValue
            }
        }
    }

    private enum CodingKeys: String, CodingKey {
        case ctrlWheel, autoQuit, noBadge, clickMate
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        ctrlWheel = try container.decodeIfPresent(Bool.self, forKey: .ctrlWheel) ?? false
        autoQuit = try container.decodeIfPresent(Bool.self, forKey: .autoQuit) ?? false
        noBadge = try container.decodeIfPresent(Bool.self, forKey: .noBadge) ?? false
        clickMate = try container.decodeIfPresent(Bool.self, forKey: .clickMate) ?? false
    }
}

public struct MicaPreferences: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var modules: MicaModuleToggles
    public var autoQuit: AutoQuitConfiguration
    public var noBadge: NoBadgeConfiguration
    public var clickMate: ClickMateConfiguration

    public init(
        schemaVersion: Int = MicaPreferences.currentSchemaVersion,
        modules: MicaModuleToggles = MicaModuleToggles(),
        autoQuit: AutoQuitConfiguration = AutoQuitConfiguration(),
        noBadge: NoBadgeConfiguration = .defaults,
        clickMate: ClickMateConfiguration = .defaults
    ) {
        self.schemaVersion = max(1, schemaVersion)
        self.modules = modules
        self.autoQuit = autoQuit
        self.noBadge = noBadge
        self.clickMate = clickMate
    }

    public static let defaults = MicaPreferences()

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, modules, autoQuit, noBadge, clickMate
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = max(
            1,
            try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
        )
        modules = try container.decodeIfPresent(MicaModuleToggles.self, forKey: .modules) ?? MicaModuleToggles()
        autoQuit = try container.decodeIfPresent(AutoQuitConfiguration.self, forKey: .autoQuit) ?? AutoQuitConfiguration()
        noBadge = try container.decodeIfPresent(NoBadgeConfiguration.self, forKey: .noBadge) ?? .defaults
        clickMate = try container.decodeIfPresent(ClickMateConfiguration.self, forKey: .clickMate) ?? .defaults
    }
}
