import Foundation

// Contrato: benefits-intelligence `contracts/diagnosis.openapi.json` (feat/stack a6b830e; stream em feat/ops 6eb3d81).
// O serviço explica a decisão REGISTRADA pelo Java; não decide, não confirma OTP e não move dinheiro.

public enum DiagnosisOutcome: TolerantEnum {
    case explained, needsSelection, insufficientEvidence, statusOnly, outOfScope
    case unrecognized(String)

    public init?(rawValue: String) {
        switch rawValue {
        case "EXPLAINED": self = .explained
        case "NEEDS_SELECTION": self = .needsSelection
        case "INSUFFICIENT_EVIDENCE": self = .insufficientEvidence
        case "STATUS_ONLY": self = .statusOnly
        case "OUT_OF_SCOPE": self = .outOfScope
        default: return nil
        }
    }

    public var rawValue: String {
        switch self {
        case .explained: return "EXPLAINED"
        case .needsSelection: return "NEEDS_SELECTION"
        case .insufficientEvidence: return "INSUFFICIENT_EVIDENCE"
        case .statusOnly: return "STATUS_ONLY"
        case .outOfScope: return "OUT_OF_SCOPE"
        case .unrecognized(let raw): return raw
        }
    }
}

public enum DiagnosisAction: TolerantEnum {
    case viewWallet, viewEligibleCategory, openOfficialFlow, viewReceipt, selectAttempt, reviewSupportDraft, none
    case unrecognized(String)

    public init?(rawValue: String) {
        switch rawValue {
        case "VIEW_WALLET": self = .viewWallet
        case "VIEW_ELIGIBLE_CATEGORY": self = .viewEligibleCategory
        case "OPEN_OFFICIAL_FLOW": self = .openOfficialFlow
        case "VIEW_RECEIPT": self = .viewReceipt
        case "SELECT_ATTEMPT": self = .selectAttempt
        case "REVIEW_SUPPORT_DRAFT": self = .reviewSupportDraft
        case "NONE": self = .none
        default: return nil
        }
    }

    public var rawValue: String {
        switch self {
        case .viewWallet: return "VIEW_WALLET"
        case .viewEligibleCategory: return "VIEW_ELIGIBLE_CATEGORY"
        case .openOfficialFlow: return "OPEN_OFFICIAL_FLOW"
        case .viewReceipt: return "VIEW_RECEIPT"
        case .selectAttempt: return "SELECT_ATTEMPT"
        case .reviewSupportDraft: return "REVIEW_SUPPORT_DRAFT"
        case .none: return "NONE"
        case .unrecognized(let raw): return raw
        }
    }
}

/// Status do contrato de diagnóstico: o do Java mais `UNKNOWN`.
public enum DiagnosisAttemptStatus: TolerantEnum {
    case attempt(AttemptStatus)
    case unknown
    case unrecognized(String)

    public init?(rawValue: String) {
        if rawValue == "UNKNOWN" { self = .unknown; return }
        guard let status = AttemptStatus(rawValue: rawValue) else { return nil }
        self = .attempt(status)
    }

    public var rawValue: String {
        switch self {
        case .attempt(let status): return status.rawValue
        case .unknown: return "UNKNOWN"
        case .unrecognized(let raw): return raw
        }
    }
}

public enum DiagnosisMode: TolerantEnum {
    case rules, replay, live
    case unrecognized(String)

    public init?(rawValue: String) {
        switch rawValue {
        case "RULES": self = .rules
        case "REPLAY": self = .replay
        case "LIVE": self = .live
        default: return nil
        }
    }

    public var rawValue: String {
        switch self {
        case .rules: return "RULES"
        case .replay: return "REPLAY"
        case .live: return "LIVE"
        case .unrecognized(let raw): return raw
        }
    }
}

public struct DiagnosisCandidate: Codable, Equatable, Identifiable, Sendable {
    public let attemptId: UUID
    public let occurredAt: Date
    public let amountCents: Int64
    public var id: UUID { attemptId }

    public init(attemptId: UUID, occurredAt: Date, amountCents: Int64) {
        self.attemptId = attemptId
        self.occurredAt = occurredAt
        self.amountCents = amountCents
    }
}

/// Fonte da explicação: o registro da decisão no Java ou um trecho de política versionada.
public enum DiagnosisEvidence: Codable, Equatable, Sendable {
    case decision(id: String, fields: [String])
    case policy(id: String, document: String, version: String, section: String)
    case statement(BalanceStatement)
    case unrecognized(type: String)

    private enum Keys: String, CodingKey { case type, id, fields, document, version, section }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let type = try c.decodeIfPresent(String.self, forKey: .type) ?? "DECISION"
        switch type {
        case "DECISION":
            self = .decision(id: try c.decode(String.self, forKey: .id), fields: try c.decode([String].self, forKey: .fields))
        case "POLICY":
            self = .policy(id: try c.decode(String.self, forKey: .id), document: try c.decode(String.self, forKey: .document),
                           version: try c.decode(String.self, forKey: .version), section: try c.decode(String.self, forKey: .section))
        case "STATEMENT":
            self = .statement(try BalanceStatement(from: decoder))
        default:
            self = .unrecognized(type: type)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        switch self {
        case .decision(let id, let fields):
            try c.encode("DECISION", forKey: .type); try c.encode(id, forKey: .id); try c.encode(fields, forKey: .fields)
        case .policy(let id, let document, let version, let section):
            try c.encode("POLICY", forKey: .type); try c.encode(id, forKey: .id)
            try c.encode(document, forKey: .document); try c.encode(version, forKey: .version); try c.encode(section, forKey: .section)
        case .statement(let statement):
            try c.encode("STATEMENT", forKey: .type); try statement.encode(to: encoder)
        case .unrecognized(let type):
            try c.encode(type, forKey: .type)
        }
    }
}

/// Rascunho para o atendimento quando falta evidência. O app só o mostra para revisão; nunca envia sozinho.
public struct SupportDraft: Codable, Equatable, Sendable {
    public let reference: String
    public let occurredAt: Date
    public let facts: [String]
    public let gap: String
    public let question: String

    public init(reference: String, occurredAt: Date, facts: [String], gap: String, question: String) {
        self.reference = reference
        self.occurredAt = occurredAt
        self.facts = facts
        self.gap = gap
        self.question = question
    }

    /// Texto revisável para copiar/compartilhar pelo próprio colaborador.
    public var plainText: String {
        (["Referência: \(reference)"] + facts.map { "• \($0)" } + ["Lacuna: \(gap)", question]).joined(separator: "\n")
    }
}

public struct DiagnosisResponse: Codable, Equatable, Sendable {
    public let requestId: String
    public let outcome: DiagnosisOutcome
    public let attemptId: UUID?
    public let status: DiagnosisAttemptStatus?
    public let reasonCode: AttemptReason?
    public let asOf: Date?
    /// Explicação em uma frase (modo RULES: texto fixo do serviço).
    public let message: String
    public let nextAction: DiagnosisAction
    public let evidence: [DiagnosisEvidence]
    public let mode: DiagnosisMode
    public let realModelStages: [String]
    public let candidates: [DiagnosisCandidate]
    public let candidatesHasMore: Bool
    public let candidatesNextCursor: String?
    public let supportDraft: SupportDraft?

    private enum CodingKeys: String, CodingKey {
        case requestId, outcome, attemptId, status, reasonCode, asOf, message, nextAction, evidence, mode
        case realModelStages, candidates, candidatesHasMore, candidatesNextCursor, supportDraft
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        requestId = try c.decode(String.self, forKey: .requestId)
        outcome = try c.decode(DiagnosisOutcome.self, forKey: .outcome)
        attemptId = try c.decodeIfPresent(UUID.self, forKey: .attemptId)
        status = try c.decodeIfPresent(DiagnosisAttemptStatus.self, forKey: .status)
        reasonCode = try c.decodeIfPresent(AttemptReason.self, forKey: .reasonCode)
        asOf = try c.decodeIfPresent(Date.self, forKey: .asOf)
        message = try c.decode(String.self, forKey: .message)
        nextAction = try c.decode(DiagnosisAction.self, forKey: .nextAction)
        evidence = try c.decodeIfPresent([DiagnosisEvidence].self, forKey: .evidence) ?? []
        mode = try c.decodeIfPresent(DiagnosisMode.self, forKey: .mode) ?? .rules
        realModelStages = try c.decodeIfPresent([String].self, forKey: .realModelStages) ?? []
        candidates = try c.decodeIfPresent([DiagnosisCandidate].self, forKey: .candidates) ?? []
        candidatesHasMore = try c.decodeIfPresent(Bool.self, forKey: .candidatesHasMore) ?? false
        candidatesNextCursor = try c.decodeIfPresent(String.self, forKey: .candidatesNextCursor)
        supportDraft = try c.decodeIfPresent(SupportDraft.self, forKey: .supportDraft)
    }

    public init(requestId: String, outcome: DiagnosisOutcome, attemptId: UUID? = nil, status: DiagnosisAttemptStatus? = nil,
                reasonCode: AttemptReason? = nil, asOf: Date? = nil, message: String, nextAction: DiagnosisAction,
                evidence: [DiagnosisEvidence] = [], mode: DiagnosisMode = .rules, realModelStages: [String] = [],
                candidates: [DiagnosisCandidate] = [], candidatesHasMore: Bool = false, candidatesNextCursor: String? = nil,
                supportDraft: SupportDraft? = nil) {
        self.requestId = requestId
        self.outcome = outcome
        self.attemptId = attemptId
        self.status = status
        self.reasonCode = reasonCode
        self.asOf = asOf
        self.message = message
        self.nextAction = nextAction
        self.evidence = evidence
        self.mode = mode
        self.realModelStages = realModelStages
        self.candidates = candidates
        self.candidatesHasMore = candidatesHasMore
        self.candidatesNextCursor = candidatesNextCursor
        self.supportDraft = supportDraft
    }

    /// Resposta de uma continuação somada às opções já mostradas: elas continuam valendo. Sem opção anterior,
    /// ou se a resposta não for de busca, fica como veio.
    public func continuing(_ found: [DiagnosisCandidate], endMessage: String) -> DiagnosisResponse {
        guard !found.isEmpty, outcome == .needsSelection || outcome == .insufficientEvidence else { return self }
        let known = Set(found.map(\.attemptId))
        let all = found + candidates.filter { !known.contains($0.attemptId) }
        // No fim sem novidade, o serviço diz que nada foi encontrado e traz rascunho: falso para a busca inteira.
        let ended = candidates.isEmpty && candidatesNextCursor == nil
        return DiagnosisResponse(requestId: requestId, outcome: .needsSelection, asOf: asOf,
                                 message: ended ? endMessage : message, nextAction: .selectAttempt,
                                 evidence: evidence, mode: mode, realModelStages: realModelStages, candidates: all,
                                 candidatesHasMore: candidatesHasMore, candidatesNextCursor: candidatesNextCursor)
    }
}

/// `GET /v1/attempts`: projeção mínima (sem motivo).
public struct DiagnosisAttemptsPage: Codable, Equatable, Sendable {
    public let asOf: Date
    public let items: [DiagnosisCandidate]
    public let nextCursor: String?
}

/// Corpo `ErrorResponse` do serviço de diagnóstico.
public struct DiagnosisErrorBody: Codable, Equatable, Sendable {
    public let requestId: String
    public let code: Int
    public let message: String
}

/// Erros do diagnóstico. 401 NÃO aparece aqui: vira `APIError.sessionExpired` para o `SessionManager` renovar.
public enum DiagnosisError: Error, Equatable, Sendable {
    case forbidden(requestId: String?)
    case notFound(requestId: String?)
    /// 422: entrada inválida ou barreira de segredo. `message` é texto fixo do serviço (não ecoa a pergunta).
    case invalidInput(message: String, requestId: String?)
    case rateLimited(requestId: String?)
    case unavailable(requestId: String?)
    /// Pergunta recusada NO APARELHO antes de qualquer envio (parece conter código/senha/token).
    case sensitiveQuestion
    /// Stream terminou sem `result` nem `error`.
    case connectionDropped
    /// `POST /v1/diagnoses/stream` respondeu 503 ANTES de abrir (ex.: ENABLE_STREAMING=false): usar a rota normal.
    case streamUnavailable
    case network
    case decoding
    case server(Int)

    public var requestId: String? {
        switch self {
        case .forbidden(let id), .notFound(let id), .rateLimited(let id), .unavailable(let id): return id
        case .invalidInput(_, let id): return id
        default: return nil
        }
    }
}

/// Pedido de diagnóstico. Construção validada: pergunta 1...500 com conteúdo, no máximo um seletor
/// (`attemptId` XOR `filters`), valor positivo e data local no fuso do serviço.
public struct DiagnosisRequest: Equatable, Sendable {
    /// Fuso em que o serviço interpreta `filters.localDate` (fixo no servidor; o contrato não o declara).
    public static let serviceTimeZone = TimeZone(identifier: "America/Sao_Paulo")!
    public static let maxQuestionLength = 500

    public enum Selector: Equatable, Sendable {
        case none
        case attempt(UUID)
        case filters(localDate: String, amountCents: Int64)
    }

    public let question: String
    public let selector: Selector
    public let cursor: String?

    public init(question: String, selector: Selector = .none, cursor: String? = nil) throws {
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= Self.maxQuestionLength else {
            throw DiagnosisError.invalidInput(message: "A pergunta deve ter de 1 a 500 caracteres.", requestId: nil)
        }
        if case .filters(let day, let cents) = selector {
            guard cents > 0, day.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil else {
                throw DiagnosisError.invalidInput(message: "Informe data e valor válidos.", requestId: nil)
            }
        }
        if SensitiveText.looksSensitive(trimmed) { throw DiagnosisError.sensitiveQuestion }
        self.question = trimmed
        self.selector = selector
        self.cursor = cursor
    }

    /// Mesma pergunta e mesmos filtros a partir de `cursor`. O cursor só vale para a busca que o devolveu.
    public func continuing(from cursor: String) -> DiagnosisRequest { DiagnosisRequest(self, cursor: cursor) }

    private init(_ base: DiagnosisRequest, cursor: String) {
        question = base.question
        selector = base.selector
        self.cursor = cursor
    }

    /// Pergunta padrão da jornada "Entender esta compra" quando o colaborador não escreve nada.
    public static let defaultQuestion = "O que aconteceu com esta compra?"

    public static func forAttempt(_ id: UUID, question: String? = nil) throws -> DiagnosisRequest {
        let q = question?.trimmingCharacters(in: .whitespacesAndNewlines)
        return try DiagnosisRequest(question: (q?.isEmpty ?? true) ? defaultQuestion : q!, selector: .attempt(id))
    }

    /// Sem seletor: com tentativa ou filtros, o serviço responde sobre a compra.
    public static func aboutBalance() throws -> DiagnosisRequest {
        try DiagnosisRequest(question: "Por que meu saldo mudou?")
    }

    /// Data civil de `date` no fuso do serviço (não no fuso do aparelho).
    public static func localDate(_ date: Date) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = serviceTimeZone
        let c = cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    var jsonBody: [String: Any] {
        var body: [String: Any] = ["question": question, "locale": "pt-BR"]
        switch selector {
        case .none: break
        case .attempt(let id): body["attemptId"] = id.uuidString.lowercased()
        case .filters(let day, let cents): body["filters"] = ["localDate": day, "amountCents": cents]
        }
        if let cursor { body["cursor"] = cursor }
        return body
    }
}

/// Barreira LOCAL (antes da rede) contra enviar código OTP, senha ou token ao assistente. Conservadora:
/// pode recusar números legítimos longos; valores em reais e datas AAAA-MM-DD são removidos antes da checagem.
public enum SensitiveText {
    private static let patterns: [String] = [
        #"(?i)\bbearer\s+\S+"#,
        #"(?i)\b(senha|password|token|jwt|segredo|api[_ -]?key)\s*([:=]|é\b)\s*\S+"#,
        #"(?i)\b(otp|pin|c[oó]digo)(\s+de\s+(confirma[cç][aã]o|acesso))?\s*([:=]|é)?\s*(\d[ .-]?){3,7}\d\b"#,
        #"\beyJ[\w-]*\.[\w-]+\.[\w-]+"#,
        #"(?<!\d)(\d[ .-]?){5,}\d(?!\d)"#
    ]

    public static func looksSensitive(_ text: String) -> Bool {
        var t = text.precomposedStringWithCompatibilityMapping
        t = t.replacingOccurrences(of: #"\b\d{4}-\d{2}-\d{2}\b"#, with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: #"(?i)R\$\s*\d+(\.\d{3})*(,\d{1,2})?\b|\b\d+(\.\d{3})*(,\d{1,2})?\s+reais\b"#,
                                   with: " ", options: .regularExpression)
        return patterns.contains { t.range(of: $0, options: .regularExpression) != nil }
    }
}
