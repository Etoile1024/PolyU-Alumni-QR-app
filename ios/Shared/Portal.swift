import Foundation
import SwiftSoup

// Inspect each sign-in redirect before following it. In particular, never forward
// the password body on a redirect, even when the destination is another PolyU host.
private final class StopRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

final class Portal {
    static let host = "alumportal.polyu.edu.hk"
    static let origin = "https://" + host
    static let eCard = URL(string: origin + "/enus/secure/myecard")!
    static let identity = "puauth.polyu.edu.hk"
    static let adfs = "adfs.polyu.edu.hk"
    static let realm = "/realms/iam-alumni-id"
    static let authorize = "/adfs/oauth2/authorize/"
    static let callback = "https://" + identity + realm + "/broker/adfs/endpoint"

    private struct Session: Decodable {
        struct User: Decodable { let email: String? }
        let user: User?
        let error: String?
    }

    private struct CSRF: Decodable { let csrfToken: String }
    private struct SignInLink: Decodable { let url: URL }

    private let session: URLSession
    private let jar: HTTPCookieStorage
    private let redirects = StopRedirects()

    init(cookies: [PortalCookie], configuration: URLSessionConfiguration = .ephemeral) {
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 20
        configuration.httpCookieAcceptPolicy = .always
        jar = configuration.httpCookieStorage!
        for cookie in cookies.compactMap(\.cookie) { jar.setCookie(cookie) }
        session = URLSession(configuration: configuration)
    }

    deinit { session.invalidateAndCancel() }

    var savedCookies: [PortalCookie] {
        (jar.cookies ?? []).compactMap(PortalCookie.init)
    }

    static func trusted(_ url: URL) -> Bool {
        guard url.scheme == "https", url.user == nil, url.password == nil,
              url.port == nil || url.port == 443 else { return false }
        switch url.host {
        case host: return true
        case identity: return url.path.hasPrefix(realm + "/")
        case adfs:
            return url.path(percentEncoded: true) == authorize && redirectURI(url) == callback
        default: return false
        }
    }

    private static func redirectURI(_ url: URL) -> String? {
        let redirects = URLComponents(url: url, resolvingAgainstBaseURL: true)?
            .queryItems?.filter { $0.name == "redirect_uri" }
        return redirects?.count == 1 ? redirects?.first?.value : nil
    }

    private func api<T: Decodable>(_ path: String, body: Data? = nil,
                                   type: String = "application/json") async throws -> T {
        var request = URLRequest(url: URL(string: Self.origin + path)!)
        request.setValue(Self.eCard.absoluteString, forHTTPHeaderField: "Referer")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue(type, forHTTPHeaderField: "Content-Type")
            request.setValue(Self.origin, forHTTPHeaderField: "Origin")
        }
        let (data, response) = try await session.data(for: request, delegate: redirects)
        guard let http = response as? HTTPURLResponse else { throw CardError.unavailable }
        if [401, 403].contains(http.statusCode) || (300..<400).contains(http.statusCode) {
            throw CardError.expired
        }
        guard http.statusCode == 200, http.mimeType == "application/json", data.count <= 65536 else {
            throw CardError.unavailable
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    func account() async throws -> String {
        let response: Session = try await api("/api/auth/session")
        guard response.error == nil, let email = response.user?.email?
            .trimmingCharacters(in: .whitespacesAndNewlines), !email.isEmpty else { throw CardError.expired }
        return email.lowercased()
    }

    func fetch(_ card: Card) async throws -> CampusPass {
        guard try await account() == card.account else { throw CardError.verify }
        return try await requestCode(for: card)
    }

    func requestCode(for card: Card) async throws -> CampusPass {
        let body = try JSONEncoder().encode(["alumniid": card.pass.alumniId])
        let pass: CampusPass = try await api("/api/secure/query/apicall/genCampusAccessQr", body: body)
        guard pass.alumniId == card.pass.alumniId else { throw CardError.verify }
        guard pass.valid() else { throw CardError.unavailable }
        return pass
    }

    private static func form(_ fields: [String: String]) -> Data {
        let unreserved = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.~")
        let pairs = fields.map { name, value in
            name + "=" + (value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? "")
        }
        return Data(pairs.joined(separator: "&").utf8)
    }

    // Use a fresh CSRF token, authorization URL and form action for each renewal.
    func signIn(_ login: NetLogin, beforeSubmit: () throws -> Void) async throws {
        let csrf: CSRF = try await api("/api/auth/csrf")
        guard !csrf.csrfToken.isEmpty else { throw CardError.verify }
        let start: SignInLink = try await api("/api/auth/signin/keycloak?ui_locales=en", body: Self.form([
            "csrfToken": csrf.csrfToken, "callbackUrl": Self.origin + "/enus/secure", "json": "true"
        ]), type: "application/x-www-form-urlencoded")
        guard Self.trusted(start.url), start.url.host == Self.identity,
              start.url.path == Self.realm + "/protocol/openid-connect/auth",
              Self.redirectURI(start.url) == Self.origin + "/api/auth/callback/keycloak" else {
            throw CardError.verify
        }

        var request = URLRequest(url: start.url)
        var choseNetID = false
        var submitted = false
        for _ in 0..<14 {
            try Task.checkCancellation()
            guard let url = request.url, Self.trusted(url) else { throw CardError.verify }
            if url.host == Self.host && url.path == "/enus/secure" { return }
            let (data, response) = try await session.data(for: request, delegate: redirects)
            guard let http = response as? HTTPURLResponse else { throw CardError.unavailable }
            if (300..<400).contains(http.statusCode) {
                guard request.httpMethod != "POST" || [301, 302, 303].contains(http.statusCode),
                      let location = http.value(forHTTPHeaderField: "Location"),
                      let next = URL(string: location, relativeTo: url)?.absoluteURL else { throw CardError.verify }
                request = URLRequest(url: next)
                continue
            }
            if http.statusCode >= 500 { throw CardError.unavailable }
            guard http.statusCode == 200, !submitted, data.count < 512_000,
                  let html = String(data: data, encoding: .utf8) else { throw CardError.verify }
            let page = try SwiftSoup.parse(html, url.absoluteString)
            if url.host == Self.identity && !choseNetID {
                guard let link = try page.select("a#social-adfs").first(),
                      let next = URL(string: try link.absUrl("href")), next.host == Self.identity,
                      next.path == Self.realm + "/broker/adfs/login" else { throw CardError.verify }
                request = URLRequest(url: next)
                choseNetID = true
                continue
            }
            guard choseNetID, url.host == Self.adfs,
                  let form = try page.select("form#loginForm[method=post]").first(),
                  let action = URL(string: try form.absUrl("action")),
                  Self.trusted(action), action.host == Self.adfs,
                  try form.select("input[name=UserName]").size() == 1,
                  try form.select("input[name=Password][type=password]").size() == 1,
                  try form.select("input[name=AuthMethod]").first()?.val() == "FormsAuthentication"
            else { throw CardError.verify }

            // The PolyU form prepends the campus domain for a bare NetID.
            let id = login.netID
            let username = id.contains("@") || id.contains("\\") ? id : "hh\\" + id
            request = URLRequest(url: action)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.setValue("https://" + Self.adfs, forHTTPHeaderField: "Origin")
            request.setValue(url.absoluteString, forHTTPHeaderField: "Referer")
            request.httpBody = Self.form(["UserName": username, "Password": login.password,
                                          "AuthMethod": "FormsAuthentication"])
            try beforeSubmit()
            submitted = true
        }
        throw CardError.verify
    }
}
