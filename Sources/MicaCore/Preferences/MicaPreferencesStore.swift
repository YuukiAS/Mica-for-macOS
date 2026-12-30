import Foundation

public protocol MicaPreferencesStore {
    func load() throws -> MicaPreferences
    func save(_ preferences: MicaPreferences) throws
}

public enum MicaPreferencesCodec {
    public static func encode(_ preferences: MicaPreferences) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(preferences)
    }

    public static func decode(_ data: Data) throws -> MicaPreferences {
        try JSONDecoder().decode(MicaPreferences.self, from: data)
    }
}

public final class MemoryMicaPreferencesStore: MicaPreferencesStore {
    public var storedPreferences: MicaPreferences?

    public init(_ preferences: MicaPreferences? = nil) {
        storedPreferences = preferences
    }

    public func load() throws -> MicaPreferences {
        storedPreferences ?? .defaults
    }

    public func save(_ preferences: MicaPreferences) throws {
        storedPreferences = preferences
    }
}

public struct FileMicaPreferencesStore: MicaPreferencesStore, Sendable {
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public func load() throws -> MicaPreferences {
        do { return try MicaPreferencesCodec.decode(Data(contentsOf: fileURL)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return .defaults }
    }

    public func save(_ preferences: MicaPreferences) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try MicaPreferencesCodec.encode(preferences).write(to: fileURL, options: .atomic)
    }
}
