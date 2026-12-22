import CoreImage
import XCTest
@testable import Runner

private final class PortalFixture: URLProtocol {
    static var rejected = false
    static var authenticated = false
    static var submissions = 0

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        let body: String
        var mime = "application/json"
        var status = 200
        var headers = [String: String]()
        let adfs = "https://" + Portal.adfs + Portal.authorize + "?redirect_uri=" + Portal.callback
        switch url.path {
        case "/api/auth/session":
            body = Self.authenticated ? #"{"user":{"email":"fixture@example.invalid"}}"# : "{}"
        case "/api/auth/csrf":
            body = #"{"csrfToken":"test-only"}"#
        case "/api/auth/signin/keycloak":
            body = """
                {"url":"https://\(Portal.identity)\(Portal.realm)/protocol/openid-connect/auth?redirect_uri=\(Portal.origin)/api/auth/callback/keycloak"}
                """
        case Portal.realm + "/protocol/openid-connect/auth":
            mime = "text/html"
            body = "<a id='social-adfs' href='\(Portal.realm)/broker/adfs/login'>NetID</a>"
        case Portal.realm + "/broker/adfs/login":
            status = 302
            headers["Location"] = adfs
            body = ""
        case "/adfs/oauth2/authorize", Portal.authorize:
            mime = "text/html"
            if request.httpMethod == "POST" {
                Self.submissions += 1
                Self.authenticated = !Self.rejected
                if Self.authenticated {
                    status = 302
                    headers["Location"] = Portal.origin + "/enus/secure"
                }
                body = "Verification required"
            } else {
                body = """
                    <form method="post" id="loginForm" action="\(adfs)">
                    <input name="UserName"><input name="Password" type="password">
                    <input type="hidden" name="AuthMethod" value="FormsAuthentication"></form>
                    """
            }
        case "/api/secure/query/apicall/genCampusAccessQr":
            body = """
                {"accessDate":"\(HongKong.day())","alumniId":"example","qrCode":"sample-code"}
                """
        default:
            XCTFail("Unexpected path \(url.path)")
            status = 400
            body = ""
        }
        headers["Content-Type"] = mime
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class RunnerTests: XCTestCase {
    let store = CardStore(service: "test." + UUID().uuidString)
    var worker: Refresh {
        Refresh(store: store) { cookies in
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [PortalFixture.self]
            return Portal(cookies: cookies, configuration: config)
        }
    }

    override func setUpWithError() throws {
        PortalFixture.rejected = false
        PortalFixture.authenticated = false
        PortalFixture.submissions = 0
        let pass = CampusPass(alumniId: "example", accessDate: "2000-01-01", qrCode: "old")
        let login = NetLogin(netID: "example", password: "fixture-only")
        try store.write(Card(account: "fixture@example.invalid", pass: pass, cookies: [], login: login), replacing: nil)
    }

    override func tearDownWithError() throws {
        try store.disconnect()
    }

    func testDailyRenewal() async throws {
        let card = try await worker.run()
        XCTAssertEqual(card?.pass.qrCode, "sample-code")
        XCTAssertTrue(card?.pass.valid() == true)
        XCTAssertFalse(card?.needsSignIn == true)
        PortalFixture.authenticated = false
        _ = try await worker.run()
        XCTAssertEqual(PortalFixture.submissions, 1)
    }

    func testWidgetCodeScansAsTheIssuedValue() throws {
        let original = "QR-TEST-123"
        let image = try XCTUnwrap(PassImage.image(original))
        let scaled = CIImage(cgImage: image).samplingNearest()
            .transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        let reader = try XCTUnwrap(CIDetector(ofType: CIDetectorTypeQRCode, context: nil))
        let qr = reader.features(in: scaled).first as? CIQRCodeFeature
        XCTAssertEqual(qr?.messageString, original)
    }

    func testRejectedLoginPausesAcrossRefreshes() async throws {
        PortalFixture.rejected = true
        _ = try await worker.run()
        _ = try await worker.run(force: true)
        XCTAssertEqual(PortalFixture.submissions, 1)
        XCTAssertTrue(try XCTUnwrap(store.read()).needsSignIn)
    }

    func testStaleRefreshCannotRestoreOrOverwriteLogin() throws {
        let old = try XCTUnwrap(store.read())
        var changed = old
        changed.login = nil
        try store.write(changed, replacing: old)
        XCTAssertThrowsError(try store.write(old, replacing: old))
        try store.disconnect()
        XCTAssertThrowsError(try store.write(old, replacing: old))
        XCTAssertNil(try store.read())
    }

    func testHongKongRolloverAndUntrustedRedirect() {
        let now = ISO8601DateFormatter().date(from: "2026-01-01T15:59:59Z")!
        XCTAssertEqual(HongKong.day(now), "2026-01-01")
        XCTAssertEqual(HongKong.midnight(after: now), now.addingTimeInterval(1))
        XCTAssertEqual(HongKong.day(now.addingTimeInterval(1)), "2026-01-02")
        XCTAssertFalse(Portal.trusted(URL(string: "https://adfs.polyu.edu.hk/adfs/oauth2/authorize/?redirect_uri=https://example.invalid")!))
    }
}
