import Foundation

public enum Perfil: String, Codable, Equatable, Hashable, Sendable {
    case rh = "RH"
    case colaborador = "COLABORADOR"
    case estabelecimento = "ESTABELECIMENTO"
}

public struct Session: Codable, Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let accessToken: String
    public let expiresAt: Date
    public let perfil: Perfil
    public let userId: UUID
    /// Refresh token opaco e ROTATIVO (`POST /auth/refresh`). Opcional: sessões salvas antes do refresh
    /// (sem o campo) continuam decodificando e simplesmente exigem novo login ao expirar.
    public let refreshToken: String?
    public let refreshExpiresAt: Date?

    public init(accessToken: String, expiresAt: Date, perfil: Perfil, userId: UUID,
                refreshToken: String? = nil, refreshExpiresAt: Date? = nil) {
        self.accessToken = accessToken
        self.expiresAt = expiresAt
        self.perfil = perfil
        self.userId = userId
        self.refreshToken = refreshToken
        self.refreshExpiresAt = refreshExpiresAt
    }

    public var description: String {
        "Session(accessToken: <redacted>, expiresAt: \(expiresAt), perfil: \(perfil.rawValue), userId: \(userId.uuidString.lowercased()), refreshToken: \(refreshToken == nil ? "nil" : "<redacted>"))"
    }

    /// Há refresh utilizável em `referenceDate` (com a mesma margem do access token).
    public func canRefresh(at referenceDate: Date = Date(), margin: TimeInterval = 30) -> Bool {
        guard let refreshToken, !refreshToken.isEmpty else { return false }
        guard let refreshExpiresAt else { return true }
        return refreshExpiresAt.timeIntervalSince(referenceDate) > margin
    }

    public var debugDescription: String { description }

    public func isExpired(at referenceDate: Date = Date(), margin: TimeInterval = 30) -> Bool {
        expiresAt.timeIntervalSince(referenceDate) <= margin
    }
}

public struct WalletBalance: Codable, Equatable, Identifiable, Sendable {
    public let carteiraId: UUID
    public let categoria: String
    public let saldoCentavos: Int64

    public var id: UUID { carteiraId }

    public init(carteiraId: UUID, categoria: String, saldoCentavos: Int64) {
        self.carteiraId = carteiraId
        self.categoria = categoria
        self.saldoCentavos = saldoCentavos
    }
}

public enum EntryType: String, Codable, Equatable, Hashable, Sendable {
    case credito = "CREDITO"
    case debito = "DEBITO"
    case estorno = "ESTORNO"
}

public struct StatementEntry: Codable, Equatable, Identifiable, Sendable {
    public let id: Int64
    public let carteiraId: UUID
    public let tipo: EntryType
    public let valorCentavos: Int64
    public let estabelecimentoId: UUID?
    public let lancamentoEstornadoId: Int64?
    public let criadoEm: Date

    public init(
        id: Int64,
        carteiraId: UUID,
        tipo: EntryType,
        valorCentavos: Int64,
        estabelecimentoId: UUID?,
        lancamentoEstornadoId: Int64?,
        criadoEm: Date
    ) {
        self.id = id
        self.carteiraId = carteiraId
        self.tipo = tipo
        self.valorCentavos = valorCentavos
        self.estabelecimentoId = estabelecimentoId
        self.lancamentoEstornadoId = lancamentoEstornadoId
        self.criadoEm = criadoEm
    }
}

public struct StatementPage: Codable, Equatable, Sendable {
    public let content: [StatementEntry]
    public let number: Int
    public let size: Int
    public let totalElements: Int64
    public let totalPages: Int

    public init(
        content: [StatementEntry],
        number: Int,
        size: Int,
        totalElements: Int64,
        totalPages: Int
    ) {
        self.content = content
        self.number = number
        self.size = size
        self.totalElements = totalElements
        self.totalPages = totalPages
    }
}

public struct CreditReceipt: Codable, Equatable, Sendable {
    public let lancamentoId: Int64
    public let carteiraId: UUID
    public let valorCentavos: Int64

    public init(lancamentoId: Int64, carteiraId: UUID, valorCentavos: Int64) {
        self.lancamentoId = lancamentoId
        self.carteiraId = carteiraId
        self.valorCentavos = valorCentavos
    }
}

public struct PurchaseReceipt: Codable, Equatable, Sendable {
    public let lancamentoId: Int64
    public let carteiraId: UUID
    public let valorCentavos: Int64
    public let criadoEm: Date

    public init(lancamentoId: Int64, carteiraId: UUID, valorCentavos: Int64, criadoEm: Date) {
        self.lancamentoId = lancamentoId
        self.carteiraId = carteiraId
        self.valorCentavos = valorCentavos
        self.criadoEm = criadoEm
    }
}

public struct ReversalReceipt: Codable, Equatable, Sendable {
    public let estornoId: Int64
    public let compraId: Int64
    public let valorCentavos: Int64
    public let criadoEm: Date

    public init(estornoId: Int64, compraId: Int64, valorCentavos: Int64, criadoEm: Date) {
        self.estornoId = estornoId
        self.compraId = compraId
        self.valorCentavos = valorCentavos
        self.criadoEm = criadoEm
    }
}

/// `202 Accepted` de `POST /compras`: compra de valor alto aguardando OTP. NÃO houve débito.
public struct PendingPurchase: Codable, Equatable, Sendable {
    public let compraPendenteId: UUID
    public let expiraEm: Date

    public init(compraPendenteId: UUID, expiraEm: Date) {
        self.compraPendenteId = compraPendenteId
        self.expiraEm = expiraEm
    }
}

/// Resultado de `POST /compras`: `201` (débito efetivado) ou `202` (pendente, sem débito).
public enum PurchaseResult: Equatable, Sendable {
    case approved(PurchaseReceipt)
    case pending(PendingPurchase)

    public var receipt: PurchaseReceipt? {
        if case .approved(let receipt) = self { return receipt }
        return nil
    }

    public var pending: PendingPurchase? {
        if case .pending(let pending) = self { return pending }
        return nil
    }
}

/// Item de `GET /carteiras/me/confirmacoes` (perfil COLABORADOR). Contém o código OTP em claro:
/// `description` o oculta; nunca registrar nem enviar a outro serviço (assistente/diagnóstico).
public struct PendingConfirmation: Codable, Equatable, Identifiable, Sendable,
                                   CustomStringConvertible, CustomDebugStringConvertible {
    public let compraPendenteId: UUID
    public let estabelecimentoId: UUID
    public let categoria: String
    public let valorCentavos: Int64
    public let codigo: String
    public let expiraEm: Date

    public var id: UUID { compraPendenteId }

    public init(compraPendenteId: UUID, estabelecimentoId: UUID, categoria: String, valorCentavos: Int64,
                codigo: String, expiraEm: Date) {
        self.compraPendenteId = compraPendenteId
        self.estabelecimentoId = estabelecimentoId
        self.categoria = categoria
        self.valorCentavos = valorCentavos
        self.codigo = codigo
        self.expiraEm = expiraEm
    }

    public var description: String {
        "PendingConfirmation(compraPendenteId: \(compraPendenteId.uuidString.lowercased()), categoria: \(categoria), valorCentavos: \(valorCentavos), codigo: <redacted>, expiraEm: \(expiraEm))"
    }

    public var debugDescription: String { description }
}

/// Corpo de erro do backend. TODOS os campos são opcionais (o backend não envia `type`;
/// filtros de segurança enviam só `detail`, `status` e `title`).
public struct ProblemDetail: Codable, Equatable, Sendable {
    public let type: String?
    public let title: String?
    public let status: Int?
    public let detail: String?
    public let instance: String?

    public init(
        type: String? = nil,
        title: String? = nil,
        status: Int? = nil,
        detail: String? = nil,
        instance: String? = nil
    ) {
        self.type = type
        self.title = title
        self.status = status
        self.detail = detail
        self.instance = instance
    }
}
