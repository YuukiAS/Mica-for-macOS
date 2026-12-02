import XCTest
@testable import MicaCore

final class ModuleStateTests: XCTestCase {
    func testFreshInstallDisablesAllModulesAndClickMateFeatures() {
        let preferences = MicaPreferences.defaults
        XCTAssertTrue(MicaModuleID.allCases.allSatisfy { !preferences.modules[$0] })
        XCTAssertTrue(ClickMateFeatureID.allCases.allSatisfy { !preferences.clickMate.features[$0] })
    }

    func testDisabledModuleDoesNotRequirePermission() {
        let core = MicaCore()
        XCTAssertEqual(core.state(for: .ctrlWheel), .disabled)
        XCTAssertEqual(core.state(for: .noBadge), .disabled)
    }

    func testEnablingModuleChecksOnlyItsOwnRequirement() {
        var core = MicaCore()
        XCTAssertEqual(
            core.setModuleEnabled(.ctrlWheel, true),
            .setupRequired([.accessibility])
        )
        XCTAssertEqual(core.state(for: .autoQuit), .disabled)
        XCTAssertEqual(core.state(for: .noBadge), .disabled)
        core.updateSetupStatus(.satisfied, for: .accessibility)
        XCTAssertEqual(core.state(for: .ctrlWheel), .active)
    }

    func testSetupRequiredInOneModuleDoesNotAffectAnother() {
        var setup = MicaSetupSnapshot()
        setup.setStatus(.satisfied, for: .accessibility)
        var core = MicaCore(runtimeContext: MicaRuntimeContext(setup: setup))
        XCTAssertEqual(core.setModuleEnabled(.ctrlWheel, true), .active)
        XCTAssertEqual(core.setModuleEnabled(.noBadge, true), .setupRequired([.fullDiskAccess]))
        XCTAssertEqual(core.state(for: .ctrlWheel), .active)
    }

    func testClickMateFeaturesRemainIndependent() {
        var core = MicaCore()
        XCTAssertEqual(core.setModuleEnabled(.clickMate, true), .active)
        XCTAssertEqual(
            core.setClickMateFeatureEnabled(.finderTools, true),
            .setupRequired([.finderExtension, .folderAccess])
        )
        XCTAssertEqual(core.state(for: .finderCut), .disabled)
        XCTAssertEqual(core.state(for: .screenshots), .disabled)
        core.updateSetupStatus(.satisfied, for: .finderExtension)
        core.updateSetupStatus(.satisfied, for: .folderAccess)
        XCTAssertEqual(core.state(for: .finderTools), .active)
    }

    func testDegradedStateCarriesStructuredReasons() {
        var preferences = MicaPreferences.defaults
        preferences.modules.ctrlWheel = true
        let context = MicaRuntimeContext(
            setup: MicaSetupSnapshot(statuses: [.accessibility: .satisfied]),
            issues: [.module(.ctrlWheel): [.runtimeFailure, .adapterUnavailable]]
        )
        XCTAssertEqual(
            MicaStateResolver.state(for: .ctrlWheel, preferences: preferences, context: context),
            .degraded([.runtimeFailure, .adapterUnavailable])
        )
    }
}
