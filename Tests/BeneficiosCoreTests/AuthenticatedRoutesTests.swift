import XCTest
@testable import BeneficiosCore

/// Política de sessão em TODAS as rotas autenticadas (composição real, URLSession falsa, respostas gravadas).
/// Protege contra uma rota nova ou alterada que deixe de passar por `SessionManager.perform`.
final class AuthenticatedRoutesTests: XCTestCase {
    let base = URL(string: "http://localhost:8080")!
    let t0 = Date()
    let cart = UUID(uuidString: "aaaaaaaa-0000-0000-0000-000000000001")!

    func fx(_ name: String) throws -> FakeURLProtocol.Reply { try Fixture.load(name).reply }

    func refreshReply(access: String, refresh: String = "rt-2") throws -> FakeURLProtocol.Reply {
        var body = try Fixture.load("refresh_200").bodyJSON
        body["accessToken"] = access
        body["refreshToken"] = refresh
        body["expiresAt"] = ISO8601Date.format(t0.addingTimeInterval(900))
        body["refreshExpiresAt"] = ISO8601Date.format(t0.addingTimeInterval(86_400))
        return .http(status: 200, contentType: "application/json", body: try JSONSerialization.data(withJSONObject: body))
    }

    func makeAPI() -> (AuthenticatedBeneficiosAPI, InMemorySessionStore) {
        let store = InMemorySessionStore(initialSession: Session(
            accessToken: "old", expiresAt: t0.addingTimeInterval(600), perfil: .colaborador, userId: TestSupport.uid,
            refreshToken: "rt-1", refreshExpiresAt: t0.addingTimeInterval(86_400)))
        let (api, _) = AuthenticatedBeneficiosAPI.live(baseURL: base, store: store, session: FakeURLProtocol.makeSession())
        return (api, store)
    }

    typealias Route = (name: String, success: String, call: (AuthenticatedBeneficiosAPI) async throws -> Void)

    var routes: [Route] {
        let pending = UUID(uuidString: "bbbbbbbb-0000-0000-0000-000000000002")!
        let attempt = UUID(uuidString: "cccccccc-0000-0000-0000-000000000003")!
        return [
            ("balances", "saldo_200", { _ = try await $0.balances() }),
            ("statement", "extrato_200", { _ = try await $0.statement(page: 0, size: 20) }),
            ("credit", "credito_201", { _ = try await $0.credit(carteiraId: self.cart, valorCentavos: 1000) }),
            ("purchase", "compra_201", { _ = try await $0.purchase(carteiraId: self.cart, valorCentavos: 1000, idempotencyKey: "chave-fixa-1") }),
            ("reverse", "estorno_201", { _ = try await $0.reverse(compraId: 7) }),
            ("confirmations", "confirmacoes_200", { _ = try await $0.confirmations() }),
            ("confirmPurchase", "confirmar_201", { _ = try await $0.confirmPurchase(pendingId: pending, code: "000000") }),
            ("attempts", "tentativas_200", { _ = try await $0.attempts(try AttemptQuery()) }),
            ("attempt", "tentativa_200_recusa_saldo", { _ = try await $0.attempt(id: attempt) })
        ]
    }

    /// 401 de sessão => uma renovação => a MESMA requisição (método, rota, corpo, cabeçalhos) com o token novo.
    func testEveryAuthenticatedRouteRefreshesOnceAndReplaysSameRequest() async throws {
        for route in routes {
            let newJWT = TestSupport.validJWT()
            FakeURLProtocol.reset([try fx("auth_401_token_expirado"), try refreshReply(access: newJWT), try fx(route.success)])
            let (api, store) = makeAPI()
            try await route.call(api)
            let reqs = FakeURLProtocol.requests
            XCTAssertEqual(reqs.count, 3, route.name)
            guard reqs.count == 3 else { continue }
            let (first, refresh, retry) = (reqs[0], reqs[1], reqs[2])
            XCTAssertEqual(refresh.url?.path, "/auth/refresh", route.name)
            XCTAssertNil(refresh.value(forHTTPHeaderField: "Authorization"), "refresh é rota pública: \(route.name)")
            XCTAssertEqual(first.value(forHTTPHeaderField: "Authorization"), "Bearer old", route.name)
            XCTAssertEqual(retry.value(forHTTPHeaderField: "Authorization"), "Bearer \(newJWT)", route.name)
            XCTAssertEqual(retry.httpMethod, first.httpMethod, route.name)
            XCTAssertEqual(retry.url, first.url, route.name)
            XCTAssertEqual(retry.httpBody, first.httpBody, route.name)
            XCTAssertEqual(retry.value(forHTTPHeaderField: "Idempotency-Key"), first.value(forHTTPHeaderField: "Idempotency-Key"),
                           route.name)
            XCTAssertEqual(store.load()?.refreshToken, "rt-2", "refresh rotativo persistido: \(route.name)")
        }
    }

    /// A compra repetida após 401 sai com a MESMA Idempotency-Key (o servidor deduplica se já processou).
    func testPurchaseRetryAfter401KeepsIdempotencyKey() async throws {
        FakeURLProtocol.reset([try fx("auth_401_token_expirado"), try refreshReply(access: TestSupport.validJWT()), try fx("compra_201")])
        let (api, _) = makeAPI()
        _ = try await api.purchase(carteiraId: cart, valorCentavos: 1000, idempotencyKey: "chave-fixa-1")
        let keys = FakeURLProtocol.requests.compactMap { $0.value(forHTTPHeaderField: "Idempotency-Key") }
        XCTAssertEqual(keys, ["chave-fixa-1", "chave-fixa-1"])
    }

    /// 503 (lock_timeout) e 403 não são sessão expirada: nem renovação nem repetição; a sessão continua.
    func testServerBusyAndForbiddenNeverRefresh() async throws {
        let cases: [(String, APIError)] = [("compra_503", .lockTimeout), ("auth_403_perfil_errado", .forbidden)]
        for (fixture, expected) in cases {
            FakeURLProtocol.reset([try fx(fixture)])
            let (api, store) = makeAPI()
            do { _ = try await api.purchase(carteiraId: cart, valorCentavos: 1000, idempotencyKey: "k"); XCTFail(fixture) }
            catch { XCTAssertEqual(error as? APIError, expected, fixture) }
            XCTAssertEqual(FakeURLProtocol.requests.count, 1, fixture)
            XCTAssertEqual(store.load()?.refreshToken, "rt-1", fixture)
            XCTAssertEqual(api.sessions.accessToken, "old", fixture)
        }
    }

    /// Repetição também 401: uma renovação só, sem laço, erro de sessão para a tela.
    func testSecond401AfterRefreshDoesNotLoop() async throws {
        FakeURLProtocol.reset([try fx("auth_401_token_expirado"), try refreshReply(access: TestSupport.validJWT()),
                               try fx("auth_401_token_expirado")])
        let (api, _) = makeAPI()
        do { _ = try await api.attempt(id: UUID()); XCTFail() } catch { XCTAssertEqual(error as? APIError, .sessionExpired) }
        XCTAssertEqual(FakeURLProtocol.requests.map { $0.url?.path }.filter { $0 == "/auth/refresh" }.count, 1)
        XCTAssertEqual(FakeURLProtocol.requests.count, 3)
    }

    /// Renovação sem rede: a sessão (e o refresh token) continua; o erro é de rede, não logout.
    func testNetworkFailureDuringRefreshKeepsSessionAndSurfacesNetwork() async throws {
        FakeURLProtocol.reset([try fx("auth_401_token_expirado"), .failure(.notConnectedToInternet)])
        let (api, store) = makeAPI()
        do { _ = try await api.balances(); XCTFail() } catch { XCTAssertEqual(error as? APIError, .network) }
        XCTAssertEqual(store.load()?.refreshToken, "rt-1")
        XCTAssertNotNil(api.sessions.currentSession)
    }
}

/// Diagnóstico autenticado: 401 renova; 429/503 não renovam; stream interrompido cai na rota normal uma vez.
final class DiagnosisSessionAndStreamTests: XCTestCase {
    let javaURL = URL(string: "http://127.0.0.1:8080")!
    let diagURL = URL(string: "http://127.0.0.1:18000")!
    let attempt = UUID(uuidString: "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee")!
    let t0 = Date()

    func fx(_ name: String) throws -> FakeURLProtocol.Reply { try Fixture.load(name).reply }
    func request() throws -> DiagnosisRequest { try .forAttempt(attempt) }

    func refreshReply(access: String) throws -> FakeURLProtocol.Reply {
        var body = try Fixture.load("refresh_200").bodyJSON
        body["accessToken"] = access; body["refreshToken"] = "rt-2"
        body["expiresAt"] = ISO8601Date.format(t0.addingTimeInterval(900))
        body["refreshExpiresAt"] = ISO8601Date.format(t0.addingTimeInterval(86_400))
        return .http(status: 200, contentType: "application/json", body: try JSONSerialization.data(withJSONObject: body))
    }

    func makeDiagnosis() -> (AuthenticatedDiagnosisAPI, InMemorySessionStore) {
        let store = InMemorySessionStore(initialSession: Session(
            accessToken: "old", expiresAt: t0.addingTimeInterval(600), perfil: .colaborador, userId: TestSupport.uid,
            refreshToken: "rt-1", refreshExpiresAt: t0.addingTimeInterval(86_400)))
        let (java, _) = AuthenticatedBeneficiosAPI.live(baseURL: javaURL, store: store, session: FakeURLProtocol.makeSession())
        return (AuthenticatedDiagnosisAPI.live(baseURL: diagURL, sessions: java.sessions, session: FakeURLProtocol.makeSession()), store)
    }

    func testNormalRouteAndCandidates401RefreshAndRetry() async throws {
        let newJWT = TestSupport.validJWT()
        let (diag, _) = makeDiagnosis()
        FakeURLProtocol.reset([try fx("diag_401"), try refreshReply(access: newJWT), try fx("diag_200_explicada_saldo")])
        let r = try await diag.diagnose(try request())
        XCTAssertEqual(r.outcome, .explained)
        XCTAssertEqual(FakeURLProtocol.requests.map { $0.url?.path }, ["/v1/diagnoses", "/auth/refresh", "/v1/diagnoses"])
        XCTAssertEqual(FakeURLProtocol.requests[2].value(forHTTPHeaderField: "Authorization"), "Bearer \(newJWT)")

        let (diag2, _) = makeDiagnosis()
        FakeURLProtocol.reset([try fx("diag_401"), try refreshReply(access: newJWT), try fx("diag_attempts_200")])
        _ = try await diag2.candidateAttempts(try AttemptQuery())
        XCTAssertEqual(FakeURLProtocol.requests.map { $0.url?.path }, ["/v1/attempts", "/auth/refresh", "/v1/attempts"])
    }

    /// 429 é definitivo: sem renovação de sessão, sem fallback pela rota normal, requestId preservado.
    func testRateLimitedNeitherRefreshesNorFallsBack() async throws {
        let (diag, store) = makeDiagnosis()
        let id = try Fixture.load("diag_429").bodyJSON["requestId"] as? String
        FakeURLProtocol.reset([try fx("diag_429")])
        do { _ = try await DiagnosisRunner(api: diag).run(try request()); XCTFail() }
        catch { XCTAssertEqual(error as? DiagnosisError, .rateLimited(requestId: id)) }
        XCTAssertEqual(FakeURLProtocol.requests.map { $0.url?.path }, ["/v1/diagnoses/stream"])
        XCTAssertEqual(store.load()?.refreshToken, "rt-1")
    }

    /// 503 antes de o stream abrir => uma tentativa pela rota normal; se ela também der 503, o erro chega à tela
    /// (sem laço e sem renovar a sessão).
    func testStream503FallsBackOnceThenSurfacesUnavailable() async throws {
        let (diag, store) = makeDiagnosis()
        FakeURLProtocol.reset([try fx("stream_503_desligado"), try fx("diag_503")])
        do { _ = try await DiagnosisRunner(api: diag).run(try request()); XCTFail() }
        catch {
            guard case .unavailable? = error as? DiagnosisError else { return XCTFail("\(error)") }
        }
        XCTAssertEqual(FakeURLProtocol.requests.map { $0.url?.path }, ["/v1/diagnoses/stream", "/v1/diagnoses"])
        XCTAssertEqual(store.load()?.refreshToken, "rt-1")
    }

    /// Conexão cai depois do 200 (stream já aberto): `connectionDropped` => o runner refaz pela rota normal uma vez.
    /// Não se afirma quantos `progress` chegam: a URLSession pode descartar bytes em buffer na falha.
    func testMidStreamTransportFailureFallsBackToNormalRoute() async throws {
        let full = try Fixture.load("stream_200_explicada")
        let text = String(decoding: full.body, as: UTF8.self)
        let progressOnly = String(text[..<text.range(of: "event: result")!.lowerBound])
        let raw = URLSessionDiagnosisAPI(baseURL: diagURL, session: FakeURLProtocol.makeSession(), tokenProvider: { "tok" })
        FakeURLProtocol.reset([.partial(status: 200, contentType: full.contentType, body: Data(progressOnly.utf8),
                                        then: .networkConnectionLost),
                               try fx("diag_200_explicada_categoria")])
        let r = try await DiagnosisRunner(api: raw).run(try request())
        XCTAssertEqual(r.outcome, .explained)
        XCTAssertEqual(FakeURLProtocol.requests.map { $0.url?.path }, ["/v1/diagnoses/stream", "/v1/diagnoses"])
    }

    /// Evento SSE desconhecido (versão futura do serviço) é ignorado; o resultado seguinte vale.
    func testUnknownStreamEventIsIgnored() async throws {
        let full = try Fixture.load("stream_200_explicada")
        let body = "event: novidade\ndata: {\"x\":1}\n\n" + String(decoding: full.body, as: UTF8.self)
        let raw = URLSessionDiagnosisAPI(baseURL: diagURL, session: FakeURLProtocol.makeSession(), tokenProvider: { "tok" })
        FakeURLProtocol.reset([.http(status: 200, contentType: full.contentType, body: Data(body.utf8))])
        let r = try await DiagnosisRunner(api: raw).run(try request())
        XCTAssertEqual(r.outcome, .explained)
        XCTAssertEqual(FakeURLProtocol.requests.count, 1)
    }
}
