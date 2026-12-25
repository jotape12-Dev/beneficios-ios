import Foundation
import Observation
import BeneficiosCore

/// Relato de uma recusa: escrever → revisar → enviar. Só `confirm()`, na revisão, chama o serviço.
@MainActor
@Observable
final class ReportViewModel {
    enum State: Equatable {
        case editing
        case reviewing(DeclineReport)
        case sending(DeclineReport)
        case sent(deleteAfter: String)
        case alreadyReported
    }

    let header: AttemptDetailViewModel.Header
    private let api: any ReportsAPI
    private let onSessionExpired: () -> Void

    /// Começa vazio: um texto pronto faria pessoas diferentes enviarem relatos iguais, que contam uma vez só.
    var text = ""
    private(set) var state: State = .editing
    private(set) var errorMessage: String?
    /// Enviar de novo daria a mesma recusa.
    private(set) var isClosed = false

    init(header: AttemptDetailViewModel.Header, api: any ReportsAPI, onSessionExpired: @escaping () -> Void) {
        self.header = header
        self.api = api
        self.onSessionExpired = onSessionExpired
    }

    /// Hoje e os dois dias anteriores, no fuso do serviço. Quem decide é o serviço; aqui só evita oferecer à toa.
    static func canReport(_ h: AttemptDetailViewModel.Header, now: Date = Date()) -> Bool {
        guard h.status == .declined, h.reason == .categoryMismatch else { return false }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = DiagnosisRequest.serviceTimeZone
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: h.occurredAt),
                                           to: calendar.startOfDay(for: now)).day
        return days.map { (0...2).contains($0) } ?? false
    }

    func review() {
        guard state == .editing else { return }
        errorMessage = nil
        do { state = .reviewing(try DeclineReport(attemptId: header.attemptId, text: text)) }
        catch { errorMessage = ReportText.message(for: error) }
    }

    func edit() {
        guard case .reviewing = state else { return }
        errorMessage = nil
        state = .editing
    }

    func confirm() async {
        guard case .reviewing(let report) = state, !isClosed else { return }
        errorMessage = nil
        state = .sending(report)
        do {
            state = .sent(deleteAfter: try await api.send(report).deleteAfter)
            text = ""
        } catch ReportError.alreadyReported {
            state = .alreadyReported
        } catch ReportError.notAccepted(let message) {
            state = .reviewing(report)
            errorMessage = message
            isClosed = true
        } catch {
            state = .reviewing(report)
            if ErrorMessageMapper.isSessionExpired(error) { onSessionExpired(); return }
            errorMessage = ReportText.message(for: error)
        }
    }
}

enum ReportText {
    static let whatIsKept = "O serviço guarda a loja, o seu texto, a hora do envio e um código no lugar do seu nome. "
        + "O relato fica na fila da demonstração, não vai para fora dela. Passados 7 dias, é apagado no próximo uso do serviço."

    static func message(for error: Error) -> String {
        switch error as? ReportError {
        case .invalidLength?: return "Escreva de 10 a 500 caracteres."
        case .sensitiveText?: return "Não informe códigos, senhas ou números de cartão. Reescreva o relato."
        case .refused(let message)?, .notAccepted(let message)?: return message
        case .alreadyReported?: return "Você já enviou um relato sobre esta loja hoje."
        case .rateLimited?: return "Muitos envios seguidos. O relato não foi enviado. Aguarde um minuto."
        case .unavailable?: return "O serviço de relatos está indisponível. O relato não foi enviado."
        case .notSent?: return "Sua sessão foi renovada e o relato não foi enviado. Toque em Enviar relato de novo."
        case .unknownOutcome?:
            return "Não foi possível confirmar o envio. Se você enviar de novo e o relato já tiver chegado, ele não será duplicado."
        case nil: return ErrorMessageMapper.message(for: error)
        }
    }

    /// "2026-12-31" → "31/12/2026".
    static func day(_ iso: String) -> String {
        iso.split(separator: "-").reversed().joined(separator: "/")
    }
}
