import XCTest
import BeneficiosCore
@testable import BeneficiosApp

/// "Restam páginas. Continue a busca": o app continua do cursor devolvido, com a mesma pergunta e os mesmos filtros.
@MainActor
final class SearchContinuationTests: XCTestCase {
    private let api = FakeDiagnosisAPI()
    private var expired = 0
    private lazy var vm = DiagnosisViewModel(attemptId: nil, runner: DiagnosisRunner(api: api, streaming: false)) { [unowned self] in
        expired += 1
    }

    private func candidate(_ id: UUID = UUID()) -> DiagnosisCandidate {
        DiagnosisCandidate(attemptId: id, occurredAt: Fx.now, amountCents: 8100)
    }

    private func result(_ candidates: [DiagnosisCandidate] = [], next: String? = nil, id: String = "req") -> DiagnosisResponse {
        let empty = candidates.isEmpty
        let draft = SupportDraft(reference: id, occurredAt: Fx.now, facts: ["f"], gap: "g", question: "q")
        return DiagnosisResponse(
            requestId: id, outcome: empty ? .insufficientEvidence : .needsSelection,
            message: !empty ? "Confirme a tentativa." : next == nil ? "Nenhuma tentativa correspondente." : "Restam páginas.",
            nextAction: !empty ? .selectAttempt : next == nil ? .reviewSupportDraft : .none,
            candidates: candidates, candidatesHasMore: next != nil, candidatesNextCursor: next,
            supportDraft: empty && next == nil ? draft : nil)
    }

    private func search(_ first: DiagnosisResponse) async {
        api.enqueue(.success(first))
        vm.question = "cadê minha compra?"
        vm.amountInput = "81,00"
        vm.ask(); await vm.waitForCompletion()
    }

    private func next(_ outcome: Result<DiagnosisResponse, Error>) async {
        api.enqueue(outcome)
        vm.continueSearch(); await vm.waitForCompletion()
    }

    func testContinuesWithSameQuestionFiltersAndCursorUntilFound() async {
        await search(result(next: "c1"))
        XCTAssertTrue(vm.canContinue)
        XCTAssertNil(vm.searchQueries)
        await next(.success(result(next: "c2")))
        XCTAssertEqual(vm.searchQueries, 2, "a mensagem se repete; a contagem mostra que andou")
        let found = candidate()
        await next(.success(result([found])))
        XCTAssertEqual(vm.response?.candidates, [found])
        XCTAssertFalse(vm.canContinue)
        XCTAssertEqual(api.requests.map(\.cursor), [nil, "c1", "c2"])
        XCTAssertEqual(Set(api.requests.map(\.question)), ["cadê minha compra?"])
        XCTAssertTrue(api.requests.allSatisfy { $0.selector == api.requests[0].selector })
        guard case .filters(_, 8100) = api.requests[0].selector else { return XCTFail("sem filtro") }
    }

    func testEmptyUntilTheEndKeepsServiceAnswerAndDraft() async {
        await search(result(next: "c1"))
        await next(.success(result()))
        XCTAssertEqual(vm.response?.message, "Nenhuma tentativa correspondente.")
        XCTAssertNotNil(vm.response?.supportDraft)
        XCTAssertFalse(vm.canContinue)
        XCTAssertTrue(vm.canChangeSearch)
    }

    func testKeepsShownOptionsWithoutRepeating() async {
        let a = candidate(), b = candidate()
        await search(result([a], next: "c1"))
        await next(.success(result([a, b], next: "c2")))
        XCTAssertEqual(vm.response?.candidates, [a, b])
        await next(.success(result(next: "c3")))
        XCTAssertEqual(vm.response?.candidates, [a, b])
        XCTAssertTrue(vm.canContinue)
        await next(.success(result()))
        XCTAssertEqual(vm.response?.candidates, [a, b])
        XCTAssertEqual(vm.response?.message, DiagnosisText.searchEnded, "não diz que nada foi encontrado")
        XCTAssertNil(vm.response?.supportDraft)
        XCTAssertEqual(vm.response?.nextAction, .selectAttempt)
    }

    func testEditingAnyFieldInvalidatesCursor() async {
        let edits: [(DiagnosisViewModel) -> Void] = [
            { $0.amountInput = "81,01" }, { $0.date = Fx.now }, { $0.question = "outra pergunta" }
        ]
        for edit in edits {
            await search(result(next: "c1"))
            XCTAssertTrue(vm.canContinue)
            edit(vm)
            XCTAssertFalse(vm.canContinue)
            let sent = api.requests.count
            vm.continueSearch(); await vm.waitForCompletion()
            XCTAssertEqual(api.requests.count, sent, "cursor antigo não é enviado")
        }
    }

    func testChangeSearchKeepsFieldsAndRestarts() async {
        await search(result(next: "c1"))
        vm.changeSearch()
        XCTAssertEqual(vm.state, .idle)
        XCTAssertEqual(vm.amountInput, "81,00")
        vm.amountInput = "81,01"
        api.enqueue(.success(result()))
        vm.ask(); await vm.waitForCompletion()
        XCTAssertNil(api.requests.last?.cursor)
        guard case .filters(_, 8101) = api.requests.last?.selector else { return XCTFail("filtro antigo") }
    }

    func testEditDuringContinuationDiscardsLateAnswer() async {
        await search(result(next: "c1"))
        let (gate, release) = AsyncStream<Void>.makeStream()
        api.gate = { for await _ in gate { break } }
        api.enqueue(.success(result([candidate()])))
        vm.continueSearch()
        XCTAssertTrue(vm.isContinuing)
        while api.requests.count < 2 { await Task.yield() }
        vm.amountInput = "81,01"
        XCTAssertFalse(vm.isContinuing)
        release.yield(())
        try? await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertEqual(vm.response?.candidates, [])
    }

    func testDoubleTapSendsOneRequest() async {
        await search(result(next: "c1"))
        api.enqueue(.success(result(next: "c2")))
        vm.continueSearch(); vm.continueSearch(); await vm.waitForCompletion()
        XCTAssertEqual(api.requests.count, 2)
    }

    func testTemporaryFailureKeepsOptionsAndRetriesSameCursor() async {
        let a = candidate()
        await search(result([a], next: "c1"))
        await next(.failure(DiagnosisError.unavailable(requestId: "rid-1")))
        XCTAssertEqual(vm.response?.candidates, [a])
        XCTAssertEqual(vm.continueFailure?.restart, false)
        XCTAssertEqual(vm.continueFailure?.requestId, "rid-1")
        await next(.success(result()))
        XCTAssertNil(vm.continueFailure)
        XCTAssertEqual(api.requests.map(\.cursor), [nil, "c1", "c1"])
    }

    func testRejectedCursorOffersOnlyRestart() async {
        await search(result(next: "c1"))
        await next(.failure(DiagnosisError.invalidInput(message: "Entrada inválida.", requestId: nil)))
        XCTAssertEqual(vm.continueFailure?.restart, true)
        XCTAssertEqual(vm.continueFailure?.message, DiagnosisText.searchRestart)
        XCTAssertFalse(vm.canContinue)
        api.enqueue(.success(result(next: "novo")))
        vm.ask(); await vm.waitForCompletion()
        XCTAssertNil(api.requests.last?.cursor)
        XCTAssertNil(vm.continueFailure)
        XCTAssertTrue(vm.canContinue)
    }

    func testSessionExpiredEndsSearch() async {
        await search(result(next: "c1"))
        await next(.failure(APIError.sessionExpired))
        XCTAssertEqual(expired, 1)
        XCTAssertFalse(vm.canContinue)
    }

    func testChoosingOptionDropsCursor() async {
        let a = candidate()
        await search(result([a], next: "c1"))
        api.enqueue(.success(AFx.answer()))
        vm.select(a); await vm.waitForCompletion()
        XCTAssertEqual(api.requests.last?.selector, .attempt(a.attemptId))
        XCTAssertNil(api.requests.last?.cursor, "o serviço recusa attemptId com cursor")
        XCTAssertFalse(vm.canContinue)
        XCTAssertFalse(vm.canChangeSearch)
    }

    func testLeavingScreenStopsContinuation() async {
        await search(result(next: "c1"))
        api.enqueue(.success(result(next: "c2")))
        vm.continueSearch(); vm.cancel()
        XCTAssertFalse(vm.isContinuing)
        XCTAssertTrue(vm.canContinue, "de volta à tela, continua do mesmo ponto")
    }

    func testAnnouncesResultAndFailure() async {
        let original = Announcer.post
        defer { Announcer.post = original }
        var said: [String] = []
        await search(result(next: "c1"))
        Announcer.post = { said.append($0) }
        await next(.failure(DiagnosisError.network))
        await next(.success(result()))
        XCTAssertEqual(said.count, 2)
        XCTAssertTrue(said[0].hasPrefix("Erro: "))
        XCTAssertEqual(said[1], "Nenhuma tentativa correspondente.")
    }
}
