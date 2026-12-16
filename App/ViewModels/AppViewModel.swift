import Foundation
import Observation
import BeneficiosCore

@MainActor
@Observable
final class AppViewModel {
    private let sessionStore: any SessionStore
    private let nowProvider: () -> Date
    private let expirationMarginSeconds: TimeInterval
    private let defaults: UserDefaults
    /// Fonte de verdade do token em runtime (refresh rotativo). nil = comportamento sem refresh (testes legados).
    private let sessionManager: SessionManager?
    static let purgePendingKey = "session.purgePending"

    private(set) var session: Session?
    /// Hooks de limpeza em logout/401 (ex.: PurchaseAttempt.reset()).
    var onSessionEnded: (() -> Void)?
    var sessionNotice: String?

    init(
        sessionStore: any SessionStore,
        nowProvider: @escaping () -> Date = Date.init,
        expirationMarginSeconds: TimeInterval = 30,
        defaults: UserDefaults = .standard,
        sessionManager: SessionManager? = nil
    ) {
        self.defaults = defaults
        self.sessionManager = sessionManager
        self.sessionStore = sessionStore
        self.nowProvider = nowProvider
        self.expirationMarginSeconds = expirationMarginSeconds
        restoreSession()
    }

    /// V2: marca persistente (sem dado sensível) de que o token pode ter ficado no Keychain.
    var purgePending: Bool { defaults.bool(forKey: Self.purgePendingKey) }

    func restoreSession() {
        restoreFromStore()
        // O manager carregou o store antes desta decisão: alinha a memória dele com o resultado.
        if let session { sessionManager?.adopt(session) } else { sessionManager?.discard() }
    }

    private func restoreFromStore() {
        if purgePending {
            if sessionStore.clear() {
                defaults.removeObject(forKey: Self.purgePendingKey)
                session = nil
                sessionNotice = nil
            } else {
                // Ainda não foi possível apagar: NÃO restaura a sessão, mesmo com token válido.
                session = nil
                sessionNotice = Self.clearFailedNotice
            }
            return
        }
        guard let stored = sessionStore.load() else {
            session = nil
            return
        }

        if isDead(stored) {
            let cleared = clearStore()
            session = nil
            sessionNotice = cleared ? Self.expiredNotice : Self.clearFailedNotice
        } else {
            session = stored
            sessionNotice = nil
        }
    }

    func didLogin(session: Session) {
        // O novo token sobrescreve o antigo (save = update/delete+add): a marca deixa de valer.
        defaults.removeObject(forKey: Self.purgePendingKey)
        self.session = session
        self.sessionNotice = nil
        sessionManager?.adopt(session)
    }

    /// U2: ignora o 401 de uma requisição iniciada por OUTRA sessão (logout+login rápido).
    func handleSessionExpired(from origin: Session) {
        guard let current = session,
              current.userId == origin.userId, current.accessToken == origin.accessToken else { return }
        handleSessionExpired()
    }

    func handleSessionExpired() {
        sessionManager?.discard()
        let cleared = clearStore()
        session = nil
        sessionNotice = cleared ? Self.expiredNotice : Self.clearFailedNotice
        onSessionEnded?()
    }

    func logout() {
        sessionManager?.discard()
        let cleared = clearStore()
        session = nil
        sessionNotice = cleared ? nil : Self.clearFailedNotice
        onSessionEnded?()
    }

    func validateActiveSession() -> Bool {
        guard let shown = session else { return false }
        // Com refresh, o token vigente está no manager; se ele encerrou a sessão (refresh rejeitado), volta ao login.
        let current: Session
        if let sessionManager {
            guard let managed = sessionManager.currentSession else { handleSessionExpired(); return false }
            current = managed
        } else {
            current = shown
        }
        if isDead(current) {
            handleSessionExpired()
            return false
        }
        return true
    }

    static let expiredNotice = "Sua sessão expirou. Faça login novamente."
    static let clearFailedNotice = "Não foi possível apagar a sessão deste aparelho. Você foi desconectado; o acesso será removido assim que possível."

    /// V2: tenta apagar; se falhar, tenta mais uma vez; se falhar de novo, grava a marca persistente
    /// ANTES de o chamador zerar a memória. O estado em memória é zerado de qualquer forma.
    private func clearStore() -> Bool {
        if sessionStore.clear() || sessionStore.clear() { return true }
        defaults.set(true, forKey: Self.purgePendingKey)
        return false
    }

    /// Morta = access token expirado e, quando há refresh em runtime, sem refresh utilizável.
    private func isDead(_ session: Session) -> Bool {
        let now = nowProvider()
        guard session.isExpired(at: now, margin: expirationMarginSeconds) else { return false }
        guard sessionManager != nil else { return true }
        return !session.canRefresh(at: now, margin: expirationMarginSeconds)
    }
}
