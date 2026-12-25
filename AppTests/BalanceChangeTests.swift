import XCTest
import BeneficiosCore
@testable import BeneficiosApp

@MainActor
final class BalanceChangeTests: XCTestCase {
    typealias Movement = BalanceStatement.Movement
    let day = ISO8601DateFormatter().date(from: "2026-12-25T01:30:00Z")! // 24/12, 22:30 em São Paulo

    func statement(complete: Bool = true) -> BalanceStatement {
        BalanceStatement(id: "wallet-statement", since: day, complete: complete, wallets: [
            .init(walletCategory: "refeição", openingCents: complete ? 5000 : nil, currentCents: 13200, movements: [])
        ])
    }

    func answer(_ outcome: DiagnosisOutcome = .explained, _ evidence: [DiagnosisEvidence] = [], action: DiagnosisAction = .viewWallet,
                candidates: [DiagnosisCandidate] = [], more: Bool = false, draft: SupportDraft? = nil,
                attempt: UUID? = nil) -> DiagnosisResponse {
        DiagnosisResponse(requestId: "r", outcome: outcome, attemptId: attempt, asOf: day, message: "Texto do serviço.",
                          nextAction: action, evidence: evidence, candidates: candidates, candidatesHasMore: more, supportDraft: draft)
    }

    func make(_ api: FakeDiagnosisAPI, expired: @escaping () -> Void = {}) -> BalanceChangeViewModel {
        BalanceChangeViewModel(runner: DiagnosisRunner(api: api), onSessionExpired: expired)
    }

    func testOpeningAsksOnceWithoutAnySelector() async {
        let api = FakeDiagnosisAPI()
        let response = answer(.explained, [.statement(statement())])
        api.enqueue(.success(response))
        let vm = make(api)
        await vm.askOnOpen()
        await vm.askOnOpen()
        XCTAssertEqual(vm.state, .answered(response, statement()))
        XCTAssertEqual(api.requests.map(\.question), ["Por que meu saldo mudou?"])
        XCTAssertEqual(api.requests.map(\.selector), [.none])
        XCTAssertNil(api.requests[0].cursor)
    }

    func testFailureNeverAsksAgainAlone() async {
        let errors: [DiagnosisError] = [.unavailable(requestId: "abc"), .streamUnavailable, .connectionDropped, .network, .decoding,
                                        .server(500), .rateLimited(requestId: nil)]
        for error in errors {
            let api = FakeDiagnosisAPI()
            api.enqueue(.failure(error))
            let vm = make(api)
            await vm.askOnOpen()
            await vm.askOnOpen()
            guard case .failed(let message, let id) = vm.state else { XCTFail("\(error)"); continue }
            XCTAssertEqual(api.requests.count, 1, "\(error)")
            XCTAssertEqual(api.streamCount, 0, "o stream refaz a consulta pela rota normal")
            XCTAssertEqual(id, error.requestId)
            XCTAssertFalse(message.contains("compra"), message)
            api.enqueue(.success(answer(.explained, [.statement(statement())])))
            await vm.ask()
            XCTAssertEqual(api.requests.count, 2, "só o toque pergunta de novo")
            guard case .answered = vm.state else { XCTFail("\(error)"); continue }
        }
    }

    func testCouldNotCheckIsNotAnOldService() {
        XCTAssertEqual(BalanceChangeViewModel.state(for: answer(.insufficientEvidence, action: .none)),
                       .unanswered(message: "Texto do serviço."))
        let candidate = DiagnosisCandidate(attemptId: UUID(), occurredAt: day, amountCents: 1)
        let draft = SupportDraft(reference: "r", occurredAt: day, facts: [], gap: "", question: "")
        for old in [answer(.needsSelection, action: .selectAttempt, candidates: [candidate]),
                    answer(.insufficientEvidence, action: .reviewSupportDraft, draft: draft),
                    answer(.insufficientEvidence, action: .none, more: true),
                    answer(.outOfScope, action: .none),
                    answer(.explained, action: .none, attempt: UUID()),
                    answer(.explained, [.unrecognized(type: "NOVO")])] {
            XCTAssertEqual(BalanceChangeViewModel.state(for: old), .unsupported, "\(old.outcome)")
        }
    }

    func testDeadSessionEndsIt() async {
        let api = FakeDiagnosisAPI()
        api.enqueue(.failure(APIError.sessionExpired))
        var expired = 0
        await make(api, expired: { expired += 1 }).askOnOpen()
        XCTAssertEqual(expired, 1)
    }

    func testLeavingDiscardsTheAnswer() async {
        let api = FakeDiagnosisAPI()
        api.gate = { try? await Task.sleep(for: .seconds(30)) }
        api.enqueue(.failure(CancellationError()))
        let vm = make(api)
        let task = Task { await vm.askOnOpen() }
        while api.requests.isEmpty { await Task.yield() }
        XCTAssertEqual(vm.state, .checking)
        task.cancel()
        await task.value
        XCTAssertEqual(vm.state, .idle)
    }

    func testEntryNeedsService() {
        let api = MockBeneficiosAPI()
        XCTAssertNil(AttemptsViewModel(api: api, diagnosis: nil, onSessionExpired: {}).makeBalanceChange())
        XCTAssertNotNil(AttemptsViewModel(api: api, diagnosis: DiagnosisRunner(api: FakeDiagnosisAPI()), onSessionExpired: {}).makeBalanceChange())
    }

    func testMovementTexts() {
        let shop = "Restaurante Oeste 13"
        let linked = Movement(entryId: 3, kind: .reversal, amountCents: 1200, occurredAt: day, demoShopName: shop,
                              reversedEntryId: 2, reversedOccurredAt: day.addingTimeInterval(-3600))
        XCTAssertEqual(StatementText.details(linked),
                       [DateFormatting.formatService(day), "\(shop) (nome fictício da demo)",
                        "Devolve a compra de \(DateFormatting.formatService(day.addingTimeInterval(-3600)))"])
        XCTAssertTrue(DateFormatting.formatService(day).hasPrefix("24/12/2026"), "dia de São Paulo, como no texto do serviço")
        let loose = Movement(entryId: 4, kind: .reversal, amountCents: 1, occurredAt: day, reversedEntryId: 1)
        XCTAssertEqual(StatementText.details(loose).last, "Compra original fora do trecho consultado")
        XCTAssertEqual(StatementText.details(Movement(entryId: 1, kind: .credit, amountCents: 1, occurredAt: day)).count, 1)
        XCTAssertEqual([MovementKind.credit, .purchase, .reversal, .unrecognized("X")].map(StatementText.sign), ["+ ", "− ", "+ ", ""])
        XCTAssertEqual(StatementText.wallet(statement().wallets[0]), "Refeição")
        XCTAssertEqual(DiagnosisText.source(.statement(statement())), "Saldo e extrato das suas carteiras")
    }

    func testOnlyFirstLineOfALongMessageIsEmphasized() {
        let long = DiagnosisMessage.styled("Suas carteiras:\nRefeição: de R$ 1,00 para R$ 2,00.\nFim.")
        XCTAssertEqual(String(long.characters), "Suas carteiras:\nRefeição: de R$ 1,00 para R$ 2,00.\nFim.")
        let emphasized = long.runs.filter { $0.font != nil }.map { String(long[$0.range].characters) }
        XCTAssertEqual(emphasized, ["Suas carteiras:"])
        XCTAssertEqual(DiagnosisMessage.styled("Uma linha.").runs.count, 1)
    }
}
