import Foundation

/// API programável para testes de ViewModel e previews. Respostas em fila (FIFO).
/// Fila vazia => `MockBeneficiosAPIError.emptyQueue` (falha explícita, nunca `.decoding`).
/// `purchaseGate` permite suspender `purchase` para testar reentrância.
public enum MockBeneficiosAPIError: Error, Equatable, Sendable {
    case emptyQueue(String)
}

public final class MockBeneficiosAPI: BeneficiosAPI, @unchecked Sendable {
    public struct StatementCall: Equatable, Sendable {
        public let page: Int
        public let size: Int
    }

    public struct CreditCall: Equatable, Sendable {
        public let carteiraId: UUID
        public let valorCentavos: Int64
    }

    public struct PurchaseCall: Equatable, Sendable {
        public let carteiraId: UUID
        public let valorCentavos: Int64
        public let idempotencyKey: String
    }

    private let lock = NSLock()
    private var loginQueue: [Result<Session, Error>] = []
    private var balancesQueue: [Result<[WalletBalance], Error>] = []
    private var statementQueue: [Result<StatementPage, Error>] = []
    private var creditQueue: [Result<CreditReceipt, Error>] = []
    private var purchaseQueue: [Result<PurchaseReceipt, Error>] = []
    private var reverseQueue: [Result<ReversalReceipt, Error>] = []

    private var _usernames: [String] = []
    private var _balancesCalls = 0
    private var _statements: [StatementCall] = []
    private var _credits: [CreditCall] = []
    private var _purchases: [PurchaseCall] = []
    private var _reversals: [Int64] = []
    private var gate: (@Sendable () async -> Void)?

    public init() {}

    // MARK: Programação
    public func enqueueLogin(_ r: Result<Session, Error>) { lock.withLock { loginQueue.append(r) } }
    public func enqueueBalances(_ r: Result<[WalletBalance], Error>) { lock.withLock { balancesQueue.append(r) } }
    public func enqueueStatement(_ r: Result<StatementPage, Error>) { lock.withLock { statementQueue.append(r) } }
    public func enqueueCredit(_ r: Result<CreditReceipt, Error>) { lock.withLock { creditQueue.append(r) } }
    public func enqueuePurchase(_ r: Result<PurchaseReceipt, Error>) { lock.withLock { purchaseQueue.append(r) } }
    public func enqueueReverse(_ r: Result<ReversalReceipt, Error>) { lock.withLock { reverseQueue.append(r) } }

    /// Closure aguardada DENTRO de `purchase`, após registrar a chamada e antes de responder.
    public func setPurchaseGate(_ gate: (@Sendable () async -> Void)?) { lock.withLock { self.gate = gate } }

    // MARK: Registro (a senha NUNCA é gravada)
    public var recordedLoginUsernames: [String] { lock.withLock { _usernames } }
    public var balancesCallCount: Int { lock.withLock { _balancesCalls } }
    public var recordedStatements: [StatementCall] { lock.withLock { _statements } }
    public var recordedCredits: [CreditCall] { lock.withLock { _credits } }
    public var recordedPurchases: [PurchaseCall] { lock.withLock { _purchases } }
    public var recordedReversals: [Int64] { lock.withLock { _reversals } }

    private func pop<T>(_ name: String, _ keyPath: ReferenceWritableKeyPath<MockBeneficiosAPI, [Result<T, Error>]>) -> Result<T, Error> {
        guard !self[keyPath: keyPath].isEmpty else { return .failure(MockBeneficiosAPIError.emptyQueue(name)) }
        return self[keyPath: keyPath].removeFirst()
    }

    public func login(username: String, password: String) async throws -> Session {
        try lock.withLock { _usernames.append(username); return pop("login", \.loginQueue) }.get()
    }

    public func balances() async throws -> [WalletBalance] {
        try lock.withLock { _balancesCalls += 1; return pop("balances", \.balancesQueue) }.get()
    }

    public func statement(page: Int, size: Int) async throws -> StatementPage {
        try lock.withLock { _statements.append(.init(page: page, size: size)); return pop("statement", \.statementQueue) }.get()
    }

    public func credit(carteiraId: UUID, valorCentavos: Int64) async throws -> CreditReceipt {
        try lock.withLock {
            _credits.append(.init(carteiraId: carteiraId, valorCentavos: valorCentavos))
            return pop("credit", \.creditQueue)
        }.get()
    }

    public func purchase(carteiraId: UUID, valorCentavos: Int64, idempotencyKey: String) async throws -> PurchaseReceipt {
        let (result, currentGate): (Result<PurchaseReceipt, Error>, (@Sendable () async -> Void)?) = lock.withLock {
            _purchases.append(.init(carteiraId: carteiraId, valorCentavos: valorCentavos, idempotencyKey: idempotencyKey))
            return (pop("purchase", \.purchaseQueue), gate)
        }
        if let currentGate { await currentGate() }
        return try result.get()
    }

    public func reverse(compraId: Int64) async throws -> ReversalReceipt {
        try lock.withLock { _reversals.append(compraId); return pop("reverse", \.reverseQueue) }.get()
    }
}
