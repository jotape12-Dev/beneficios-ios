import Foundation

// Contrato: benefits-intelligence `contracts/operations.openapi.json`, POST /v1/reports.
// O corpo leva só a tentativa e o texto. Loja, motivo e titular são lidos do Java pelo serviço.

/// Relato de uma recusa, já normalizado e validado como o serviço valida.
public struct DeclineReport: Equatable, Sendable {
    public static let lengthRange = 10...500

    public let attemptId: UUID
    public let text: String

    public init(attemptId: UUID, text: String) throws {
        // Mesma normalização do serviço: o que a pessoa revisa é o que fica guardado.
        let clean = text.precomposedStringWithCompatibilityMapping
            .components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        guard Self.lengthRange.contains(clean.unicodeScalars.count) else { throw ReportError.invalidLength }
        // Data comum, seguida ou não de hora, não é sequência de dígitos suspeita. O serviço faz o mesmo.
        let checked = clean.replacingOccurrences(
            of: #"(?<![\d./-])(0?[1-9]|[12]\d|3[01])([-./])(0?[1-9]|1[0-2])\2((?:19|20)\d{2})(?![\d/-]|\.\d)"#,
            with: " , ", options: .regularExpression)
        guard !SensitiveText.looksSensitive(checked) else { throw ReportError.sensitiveText }
        self.attemptId = attemptId
        self.text = clean
    }
}

public struct ReportReceipt: Codable, Equatable, Sendable {
    public let requestId: String
    /// AAAA-MM-DD. Depois deste dia, o serviço apaga o relato no próximo uso.
    public let deleteAfter: String

    public init(requestId: String, deleteAfter: String) {
        self.requestId = requestId
        self.deleteAfter = deleteAfter
    }
}

/// 401 com sessão morta continua sendo `APIError.sessionExpired`.
public enum ReportError: Error, Equatable, Sendable {
    /// Recusados no aparelho, antes de qualquer envio.
    case invalidLength, sensitiveText
    /// O serviço recusou e não guardou. `message` é texto fixo dele e não repete o relato.
    case refused(message: String)
    /// Recusado por algo que outro texto não resolve: ambiente sem relatos, perfil ou tentativa.
    case notAccepted(message: String)
    /// Já existe relato desta pessoa sobre a loja hoje.
    case alreadyReported
    case rateLimited
    case unavailable
    /// A sessão foi renovada, mas o relato não saiu: só um novo toque envia.
    case notSent
    /// Sem resposta legível: o relato pode ou não ter sido guardado.
    case unknownOutcome
}

public protocol ReportsAPI: Sendable {
    /// Envia uma vez. Nenhuma falha provoca reenvio automático.
    func send(_ report: DeclineReport) async throws -> ReportReceipt
}

extension URLSessionDiagnosisAPI: ReportsAPI {
    public func send(_ report: DeclineReport) async throws -> ReportReceipt {
        let request = try makeRequest("POST", "v1/reports", body: [
            "attemptId": report.attemptId.uuidString.lowercased(), "text": report.text
        ])
        let (data, status): (Data, Int)
        do { (data, status) = try await send(request) }
        catch { throw ReportError.unknownOutcome } // inclui cancelamento: o pedido pode ter chegado
        struct Body: Decodable { let message: String? }
        switch status {
        case 201:
            guard let receipt = try? JSONDecoder().decode(ReportReceipt.self, from: data) else {
                throw ReportError.unknownOutcome
            }
            return receipt
        case 401: throw APIError.sessionExpired
        case 403, 404, 422:
            let message = (try? JSONDecoder().decode(Body.self, from: data))?.message
            let text = String((message ?? "O serviço recusou o relato.").prefix(200))
            throw status == 422 ? ReportError.refused(message: text) : ReportError.notAccepted(message: text)
        case 409: throw ReportError.alreadyReported
        case 429: throw ReportError.rateLimited
        case 503: throw ReportError.unavailable
        default: throw ReportError.unknownOutcome
        }
    }
}

extension AuthenticatedDiagnosisAPI: ReportsAPI {
    public func send(_ report: DeclineReport) async throws -> ReportReceipt {
        guard let reports = base as? any ReportsAPI else { throw ReportError.unavailable }
        return try await sessions.performOnce(renewingWith: ReportError.notSent) { try await reports.send(report) }
    }
}
