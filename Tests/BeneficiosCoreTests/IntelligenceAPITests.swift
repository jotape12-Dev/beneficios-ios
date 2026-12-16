import XCTest
@testable import BeneficiosCore

/// M7: 202 pendente, confirmação OTP com erros distintos, refresh/logout e tentativas.
/// Fixtures capturadas da beneficios-api f73fd24 local (scripts/capture-java-fixtures.py); tokens/OTP <redacted>.
final class IntelligenceAPITests: XCTestCase {
    let base = URL(string: "http://localhost:8080")!
    let cart = UUID(uuidString: "10000000-0000-0000-0000-000000000001")!
    let pendingId = UUID(uuidString: "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee")!

    func makeAPI(token: String? = "tok-123") -> URLSessionBeneficiosAPI {
        URLSessionBeneficiosAPI(baseURL: base, session: FakeURLProtocol.makeSession(), tokenProvider: { token })
    }

    func fixture(_ n: String) throws -> Fixture { try Fixture.load(n) }

    func assertThrows(_ expected: APIError, file: StaticString = #filePath, line: UInt = #line,
                      _ op: () async throws -> Void) async {
        do { try await op(); XCTFail("deveria lançar \(expected)", file: file, line: line) }
        catch { XCTAssertEqual(error as? APIError, expected, file: file, line: line) }
    }

    /// Fixture de token com o JWT de teste no lugar do `<redacted>`.
    func tokenReply(_ name: String) throws -> FakeURLProtocol.Reply {
        let f = try fixture(name)
        var body = f.bodyJSON
        XCTAssertEqual(body["accessToken"] as? String, "<redacted>", "fixture nunca guarda token real")
        body["accessToken"] = TestSupport.validJWT()
        body["refreshToken"] = "rt-novo"
        return .http(status: f.status, contentType: f.contentType, body: try JSONSerialization.data(withJSONObject: body))
    }

    // MARK: 201 x 202

    func testPurchase202IsPendingWithoutReceipt() async throws {
        let f = try fixture("compra_202")
        FakeURLProtocol.reset([f.reply])
        let result = try await makeAPI().purchase(carteiraId: cart, valorCentavos: 20_000, idempotencyKey: "k")
        let pending = try XCTUnwrap(result.pending)
        XCTAssertNil(result.receipt, "202 não é débito")
        XCTAssertEqual(pending.compraPendenteId.uuidString.lowercased(), f.bodyJSON["compraPendenteId"] as? String)
        XCTAssertNotNil(f.bodyJSON["expiraEm"])
    }

    func testPurchase202ReplayIsSamePending() async throws {
        FakeURLProtocol.reset([try fixture("compra_202").reply, try fixture("compra_202_replay").reply])
        let api = makeAPI()
        let a = try await api.purchase(carteiraId: cart, valorCentavos: 20_000, idempotencyKey: "k")
        let b = try await api.purchase(carteiraId: cart, valorCentavos: 20_000, idempotencyKey: "k")
        XCTAssertEqual(a, b)
    }

    func testPurchase201StillApproved() async throws {
        FakeURLProtocol.reset([try fixture("compra_201").reply])
        let result = try await makeAPI().purchase(carteiraId: cart, valorCentavos: 2000, idempotencyKey: "k")
        XCTAssertNotNil(result.receipt)
        XCTAssertNil(result.pending)
    }

    func testPurchase202WithReceiptShapeIsDecodingError() async throws {
        // 202 com corpo de recibo (sem compraPendenteId) não pode virar aprovação silenciosa.
        FakeURLProtocol.reset([.http(status: 202, contentType: "application/json", body: try fixture("compra_201").body)])
        await assertThrows(.decoding) {
            _ = try await self.makeAPI().purchase(carteiraId: self.cart, valorCentavos: 1, idempotencyKey: "k")
        }
    }

    func testPurchaseAttemptReleasesKeyAfterPending() async throws {
        let api = MockBeneficiosAPI()
        let pending = PendingPurchase(compraPendenteId: pendingId, expiraEm: Date(timeIntervalSince1970: 1_800_000_000))
        api.enqueuePurchaseResult(.success(.pending(pending)))
        api.enqueuePurchase(.success(TestSupport.receipt()))
        let attempt = PurchaseAttempt()
        let first = try await attempt.submit(carteiraId: cart, valorCentavos: 20_000, using: api)
        _ = try await attempt.submit(carteiraId: cart, valorCentavos: 20_000, using: api)
        XCTAssertEqual(first, .pending(pending))
        XCTAssertNotEqual(api.recordedPurchases[0].idempotencyKey, api.recordedPurchases[1].idempotencyKey,
                          "2xx (inclusive 202) libera a chave; nova compra = nova chave")
    }

    // MARK: confirmação OTP

    func testConfirmationsDecodeAndRedactCode() async throws {
        FakeURLProtocol.reset([try fixture("confirmacoes_200").reply])
        let list = try await makeAPI().confirmations()
        XCTAssertFalse(list.isEmpty)
        XCTAssertEqual(FakeURLProtocol.requests[0].url?.path, "/carteiras/me/confirmacoes")
        let item = PendingConfirmation(compraPendenteId: pendingId, estabelecimentoId: cart, categoria: "REFEICAO",
                                       valorCentavos: 20_000, codigo: "123456", expiraEm: Date())
        XCTAssertFalse(String(describing: item).contains("123456"))
        XCTAssertFalse(String(reflecting: item).contains("123456"))
    }

    func testConfirm201SendsCodeToLowercasePath() async throws {
        FakeURLProtocol.reset([try fixture("confirmar_201").reply])
        let upper = UUID(uuidString: "ABCDEFAB-ABCD-ABCD-ABCD-ABCDEFABCDEF")!
        _ = try await makeAPI().confirmPurchase(pendingId: upper, code: "654321")
        let r = FakeURLProtocol.requests[0]
        XCTAssertEqual(r.httpMethod, "POST")
        XCTAssertEqual(r.url?.path, "/compras/abcdefab-abcd-abcd-abcd-abcdefabcdef/confirmar")
        XCTAssertEqual(r.value(forHTTPHeaderField: "Authorization"), "Bearer tok-123")
        XCTAssertEqual(try JSONSerialization.jsonObject(with: r.httpBody!) as? [String: String], ["codigo": "654321"])
    }

    func testConfirmErrorsAreDistinct() async throws {
        let cases: [(String, APIError)] = [
            ("confirmar_401_codigo", .confirmationCodeInvalid),
            ("confirmar_401_sessao", .sessionExpired),
            ("confirmar_423", .confirmationExhausted),
            ("confirmar_409_usada", .confirmationExpired),
            ("confirmar_409_expirada", .confirmationExpired),
            ("confirmar_422_saldo", .unprocessable(try fixture("confirmar_422_saldo").bodyJSON["detail"] as! String))
        ]
        for (name, expected) in cases {
            FakeURLProtocol.reset([try fixture(name).reply])
            await assertThrows(expected) { _ = try await self.makeAPI().confirmPurchase(pendingId: self.pendingId, code: "000000") }
        }
    }

    func testConfirm401WithUnknownDetailFailsSafeToSessionExpired() {
        let body = Data(#"{"status":401,"detail":"Outro texto"}"#.utf8)
        XCTAssertEqual(URLSessionBeneficiosAPI.map(status: 401, data: body, route: .confirmation), .sessionExpired)
        XCTAssertEqual(URLSessionBeneficiosAPI.map(status: 401, data: Data(), route: .confirmation), .sessionExpired)
    }

    func testOtpSpecificMappingDoesNotLeakToOtherRoutes() throws {
        // 409 de compra (idempotência/cota) continua `.conflict`; 423 fora da confirmação é `.server`.
        let conflict = try fixture("compra_409")
        XCTAssertEqual(URLSessionBeneficiosAPI.map(status: 409, data: conflict.body, route: .general),
                       .conflict(conflict.bodyJSON["detail"] as! String))
        let exhausted = try fixture("confirmar_423")
        XCTAssertEqual(URLSessionBeneficiosAPI.map(status: 423, data: exhausted.body, route: .general), .server(423))
        let codeInvalid = try fixture("confirmar_401_codigo")
        XCTAssertEqual(URLSessionBeneficiosAPI.map(status: 401, data: codeInvalid.body, route: .general), .sessionExpired)
    }

    func testOtpErrorsAreDefinitiveForPurchaseAttempt() {
        for e in [APIError.confirmationCodeInvalid, .confirmationExpired, .confirmationExhausted] {
            XCTAssertTrue(PurchaseAttempt.isDefinitive(e))
        }
    }

    // MARK: refresh / logout

    func testLoginNowCarriesRefreshToken() async throws {
        FakeURLProtocol.reset([try tokenReply("login_200_com_refresh")])
        let s = try await makeAPI().login(username: "u", password: "p")
        XCTAssertEqual(s.refreshToken, "rt-novo")
        XCTAssertNotNil(s.refreshExpiresAt)
        XCTAssertFalse(String(describing: s).contains("rt-novo"))
    }

    func testRefreshIsPublicRouteAndRotates() async throws {
        FakeURLProtocol.reset([try tokenReply("refresh_200")])
        let s = try await makeAPI().refresh(refreshToken: "rt-velho")
        let r = FakeURLProtocol.requests[0]
        XCTAssertEqual(r.url?.path, "/auth/refresh")
        XCTAssertNil(r.value(forHTTPHeaderField: "Authorization"), "refresh não envia Bearer")
        XCTAssertEqual(try JSONSerialization.jsonObject(with: r.httpBody!) as? [String: String], ["refreshToken": "rt-velho"])
        XCTAssertEqual(s.refreshToken, "rt-novo")
    }

    func testRefresh401ReuseIsSessionExpired() async throws {
        FakeURLProtocol.reset([try fixture("refresh_401_reuso").reply])
        await assertThrows(.sessionExpired) { _ = try await self.makeAPI().refresh(refreshToken: "rt-velho") }
    }

    func testLogoutAccepts204() async throws {
        FakeURLProtocol.reset([.http(status: 204, contentType: "", body: Data())])
        try await makeAPI().logout(refreshToken: "rt")
        XCTAssertEqual(FakeURLProtocol.requests[0].url?.path, "/auth/logout")
        XCTAssertNil(FakeURLProtocol.requests[0].value(forHTTPHeaderField: "Authorization"))
    }

    func testLegacyKeychainSessionWithoutRefreshDecodes() throws {
        let legacy = #"{"accessToken":"a","expiresAt":0,"perfil":"COLABORADOR","userId":"11111111-2222-3333-4444-555555555555"}"#
        let s = try JSONDecoder().decode(Session.self, from: Data(legacy.utf8))
        XCTAssertNil(s.refreshToken)
        XCTAssertFalse(s.canRefresh())
    }

    // MARK: tentativas

    func testAttemptListDecodesAllRecordedStates() async throws {
        FakeURLProtocol.reset([try fixture("tentativas_200").reply])
        let page = try await makeAPI().attempts(try AttemptQuery(limit: 50))
        let statuses = Set(page.items.map(\.status))
        XCTAssertTrue(statuses.isSuperset(of: [.approved, .declined, .reversed, .exhausted, .expired]), "\(statuses)")
        XCTAssertTrue(page.items.allSatisfy { if case .unrecognized = $0.status { return false } else { return true } })
        let reasons = Set(page.items.compactMap(\.reasonCode))
        XCTAssertTrue(reasons.isSuperset(of: [.insufficientFunds, .categoryMismatch]))
        let r = FakeURLProtocol.requests[0]
        XCTAssertEqual(r.url?.path, "/carteiras/me/tentativas")
        XCTAssertEqual(URLComponents(url: r.url!, resolvingAgainstBaseURL: false)?.queryItems,
                       [URLQueryItem(name: "limit", value: "50")])
        XCTAssertNil(page.nextCursor)
    }

    func testAttemptPaginationForwardsOpaqueCursor() async throws {
        let f = try fixture("tentativas_200_pagina")
        FakeURLProtocol.reset([f.reply, try fixture("tentativas_200_vazia").reply])
        let api = makeAPI()
        let query = try AttemptQuery(limit: 2)
        let first = try await api.attempts(query)
        let cursor = try XCTUnwrap(first.nextCursor)
        XCTAssertEqual(first.items.count, 2)
        _ = try await api.attempts(query.next(cursor))
        let items = URLComponents(url: FakeURLProtocol.requests[1].url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertTrue(items.contains(URLQueryItem(name: "cursor", value: cursor)))
        XCTAssertTrue(items.contains(URLQueryItem(name: "limit", value: "2")))
    }

    func testAttemptQueryWindowIsUtcIso() throws {
        let from = Date(timeIntervalSince1970: 1_797_000_000)
        let q = try AttemptQuery(from: from, to: from.addingTimeInterval(86_400))
        XCTAssertEqual(q.queryItems.first?.value, "2026-12-11T14:40:00.000Z")
    }

    func testAttemptQueryRejectsInvalidLocally() {
        let now = Date()
        XCTAssertThrowsError(try AttemptQuery(limit: 0))
        XCTAssertThrowsError(try AttemptQuery(limit: 51))
        XCTAssertThrowsError(try AttemptQuery(from: now, to: now))
        XCTAssertThrowsError(try AttemptQuery(from: now, to: now.addingTimeInterval(AttemptQuery.maxWindow + 1)))
        XCTAssertNoThrow(try AttemptQuery(from: now, to: now.addingTimeInterval(AttemptQuery.maxWindow)))
    }

    func testAttemptDetailInsufficientFunds() async throws {
        FakeURLProtocol.reset([try fixture("tentativa_200_recusa_saldo").reply])
        let d = try await makeAPI().attempt(id: pendingId)
        XCTAssertEqual(d.status, .declined)
        XCTAssertEqual(d.reasonCode, .insufficientFunds)
        XCTAssertNotNil(d.availableCentsAtDecision)
        XCTAssertEqual(d.statusSource, .recorded)
        XCTAssertEqual(d.ruleVersion, "purchase-rules/1")
        XCTAssertEqual(d.events.map(\.type), [.decided])
        XCTAssertEqual(FakeURLProtocol.requests[0].url?.path, "/carteiras/me/tentativas/\(pendingId.uuidString.lowercased())")
    }

    func testAttemptDetailCategoryHasNoBalance() async throws {
        FakeURLProtocol.reset([try fixture("tentativa_200_recusa_categoria").reply])
        let d = try await makeAPI().attempt(id: pendingId)
        XCTAssertEqual(d.reasonCode, .categoryMismatch)
        XCTAssertNil(d.availableCentsAtDecision, "saldo só em INSUFFICIENT_FUNDS")
        XCTAssertNotEqual(d.walletCategory, d.acceptedCategory)
    }

    func testAttemptDetailReversedHasLedgerIds() async throws {
        FakeURLProtocol.reset([try fixture("tentativa_200_estornada").reply])
        let d = try await makeAPI().attempt(id: pendingId)
        XCTAssertEqual(d.status, .reversed)
        XCTAssertNotNil(d.ledgerEntryId)
        XCTAssertNotNil(d.reversalLedgerEntryId)
        XCTAssertEqual(d.events.map(\.type), [.decided, .reversed])
        XCTAssertNil(d.effectiveReason)
    }

    func testAttemptDetailExhausted() async throws {
        FakeURLProtocol.reset([try fixture("tentativa_200_esgotada").reply])
        let d = try await makeAPI().attempt(id: pendingId)
        XCTAssertEqual(d.status, .exhausted)
        XCTAssertEqual(d.events.last?.type, .exhausted)
        XCTAssertEqual(d.events.filter { $0.type == .confirmationFailed }.count, 3)
    }

    func testAttemptDetailProjectedExpiry() async throws {
        FakeURLProtocol.reset([try fixture("tentativa_200_expirada_projetada").reply])
        let d = try await makeAPI().attempt(id: pendingId)
        XCTAssertEqual(d.status, .expired)
        XCTAssertEqual(d.statusSource, .projectedExpiry)
        XCTAssertNotNil(d.pendingExpiresAt)
        XCTAssertLessThanOrEqual(d.pendingExpiresAt!, d.asOf)
    }

    /// D10 (opção A): pendente tem reasonCode nulo; motivo efetivo vem do último evento do detalhe.
    func testPendingEffectiveReasonComesFromLastEvent() async throws {
        FakeURLProtocol.reset([try fixture("tentativa_200_pendente_falhas").reply])
        let d = try await makeAPI().attempt(id: pendingId)
        XCTAssertEqual(d.status, .pendingConfirmation)
        XCTAssertNil(d.reasonCode)
        XCTAssertEqual(d.events.map(\.type), [.pendingCreated, .confirmationFailed, .confirmationDeclined])
        XCTAssertEqual(d.events.last?.status, .declined, "status do evento ≠ status da tentativa (decisão a)")
        XCTAssertEqual(d.effectiveReason, .insufficientFunds)
    }

    func testAttemptErrors() async throws {
        let cases: [(String, APIError)] = [
            ("tentativa_404", .notFound(try fixture("tentativa_404").bodyJSON["detail"] as! String)),
            ("tentativas_403_perfil", .forbidden),
            ("tentativas_401", .sessionExpired),
            ("tentativas_400_limit", .validation(try fixture("tentativas_400_limit").bodyJSON["detail"] as! String))
        ]
        for (name, expected) in cases {
            FakeURLProtocol.reset([try fixture(name).reply])
            await assertThrows(expected) { _ = try await self.makeAPI().attempts(try AttemptQuery()) }
        }
    }

    func testUnknownEnumValuesDoNotBreakDecoding() throws {
        var body = try fixture("tentativas_200").bodyJSON
        var items = body["items"] as! [[String: Any]]
        items[0]["status"] = "FUTURE_STATUS"
        items[0]["reasonCode"] = "FUTURE_REASON"
        body["items"] = items
        let page = try JSONDecoder.beneficios().decode(AttemptPage.self, from: try JSONSerialization.data(withJSONObject: body))
        XCTAssertEqual(page.items[0].status, .unrecognized("FUTURE_STATUS"))
        XCTAssertEqual(page.items[0].reasonCode, .unrecognized("FUTURE_REASON"))
        XCTAssertEqual(page.items[0].status.rawValue, "FUTURE_STATUS")
    }

    func testFixturesNeverContainSecrets() throws {
        let dir = URL(fileURLWithPath: "\(#filePath)").deletingLastPathComponent().appendingPathComponent("Fixtures")
        for file in try FileManager.default.contentsOfDirectory(atPath: dir.path) where file.hasSuffix(".json") {
            let text = try String(contentsOf: dir.appendingPathComponent(file), encoding: .utf8)
            XCTAssertNil(text.range(of: #"eyJ[A-Za-z0-9_-]{10,}"#, options: .regularExpression), "JWT em \(file)")
            if let json = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
               let body = json["body"] {
                let entries: [[String: Any]] = (body as? [[String: Any]]) ?? [(body as? [String: Any]) ?? [:]]
                for entry in entries {
                    for key in ["codigo", "refreshToken"] where entry[key] != nil {
                        XCTAssertEqual(entry[key] as? String, "<redacted>", "\(key) em \(file)")
                    }
                }
            }
        }
    }
}
