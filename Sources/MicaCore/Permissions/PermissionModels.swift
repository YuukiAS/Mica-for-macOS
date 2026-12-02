import Foundation

public enum MicaSetupRequirement: String, Codable, CaseIterable, Hashable, Sendable {
    case accessibility
    case fullDiskAccess
    case screenRecording
    case finderExtension
    case folderAccess
}

public enum MicaSetupStatus: String, Codable, Equatable, Sendable {
    case satisfied
    case missing
    case unknown
}

public struct MicaSetupSnapshot: Equatable, Sendable {
    private var statuses: [MicaSetupRequirement: MicaSetupStatus]

    public init(statuses: [MicaSetupRequirement: MicaSetupStatus] = [:]) {
        self.statuses = statuses
    }

    public func status(for requirement: MicaSetupRequirement) -> MicaSetupStatus {
        statuses[requirement] ?? .unknown
    }

    public mutating func setStatus(_ status: MicaSetupStatus, for requirement: MicaSetupRequirement) {
        statuses[requirement] = status
    }

    public func unsatisfied(in requirements: Set<MicaSetupRequirement>) -> Set<MicaSetupRequirement> {
        Set(requirements.filter { status(for: $0) != .satisfied })
    }
}
