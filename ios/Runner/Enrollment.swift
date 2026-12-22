import SwiftUI
import WebKit

struct Enrollment: View {
    @Environment(\.dismiss) private var dismiss
    @State private var error: String?
    @State private var busy = false
    @State private var reloadID = UUID()
    let connected: () -> Void

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let error {
                    HStack {
                        Text(error)
                        Spacer()
                        Button("Retry") {
                            self.error = nil
                            reloadID = UUID()
                        }
                    }.font(.callout).padding()
                } else if busy {
                    ProgressView("Connecting eCard…").padding()
                } else {
                    Text("Sign in, then open Campus Access QR Code on your Alumni eCard.")
                        .font(.callout).frame(maxWidth: .infinity, alignment: .leading).padding()
                }
                PortalPage(error: $error, busy: $busy) {
                    connected()
                    dismiss()
                }.id(reloadID)
            }
            .navigationTitle("PolyU Alumni Portal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }
}

private struct PortalPage: UIViewRepresentable {
    @Binding var error: String?
    @Binding var busy: Bool
    let connected: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let scripts = config.userContentController
        scripts.add(context.coordinator, name: "campusPass")
        // Reuse the same two QR response formats (fetch and XMLHttpRequest) on both platforms.
        if let url = Bundle.main.url(forResource: "connect_portal", withExtension: "js"),
           let observer = try? String(contentsOf: url, encoding: .utf8) {
            let source = """
                if (location.origin === 'https://alumportal.polyu.edu.hk') {
                    const AlumniPassBridge = window.webkit.messageHandlers.campusPass;
                    \(observer)
                }
                """
            scripts.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        let browser = WKWebView(frame: .zero, configuration: config)
        browser.navigationDelegate = context.coordinator
        browser.load(URLRequest(url: Portal.eCard))
        return browser
    }

    func updateUIView(_ view: WKWebView, context: Context) {}

    static func dismantleUIView(_ browser: WKWebView, coordinator: Coordinator) {
        coordinator.pairing?.cancel()
        browser.configuration.userContentController.removeScriptMessageHandler(forName: "campusPass")
        browser.navigationDelegate = nil
        browser.stopLoading()
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        let page: PortalPage
        var pairing: Task<Void, Never>?

        init(_ page: PortalPage) { self.page = page }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard action.targetFrame?.isMainFrame != false else { return decisionHandler(.allow) }
            let hosts = [Portal.host, Portal.identity, Portal.adfs, "idportal.polyu.edu.hk"]
            guard let url = action.request.url, url.scheme == "https", let host = url.host,
                  hosts.contains(host), url.port == nil || url.port == 443, url.user == nil else {
                page.error = "Choose Alumni NetID to sign in."
                return decisionHandler(.cancel)
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                     withError error: Error) {
            if (error as NSError).code != NSURLErrorCancelled {
                page.error = "Couldn’t load the portal. Check your connection."
            }
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            let origin = message.frameInfo.securityOrigin
            guard !page.busy, message.frameInfo.isMainFrame, origin.protocol == "https",
                  origin.host == Portal.host, origin.port == 0 || origin.port == 443,
                  let browser = message.webView, browser.url?.host == Portal.host,
                  let body = message.body as? String, body.utf8.count <= 4096,
                  let pass = try? JSONDecoder().decode(CampusPass.self, from: Data(body.utf8)) else { return }
            guard pass.valid() else {
                page.error = "The portal didn’t return a code for today."
                return
            }
            page.busy = true
            page.error = nil
            pairing = Task {
                defer { page.busy = false }
                do {
                    let cookies = await browser.configuration.websiteDataStore.httpCookieStore.allCookies()
                    let client = Portal(cookies: cookies.compactMap(PortalCookie.init))
                    let account = try await client.account()
                    try Task.checkCancellation()
                    let store = CardStore()
                    let previous = try store.read()
                    var card = Card(account: account, pass: pass, cookies: client.savedCookies)
                    if previous?.account == account && previous?.pass.alumniId == pass.alumniId {
                        card.login = previous?.login
                    }
                    try store.write(card, replacing: previous)
                    page.connected()
                } catch CardError.keychain {
                    page.error = "Couldn’t save your eCard to Keychain."
                } catch {
                    if !Task.isCancelled { page.error = "Couldn’t confirm this eCard. Sign in again." }
                }
            }
        }
    }
}
