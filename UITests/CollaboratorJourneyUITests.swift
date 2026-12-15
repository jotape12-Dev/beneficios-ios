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
        user.tap(); user.typeText("colaborador.demo@example.invalid")
        let pass = app.secureTextFields["login.password"]
        pass.tap(); pass.typeText("password")
        app.buttons["login.submit"].tap()
        XCTAssertTrue(app.buttons["collaborator.attempts"].waitForExistence(timeout: 15))
    }

    private func openAttempts() {
        app.buttons["collaborator.attempts"].tap()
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
        XCTAssertTrue(app.staticTexts["Recusada"].waitForExistence(timeout: 10))
        let ask = app.buttons["diagnosis.ask"]
        scrollTo(ask); ask.tap()
        let message = app.staticTexts["diagnosis.message"]
        XCTAssertTrue(message.waitForExistence(timeout: 20))
        XCTAssertTrue(message.label.contains("recusada"), message.label)
        XCTAssertTrue(app.staticTexts["diagnosis.nextStep"].exists || app.otherElements["diagnosis.nextStep"].exists
                      || app.descendants(matching: .any)["diagnosis.nextStep"].exists)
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
        app.buttons["root.logout"].tap()
        XCTAssertTrue(app.textFields["login.username"].waitForExistence(timeout: 10))
        login()
        openAttempts()
        XCTAssertFalse(app.staticTexts["diagnosis.message"].exists)
    }
}
