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
            let cleared = clearStore()
            session = nil
            sessionNotice = cleared ? Self.expiredNotice : Self.clearFailedNotice
        } else {
            session = stored
            sessionNotice = nil
        }
    }

    func didLogin(session: Session) {
        self.session = session
        self.sessionNotice = nil
    }

    /// U2: ignora o 401 de uma requisição iniciada por OUTRA sessão (logout+login rápido).
    func handleSessionExpired(from origin: Session) {
        guard let current = session,
              current.userId == origin.userId, current.accessToken == origin.accessToken else { return }
        handleSessionExpired()
    }

    func handleSessionExpired() {
        let cleared = clearStore()
        session = nil
        sessionNotice = cleared ? Self.expiredNotice : Self.clearFailedNotice
        onSessionEnded?()
    }

    func logout() {
        let cleared = clearStore()
        session = nil
        sessionNotice = cleared ? nil : Self.clearFailedNotice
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

    static let expiredNotice = "Sua sessão expirou. Faça login novamente."
    static let clearFailedNotice = "Não foi possível apagar a sessão deste aparelho. Feche o app e entre de novo."

    /// V2: tenta apagar; se falhar, tenta mais uma vez. O estado em memória é zerado de qualquer forma.
    private func clearStore() -> Bool {
        if sessionStore.clear() { return true }
        return sessionStore.clear()
    }

    private func isExpired(_ session: Session) -> Bool {
        session.isExpired(at: nowProvider(), margin: expirationMarginSeconds)
    }
}
