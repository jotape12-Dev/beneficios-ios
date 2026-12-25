import XCTest
import BeneficiosCore
@testable import BeneficiosApp

/// API de diagnóstico programável: respostas em fila, gate opcional e registro dos pedidos.
final class FakeDiagnosisAPI: DiagnosisAPI, @unchecked Sendable {
    private let lock = NSLock()
    private var queue: [Result<DiagnosisResponse, Error>] = []
    private var _requests: [DiagnosisRequest] = []
    private var _streamCount = 0
    var gate: (@Sendable () async -> Void)?

    func enqueue(_ r: Result<DiagnosisResponse, Error>) { lock.withLock { queue.append(r) } }
    var requests: [DiagnosisRequest] { lock.withLock { _requests } }
    var streamCount: Int { lock.withLock { _streamCount } }

    func diagnose(_ request: DiagnosisRequest) async throws -> DiagnosisResponse {
        let (r, g) = lock.withLock { () -> (Result<DiagnosisResponse, Error>, (@Sendable () async -> Void)?) in
            _requests.append(request)
            return (queue.isEmpty ? .failure(DiagnosisError.network) : queue.removeFirst(), gate)
        }
        if let g { await g() }
        return try r.get()
    }

    func diagnoseStream(_ request: DiagnosisRequest) -> AsyncThrowingStream<DiagnosisStreamEvent, Error> {
        lock.withLock { _streamCount += 1 }
        return AsyncThrowingStream { $0.finish(throwing: DiagnosisError.streamUnavailable) }
    }

    func candidateAttempts(_ query: AttemptQuery) async throws -> DiagnosisAttemptsPage { throw DiagnosisError.network }
}

enum AFx {
    static let merchant = UUID(uuidString: "20000000-0000-0000-0000-000000000002")!

    static func summary(_ id: UUID = UUID(), _ status: AttemptStatus = .declined, reason: AttemptReason? = .categoryMismatch,
                        cents: Int64 = 8200) -> AttemptSummary {
        AttemptSummary(attemptId: id, status: status, reasonCode: reason, occurredAt: Fx.now, amountCents: cents,
                       currency: "BRL", walletCategory: "ALIMENTACAO", acceptedCategory: "REFEICAO",
                       merchantId: merchant, version: 1)
    }

    static func page(_ items: [AttemptSummary], next: String? = nil) -> AttemptPage {
        AttemptPage(asOf: Fx.now, items: items, nextCursor: next)
    }

    static func answer(_ outcome: DiagnosisOutcome = .explained, message: String = "Recusada por categoria.",
                       action: DiagnosisAction = .viewEligibleCategory, candidates: [DiagnosisCandidate] = [],
                       draft: SupportDraft? = nil, id: String = "req-1") -> DiagnosisResponse {
        DiagnosisResponse(requestId: id, outcome: outcome, status: .attempt(.declined), reasonCode: .categoryMismatch,
                          asOf: Fx.now, message: message, nextAction: action,
                          evidence: [.decision(id: "ev", fields: ["reasonCode"])], candidates: candidates, supportDraft: draft)
    }
}

@MainActor
final class AttemptsViewModelTests: XCTestCase {
    func testLoadsAndPaginatesWithOpaqueCursor() async {
        let api = MockBeneficiosAPI()
        let a = AFx.summary(), b = AFx.summary(cents: 100)
        api.enqueueAttempts(.success(AFx.page([a], next: "c1")))
        api.enqueueAttempts(.success(AFx.page([a, b])))
        let vm = AttemptsViewModel(api: api, diagnosis: nil, onSessionExpired: { XCTFail() })
        await vm.loadFirst()
        XCTAssertEqual(vm.items.map(\.attemptId), [a.attemptId])
        XCTAssertTrue(vm.hasMore)
        await vm.loadMore()
        XCTAssertEqual(vm.items.map(\.attemptId), [a.attemptId, b.attemptId], "dedup por attemptId")
        XCTAssertFalse(vm.hasMore)
        XCTAssertEqual(api.recordedAttemptQueries.map(\.cursor), [nil, "c1"])
    }

    func testEmptyAndErrorStates() async {
        let api = MockBeneficiosAPI()
        api.enqueueAttempts(.failure(APIError.network))
        api.enqueueAttempts(.success(AFx.page([])))
        let vm = AttemptsViewModel(api: api, diagnosis: nil, onSessionExpired: {})
        await vm.loadFirst()
        XCTAssertNotNil(vm.errorMessage)
        XCTAssertFalse(vm.hasLoaded)
        await vm.loadFirst()
        XCTAssertNil(vm.errorMessage)
        XCTAssertTrue(vm.hasLoaded)
        XCTAssertTrue(vm.items.isEmpty)
    }

    func testSessionExpiredDelegates() async {
        let api = MockBeneficiosAPI()
        api.enqueueAttempts(.failure(APIError.sessionExpired))
        var expired = 0
        let vm = AttemptsViewModel(api: api, diagnosis: nil, onSessionExpired: { expired += 1 })
        await vm.loadFirst()
        XCTAssertEqual(expired, 1)
        XCTAssertNil(vm.errorMessage, "sessão ≠ estado de compra")
    }

    func testResetClearsEverything() async {
        let api = MockBeneficiosAPI()
        api.enqueueAttempts(.success(AFx.page([AFx.summary()], next: "c")))
        let vm = AttemptsViewModel(api: api, diagnosis: nil, onSessionExpired: {})
        await vm.loadFirst()
        vm.reset()
        XCTAssertTrue(vm.items.isEmpty)
        XCTAssertNil(vm.nextCursor)
        XCTAssertFalse(vm.hasLoaded)
    }

    func testDetailWithoutDiagnosisServiceHidesFeature() {
        let vm = AttemptsViewModel(api: MockBeneficiosAPI(), diagnosis: nil, onSessionExpired: {})
        XCTAssertNil(vm.makeDetail(for: AFx.summary()).diagnosis)
    }

    func testDetailNotFoundMessage() async {
        let api = MockBeneficiosAPI()
        api.enqueueAttempt(.failure(APIError.notFound("x")))
        let detail = AttemptsViewModel(api: api, diagnosis: nil, onSessionExpired: {}).makeDetail(for: AFx.summary())
        await detail.load()
        XCTAssertEqual(detail.errorMessage, "Tentativa não encontrada.")
    }

    func testStatusTextNeverRelyOnColorAlone() {
        let all: [AttemptStatus] = [.approved, .declined, .pendingConfirmation, .expired, .exhausted, .reversed, .unrecognized("X")]
        XCTAssertEqual(Set(all.map(AttemptText.status)).count, all.count)
        XCTAssertTrue(AttemptText.rowAccessibility(AFx.summary()).hasPrefix("Recusada, R$"))
    }
}

@MainActor
final class DiagnosisViewModelTests: XCTestCase {
    let id = UUID()

    func make(_ api: FakeDiagnosisAPI, expired: @escaping () -> Void = {}) -> DiagnosisViewModel {
        DiagnosisViewModel(attemptId: id, runner: DiagnosisRunner(api: api, streaming: false), onSessionExpired: expired)
    }

    func testAskWithoutQuestionUsesDefaultAndAnswers() async {
        let api = FakeDiagnosisAPI()
        api.enqueue(.success(AFx.answer()))
        let vm = make(api)
        vm.ask()
        XCTAssertTrue(vm.isChecking)
        await vm.waitForCompletion()
        XCTAssertEqual(vm.response?.outcome, .explained)
        XCTAssertEqual(api.requests.first?.question, DiagnosisRequest.defaultQuestion)
        XCTAssertEqual(api.requests.first?.selector, .attempt(id))
    }

    func testSensitiveQuestionIsBlockedBeforeNetwork() async {
        let api = FakeDiagnosisAPI()
        let vm = make(api)
        vm.question = "meu código é 482913"
        vm.ask()
        await vm.waitForCompletion()
        XCTAssertNotNil(vm.questionError)
        XCTAssertEqual(vm.state, .idle)
        XCTAssertTrue(api.requests.isEmpty, "OTP nunca sai do aparelho")
    }

    func testCancelDiscardsLateResult() async {
        let api = FakeDiagnosisAPI()
        let (gate, release) = AsyncStream<Void>.makeStream()
        api.gate = { for await _ in gate { break } }
        api.enqueue(.success(AFx.answer()))
        let vm = make(api)
        vm.ask()
        while api.requests.isEmpty { await Task.yield() }
        vm.cancel()
        release.yield(())
        await vm.waitForCompletion()
        try? await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertEqual(vm.state, .idle, "resultado tardio descartado")
    }

    func testNewAskDiscardsOlderAnswer() async {
        let api = FakeDiagnosisAPI()
        let (gate, release) = AsyncStream<Void>.makeStream()
        api.gate = { for await _ in gate { break } }
        api.enqueue(.success(AFx.answer(message: "antiga", id: "old")))
        api.enqueue(.success(AFx.answer(message: "nova", id: "new")))
        let vm = make(api)
        vm.ask()
        while api.requests.count < 1 { await Task.yield() }
        vm.ask()
        while api.requests.count < 2 { await Task.yield() }
        release.yield(()); release.yield(())
        await vm.waitForCompletion()
        try? await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertEqual(vm.response?.requestId, "new")
    }

    func testNeedsSelectionThenSelectCandidate() async {
        let api = FakeDiagnosisAPI()
        let c1 = DiagnosisCandidate(attemptId: UUID(), occurredAt: Fx.now, amountCents: 8100)
        let c2 = DiagnosisCandidate(attemptId: UUID(), occurredAt: Fx.now, amountCents: 8100)
        api.enqueue(.success(AFx.answer(.needsSelection, action: .selectAttempt, candidates: [c1, c2])))
        api.enqueue(.success(AFx.answer()))
        let vm = make(api)
        vm.ask(); await vm.waitForCompletion()
        XCTAssertEqual(vm.response?.candidates.count, 2)
        vm.select(c2); await vm.waitForCompletion()
        XCTAssertEqual(api.requests.last?.selector, .attempt(c2.attemptId))
        XCTAssertEqual(vm.response?.outcome, .explained)
    }

    func testInsufficientEvidenceDraftIsDiscardable() async {
        let api = FakeDiagnosisAPI()
        let draft = SupportDraft(reference: "r", occurredAt: Fx.now, facts: ["f"], gap: "g", question: "q")
        api.enqueue(.success(AFx.answer(.insufficientEvidence, action: .reviewSupportDraft, draft: draft)))
        let vm = make(api)
        vm.ask(); await vm.waitForCompletion()
        XCTAssertNotNil(vm.response?.supportDraft)
        XCTAssertFalse(vm.draftDiscarded)
        vm.discardDraft()
        XCTAssertTrue(vm.draftDiscarded)
    }

    func testFailureKeepsRequestIdForSupport() async {
        let api = FakeDiagnosisAPI()
        api.enqueue(.failure(DiagnosisError.rateLimited(requestId: "rid-9")))
        let vm = make(api)
        vm.ask(); await vm.waitForCompletion()
        guard case .failed(let message, let rid) = vm.state else { return XCTFail("\(vm.state)") }
        XCTAssertEqual(rid, "rid-9")
        XCTAssertTrue(message.contains("minuto"))
    }

    func testSessionExpiredIsNotAPurchaseState() async {
        let api = FakeDiagnosisAPI()
        api.enqueue(.failure(APIError.sessionExpired))
        var expired = 0
        let vm = make(api) { expired += 1 }
        vm.ask(); await vm.waitForCompletion()
        XCTAssertEqual(expired, 1)
        XCTAssertEqual(vm.state, .idle)
    }

    func testPendingNextStepNeverAsksForCode() {
        let text = DiagnosisText.nextStep(.openOfficialFlow) ?? ""
        XCTAssertTrue(text.contains("não pede o código"))
    }
}

@MainActor
final class SelectionFocusTests: XCTestCase {
    func detail(_ id: UUID, cents: Int64, at date: Date, events: [AttemptEventType]) -> AttemptDetail {
        AttemptDetail(attemptId: id, status: .declined, reasonCode: .insufficientFunds, occurredAt: date, amountCents: cents,
                      currency: "BRL", walletCategory: "REFEICAO", acceptedCategory: "REFEICAO", merchantId: AFx.merchant,
                      version: 1, asOf: date, statusSource: .recorded, ruleVersion: "purchase-rules/1",
                      availableCentsAtDecision: 100, ledgerEntryId: nil, reversalLedgerEntryId: nil, pendingExpiresAt: nil,
                      events: events.enumerated().map { AttemptEvent(eventId: UUID(), sequence: $0.offset + 1, type: $0.element,
                                                                     status: .declined, reasonCode: nil, occurredAt: date, recordedAt: date) })
    }

    /// Mira (MÉDIA): após NEEDS_SELECTION, valor/data/histórico refletem a tentativa ESCOLHIDA.
    func testSelectingCandidateRefocusesHeaderAndHistory() async {
        let original = AFx.summary(cents: 8200)
        let chosenId = UUID()
        let chosenDate = Fx.now.addingTimeInterval(-3600)
        let api = MockBeneficiosAPI()
        api.enqueueAttempt(.success(detail(original.attemptId, cents: 8200, at: Fx.now, events: [.decided])))
        let diag = FakeDiagnosisAPI()
        let candidate = DiagnosisCandidate(attemptId: chosenId, occurredAt: chosenDate, amountCents: 8100)
        diag.enqueue(.success(AFx.answer(.needsSelection, action: .selectAttempt, candidates: [candidate])))
        diag.enqueue(.success(AFx.answer()))
        let vm = AttemptsViewModel(api: api, diagnosis: DiagnosisRunner(api: diag, streaming: false), onSessionExpired: {})
            .makeDetail(for: original)
        await vm.load()
        XCTAssertEqual(vm.header?.amountCents, 8200)
        vm.diagnosis!.ask(); await vm.diagnosis!.waitForCompletion()

        // O detalhe da escolhida demora: enquanto isso, NÃO se mostra o valor/data da original.
        api.enqueueAttempt(.success(detail(chosenId, cents: 8100, at: chosenDate, events: [.decided, .reversed])))
        vm.diagnosis!.select(candidate)
        XCTAssertEqual(vm.subjectId, chosenId)
        XCTAssertNil(vm.header, "sem dados de outra tentativa durante a troca")
        while vm.detail?.attemptId != chosenId { await Task.yield() }
        await vm.diagnosis!.waitForCompletion()
        XCTAssertEqual(vm.header?.attemptId, chosenId)
        XCTAssertEqual(vm.header?.amountCents, 8100)
        XCTAssertEqual(vm.header?.occurredAt, chosenDate)
        XCTAssertEqual(vm.detail?.events.map(\.type), [.decided, .reversed])
        XCTAssertEqual(api.recordedAttemptIds, [original.attemptId, chosenId])
        XCTAssertNil(vm.makeAlternatives, "alternativas seguem a tentativa em foco (saldo, não categoria)")
    }

    /// Mira IOS-M7-5: na pergunta geral, editar valor/data depois de escolher (e a consulta falhar) volta a valer.
    func testEditingFiltersAfterSelectionClearsChosenCandidate() async {
        let chosenId = UUID()
        let candidate = DiagnosisCandidate(attemptId: chosenId, occurredAt: Fx.now, amountCents: 8100)
        let diag = FakeDiagnosisAPI()
        diag.enqueue(.success(AFx.answer(.needsSelection, action: .selectAttempt, candidates: [candidate])))
        diag.enqueue(.failure(DiagnosisError.network))
        diag.enqueue(.success(AFx.answer()))
        let general = AttemptsViewModel(api: MockBeneficiosAPI(), diagnosis: DiagnosisRunner(api: diag, streaming: false),
                                        onSessionExpired: {}).makeGeneralDiagnosis()!
        general.amountInput = "81,00"
        general.ask(); await general.waitForCompletion()
        general.select(candidate); await general.waitForCompletion()
        guard case .failed = general.state else { return XCTFail("\(general.state)") }
        XCTAssertEqual(general.selectedCandidate, candidate)

        general.amountInput = "abc"
        XCTAssertNil(general.selectedCandidate, "valor editado descarta a escolha")
        general.ask()
        XCTAssertNotNil(general.questionError, "valor inválido é validado, não ignorado")
        XCTAssertEqual(diag.requests.count, 2)

        general.amountInput = "82,00"
        general.ask(); await general.waitForCompletion()
        guard case .filters(_, let cents)? = diag.requests.last?.selector else { return XCTFail("deveria usar filtros") }
        XCTAssertEqual(cents, 8200)

        // Data também descarta a escolha.
        general.select(candidate)
        general.cancel()
        general.date = Fx.now.addingTimeInterval(-86_400)
        XCTAssertNil(general.selectedCandidate)
    }

    /// Mira IOS-M7-1: depois da escolha, "Perguntar de novo" é sobre a ESCOLHIDA (pedidos A, B, B — nunca A, B, A).
    func testAskAgainAfterSelectionTargetsChosenAttempt() async {
        let original = AFx.summary(cents: 8200)
        let chosenId = UUID()
        let api = MockBeneficiosAPI()
        api.enqueueAttempt(.success(detail(original.attemptId, cents: 8200, at: Fx.now, events: [.decided])))
        api.enqueueAttempt(.success(detail(chosenId, cents: 8100, at: Fx.now, events: [.decided])))
        let diag = FakeDiagnosisAPI()
        let candidate = DiagnosisCandidate(attemptId: chosenId, occurredAt: Fx.now, amountCents: 8100)
        diag.enqueue(.success(AFx.answer(.needsSelection, action: .selectAttempt, candidates: [candidate])))
        diag.enqueue(.success(AFx.answer()))
        diag.enqueue(.success(AFx.answer()))
        let vm = AttemptsViewModel(api: api, diagnosis: DiagnosisRunner(api: diag, streaming: false), onSessionExpired: {})
            .makeDetail(for: original)
        await vm.load()
        let d = vm.diagnosis!
        d.ask(); await d.waitForCompletion()
        d.select(candidate); await d.waitForCompletion()
        d.ask(); await d.waitForCompletion()
        let targets = diag.requests.map { r -> UUID? in if case .attempt(let id) = r.selector { return id }; return nil }
        XCTAssertEqual(targets, [original.attemptId, chosenId, chosenId])
        while vm.detail?.attemptId != chosenId { await Task.yield() }
        XCTAssertEqual(vm.header?.attemptId, chosenId, "cabeçalho e pergunta tratam da mesma tentativa")
    }
}

@MainActor
final class CollaboratorCompositionTests: XCTestCase {
    func testCollaboratorGetsAttemptsAndLogoutDropsThem() async {
        let api = MockBeneficiosAPI()
        let runner = DiagnosisRunner(api: FakeDiagnosisAPI(), streaming: false)
        let root = RootViewModel(api: api, sessionStore: InMemorySessionStore(initialSession: Fx.session(.colaborador)),
                                 now: { Fx.now }, defaults: freshDefaults(self), diagnosis: runner)
        XCTAssertNotNil(root.attempts)
        XCTAssertNotNil(root.attempts?.diagnosis)
        root.logout()
        XCTAssertNil(root.attempts, "nada do diagnóstico da sessão anterior permanece")
    }

    func testOtherProfilesHaveNoAttempts() {
        for perfil in [Perfil.estabelecimento, .rh] {
            let root = RootViewModel(api: MockBeneficiosAPI(), sessionStore: InMemorySessionStore(initialSession: Fx.session(perfil)),
                                     now: { Fx.now }, defaults: freshDefaults(self))
            XCTAssertNil(root.attempts)
        }
    }
}
