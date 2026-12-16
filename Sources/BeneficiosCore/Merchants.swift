import Foundation

// Contrato: benefits-intelligence `contracts/operations.openapi.json` (feat/ops 406d411), GET /v1/merchants/nearby.
// O serviço NÃO devolve coordenadas das lojas (só bairro e distância em faixas de 500 m): o mapa mostra a área
// pesquisada e a lista é o conteúdo equivalente. Localização sai do aparelho já arredondada a 2 casas (~1 km).

public enum MerchantSignal: TolerantEnum {
    case recentActivity, underVerification, insufficientData
    case unrecognized(String)

    public init?(rawValue: String) {
        switch rawValue {
        case "RECENT_ACTIVITY": self = .recentActivity
        case "UNDER_VERIFICATION": self = .underVerification
        case "INSUFFICIENT_DATA": self = .insufficientData
        default: return nil
        }
    }

    public var rawValue: String {
        switch self {
        case .recentActivity: return "RECENT_ACTIVITY"
        case .underVerification: return "UNDER_VERIFICATION"
        case .insufficientData: return "INSUFFICIENT_DATA"
        case .unrecognized(let raw): return raw
        }
    }
}

public struct NearbyMerchant: Codable, Equatable, Identifiable, Sendable {
    public let merchantId: String
    public let name: String
    public let category: String
    public let neighborhood: String
    /// Distância aproximada (faixas de 500 m); nil na busca por bairro.
    public let approximateDistanceM: Int?
    public let status: MerchantSignal
    /// Rótulo textual do servidor (o estado nunca depende só de cor).
    public let statusLabel: String
    /// Data (AAAA-MM-DD) do sinal mais recente; nil quando não há dado.
    public let dataAsOf: String?

    public var id: String { merchantId }

    public init(merchantId: String, name: String, category: String, neighborhood: String, approximateDistanceM: Int?,
                status: MerchantSignal, statusLabel: String, dataAsOf: String?) {
        self.merchantId = merchantId
        self.name = name
        self.category = category
        self.neighborhood = neighborhood
        self.approximateDistanceM = approximateDistanceM
        self.status = status
        self.statusLabel = statusLabel
        self.dataAsOf = dataAsOf
    }
}

public struct NearbyMerchants: Codable, Equatable, Sendable {
    public let items: [NearbyMerchant]
    /// Aviso fixo do serviço (sem preço/horário confirmado; sem garantia de aceitação futura).
    public let notice: String

    public init(items: [NearbyMerchant], notice: String) {
        self.items = items
        self.notice = notice
    }
}

/// Consulta de alternativas: por posição aproximada OU por bairro (nunca os dois), categoria obrigatória.
public struct MerchantQuery: Equatable, Sendable {
    public static let radiusRange = 500...5000

    public enum Area: Equatable, Sendable {
        case approximateLocation(lat: Double, lon: Double, radiusM: Int)
        case neighborhood(String)
    }

    public let category: String
    public let area: Area

    /// Arredonda a posição a 2 casas ANTES de qualquer envio (a precisa nunca sai do aparelho).
    public static func near(category: String, latitude: Double, longitude: Double, radiusM: Int = 2000) throws -> MerchantQuery {
        guard (-90...90).contains(latitude), (-180...180).contains(longitude), latitude.isFinite, longitude.isFinite,
              radiusRange.contains(radiusM) else {
            throw DiagnosisError.invalidInput(message: "Localização inválida.", requestId: nil)
        }
        return try MerchantQuery(category: category,
                                 area: .approximateLocation(lat: round2(latitude), lon: round2(longitude), radiusM: radiusM))
    }

    public static func inNeighborhood(category: String, _ name: String) throws -> MerchantQuery {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...80).contains(trimmed.count) else {
            throw DiagnosisError.invalidInput(message: "Informe um bairro com até 80 caracteres.", requestId: nil)
        }
        return try MerchantQuery(category: category, area: .neighborhood(trimmed))
    }

    private init(category: String, area: Area) throws {
        guard ["ALIMENTACAO", "REFEICAO"].contains(category) else {
            throw DiagnosisError.invalidInput(message: "Categoria sem alternativas disponíveis.", requestId: nil)
        }
        self.category = category
        self.area = area
    }

    static func round2(_ v: Double) -> Double { (v * 100).rounded() / 100 }

    var queryItems: [URLQueryItem] {
        var items = [URLQueryItem(name: "category", value: category)]
        switch area {
        case .approximateLocation(let lat, let lon, let radius):
            items += [URLQueryItem(name: "lat", value: String(format: "%.2f", lat)),
                      URLQueryItem(name: "lon", value: String(format: "%.2f", lon)),
                      URLQueryItem(name: "radiusM", value: String(radius))]
        case .neighborhood(let name):
            items.append(URLQueryItem(name: "neighborhood", value: name))
        }
        return items
    }
}

public protocol MerchantsAPI: Sendable {
    func nearbyMerchants(_ query: MerchantQuery) async throws -> NearbyMerchants
}

extension URLSessionDiagnosisAPI: MerchantsAPI {
    /// 401 => `APIError.sessionExpired`; 403/422/429/503 => `DiagnosisError` (o corpo não tem requestId).
    public func nearbyMerchants(_ query: MerchantQuery) async throws -> NearbyMerchants {
        try await get("v1/merchants/nearby", query: query.queryItems)
    }
}

extension AuthenticatedDiagnosisAPI: MerchantsAPI {
    public func nearbyMerchants(_ query: MerchantQuery) async throws -> NearbyMerchants {
        guard let merchants = base as? any MerchantsAPI else { throw DiagnosisError.unavailable(requestId: nil) }
        return try await sessions.perform { try await merchants.nearbyMerchants(query) }
    }
}
