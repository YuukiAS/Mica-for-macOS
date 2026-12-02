import Foundation

public struct MicaCore: Sendable {
    public private(set) var preferences: MicaPreferences
    public var runtimeContext: MicaRuntimeContext

    public init(
        preferences: MicaPreferences = .defaults,
        runtimeContext: MicaRuntimeContext = MicaRuntimeContext()
    ) {
        self.preferences = preferences
        self.runtimeContext = runtimeContext
    }

    @discardableResult
    public mutating func setModuleEnabled(_ module: MicaModuleID, _ enabled: Bool) -> MicaRuntimeState {
        preferences.modules[module] = enabled
        return state(for: module)
    }

    @discardableResult
    public mutating func setClickMateFeatureEnabled(
        _ feature: ClickMateFeatureID,
        _ enabled: Bool
    ) -> MicaRuntimeState {
        preferences.clickMate.features[feature] = enabled
        return state(for: feature)
    }

    public mutating func replacePreferences(_ preferences: MicaPreferences) {
        self.preferences = preferences
    }

    public mutating func updateSetupStatus(
        _ status: MicaSetupStatus,
        for requirement: MicaSetupRequirement
    ) {
        runtimeContext.setup.setStatus(status, for: requirement)
    }

    public func state(for module: MicaModuleID) -> MicaRuntimeState {
        MicaStateResolver.state(for: module, preferences: preferences, context: runtimeContext)
    }

    public func state(for feature: ClickMateFeatureID) -> MicaRuntimeState {
        MicaStateResolver.state(for: feature, preferences: preferences, context: runtimeContext)
    }
}
