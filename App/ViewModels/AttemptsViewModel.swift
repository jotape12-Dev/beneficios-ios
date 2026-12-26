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
    /// Relato de recusa (nil = serviço não configurado).
    private let reports: (any ReportsAPI)?
    private let locationFactory: @MainActor () -> LocationProviding

    init(api: any AttemptsAPI, diagnosis: DiagnosisRunner?, merchants: (any MerchantsAPI)? = nil,
         reports: (any ReportsAPI)? = nil,
         location: @escaping @MainActor () -> LocationProviding = { CoreLocationProvider() },
         pageSize: Int = 20, onSessionExpired: @escaping () -> Void) {
        self.api = api
        self.diagnosis = diagnosis
        self.merchants = merchants
        self.reports = reports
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

    /// "Perguntar sobre uma compra" (sem tentativa definida). nil sem serviço de diagnóstico.
    func makeGeneralDiagnosis() -> DiagnosisViewModel? {
        diagnosis.map { DiagnosisViewModel(attemptId: nil, runner: $0, onSessionExpired: onSessionExpired) }
    }

    /// "Por que meu saldo mudou?". nil sem serviço de diagnóstico.
    func makeBalanceChange() -> BalanceChangeViewModel? {
        diagnosis.map { BalanceChangeViewModel(runner: $0, onSessionExpired: onSessionExpired) }
    }

    func makeDetail(for summary: AttemptSummary) -> AttemptDetailViewModel {
        let detail = AttemptDetailViewModel(summary: summary, api: api, diagnosis: diagnosis, onSessionExpired: onSessionExpired)
        if let merchants {
            let expired = onSessionExpired, factory = locationFactory
            detail.alternativesFactory = { category in
                AlternativesViewModel(category: category, api: merchants, location: factory(), onSessionExpired: expired)
            }
        }
        if let reports {
            let expired = onSessionExpired
            detail.reportFactory = { ReportViewModel(header: $0, api: reports, onSessionExpired: expired) }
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
    /// Dados exibidos no topo: sempre da tentativa em foco (a original ou a escolhida em NEEDS_SELECTION).
    struct Header: Equatable {
        let attemptId: UUID
        let status: AttemptStatus
        let reason: AttemptReason?
        let amountCents: Int64
        let merchantId: UUID
        let occurredAt: Date
        let walletCategory: String
        let acceptedCategory: String
    }

    let summary: AttemptSummary
    private let api: any AttemptsAPI
    private let onSessionExpired: () -> Void
    /// Tentativa em foco. Muda quando o colaborador escolhe outro candidato no diagnóstico.
    private(set) var subjectId: UUID
    private(set) var detail: AttemptDetail?
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    private var loadGeneration = 0
    let diagnosis: DiagnosisViewModel?
    /// Fábrica de alternativas por categoria (nil = serviço não configurado).
    var alternativesFactory: (@MainActor (String) -> AlternativesViewModel)?
    var reportFactory: (@MainActor (Header) -> ReportViewModel)?

    init(summary: AttemptSummary, api: any AttemptsAPI, diagnosis: DiagnosisRunner?, onSessionExpired: @escaping () -> Void) {
        self.summary = summary
        self.subjectId = summary.attemptId
        self.api = api
        self.onSessionExpired = onSessionExpired
        self.diagnosis = diagnosis.map { DiagnosisViewModel(attemptId: summary.attemptId, runner: $0, onSessionExpired: onSessionExpired) }
        self.diagnosis?.onSelectAttempt = { [weak self] id in
            guard let self, self.switchFocus(to: id) else { return }
            Task { await self.load() }
        }
    }

    /// nil enquanto o detalhe da tentativa escolhida não chegou: a tela não mostra dados de OUTRA tentativa.
    var header: Header? {
        if let d = detail, d.attemptId == subjectId {
            return Header(attemptId: d.attemptId, status: d.status, reason: d.effectiveReason, amountCents: d.amountCents,
                          merchantId: d.merchantId, occurredAt: d.occurredAt, walletCategory: d.walletCategory,
                          acceptedCategory: d.acceptedCategory)
        }
        guard subjectId == summary.attemptId else { return nil }
        return Header(attemptId: summary.attemptId, status: summary.status, reason: summary.reasonCode,
                      amountCents: summary.amountCents, merchantId: summary.merchantId, occurredAt: summary.occurredAt,
                      walletCategory: summary.walletCategory, acceptedCategory: summary.acceptedCategory)
    }

    /// Alternativas só fazem sentido quando a recusa EM FOCO foi pela categoria do estabelecimento.
    var makeAlternatives: (@MainActor () -> AlternativesViewModel)? {
        guard let factory = alternativesFactory, let h = header, h.status == .declined, h.reason == .categoryMismatch else { return nil }
        let category = h.walletCategory
        return { factory(category) }
    }

    /// Relato só para recusa recente por categoria, sempre da tentativa EM FOCO.
    var makeReport: (@MainActor () -> ReportViewModel)? {
        guard let factory = reportFactory, let h = header, ReportViewModel.canReport(h) else { return nil }
        return { factory(h) }
    }

    /// Troca o foco IMEDIATAMENTE (a tela deixa de mostrar a tentativa anterior); o carregamento vem depois.
    @discardableResult
    func switchFocus(to id: UUID) -> Bool {
        guard id != subjectId else { return false }
        subjectId = id
        detail = nil
        errorMessage = nil
        return true
    }

    func focus(on id: UUID) async {
        if switchFocus(to: id) { await load() }
    }

    func load() async {
        loadGeneration += 1
        let gen = loadGeneration, id = subjectId
        isLoading = true
        errorMessage = nil
        defer { if gen == loadGeneration { isLoading = false } }
        do {
            let loaded = try await api.attempt(id: id)
            guard gen == loadGeneration, id == subjectId else { return }
            detail = loaded
        } catch {
            guard gen == loadGeneration else { return }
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

    /// nil = pergunta livre ("Perguntar sobre uma compra"): o serviço pode pedir seleção ou não achar evidência.
    let attemptId: UUID?
    private let runner: DiagnosisRunner
    private let onSessionExpired: () -> Void
    private var generation = 0
    private var task: Task<Void, Never>?

    /// Busca com páginas a consultar: o pedido que a abriu e onde ela parou.
    private struct Search {
        let request: DiagnosisRequest
        var cursor: String?
        var queries = 1
    }

    private var search: Search?
    private(set) var isContinuing = false
    /// Falha ao continuar. `restart`: o serviço recusou o cursor e só resta recomeçar.
    struct ContinueFailure: Equatable {
        let message: String
        let restart: Bool
        let requestId: String?
    }
    private(set) var continueFailure: ContinueFailure? {
        didSet { if let continueFailure { Announcer.post("Erro: \(continueFailure.message)") } }
    }

    var question = "" { didSet { if question != oldValue { dropSearch() } } }
    private(set) var state: State = .idle {
        didSet {
            switch state {
            case .answered(let r): Announcer.post(r.message)
            case .failed(let message, _): Announcer.post("Erro: \(message)")
            case .idle, .checking: break
            }
        }
    }
    /// Avisa o detalhe para trocar o foco quando o colaborador escolhe outro candidato.
    var onSelectAttempt: ((UUID) -> Void)?
    /// Rascunho de atendimento visível até o colaborador descartá-lo. Nunca é enviado automaticamente.
    private(set) var draftDiscarded = false
    private(set) var questionError: String? {
        didSet { if let questionError { Announcer.post("Erro: \(questionError)") } }
    }

    /// Pergunta livre: valor (texto pt-BR) e data opcionais viram `filters` (data no fuso do serviço).
    /// Editar valor/data descarta a escolha anterior: a próxima pergunta volta a usar (e validar) os filtros.
    var amountInput = "" { didSet { if amountInput != oldValue { selectedCandidate = nil; dropSearch() } } }
    var date = Date() { didSet { if date != oldValue { selectedCandidate = nil; dropSearch() } } }
    /// Candidato escolhido em NEEDS_SELECTION: a tela mostra o valor/data DELE.
    private(set) var selectedCandidate: DiagnosisCandidate?

    init(attemptId: UUID?, runner: DiagnosisRunner, onSessionExpired: @escaping () -> Void) {
        self.attemptId = attemptId
        self.runner = runner
        self.onSessionExpired = onSessionExpired
    }

    var isChecking: Bool { state == .checking }
    var response: DiagnosisResponse? { if case .answered(let r) = state { return r }; return nil }

    /// Tentativa sobre a qual a próxima pergunta é feita: a escolhida em NEEDS_SELECTION, senão a original.
    /// Mantém pergunta e cabeçalho sobre a MESMA tentativa ("Perguntar de novo" não volta à original).
    var focusedAttemptId: UUID? { selectedCandidate?.attemptId ?? attemptId }

    var canContinue: Bool { search?.cursor != nil }
    /// Só depois da primeira continuação: a mensagem do serviço pode se repetir, e a tela pareceria parada.
    var searchQueries: Int? { search.flatMap { $0.queries > 1 ? $0.queries : nil } }
    /// Resultado de busca sem compra explicada: dá para trocar pergunta, valor ou data.
    var canChangeSearch: Bool {
        guard attemptId == nil, selectedCandidate == nil, let outcome = response?.outcome else { return false }
        return outcome == .needsSelection || outcome == .insufficientEvidence
    }

    func ask() { start(selecting: focusedAttemptId) }

    /// Volta aos campos, preenchidos. A próxima busca começa do início.
    func changeSearch() {
        dropSearch()
        state = .idle
    }

    /// Consulta as próximas páginas com a pergunta e os filtros que abriram a busca. Uma consulta por toque.
    /// Em falha, as opções e o ponto da busca ficam.
    func continueSearch() {
        guard let current = search, let cursor = current.cursor, let shown = response, !isContinuing else { return }
        generation += 1
        let gen = generation
        isContinuing = true
        continueFailure = nil
        let runner = self.runner
        task = Task { [weak self] in
            do {
                let next = try await runner.run(current.request.continuing(from: cursor))
                guard let self, gen == self.generation, !Task.isCancelled else { return }
                self.isContinuing = false
                self.search?.cursor = next.candidatesNextCursor
                self.search?.queries += 1
                self.state = .answered(next.continuing(shown.candidates, endMessage: DiagnosisText.searchEnded))
            } catch {
                guard let self, gen == self.generation, !Task.isCancelled, !(error is CancellationError) else { return }
                self.isContinuing = false
                if ErrorMessageMapper.isSessionExpired(error) { self.dropSearch(); self.state = .idle; self.onSessionExpired(); return }
                let requestId = (error as? DiagnosisError)?.requestId
                // A pergunta e os filtros já foram aceitos: 422 aqui é o cursor.
                if case DiagnosisError.invalidInput? = error as? DiagnosisError {
                    self.search?.cursor = nil
                    self.continueFailure = ContinueFailure(message: DiagnosisText.searchRestart, restart: true, requestId: requestId)
                } else {
                    self.continueFailure = ContinueFailure(message: DiagnosisText.errorMessage(error), restart: false, requestId: requestId)
                }
            }
        }
    }

    /// O cursor só vale para a pergunta e os filtros que o geraram.
    private func dropSearch() {
        if isContinuing { generation += 1; task?.cancel(); task = nil; isContinuing = false }
        search = nil
        continueFailure = nil
    }

    /// NEEDS_SELECTION: o colaborador escolhe o candidato; a pergunta é refeita para ele.
    func select(_ candidate: DiagnosisCandidate) {
        selectedCandidate = candidate
        onSelectAttempt?(candidate.attemptId)
        start(selecting: candidate.attemptId)
    }

    func cancel() {
        generation += 1
        task?.cancel(); task = nil
        isContinuing = false
        if state == .checking { state = .idle }
    }

    func discardDraft() { draftDiscarded = true }

    /// Aguarda a tarefa corrente (testes).
    func waitForCompletion() async { await task?.value }

    private func start(selecting id: UUID?) {
        questionError = nil
        let request: DiagnosisRequest
        do {
            if let id {
                request = try .forAttempt(id, question: question)
            } else {
                let amount = amountInput.trimmingCharacters(in: .whitespaces)
                let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
                var selector = DiagnosisRequest.Selector.none
                if !amount.isEmpty {
                    guard let cents = Money.parse(amount), cents > 0 else {
                        questionError = AmountInput.help(for: amount) ?? AmountInput.formatHelp
                        return
                    }
                    selector = .filters(localDate: DiagnosisRequest.localDate(date), amountCents: cents)
                }
                request = try DiagnosisRequest(question: q.isEmpty ? DiagnosisRequest.defaultQuestion : q, selector: selector)
            }
        } catch DiagnosisError.sensitiveQuestion {
            questionError = "Não informe códigos, senhas ou números de cartão. Reformule a pergunta."
            return
        } catch {
            questionError = "A pergunta deve ter até 500 caracteres."
            return
        }
        dropSearch()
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
                if let cursor = response.candidatesNextCursor { self.search = Search(request: request, cursor: cursor) }
                self.state = .answered(response)
            } catch {
                guard let self, gen == self.generation, !Task.isCancelled, !(error is CancellationError) else { return }
                if ErrorMessageMapper.isSessionExpired(error) { self.state = .idle; self.onSessionExpired(); return }
                self.state = .failed(message: DiagnosisText.errorMessage(error), requestId: (error as? DiagnosisError)?.requestId)
            }
        }
    }
}
