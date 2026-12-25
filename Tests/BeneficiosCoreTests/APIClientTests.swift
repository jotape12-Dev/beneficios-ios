import XCTest
@testable import BeneficiosCore

final class APIClientTests: XCTestCase {
    let base = URL(string: "http://localhost:8080")!
    let cart = UUID(uuidString: "10000000-0000-0000-0000-000000000001")!
    let token = TestSupport.validJWT()

    func makeAPI(token: String? = "tok-123") -> URLSessionBeneficiosAPI {
        URLSessionBeneficiosAPI(baseURL: base, session: FakeURLProtocol.makeSession(), tokenProvider: { token })
    }

    func fixture(_ n: String) throws -> Fixture { try Fixture.load(n) }

    // MARK: sucesso e decoding com fixtures reais

    func testLoginDecodesNineDigitDateAndRoutesByClaims() async throws {
        let f = try fixture("login_200")
        var body = f.bodyJSON; body["accessToken"] = TestSupport.validJWT(perfil: "ESTABELECIMENTO")
        FakeURLProtocol.reset([.http(status: 200, contentType: f.contentType, body: try JSONSerialization.data(withJSONObject: body))])
        let s = try await makeAPI().login(username: "u", password: "p")
        XCTAssertEqual(s.perfil, .estabelecimento)
        XCTAssertEqual(s.userId, TestSupport.uid)
        // fixture: 2026-12-15T04:39:39.189127856Z => 1797309579 + 0.189127856 s
        XCTAssertEqual(s.expiresAt.timeIntervalSince1970, 1_797_309_579.189127856, accuracy: 0.001)
        let r = FakeURLProtocol.requests[0]
        XCTAssertEqual(r.url?.path, "/auth/login")
        XCTAssertEqual(r.httpMethod, "POST")
        XCTAssertNil(r.value(forHTTPHeaderField: "Authorization"), "login não envia Authorization")
        let sent = try JSONSerialization.jsonObject(with: r.httpBody!) as! [String: String]
        XCTAssertEqual(sent, ["username": "u", "password": "p"])
    }

    func testLoginWithMalformedJWTIsDecodingError() async throws {
        FakeURLProtocol.reset([.http(status: 200, contentType: "application/json",
                                     body: Data(#"{"accessToken":"lixo","tokenType":"Bearer","expiresAt":"2026-12-15T04:39:39Z"}"#.utf8))])
        await assertThrows(.decoding) { _ = try await self.makeAPI().login(username: "u", password: "p") }
    }

    func testBalancesSendsBearer() async throws {
        FakeURLProtocol.reset([try fixture("saldo_200").reply])
        let list = try await makeAPI().balances()
        XCTAssertEqual(list.count, 2)
        let r = FakeURLProtocol.requests[0]
        XCTAssertEqual(r.url?.path, "/carteiras/me/saldo")
        XCTAssertEqual(r.value(forHTTPHeaderField: "Authorization"), "Bearer tok-123")
    }

    func testStatementThreeShapesAndSixDigitDates() async throws {
        FakeURLProtocol.reset([try fixture("extrato_200").reply])
        let page = try await makeAPI().statement(page: 2, size: 5)
        let q = URLComponents(url: FakeURLProtocol.requests[0].url!, resolvingAgainstBaseURL: false)!.queryItems!
        XCTAssertEqual(q.first { $0.name == "page" }?.value, "2")
        XCTAssertEqual(q.first { $0.name == "size" }?.value, "5")
        let byType = Dictionary(page.content.map { ($0.tipo, $0) }, uniquingKeysWith: { first, _ in first })
        let estorno = try XCTUnwrap(byType[.estorno]); let debito = try XCTUnwrap(byType[.debito]); let credito = try XCTUnwrap(byType[.credito])
        XCTAssertNotNil(estorno.estabelecimentoId); XCTAssertNotNil(estorno.lancamentoEstornadoId)
        XCTAssertNotNil(debito.estabelecimentoId); XCTAssertNil(debito.lancamentoEstornadoId)
        XCTAssertNil(credito.estabelecimentoId); XCTAssertNil(credito.lancamentoEstornadoId)
        XCTAssertGreaterThan(estorno.criadoEm, debito.criadoEm)
    }

    func testSalesPageDecodesWithoutWallet() async throws {
        FakeURLProtocol.reset([try fixture("vendas_200").reply])
        let page = try await makeAPI().sales(page: 3, size: 20)
        let request = FakeURLProtocol.requests[0]
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.url?.path, "/estabelecimentos/me/vendas")
        XCTAssertEqual(request.url?.query, "page=3&size=20")
        XCTAssertEqual(page.content.map(\.lancamentoId), [4, 3, 2])
        XCTAssertEqual(page.content.map(\.valorCentavos), [990, 2550, 1500])
        XCTAssertEqual(page.content.map(\.estornada), [false, true, false])
        XCTAssertEqual(page.content.map { $0.estornadaEm != nil }, [false, true, false])
        XCTAssertEqual(page.totalPages, 1)
    }

    func testEmptyStatement() async throws {
        FakeURLProtocol.reset([try fixture("extrato_200_vazio").reply])
        let page = try await makeAPI().statement(page: 0, size: 20)
        XCTAssertTrue(page.content.isEmpty)
    }

    func testCreditUsesLowercasePathAndBody() async throws {
        FakeURLProtocol.reset([try fixture("credito_201").reply])
        let rec = try await makeAPI().credit(carteiraId: UUID(uuidString: "ABCDEFAB-0000-0000-0000-000000000001")!, valorCentavos: 2500,
                                              idempotencyKey: "chave-credito")
        XCTAssertGreaterThan(rec.lancamentoId, 0)
        let r = FakeURLProtocol.requests[0]
        XCTAssertEqual(r.url?.path, "/carteiras/abcdefab-0000-0000-0000-000000000001/creditos")
        XCTAssertEqual(try JSONSerialization.jsonObject(with: r.httpBody!) as? [String: Int], ["valorCentavos": 2500])
        XCTAssertEqual(r.value(forHTTPHeaderField: "Idempotency-Key"), "chave-credito")
    }

    func testPurchaseHeadersAndReplayIdentical() async throws {
        FakeURLProtocol.reset([try fixture("compra_201").reply, try fixture("compra_201_replay").reply])
        let api = makeAPI()
        let a = try await api.purchase(carteiraId: cart, valorCentavos: 2000, idempotencyKey: "chave-1")
        let b = try await api.purchase(carteiraId: cart, valorCentavos: 2000, idempotencyKey: "chave-1")
        XCTAssertEqual(a, b)
        for r in FakeURLProtocol.requests {
            XCTAssertEqual(r.value(forHTTPHeaderField: "Idempotency-Key"), "chave-1")
            XCTAssertEqual(r.value(forHTTPHeaderField: "Authorization"), "Bearer tok-123")
            XCTAssertEqual(r.value(forHTTPHeaderField: "Content-Type"), "application/json")
        }
        let sent = try JSONSerialization.jsonObject(with: FakeURLProtocol.requests[0].httpBody!) as! [String: Any]
        XCTAssertEqual(sent["carteiraId"] as? String, cart.uuidString.lowercased())
        XCTAssertEqual(sent["valorCentavos"] as? Int, 2000)
    }

    /// U5: UUID sempre em minúsculas no corpo e no path, mesmo que o UUID de entrada tenha sido criado em maiúsculas.
    func testUUIDsAreLowercaseInBodyAndPath() async throws {
        let upper = UUID(uuidString: "ABCDEFAB-ABCD-ABCD-ABCD-ABCDEFABCDEF")!
        FakeURLProtocol.reset([try fixture("compra_201").reply, try fixture("credito_201").reply])
        let api = makeAPI()
        _ = try await api.purchase(carteiraId: upper, valorCentavos: 100, idempotencyKey: "k")
        _ = try await api.credit(carteiraId: upper, valorCentavos: 100, idempotencyKey: "k")
        let body = String(data: FakeURLProtocol.requests[0].httpBody!, encoding: .utf8)!
        XCTAssertTrue(body.contains("abcdefab-abcd-abcd-abcd-abcdefabcdef"))
        XCTAssertFalse(body.contains("ABCDEF"))
        XCTAssertEqual(FakeURLProtocol.requests[1].url?.path, "/carteiras/abcdefab-abcd-abcd-abcd-abcdefabcdef/creditos")
    }

    func testReverse() async throws {
        FakeURLProtocol.reset([try fixture("estorno_201").reply])
        let r = try await makeAPI().reverse(compraId: 3)
        XCTAssertEqual(r.compraId, 3)
        XCTAssertEqual(FakeURLProtocol.requests[0].url?.path, "/compras/3/estorno")
        XCTAssertEqual(FakeURLProtocol.requests[0].httpMethod, "POST")
    }

    // MARK: mapeamento de erros com fixtures reais

    func assertThrows(_ expected: APIError, file: StaticString = #filePath, line: UInt = #line,
                      _ op: () async throws -> Void) async {
        do { try await op(); XCTFail("deveria lançar \(expected)", file: file, line: line) }
        catch { XCTAssertEqual(error as? APIError, expected, file: file, line: line) }
    }

    func testLogin401IsInvalidCredentialsButOtherRoutes401IsSessionExpired() async throws {
        FakeURLProtocol.reset([try fixture("login_401_credenciais").reply])
        await assertThrows(.invalidCredentials) { _ = try await self.makeAPI().login(username: "u", password: "x") }
        for name in ["auth_401_token_ausente", "auth_401_token_expirado"] {
            FakeURLProtocol.reset([try fixture(name).reply])
            await assertThrows(.sessionExpired) { _ = try await self.makeAPI().balances() }
        }
    }

    func testStatusMappingFromRealFixtures() async throws {
        let cases: [(String, (URLSessionBeneficiosAPI) async throws -> Void, APIError)] = [
            ("auth_403_perfil_errado", { _ = try await $0.balances() }, .forbidden),
            ("estorno_403", { _ = try await $0.reverse(compraId: 1) }, .forbidden),
            ("estorno_404", { _ = try await $0.reverse(compraId: 1) }, .notFound(try self.detail("estorno_404"))),
            ("estorno_409", { _ = try await $0.reverse(compraId: 1) }, .conflict(try self.detail("estorno_409"))),
            ("estorno_422", { _ = try await $0.reverse(compraId: 1) }, .unprocessable("Somente lançamentos de compra podem ser estornados")),
            ("compra_409", { _ = try await $0.purchase(carteiraId: self.cart, valorCentavos: 1, idempotencyKey: "k") }, .conflict(try self.detail("compra_409"))),
            ("compra_422_saldo", { _ = try await $0.purchase(carteiraId: self.cart, valorCentavos: 1, idempotencyKey: "k") }, .unprocessable(try self.detail("compra_422_saldo"))),
            ("compra_422_categoria", { _ = try await $0.purchase(carteiraId: self.cart, valorCentavos: 1, idempotencyKey: "k") }, .unprocessable(try self.detail("compra_422_categoria"))),
            ("compra_400_sem_idempotency_key", { _ = try await $0.purchase(carteiraId: self.cart, valorCentavos: 1, idempotencyKey: "k") }, .validation(try self.detail("compra_400_sem_idempotency_key"))),
            ("compra_503", { _ = try await $0.purchase(carteiraId: self.cart, valorCentavos: 1, idempotencyKey: "k") }, .lockTimeout)
        ]
        for (name, op, expected) in cases {
            FakeURLProtocol.reset([try fixture(name).reply])
            let api = makeAPI()
            await assertThrows(expected) { try await op(api) }
        }
    }

    func detail(_ name: String) throws -> String { (try fixture(name).bodyJSON["detail"] as? String) ?? "" }

    func testProblemDetailWithoutTypeDecodes() throws {
        for name in ["compra_503", "auth_401_token_ausente", "estorno_404"] {
            let p = try JSONDecoder().decode(ProblemDetail.self, from: try fixture(name).body)
            XCTAssertNil(p.type); XCTAssertNotNil(p.detail); XCTAssertNotNil(p.status)
        }
        XCTAssertNil(try JSONDecoder().decode(ProblemDetail.self, from: try fixture("auth_401_token_ausente").body).instance)
        XCTAssertEqual(try JSONDecoder().decode(ProblemDetail.self, from: Data("{}".utf8)), ProblemDetail())
    }

    func testPurchase422BodyWithOnlyStatusMapsNotDecoding() async throws {
        FakeURLProtocol.reset([.http(status: 422, contentType: "application/problem+json", body: Data(#"{"status":422}"#.utf8))])
        await assertThrows(.unprocessable("")) { _ = try await self.makeAPI().reverse(compraId: 1) }
    }

    func testNonJSONAndGatewayErrors() async {
        for status in [500, 502, 504] {
            FakeURLProtocol.reset([.http(status: status, contentType: "text/html", body: Data("<html>Bad Gateway</html>".utf8))])
            await assertThrows(.server(status)) { _ = try await self.makeAPI().balances() }
        }
        FakeURLProtocol.reset([.http(status: 400, contentType: "text/plain", body: Data("oops".utf8))])
        await assertThrows(.server(400)) { _ = try await self.makeAPI().balances() }
    }

    func testNetworkErrors() async {
        for code in [URLError.Code.timedOut, .notConnectedToInternet, .cannotConnectToHost, .networkConnectionLost] {
            FakeURLProtocol.reset([.failure(code)])
            await assertThrows(.network) { _ = try await self.makeAPI().balances() }
        }
    }

    func testUnexpectedSuccessBodyIsDecodingError() async {
        FakeURLProtocol.reset([.http(status: 200, contentType: "application/json", body: Data("[1,2]".utf8))])
        await assertThrows(.decoding) { _ = try await self.makeAPI().balances() }
    }

    func testDetailIsSanitizedControlCharsTruncatedAndNoTitleFallback() {
        // Falha se o filtro de caracteres de controle for removido: "\u0007" e "\n" não podem sobreviver.
        let dirty = Data(#"{"detail":"  ab\u0007c\nd\u0000e  "}"#.utf8)
        XCTAssertEqual(URLSessionBeneficiosAPI.map(status: 409, data: dirty, isLogin: false), .conflict("abcde"))
        let long = Data((#"{"detail":""# + String(repeating: "a", count: 500) + #""}"#).utf8)
        guard case .conflict(let d) = URLSessionBeneficiosAPI.map(status: 409, data: long, isLogin: false) else { return XCTFail() }
        XCTAssertEqual(d.count, 200)
        // title (inglês) nunca vira detail
        let onlyTitle = Data(#"{"title":"Conflict","status":409}"#.utf8)
        XCTAssertEqual(URLSessionBeneficiosAPI.map(status: 409, data: onlyTitle, isLogin: false), .conflict(""))
    }

    func testSessionConfigurationIsEphemeralWith30sTimeout() {
        let c = URLSessionBeneficiosAPI.makeSession().configuration
        XCTAssertEqual(c.timeoutIntervalForRequest, 30)
        XCTAssertEqual(c.timeoutIntervalForResource, 60)
        XCTAssertNil(c.urlCache); XCTAssertNil(c.httpCookieStorage)
        XCTAssertFalse(c.httpShouldSetCookies)
    }

    /// Usa o init DEFAULT (sem FakeURLProtocol): a sessão real criada pelo cliente tem a configuração segura.
    func testDefaultInitUsesEphemeralSessionWithTimeouts() throws {
        let api = URLSessionBeneficiosAPI(baseURL: base)
        let c = api.session
        XCTAssertEqual(c.configuration.timeoutIntervalForRequest, 30)
        XCTAssertEqual(c.configuration.timeoutIntervalForResource, 60)
        XCTAssertNil(c.configuration.urlCache); XCTAssertNil(c.configuration.httpCookieStorage)
        XCTAssertFalse(c.configuration.httpShouldSetCookies)
        XCTAssertNotEqual(c, URLSession.shared)
    }

    // MARK: PurchaseAttempt sobre o cliente real (URLProtocol falso)

    func testPurchaseAttemptReusesKeyAfter503AndNetworkThenNewKeyAfter201() async throws {
        FakeURLProtocol.reset([try fixture("compra_503").reply, .failure(.timedOut),
                               try fixture("compra_201").reply, try fixture("compra_201").reply])
        let api = makeAPI(); let attempt = PurchaseAttempt()
        func go() async -> Error? {
            do { _ = try await attempt.submit(carteiraId: cart, valorCentavos: 2000, using: api); return nil } catch { return error }
        }
        let e1 = await go(); let e2 = await go(); let e3 = await go(); let e4 = await go()
        XCTAssertEqual(e1 as? APIError, .lockTimeout); XCTAssertEqual(e2 as? APIError, .network)
        XCTAssertNil(e3); XCTAssertNil(e4)
        let keys = FakeURLProtocol.requests.map { $0.value(forHTTPHeaderField: "Idempotency-Key")! }
        XCTAssertEqual(keys.count, 4)
        XCTAssertEqual(keys[0], keys[1]); XCTAssertEqual(keys[1], keys[2])
        XCTAssertNotEqual(keys[2], keys[3], "após 201 a próxima compra usa chave nova")
        XCTAssertEqual(keys[0], keys[0].lowercased())
    }

    // MARK: configuração

    func testAPIConfiguration() throws {
        XCTAssertTrue(APIConfiguration.isDebugBuild, "DEBUG deve estar definido no pacote em Debug")
        XCTAssertEqual(try APIConfiguration.baseURL(infoDictionary: ["API_BASE_URL": "http://localhost:8080"]).absoluteString, "http://localhost:8080")
        XCTAssertThrowsError(try APIConfiguration.baseURL(infoDictionary: [:]))
        XCTAssertThrowsError(try APIConfiguration.baseURL(infoDictionary: ["API_BASE_URL": "ftp://x"]))
    }

    /// Exercita o ramo !DEBUG (https obrigatório) por função pura.
    func testHTTPSRequiredBranch() throws {
        XCTAssertThrowsError(try APIConfiguration.validate("http://localhost:8080", requireHTTPS: true)) {
            XCTAssertEqual($0 as? APIConfigurationError, .insecureURL)
        }
        XCTAssertEqual(try APIConfiguration.validate("https://api.exemplo.invalid", requireHTTPS: true).scheme, "https")
        XCTAssertNoThrow(try APIConfiguration.validate("http://localhost:8080", requireHTTPS: false))
        XCTAssertThrowsError(try APIConfiguration.validate(nil, requireHTTPS: true))
    }
}
