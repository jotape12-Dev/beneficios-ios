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
        replaceText(in: user, with: "colaborador.demo@example.invalid", placeholder: "Usuário")
        replaceText(in: app.secureTextFields["login.password"], with: "password", placeholder: "Senha")
        app.buttons["login.submit"].tap()
        dismissSavePasswordSheet()
        XCTAssertTrue(app.buttons["collaborator.attempts"].waitForExistence(timeout: 15))
    }

    /// Toca no fim do campo (cursor no fim) e apaga o que houver antes de digitar.
    private func replaceText(in field: XCUIElement, with text: String, placeholder: String) {
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        if let current = field.value as? String, !current.isEmpty, current != placeholder {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count + 2))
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

    private func row(labelPrefix: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", labelPrefix)).firstMatch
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
        XCTAssertTrue(app.descendants(matching: .any)["diagnosis.nextStep"].exists, "próximo passo")
        XCTAssertTrue(app.descendants(matching: .any)["diagnosis.decisionDate"].exists, "data da decisão")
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
        XCTAssertTrue(app.descendants(matching: .any)["attempt.pendingNotice"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.secureTextFields.firstMatch.exists)
        XCTAssertFalse(app.textFields.matching(NSPredicate(format: "placeholderValue CONTAINS[c] 'código'")).firstMatch.exists)
        capture("pendente")
    }

    /// Alternativas por bairro (sem pedir localização) a partir de uma recusa por categoria.
    func testAlternativesByNeighborhood() {
        openAttempts()
        var found = false
        for i in 0..<2 {
            let declined = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Recusada, R$ 82,00'")).element(boundBy: i)
            guard declined.waitForExistence(timeout: 10) else { break }
            declined.tap()
            let link = app.buttons["attempt.alternatives"]
            if link.waitForExistence(timeout: 5) { found = true; link.tap(); break }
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
}
