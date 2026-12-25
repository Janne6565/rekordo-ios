import Foundation

struct AccountUser: Equatable {
    var id: String
    var email: String
    var displayName: String?
    var avatarUrl: String?
    var createdAt: String
    var emailVerified: Bool?
    var hasPassword: Bool?

    init?(json d: JSONObject) {
        guard let id = d.str("id"), let email = d.str("email") else { return nil }
        (self.id, self.email, displayName, avatarUrl) = (id, email, d.str("displayName"), d.str("avatarUrl"))
        (createdAt, emailVerified, hasPassword) = (d.str("createdAt") ?? "", d.bool("emailVerified"), d.bool("hasPassword"))
    }
    var name: String { displayName?.trimmed.nilIfEmpty ?? email }
}

struct EmailConfirmation: Equatable {
    var confirmed: Bool
    var sentAt: Date?
    var expiresAt: Date?
    /// Seconds until another mail may be asked for.
    var retryAfter: Int
    var pendingEmail: String?
    init(json d: JSONObject) {
        (confirmed, sentAt, expiresAt) = (d.bool("confirmed") ?? false, d.str("sentAt").flatMap(ISO.date), d.str("expiresAt").flatMap(ISO.date))
        (retryAfter, pendingEmail) = (d.int("retryAfter") ?? 0, d.str("pendingEmail"))
    }
}

struct AuthProvider: Identifiable, Equatable { var id: String; var displayName: String }
struct Challenge: Equatable { var siteKey: String?; var enforced: Bool }

struct StorageUsage: Equatable {
    var photoBytes, photoCount, avatarBytes, usedBytes, quotaBytes: Int
    init(photoBytes: Int = 0, photoCount: Int = 0, avatarBytes: Int = 0, usedBytes: Int = 0, quotaBytes: Int = 0) {
        (self.photoBytes, self.photoCount, self.avatarBytes, self.usedBytes, self.quotaBytes) = (photoBytes, photoCount, avatarBytes, usedBytes, quotaBytes)
    }
    init(json d: JSONObject) {
        self.init(photoBytes: d.int("photoBytes") ?? 0, photoCount: d.int("photoCount") ?? 0, avatarBytes: d.int("avatarBytes") ?? 0,
                  usedBytes: d.int("usedBytes") ?? 0, quotaBytes: d.int("quotaBytes") ?? 0)
    }
}

enum ISO {
    static func date(_ string: String) -> Date? {
        (try? Date(string, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true)))
            ?? (try? Date(string, strategy: .iso8601)) ?? fallback(string)
    }
    /// Java writes up to nine fractional digits, which the strict parsers refuse.
    private static func fallback(_ string: String) -> Date? {
        guard let dot = string.firstIndex(of: ".") else { return ISODay.date(String(string.prefix(10))) }
        let tail = string[dot...].drop { $0 == "." || $0.isNumber }
        return try? Date(string[..<dot] + (tail.isEmpty ? "Z" : tail), strategy: .iso8601)
    }
}

enum AuthAPI {
    private static var api: APIClient { .shared }

    private static func adopt(_ session: JSONObject) async throws -> AccountUser {
        guard let token = session.str("accessToken"), let user = session.obj("user").flatMap(AccountUser.init) else { throw URLError(.cannotParseResponse) }
        await api.adopt(accessToken: token, refreshToken: session.str("refreshToken"))
        return user
    }
    private static func post(_ path: String, _ body: JSONObject) async throws -> JSONObject {
        try await api.object(path, method: "POST", body: body, retry: false, anonymous: true)
    }

    static func signIn(email: String, password: String, rememberMe: Bool, token: String?) async throws -> AccountUser {
        try await adopt(post("/api/v1/auth/login", ["email": email, "password": password, "rememberMe": rememberMe, "turnstileToken": JSON.null(token)]))
    }
    static func register(email: String, password: String, name: String, terms: Bool, age: Bool, token: String?) async throws -> AccountUser {
        try await adopt(post("/api/v1/auth/register", ["email": email, "password": password, "displayName": name,
                                                       "acceptedTerms": terms, "confirmedAge": age, "turnstileToken": JSON.null(token)]))
    }
    static func exchange(code: String) async throws -> AccountUser { try await adopt(post("/api/v1/auth/oauth/exchange", ["code": code])) }
    static func forgotPassword(email: String, token: String?) async { _ = try? await post("/api/v1/auth/forgot-password", ["email": email, "turnstileToken": JSON.null(token)]) }
    static func challenge() async throws -> Challenge {
        let d = try await api.object("/api/v1/auth/challenge", anonymous: true)
        return Challenge(siteKey: d.str("siteKey")?.nilIfEmpty, enforced: d.bool("enforced") ?? false)
    }
    static func providers() async -> [AuthProvider] {
        ((try? await api.array("/api/v1/auth/providers", retry: false, anonymous: true)) ?? []).compactMap { d in
            d.str("id").map { AuthProvider(id: $0, displayName: d.str("displayName") ?? $0) }
        }
    }
    static func me() async throws -> AccountUser {
        guard let user = AccountUser(json: try await api.object("/api/v1/auth/me")) else { throw URLError(.cannotParseResponse) }
        return user
    }
    static func rename(_ name: String) async throws -> AccountUser {
        guard let user = AccountUser(json: try await api.object("/api/v1/auth/me", method: "PATCH", body: ["displayName": name])) else { throw URLError(.cannotParseResponse) }
        return user
    }
    static func confirmEmail(_ token: String) async throws -> AccountUser {
        guard let user = AccountUser(json: try await post("/api/v1/auth/confirm-email", ["token": token])) else { throw URLError(.cannotParseResponse) }
        return user
    }
    static func confirmation() async throws -> EmailConfirmation { .init(json: try await api.object("/api/v1/auth/confirm-email")) }
    static func resendConfirmation() async throws -> EmailConfirmation { .init(json: try await api.object("/api/v1/auth/confirm-email/resend", method: "POST")) }
    static func changeEmail(_ email: String, password: String?) async throws -> EmailConfirmation {
        .init(json: try await api.object("/api/v1/auth/email-change", method: "POST", body: ["email": email, "password": JSON.null(password)] as JSONObject, retry: false))
    }
    static func cancelEmailChange() async throws -> EmailConfirmation { .init(json: try await api.object("/api/v1/auth/email-change", method: "DELETE")) }
    static func consents() async throws -> [(document: String, version: String, acceptedAt: String)] {
        try await api.array("/api/v1/account/consents").compactMap { d in
            guard let doc = d.str("document"), let at = d.str("acceptedAt") else { return nil }
            return (doc, d.str("version") ?? "", at)
        }
    }
    static func export() async throws -> Any { JSON.parse(try await api.data("/api/v1/account/export")) ?? [:] }
    static func storage() async throws -> StorageUsage { .init(json: try await api.object("/api/v1/account/storage")) }
    static func signOut() async {
        _ = try? await api.data("/api/v1/auth/logout", method: "POST")
        await api.forget()
    }
    static func signOutEverywhere() async throws {
        _ = try await api.data("/api/v1/auth/logout-all", method: "POST")
        await api.forget()
    }
    static func deleteAccount() async throws {
        _ = try await api.data("/api/v1/auth/me", method: "DELETE")
        await api.forget()
    }
    static func uploadAvatar(_ data: Data, crop: CGRect, progress: @escaping @MainActor @Sendable (Int64, Int64) -> Void) async throws -> String? {
        let square = [("x", crop.minX), ("y", crop.minY), ("size", crop.width)].map { ($0.0, String(Int($0.1.rounded()))) }
        let (status, answer) = try await api.upload("/api/v1/avatar", fields: square, file: data, fileName: "avatar.jpg", contentType: "image/jpeg", progress: progress)
        guard (200..<300).contains(status) else { throw HTTPError(status: status, path: "/api/v1/avatar") }
        return answer.str("url")
    }
    static func removeAvatar() async throws { _ = try await api.data("/api/v1/avatar", method: "DELETE") }
}

// MARK: Notifications

enum NotificationCategory: String, CaseIterable { case friendRequest = "FRIEND_REQUEST", friendActivity = "FRIEND_ACTIVITY", security = "SECURITY", productNews = "PRODUCT_NEWS" }

struct NotificationPreferences: Equatable {
    struct Entry: Equatable { var category: NotificationCategory; var mail: Bool; var push: Bool; var mailLocked: Bool }
    var entries: [Entry]
    var pushAvailable: Bool
    init(json d: JSONObject) {
        pushAvailable = d.bool("pushAvailable") ?? false
        entries = d.list("categories").compactMap { c in
            c.str("category").flatMap(NotificationCategory.init).map {
                Entry(category: $0, mail: c.bool("mail") ?? false, push: c.bool("push") ?? false, mailLocked: c.bool("mailLocked") ?? false)
            }
        }
    }
    subscript(_ category: NotificationCategory) -> Entry? { entries.first { $0.category == category } }
}

struct NotificationDevice: Identifiable, Equatable {
    var id: String
    var label: String?
    var platform: String
    var muted: Bool
    var current: Bool
    init?(json d: JSONObject) {
        guard let id = d.str("id") else { return nil }
        (self.id, label, platform, muted, current) = (id, d.str("label"), d.str("platform") ?? "", d.str("mutedAt") != nil, d.bool("current") ?? false)
    }
}

enum NotificationsAPI {
    private static let devices = "/api/v1/notifications/devices"
    static func preferences() async throws -> NotificationPreferences { .init(json: try await APIClient.shared.object("/api/v1/notifications/preferences")) }
    static func update(_ entry: NotificationPreferences.Entry) async throws -> NotificationPreferences {
        .init(json: try await APIClient.shared.object("/api/v1/notifications/preferences", method: "PATCH",
                                                      body: ["category": entry.category.rawValue, "mail": entry.mail, "push": entry.push] as JSONObject))
    }
    static func register(deviceId: String, pushToken: String, label: String) async throws -> [NotificationDevice] {
        try await APIClient.shared.array(devices, method: "POST", body: ["deviceId": deviceId, "pushToken": pushToken, "platform": "IOS", "label": label])
            .compactMap(NotificationDevice.init)
    }
    static func list(deviceId: String) async throws -> [NotificationDevice] {
        try await APIClient.shared.array(devices, headers: ["X-Device-Id": deviceId]).compactMap(NotificationDevice.init)
    }
    static func mute(_ id: String, _ muted: Bool, deviceId: String) async throws -> [NotificationDevice] {
        try await APIClient.shared.array("\(devices)/\(id)/mute", method: "PATCH", body: ["muted": muted], headers: ["X-Device-Id": deviceId]).compactMap(NotificationDevice.init)
    }
}
