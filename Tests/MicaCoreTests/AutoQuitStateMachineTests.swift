import XCTest
@testable import MicaCore

final class AutoQuitStateMachineTests: XCTestCase {
    private let preview = AutoQuitProcessKey(bundleIdentifier: "com.apple.Preview", processIdentifier: 10)

    private func snapshot(
        _ key: AutoQuitProcessKey,
        windows: Int,
        minimized: Bool = false
    ) -> AutoQuitProcessSnapshot {
        AutoQuitProcessSnapshot(
            key: key,
            windows: (0..<windows).map {
                AutoQuitWindowSnapshot(identifier: "window-\($0)", isMinimized: minimized)
            }
        )
    }

    private func enabledMachine() -> AutoQuitStateMachine {
        AutoQuitStateMachine(isEnabled: true, allowlist: [preview.bundleIdentifier])
    }

    func testUnlistedProcessIsIgnored() {
        var machine = enabledMachine()
        let other = AutoQuitProcessKey(bundleIdentifier: "com.example.Other", processIdentifier: 20)
        XCTAssertTrue(machine.processAppeared(snapshot(other, windows: 1)).isEmpty)
        XCTAssertTrue(machine.windowSnapshotChanged(snapshot(other, windows: 0)).isEmpty)
    }

    func testInitialZeroWindowAttachesButNeverQuits() {
        var machine = enabledMachine()
        XCTAssertEqual(machine.processAppeared(snapshot(preview, windows: 0)), [.attach(preview)])
        XCTAssertTrue(machine.windowSnapshotChanged(snapshot(preview, windows: 0)).isEmpty)
        XCTAssertTrue(machine.recheck(snapshot(preview, windows: 0)).isEmpty)
    }

    func testArmingAndMultipleWindowsDoNotQuit() {
        var machine = enabledMachine()
        XCTAssertEqual(machine.processAppeared(snapshot(preview, windows: 2)), [.attach(preview)])
        XCTAssertTrue(machine.windowSnapshotChanged(snapshot(preview, windows: 1)).isEmpty)
    }

    func testMinimizedRealWindowStillCountsAsPresent() {
        var machine = enabledMachine()
        _ = machine.processAppeared(snapshot(preview, windows: 1))
        XCTAssertTrue(machine.windowSnapshotChanged(snapshot(preview, windows: 1, minimized: true)).isEmpty)
    }

    func testLastWindowSchedules600MillisecondRecheck() {
        var machine = enabledMachine()
        _ = machine.processAppeared(snapshot(preview, windows: 1))
        XCTAssertEqual(
            machine.windowSnapshotChanged(snapshot(preview, windows: 0)),
            [.scheduleRecheck(preview, delayMilliseconds: 600)]
        )
        XCTAssertTrue(machine.windowSnapshotChanged(snapshot(preview, windows: 0)).isEmpty)
    }

    func testWindowReturnCancelsDelayedQuit() {
        var machine = enabledMachine()
        _ = machine.processAppeared(snapshot(preview, windows: 1))
        _ = machine.windowSnapshotChanged(snapshot(preview, windows: 0))
        XCTAssertEqual(
            machine.windowSnapshotChanged(snapshot(preview, windows: 1)),
            [.cancelRecheck(preview)]
        )
        XCTAssertTrue(machine.recheck(snapshot(preview, windows: 1)).isEmpty)
    }

    func testRecheckAtZeroRequestsNormalTerminationOnlyOnce() {
        var machine = enabledMachine()
        _ = machine.processAppeared(snapshot(preview, windows: 1))
        _ = machine.windowSnapshotChanged(snapshot(preview, windows: 0))
        XCTAssertEqual(machine.recheck(snapshot(preview, windows: 0)), [.requestTerminate(preview)])
        XCTAssertTrue(machine.recheck(snapshot(preview, windows: 0)).isEmpty)
        XCTAssertTrue(machine.windowSnapshotChanged(snapshot(preview, windows: 0)).isEmpty)
    }

    func testProcessExitClearsPendingState() {
        var machine = enabledMachine()
        _ = machine.processAppeared(snapshot(preview, windows: 1))
        _ = machine.windowSnapshotChanged(snapshot(preview, windows: 0))
        XCTAssertEqual(
            machine.processExited(preview),
            [.cancelRecheck(preview), .clear(preview)]
        )
        XCTAssertTrue(machine.recheck(snapshot(preview, windows: 0)).isEmpty)
    }

    func testNewPIDClearsOldStateAndStartsUnarmed() {
        var machine = enabledMachine()
        _ = machine.processAppeared(snapshot(preview, windows: 1))
        _ = machine.windowSnapshotChanged(snapshot(preview, windows: 0))
        let replacement = AutoQuitProcessKey(bundleIdentifier: preview.bundleIdentifier, processIdentifier: 11)
        XCTAssertEqual(
            machine.processAppeared(snapshot(replacement, windows: 0)),
            [.cancelRecheck(preview), .clear(preview), .attach(replacement)]
        )
        XCTAssertTrue(machine.windowSnapshotChanged(snapshot(replacement, windows: 0)).isEmpty)
    }

    func testAllowlistRemovalStopsFutureHandlingImmediately() {
        var machine = enabledMachine()
        _ = machine.processAppeared(snapshot(preview, windows: 1))
        _ = machine.windowSnapshotChanged(snapshot(preview, windows: 0))
        XCTAssertEqual(
            machine.updateAllowlist([]),
            [.cancelRecheck(preview), .clear(preview)]
        )
        XCTAssertTrue(machine.windowSnapshotChanged(snapshot(preview, windows: 0)).isEmpty)
    }

    func testToggleOffStopsHandlingButKeepsConfiguration() {
        var machine = enabledMachine()
        _ = machine.processAppeared(snapshot(preview, windows: 1))
        _ = machine.windowSnapshotChanged(snapshot(preview, windows: 0))
        XCTAssertEqual(
            machine.setEnabled(false),
            [.cancelRecheck(preview), .clear(preview)]
        )
        XCTAssertEqual(machine.allowlist, [preview.bundleIdentifier])
        XCTAssertTrue(machine.windowSnapshotChanged(snapshot(preview, windows: 0)).isEmpty)
    }

    func testToggleBackOnSafelyAttachesCurrentPIDWithoutStaleArming() {
        var machine = enabledMachine()
        _ = machine.processAppeared(snapshot(preview, windows: 1))
        _ = machine.windowSnapshotChanged(snapshot(preview, windows: 0))
        _ = machine.setEnabled(false)
        XCTAssertEqual(
            machine.setEnabled(true, currentProcesses: [snapshot(preview, windows: 0)]),
            [.attach(preview)]
        )
        XCTAssertTrue(machine.windowSnapshotChanged(snapshot(preview, windows: 0)).isEmpty)
        XCTAssertTrue(machine.recheck(snapshot(preview, windows: 0)).isEmpty)
    }
}
