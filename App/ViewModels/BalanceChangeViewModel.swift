import Foundation
import Observation
import BeneficiosCore

/// "Por que meu saldo mudou?": abrir a tela pergunta uma vez. Depois disso, só um toque pergunta de novo.
@MainActor
@Observable
final class BalanceChangeViewModel {
    enum State: Equatable {
        case idle
        case checking
        case answered(DiagnosisResponse, BalanceStatement)
        /// O serviço entendeu a pergunta e disse que não conseguiu responder.
        case unanswered(message: String)
        /// Serviço anterior à resposta de saldo: ele trata a pergunta como sendo sobre uma compra.
        case unsupported
        case failed(message: String, requestId: String?)
    }

    private let runner: DiagnosisRunner
    private let onSessionExpired: () -> Void
    private(set) var state: State = .idle {
        didSet {
            switch state {
            case .answered(let response, _): Announcer.post(response.message)
            case .unanswered(let message): Announcer.post(message)
            case .unsupported: Announcer.post(StatementText.unsupported)
            case .failed(let message, _): Announcer.post("Erro: \(message)")
            case .idle, .checking: break
            }
        }
    }

    init(runner: DiagnosisRunner, onSessionExpired: @escaping () -> Void) {
        self.runner = runner
        self.onSessionExpired = onSessionExpired
    }

    func askOnOpen() async {
        if state == .idle { await ask() }
    }

    func ask() async {
        guard state != .checking else { return }
        state = .checking
        do {
            state = Self.state(for: try await runner.runOnce(try .aboutBalance()))
        } catch {
            if Task.isCancelled || error is CancellationError { state = .idle; return }
            if ErrorMessageMapper.isSessionExpired(error) { state = .idle; onSessionExpired(); return }
            state = .failed(message: DiagnosisText.balanceErrorMessage(error), requestId: (error as? DiagnosisError)?.requestId)
        }
    }

    static func state(for r: DiagnosisResponse) -> State {
        if let statement = r.statement { return .answered(r, statement) }
        // Só a resposta de saldo vem sem compra, sem opções e sem próxima ação.
        let aboutPurchase = r.attemptId != nil || !r.candidates.isEmpty || r.candidatesHasMore || r.supportDraft != nil
        if r.outcome == .insufficientEvidence, r.nextAction == .none, !aboutPurchase { return .unanswered(message: r.message) }
        return .unsupported
    }
}
