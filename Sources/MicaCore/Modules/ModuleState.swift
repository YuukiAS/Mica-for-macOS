import Foundation

public enum MicaModuleID: String, Codable, CaseIterable, Hashable, Sendable {
    case ctrlWheel
    case autoQuit
    case noBadge
    case clickMate
}

public enum ClickMateFeatureID: String, Codable, CaseIterable, Hashable, Sendable {
    case finderTools
    case finderCut
    case screenshots
}

public enum MicaFeatureID: Hashable, Sendable {
    case module(MicaModuleID)
    case clickMate(ClickMateFeatureID)

    public var requiredSetup: Set<MicaSetupRequirement> {
        switch self {
        case .module(.ctrlWheel), .module(.autoQuit):
            return [.accessibility]
        case .module(.noBadge):
            return [.fullDiskAccess]
        case .module(.clickMate):
            return []
        case .clickMate(.finderTools):
            return [.finderExtension, .folderAccess]
        case .clickMate(.finderCut):
            return [.accessibility]
        case .clickMate(.screenshots):
            return [.screenRecording]
        }
    }
}

public enum MicaRuntimeIssue: String, Codable, CaseIterable, Hashable, Sendable {
    case adapterUnavailable
    case configurationInvalid
    case runtimeFailure
    case recoveryPending
}

public enum MicaRuntimeState: Equatable, Sendable {
    case disabled
    case active
    case setupRequired(Set<MicaSetupRequirement>)
    case degraded(Set<MicaRuntimeIssue>)
}

public struct MicaRuntimeContext: Equatable, Sendable {
    public var setup: MicaSetupSnapshot
    public var issues: [MicaFeatureID: Set<MicaRuntimeIssue>]

    public init(
        setup: MicaSetupSnapshot = MicaSetupSnapshot(),
        issues: [MicaFeatureID: Set<MicaRuntimeIssue>] = [:]
    ) {
        self.setup = setup
        self.issues = issues
    }
}

public enum MicaStateResolver {
    public static func state(
        for module: MicaModuleID,
        preferences: MicaPreferences,
        context: MicaRuntimeContext
    ) -> MicaRuntimeState {
        guard preferences.modules[module] else { return .disabled }

        var requirements = MicaFeatureID.module(module).requiredSetup
        var issues = context.issues[.module(module)] ?? []
        if module == .clickMate {
            for feature in ClickMateFeatureID.allCases where preferences.clickMate.features[feature] {
                requirements.formUnion(MicaFeatureID.clickMate(feature).requiredSetup)
                issues.formUnion(context.issues[.clickMate(feature)] ?? [])
            }
        }
        return resolve(requirements: requirements, issues: issues, setup: context.setup)
    }

    public static func state(
        for feature: ClickMateFeatureID,
        preferences: MicaPreferences,
        context: MicaRuntimeContext
    ) -> MicaRuntimeState {
        guard preferences.modules.clickMate, preferences.clickMate.features[feature] else {
            return .disabled
        }
        let id = MicaFeatureID.clickMate(feature)
        return resolve(
            requirements: id.requiredSetup,
            issues: context.issues[id] ?? [],
            setup: context.setup
        )
    }

    private static func resolve(
        requirements: Set<MicaSetupRequirement>,
        issues: Set<MicaRuntimeIssue>,
        setup: MicaSetupSnapshot
    ) -> MicaRuntimeState {
        let missing = setup.unsatisfied(in: requirements)
        if !missing.isEmpty { return .setupRequired(missing) }
        if !issues.isEmpty { return .degraded(issues) }
        return .active
    }
}
