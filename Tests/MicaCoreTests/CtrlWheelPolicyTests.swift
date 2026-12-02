import XCTest
@testable import MicaCore

final class CtrlWheelPolicyTests: XCTestCase {
    private let acrobat = "com.adobe.Acrobat.Pro"
    private let edge = "com.microsoft.edgemac"

    private func sample(
        _ time: Double,
        delta: Double = 3,
        horizontal: Double = 0,
        enabled: Bool = true,
        control: Bool = true,
        bundle: String? = "com.adobe.Acrobat.Pro",
        precise: Bool = true,
        momentum: Bool = false,
        end: Bool = false,
        pid: Int32 = 10
    ) -> CtrlWheelSample {
        CtrlWheelSample(
            moduleEnabled: enabled,
            bundleIdentifier: bundle,
            processIdentifier: pid,
            controlActive: control,
            vertical: delta,
            horizontal: horizontal,
            momentum: momentum,
            endOfGesture: end,
            precise: precise,
            time: time
        )
    }

    private func zoom(
        _ direction: CtrlWheelZoomDirection,
        target: CtrlWheelTarget = .acrobat,
        pid: Int32 = 10
    ) -> CtrlWheelDecision {
        .requestZoom(CtrlWheelOutputRequest(target: target, processIdentifier: pid, direction: direction))
    }

    func testDisabledAndPassThroughCases() {
        var policy = CtrlWheelPolicyEngine()
        XCTAssertEqual(policy.decide(sample(0, delta: 100, enabled: false)), .passThrough)
        XCTAssertEqual(policy.decide(sample(0, delta: 100, control: false)), .passThrough)
        XCTAssertEqual(policy.decide(sample(0, delta: 100, bundle: "com.apple.Preview")), .passThrough)
        XCTAssertEqual(policy.decide(sample(0, delta: 0, horizontal: 30)), .passThrough)
        XCTAssertEqual(policy.decide(sample(0, delta: 30, horizontal: 1)), .passThrough)
        XCTAssertEqual(policy.decide(sample(0, delta: 0)), .passThrough)
        XCTAssertEqual(policy.decide(sample(0, delta: 30, pid: 0)), .passThrough)
    }

    func testAcrobatThresholdCooldownGestureAndInertiaMatchLegacy() {
        var policy = CtrlWheelPolicyEngine()
        XCTAssertEqual(policy.decide(sample(0)), .consume)
        XCTAssertEqual(policy.decide(sample(0.01, delta: 1.5)), zoom(.inwards))

        policy = CtrlWheelPolicyEngine()
        XCTAssertEqual(policy.decide(sample(0, delta: 100)), zoom(.inwards))
        XCTAssertEqual(policy.decide(sample(0.089, delta: -100)), .consume)
        XCTAssertEqual(policy.decide(sample(0.09, delta: -100)), zoom(.outwards))
        XCTAssertEqual(policy.decide(sample(0.179, delta: 100)), .consume)
        XCTAssertEqual(policy.decide(sample(0.181)), .consume)
        XCTAssertEqual(policy.decide(sample(0.19)), zoom(.inwards))
        XCTAssertEqual(policy.decide(sample(0.36, delta: 100, momentum: true)), .consume)
        XCTAssertEqual(policy.decide(sample(0.37, delta: 100, control: false, momentum: true)), .passThrough)
        XCTAssertEqual(policy.decide(sample(0.38, delta: 100, end: true)), .consume)
        XCTAssertEqual(policy.decide(sample(0.39, delta: 0, end: true)), .passThrough)
    }

    func testEdgePolicyAndPerApplicationCooldownMatchLegacy() {
        var policy = CtrlWheelPolicyEngine()
        XCTAssertEqual(policy.decide(sample(0, delta: 5.5, bundle: edge)), .consume)
        XCTAssertEqual(policy.decide(sample(0.01, delta: 0.5, bundle: edge)), zoom(.inwards, target: .edge))

        policy = CtrlWheelPolicyEngine()
        XCTAssertEqual(policy.decide(sample(0, delta: 100, bundle: edge)), zoom(.inwards, target: .edge))
        XCTAssertEqual(policy.decide(sample(0.099, delta: -100, bundle: edge)), .consume)
        XCTAssertEqual(policy.decide(sample(0.1, delta: -3, bundle: edge)), .consume)
        XCTAssertEqual(policy.decide(sample(0.11, delta: -3, bundle: edge)), zoom(.outwards, target: .edge))
        XCTAssertEqual(policy.decide(sample(0.22, delta: 6, bundle: edge, momentum: true)), .consume)

        policy = CtrlWheelPolicyEngine()
        XCTAssertEqual(policy.decide(sample(0, delta: 4)), .consume)
        XCTAssertEqual(policy.decide(sample(0.01, bundle: edge, pid: 11)), .consume)
        XCTAssertEqual(policy.decide(sample(0.02, pid: 10)), .consume)
        XCTAssertEqual(policy.decide(sample(0.03, delta: 1.5, pid: 10)), zoom(.inwards))
        XCTAssertEqual(policy.decide(sample(0.04, delta: -6, bundle: edge, pid: 11)), zoom(.outwards, target: .edge, pid: 11))
        XCTAssertEqual(policy.decide(sample(0.05, delta: 6, pid: 10)), .consume)
    }

    func testQuietIntervalPreciseModePIDAndDirectionResetAccumulation() {
        var policy = CtrlWheelPolicyEngine()
        XCTAssertEqual(policy.decide(sample(1, delta: 4)), .consume)
        XCTAssertEqual(policy.decide(sample(1.3)), .consume)
        XCTAssertEqual(policy.decide(sample(1.31, delta: 4, pid: 11)), .consume)
        XCTAssertEqual(policy.decide(sample(1.32, delta: 20, bundle: "com.apple.Preview")), .passThrough)
        XCTAssertEqual(policy.decide(sample(1.33)), .consume)
        XCTAssertEqual(policy.decide(sample(1.34, delta: 1, precise: false)), zoom(.inwards))
        XCTAssertEqual(policy.decide(sample(1.50, delta: -.infinity)), .passThrough)

        policy = CtrlWheelPolicyEngine()
        XCTAssertEqual(policy.decide(sample(0)), .consume)
        XCTAssertEqual(policy.decide(sample(0.01, delta: -3)), .consume)
        XCTAssertEqual(policy.decide(sample(0.02, delta: -3)), zoom(.outwards))
    }

    func testTargetConstantsPhysicalDirectionAndSecondConfirmationContract() throws {
        XCTAssertEqual(CtrlWheelTarget.acrobat.policy, CtrlWheelTargetPolicy(preciseThreshold: 4.5, cooldown: 0.09, quietInterval: 0.18))
        XCTAssertEqual(CtrlWheelTarget.edge.policy, CtrlWheelTargetPolicy(preciseThreshold: 6, cooldown: 0.10, quietInterval: 0.18))
        XCTAssertNil(CtrlWheelTarget(rawValue: "com.microsoft.edgemac.Beta"))
        XCTAssertEqual(CtrlWheelPolicyEngine.physicalVertical(5, inverted: false), 5)
        XCTAssertEqual(CtrlWheelPolicyEngine.physicalVertical(-5, inverted: true), 5)
        XCTAssertEqual(CtrlWheelPolicyEngine.physicalVertical(5, inverted: true), -5)

        var policy = CtrlWheelPolicyEngine()
        let decision = policy.decide(sample(0, delta: 100))
        guard case let .requestZoom(request) = decision else {
            return XCTFail("Expected zoom request")
        }
        XCTAssertEqual(request.keyIntent, CtrlWheelSyntheticKeyIntent(key: .equal))
        XCTAssertTrue(request.keyIntent.commandModifierOnly)
        XCTAssertTrue(request.isStillValid(controlActive: true, frontmostProcessIdentifier: 10, frontmostBundleIdentifier: acrobat))
        XCTAssertFalse(request.isStillValid(controlActive: false, frontmostProcessIdentifier: 10, frontmostBundleIdentifier: acrobat))
        XCTAssertFalse(request.isStillValid(controlActive: true, frontmostProcessIdentifier: 11, frontmostBundleIdentifier: acrobat))
        XCTAssertFalse(request.isStillValid(controlActive: true, frontmostProcessIdentifier: 10, frontmostBundleIdentifier: edge))
    }
}
