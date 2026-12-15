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

    public init(accessToken: String, expiresAt: Date, perfil: Perfil, userId: UUID) {
        self.accessToken = accessToken
        self.expiresAt = expiresAt
        self.perfil = perfil
        self.userId = userId
    }

    public var description: String {
        "Session(accessToken: <redacted>, expiresAt: \(expiresAt), perfil: \(perfil.rawValue), userId: \(userId.uuidString.lowercased()))"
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
