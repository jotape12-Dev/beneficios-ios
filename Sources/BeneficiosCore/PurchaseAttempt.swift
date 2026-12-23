import Foundation

public enum PurchaseAttemptError: Error, Equatable, Sendable {
    /// Já existe um envio em voo; o segundo `submit` é IGNORADO (nenhuma segunda requisição).
    case alreadyInFlight
    /// `reset()` (logout/401) ocorreu durante o envio: o resultado deste envio antigo foi DESCARTADO
    /// (não altera chave nem estado de um envio novo).
    case superseded
}

// NO-OP PARA A UI: `.alreadyInFlight` e `.superseded` NÃO exibem mensagem de erro e NÃO chamam reset().
// Observação honesta: no `.superseded` a compra pode ter sido efetivada no servidor; o app a descarta
// porque a sessão foi encerrada (o histórico da sessão é perdido de qualquer forma).

/// Gerencia a chave de idempotência (`Idempotency-Key`) de uma tentativa de compra.
///
/// - A chave (UUID minúsculo) é reutilizada em reenvios do mesmo pedido (mesma carteira e valor)
///   após resultado incerto: 503, rede/timeout, 500/502/504 e resposta ilegível.
/// - `202` (pendente) também é 2xx: a chave é liberada; a confirmação usa o `compraPendenteId`, não a chave.
/// - Nova chave após: 2xx, mudança de carteira/valor, ou erro definitivo
///   (400/401/403/404/409/422) seguido de nova ação do usuário.
/// - Reentrância: `submit` enquanto outro está em voo lança `.alreadyInFlight` sem chamar a API.
/// - `reset()` (logout, 401) incrementa a geração, zera a chave e LIBERA `inFlight`: um novo `submit`
///   pode começar na hora. O envio antigo não é cancelado, mas ao terminar (geração diferente) seu
///   resultado/erro é descartado e o chamador antigo recebe `PurchaseAttemptError.superseded`.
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
            inFlight = false
            generation += 1
        }
    }

    public func submit(
        carteiraId: UUID,
        valorCentavos: Int64,
        using api: BeneficiosAPI
    ) async throws -> PurchaseResult {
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
            let result = try await api.purchase(
                carteiraId: carteiraId,
                valorCentavos: valorCentavos,
                idempotencyKey: key
            )
            if !finish(generation: gen, reset: true) { throw PurchaseAttemptError.superseded }
            return result
        } catch let error as PurchaseAttemptError {
            throw error
        } catch {
            let definitive = (error as? APIError).map(Self.isDefinitive) ?? false
            if !finish(generation: gen, reset: definitive) { throw PurchaseAttemptError.superseded }
            throw error
        }
    }

    /// Devolve false se a geração mudou (envio antigo): não toca em nada.
    private func finish(generation gen: Int, reset: Bool) -> Bool {
        lock.withLock {
            guard generation == gen else { return false }
            inFlight = false
            if reset {
                activeKey = nil
                activeRequest = nil
            }
            return true
        }
    }

    static func isDefinitive(_ error: APIError) -> Bool {
        switch error {
        case .lockTimeout, .network, .server, .decoding:
            return false
        case .invalidCredentials, .sessionExpired, .forbidden, .notFound, .validation, .unprocessable, .conflict,
             .confirmationCodeInvalid, .confirmationUnauthorized, .reversalUnauthorized, .confirmationExpired, .confirmationExhausted:
            return true
        }
    }
}
