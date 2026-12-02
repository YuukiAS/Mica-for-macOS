import Foundation
import XCTest
@testable import MicaCore

final class PreferencesTests: XCTestCase {
    func testPreferencesRoundTrip() throws {
        var preferences = MicaPreferences.defaults
        preferences.modules.autoQuit = true
        preferences.autoQuit.allowlist = ["com.apple.Preview"]
        preferences.noBadge = .macMiniMigrationPreset
        preferences.clickMate.features.finderCut = true
        preferences.clickMate.migration.menuCommandIDs = ["copyPOSIXPath"]
        let decoded = try MicaPreferencesCodec.decode(MicaPreferencesCodec.encode(preferences))
        XCTAssertEqual(decoded, preferences)
    }

    func testMissingFieldsUseSafeDefaults() throws {
        let preferences = try MicaPreferencesCodec.decode(Data("{}".utf8))
        XCTAssertEqual(preferences, .defaults)
        XCTAssertTrue(MicaModuleID.allCases.allSatisfy { !preferences.modules[$0] })
    }

    func testUnknownFutureFieldsAreIgnoredWhileKnownFieldsSurvive() throws {
        let json = """
        {
          "schemaVersion": 99,
          "futureRoot": {"enabled": true},
          "modules": {"ctrlWheel": true, "futureModule": true},
          "autoQuit": {"allowlist": ["com.apple.Preview"], "futurePolicy": "safe"},
          "clickMate": {"features": {"finderCut": true, "futureFeature": true}}
        }
        """
        let preferences = try MicaPreferencesCodec.decode(Data(json.utf8))
        XCTAssertEqual(preferences.schemaVersion, 99)
        XCTAssertTrue(preferences.modules.ctrlWheel)
        XCTAssertFalse(preferences.modules.autoQuit)
        XCTAssertEqual(preferences.autoQuit.allowlist, ["com.apple.Preview"])
        XCTAssertTrue(preferences.clickMate.features.finderCut)
        XCTAssertFalse(preferences.clickMate.features.finderTools)
    }

    func testMemoryAndFileStores() throws {
        var preferences = MicaPreferences.defaults
        preferences.modules.clickMate = true
        let memory = MemoryMicaPreferencesStore()
        XCTAssertEqual(try memory.load(), .defaults)
        try memory.save(preferences)
        XCTAssertEqual(try memory.load(), preferences)

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("mica-preferences-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FileMicaPreferencesStore(fileURL: directory.appendingPathComponent("preferences.json"))
        XCTAssertEqual(try store.load(), .defaults)
        try store.save(preferences)
        XCTAssertEqual(try store.load(), preferences)
    }

    func testMigrationPresetsAreNotFreshInstallDefaults() {
        XCTAssertTrue(MicaPreferences.defaults.noBadge.managedApplications.isEmpty)
        XCTAssertTrue(MicaPreferences.defaults.noBadge.selectedFocuses.isEmpty)
        XCTAssertEqual(
            NoBadgeConfiguration.macMiniMigrationPreset.managedApplications.first?.bundleIdentifier,
            "com.tencent.xinWeChat"
        )
        XCTAssertEqual(AutoQuitConfiguration.migrationCandidates.count, 3)
        XCTAssertTrue(MicaPreferences.defaults.autoQuit.allowlist.isEmpty)
    }
}
