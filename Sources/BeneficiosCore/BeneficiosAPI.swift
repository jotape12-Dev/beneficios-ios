import Foundation

public protocol BeneficiosAPI: Sendable {
    func login(username: String, password: String) async throws -> Session
    func balances() async throws -> [WalletBalance]
    func statement(page: Int, size: Int) async throws -> StatementPage
    func credit(carteiraId: UUID, valorCentavos: Int64) async throws -> CreditReceipt
    func purchase(carteiraId: UUID, valorCentavos: Int64, idempotencyKey: String) async throws -> PurchaseReceipt
    func reverse(compraId: Int64) async throws -> ReversalReceipt
}
