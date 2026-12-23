import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Minimal OCI distribution client: token auth, manifests and monolithic blob uploads.
public final class RegistryClient: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    public let host: String
    public let repository: String
    private let credentials: RegistryCredentials?
    private let scheme: String
    private var session: URLSession!
    private let lock = NSLock()
    private var token: String?
    private var useBasic = false

    public init(host: String, repository: String, credentials: RegistryCredentials? = nil, insecure: Bool? = nil) {
        self.host = host
        self.repository = repository
        self.credentials = credentials ?? CredentialStore.lookup(host: host)
        let plain = insecure ?? (host.hasPrefix("localhost") || host.hasPrefix("127.0.0.1")
            || ProcessInfo.processInfo.environment["UVM_INSECURE_REGISTRIES"]?.split(separator: ",").contains(Substring(host)) == true)
        self.scheme = plain ? "http" : "https"
        super.init()
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 300
        config.timeoutIntervalForResource = 6 * 3600
        config.httpMaximumConnectionsPerHost = 8
        self.session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }

    public convenience init(reference: ImageReference, credentials: RegistryCredentials? = nil) throws {
        let ref = try reference.requireRemote()
        self.init(host: ref.registry!, repository: ref.repository, credentials: credentials)
    }

    deinit { session?.invalidateAndCancel() }

    // Drop credentials when a blob download redirects to another host (object storage).
    public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                           newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        var next = request
        if request.url?.host != task.originalRequest?.url?.host {
            next.setValue(nil, forHTTPHeaderField: "Authorization")
        }
        completionHandler(next)
    }

    private func url(_ path: String) -> URL {
        URL(string: "\(scheme)://\(host)/v2/\(repository)/\(path)")!
    }

    // MARK: Requests with auth

    private func send(_ request: URLRequest, body: Data? = nil, push: Bool = false) async throws -> (Data, HTTPURLResponse) {
        var attempt = 0
        var authRetried = false
        while true {
            var req = request
            applyAuth(&req)
            do {
                let (data, response): (Data, URLResponse)
                if let body {
                    (data, response) = try await session.upload(for: req, from: body)
                } else {
                    (data, response) = try await session.data(for: req)
                }
                guard let http = response as? HTTPURLResponse else { throw UVMError("unexpected response from \(host)") }
                if http.statusCode == 401, !authRetried {
                    authRetried = true
                    try await authenticate(challenge: http.value(forHTTPHeaderField: "WWW-Authenticate"), push: push)
                    continue
                }
                if [429, 500, 502, 503, 504].contains(http.statusCode), attempt < 4 {
                    attempt += 1
                    try await Task.sleep(nanoseconds: UInt64(attempt * attempt) * 1_000_000_000)
                    continue
                }
                return (data, http)
            } catch let error as URLError where attempt < 4 && error.code != .cancelled {
                attempt += 1
                try await Task.sleep(nanoseconds: UInt64(attempt * attempt) * 1_000_000_000)
            }
        }
    }

    private func setBasic() { lock.lock(); useBasic = true; lock.unlock() }
    private func setToken(_ value: String) { lock.lock(); token = value; lock.unlock() }

    private func applyAuth(_ req: inout URLRequest) {
        lock.lock()
        defer { lock.unlock() }
        if let token {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        } else if useBasic, let c = credentials {
            let raw = Data("\(c.username):\(c.password)".utf8).base64EncodedString()
            req.setValue("Basic \(raw)", forHTTPHeaderField: "Authorization")
        }
    }

    static func parseChallenge(_ header: String) -> (scheme: String, params: [String: String]) {
        let trimmed = header.trimmingCharacters(in: .whitespaces)
        let space = trimmed.firstIndex(of: " ") ?? trimmed.endIndex
        let scheme = String(trimmed[..<space]).lowercased()
        var params: [String: String] = [:]
        var rest = Substring(trimmed[space...])
        while !rest.isEmpty {
            rest = rest.drop(while: { $0 == " " || $0 == "," })
            guard let eq = rest.firstIndex(of: "=") else { break }
            let key = rest[..<eq].trimmingCharacters(in: .whitespaces).lowercased()
            rest = rest[rest.index(after: eq)...]
            var value = ""
            if rest.first == "\"" {
                rest = rest.dropFirst()
                if let end = rest.firstIndex(of: "\"") {
                    value = String(rest[..<end])
                    rest = rest[rest.index(after: end)...]
                }
            } else {
                let end = rest.firstIndex(of: ",") ?? rest.endIndex
                value = rest[..<end].trimmingCharacters(in: .whitespaces)
                rest = rest[end...]
            }
            params[key] = value
        }
        return (scheme, params)
    }

    private func authenticate(challenge: String?, push: Bool) async throws {
        guard let challenge else { throw UVMError("\(host) requires authentication") }
        let (scheme, params) = Self.parseChallenge(challenge)
        if scheme == "basic" {
            guard credentials != nil else {
                throw UVMError("\(host) needs credentials; run `uvm login \(host)`", tag: "unauthorized")
            }
            setBasic()
            return
        }
        guard scheme == "bearer", let realm = params["realm"], var comps = URLComponents(string: realm) else {
            throw UVMError("unsupported auth challenge from \(host): \(challenge)")
        }
        var items = comps.queryItems ?? []
        if let service = params["service"] { items.append(URLQueryItem(name: "service", value: service)) }
        let scope = "repository:\(repository):\(push ? "pull,push" : "pull")"
        items.append(URLQueryItem(name: "scope", value: scope))
        comps.queryItems = items
        var req = URLRequest(url: comps.url!)
        if let c = credentials {
            let raw = Data("\(c.username):\(c.password)".utf8).base64EncodedString()
            req.setValue("Basic \(raw)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw UVMError("authentication with \(host) failed (HTTP \(code))\(credentials == nil ? "; run `uvm login \(host)`" : "")",
                           tag: "unauthorized")
        }
        struct TokenResponse: Decodable { var token: String?; var access_token: String? }
        let t = try JSONDecoder().decode(TokenResponse.self, from: data)
        guard let value = t.token ?? t.access_token else { throw UVMError("\(host) returned no token") }
        setToken(value)
    }

    private func check(_ http: HTTPURLResponse, _ data: Data, _ what: String, ok: Set<Int> = [200]) throws {
        guard ok.contains(http.statusCode) else {
            let body = String(data: data.prefix(500), encoding: .utf8) ?? ""
            if http.statusCode == 404 { throw UVMError.notFound("\(what) (\(host)/\(repository))") }
            if http.statusCode == 401 || http.statusCode == 403 {
                throw UVMError("access denied for \(what) on \(host)/\(repository): \(body)", tag: "unauthorized")
            }
            throw UVMError("\(what) failed: HTTP \(http.statusCode) \(body)")
        }
    }

    // MARK: Manifests

    /// Fetches the image manifest for `reference`. When the tag is an index of
    /// several architectures, the entry for `arch` (default: this Mac's) is used.
    public func fetchManifest(reference: String, arch: String = Arch.host) async throws -> (manifest: OCIManifest, digest: String, raw: Data) {
        var req = URLRequest(url: url("manifests/\(reference)"))
        req.setValue([MediaType.ociManifest, MediaType.dockerManifest, MediaType.ociIndex].joined(separator: ", "),
                     forHTTPHeaderField: "Accept")
        let (data, http) = try await send(req)
        try check(http, data, "manifest \(reference)")
        let digest = Digest.sha256(data)
        if reference.hasPrefix("sha256:"), digest != reference {
            throw UVMError("manifest digest mismatch for \(reference)")
        }
        if let index = try? JSONDecoder().decode(OCIIndex.self, from: data), index.manifests.first != nil,
           (try? JSONDecoder().decode(OCIManifest.self, from: data)) == nil {
            guard let pick = index.manifests.first(where: { $0.platform?.architecture == arch }) else {
                let have = index.manifests.compactMap { $0.platform?.architecture }.joined(separator: ", ")
                throw UVMError("\(host)/\(repository):\(reference) has no \(arch) image (it has: \(have.isEmpty ? "none" : have))",
                               code: .notFound, tag: "not-found")
            }
            return try await fetchManifest(reference: pick.digest, arch: arch)
        }
        do {
            return (try JSONDecoder().decode(OCIManifest.self, from: data), digest, data)
        } catch {
            throw UVMError("\(host)/\(repository):\(reference) is not a VM image manifest")
        }
    }

    /// The raw document behind a tag: an index, a manifest, or nil if there is none.
    public func fetchRaw(reference: String) async throws -> (data: Data, mediaType: String)? {
        var req = URLRequest(url: url("manifests/\(reference)"))
        req.setValue([MediaType.ociManifest, MediaType.dockerManifest, MediaType.ociIndex].joined(separator: ", "),
                     forHTTPHeaderField: "Accept")
        let (data, http) = try await send(req, push: true)
        if http.statusCode == 404 { return nil }
        try check(http, data, "manifest \(reference)")
        let type = http.value(forHTTPHeaderField: "Content-Type")?.split(separator: ";").first.map(String.init) ?? ""
        return (data, type)
    }

    @discardableResult
    public func putIndex(_ index: OCIIndex, reference: String) async throws -> String {
        let data = try JSON.encoder().encode(index)
        var req = URLRequest(url: url("manifests/\(reference)"))
        req.httpMethod = "PUT"
        req.setValue(MediaType.ociIndex, forHTTPHeaderField: "Content-Type")
        let (body, http) = try await send(req, body: data, push: true)
        try check(http, body, "upload of index \(reference)", ok: [200, 201])
        return Digest.sha256(data)
    }

    /// Returns the manifest digest without downloading layers.
    public func resolveDigest(reference: String) async throws -> String {
        try await fetchManifest(reference: reference).digest
    }

    @discardableResult
    public func putManifest(_ manifest: OCIManifest, reference: String) async throws -> String {
        let data = try JSON.encoder().encode(manifest)
        var req = URLRequest(url: url("manifests/\(reference)"))
        req.httpMethod = "PUT"
        req.setValue(MediaType.ociManifest, forHTTPHeaderField: "Content-Type")
        let (body, http) = try await send(req, body: data, push: true)
        try check(http, body, "upload of manifest \(reference)", ok: [200, 201])
        return Digest.sha256(data)
    }

    // MARK: Blobs

    public func blobExists(_ digest: String) async throws -> Bool {
        var req = URLRequest(url: url("blobs/\(digest)"))
        req.httpMethod = "HEAD"
        let (_, http) = try await send(req, push: true)
        return http.statusCode == 200
    }

    public func fetchBlob(_ descriptor: Descriptor) async throws -> Data {
        let req = URLRequest(url: url("blobs/\(descriptor.digest)"))
        let (data, http) = try await send(req)
        try check(http, data, "blob \(descriptor.digest)")
        guard Digest.sha256(data) == descriptor.digest else {
            throw UVMError("digest mismatch downloading \(descriptor.digest)")
        }
        return data
    }

    /// Uploads a blob unless the registry already has it. Returns true if uploaded.
    @discardableResult
    public func pushBlob(_ data: Data, digest: String) async throws -> Bool {
        if try await blobExists(digest) { return false }
        var start = URLRequest(url: url("blobs/uploads/"))
        start.httpMethod = "POST"
        start.setValue("0", forHTTPHeaderField: "Content-Length")
        let (body, http) = try await send(start, body: Data(), push: true)
        try check(http, body, "starting blob upload", ok: [202])
        guard let location = http.value(forHTTPHeaderField: "Location") else {
            throw UVMError("registry did not return an upload location")
        }
        guard var comps = URLComponents(string: location.hasPrefix("/") ? "\(scheme)://\(host)\(location)" : location) else {
            throw UVMError("bad upload location \(location)")
        }
        var items = comps.queryItems ?? []
        items.append(URLQueryItem(name: "digest", value: digest))
        comps.queryItems = items
        var put = URLRequest(url: comps.url!)
        put.httpMethod = "PUT"
        put.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        put.setValue("\(data.count)", forHTTPHeaderField: "Content-Length")
        let (putBody, putHTTP) = try await send(put, body: data, push: true)
        try check(putHTTP, putBody, "upload of blob \(digest)", ok: [201])
        return true
    }
}
