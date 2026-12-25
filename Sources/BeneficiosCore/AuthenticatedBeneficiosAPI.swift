import Foundation

/// Todas as rotas autenticadas usam renovação preventiva. Somente as rotas que permitem repetição
/// usam o retry de `SessionManager.perform`. O cliente base deve ler o token de
/// `SessionManager.accessToken` no `tokenProvider`, para a repetição sair com o token renovado.
///
/// - `login` passa direto (não há sessão a renovar).
/// - `purchase` e `credit` repetidos após 401 reutilizam a MESMA Idempotency-Key: o 401 do filtro acontece antes do domínio,
///   então nada foi processado; se tiver sido, o servidor devolve o replay.
/// - `reverse` é enviado no máximo uma vez por chamada: após 401 renova a sessão, mas não repete.
/// - Erros que não são `sessionExpired` (inclusive OTP incorreto) passam sem renovar.
public final class AuthenticatedBeneficiosAPI: BeneficiosAPI, PurchaseConfirmationAPI, AttemptsAPI, SalesAPI, @unchecked Sendable {
    public typealias Base = BeneficiosAPI & PurchaseConfirmationAPI & AttemptsAPI & SalesAPI

    private let base: any Base
    public let sessions: SessionManager

    public init(base: any Base, sessions: SessionManager) {
        self.base = base
        self.sessions = sessions
    }

    public func login(username: String, password: String) async throws -> Session {
        try await base.login(username: username, password: password)
    }

    public func balances() async throws -> [WalletBalance] {
        try await sessions.perform { try await self.base.balances() }
    }

    public func statement(page: Int, size: Int) async throws -> StatementPage {
        try await sessions.perform { try await self.base.statement(page: page, size: size) }
    }

    public func credit(carteiraId: UUID, valorCentavos: Int64, idempotencyKey: String) async throws -> CreditReceipt {
        try await sessions.perform {
            try await self.base.credit(carteiraId: carteiraId, valorCentavos: valorCentavos, idempotencyKey: idempotencyKey)
        }
    }

    public func purchase(carteiraId: UUID, valorCentavos: Int64, idempotencyKey: String) async throws -> PurchaseResult {
        try await sessions.perform {
            try await self.base.purchase(carteiraId: carteiraId, valorCentavos: valorCentavos, idempotencyKey: idempotencyKey)
        }
    }

    public func reverse(compraId: Int64) async throws -> ReversalReceipt {
        try await sessions.performOnce(renewingWith: APIError.reversalUnauthorized) { try await self.base.reverse(compraId: compraId) }
    }

    public func sales(page: Int, size: Int) async throws -> SalesPage {
        try await sessions.perform { try await self.base.sales(page: page, size: size) }
    }

    public func confirmations() async throws -> [PendingConfirmation] {
        try await sessions.perform { try await self.base.confirmations() }
    }

    public func confirmPurchase(pendingId: UUID, code: String) async throws -> PurchaseReceipt {
        try await sessions.performOnce {
            do {
                return try await self.base.confirmPurchase(pendingId: pendingId, code: code)
            } catch APIError.sessionExpired {
                // Um 401 do POST também pode ser erro de código com texto diferente.
                // A rejeição do refresh preventivo ocorre fora deste bloco e encerra a sessão.
                throw APIError.confirmationUnauthorized
            }
        }
    }

    public func attempts(_ query: AttemptQuery) async throws -> AttemptPage {
        try await sessions.perform { try await self.base.attempts(query) }
    }

    public func attempt(id: UUID) async throws -> AttemptDetail {
        try await sessions.perform { try await self.base.attempt(id: id) }
    }
}

extension AuthenticatedBeneficiosAPI {
    /// Composição real: cliente de dados com token vindo do `SessionManager` + cliente de auth sem Bearer
    /// (refresh/logout são rotas públicas). Ambos usam sessão efêmera (sem cache em disco).
    public static func live(baseURL: URL, store: SessionStore,
                            session: URLSession = URLSessionBeneficiosAPI.makeSession())
        -> (api: AuthenticatedBeneficiosAPI, auth: any SessionAPI) {
        let auth = URLSessionBeneficiosAPI(baseURL: baseURL, session: session)
        let manager = SessionManager(store: store) { try await auth.refresh(refreshToken: $0) }
        let data = URLSessionBeneficiosAPI(baseURL: baseURL, session: session, tokenProvider: { manager.accessToken })
        return (AuthenticatedBeneficiosAPI(base: data, sessions: manager), auth)
    }
}
