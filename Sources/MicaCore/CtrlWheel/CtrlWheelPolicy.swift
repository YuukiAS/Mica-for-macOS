import Foundation

public enum CtrlWheelTarget: String, Codable, CaseIterable, Hashable, Sendable {
    case acrobat = "com.adobe.Acrobat.Pro"
    case edge = "com.microsoft.edgemac"

    public var policy: CtrlWheelTargetPolicy {
        switch self {
        case .acrobat:
            return CtrlWheelTargetPolicy(preciseThreshold: 4.5, cooldown: 0.09, quietInterval: 0.18)
        case .edge:
            return CtrlWheelTargetPolicy(preciseThreshold: 6, cooldown: 0.10, quietInterval: 0.18)
        }
    }
}

public struct CtrlWheelTargetPolicy: Equatable, Sendable {
    public let preciseThreshold: Double
    public let cooldown: Double
    public let quietInterval: Double

    public init(preciseThreshold: Double, cooldown: Double, quietInterval: Double) {
        self.preciseThreshold = preciseThreshold
        self.cooldown = cooldown
        self.quietInterval = quietInterval
    }
}

public enum CtrlWheelZoomDirection: String, Codable, Equatable, Sendable {
    case inwards
    case outwards
}

public enum CtrlWheelCommandKey: String, Codable, Equatable, Sendable {
    case equal
    case minus
}

public struct CtrlWheelSyntheticKeyIntent: Equatable, Sendable {
    public let key: CtrlWheelCommandKey
    public let commandModifierOnly: Bool

    public init(key: CtrlWheelCommandKey, commandModifierOnly: Bool = true) {
        self.key = key
        self.commandModifierOnly = commandModifierOnly
    }
}

public struct CtrlWheelOutputRequest: Equatable, Sendable {
    public let target: CtrlWheelTarget
    public let processIdentifier: Int32
    public let direction: CtrlWheelZoomDirection
    public let keyIntent: CtrlWheelSyntheticKeyIntent

    public init(target: CtrlWheelTarget, processIdentifier: Int32, direction: CtrlWheelZoomDirection) {
        self.target = target
        self.processIdentifier = processIdentifier
        self.direction = direction
        keyIntent = CtrlWheelSyntheticKeyIntent(key: direction == .inwards ? .equal : .minus)
    }

    public func isStillValid(
        controlActive: Bool,
        frontmostProcessIdentifier: Int32,
        frontmostBundleIdentifier: String?
    ) -> Bool {
        controlActive
            && frontmostProcessIdentifier == processIdentifier
            && frontmostBundleIdentifier == target.rawValue
    }
}

public enum CtrlWheelDecision: Equatable, Sendable {
    case passThrough
    case consume
    case requestZoom(CtrlWheelOutputRequest)
}

public struct CtrlWheelSample: Equatable, Sendable {
    public var moduleEnabled: Bool
    public var bundleIdentifier: String?
    public var processIdentifier: Int32
    public var controlActive: Bool
    public var vertical: Double
    public var horizontal: Double
    public var momentum: Bool
    public var endOfGesture: Bool
    public var precise: Bool
    public var time: Double

    public init(
        moduleEnabled: Bool = true,
        bundleIdentifier: String?,
        processIdentifier: Int32,
        controlActive: Bool,
        vertical: Double,
        horizontal: Double,
        momentum: Bool,
        endOfGesture: Bool,
        precise: Bool,
        time: Double
    ) {
        self.moduleEnabled = moduleEnabled
        self.bundleIdentifier = bundleIdentifier
        self.processIdentifier = processIdentifier
        self.controlActive = controlActive
        self.vertical = vertical
        self.horizontal = horizontal
        self.momentum = momentum
        self.endOfGesture = endOfGesture
        self.precise = precise
        self.time = time
    }
}

public struct CtrlWheelPolicyEngine: Sendable {
    private var application: CtrlWheelTarget?
    private var processIdentifier: Int32?
    private var lastPacket: Double?
    private var lastZoom: [CtrlWheelTarget: Double] = [:]
    private var accumulated = 0.0
    private var previousPrecise: Bool?

    public init() {}

    public mutating func resetGesture() {
        application = nil
        processIdentifier = nil
        accumulated = 0
        lastPacket = nil
        previousPrecise = nil
    }

    public mutating func decide(_ sample: CtrlWheelSample) -> CtrlWheelDecision {
        guard sample.moduleEnabled else {
            resetGesture()
            return .passThrough
        }
        guard let bundleIdentifier = sample.bundleIdentifier,
              let target = CtrlWheelTarget(rawValue: bundleIdentifier),
              sample.processIdentifier > 0,
              sample.controlActive
        else {
            resetGesture()
            return .passThrough
        }
        if application != target { resetGesture() }
        guard sample.horizontal == 0, sample.vertical.isFinite else {
            resetGesture()
            return .passThrough
        }
        if sample.momentum || sample.endOfGesture {
            resetGesture()
            return sample.vertical == 0 ? .passThrough : .consume
        }
        guard sample.vertical != 0 else { return .passThrough }

        let policy = target.policy
        if processIdentifier != sample.processIdentifier
            || previousPrecise != sample.precise
            || sample.time - (lastPacket ?? -.infinity) > policy.quietInterval
            || (accumulated != 0 && accumulated.sign != sample.vertical.sign)
        {
            accumulated = 0
        }
        application = target
        processIdentifier = sample.processIdentifier
        previousPrecise = sample.precise
        lastPacket = sample.time

        guard sample.time - (lastZoom[target] ?? -.infinity) >= policy.cooldown else {
            accumulated = 0
            return .consume
        }
        accumulated += sample.vertical
        let threshold = sample.precise ? policy.preciseThreshold : 1
        guard abs(accumulated) >= threshold else { return .consume }
        let direction: CtrlWheelZoomDirection = accumulated > 0 ? .inwards : .outwards
        accumulated = 0
        lastZoom[target] = sample.time
        return .requestZoom(
            CtrlWheelOutputRequest(
                target: target,
                processIdentifier: sample.processIdentifier,
                direction: direction
            )
        )
    }

    public static func physicalVertical(_ scrollDelta: Double, inverted: Bool) -> Double {
        inverted ? -scrollDelta : scrollDelta
    }
}
