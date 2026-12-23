import Foundation

/// Process exit codes that are part of the CLI contract.
public enum ExitCode: Int32 {
    case success = 0
    case failure = 1
    case usage = 2
    case notFound = 3
    case alreadyExists = 4
    /// The host refused to start another macOS VM (Apple allows two at once).
    case vmLimitReached = 75
}

public struct UVMError: Error, CustomStringConvertible, LocalizedError {
    public var code: ExitCode
    /// Stable machine readable tag, printed before the message.
    public var tag: String?
    public var message: String

    public init(_ message: String, code: ExitCode = .failure, tag: String? = nil) {
        self.message = message
        self.code = code
        self.tag = tag
    }

    public var description: String {
        if let tag { return "\(tag): \(message)" }
        return message
    }

    public var errorDescription: String? { description }

    public static func notFound(_ what: String) -> UVMError {
        UVMError("\(what) not found", code: .notFound, tag: "not-found")
    }

    public static func alreadyExists(_ what: String) -> UVMError {
        UVMError("\(what) already exists", code: .alreadyExists, tag: "already-exists")
    }

    public static func vmLimit(_ detail: String) -> UVMError {
        UVMError(detail, code: .vmLimitReached, tag: "vm-limit-reached")
    }

    public static func usage(_ message: String) -> UVMError {
        UVMError(message, code: .usage, tag: "usage")
    }
}
