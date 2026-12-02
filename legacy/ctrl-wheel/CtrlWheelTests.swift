import Carbon
import CoreGraphics

@main
enum CtrlWheelTests {
    static func main() {
        let acrobat = "com.adobe.Acrobat.Pro"
        func sample(_ t: Double, delta: Double = 3, x: Double = 0, control: Bool = true,
                    bundle: String? = acrobat, precise: Bool = true,
                    momentum: Bool = false, end: Bool = false, pid: pid_t = 10) -> WheelSample {
            WheelSample(bundle: bundle, pid: pid, control: control, vertical: delta, horizontal: x,
                        momentum: momentum, endOfGesture: end, precise: precise, time: t)
        }
        var policy = WheelGesture()
        assert(policy.decide(sample(0, delta: 30, control: false)) == .pass)
        assert(policy.decide(sample(0, delta: 30, bundle: "com.apple.Preview")) == .pass)
        assert(policy.decide(sample(0, delta: 0, x: 30)) == .pass)
        assert(policy.decide(sample(0, delta: 30, x: 1)) == .pass)
        assert(policy.decide(sample(0, delta: 0)) == .pass)
        assert(policy.decide(sample(0, delta: 30, pid: 0)) == .pass)
        assert(policy.decide(sample(0)) == .consume)
        assert(policy.decide(sample(0.01)) == .zoom(.inwards))

        policy = WheelGesture()
        assert(policy.decide(sample(0)) == .consume)
        assert(policy.decide(sample(0.01, delta: 1.5)) == .zoom(.inwards))

        policy = WheelGesture()
        assert(policy.decide(sample(0, delta: 4.0)) == .consume)
        assert(policy.decide(sample(0.01, delta: 0.5)) == .zoom(.inwards))

        policy = WheelGesture()
        assert(policy.decide(sample(0, delta: 100)) == .zoom(.inwards))
        assert(policy.decide(sample(0.089, delta: -100)) == .consume)
        assert(policy.decide(sample(0.09, delta: -100)) == .zoom(.outwards))
        assert(policy.decide(sample(0.179, delta: 100)) == .consume)
        assert(policy.decide(sample(0.181)) == .consume)
        assert(policy.decide(sample(0.19)) == .zoom(.inwards))
        assert(policy.decide(sample(0.36, delta: 100, momentum: true)) == .consume)
        assert(policy.decide(sample(0.37, delta: 100, control: false, momentum: true)) == .pass)
        assert(policy.decide(sample(0.38, delta: 100, end: true)) == .consume)
        assert(policy.decide(sample(0.39, delta: 0, end: true)) == .pass)
        assert(policy.decide(sample(0.40, delta: 4)) == .consume)
        assert(policy.decide(sample(0.41, control: false)) == .pass)
        assert(policy.decide(sample(0.42)) == .consume)
        assert(policy.decide(sample(0.43, delta: -3)) == .consume)
        assert(policy.decide(sample(0.44, delta: -3)) == .zoom(.outwards))

        policy = WheelGesture()
        assert(policy.decide(sample(1, delta: 4)) == .consume)
        assert(policy.decide(sample(1.3)) == .consume)
        assert(policy.decide(sample(1.31, delta: 4, pid: 11)) == .consume)
        assert(policy.decide(sample(1.32, delta: 20, bundle: "com.apple.Preview")) == .pass)
        assert(policy.decide(sample(1.33)) == .consume)
        assert(policy.decide(sample(1.34, delta: 1, precise: false)) == .zoom(.inwards))
        assert(policy.decide(sample(1.50, delta: -.infinity)) == .pass)

        policy = WheelGesture()
        assert(policy.decide(sample(0)) == .consume)
        assert(policy.decide(sample(0.179)) == .zoom(.inwards))
        policy = WheelGesture()
        assert(policy.decide(sample(0)) == .consume)
        assert(policy.decide(sample(0.181)) == .consume)

        let edge = "com.microsoft.edgemac"
        assert(ZoomApplication(rawValue: acrobat) == .acrobat)
        assert(ZoomApplication(rawValue: edge) == .edge)
        assert(ZoomApplication(rawValue: "com.microsoft.edgemac.Beta") == nil)
        let acrobatPolicy = ZoomApplication.acrobat.policy
        assert(acrobatPolicy.preciseThreshold == 4.5 && acrobatPolicy.cooldown == 0.09 &&
               acrobatPolicy.quietInterval == 0.18)
        let edgePolicy = ZoomApplication.edge.policy
        assert(edgePolicy.preciseThreshold == 6 && edgePolicy.cooldown == 0.10 &&
               edgePolicy.quietInterval == 0.18)

        policy = WheelGesture()
        assert(policy.decide(sample(0, delta: 6, bundle: nil)) == .pass)
        assert(policy.decide(sample(0, delta: 6, bundle: edge, pid: 0)) == .pass)
        assert(policy.decide(sample(0, delta: 6, control: false, bundle: edge)) == .pass)
        assert(policy.decide(sample(0, delta: 0, x: 9, bundle: edge)) == .pass)
        assert(policy.decide(sample(0, delta: 6, x: 1, bundle: edge)) == .pass)
        assert(policy.decide(sample(0, delta: 5.5, bundle: edge)) == .consume)
        assert(policy.decide(sample(0.01, delta: 0.5, bundle: edge)) == .zoom(.inwards))

        policy = WheelGesture()
        assert(policy.decide(sample(0, delta: 100, bundle: edge)) == .zoom(.inwards))
        assert(policy.decide(sample(0.05, delta: -100, bundle: edge)) == .consume)
        assert(policy.decide(sample(0.099, delta: -100, bundle: edge)) == .consume)
        assert(policy.decide(sample(0.1, delta: -3, bundle: edge)) == .consume)
        assert(policy.decide(sample(0.11, delta: -3, bundle: edge)) == .zoom(.outwards))
        assert(policy.decide(sample(0.22, delta: 6, bundle: edge, momentum: true)) == .consume)
        assert(policy.decide(sample(0.23, delta: 6, bundle: edge, end: true)) == .consume)
        assert(policy.decide(sample(0.24, delta: 5, bundle: edge)) == .consume)
        assert(policy.decide(sample(0.25, delta: 6, control: false, bundle: edge, momentum: true)) == .pass)
        assert(policy.decide(sample(0.26, delta: 3, bundle: edge)) == .consume)
        assert(policy.decide(sample(0.27, delta: 3, bundle: edge)) == .zoom(.inwards))

        policy = WheelGesture()
        assert(policy.decide(sample(0, bundle: edge)) == .consume)
        assert(policy.decide(sample(0.179, bundle: edge)) == .zoom(.inwards))
        policy = WheelGesture()
        assert(policy.decide(sample(0, bundle: edge)) == .consume)
        assert(policy.decide(sample(0.181, bundle: edge)) == .consume)

        // A switch drops partial wheel packets without sharing cooldowns.
        policy = WheelGesture()
        assert(policy.decide(sample(0, delta: 4, pid: 10)) == .consume)
        assert(policy.decide(sample(0.01, bundle: edge, pid: 11)) == .consume)
        assert(policy.decide(sample(0.02, pid: 10)) == .consume)
        assert(policy.decide(sample(0.03, delta: 1.5, pid: 10)) == .zoom(.inwards))
        assert(policy.decide(sample(0.04, delta: -6, bundle: edge, pid: 11)) == .zoom(.outwards))
        assert(policy.decide(sample(0.05, delta: 6, pid: 10)) == .consume)

        policy = WheelGesture()
        assert(policy.decide(sample(0, delta: 4)) == .consume)
        assert(policy.decide(sample(0.01, delta: 0, bundle: edge, pid: 11)) == .pass)
        assert(policy.decide(sample(0.02, delta: 1)) == .consume)

        assert(physicalVertical(5, inverted: false) == 5)
        assert(physicalVertical(-5, inverted: true) == 5)
        assert(physicalVertical(5, inverted: true) == -5)

        let source = CGEventSource(stateID: .privateState)!
        for (direction, key) in [(Zoom.inwards, kVK_ANSI_Equal), (.outwards, kVK_ANSI_Minus)] {
            let (down, up) = direction.events(source: source)!
            assert(down.type == .keyDown && up.type == .keyUp)
            for event in [down, up] {
                assert(event.flags == .maskCommand)
                assert(event.getIntegerValueField(.keyboardEventKeycode) == Int64(key))
            }
        }
        print("Ctrl Wheel routing, per-app rate, phase, direction, and Command-only output tests passed")
    }
}
