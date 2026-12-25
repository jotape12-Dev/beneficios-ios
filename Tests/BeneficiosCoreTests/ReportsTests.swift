import XCTest
@testable import BeneficiosCore

/// POST /v1/reports: corpo mínimo, um envio por toque e erros sem reenvio.
final class ReportsTests: XCTestCase {
    let t0 = Date()
    let id = UUID(uuidString: "0A000000-0000-0000-0000-00000000000B")!
    let created = #"{"requestId":"r1","deleteAfter":"2026-12-31"}"#

    func reply(_ status: Int, _ body: String) -> FakeURLProtocol.Reply {
        .http(status: status, contentType: "application/json", body: Data(body.utf8))
    }

    func makeAPI() -> URLSessionDiagnosisAPI {
        URLSessionDiagnosisAPI(baseURL: URL(string: "http://127.0.0.1:18000")!, session: FakeURLProtocol.makeSession(),
                               tokenProvider: { "tok" })
    }

    func testBodyHasOnlyAttemptAndCleanText() async throws {
        FakeURLProtocol.reset([reply(201, created)])
        let receipt = try await makeAPI().send(try DeclineReport(attemptId: id, text: "  O caixa\n\ntentou   duas vezes. "))
        XCTAssertEqual(receipt.deleteAfter, "2026-12-31")
        let request = try XCTUnwrap(FakeURLProtocol.requests.first)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.path, "/v1/reports")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer tok")
        let body = try JSONSerialization.jsonObject(with: try XCTUnwrap(request.httpBody)) as? [String: String]
        XCTAssertEqual(body, ["attemptId": "0a000000-0000-0000-0000-00000000000b", "text": "O caixa tentou duas vezes."])
    }

    func testValidationOnDevice() {
        for text in ["", "         ", "curto", String(repeating: "x", count: 501)] {
            XCTAssertThrowsError(try DeclineReport(attemptId: id, text: text)) { XCTAssertEqual($0 as? ReportError, .invalidLength) }
        }
        for text in ["Minha senha: gatinho não passou", "Cartão 5555 4444 3333 2222 recusado"] {
            XCTAssertThrowsError(try DeclineReport(attemptId: id, text: text)) { XCTAssertEqual($0 as? ReportError, .sensitiveText) }
        }
        for text in ["Em 24-12-2026 a compra de R$ 11,01 não passou.", "Em 24/12/2026 14:28 não passou.", "Em 24.12.2026. não passou, nem às 14:28."] {
            XCTAssertNoThrow(try DeclineReport(attemptId: id, text: text), text)
        }
        XCTAssertNoThrow(try DeclineReport(attemptId: id, text: String(repeating: "x", count: 500)))
    }

    func testEachFailureIsOneRequest() async throws {
        let report = try DeclineReport(attemptId: id, text: "A compra não passou.")
        let cases: [(FakeURLProtocol.Reply, ReportError)] = [
            (reply(404, #"{"requestId":"r","code":404,"message":"Este ambiente não recebe relatos."}"#),
             .notAccepted(message: "Este ambiente não recebe relatos.")),
            (reply(403, "{}"), .notAccepted(message: "O serviço recusou o relato.")),
            (reply(422, "{}"), .refused(message: "O serviço recusou o relato.")),
            (reply(409, "{}"), .alreadyReported),
            (reply(429, "{}"), .rateLimited),
            (reply(503, "{}"), .unavailable),
            (reply(500, "{}"), .unknownOutcome),
            (reply(201, "não é JSON"), .unknownOutcome),
            (.failure(.timedOut), .unknownOutcome),
            (.failure(.networkConnectionLost), .unknownOutcome)
        ]
        for (answer, expected) in cases {
            FakeURLProtocol.reset([answer])
            do { _ = try await makeAPI().send(report); XCTFail("\(expected)") }
            catch { XCTAssertEqual(error as? ReportError, expected) }
            XCTAssertEqual(FakeURLProtocol.requests.count, 1, "\(expected)")
        }
    }

    /// 401: renova a sessão, mas não reenvia. O segundo envio só sai com outra chamada.
    func test401RenewsWithoutResending() async throws {
        let store = InMemorySessionStore(initialSession: Session(
            accessToken: "old", expiresAt: t0.addingTimeInterval(600), perfil: .colaborador, userId: TestSupport.uid,
            refreshToken: "rt-1", refreshExpiresAt: t0.addingTimeInterval(86_400)))
        let (java, _) = AuthenticatedBeneficiosAPI.live(baseURL: URL(string: "http://127.0.0.1:18080")!, store: store,
                                                        session: FakeURLProtocol.makeSession())
        let api = AuthenticatedDiagnosisAPI.live(baseURL: URL(string: "http://127.0.0.1:18000")!, sessions: java.sessions,
                                                 session: FakeURLProtocol.makeSession())
        var refreshed = try Fixture.load("refresh_200").bodyJSON
        let jwt = TestSupport.validJWT()
        refreshed["accessToken"] = jwt; refreshed["refreshToken"] = "rt-2"
        refreshed["expiresAt"] = ISO8601Date.format(t0.addingTimeInterval(900))
        refreshed["refreshExpiresAt"] = ISO8601Date.format(t0.addingTimeInterval(86_400))
        let refresh = FakeURLProtocol.Reply.http(status: 200, contentType: "application/json",
                                                 body: try JSONSerialization.data(withJSONObject: refreshed))
        FakeURLProtocol.reset([reply(401, "{}"), refresh, reply(201, created)])
        let report = try DeclineReport(attemptId: id, text: "A compra não passou.")
        do { _ = try await api.send(report); XCTFail("deveria pedir novo toque") }
        catch { XCTAssertEqual(error as? ReportError, .notSent) }
        XCTAssertEqual(FakeURLProtocol.requests.map { $0.url?.path }, ["/v1/reports", "/auth/refresh"])
        _ = try await api.send(report)
        XCTAssertEqual(FakeURLProtocol.requests.last?.value(forHTTPHeaderField: "Authorization"), "Bearer \(jwt)")
        XCTAssertEqual(FakeURLProtocol.requests.count, 3)
    }
}
