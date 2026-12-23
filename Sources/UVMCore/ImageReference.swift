import Foundation

/// An image name. Remote references always start with a registry host
/// (ghcr.io/org/image:tag); names without one (my-base, ci/xcode:16) are local only.
public struct ImageReference: Hashable, CustomStringConvertible, Sendable {
    public var registry: String?
    public var repository: String
    public var tag: String?
    public var digest: String?

    public init(registry: String?, repository: String, tag: String? = nil, digest: String? = nil) {
        self.registry = registry
        self.repository = repository
        self.tag = tag
        self.digest = digest
    }

    public init(parsing text: String) throws {
        var rest = text.trimmingCharacters(in: .whitespaces)
        guard !rest.isEmpty else { throw UVMError.usage("empty image reference") }
        var digest: String?
        if let at = rest.firstIndex(of: "@") {
            digest = String(rest[rest.index(after: at)...])
            rest = String(rest[..<at])
            guard let d = digest, d.hasPrefix("sha256:"), d.count == 71 else {
                throw UVMError.usage("invalid digest in \(text)")
            }
        }
        var registry: String?
        let components = rest.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        var repoComponents = components
        if components.count > 1 {
            let first = components[0]
            if first.contains(".") || first.contains(":") || first == "localhost" {
                registry = first
                repoComponents = Array(components.dropFirst())
            }
        }
        var tag: String?
        if var last = repoComponents.last, let colon = last.lastIndex(of: ":") {
            tag = String(last[last.index(after: colon)...])
            last = String(last[..<colon])
            repoComponents[repoComponents.count - 1] = last
        }
        let repository = repoComponents.joined(separator: "/")
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789._-/")
        guard !repository.isEmpty,
              repository.unicodeScalars.allSatisfy({ allowed.contains($0) }),
              !repository.hasPrefix("/"), !repository.hasSuffix("/"), !repository.contains("//")
        else {
            throw UVMError.usage("invalid image name \(text) (use lowercase letters, digits, '.', '_', '-' and '/')")
        }
        if let tag {
            let tagAllowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
            guard !tag.isEmpty, tag.count <= 128, tag.unicodeScalars.allSatisfy({ tagAllowed.contains($0) }) else {
                throw UVMError.usage("invalid tag in \(text)")
            }
        }
        self.init(registry: registry, repository: repository, tag: tag ?? (digest == nil ? "latest" : nil), digest: digest)
    }

    public var isRemote: Bool { registry != nil }

    /// Tag or digest used when talking to the registry.
    public var reference: String { digest ?? tag ?? "latest" }

    public var description: String {
        var s = ""
        if let registry { s += registry + "/" }
        s += repository
        if let tag { s += ":" + tag }
        if let digest { s += "@" + digest }
        return s
    }

    /// Directory name used in the local store.
    public var storageKey: String {
        description
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "+")
            .replacingOccurrences(of: "@", with: "=")
    }

    public func requireRemote() throws -> ImageReference {
        guard isRemote else {
            throw UVMError.usage("\(self) has no registry; use a full reference such as ghcr.io/org/\(repository):\(tag ?? "latest")")
        }
        return self
    }
}
