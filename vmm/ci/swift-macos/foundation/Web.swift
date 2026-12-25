import Darwin
import FoundationEssentials

public struct URLRequest: Sendable {
    public var url: URL?
    public var httpMethod: String? = "GET"
    public var httpBody: Data?
    public var timeoutInterval: Double = 60
    var headers: [(name: String, value: String)] = []

    public init(url: URL) { self.url = url }
    public var allHTTPHeaderFields: [String: String]? { Dictionary(headers, uniquingKeysWith: { $1 }) }
    public func value(forHTTPHeaderField name: String) -> String? { headers.first { $0.name.lowercased() == name.lowercased() }?.value }
    public mutating func setValue(_ value: String?, forHTTPHeaderField name: String) {
        headers.removeAll { $0.name.lowercased() == name.lowercased() }
        if let value { headers.append((name, value)) }
    }
    public mutating func addValue(_ value: String, forHTTPHeaderField name: String) { setValue(self.value(forHTTPHeaderField: name).map { $0 + "," + value } ?? value, forHTTPHeaderField: name) }

    /// Calls `body` with this request as `http.m` reads it.
    func with<R>(_ body: (UnsafePointer<uvm_http_message>) -> R) -> R {
        var names: [UnsafePointer<CChar>?] = headers.flatMap { [UnsafePointer(strdup($0.name)), UnsafePointer(strdup($0.value))] }
        let method = strdup(httpMethod ?? "GET"), address = strdup(url?.absoluteString ?? ""), content = httpBody ?? Data()
        defer { (names + [UnsafePointer(method), UnsafePointer(address)]).forEach { free(UnsafeMutablePointer(mutating: $0)) } }
        let count = Int32(headers.count)
        return content.withUnsafeBytes { bytes in
            names.withUnsafeMutableBufferPointer { list in
                var message = uvm_http_message(method: method, url: address, headers: list.baseAddress, header_count: count, body: bytes.baseAddress, body_size: bytes.count,
                                               has_body: httpBody == nil ? 0 : 1, timeout: timeoutInterval)
                return body(&message)
            }
        }
    }
}

open class URLResponse: @unchecked Sendable {
    public let url: URL?
    init(url: URL?) { self.url = url }
}

public final class HTTPURLResponse: URLResponse, @unchecked Sendable {
    public let statusCode: Int
    public let headers: [(name: String, value: String)]
    init(url: URL?, statusCode: Int, headers: [(String, String)]) {
        (self.statusCode, self.headers) = (statusCode, headers)
        super.init(url: url)
    }
    public var allHeaderFields: [AnyHashable: Any] { Dictionary(headers.map { (AnyHashable($0.name), $0.value as Any) }, uniquingKeysWith: { $1 }) }
    public func value(forHTTPHeaderField name: String) -> String? { headers.first { $0.name.lowercased() == name.lowercased() }?.value }
}

public struct URLError: Error, LocalizedError, CustomStringConvertible, Sendable {
    public struct Code: RawRepresentable, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let unknown = Code(rawValue: -1), cancelled = Code(rawValue: -999), timedOut = Code(rawValue: -1001)
    }
    public let code: Code, text: String
    public init(_ code: Code, _ text: String = "") { (self.code, self.text) = (code, text) }
    public var errorDescription: String? { text.isEmpty ? "The request failed (\(code.rawValue))." : text }
    public var description: String { "\(errorDescription!) (\(code.rawValue))" }
}

public final class HTTPCookieStorage: Sendable {}

public final class URLSessionConfiguration: @unchecked Sendable {
    public var timeoutIntervalForRequest = 60.0, timeoutIntervalForResource = 7.0 * 24 * 3600
    public var httpMaximumConnectionsPerHost = 6, httpShouldSetCookies = true, httpCookieStorage: HTTPCookieStorage? = HTTPCookieStorage()
    public static var ephemeral: URLSessionConfiguration { URLSessionConfiguration() }
    public static var `default`: URLSessionConfiguration { URLSessionConfiguration() }
}

public protocol URLSessionDelegate: AnyObject {}

public protocol URLSessionTaskDelegate: URLSessionDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void)
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?)
}

extension URLSessionTaskDelegate {
    public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(request)
    }
    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {}
}

public protocol URLSessionDataDelegate: URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void)
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data)
}

open class URLSessionTask: @unchecked Sendable {
    public let originalRequest: URLRequest?
    let session: URLSession
    var response: HTTPURLResponse?
    private let lock = NSLock()
    private var handle: OpaquePointer?, cancelled = false
    var onResponse: (HTTPURLResponse, @escaping (URLSession.ResponseDisposition) -> Void) -> Void = { $1(.allow) }
    var onData: (Data) -> Void = { _ in }
    var onEnd: (Error?) -> Void = { _ in }

    init(_ session: URLSession, _ request: URLRequest) { (self.session, originalRequest) = (session, request) }

    public func resume() {
        let me = Unmanaged.passRetained(self).toOpaque()
        let calls = uvm_http_calls(
            redirect: { me, status, next, answer, to in
                let task = Unmanaged<URLSessionTask>.fromOpaque(me!).takeUnretainedValue(), next = URLRequest(next!.pointee)
                let reply: (URLRequest?) -> Void = { request in
                    if let request { request.with { answer!(to, $0) } } else { answer!(to, nil) }
                }
                guard let delegate = task.session.delegate as? URLSessionTaskDelegate else { return reply(next) }
                delegate.urlSession(task.session, task: task, willPerformHTTPRedirection: HTTPURLResponse(url: task.originalRequest?.url, statusCode: Int(status), headers: []), newRequest: next, completionHandler: reply)
            },
            response: { me, status, message, answer, to in
                let task = Unmanaged<URLSessionTask>.fromOpaque(me!).takeUnretainedValue(), message = URLRequest(message!.pointee)
                let response = HTTPURLResponse(url: message.url, statusCode: Int(status), headers: message.headers)
                task.response = response
                task.onResponse(response) { answer!(to, $0 == .allow ? 1 : 0) }
            },
            data: { me, bytes, size in Unmanaged<URLSessionTask>.fromOpaque(me!).takeUnretainedValue().onData(Data(bytes: bytes!, count: size)) },
            end: { me, code, text in
                let task = Unmanaged<URLSessionTask>.fromOpaque(me!).takeRetainedValue()
                task.onEnd(code == 0 ? nil : URLError(.init(rawValue: Int(code)), text.map { String(cString: $0) } ?? ""))
            })
        let handle = originalRequest!.with { message in withUnsafePointer(to: calls) { uvm_http_start(session.handle, message, $0, me) } }
        if lock.withLock({ self.handle = handle; return cancelled }) { uvm_http_cancel(handle) }
    }

    public func cancel() { if let handle = lock.withLock({ cancelled = true; return self.handle }) { uvm_http_cancel(handle) } }
    deinit { if let handle { uvm_http_free(handle) } }
}

extension URLRequest {
    init(_ message: uvm_http_message) {
        self.init(url: URL(string: String(cString: message.url)) ?? URL(fileURLWithPath: "/"))
        httpMethod = message.method.map { String(cString: $0) }
        for n in 0..<Int(message.header_count) { headers.append((String(cString: message.headers[2 * n]!), String(cString: message.headers[2 * n + 1]!))) }
        if message.has_body != 0, let body = message.body { httpBody = Data(bytes: body, count: message.body_size) }
    }
}

public final class URLSessionDataTask: URLSessionTask, @unchecked Sendable {}

public final class URLSession: @unchecked Sendable {
    public enum ResponseDisposition: Sendable { case cancel, allow }

    let handle: OpaquePointer
    private let lock = NSLock()
    private var kept: URLSessionDelegate?
    var delegate: URLSessionDelegate? { lock.withLock { kept } }

    public init(configuration: URLSessionConfiguration, delegate: URLSessionDelegate? = nil, delegateQueue: OperationQueue? = nil) {
        var settings = uvm_http_settings(request_timeout: configuration.timeoutIntervalForRequest, resource_timeout: configuration.timeoutIntervalForResource,
                                         connections: Int32(configuration.httpMaximumConnectionsPerHost), cookies: configuration.httpShouldSetCookies && configuration.httpCookieStorage != nil ? 1 : 0)
        handle = uvm_http_session(&settings)
        kept = delegate
    }
    public static let shared = URLSession(configuration: .default)
    deinit { uvm_http_session_free(handle) }

    public func finishTasksAndInvalidate() { uvm_http_session_end(handle, 0) }
    public func invalidateAndCancel() { uvm_http_session_end(handle, 1) }

    public func dataTask(with request: URLRequest) -> URLSessionDataTask {
        let task = URLSessionDataTask(self, request)
        if let delegate = delegate as? URLSessionDataDelegate {
            task.onResponse = { [unowned task] response, answer in delegate.urlSession(self, dataTask: task, didReceive: response, completionHandler: answer) }
            task.onData = { [unowned task] in delegate.urlSession(self, dataTask: task, didReceive: $0) }
        }
        if let delegate = delegate as? URLSessionTaskDelegate { task.onEnd = { [unowned task] in delegate.urlSession(self, task: task, didCompleteWithError: $0) } }
        return task
    }

    public func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let task = URLSessionDataTask(self, request)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { done in
                var all = Data()
                task.onData = { all.append($0) }
                task.onEnd = { [unowned task] error in
                    if let error { done.resume(throwing: error) } else if let response = task.response { done.resume(returning: (all, response)) } else { done.resume(throwing: URLError(.unknown)) }
                }
                task.resume()
            }
        } onCancel: { task.cancel() }
    }

    public func upload(for request: URLRequest, from body: Data) async throws -> (Data, URLResponse) {
        var request = request
        request.httpBody = body
        return try await data(for: request)
    }
}
