import Foundation
import Security

enum HongKong {
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Hong_Kong")!
        return calendar
    }()

    static func day(_ date: Date = Date()) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    static func midnight(after date: Date) -> Date {
        calendar.dateInterval(of: .day, for: date)!.end
    }

    static func label(_ date: Date) -> String {
        var style = Date.FormatStyle().day().month(.abbreviated)
        style.timeZone = calendar.timeZone
        return date.formatted(style)
    }
}

struct CampusPass: Codable, Equatable {
    let alumniId: String
    let accessDate: String
    let qrCode: String

    func valid(on date: Date = Date()) -> Bool {
        accessDate == HongKong.day(date) && (1...64).contains(alumniId.utf8.count)
            && (1...512).contains(qrCode.utf8.count)
            && !qrCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

struct NetLogin: Codable {
    let netID: String
    let password: String
}

struct PortalCookie: Codable {
    let name: String
    let value: String
    let path: String
    let expires: Date?

    init?(_ cookie: HTTPCookie) {
        let domain = cookie.domain.lowercased()
        guard [Portal.host, "." + Portal.host, ".polyu.edu.hk"].contains(domain),
              cookie.expiresDate.map({ $0 > Date() }) ?? true else { return nil }
        name = cookie.name
        value = cookie.value
        path = cookie.path
        expires = cookie.expiresDate
    }

    var cookie: HTTPCookie? {
        var properties: [HTTPCookiePropertyKey: Any] = [
            .domain: Portal.host, .path: path, .name: name, .value: value, .secure: "TRUE"
        ]
        if let expires {
            guard expires > Date() else { return nil }
            properties[.expires] = expires
        }
        return HTTPCookie(properties: properties)
    }
}

struct Card: Codable {
    var revision = UUID()
    let account: String
    var pass: CampusPass
    var cookies: [PortalCookie]
    var login: NetLogin?
    var needsSignIn = false
    var busyUntil: Date?

    var refreshing: Bool { (busyUntil ?? .distantPast) > Date() }
}

enum CardError: Error {
    case keychain(OSStatus), changed, expired, verify, unavailable
}

// The app and widget both use this Keychain group as their first access group.
// A conditional update prevents concurrent workers from submitting the same login,
// or an old response restoring credentials after the user disconnects.
struct CardStore {
    private let service: String

    init(service: String = "AlumniQR.card.v1") {
        self.service = service
    }

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service, kSecAttrAccount as String: "pairedCard",
         kSecAttrSynchronizable as String: false]
    }

    func read() throws -> Card? {
        var search = query
        search[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(search as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let bytes = result as? Data else { throw CardError.keychain(status) }
        return try JSONDecoder().decode(Card.self, from: bytes)
    }

    @discardableResult
    func write(_ card: Card, replacing previous: Card?) throws -> Card {
        var updated = card
        updated.revision = UUID()
        let values: [String: Any] = [
            kSecAttrLabel as String: updated.revision.uuidString,
            kSecValueData as String: try JSONEncoder().encode(updated),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        var search = query
        let status: OSStatus
        if let previous {
            search[kSecAttrLabel as String] = previous.revision.uuidString
            status = SecItemUpdate(search as CFDictionary, values as CFDictionary)
        } else {
            search.merge(values) { _, new in new }
            status = SecItemAdd(search as CFDictionary, nil)
        }
        if status == errSecItemNotFound || status == errSecDuplicateItem { throw CardError.changed }
        guard status == errSecSuccess else { throw CardError.keychain(status) }
        return updated
    }

    func disconnect() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw CardError.keychain(status) }
    }
}
