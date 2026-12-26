import XCTest

/// Jornada do colaborador (SPEC §9) contra serviços LOCAIS REAIS: beneficios-api f73fd24 + benefits-intelligence
/// feat/ops 406d411 (seed oficial A–G/L, AI_MODE=rules). Não usa mock. Endereços via variáveis de ambiente de teste:
///   TEST_RUNNER_BENEFICIOS_API_BASE_URL, TEST_RUNNER_BENEFICIOS_DIAGNOSIS_BASE_URL (repassadas ao app, só Debug).
/// Capturas ficam anexadas ao .xcresult (nome = cenário + aparência + tamanho de texto).
final class CollaboratorJourneyUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        let env = ProcessInfo.processInfo.environment
        app.launchEnvironment["BENEFICIOS_API_BASE_URL"] = env["BENEFICIOS_API_BASE_URL"] ?? "http://127.0.0.1:18480"
        app.launchEnvironment["BENEFICIOS_DIAGNOSIS_BASE_URL"] = env["BENEFICIOS_DIAGNOSIS_BASE_URL"] ?? "http://127.0.0.1:18400"
        app.launchArguments += ["-uiTestResetSession"]
        app.launch()
        login()
    }

    private var variant: String { ProcessInfo.processInfo.environment["CAPTURE_VARIANT"] ?? "claro-padrao" }

    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "\(name)-\(variant)"
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func login() {
        let user = app.textFields["login.username"]
        XCTAssertTrue(user.waitForExistence(timeout: 15))
        // Após logout o app mantém o usuário (só a senha é apagada); com texto grande o valor vem truncado.
        if !((user.value as? String) ?? "").hasPrefix("colaborador.demo@") {
            replaceText(in: user, with: "colaborador.demo@example.invalid", placeholder: "nome@exemplo.com")
        }
        replaceText(in: app.secureTextFields["login.password"], with: "password", placeholder: "Senha")
        app.buttons["login.submit"].tap()
        dismissSavePasswordSheet()
        XCTAssertTrue(app.buttons["collaborator.attempts"].waitForExistence(timeout: 15))
    }

    /// Rola a lista preguiçosa até o elemento existir (texto grande empurra células para fora da tela).
    @discardableResult
    private func revealInList(_ element: XCUIElement, max: Int = 8) -> Bool {
        var n = 0
        while !element.exists && n < max { app.swipeUp(); n += 1 }
        if element.exists { scrollTo(element) }
        return element.exists
    }

    private func logout() {
        while !app.buttons["root.logout"].exists, app.navigationBars.buttons.element(boundBy: 0).exists {
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
        app.buttons["root.logout"].tap()
        XCTAssertTrue(app.textFields["login.username"].waitForExistence(timeout: 10))
    }

    /// Login com qualquer usuário, robusto a texto grande (campo truncado na árvore de acessibilidade).
    private func login(as username: String, expect landmark: XCUIElement) {
        let user = app.textFields["login.username"]
        XCTAssertTrue(user.waitForExistence(timeout: 15))
        replaceText(in: user, with: username, placeholder: "nome@exemplo.com")
        replaceText(in: app.secureTextFields["login.password"], with: "password", placeholder: "Senha")
        app.buttons["login.submit"].tap()
        dismissSavePasswordSheet()
        XCTAssertTrue(landmark.waitForExistence(timeout: 15), "tela inicial de \(username)")
    }

    /// Toca no fim do campo (cursor no fim) e apaga o que houver antes de digitar.
    private func replaceText(in field: XCUIElement, with text: String, placeholder: String) {
        // Com texto grande o campo trunca e o toque pode pôr o cursor no MEIO: repete até esvaziar.
        func current() -> String {
            let v = (field.value as? String) ?? ""
            return v == placeholder ? "" : v
        }
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)).tap()
        var passes = 0
        while !current().isEmpty && passes < 4 {
            field.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)).tap()
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: max(current().count, 48) + 4))
            passes += 1
        }
        field.typeText(text)
    }

    /// O iOS oferece "Save Password?" após o login (folha do sistema, não do app): dispensar.
    private func dismissSavePasswordSheet(timeout: TimeInterval = 3) {
        for candidate in [app.buttons["Not Now"], app.buttons["Agora Não"],
                          XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Not Now"]] {
            if candidate.waitForExistence(timeout: timeout) { candidate.tap(); return }
        }
    }

    private func openAttempts() {
        let entry = app.buttons["collaborator.attempts"]
        let deadline = Date().addingTimeInterval(15)
        while !entry.isHittable && Date() < deadline { dismissSavePasswordSheet(timeout: 1) }
        entry.tap()
        XCTAssertTrue(app.buttons["attempts.ask"].waitForExistence(timeout: 15))
    }

    /// A lista é preguiçosa: com texto grande a linha pode estar fora da tela e ainda não existir.
    private func row(labelPrefix: String, index: Int = 0) -> XCUIElement {
        let match = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", labelPrefix))
        var n = 0
        while match.count <= index && n < 10 { app.swipeUp(); n += 1 }
        let element = match.element(boundBy: index)
        scrollTo(element)
        return element
    }

    private func scrollTo(_ element: XCUIElement, max: Int = 8) {
        var n = 0
        while !element.isHittable && n < max { app.swipeUp(); n += 1 }
    }

    /// Recusa explicada + próximo passo + fonte; recusa por categoria leva às alternativas.
    func testDeclineIsExplainedWithSourceAndNextStep() {
        openAttempts()
        let declined = row(labelPrefix: "Recusada, R$ 82,00")
        XCTAssertTrue(declined.waitForExistence(timeout: 10))
        declined.tap()
        let status = app.descendants(matching: .any)["attempt.status"]
        XCTAssertTrue(status.waitForExistence(timeout: 10))
        XCTAssertTrue(status.label.contains("Recusada"), status.label)
        let ask = app.buttons["diagnosis.ask"]
        scrollTo(ask); ask.tap()
        let message = app.staticTexts["diagnosis.message"]
        XCTAssertTrue(message.waitForExistence(timeout: 20))
        XCTAssertTrue(message.label.contains("recusada"), message.label)
        for id in ["diagnosis.nextStep", "diagnosis.decisionDate"] {
            let element = app.descendants(matching: .any)[id]
            var n = 0
            while !element.exists && n < 8 { app.swipeUp(); n += 1 }
            XCTAssertTrue(element.exists, id)
        }
        capture("recusa")
    }

    /// Pergunta sem tentativa definida e com valor repetido no dia => escolha => a tela mostra a ESCOLHIDA.
    func testAmbiguityRequiresSelectionAndShowsChosenAttempt() {
        openAttempts()
        app.buttons["attempts.ask"].tap()
        let amount = app.textFields["diagnosis.amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 10))
        amount.tap(); amount.typeText("81,00")
        let ask = app.buttons["diagnosis.ask"]
        scrollTo(ask); ask.tap()
        let candidates = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'diagnosis.candidate.'"))
        XCTAssertTrue(candidates.firstMatch.waitForExistence(timeout: 20))
        XCTAssertEqual(candidates.count, 2, "F: duas tentativas de R$ 81,00 no mesmo dia")
        capture("ambiguidade")
        candidates.element(boundBy: 1).tap()
        let chosen = app.descendants(matching: .any)["diagnosis.selected.amount"]
        XCTAssertTrue(chosen.waitForExistence(timeout: 10))
        XCTAssertTrue(chosen.label.contains("81,00") || app.staticTexts["R$ 81,00"].exists)
        XCTAssertTrue(app.staticTexts["diagnosis.message"].waitForExistence(timeout: 20))
        capture("ambiguidade-escolhida")
    }

    /// Sem correspondência => falta de evidência com rascunho revisável e descartável.
    func testInsufficientEvidenceShowsDiscardableDraft() {
        openAttempts()
        app.buttons["attempts.ask"].tap()
        let amount = app.textFields["diagnosis.amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 10))
        amount.tap(); amount.typeText("81,01")
        let ask = app.buttons["diagnosis.ask"]
        scrollTo(ask); ask.tap()
        let draft = app.staticTexts["diagnosis.draft"]
        XCTAssertTrue(draft.waitForExistence(timeout: 20))
        capture("falta-de-evidencia")
        let discard = app.buttons["diagnosis.draft.discard"]
        scrollTo(discard); discard.tap()
        XCTAssertFalse(draft.waitForExistence(timeout: 2))
    }

    /// Pendência: só o aviso do fluxo oficial; nenhum campo de código.
    func testPendingHasNoCodeEntry() throws {
        openAttempts()
        let pending = row(labelPrefix: "Aguardando confirmação")
        if !pending.waitForExistence(timeout: 5) { throw XCTSkip("pendência do seed já expirou (TTL 5 min)") }
        pending.tap()
        _ = app.descendants(matching: .any)["attempt.status"].waitForExistence(timeout: 10)
        XCTAssertTrue(revealInList(app.descendants(matching: .any)["attempt.pendingNotice"]), "aviso de pendência")
        XCTAssertFalse(app.secureTextFields.firstMatch.exists)
        XCTAssertFalse(app.textFields.matching(NSPredicate(format: "placeholderValue CONTAINS[c] 'código'")).firstMatch.exists)
        capture("pendente")
    }

    /// Alternativas por bairro (sem pedir localização) a partir de uma recusa por categoria.
    func testAlternativesByNeighborhood() {
        openAttempts()
        var found = false
        for i in 0..<2 {
            let declined = row(labelPrefix: "Recusada, R$ 82,00", index: i)
            guard declined.waitForExistence(timeout: 10) else { break }
            declined.tap()
            let link = app.buttons["attempt.alternatives"]
            _ = app.descendants(matching: .any)["attempt.status"].waitForExistence(timeout: 10)
            var n = 0
            while !link.exists && n < 6 { app.swipeUp(); n += 1 }
            if link.exists { scrollTo(link); found = true; link.tap(); break }
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
        XCTAssertTrue(found, "recusa por categoria deve oferecer alternativas")
        let field = app.textFields["alternatives.neighborhood"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap(); field.typeText("Bairro Aurora")
        app.buttons["alternatives.searchNeighborhood"].tap()
        let rows = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'alternatives.row.'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 15))
        XCTAssertTrue(rows.firstMatch.label.contains("Bairro Aurora"))
        XCTAssertFalse(app.keyboards.firstMatch.exists, "teclado não pode cobrir os resultados")
        scrollTo(rows.firstMatch)
        capture("alternativas")
    }

    /// Logout limpa: ao entrar de novo, nada do diagnóstico anterior aparece.
    func testLogoutClearsDiagnosisState() {
        openAttempts()
        app.buttons["attempts.ask"].tap()
        let ask = app.buttons["diagnosis.ask"]
        XCTAssertTrue(ask.waitForExistence(timeout: 10)); scrollTo(ask); ask.tap()
        XCTAssertTrue(app.staticTexts["diagnosis.message"].waitForExistence(timeout: 20))
        while !app.buttons["root.logout"].exists, app.navigationBars.buttons.element(boundBy: 0).exists {
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
        app.buttons["root.logout"].tap()
        XCTAssertTrue(app.textFields["login.username"].waitForExistence(timeout: 10))
        login()
        openAttempts()
        XCTAssertFalse(app.staticTexts["diagnosis.message"].exists)
    }

    /// Troca de usuário (colaborador -> RH -> colaborador): nada do diagnóstico anterior sobrevive.
    func testLogoutAndSwitchUserLeavesNoDiagnosis() {
        openAttempts()
        app.buttons["attempts.ask"].tap()
        let ask = app.buttons["diagnosis.ask"]
        XCTAssertTrue(ask.waitForExistence(timeout: 10)); scrollTo(ask); ask.tap()
        XCTAssertTrue(app.staticTexts["diagnosis.message"].waitForExistence(timeout: 20))
        logout()
        login(as: "rh.demo@example.invalid", expect: app.descendants(matching: .any)["hr.walletId"])
        XCTAssertFalse(app.buttons["collaborator.attempts"].exists)
        XCTAssertFalse(app.staticTexts["diagnosis.message"].exists)
        capture("troca-usuario-rh")
        logout()
        login(as: "colaborador.demo@example.invalid", expect: app.buttons["collaborator.attempts"])
        openAttempts()
        XCTAssertFalse(app.staticTexts["diagnosis.message"].exists)
    }

    /// IOS-M7-5 no fluxo real: os filtros só reaparecem em idle/falha. Com atraso de Debug, cancelar a consulta da
    /// escolhida é determinístico; editar o valor descarta a escolha e a nova pergunta usa o valor editado.
    /// Cria recusas de categoria (carteira Alimentação no caixa de refeição): não movimentam saldo.
    /// Só escreve numa API em 127.0.0.1.
    private func declinePurchasesOf8100(count: Int) async throws {
        let base = try XCTUnwrap(app.launchEnvironment["BENEFICIOS_API_BASE_URL"])
        try XCTSkipUnless(URL(string: base)?.host == "127.0.0.1", "Só cria dados numa API local.")
        func post(_ path: String, body: [String: Any], headers: [String: String] = [:]) async throws -> (Data, Int) {
            var request = URLRequest(url: try XCTUnwrap(URL(string: base + path)))
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            let (data, response) = try await URLSession(configuration: .ephemeral).data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        }
        struct Login: Decodable { let accessToken: String }
        let (data, _) = try await post("/auth/login", body: ["username": "estabelecimento.demo@example.invalid",
                                                             "password": "password"])
        let token = try JSONDecoder().decode(Login.self, from: data).accessToken
        for _ in 0..<count {
            let (_, status) = try await post(
                "/compras",
                body: ["carteiraId": "10000000-0000-0000-0000-000000000002", "valorCentavos": 8100],
                headers: ["Authorization": "Bearer " + token, "Idempotency-Key": UUID().uuidString])
            XCTAssertEqual(status, 422, "a compra de outra categoria deve ser recusada")
        }
    }

    @MainActor
    func testEditingAmountAfterCancelledSelectionUsesNewAmount() async throws {
        // Não depende do histórico: com compras mais novas, as de R$ 81,00 do seed saem da busca.
        try await declinePurchasesOf8100(count: 2)
        app.terminate()
        app.launchEnvironment["BENEFICIOS_UITEST_DIAGNOSIS_DELAY_MS"] = "4000"
        app.launch()
        login(as: "colaborador.demo@example.invalid", expect: app.buttons["collaborator.attempts"])
        openAttempts()
        app.buttons["attempts.ask"].tap()
        let amount = app.textFields["diagnosis.amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 10))
        amount.tap(); amount.typeText("81,00")
        let ask = app.buttons["diagnosis.ask"]
        scrollTo(ask); ask.tap()
        let candidates = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'diagnosis.candidate.'"))
        XCTAssertTrue(revealInList(candidates.firstMatch) || candidates.firstMatch.waitForExistence(timeout: 20))
        candidates.element(boundBy: 1).tap()
        let cancel = app.buttons["diagnosis.cancel"]
        XCTAssertTrue(revealInList(cancel) || cancel.waitForExistence(timeout: 3), "consulta da escolhida em andamento")
        cancel.tap()
        let selected = app.descendants(matching: .any)["diagnosis.selected.amount"]
        XCTAssertTrue(selected.waitForExistence(timeout: 5), "escolha ainda visível após cancelar")
        var n = 0
        while !amount.isHittable && n < 8 { app.swipeDown(); n += 1 }
        replaceText(in: amount, with: "81,01", placeholder: "Valor (opcional), ex.: 81,00")
        XCTAssertFalse(selected.exists, "IOS-M7-5: editar o valor descarta a escolha")
        scrollTo(ask); ask.tap()
        // Sem correspondência para 81,01. Com histórico longo, o serviço para antes do fim e diz que restam páginas.
        let noMatch = app.staticTexts.matching(NSPredicate(
            format: "label BEGINSWITH 'Nenhuma tentativa correspondente' OR label BEGINSWITH 'Restam páginas'")).firstMatch
        XCTAssertTrue(noMatch.waitForExistence(timeout: 20) || revealInList(noMatch), "81,01 sem correspondência")
        XCTAssertEqual(candidates.count, 0)
        capture("ios-m7-5-cancelar-editar-valor")
    }

    /// Contra os serviços reais: com 16 compras novas de outro valor, a primeira consulta sempre deixa páginas.
    /// Essas compras tiram as do seed da primeira página e quebram os outros testes: só roda declarado, e por último.
    @MainActor
    func testContinuesSearchAgainstRealServices() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["BUSCA_DEMO"] == "1",
                          "Grava 16 compras na demo. Defina TEST_RUNNER_BUSCA_DEMO=1 para rodar.")
        try await declinePurchasesOf8100(count: 16)
        openAttempts()
        app.buttons["attempts.ask"].tap()
        let amount = app.textFields["diagnosis.amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 10))
        amount.tap(); amount.typeText("81,01")
        let ask = app.buttons["diagnosis.ask"]
        scrollTo(ask); ask.tap()
        func message(_ prefix: String) -> XCUIElement {
            app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
        }
        XCTAssertTrue(message("Restam páginas").waitForExistence(timeout: 20))
        capture("busca-real-restam-paginas")
        let more = app.buttons["diagnosis.continue"], none = message("Nenhuma tentativa correspondente")
        XCTAssertTrue(revealInList(more) && more.isHittable, "sem como continuar a busca")
        for _ in 0..<9 where !none.exists {
            if more.exists && more.isEnabled { more.tap() }
            _ = none.waitForExistence(timeout: 2)
        }
        XCTAssertTrue(none.exists, "a busca chega ao fim")
        XCTAssertFalse(more.exists)
        capture("busca-real-fim")
    }
}
