import Foundation
import Observation
import BeneficiosCore

/// Tentativas recentes do colaborador (independente do extrato: recusa não vira lançamento).
@MainActor
@Observable
final class AttemptsViewModel {
    private let api: any AttemptsAPI
    private let onSessionExpired: () -> Void
    private let pageSize: Int
    private var generation = 0

    private(set) var items: [AttemptSummary] = []
    private(set) var asOf: Date?
    private(set) var nextCursor: String?
    private(set) var isLoading = false
    private(set) var isLoadingMore = false
    private(set) var errorMessage: String?
    private(set) var loadMoreError: String?
    private(set) var hasLoaded = false

    /// Fábrica do diagnóstico (nil = serviço não configurado: botão oculto).
    let diagnosis: DiagnosisRunner?
    /// Alternativas próximas (nil = serviço não configurado).
    let merchants: (any MerchantsAPI)?
    private let locationFactory: @MainActor () -> LocationProviding

    init(api: any AttemptsAPI, diagnosis: DiagnosisRunner?, merchants: (any MerchantsAPI)? = nil,
         location: @escaping @MainActor () -> LocationProviding = { CoreLocationProvider() },
         pageSize: Int = 20, onSessionExpired: @escaping () -> Void) {
        self.api = api
        self.diagnosis = diagnosis
        self.merchants = merchants
        self.locationFactory = location
        self.pageSize = pageSize
        self.onSessionExpired = onSessionExpired
    }

    var hasMore: Bool { nextCursor != nil }

    func loadFirst() async {
        generation += 1
        let gen = generation
        isLoading = true
        errorMessage = nil
        loadMoreError = nil
        defer { if gen == generation { isLoading = false } }
        do {
            let page = try await api.attempts(try AttemptQuery(limit: pageSize))
            guard gen == generation else { return }
            items = page.items
            asOf = page.asOf
            nextCursor = page.nextCursor
            hasLoaded = true
        } catch {
            if ErrorMessageMapper.isSessionExpired(error) { onSessionExpired(); return }
            guard gen == generation else { return }
            errorMessage = ErrorMessageMapper.message(for: error)
        }
    }

    func loadMore() async {
        guard let cursor = nextCursor, !isLoadingMore, !isLoading else { return }
        let gen = generation
        isLoadingMore = true
        loadMoreError = nil
        defer { isLoadingMore = false }
        do {
            let page = try await api.attempts(try AttemptQuery(limit: pageSize).next(cursor))
            guard gen == generation else { return }
            let known = Set(items.map(\.attemptId))
            items.append(contentsOf: page.items.filter { !known.contains($0.attemptId) })
            nextCursor = page.nextCursor
        } catch {
            if ErrorMessageMapper.isSessionExpired(error) { onSessionExpired(); return }
            guard gen == generation else { return }
            loadMoreError = ErrorMessageMapper.message(for: error)
        }
    }

    func makeDetail(for summary: AttemptSummary) -> AttemptDetailViewModel {
        let detail = AttemptDetailViewModel(summary: summary, api: api, diagnosis: diagnosis, onSessionExpired: onSessionExpired)
        // Alternativas só fazem sentido quando a recusa foi pela categoria do estabelecimento.
        if let merchants, summary.status == .declined, summary.reasonCode == .categoryMismatch {
            let category = summary.walletCategory, expired = onSessionExpired, factory = locationFactory
            detail.makeAlternatives = {
                AlternativesViewModel(category: category, api: merchants, location: factory(), onSessionExpired: expired)
            }
        }
        return detail
    }

    /// Logout/troca de usuário: nada da sessão anterior permanece.
    func reset() {
        generation += 1
        items = []; asOf = nil; nextCursor = nil; errorMessage = nil; loadMoreError = nil
        isLoading = false; isLoadingMore = false; hasLoaded = false
    }
}

@MainActor
@Observable
final class AttemptDetailViewModel {
    let summary: AttemptSummary
    private let api: any AttemptsAPI
    private let onSessionExpired: () -> Void
    private(set) var detail: AttemptDetail?
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    let diagnosis: DiagnosisViewModel?
    /// Presente quando "Ver alternativas próximas" se aplica a esta tentativa.
    var makeAlternatives: (@MainActor () -> AlternativesViewModel)?

    init(summary: AttemptSummary, api: any AttemptsAPI, diagnosis: DiagnosisRunner?, onSessionExpired: @escaping () -> Void) {
        self.summary = summary
        self.api = api
        self.onSessionExpired = onSessionExpired
        self.diagnosis = diagnosis.map { DiagnosisViewModel(attemptId: summary.attemptId, runner: $0, onSessionExpired: onSessionExpired) }
    }

    func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            detail = try await api.attempt(id: summary.attemptId)
        } catch {
            if ErrorMessageMapper.isSessionExpired(error) { onSessionExpired(); return }
            if case APIError.notFound = error { errorMessage = "Tentativa não encontrada." }
            else { errorMessage = ErrorMessageMapper.message(for: error) }
        }
    }
}

/// "Entender esta compra": pergunta opcional → progresso genérico → resultado verificado.
/// Cancelamento e navegação para trás descartam a resposta em voo; um novo pedido invalida o anterior.
@MainActor
@Observable
final class DiagnosisViewModel {
    enum State: Equatable {
        case idle
        case checking
        case answered(DiagnosisResponse)
        case failed(message: String, requestId: String?)
    }

    let attemptId: UUID
    private let runner: DiagnosisRunner
    private let onSessionExpired: () -> Void
    private var generation = 0
    private var task: Task<Void, Never>?

    var question = ""
    private(set) var state: State = .idle
    /// Rascunho de atendimento visível até o colaborador descartá-lo. Nunca é enviado automaticamente.
    private(set) var draftDiscarded = false
    private(set) var questionError: String?

    init(attemptId: UUID, runner: DiagnosisRunner, onSessionExpired: @escaping () -> Void) {
        self.attemptId = attemptId
        self.runner = runner
        self.onSessionExpired = onSessionExpired
    }

    var isChecking: Bool { state == .checking }
    var response: DiagnosisResponse? { if case .answered(let r) = state { return r }; return nil }

    func ask() { start(selecting: attemptId) }

    /// NEEDS_SELECTION: o colaborador escolhe o candidato; a pergunta é refeita para ele.
    func select(_ candidate: DiagnosisCandidate) { start(selecting: candidate.attemptId) }

    func cancel() {
        generation += 1
        task?.cancel(); task = nil
        if state == .checking { state = .idle }
    }

    func discardDraft() { draftDiscarded = true }

    /// Aguarda a tarefa corrente (testes).
    func waitForCompletion() async { await task?.value }

    private func start(selecting id: UUID) {
        questionError = nil
        let request: DiagnosisRequest
        do {
            request = try .forAttempt(id, question: question)
        } catch DiagnosisError.sensitiveQuestion {
            questionError = "Não informe códigos, senhas ou números de cartão. Reformule a pergunta."
            return
        } catch {
            questionError = "A pergunta deve ter até 500 caracteres."
            return
        }
        task?.cancel()
        generation += 1
        let gen = generation
        state = .checking
        draftDiscarded = false
        let runner = self.runner
        task = Task { [weak self] in
            do {
                let response = try await runner.run(request)
                guard let self, gen == self.generation, !Task.isCancelled else { return }
                self.state = .answered(response)
            } catch {
                guard let self, gen == self.generation, !Task.isCancelled, !(error is CancellationError) else { return }
                if ErrorMessageMapper.isSessionExpired(error) { self.state = .idle; self.onSessionExpired(); return }
                self.state = .failed(message: DiagnosisText.errorMessage(error), requestId: (error as? DiagnosisError)?.requestId)
            }
        }
    }
}
