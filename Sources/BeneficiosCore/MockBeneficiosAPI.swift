import Foundation

/// API programável para testes de ViewModel e previews. Respostas em fila (FIFO).
/// Fila vazia => `MockBeneficiosAPIError.emptyQueue` (falha explícita, nunca `.decoding`).
/// `purchaseGate` permite suspender `purchase` para testar reentrância.
public enum MockBeneficiosAPIError: Error, Equatable, Sendable {
    case emptyQueue(String)
}

public final class MockBeneficiosAPI: BeneficiosAPI, SessionAPI, PurchaseConfirmationAPI, AttemptsAPI, SalesAPI, @unchecked Sendable {
    public struct StatementCall: Equatable, Sendable {
        public let page: Int
        public let size: Int
    }

    public struct CreditCall: Equatable, Sendable {
        public let carteiraId: UUID
        public let valorCentavos: Int64
        public let idempotencyKey: String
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
    private var purchaseQueue: [Result<PurchaseResult, Error>] = []
    private var reverseQueue: [Result<ReversalReceipt, Error>] = []
    private var refreshQueue: [Result<Session, Error>] = []
    private var logoutQueue: [Result<Void, Error>] = []
    private var confirmationsQueue: [Result<[PendingConfirmation], Error>] = []
    private var confirmQueue: [Result<PurchaseReceipt, Error>] = []
    private var attemptsQueue: [Result<AttemptPage, Error>] = []
    private var attemptQueue: [Result<AttemptDetail, Error>] = []
    private var salesQueue: [Result<SalesPage, Error>] = []
    private var _sales: [StatementCall] = []
    private var salesGate: (@Sendable () async -> Void)?
    private var reverseGate: (@Sendable () async -> Void)?
    private var _refreshTokens: [String] = []
    private var _logouts = 0
    private var _confirms: [UUID] = []
    private var _attemptQueries: [AttemptQuery] = []
    private var _attemptIds: [UUID] = []
    private var refreshGate: (@Sendable () async -> Void)?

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
    /// Atalho compatível: um recibo vira `.approved` (201).
    public func enqueuePurchase(_ r: Result<PurchaseReceipt, Error>) {
        lock.withLock { purchaseQueue.append(r.map { .approved($0) }) }
    }
    public func enqueuePurchaseResult(_ r: Result<PurchaseResult, Error>) { lock.withLock { purchaseQueue.append(r) } }
    public func enqueueRefresh(_ r: Result<Session, Error>) { lock.withLock { refreshQueue.append(r) } }
    public func enqueueLogout(_ r: Result<Void, Error>) { lock.withLock { logoutQueue.append(r) } }
    public func enqueueConfirmations(_ r: Result<[PendingConfirmation], Error>) { lock.withLock { confirmationsQueue.append(r) } }
    public func enqueueConfirm(_ r: Result<PurchaseReceipt, Error>) { lock.withLock { confirmQueue.append(r) } }
    public func enqueueAttempts(_ r: Result<AttemptPage, Error>) { lock.withLock { attemptsQueue.append(r) } }
    public func enqueueAttempt(_ r: Result<AttemptDetail, Error>) { lock.withLock { attemptQueue.append(r) } }
    /// Closure aguardada DENTRO de `refresh` (testes de single-flight).
    public func setRefreshGate(_ gate: (@Sendable () async -> Void)?) { lock.withLock { refreshGate = gate } }
    public func enqueueReverse(_ r: Result<ReversalReceipt, Error>) { lock.withLock { reverseQueue.append(r) } }

    /// Closure aguardada DENTRO de `purchase`, após registrar a chamada e antes de responder.
    public func setPurchaseGate(_ gate: (@Sendable () async -> Void)?) { lock.withLock { self.gate = gate } }

    public func enqueueSales(_ r: Result<SalesPage, Error>) { lock.withLock { salesQueue.append(r) } }
    /// Closures aguardadas DENTRO de `sales` e `reverse`, após registrar a chamada.
    public func setSalesGate(_ gate: (@Sendable () async -> Void)?) { lock.withLock { salesGate = gate } }
    public func setReverseGate(_ gate: (@Sendable () async -> Void)?) { lock.withLock { reverseGate = gate } }

    // MARK: Registro (a senha NUNCA é gravada)
    public var recordedLoginUsernames: [String] { lock.withLock { _usernames } }
    public var balancesCallCount: Int { lock.withLock { _balancesCalls } }
    public var recordedStatements: [StatementCall] { lock.withLock { _statements } }
    public var recordedCredits: [CreditCall] { lock.withLock { _credits } }
    public var recordedPurchases: [PurchaseCall] { lock.withLock { _purchases } }
    public var recordedSales: [StatementCall] { lock.withLock { _sales } }
    public var recordedReversals: [Int64] { lock.withLock { _reversals } }
    /// Quantidade de chamadas de refresh (o valor do token não é exposto além da contagem e igualdade).
    public var recordedRefreshTokens: [String] { lock.withLock { _refreshTokens } }
    public var logoutCallCount: Int { lock.withLock { _logouts } }
    public var recordedConfirmations: [UUID] { lock.withLock { _confirms } }
    public var recordedAttemptQueries: [AttemptQuery] { lock.withLock { _attemptQueries } }
    public var recordedAttemptIds: [UUID] { lock.withLock { _attemptIds } }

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

    public func credit(carteiraId: UUID, valorCentavos: Int64, idempotencyKey: String) async throws -> CreditReceipt {
        try lock.withLock {
            _credits.append(.init(carteiraId: carteiraId, valorCentavos: valorCentavos, idempotencyKey: idempotencyKey))
            return pop("credit", \.creditQueue)
        }.get()
    }

    public func purchase(carteiraId: UUID, valorCentavos: Int64, idempotencyKey: String) async throws -> PurchaseResult {
        let (result, currentGate): (Result<PurchaseResult, Error>, (@Sendable () async -> Void)?) = lock.withLock {
            _purchases.append(.init(carteiraId: carteiraId, valorCentavos: valorCentavos, idempotencyKey: idempotencyKey))
            return (pop("purchase", \.purchaseQueue), gate)
        }
        if let currentGate { await currentGate() }
        return try result.get()
    }

    public func reverse(compraId: Int64) async throws -> ReversalReceipt {
        let (result, currentGate): (Result<ReversalReceipt, Error>, (@Sendable () async -> Void)?) = lock.withLock {
            _reversals.append(compraId)
            return (pop("reverse", \.reverseQueue), reverseGate)
        }
        if let currentGate { await currentGate() }
        return try result.get()
    }

    public func sales(page: Int, size: Int) async throws -> SalesPage {
        let (result, currentGate): (Result<SalesPage, Error>, (@Sendable () async -> Void)?) = lock.withLock {
            _sales.append(.init(page: page, size: size))
            return (pop("sales", \.salesQueue), salesGate)
        }
        if let currentGate { await currentGate() }
        return try result.get()
    }

    public func refresh(refreshToken: String) async throws -> Session {
        let (result, currentGate): (Result<Session, Error>, (@Sendable () async -> Void)?) = lock.withLock {
            _refreshTokens.append(refreshToken)
            return (pop("refresh", \.refreshQueue), refreshGate)
        }
        if let currentGate { await currentGate() }
        return try result.get()
    }

    public func logout(refreshToken: String) async throws {
        try lock.withLock { _logouts += 1; return pop("logout", \.logoutQueue) }.get()
    }

    public func confirmations() async throws -> [PendingConfirmation] {
        try lock.withLock { pop("confirmations", \.confirmationsQueue) }.get()
    }

    public func confirmPurchase(pendingId: UUID, code: String) async throws -> PurchaseReceipt {
        try lock.withLock { _confirms.append(pendingId); return pop("confirm", \.confirmQueue) }.get()
    }

    public func attempts(_ query: AttemptQuery) async throws -> AttemptPage {
        try lock.withLock { _attemptQueries.append(query); return pop("attempts", \.attemptsQueue) }.get()
    }

    public func attempt(id: UUID) async throws -> AttemptDetail {
        try lock.withLock { _attemptIds.append(id); return pop("attempt", \.attemptQueue) }.get()
    }
}
