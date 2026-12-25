import XCTest

/// Relato de uma recusa contra serviços LOCAIS REAIS: `RELATO=app make demo-ciclo` no Benefits Intelligence,
/// aguardando o envio. Mesmas variáveis de `CollaboratorJourneyUITests`.
/// Só roda com a demo declarada: `TEST_RUNNER_RELATO_DEMO=1`. Declarada, qualquer falta do roteiro é falha, nunca pulo.
final class ReportUITests: XCTestCase {
    func testReviewThenSendOnceAndSecondIsRefused() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["RELATO_DEMO"] == "1", "Demo não declarada. Suba RELATO=app make demo-ciclo e defina TEST_RUNNER_RELATO_DEMO=1.")
        app.launchEnvironment["BENEFICIOS_API_BASE_URL"] = env["BENEFICIOS_API_BASE_URL"] ?? "http://127.0.0.1:18480"
        app.launchEnvironment["BENEFICIOS_DIAGNOSIS_BASE_URL"] = env["BENEFICIOS_DIAGNOSIS_BASE_URL"] ?? "http://127.0.0.1:18400"
        app.launchArguments += ["-uiTestResetSession"]
        app.launch()

        let user = app.textFields["login.username"]
        XCTAssertTrue(user.waitForExistence(timeout: 15))
        user.tap(); user.typeText("colaborador.demo@example.invalid")
        let password = app.secureTextFields["login.password"]
        password.tap(); password.typeText("password")
        app.buttons["login.submit"].tap()
        let entry = app.buttons["collaborator.attempts"]
        XCTAssertTrue(entry.waitForExistence(timeout: 15))
        // A folha "Salvar senha?" do sistema chega atrasada e engole o toque.
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        var tries = 0
        while !app.buttons["attempts.ask"].exists && tries < 6 {
            for button in [app.buttons["Not Now"], app.buttons["Agora Não"], system.buttons["Not Now"]] where button.exists { button.tap() }
            if entry.isHittable { entry.tap() }
            _ = app.buttons["attempts.ask"].waitForExistence(timeout: 4)
            tries += 1
        }
        XCTAssertTrue(app.buttons["attempts.ask"].exists, "a lista de tentativas não abriu")

        openReport(app, amount: "R$ 11,01")
        write(app, "O caixa tentou <b>duas vezes</b> e a compra foi recusada.")
        XCTAssertTrue(app.staticTexts["report.preview"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["report.sent"].exists, "revisar não envia")
        capture(app, "relato-revisao")
        app.buttons["report.send"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["report.sent"].waitForExistence(timeout: 20))
        capture(app, "relato-enviado")

        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        openReport(app, amount: "R$ 11,02")
        write(app, "Tentei outra vez com outro valor.")
        app.buttons["report.send"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["report.already"].waitForExistence(timeout: 20))
        capture(app, "relato-repetido")
    }

    private func openReport(_ app: XCUIApplication, amount: String) {
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Recusada, \(amount)")).firstMatch
        var n = 0
        while !(row.exists && row.isHittable) && n < 8 { _ = row.waitForExistence(timeout: 2); if !row.isHittable { app.swipeUp() }; n += 1 }
        XCTAssertTrue(row.exists, "demo declarada ativa, mas sem a recusa de \(amount) do roteiro demo-ciclo")
        row.tap()
        let link = app.buttons["attempt.report"]
        XCTAssertTrue(link.waitForExistence(timeout: 10))
        if !link.isHittable { app.swipeUp() }
        link.tap()
    }

    private func write(_ app: XCUIApplication, _ text: String) {
        let field = app.descendants(matching: .any)["report.text"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap(); field.typeText(text)
        let review = app.buttons["report.review"]
        if !review.isHittable { app.swipeUp() }
        review.tap()
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
