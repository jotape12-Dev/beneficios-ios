import Foundation

/// Cliente HTTP oficial contra a API de benefícios.
/// Implementação completa entregue na Fase B.
public final class URLSessionBeneficiosAPI: BeneficiosAPI, @unchecked Sendable {
    public let baseURL: URL
    private let session: URLSession
    private let tokenProvider: @Sendable () -> String?

    public init(
        baseURL: URL,
        session: URLSession = .shared,
        tokenProvider: @escaping @Sendable () -> String? = { nil }
    ) {
        self.baseURL = baseURL
        self.session = session
        self.tokenProvider = tokenProvider
    }

    public func login(username: String, password: String) async throws -> Session {
        throw APIError.server(501)
    }

    public func balances() async throws -> [WalletBalance] {
        throw APIError.server(501)
    }

    public func statement(page: Int, size: Int) async throws -> StatementPage {
        throw APIError.server(501)
    }

    public func credit(carteiraId: UUID, valorCentavos: Int64) async throws -> CreditReceipt {
        throw APIError.server(501)
    }

    public func purchase(carteiraId: UUID, valorCentavos: Int64, idempotencyKey: String) async throws -> PurchaseReceipt {
        throw APIError.server(501)
    }

    public func reverse(compraId: Int64) async throws -> ReversalReceipt {
        throw APIError.server(501)
    }
}
