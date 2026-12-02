import CoreGraphics
import Foundation
import XCTest
@testable import ClickMateCoreBaseline

final class ClickMateCoreBaselineTests: XCTestCase {
    func testKeyboardShortcutValidationAndRoundTrip() throws {
        XCTAssertTrue(KeyboardShortcut.commandX.isValid)
        XCTAssertEqual(KeyboardShortcut.commandX.displayString, "⌘X")
        XCTAssertFalse(KeyboardShortcut(keyCode: 7, modifiers: []).isValid)
        XCTAssertFalse(KeyboardShortcut(keyCode: 7, modifiers: .shift).isValid)
        XCTAssertFalse(KeyboardShortcut(keyCode: 55, modifiers: .command).isValid)
        XCTAssertFalse(KeyboardShortcut(keyCode: 128, modifiers: .command).isValid)
        let shortcut = KeyboardShortcut(keyCode: 8, modifiers: [.command, .control, .shift])
        XCTAssertEqual(
            try JSONDecoder().decode(KeyboardShortcut.self, from: JSONEncoder().encode(shortcut)),
            shortcut
        )
    }

    func testDuplicateShortcutConflictAndNormalization() {
        let duplicate = KeyboardShortcut.commandX
        let settings = [
            QuickFeatureSettings(id: .finderCut, isEnabled: true, shortcut: duplicate),
            QuickFeatureSettings(id: .screenshot, isEnabled: true, shortcut: duplicate)
        ]
        XCTAssertEqual(QuickFeatureSettings.conflictingFeatureIDs(in: settings), Set(QuickFeatureID.allCases))

        var disabled = settings
        disabled[1].isEnabled = false
        XCTAssertTrue(QuickFeatureSettings.conflictingFeatureIDs(in: disabled).isEmpty)

        let customCut = QuickFeatureSettings(id: .finderCut, isEnabled: true)
        let normalized = QuickFeatureSettings.normalized([customCut, QuickFeatureSettings(id: .finderCut)])
        XCTAssertEqual(normalized.map(\.id), QuickFeatureID.allCases)
        XCTAssertEqual(normalized.first, customCut)
    }

    func testUnknownQuickFeatureIsLossyAndKnownValueSurvives() throws {
        let json = """
        [
          {"id":"futureFeature","isEnabled":true,"shortcut":{"keyCode":3,"modifiers":1}},
          {"id":"screenshot","isEnabled":true,"shortcut":{"keyCode":1,"modifiers":1}}
        ]
        """
        let decoded = try JSONDecoder().decode(LossyQuickFeatureSettings.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.values.count, 1)
        XCTAssertEqual(decoded.values.first?.id, .screenshot)
    }

    func testFinderCutSessionAndPasteboardInvalidation() {
        let first = URL(fileURLWithPath: "/tmp/one")
        let second = URL(fileURLWithPath: "/tmp/two")
        var session = FinderCutSession()
        XCTAssertTrue(session.recordCopy(urls: [first], expectedURLs: [first], pasteboardChangeCount: 3))
        XCTAssertTrue(session.canMove(pasteboardChangeCount: 3))
        session.observePasteboard(changeCount: 4)
        XCTAssertFalse(session.canMove(pasteboardChangeCount: 4))
        XCTAssertTrue(session.urls.isEmpty)

        XCTAssertFalse(session.recordCopy(urls: [second], expectedURLs: [first], pasteboardChangeCount: 5))
        XCTAssertFalse(session.canMove(pasteboardChangeCount: 5))
    }

    func testFinderCutBuild17EventMarkerTapAndModifiers() throws {
        XCTAssertEqual(FinderCutKeyEvents.postingTap, .cgSessionEventTap)
        let flags: CGEventFlags = [.maskCommand, .maskAlternate]
        let events = FinderCutKeyEvents.make(keyCode: 8, modifiers: flags)
        XCTAssertEqual(events.map(\.type), [.keyDown, .keyUp])
        for event in events {
            XCTAssertEqual(event.flags, flags)
            XCTAssertTrue(FinderCutKeyEvents.isGenerated(event))
        }
        let source = try XCTUnwrap(CGEventSource(stateID: .privateState))
        let ordinary = try XCTUnwrap(CGEvent(keyboardEventSource: source, virtualKey: 8, keyDown: true))
        XCTAssertFalse(FinderCutKeyEvents.isGenerated(ordinary))
    }

    func testFinderCutWaitsUpTo350MillisecondsWithoutArmingWrongSelection() {
        let first = URL(fileURLWithPath: "/tmp/one")
        let second = URL(fileURLWithPath: "/tmp/two")
        XCTAssertEqual(FinderCutSession.copyTimeout, .milliseconds(350))
        var session = FinderCutSession()
        XCTAssertEqual(
            session.observeCopy(
                urls: [], expectedURLs: [first], initialChangeCount: 4,
                changeCount: 4, elapsed: .milliseconds(120)
            ),
            .waiting
        )
        XCTAssertEqual(
            session.observeCopy(
                urls: [second], expectedURLs: [first], initialChangeCount: 4,
                changeCount: 5, elapsed: .milliseconds(340)
            ),
            .waiting
        )
        XCTAssertEqual(
            session.observeCopy(
                urls: [], expectedURLs: [first], initialChangeCount: 4,
                changeCount: 4, elapsed: .milliseconds(350)
            ),
            .timedOut
        )
        XCTAssertFalse(session.canMove(pasteboardChangeCount: 5))
    }

    func testFinderTokensPathsTemplatesAndTemporaryFileCreation() throws {
        XCTAssertEqual(FinderCommandToken(rawValue: "command:copyPOSIXPath")?.rawValue, "command:copyPOSIXPath")
        XCTAssertEqual(PathFormatter.shellEscaped("/tmp/a b"), "'/tmp/a b'")
        let template = FileTemplate(
            id: "test", displayName: "Test", fileExtension: "txt",
            defaultBasename: "Example", contents: "fixture"
        )
        XCTAssertNil(template.validationError)
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("clickmate-core-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = try FileCreator.createFile(from: template, in: directory)
        let second = try FileCreator.createFile(from: template, in: directory)
        XCTAssertEqual(first.lastPathComponent, "Example.txt")
        XCTAssertEqual(second.lastPathComponent, "Example 2.txt")
        XCTAssertEqual(try String(contentsOf: first, encoding: .utf8), "fixture")
    }
}
