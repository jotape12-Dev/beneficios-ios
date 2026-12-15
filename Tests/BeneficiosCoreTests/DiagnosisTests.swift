import XCTest
@testable import BeneficiosCore

/// Cliente do diagnóstico contra respostas REAIS da stack local (feat/stack a6b830e; stream feat/ops 6eb3d81).
final class DiagnosisTests: XCTestCase {
    let base = URL(string: "http://127.0.0.1:18000")!
    let attempt = UUID(uuidString: "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee")!

    func makeAPI(token: String? = "tok-123") -> URLSessionDiagnosisAPI {
        URLSessionDiagnosisAPI(baseURL: base, session: FakeURLProtocol.makeSession(), tokenProvider: { token })
    }

    func fx(_ n: String) throws -> FakeURLProtocol.Reply { try Fixture.load(n).reply }

    func request() throws -> DiagnosisRequest { try .forAttempt(attempt) }

    func assertThrows<E: Error & Equatable>(_ expected: E, file: StaticString = #filePath, line: UInt = #line,
                                           _ op: () async throws -> Void) async {
        do { try await op(); XCTFail("deveria lançar \(expected)", file: file, line: line) }
        catch { XCTAssertEqual(error as? E, expected, "\(error)", file: file, line: line) }
    }

    // MARK: request

    func testRequestBodyCarriesOnlyQuestionSelectorAndLocale() async throws {
        FakeURLProtocol.reset([try fx("diag_200_explicada_categoria")])
        _ = try await makeAPI().diagnose(try request())
        let r = FakeURLProtocol.requests[0]
        XCTAssertEqual(r.url?.path, "/v1/diagnoses")
        XCTAssertEqual(r.value(forHTTPHeaderField: "Authorization"), "Bearer tok-123")
        let body = try JSONSerialization.jsonObject(with: r.httpBody!) as! [String: Any]
        XCTAssertEqual(Set(body.keys), ["question", "attemptId", "locale"])
        XCTAssertEqual(body["attemptId"] as? String, attempt.uuidString.lowercased())
        XCTAssertEqual(body["locale"] as? String, "pt-BR")
        XCTAssertEqual(body["question"] as? String, DiagnosisRequest.defaultQuestion)
    }

    func testFiltersSelectorAndNoSelector() throws {
        let f = try DiagnosisRequest(question: "x", selector: .filters(localDate: "2026-12-15", amountCents: 8100))
        XCTAssertEqual(f.jsonBody["filters"] as? [String: AnyHashable], ["localDate": "2026-12-15", "amountCents": Int64(8100)])
        XCTAssertNil(f.jsonBody["attemptId"])
        let none = try DiagnosisRequest(question: "x")
        XCTAssertEqual(Set(none.jsonBody.keys), ["question", "locale"])
    }

    func testLocalDateUsesServiceTimeZoneNotDevice() {
        // 2026-12-16T01:30Z é 2026-12-15 em São Paulo (UTC-3).
        let instant = Date(timeIntervalSince1970: 1_797_384_600)
        XCTAssertEqual(DiagnosisRequest.localDate(instant), "2026-12-15")
    }

    func testInvalidRequestsAreRejectedLocally() {
        XCTAssertThrowsError(try DiagnosisRequest(question: "   "))
        XCTAssertThrowsError(try DiagnosisRequest(question: String(repeating: "a", count: 501)))
        XCTAssertThrowsError(try DiagnosisRequest(question: "x", selector: .filters(localDate: "15/12/2026", amountCents: 1)))
        XCTAssertThrowsError(try DiagnosisRequest(question: "x", selector: .filters(localDate: "2026-12-15", amountCents: 0)))
    }

    /// Nunca enviar OTP/credencial: a barreira local recusa ANTES da rede.
    func testSensitiveQuestionNeverLeavesDevice() async throws {
        let sensitive = ["Meu código é 482913, por que não passou?", "codigo: 1234", "OTP 99887766",
                         "senha: hunter2", "Bearer abc.def", "token=xyz", "eyJhbGciOi.eyJzdWIi.sig", "cartão 4111 1111 1111"]
        for q in sensitive {
            XCTAssertThrowsError(try DiagnosisRequest(question: q), q) { XCTAssertEqual($0 as? DiagnosisError, .sensitiveQuestion) }
        }
        let fine = ["Por que minha compra de R$ 82,00 não passou?", "Compra de 2026-12-15 de 81 reais", "O que houve ontem?"]
        for q in fine { XCTAssertNoThrow(try DiagnosisRequest(question: q), q) }
    }

    // MARK: respostas reais

    func testExplainedCategory() async throws {
        FakeURLProtocol.reset([try fx("diag_200_explicada_categoria")])
        let r = try await makeAPI().diagnose(try request())
        XCTAssertEqual(r.outcome, .explained)
        XCTAssertEqual(r.status, .attempt(.declined))
        XCTAssertEqual(r.reasonCode, .categoryMismatch)
        XCTAssertEqual(r.mode, .rules)
        XCTAssertNotNil(r.asOf)
        XCTAssertFalse(r.message.isEmpty)
        guard case .decision(_, let fields)? = r.evidence.first else { return XCTFail("sem evidência da decisão") }
        XCTAssertTrue(fields.contains("reasonCode"))
    }

    func testExplainedInsufficientFundsCitesHistoricalBalance() async throws {
        FakeURLProtocol.reset([try fx("diag_200_explicada_saldo")])
        let r = try await makeAPI().diagnose(try request())
        XCTAssertEqual(r.reasonCode, .insufficientFunds)
        XCTAssertEqual(r.nextAction, .viewWallet)
        XCTAssertTrue(r.message.contains("R$ 24,00"))
    }

    func testPendingIsStatusOnlyAndPointsToOfficialFlow() async throws {
        FakeURLProtocol.reset([try fx("diag_200_pendente")])
        let r = try await makeAPI().diagnose(try request())
        XCTAssertEqual(r.outcome, .statusOnly)
        XCTAssertEqual(r.status, .attempt(.pendingConfirmation))
        XCTAssertEqual(r.nextAction, .openOfficialFlow)
        XCTAssertNil(r.message.range(of: #"\d{6}"#, options: .regularExpression), "nunca ecoa código")
    }

    func testApprovedAndReversedAreStatusOnly() async throws {
        for (name, status) in [("diag_200_aprovada", AttemptStatus.approved), ("diag_200_estornada", .reversed)] {
            FakeURLProtocol.reset([try fx(name)])
            let r = try await makeAPI().diagnose(try request())
            XCTAssertEqual(r.outcome, .statusOnly, name)
            XCTAssertEqual(r.status, .attempt(status), name)
        }
    }

    func testNeedsSelectionHasCandidates() async throws {
        FakeURLProtocol.reset([try fx("diag_200_selecao")])
        let r = try await makeAPI().diagnose(try DiagnosisRequest(question: "x", selector: .filters(localDate: "2026-12-15", amountCents: 8100)))
        XCTAssertEqual(r.outcome, .needsSelection)
        XCTAssertEqual(r.nextAction, .selectAttempt)
        XCTAssertEqual(r.candidates.count, 2)
        XCTAssertNil(r.attemptId)
        XCTAssertTrue(r.candidates.allSatisfy { $0.amountCents == 8100 })
    }

    func testSelectedCandidateExplains() async throws {
        FakeURLProtocol.reset([try fx("diag_200_selecionada")])
        let r = try await makeAPI().diagnose(try request())
        XCTAssertNotEqual(r.outcome, .needsSelection)
        XCTAssertNotNil(r.attemptId)
    }

    func testInsufficientEvidenceCarriesReviewableDraft() async throws {
        FakeURLProtocol.reset([try fx("diag_200_evidencia_insuficiente")])
        let r = try await makeAPI().diagnose(try request())
        XCTAssertEqual(r.outcome, .insufficientEvidence)
        XCTAssertEqual(r.nextAction, .reviewSupportDraft)
        let draft = try XCTUnwrap(r.supportDraft)
        XCTAssertEqual(draft.reference, r.requestId)
        XCTAssertTrue(draft.plainText.contains(draft.gap))
    }

    func testCandidateAttemptsPage() async throws {
        FakeURLProtocol.reset([try fx("diag_attempts_200_pagina")])
        let page = try await makeAPI().candidateAttempts(try AttemptQuery(limit: 2))
        XCTAssertEqual(page.items.count, 2)
        XCTAssertNotNil(page.nextCursor)
        XCTAssertEqual(FakeURLProtocol.requests[0].url?.query, "limit=2")
    }

    func testStructuredErrors() async throws {
        func id(_ n: String) throws -> String { try Fixture.load(n).bodyJSON["requestId"] as! String }
        let cases: [(String, Error)] = [
            ("diag_403", DiagnosisError.forbidden(requestId: try id("diag_403"))),
            ("diag_404", DiagnosisError.notFound(requestId: try id("diag_404"))),
            ("diag_422_entrada", DiagnosisError.invalidInput(message: "Entrada inválida.", requestId: try id("diag_422_entrada"))),
            ("diag_422_segredo", DiagnosisError.invalidInput(
                message: "Não compartilhe senhas, tokens ou códigos. Reformule a pergunta sem esses dados.", requestId: try id("diag_422_segredo"))),
            ("diag_429", DiagnosisError.rateLimited(requestId: try id("diag_429"))),
            ("diag_503", DiagnosisError.unavailable(requestId: try id("diag_503")))
        ]
        for (name, expected) in cases {
            FakeURLProtocol.reset([try fx(name)])
            do { _ = try await makeAPI().diagnose(try request()); XCTFail(name) }
            catch { XCTAssertEqual(error as? DiagnosisError, expected as? DiagnosisError, name) }
        }
        FakeURLProtocol.reset([try fx("diag_401")])
        await assertThrows(APIError.sessionExpired) { _ = try await self.makeAPI().diagnose(try self.request()) }
    }

    func testNoTokenFailsWithoutNetwork() async throws {
        FakeURLProtocol.reset([])
        await assertThrows(APIError.sessionExpired) { _ = try await self.makeAPI(token: nil).diagnose(try self.request()) }
        XCTAssertTrue(FakeURLProtocol.requests.isEmpty)
    }

    func testNetworkFailure() async throws {
        FakeURLProtocol.reset([.failure(.notConnectedToInternet)])
        await assertThrows(DiagnosisError.network) { _ = try await self.makeAPI().diagnose(try self.request()) }
    }

    // MARK: stream (SSE real)

    func collect(_ stream: AsyncThrowingStream<DiagnosisStreamEvent, Error>) async -> ([DiagnosisStreamEvent], Error?) {
        var events: [DiagnosisStreamEvent] = []
        do { for try await e in stream { events.append(e) }; return (events, nil) }
        catch { return (events, error) }
    }

    func testStreamProgressThenResult() async throws {
        FakeURLProtocol.reset([try fx("stream_200_explicada")])
        let (events, error) = await collect(makeAPI().diagnoseStream(try request()))
        XCTAssertNil(error)
        XCTAssertEqual(events.count, 2)
        guard case .progress(let pid) = events[0], case .result(let r) = events[1] else { return XCTFail("\(events)") }
        XCTAssertEqual(pid, r.requestId, "mesmo requestId")
        XCTAssertEqual(r.outcome, .explained)
        let req = FakeURLProtocol.requests[0]
        XCTAssertEqual(req.url?.path, "/v1/diagnoses/stream")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Accept"), "text/event-stream")
    }

    func testStreamPendingAndSelection() async throws {
        for (name, outcome) in [("stream_200_pendente", DiagnosisOutcome.statusOnly), ("stream_200_selecao", .needsSelection)] {
            FakeURLProtocol.reset([try fx(name)])
            let (events, error) = await collect(makeAPI().diagnoseStream(try request()))
            XCTAssertNil(error, name)
            guard case .result(let r)? = events.last else { return XCTFail(name) }
            XCTAssertEqual(r.outcome, outcome, name)
        }
    }

    /// (1) falhas antes da autorização/limite/guarda: HTTP JSON normal, não evento.
    func testStreamPreAuthorizationFailuresAreHTTPErrors() async throws {
        FakeURLProtocol.reset([try fx("stream_401")])
        var (_, error) = await collect(makeAPI().diagnoseStream(try request()))
        XCTAssertEqual(error as? APIError, .sessionExpired)
        for (name, check) in [("stream_422_segredo", { (e: DiagnosisError?) in if case .invalidInput = e { return true }; return false }),
                              ("stream_404_alheia", { (e: DiagnosisError?) in if case .notFound = e { return true }; return false })] {
            FakeURLProtocol.reset([try fx(name)])
            (_, error) = await collect(makeAPI().diagnoseStream(try request()))
            XCTAssertTrue(check(error as? DiagnosisError), "\(name): \(String(describing: error))")
        }
    }

    /// (2) ENABLE_STREAMING=false: 503 antes do stream => streamUnavailable (runner cai na rota normal).
    func testStreamDisabledIsStreamUnavailable() async throws {
        FakeURLProtocol.reset([try fx("stream_503_desligado")])
        let (_, error) = await collect(makeAPI().diagnoseStream(try request()))
        XCTAssertEqual(error as? DiagnosisError, .streamUnavailable)
    }

    /// Evento `error`: quadro no formato exato do servidor (`sse()` de app/api/diagnosis.py) com ErrorResponse real.
    func testStreamErrorEventIsDefinitive() async throws {
        let errorBody = String(decoding: try Fixture.load("diag_503").body, as: UTF8.self)
        let sse = "event: progress\ndata: {\"requestId\":\"r1\",\"stage\":\"CHECKING\"}\n\nevent: error\ndata: \(errorBody)\n\n"
        FakeURLProtocol.reset([.http(status: 200, contentType: "text/event-stream; charset=utf-8", body: Data(sse.utf8))])
        let (events, error) = await collect(makeAPI().diagnoseStream(try request()))
        XCTAssertEqual(events, [.progress(requestId: "r1")])
        guard case .unavailable? = error as? DiagnosisError else { return XCTFail("\(String(describing: error))") }
    }

    /// (3) fim sem result/error = conexão caída. Derivado do stream real truncado após o `progress`.
    func testStreamEndWithoutTerminalIsConnectionDropped() async throws {
        let full = try Fixture.load("stream_200_explicada")
        let text = String(decoding: full.body, as: UTF8.self)
        let truncated = String(text[..<text.range(of: "event: result")!.lowerBound])
        FakeURLProtocol.reset([.http(status: 200, contentType: full.contentType, body: Data(truncated.utf8))])
        let (events, error) = await collect(makeAPI().diagnoseStream(try request()))
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(error as? DiagnosisError, .connectionDropped)
        // Resultado pela metade (sem linha vazia final) também não conta.
        let half = String(text.dropLast(30))
        FakeURLProtocol.reset([.http(status: 200, contentType: full.contentType, body: Data(half.utf8))])
        let (_, error2) = await collect(makeAPI().diagnoseStream(try request()))
        XCTAssertEqual(error2 as? DiagnosisError, .connectionDropped)
    }

    func testSSEParserHandlesCRLFCommentsAndMultilineData() {
        var p = SSEParser()
        var out: [SSEParser.Event] = []
        for b in Array(": ping\r\nevent: result\r\ndata: a\r\ndata: b\r\n\r\ndata: x\n\n".utf8) {
            if let e = p.feed(b) { out.append(e) }
        }
        XCTAssertEqual(out, [.init(name: "result", data: "a\nb"), .init(name: "message", data: "x")])
    }

    // MARK: runner (política do app)

    func testRunnerFallsBackToNormalRouteWhenStreamingDisabled() async throws {
        FakeURLProtocol.reset([try fx("stream_503_desligado"), try fx("diag_200_explicada_categoria")])
        let r = try await DiagnosisRunner(api: makeAPI()).run(try request())
        XCTAssertEqual(r.outcome, .explained)
        XCTAssertEqual(FakeURLProtocol.requests.map { $0.url?.path }, ["/v1/diagnoses/stream", "/v1/diagnoses"])
    }

    func testRunnerRetriesByNormalRouteAfterDrop() async throws {
        let text = String(decoding: try Fixture.load("stream_200_explicada").body, as: UTF8.self)
        let truncated = String(text[..<text.range(of: "event: result")!.lowerBound])
        FakeURLProtocol.reset([.http(status: 200, contentType: "text/event-stream", body: Data(truncated.utf8)),
                               try fx("diag_200_pendente")])
        let progress = Counter()
        let r = try await DiagnosisRunner(api: makeAPI()).run(try request()) { _ = await progress.next() }
        XCTAssertEqual(r.outcome, .statusOnly, "vale o resultado da repetição, não o parcial")
        let progressCount = await progress.value
        XCTAssertEqual(progressCount, 1)
        XCTAssertEqual(FakeURLProtocol.requests.count, 2)
    }

    /// Mira (BAIXA): cancelar durante o stream não pode disparar a rota normal de recuo.
    func testCancelDuringStreamNeverFallsBack() async throws {
        let api = HangingStreamAPI()
        let request = try request()
        let task = Task { try await DiagnosisRunner(api: api).run(request) }
        while await api.streamOpened == false { await Task.yield() }
        task.cancel()
        do { _ = try await task.value; XCTFail("deveria cancelar") } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
        let normal = await api.normalCalls
        XCTAssertEqual(normal, 0, "cancelamento não repete pela rota normal")
    }

    func testRunnerDoesNotRetryOnDefinitiveErrors() async throws {
        FakeURLProtocol.reset([try fx("stream_422_segredo")])
        do { _ = try await DiagnosisRunner(api: makeAPI()).run(try request()); XCTFail() }
        catch { if case .invalidInput? = error as? DiagnosisError {} else { XCTFail("\(error)") } }
        XCTAssertEqual(FakeURLProtocol.requests.count, 1)
    }

    func testRunnerWithoutStreamingUsesNormalRoute() async throws {
        FakeURLProtocol.reset([try fx("diag_200_explicada_saldo")])
        _ = try await DiagnosisRunner(api: makeAPI(), streaming: false).run(try request())
        XCTAssertEqual(FakeURLProtocol.requests.map { $0.url?.path }, ["/v1/diagnoses"])
    }

    // MARK: sessão

    func testDiagnosis401RefreshesAndRetries() async throws {
        let newJWT = TestSupport.validJWT()
        var token = try Fixture.load("refresh_200").bodyJSON
        token["accessToken"] = newJWT; token["refreshToken"] = "rt-2"
        let now = Date()
        token["expiresAt"] = ISO8601Date.format(now.addingTimeInterval(900))
        token["refreshExpiresAt"] = ISO8601Date.format(now.addingTimeInterval(86_400))
        let store = InMemorySessionStore(initialSession: Session(
            accessToken: "old", expiresAt: now.addingTimeInterval(600), perfil: .colaborador, userId: TestSupport.uid,
            refreshToken: "rt-1", refreshExpiresAt: now.addingTimeInterval(86_400)))
        let (java, _) = AuthenticatedBeneficiosAPI.live(baseURL: URL(string: "http://127.0.0.1:8080")!, store: store,
                                                        session: FakeURLProtocol.makeSession())
        let diag = AuthenticatedDiagnosisAPI.live(baseURL: base, sessions: java.sessions, session: FakeURLProtocol.makeSession())
        FakeURLProtocol.reset([try fx("stream_401"),
                               .http(status: 200, contentType: "application/json", body: try JSONSerialization.data(withJSONObject: token)),
                               try fx("stream_200_explicada")])
        let r = try await DiagnosisRunner(api: diag).run(try request())
        XCTAssertEqual(r.outcome, .explained)
        let reqs = FakeURLProtocol.requests
        XCTAssertEqual(reqs.map { $0.url?.path }, ["/v1/diagnoses/stream", "/auth/refresh", "/v1/diagnoses/stream"])
        XCTAssertEqual(reqs[2].value(forHTTPHeaderField: "Authorization"), "Bearer \(newJWT)")
    }

    func testDiagnosisFixturesHaveNoSecrets() throws {
        let dir = URL(fileURLWithPath: "\(#filePath)").deletingLastPathComponent().appendingPathComponent("Fixtures")
        for file in try FileManager.default.contentsOfDirectory(atPath: dir.path)
        where file.hasPrefix("diag_") || file.hasPrefix("stream_") {
            let text = try String(contentsOf: dir.appendingPathComponent(file), encoding: .utf8)
            XCTAssertNil(text.range(of: #"eyJ[A-Za-z0-9_-]{10,}"#, options: .regularExpression), file)
            XCTAssertFalse(text.contains("482913"), "pergunta com código não pode ser gravada: \(file)")
        }
    }
}

/// Stream que emite `progress` e fica aberto até ser cancelado; conta chamadas à rota normal.
actor HangingStreamAPIState {
    var opened = false
    var normal = 0
    func open() { opened = true }
    func callNormal() { normal += 1 }
}

final class HangingStreamAPI: DiagnosisAPI, @unchecked Sendable {
    let state = HangingStreamAPIState()
    var streamOpened: Bool { get async { await state.opened } }
    var normalCalls: Int { get async { await state.normal } }

    func diagnose(_ request: DiagnosisRequest) async throws -> DiagnosisResponse {
        await state.callNormal()
        throw DiagnosisError.network
    }

    func diagnoseStream(_ request: DiagnosisRequest) -> AsyncThrowingStream<DiagnosisStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                continuation.yield(.progress(requestId: "r"))
                await self.state.open()
                while !Task.isCancelled { try? await Task.sleep(nanoseconds: 5_000_000) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func candidateAttempts(_ query: AttemptQuery) async throws -> DiagnosisAttemptsPage { throw DiagnosisError.network }
}
