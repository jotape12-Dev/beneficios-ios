import Foundation

public protocol BeneficiosAPI: Sendable {
    func login(username: String, password: String) async throws -> Session
    func balances() async throws -> [WalletBalance]
    func statement(page: Int, size: Int) async throws -> StatementPage
    /// Repetir a mesma chave com a mesma carteira e o mesmo valor devolve o recibo original, sem novo crédito.
    func credit(carteiraId: UUID, valorCentavos: Int64, idempotencyKey: String) async throws -> CreditReceipt
    /// `201` => `.approved` (débito); `202` => `.pending` (aguarda OTP, SEM débito).
    func purchase(carteiraId: UUID, valorCentavos: Int64, idempotencyKey: String) async throws -> PurchaseResult
    func reverse(compraId: Int64) async throws -> ReversalReceipt
}

/// Renovação e encerramento de sessão (`/auth/refresh`, `/auth/logout`). Rotas públicas: não enviam Bearer.
public protocol SessionAPI: Sendable {
    /// Rotação: devolve par NOVO; o refresh antigo deixa de valer (reapresentá-lo revoga a família).
    func refresh(refreshToken: String) async throws -> Session
    func logout(refreshToken: String) async throws
}

/// Fluxo oficial de confirmação de compra pendente (OTP).
public protocol PurchaseConfirmationAPI: Sendable {
    /// COLABORADOR: pendências não expiradas COM o código. Nunca repassar ao assistente/diagnóstico.
    func confirmations() async throws -> [PendingConfirmation]
    /// ESTABELECIMENTO: erros distintos `.confirmationCodeInvalid` (401 do domínio), `.confirmationExpired` (409),
    /// `.confirmationExhausted` (423), `.unprocessable` (422 saldo insuficiente, não consome tentativa).
    func confirmPurchase(pendingId: UUID, code: String) async throws -> PurchaseReceipt
}

/// Tentativas de compra do PRÓPRIO colaborador (somente leitura).
public protocol AttemptsAPI: Sendable {
    func attempts(_ query: AttemptQuery) async throws -> AttemptPage
    /// Ausente ou alheia => `.notFound` (o servidor não distingue os dois casos).
    func attempt(id: UUID) async throws -> AttemptDetail
}
