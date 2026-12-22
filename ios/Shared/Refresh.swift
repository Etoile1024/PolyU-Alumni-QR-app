import Foundation

struct Refresh {
    var store = CardStore()
    var makePortal: ([PortalCookie]) -> Portal = { Portal(cookies: $0) }

    func run(force: Bool = false) async throws -> Card? {
        guard var card = try store.read() else { return nil }
        if card.needsSignIn || card.refreshing || (!force && card.pass.valid()) { return card }

        // Reserve a short window across processes. A terminated extension cannot block tomorrow.
        card.busyUntil = Date().addingTimeInterval(90)
        card = try store.write(card, replacing: card)
        var portal = makePortal(card.cookies)
        do {
            do {
                card.pass = try await portal.fetch(card)
            } catch CardError.expired {
                guard let login = card.login else { throw CardError.verify }
                portal = makePortal([])
                try await portal.signIn(login) {
                    // Persist the pause before sending a password. A rejection, cancellation
                    // or interrupted login must never cause another password attempt.
                    card.needsSignIn = true
                    card = try store.write(card, replacing: card)
                }
                guard try await portal.account() == card.account else { throw CardError.verify }
                card.cookies = portal.savedCookies
                card.needsSignIn = false
                card = try store.write(card, replacing: card)
                card.pass = try await portal.requestCode(for: card)
            }
            card.cookies = portal.savedCookies
        } catch CardError.changed {
            throw CardError.changed
        } catch CardError.verify, CardError.expired {
            card.needsSignIn = true
        } catch {
            card.busyUntil = nil
            try store.write(card, replacing: card)
            throw error
        }
        card.busyUntil = nil
        return try store.write(card, replacing: card)
    }
}
