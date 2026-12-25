import XCTest
@testable import BeneficiosCore

/// Política de sessão em TODAS as rotas autenticadas (composição real, URLSession falsa, respostas gravadas).
/// Verifica a renovação e quais operações podem ser repetidas.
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

    func makeAPI(expiresIn: TimeInterval = 600) -> (AuthenticatedBeneficiosAPI, InMemorySessionStore) {
        let store = InMemorySessionStore(initialSession: Session(
            accessToken: "old", expiresAt: t0.addingTimeInterval(expiresIn), perfil: .colaborador, userId: TestSupport.uid,
            refreshToken: "rt-1", refreshExpiresAt: t0.addingTimeInterval(86_400)))
        let (api, _) = AuthenticatedBeneficiosAPI.live(baseURL: base, store: store, session: FakeURLProtocol.makeSession())
        return (api, store)
    }

    /// `idempotencyKey`: o valor que a rota DEVE enviar no cabeçalho `Idempotency-Key` (nil = rota sem chave).
    typealias Route = (name: String, success: String, idempotencyKey: String?,
                       call: (AuthenticatedBeneficiosAPI) async throws -> Void)

    var routes: [Route] {
        let pending = UUID(uuidString: "bbbbbbbb-0000-0000-0000-000000000002")!
        let attempt = UUID(uuidString: "cccccccc-0000-0000-0000-000000000003")!
        return [
            ("balances", "saldo_200", nil, { _ = try await $0.balances() }),
            ("statement", "extrato_200", nil, { _ = try await $0.statement(page: 0, size: 20) }),
            ("credit", "credito_201", "chave-fixa-2",
             { _ = try await $0.credit(carteiraId: self.cart, valorCentavos: 1000, idempotencyKey: "chave-fixa-2") }),
            ("purchase", "compra_201", "chave-fixa-1",
             { _ = try await $0.purchase(carteiraId: self.cart, valorCentavos: 1000, idempotencyKey: "chave-fixa-1") }),
            ("reverse", "estorno_201", nil, { _ = try await $0.reverse(compraId: 7) }),
            ("sales", "vendas_200", nil, { _ = try await $0.sales(page: 0, size: 20) }),
            ("confirmations", "confirmacoes_200", nil, { _ = try await $0.confirmations() }),
            ("confirmPurchase", "confirmar_201", nil, { _ = try await $0.confirmPurchase(pendingId: pending, code: "000000") }),
            ("attempts", "tentativas_200", nil, { _ = try await $0.attempts(try AttemptQuery()) }),
            ("attempt", "tentativa_200_recusa_saldo", nil, { _ = try await $0.attempt(id: attempt) })
        ]
    }

    private var syntheticCode: String {
        String((0..<6).map { _ in Character(String(Int.random(in: 0...9))) })
    }

    func testChangedConfirmationDetailNeverReplaysOrEndsSession() async throws {
        let denied = FakeURLProtocol.Reply.http(status: 401, contentType: "application/problem+json",
                                               body: Data(#"{"status":401,"detail":"Código inválido."}"#.utf8))
        FakeURLProtocol.reset([denied, try refreshReply(access: TestSupport.validJWT()), denied])
        let (api, store) = makeAPI()
        let id = UUID()
        do {
            _ = try await api.confirmPurchase(pendingId: id, code: syntheticCode)
            XCTFail("Confirmação rejeitada não pode gerar recibo")
        } catch {
            XCTAssertEqual(error as? APIError, .confirmationUnauthorized)
        }
        let paths = FakeURLProtocol.requests.compactMap { $0.url?.path }
        XCTAssertEqual(paths.filter { $0.hasSuffix("/confirmar") }.count, 1)
        XCTAssertEqual(paths.filter { $0 == "/auth/refresh" }.count, 0)
        XCTAssertEqual(paths, ["/compras/\(id.uuidString.lowercased())/confirmar"])
        XCTAssertNotNil(api.sessions.currentSession)
        XCTAssertNotNil(store.load())
    }

    func testConfirmationRenewsBeforeSendingOnlyOnce() async throws {
        let id = UUID()
        let token = TestSupport.validJWT()
        FakeURLProtocol.reset([try refreshReply(access: token), try fx("confirmar_201")])
        let (api, store) = makeAPI(expiresIn: -1)
        _ = try await api.confirmPurchase(pendingId: id, code: syntheticCode)
        let requests = FakeURLProtocol.requests
        XCTAssertEqual(requests.map { $0.url?.path }, ["/auth/refresh", "/compras/\(id.uuidString.lowercased())/confirmar"])
        XCTAssertTrue(requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer " + token)
        XCTAssertNil(requests.last?.value(forHTTPHeaderField: "Idempotency-Key"))
        XCTAssertTrue(store.load()?.accessToken == token)
    }

    func testRejectedPreflightRefreshNeverSendsCode() async throws {
        FakeURLProtocol.reset([try fx("refresh_401_reuso")])
        let (api, store) = makeAPI(expiresIn: -1)
        do {
            _ = try await api.confirmPurchase(pendingId: UUID(), code: syntheticCode)
            XCTFail()
        } catch {
            XCTAssertEqual(error as? APIError, .sessionExpired)
        }
        XCTAssertEqual(FakeURLProtocol.requests.map { $0.url?.path }, ["/auth/refresh"])
        XCTAssertNil(api.sessions.currentSession)
        XCTAssertNil(store.load())
    }

    // A ordem das chaves e espaços não fazem parte do contrato. Preserve tipos e todos os campos.
    private func sameJSONBody(_ first: Data?, _ retry: Data?) -> Bool {
        func normalized(_ data: Data) throws -> Data {
            let object = try JSONSerialization.jsonObject(with: data)
            return try JSONSerialization.data(withJSONObject: object, options: .sortedKeys)
        }
        guard let first, let retry else { return false }
        do { return try normalized(first) == normalized(retry) }
        catch { return false }
    }

    func testReplayBodyComparisonPreservesContentAndTypes() {
        let original = Data(#"{"id":"a","valor":1}"#.utf8)
        XCTAssertTrue(sameJSONBody(original, Data(#"{ "valor": 1, "id": "a" }"#.utf8)))
        for changed in [#"{"id":"b","valor":1}"#, #"{"id":"a","valor":2}"#,
                        #"{"id":"a","valor":"1"}"#, #"{"id":"a","valor":true}"#,
                        #"{"id":"a"}"#, #"{"id":"a","valor":1,"extra":null}"#] {
            XCTAssertFalse(sameJSONBody(original, Data(changed.utf8)))
        }
        XCTAssertFalse(sameJSONBody(nil, nil))
        XCTAssertFalse(sameJSONBody(Data(), Data()))
    }

    /// Falhas de UMA rota (vazio = a rota se comporta como esperado). Nunca lança: o laço sempre chega ao fim.
    func check(_ route: Route) async -> [String] {
        var problems: [String] = []
        func expect(_ ok: Bool, _ what: String) { if !ok { problems.append(what) } }
        let newJWT = TestSupport.validJWT()
        do {
            FakeURLProtocol.reset([try fx("auth_401_token_expirado"), try refreshReply(access: newJWT), try fx(route.success)])
        } catch {
            return ["fixture: \(error)"]
        }
        let (api, store) = makeAPI()
        if route.name == "confirmPurchase" {
            do {
                try await route.call(api)
                problems.append("401 aceito como confirmação")
            } catch {
                expect(error as? APIError == .confirmationUnauthorized, "401 do POST deve manter a pendência")
            }
            let requests = FakeURLProtocol.requests
            expect(requests.count == 1, "esperava apenas o POST, houve \(requests.count) requisições")
            expect(requests.first?.httpMethod == "POST", "método incorreto")
            expect(requests.first?.url?.path.hasSuffix("/confirmar") == true, "rota incorreta")
            expect(requests.first?.value(forHTTPHeaderField: "Authorization") == "Bearer old", "token ausente")
            expect(requests.first?.value(forHTTPHeaderField: "Idempotency-Key") == nil, "chave inesperada")
            expect(store.load()?.refreshToken == "rt-1", "sessão alterada após 401")
            return problems
        }
        if route.name == "reverse" {
            do {
                try await route.call(api)
                problems.append("401 aceito como estorno")
            } catch {
                expect(error as? APIError == .reversalUnauthorized, "401 do estorno deve pedir novo toque")
            }
            expect(FakeURLProtocol.requests.map { $0.url?.path } == ["/compras/7/estorno", "/auth/refresh"],
                   "após 401 o estorno deve renovar a sessão, sem reenviar")
            expect(store.load()?.refreshToken == "rt-2", "sessão não renovada")
            return problems
        }
        do { try await route.call(api) } catch { problems.append("chamada lançou \(error)") }
        let reqs = FakeURLProtocol.requests
        guard reqs.count == 3 else { return problems + ["esperava 3 requisições, houve \(reqs.count)"] }
        let (first, refresh, retry) = (reqs[0], reqs[1], reqs[2])
        expect(refresh.url?.path == "/auth/refresh", "2ª requisição não é o refresh")
        expect(refresh.value(forHTTPHeaderField: "Authorization") == nil, "refresh com Bearer (é rota pública)")
        expect(first.value(forHTTPHeaderField: "Authorization") == "Bearer old", "1ª requisição sem o token antigo")
        expect(retry.value(forHTTPHeaderField: "Authorization") == "Bearer \(newJWT)", "repetição sem o token novo")
        expect(retry.httpMethod == first.httpMethod, "método mudou na repetição")
        expect(retry.url == first.url, "URL mudou na repetição")
        if route.name == "purchase" || route.name == "credit" {
            expect(sameJSONBody(first.httpBody, retry.httpBody), "corpo ausente, inválido ou diferente na repetição")
        } else {
            expect(first.httpBody == nil && retry.httpBody == nil, "corpo inesperado")
        }
        expect(first.value(forHTTPHeaderField: "Idempotency-Key") == route.idempotencyKey,
               "Idempotency-Key da 1ª requisição: \(first.value(forHTTPHeaderField: "Idempotency-Key") ?? "ausente")")
        expect(retry.value(forHTTPHeaderField: "Idempotency-Key") == route.idempotencyKey,
               "Idempotency-Key da repetição: \(retry.value(forHTTPHeaderField: "Idempotency-Key") ?? "ausente")")
        expect(store.load()?.refreshToken == "rt-2", "refresh rotativo não persistido")
        return problems
    }

    /// 401 na confirmação e no estorno termina o envio. As demais rotas renovam e repetem a mesma requisição.
    /// Só a compra e o crédito levam Idempotency-Key, com o valor recebido; nas outras 8 o cabeçalho tem de estar ausente.
    /// Todas as rotas são verificadas; a falha lista cada rota que falhou e por quê.
    func testEveryAuthenticatedRouteFollowsItsReplayPolicy() async {
        var failures: [String] = []
        for route in routes {
            for problem in await check(route) { failures.append("\(route.name): \(problem)") }
        }
        XCTAssertEqual(routes.count, 10)
        XCTAssertEqual(routes.filter { $0.idempotencyKey != nil }.map(\.name), ["credit", "purchase"])
        XCTAssertTrue(failures.isEmpty, "rotas com falha:\n" + failures.joined(separator: "\n"))
    }

    /// Controle do próprio teste: o verificador acusa chave esperada que não vai no cabeçalho e não para na 1ª rota.
    func testRouteCheckReportsEveryFailingRoute() async {
        let wrong = routes.filter { ["balances", "attempt"].contains($0.name) }
            .map { r -> Route in (r.name, r.success, "chave-inexistente", r.call) }
        var failing: [String] = []
        for route in wrong where !(await check(route)).isEmpty { failing.append(route.name) }
        XCTAssertEqual(failing, ["balances", "attempt"])
    }

    func testReversalRenewsBeforeSendingOnlyOnce() async throws {
        let token = TestSupport.validJWT()
        FakeURLProtocol.reset([try refreshReply(access: token), try fx("estorno_201")])
        let (api, _) = makeAPI(expiresIn: -1)
        _ = try await api.reverse(compraId: 7)
        XCTAssertEqual(FakeURLProtocol.requests.map { $0.url?.path }, ["/auth/refresh", "/compras/7/estorno"])
        XCTAssertEqual(FakeURLProtocol.requests.last?.value(forHTTPHeaderField: "Authorization"), "Bearer " + token)
    }

    func testReversal401WithRejectedRefreshEndsSession() async throws {
        FakeURLProtocol.reset([try fx("auth_401_token_expirado"), try fx("refresh_401_reuso")])
        let (api, store) = makeAPI()
        do { _ = try await api.reverse(compraId: 7); XCTFail() } catch { XCTAssertEqual(error as? APIError, .sessionExpired) }
        XCTAssertEqual(FakeURLProtocol.requests.count, 2)
        XCTAssertNil(store.load())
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

    func collect(_ stream: AsyncThrowingStream<DiagnosisStreamEvent, Error>) async -> ([DiagnosisStreamEvent], Error?) {
        var events: [DiagnosisStreamEvent] = []
        do { for try await e in stream { events.append(e) }; return (events, nil) }
        catch { return (events, error) }
    }

    /// 401 ao abrir o stream (direto no decorador, sem runner): uma renovação e o stream inteiro de novo com o
    /// token novo; os eventos são só os da 2ª abertura.
    func testStream401RefreshesAndReopensStreamWithNewToken() async throws {
        let newJWT = TestSupport.validJWT()
        let (diag, store) = makeDiagnosis()
        FakeURLProtocol.reset([try fx("stream_401"), try refreshReply(access: newJWT), try fx("stream_200_explicada")])
        let (events, error) = await collect(diag.diagnoseStream(try request()))
        XCTAssertNil(error)
        XCTAssertEqual(events.count, 2)
        guard events.count == 2, case .progress = events[0], case .result(let r) = events[1] else { return XCTFail("\(events)") }
        XCTAssertEqual(r.outcome, .explained)
        let reqs = FakeURLProtocol.requests
        XCTAssertEqual(reqs.map { $0.url?.path }, ["/v1/diagnoses/stream", "/auth/refresh", "/v1/diagnoses/stream"])
        XCTAssertEqual(reqs[0].value(forHTTPHeaderField: "Authorization"), "Bearer old")
        XCTAssertEqual(reqs[2].value(forHTTPHeaderField: "Authorization"), "Bearer \(newJWT)")
        XCTAssertEqual(reqs[2].httpBody, reqs[0].httpBody)
        XCTAssertEqual(store.load()?.refreshToken, "rt-2")
    }

    /// 401 de novo depois da renovação: sem segunda renovação nem terceira abertura; erro de sessão.
    func testStream401AfterRefreshDoesNotLoop() async throws {
        let (diag, _) = makeDiagnosis()
        FakeURLProtocol.reset([try fx("stream_401"), try refreshReply(access: TestSupport.validJWT()), try fx("stream_401")])
        let (events, error) = await collect(diag.diagnoseStream(try request()))
        XCTAssertTrue(events.isEmpty)
        XCTAssertEqual(error as? APIError, .sessionExpired)
        XCTAssertEqual(FakeURLProtocol.requests.map { $0.url?.path }, ["/v1/diagnoses/stream", "/auth/refresh", "/v1/diagnoses/stream"])
    }

    /// Refresh rejeitado no stream: sessão encerrada (Keychain limpo), sem reabrir o stream.
    func testStream401WithRejectedRefreshEndsSession() async throws {
        let (diag, store) = makeDiagnosis()
        FakeURLProtocol.reset([try fx("stream_401"), try fx("refresh_401_reuso")])
        let (_, error) = await collect(diag.diagnoseStream(try request()))
        XCTAssertEqual(error as? APIError, .sessionExpired)
        XCTAssertNil(store.load())
        XCTAssertEqual(FakeURLProtocol.requests.count, 2)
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
