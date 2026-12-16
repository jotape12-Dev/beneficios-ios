import Foundation

// Contrato: benefits-intelligence `contracts/java-attempts.openapi.yaml` (aprovado; Java beneficios-api f73fd24).
// GET /carteiras/me/tentativas e /{attemptId} — somente perfil COLABORADOR, somente leitura, nunca expõe OTP.

/// Enum tolerante: um valor novo do servidor vira `.unrecognized` em vez de quebrar a decodificação
/// da lista inteira. A UI deve tratá-lo como "situação não confirmada" (nunca inferir causa).
public protocol TolerantEnum: RawRepresentable, Codable, Hashable, Sendable where RawValue == String {
    static func unrecognized(_ raw: String) -> Self
}

extension TolerantEnum {
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: raw) ?? .unrecognized(raw)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

public enum AttemptStatus: TolerantEnum {
    case approved, declined, pendingConfirmation, expired, exhausted, reversed
    case unrecognized(String)

    public init?(rawValue: String) {
        switch rawValue {
        case "APPROVED": self = .approved
        case "DECLINED": self = .declined
        case "PENDING_CONFIRMATION": self = .pendingConfirmation
        case "EXPIRED": self = .expired
        case "EXHAUSTED": self = .exhausted
        case "REVERSED": self = .reversed
        default: return nil
        }
    }

    public var rawValue: String {
        switch self {
        case .approved: return "APPROVED"
        case .declined: return "DECLINED"
        case .pendingConfirmation: return "PENDING_CONFIRMATION"
        case .expired: return "EXPIRED"
        case .exhausted: return "EXHAUSTED"
        case .reversed: return "REVERSED"
        case .unrecognized(let raw): return raw
        }
    }
}

public enum AttemptReason: TolerantEnum {
    case insufficientFunds, categoryMismatch, pendingLimitReached
    case confirmationCodeInvalid, confirmationExpired, confirmationAttemptsExhausted
    case unrecognized(String)

    public init?(rawValue: String) {
        switch rawValue {
        case "INSUFFICIENT_FUNDS": self = .insufficientFunds
        case "CATEGORY_MISMATCH": self = .categoryMismatch
        case "PENDING_LIMIT_REACHED": self = .pendingLimitReached
        case "CONFIRMATION_CODE_INVALID": self = .confirmationCodeInvalid
        case "CONFIRMATION_EXPIRED": self = .confirmationExpired
        case "CONFIRMATION_ATTEMPTS_EXHAUSTED": self = .confirmationAttemptsExhausted
        default: return nil
        }
    }

    public var rawValue: String {
        switch self {
        case .insufficientFunds: return "INSUFFICIENT_FUNDS"
        case .categoryMismatch: return "CATEGORY_MISMATCH"
        case .pendingLimitReached: return "PENDING_LIMIT_REACHED"
        case .confirmationCodeInvalid: return "CONFIRMATION_CODE_INVALID"
        case .confirmationExpired: return "CONFIRMATION_EXPIRED"
        case .confirmationAttemptsExhausted: return "CONFIRMATION_ATTEMPTS_EXHAUSTED"
        case .unrecognized(let raw): return raw
        }
    }
}

public enum AttemptEventType: TolerantEnum {
    case decided, pendingCreated, confirmationFailed, confirmationDeclined, confirmed, expired, exhausted, reversed
    case unrecognized(String)

    public init?(rawValue: String) {
        switch rawValue {
        case "DECIDED": self = .decided
        case "PENDING_CREATED": self = .pendingCreated
        case "CONFIRMATION_FAILED": self = .confirmationFailed
        case "CONFIRMATION_DECLINED": self = .confirmationDeclined
        case "CONFIRMED": self = .confirmed
        case "EXPIRED": self = .expired
        case "EXHAUSTED": self = .exhausted
        case "REVERSED": self = .reversed
        default: return nil
        }
    }

    public var rawValue: String {
        switch self {
        case .decided: return "DECIDED"
        case .pendingCreated: return "PENDING_CREATED"
        case .confirmationFailed: return "CONFIRMATION_FAILED"
        case .confirmationDeclined: return "CONFIRMATION_DECLINED"
        case .confirmed: return "CONFIRMED"
        case .expired: return "EXPIRED"
        case .exhausted: return "EXHAUSTED"
        case .reversed: return "REVERSED"
        case .unrecognized(let raw): return raw
        }
    }
}

/// `statusSource`: RECORDED (gravado) ou PROJECTED_EXPIRY (expiração aplicada na leitura pela regra do Java).
public enum AttemptStatusSource: TolerantEnum {
    case recorded, projectedExpiry
    case unrecognized(String)

    public init?(rawValue: String) {
        switch rawValue {
        case "RECORDED": self = .recorded
        case "PROJECTED_EXPIRY": self = .projectedExpiry
        default: return nil
        }
    }

    public var rawValue: String {
        switch self {
        case .recorded: return "RECORDED"
        case .projectedExpiry: return "PROJECTED_EXPIRY"
        case .unrecognized(let raw): return raw
        }
    }
}

public struct AttemptSummary: Codable, Equatable, Identifiable, Sendable {
    public let attemptId: UUID
    public let status: AttemptStatus
    public let reasonCode: AttemptReason?
    public let occurredAt: Date
    public let amountCents: Int64
    public let currency: String
    public let walletCategory: String
    public let acceptedCategory: String
    /// Id opaco do estabelecimento. O Java não tem nome de loja (lacuna D4): a UI não deve inventar um.
    public let merchantId: UUID
    public let version: Int

    public var id: UUID { attemptId }

    public init(attemptId: UUID, status: AttemptStatus, reasonCode: AttemptReason?, occurredAt: Date,
                amountCents: Int64, currency: String, walletCategory: String, acceptedCategory: String,
                merchantId: UUID, version: Int) {
        self.attemptId = attemptId
        self.status = status
        self.reasonCode = reasonCode
        self.occurredAt = occurredAt
        self.amountCents = amountCents
        self.currency = currency
        self.walletCategory = walletCategory
        self.acceptedCategory = acceptedCategory
        self.merchantId = merchantId
        self.version = version
    }
}

public struct AttemptEvent: Codable, Equatable, Identifiable, Sendable {
    public let eventId: UUID
    public let sequence: Int
    public let type: AttemptEventType
    /// Status resultante DESTE evento; pode diferir do status atual da tentativa (decisão a).
    public let status: AttemptStatus
    public let reasonCode: AttemptReason?
    public let occurredAt: Date
    public let recordedAt: Date

    public var id: UUID { eventId }

    public init(eventId: UUID, sequence: Int, type: AttemptEventType, status: AttemptStatus,
                reasonCode: AttemptReason?, occurredAt: Date, recordedAt: Date) {
        self.eventId = eventId
        self.sequence = sequence
        self.type = type
        self.status = status
        self.reasonCode = reasonCode
        self.occurredAt = occurredAt
        self.recordedAt = recordedAt
    }
}

public struct AttemptDetail: Codable, Equatable, Identifiable, Sendable {
    public let attemptId: UUID
    public let status: AttemptStatus
    public let reasonCode: AttemptReason?
    public let occurredAt: Date
    public let amountCents: Int64
    public let currency: String
    public let walletCategory: String
    public let acceptedCategory: String
    public let merchantId: UUID
    public let version: Int
    public let asOf: Date
    public let statusSource: AttemptStatusSource
    public let ruleVersion: String?
    /// Só presente em recusa INSUFFICIENT_FUNDS: saldo da carteira usada no instante da decisão.
    public let availableCentsAtDecision: Int64?
    public let ledgerEntryId: Int64?
    public let reversalLedgerEntryId: Int64?
    public let pendingExpiresAt: Date?
    public let events: [AttemptEvent]

    public var id: UUID { attemptId }

    public init(attemptId: UUID, status: AttemptStatus, reasonCode: AttemptReason?, occurredAt: Date,
                amountCents: Int64, currency: String, walletCategory: String, acceptedCategory: String,
                merchantId: UUID, version: Int, asOf: Date, statusSource: AttemptStatusSource, ruleVersion: String?,
                availableCentsAtDecision: Int64?, ledgerEntryId: Int64?, reversalLedgerEntryId: Int64?,
                pendingExpiresAt: Date?, events: [AttemptEvent]) {
        self.attemptId = attemptId
        self.status = status
        self.reasonCode = reasonCode
        self.occurredAt = occurredAt
        self.amountCents = amountCents
        self.currency = currency
        self.walletCategory = walletCategory
        self.acceptedCategory = acceptedCategory
        self.merchantId = merchantId
        self.version = version
        self.asOf = asOf
        self.statusSource = statusSource
        self.ruleVersion = ruleVersion
        self.availableCentsAtDecision = availableCentsAtDecision
        self.ledgerEntryId = ledgerEntryId
        self.reversalLedgerEntryId = reversalLedgerEntryId
        self.pendingExpiresAt = pendingExpiresAt
        self.events = events
    }

    /// Último evento pela sequência (o servidor já ordena; não confiar cegamente na ordem do array).
    public var lastEvent: AttemptEvent? { events.max { $0.sequence < $1.sequence } }

    /// Motivo efetivo para exibição (D10): na tentativa PENDENTE, o Java devolve `reasonCode` nulo e o
    /// motivo da última falha de confirmação vive no último evento. Nos demais estados, usa `reasonCode`.
    /// Pendente com motivo NÃO é recusa terminal: a compra ainda pode ser confirmada.
    public var effectiveReason: AttemptReason? {
        guard status == .pendingConfirmation else { return reasonCode }
        guard let last = lastEvent, last.type == .confirmationDeclined || last.type == .confirmationFailed else {
            return reasonCode
        }
        return last.reasonCode
    }
}

public struct AttemptPage: Codable, Equatable, Sendable {
    public let asOf: Date
    public let items: [AttemptSummary]
    /// Cursor opaco; nil = última página. Repassar sem interpretar.
    public let nextCursor: String?

    public init(asOf: Date, items: [AttemptSummary], nextCursor: String?) {
        self.asOf = asOf
        self.items = items
        self.nextCursor = nextCursor
    }
}

/// Parâmetros de `GET /carteiras/me/tentativas`. Validação local espelha o servidor (janela <= 30 dias,
/// `limit` 1...50) para não gastar requisição com 400 previsível; o servidor continua sendo a autoridade.
public struct AttemptQuery: Equatable, Sendable {
    public static let maxWindow: TimeInterval = 30 * 24 * 3600
    public static let limitRange = 1...50

    public let from: Date?
    public let to: Date?
    public let cursor: String?
    public let limit: Int?

    public init(from: Date? = nil, to: Date? = nil, cursor: String? = nil, limit: Int? = nil) throws {
        if let limit, !Self.limitRange.contains(limit) { throw APIError.validation("limit fora de 1...50") }
        if let from, let to {
            guard from < to, to.timeIntervalSince(from) <= Self.maxWindow else {
                throw APIError.validation("janela inválida")
            }
        }
        self.from = from
        self.to = to
        self.cursor = cursor
        self.limit = limit
    }

    public func next(_ cursor: String) -> AttemptQuery {
        // swiftlint:disable:next force_try — mesmos parâmetros já validados
        try! AttemptQuery(from: from, to: to, cursor: cursor, limit: limit)
    }

    var queryItems: [URLQueryItem] {
        var items: [URLQueryItem] = []
        if let from { items.append(URLQueryItem(name: "from", value: ISO8601Date.format(from))) }
        if let to { items.append(URLQueryItem(name: "to", value: ISO8601Date.format(to))) }
        if let cursor { items.append(URLQueryItem(name: "cursor", value: cursor)) }
        if let limit { items.append(URLQueryItem(name: "limit", value: String(limit))) }
        return items
    }
}
