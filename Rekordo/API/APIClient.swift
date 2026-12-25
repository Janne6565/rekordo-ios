import Foundation

struct HTTPError: Error {
    let status: Int
    let path: String
    var invalidFields: [String] = []
}

enum SessionRestore: Equatable { case none, restored(String), unreachable }

/// Talks to the Rekordo server. Access tokens live in memory, the refresh token in the keychain.
actor APIClient {
    static let shared = APIClient()

    static let base: String = {
        #if DEBUG
        // A debug build may be pointed at a backend on this Mac: launch with -apiBase http://…
        if let chosen = UserDefaults.standard.string(forKey: "apiBase"), !chosen.isEmpty { return chosen }
        #endif
        return "https://rekordo.de"
    }()
    /// Where shared links point. Never a development host.
    static let web = base.hasPrefix("https://") ? base : "https://rekordo.de"

    private let session: URLSession
    private let baseURL: String
    private(set) var accessToken: String?
    private var refreshing: Task<SessionRestore, Never>?

    init(base: String = APIClient.base, configuration: URLSessionConfiguration = .ephemeral) {
        configuration.timeoutIntervalForRequest = 30
        session = URLSession(configuration: configuration)
        baseURL = base
    }

    func adopt(accessToken: String?, refreshToken: String?) {
        self.accessToken = accessToken
        if let refreshToken { Keychain.write(refreshToken) }
    }

    func forget() {
        accessToken = nil
        Keychain.delete()
    }

    private func send(_ path: String, _ method: String, _ body: Data?, _ headers: [String: String], token: String?) async throws -> (Data, HTTPURLResponse) {
        guard let url = URL(string: baseURL + path) else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        request.setValue("direct", forHTTPHeaderField: "X-Token-Mode")
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }

    /// `anonymous` sends no token at all: an expired one is refused even where none is needed.
    func data(_ path: String, method: String = "GET", body: Any? = nil, raw: Data? = nil, headers: [String: String] = [:],
              retry: Bool = true, anonymous: Bool = false) async throws -> Data {
        let payload = raw ?? body.map { JSON.data($0) }
        var (data, response) = try await send(path, method, payload, headers, token: anonymous ? nil : accessToken)
        if response.statusCode == 401, retry, !anonymous, case .restored(let token) = await restoreSession() {
            (data, response) = try await send(path, method, payload, headers, token: token)
        }
        guard (200..<300).contains(response.statusCode) else {
            let fields = response.statusCode == 400 ? (JSON.parse(data) as? JSONObject)?.obj("errors")?.keys.sorted() ?? [] : []
            throw HTTPError(status: response.statusCode, path: path, invalidFields: fields)
        }
        return data
    }

    func object(_ path: String, method: String = "GET", body: Any? = nil, headers: [String: String] = [:],
                retry: Bool = true, anonymous: Bool = false) async throws -> JSONObject {
        let data = try await data(path, method: method, body: body, headers: headers, retry: retry, anonymous: anonymous)
        return JSON.parse(data) as? JSONObject ?? [:]
    }

    func array(_ path: String, method: String = "GET", body: Any? = nil, headers: [String: String] = [:], retry: Bool = true, anonymous: Bool = false) async throws -> [JSONObject] {
        let data = try await data(path, method: method, body: body, headers: headers, retry: retry, anonymous: anonymous)
        return JSON.parse(data) as? [JSONObject] ?? []
    }

    /// One exchange at a time: the server rotates the token, so two at once would sign one out.
    func restoreSession() async -> SessionRestore {
        if let refreshing { return await refreshing.value }
        let task = Task { await exchange() }
        refreshing = task
        let result = await task.value
        refreshing = nil
        return result
    }

    private func exchange() async -> SessionRestore {
        let stored: String
        switch Keychain.read() {
        case .absent: return .none
        case .locked: return .unreachable
        case .found(let token): stored = token
        }
        do {
            let session = try await object("/api/v1/auth/refresh", method: "POST", headers: ["X-Refresh-Token": stored], retry: false, anonymous: true)
            guard let token = session.str("accessToken") else { return .none }
            adopt(accessToken: token, refreshToken: session.str("refreshToken"))
            return .restored(token)
        } catch let error as HTTPError where error.isRejection {
            forget()
            return .none
        } catch {
            return .unreachable
        }
    }

    /// Multipart upload. Progress is reported on the main actor.
    func upload(_ path: String, fields: [(String, String)], file: Data, fileName: String, contentType: String,
                progress: (@MainActor @Sendable (Int64, Int64) -> Void)? = nil) async throws -> (Int, JSONObject) {
        let boundary = "rekordo-\(UUID().uuidString)"
        var body = Data()
        for (name, value) in fields {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(fileName)\"\r\nContent-Type: \(contentType)\r\n\r\n".utf8))
        body.append(file)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        func attempt(_ token: String?) async throws -> (Data, URLResponse) {
            var request = URLRequest(url: URL(string: baseURL + path)!)
            request.httpMethod = "POST"
            request.timeoutInterval = 120
            request.setValue("direct", forHTTPHeaderField: "X-Token-Mode")
            request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
            return try await session.upload(for: request, from: body, delegate: progress.map(UploadProgress.init))
        }
        var (data, response) = try await attempt(accessToken)
        if (response as? HTTPURLResponse)?.statusCode == 401, case .restored(let token) = await restoreSession() {
            (data, response) = try await attempt(token)
        }
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, JSON.parse(data) as? JSONObject ?? [:])
    }
}

private final class UploadProgress: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let report: @MainActor @Sendable (Int64, Int64) -> Void
    init(_ report: @escaping @MainActor @Sendable (Int64, Int64) -> Void) { self.report = report }
    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        Task { @MainActor in report(totalBytesSent, totalBytesExpectedToSend) }
    }
}

extension HTTPError {
    /// The server said no, as opposed to not having answered properly.
    var isRejection: Bool { (400..<500).contains(status) && status != 408 && status != 429 }
}

extension String {
    var urlEncoded: String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-_.~")
        return addingPercentEncoding(withAllowedCharacters: allowed) ?? self
    }
}
