import XCTest
import BeneficiosCore
@testable import BeneficiosApp

/// Caminhos de erro sem teste até a medição de cobertura (paginação de tentativas, pergunta longa, localização inválida).
@MainActor
final class ErrorPathsTests: XCTestCase {
    /// Falha na 2ª página: a lista e o cursor ficam; a mensagem é da página; repetir continua do mesmo cursor.
    func testAttemptsLoadMoreFailureKeepsItemsAndRetriesSameCursor() async {
        let api = MockBeneficiosAPI()
        let a = AFx.summary(), b = AFx.summary(cents: 100)
        api.enqueueAttempts(.success(AFx.page([a], next: "c1")))
        api.enqueueAttempts(.failure(APIError.network))
        api.enqueueAttempts(.success(AFx.page([b])))
        let vm = AttemptsViewModel(api: api, diagnosis: nil, onSessionExpired: { XCTFail("rede não é sessão") })
        await vm.loadFirst()
        await vm.loadMore()
        XCTAssertEqual(vm.items.map(\.attemptId), [a.attemptId])
        XCTAssertEqual(vm.nextCursor, "c1")
        XCTAssertNotNil(vm.loadMoreError)
        XCTAssertNil(vm.errorMessage, "erro da página não substitui a lista")
        await vm.loadMore()
        XCTAssertEqual(vm.items.map(\.attemptId), [a.attemptId, b.attemptId])
        XCTAssertNil(vm.loadMoreError)
        let cursors = api.recordedAttemptQueries.map(\.cursor)
        XCTAssertEqual(cursors, [nil, "c1", "c1"])
    }

    /// Sessão expirada na paginação volta ao login e não vira mensagem de erro de página.
    func testAttemptsLoadMoreSessionExpiredDelegates() async {
        let api = MockBeneficiosAPI()
        api.enqueueAttempts(.success(AFx.page([AFx.summary()], next: "c1")))
        api.enqueueAttempts(.failure(APIError.sessionExpired))
        var expired = 0
        let vm = AttemptsViewModel(api: api, diagnosis: nil, onSessionExpired: { expired += 1 })
        await vm.loadFirst()
        await vm.loadMore()
        XCTAssertEqual(expired, 1)
        XCTAssertNil(vm.loadMoreError)
    }

    /// Limite exato: 500 caracteres é aceito e enviado; 501 é recusado.
    func testQuestionWithExactly500CharactersIsSent() async {
        let api = FakeDiagnosisAPI()
        api.enqueue(.success(AFx.answer()))
        let vm = DiagnosisViewModel(attemptId: UUID(), runner: DiagnosisRunner(api: api, streaming: false), onSessionExpired: {})
        let question = String(repeating: "a", count: 500)
        vm.question = question
        vm.ask()
        await vm.waitForCompletion()
        XCTAssertNil(vm.questionError)
        XCTAssertEqual(api.requests.count, 1)
        XCTAssertEqual(api.requests.first?.question, question)
    }

    /// Pergunta acima de 500 caracteres é recusada no aparelho, com mensagem própria e sem rede.
    func testQuestionOver500CharactersIsRejectedLocally() async {
        let api = FakeDiagnosisAPI()
        let vm = DiagnosisViewModel(attemptId: UUID(), runner: DiagnosisRunner(api: api, streaming: false), onSessionExpired: {})
        vm.question = String(repeating: "a", count: 501)
        vm.ask()
        await vm.waitForCompletion()
        XCTAssertEqual(vm.questionError, "A pergunta deve ter até 500 caracteres.")
        XCTAssertEqual(vm.state, .idle)
        XCTAssertTrue(api.requests.isEmpty)
    }

    /// Coordenada fora da faixa (sensor com defeito) vira erro legível, sem chamar o serviço.
    func testInvalidCoordinateFailsWithoutCallingService() async {
        let api = FakeMerchantsAPI()
        let vm = AlternativesViewModel(category: "REFEICAO", api: api,
                                       location: FakeLocation(.located(latitude: 123, longitude: -46.6)), onSessionExpired: {})
        await vm.searchNearMe()
        guard case .failed(let message) = vm.state else { return XCTFail("\(vm.state)") }
        XCTAssertFalse(message.isEmpty)
        XCTAssertTrue(api.queries.isEmpty)
        XCTAssertNil(vm.searchedArea)
    }
}
