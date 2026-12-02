import Foundation
import XCTest
@testable import MicaCore

final class NoBadgeClickMateTests: XCTestCase {
    func testNoBadgeModelsRemainPlatformIndependent() {
        let preset = NoBadgeConfiguration.macMiniMigrationPreset
        let snapshot = NoBadgeFocusSnapshot(activeFocusIdentifiers: ["doNotDisturb"])
        XCTAssertEqual(preset.managedApplications.map(\.bundleIdentifier), ["com.tencent.xinWeChat"])
        XCTAssertEqual(snapshot.activeFocusIdentifiers, ["doNotDisturb"])
        XCTAssertEqual(NoBadgeAdapterAction.reconcile(preset, snapshot), .reconcile(preset, snapshot))
    }

    func testClickMateBackendPreferencesRoundTrip() throws {
        var configuration = ClickMateConfiguration.defaults
        configuration.features.finderCut = true
        configuration.finderCutShortcut = .finderCutDefault
        configuration.migration = ClickMateMigrationPayload(
            sourceSchemaVersion: 17,
            menuCommandIDs: ["copyPOSIXPath"],
            selectedFolderReferences: ["opaque-folder-reference"]
        )
        let decoded = try JSONDecoder().decode(
            ClickMateConfiguration.self,
            from: JSONEncoder().encode(configuration)
        )
        XCTAssertEqual(decoded, configuration)
        XCTAssertFalse(decoded.features.finderTools)
        XCTAssertFalse(decoded.features.screenshots)
    }
}
