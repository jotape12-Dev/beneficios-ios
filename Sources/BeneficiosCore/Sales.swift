import Foundation

/// Venda concluída do estabelecimento autenticado. A API omite a carteira de propósito.
public struct Sale: Codable, Equatable, Identifiable, Sendable {
    public let lancamentoId: Int64
    public let valorCentavos: Int64
    public let criadoEm: Date
    public var estornada: Bool
    /// Ausente na resposta enquanto a venda não foi estornada.
    public var estornadaEm: Date?

    public var id: Int64 { lancamentoId }

    public init(lancamentoId: Int64, valorCentavos: Int64, criadoEm: Date, estornada: Bool = false, estornadaEm: Date? = nil) {
        self.lancamentoId = lancamentoId
        self.valorCentavos = valorCentavos
        self.criadoEm = criadoEm
        self.estornada = estornada
        self.estornadaEm = estornadaEm
    }
}

public struct SalesPage: Codable, Equatable, Sendable {
    public let content: [Sale]
    public let number: Int
    public let size: Int
    public let totalElements: Int64
    public let totalPages: Int

    public init(content: [Sale], number: Int, size: Int, totalElements: Int64, totalPages: Int) {
        self.content = content
        self.number = number
        self.size = size
        self.totalElements = totalElements
        self.totalPages = totalPages
    }
}

/// `GET /estabelecimentos/me/vendas` (perfil ESTABELECIMENTO, somente leitura).
public protocol SalesAPI: Sendable {
    func sales(page: Int, size: Int) async throws -> SalesPage
}
