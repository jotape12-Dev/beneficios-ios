import Foundation

public enum PurchaseAttemptError: Error, Equatable, Sendable {
    /// Já existe um envio em voo; o segundo `submit` é IGNORADO (nenhuma segunda requisição).
    case alreadyInFlight
}

/// Gerencia a chave de idempotência (`Idempotency-Key`) de uma tentativa de compra.
///
/// - A chave (UUID minúsculo) é reutilizada em reenvios do mesmo pedido (mesma carteira e valor)
///   após resultado incerto: 503, rede/timeout, 500/502/504 e resposta ilegível.
/// - Nova chave após: 2xx, mudança de carteira/valor, ou erro definitivo
///   (400/401/403/404/409/422) seguido de nova ação do usuário.
/// - Reentrância: `submit` enquanto outro está em voo lança `.alreadyInFlight` sem chamar a API.
/// - `reset()` (logout, 401) limpa a chave; o envio em voo não é cancelado, mas seu resultado
///   não ressuscita nem apaga a chave de um envio posterior (controle por geração).
public final class PurchaseAttempt: @unchecked Sendable {
    private struct RequestKey: Equatable {
        let carteiraId: UUID
        let valorCentavos: Int64
    }

    private let lock = NSLock()
    private let keyGenerator: @Sendable () -> String
    private var activeKey: String?
    private var activeRequest: RequestKey?
    private var inFlight = false
    private var generation = 0

    public init(keyGenerator: @escaping @Sendable () -> String = { UUID().uuidString.lowercased() }) {
        self.keyGenerator = keyGenerator
    }

    public var currentIdempotencyKey: String? {
        lock.withLock { activeKey }
    }

    public var isInFlight: Bool {
        lock.withLock { inFlight }
    }

    public func reset() {
        lock.withLock {
            activeKey = nil
            activeRequest = nil
            generation += 1
        }
    }

    public func submit(
        carteiraId: UUID,
        valorCentavos: Int64,
        using api: BeneficiosAPI
    ) async throws -> PurchaseReceipt {
        let request = RequestKey(carteiraId: carteiraId, valorCentavos: valorCentavos)
        let (key, gen): (String, Int) = try lock.withLock {
            if inFlight { throw PurchaseAttemptError.alreadyInFlight }
            inFlight = true
            if let existing = activeKey, activeRequest == request {
                return (existing, generation)
            }
            let newKey = keyGenerator()
            activeKey = newKey
            activeRequest = request
            return (newKey, generation)
        }

        do {
            let receipt = try await api.purchase(
                carteiraId: carteiraId,
                valorCentavos: valorCentavos,
                idempotencyKey: key
            )
            finish(generation: gen, reset: true)
            return receipt
        } catch {
            let definitive = (error as? APIError).map(Self.isDefinitive) ?? false
            finish(generation: gen, reset: definitive)
            throw error
        }
    }

    private func finish(generation gen: Int, reset: Bool) {
        lock.withLock {
            inFlight = false
            if reset && generation == gen {
                activeKey = nil
                activeRequest = nil
            }
        }
    }

    static func isDefinitive(_ error: APIError) -> Bool {
        switch error {
        case .lockTimeout, .network, .server, .decoding:
            return false
        case .invalidCredentials, .sessionExpired, .forbidden, .notFound, .validation, .unprocessable, .conflict:
            return true
        }
    }
}
