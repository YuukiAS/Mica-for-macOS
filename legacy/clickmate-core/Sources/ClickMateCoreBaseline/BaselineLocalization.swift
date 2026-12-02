import Foundation

// Compile-only support for the frozen data models. Product localization and UI remain deferred.
enum L10n {
    static func string(_ key: String) -> String { key }

    static func string(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: key, arguments: arguments)
    }

    static func string(_ key: String, fallback: String) -> String {
        _ = key
        return fallback
    }
}
