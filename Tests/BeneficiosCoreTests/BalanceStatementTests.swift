import XCTest
@testable import BeneficiosCore

/// Respostas reais da stack local: BI bf24fae e, para o serviço antigo, 16ff87c.
final class BalanceStatementTests: XCTestCase {
    func makeAPI() -> URLSessionDiagnosisAPI {
        URLSessionDiagnosisAPI(baseURL: URL(string: "http://127.0.0.1:18000")!, session: FakeURLProtocol.makeSession(),
                               tokenProvider: { "tok" })
    }

    func testRealStatementKeepsWhatTheServiceSent() async throws {
        let fixture = try Fixture.load("diag_200_saldo")
        FakeURLProtocol.reset([fixture.reply])
        let response = try await DiagnosisRunner(api: makeAPI()).runOnce(try .aboutBalance())
        let sent = try JSONSerialization.jsonObject(with: FakeURLProtocol.requests[0].httpBody!) as! [String: Any]
        XCTAssertEqual(Set(sent.keys), ["question", "locale"], "sem valor, data ou tentativa")
        XCTAssertEqual(FakeURLProtocol.requests[0].url?.path, "/v1/diagnoses")

        let statement = try XCTUnwrap(response.statement)
        let raw = ((fixture.bodyJSON["evidence"] as! [[String: Any]])[0]["wallets"] as! [[String: Any]])
        XCTAssertTrue(statement.complete)
        XCTAssertEqual(statement.wallets.map(\.walletCategory), raw.map { $0["walletCategory"] as? String })
        XCTAssertEqual(statement.wallets.map(\.currentCents), raw.map { $0["currentCents"] as! Int64 })
        XCTAssertEqual(statement.wallets.map(\.openingCents), raw.map { $0["openingCents"] as? Int64 })
        XCTAssertEqual(statement.wallets.map { $0.movements.map(\.amountCents) },
                       raw.map { ($0["movements"] as! [[String: Any]]).map { $0["amountCents"] as! Int64 } })
        let all = statement.wallets.flatMap(\.movements)
        XCTAssertEqual(Set(all.map(\.kind)), [.credit, .purchase, .reversal])
        let reversal = try XCTUnwrap(all.first { $0.kind == .reversal })
        XCTAssertEqual(reversal.reversedOccurredAt, all.first { $0.entryId == reversal.reversedEntryId }?.occurredAt)
    }

    func testOldServiceHasNoStatement() async throws {
        FakeURLProtocol.reset([try Fixture.load("diag_200_saldo_bi_antigo").reply])
        let response = try await makeAPI().diagnose(try .aboutBalance())
        XCTAssertNil(response.statement)
        XCTAssertEqual(response.outcome, .needsSelection)
    }

    func decode(_ evidence: String) throws -> DiagnosisEvidence {
        try JSONDecoder.beneficios().decode(DiagnosisEvidence.self, from: Data(evidence.utf8))
    }

    func testIncompleteAndUnknownKind() throws {
        let evidence = try decode(#"{"id":"w","type":"STATEMENT","since":"2026-12-18T00:00:00-03:00","complete":false,"wallets":[{"walletCategory":null,"openingCents":null,"currentCents":5,"movements":[{"entryId":1,"kind":"FEE","amountCents":3,"occurredAt":"2026-12-25T03:17:31.827814Z","demoShopName":null,"reversedEntryId":null,"reversedOccurredAt":null}]}]}"#)
        guard case .statement(let statement) = evidence else { return XCTFail() }
        XCTAssertFalse(statement.complete)
        XCTAssertNil(statement.wallets[0].openingCents)
        XCTAssertNil(statement.wallets[0].walletCategory)
        XCTAssertEqual(statement.wallets[0].movements[0].kind, .unrecognized("FEE"))
    }

    func testBrokenStatementIsAnErrorAndFutureTypeIsNot() throws {
        XCTAssertThrowsError(try decode(#"{"id":"w","type":"STATEMENT"}"#))
        XCTAssertEqual(try decode(#"{"id":"w","type":"NOVO"}"#), .unrecognized(type: "NOVO"))
    }

    func testRunOnceIsOneRequestOnFailure() async throws {
        for reply in [FakeURLProtocol.Reply.http(status: 503, contentType: "application/json", body: Data("{}".utf8)),
                      .failure(.networkConnectionLost), .failure(.timedOut)] {
            FakeURLProtocol.reset([reply])
            do { _ = try await DiagnosisRunner(api: makeAPI()).runOnce(try .aboutBalance()); XCTFail() } catch {}
            XCTAssertEqual(FakeURLProtocol.requests.count, 1)
        }
    }
}
