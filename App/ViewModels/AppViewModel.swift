import Foundation
import Observation
import BeneficiosCore

@MainActor
@Observable
final class AppViewModel {
    private let sessionStore: any SessionStore
    private let nowProvider: () -> Date
    private let expirationMarginSeconds: TimeInterval

    private(set) var session: Session?
    /// Hooks de limpeza em logout/401 (ex.: PurchaseAttempt.reset()).
    var onSessionEnded: (() -> Void)?
    var sessionNotice: String?

    init(
        sessionStore: any SessionStore,
        nowProvider: @escaping () -> Date = Date.init,
        expirationMarginSeconds: TimeInterval = 30
    ) {
        self.sessionStore = sessionStore
        self.nowProvider = nowProvider
        self.expirationMarginSeconds = expirationMarginSeconds
        restoreSession()
    }

    func restoreSession() {
        guard let stored = sessionStore.load() else {
            session = nil
            return
        }

        if isExpired(stored) {
            sessionStore.clear()
            session = nil
            sessionNotice = "Sua sessão expirou. Faça login novamente."
        } else {
            session = stored
            sessionNotice = nil
        }
    }

    func didLogin(session: Session) {
        self.session = session
        self.sessionNotice = nil
    }

    func handleSessionExpired() {
        sessionStore.clear()
        session = nil
        sessionNotice = "Sua sessão expirou. Faça login novamente."
        onSessionEnded?()
    }

    func logout() {
        sessionStore.clear()
        session = nil
        sessionNotice = nil
        onSessionEnded?()
    }

    func validateActiveSession() -> Bool {
        guard let current = session else { return false }
        if isExpired(current) {
            handleSessionExpired()
            return false
        }
        return true
    }

    private func isExpired(_ session: Session) -> Bool {
        session.expiresAt.timeIntervalSince(nowProvider()) <= expirationMarginSeconds
    }
}
