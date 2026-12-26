import XCTest

/// "Por que meu saldo mudou?" contra Java e Benefits Intelligence LOCAIS REAIS, com crédito, compra e estorno nos últimos 7 dias.
/// Mesmos endereços de `CollaboratorJourneyUITests`. Só roda com a demo declarada: `TEST_RUNNER_SALDO_DEMO=1`.
/// Declarada, qualquer falta de dado é falha, nunca pulo. Modo escuro: `xcrun simctl ui <simulador> appearance dark` e
/// `TEST_RUNNER_SALDO_ESCURO=1`; o teste confere se a tela ficou mesmo escura.
final class BalanceChangeUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SALDO_DEMO"] == "1",
                          "Demo não declarada. Suba make demo-ios no Benefits Intelligence e defina TEST_RUNNER_SALDO_DEMO=1.")
    }

    func testAnswerListsMovementsByWallet() throws {
        openWallet()
        let balance = app.staticTexts["collaborator.balance.REFEICAO"]
        XCTAssertTrue(balance.waitForExistence(timeout: 15))
        let shown = balance.label.replacingOccurrences(of: "Saldo ", with: "")
        openBalanceChange()
        XCTAssertTrue(element("balanceChange.message").label.contains("para \(shown)."), "o texto traz o saldo da carteira")
        capture("saldo-topo")
        reveal(movement(containing: "Devolve a compra de"))
        capture("saldo-lista")
        XCTAssertFalse(app.staticTexts["Outra fonte"].exists)
    }

    func testLargeText() throws {
        openWallet(textSize: "UICTContentSizeCategoryAccessibilityXXXL")
        openBalanceChange()
        capture("saldo-topo-grande")
        reveal(movement(containing: "Devolve a compra de"))
        capture("saldo-lista-grande")
    }

    /// Sem serviço: um erro e um botão. A tela não pergunta de novo sozinha.
    func testServiceDown() throws {
        openWallet(diagnosis: "http://127.0.0.1:9")
        openBalanceChange(expecting: "balanceChange.error")
        XCTAssertTrue(app.buttons["Tentar novamente"].exists)
        capture("saldo-fora")
    }

    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    private func movement(containing text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH 'statement.movement.' AND label CONTAINS %@", text)).firstMatch
    }

    private func openWallet(textSize: String? = nil, diagnosis: String? = nil) {
        app = XCUIApplication()
        let env = ProcessInfo.processInfo.environment
        app.launchEnvironment["BENEFICIOS_API_BASE_URL"] = env["BENEFICIOS_API_BASE_URL"] ?? "http://127.0.0.1:18480"
        app.launchEnvironment["BENEFICIOS_DIAGNOSIS_BASE_URL"] = diagnosis ?? env["BENEFICIOS_DIAGNOSIS_BASE_URL"] ?? "http://127.0.0.1:18400"
        app.launchArguments += ["-uiTestResetSession"]
        if let textSize { app.launchArguments += ["-UIPreferredContentSizeCategoryName", textSize] }
        app.launch()
        let user = app.textFields["login.username"]
        XCTAssertTrue(user.waitForExistence(timeout: 15))
        user.tap(); user.typeText("colaborador.demo@example.invalid")
        let password = app.secureTextFields["login.password"]
        password.tap(); password.typeText("password")
        app.buttons["login.submit"].tap()
        // Os saldos são o primeiro bloco: com letra grande, o resto ainda não foi desenhado.
        XCTAssertTrue(element("collaborator.wallet.ALIMENTACAO").waitForExistence(timeout: 15))
    }

    private func openBalanceChange(expecting id: String = "balanceChange.message") {
        let entry = app.buttons["collaborator.balanceChange"]
        // A folha "Salvar senha?" do sistema chega atrasada e engole o toque.
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        var tries = 0
        while !element(id).exists && tries < 12 {
            for button in [app.buttons["Not Now"], app.buttons["Agora Não"], system.buttons["Not Now"]] where button.exists { button.tap() }
            // Por coordenada: a folha pode cobrir o botão entre a conferência e o toque.
            if entry.exists && entry.isHittable { entry.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() } else { app.swipeUp() }
            _ = element(id).waitForExistence(timeout: 3)
            tries += 1
        }
        XCTAssertTrue(element(id).exists, "a tela não mostrou \(id)")
    }

    private func reveal(_ target: XCUIElement) {
        var n = 0
        while !(target.exists && target.isHittable) && n < 15 { app.swipeUp(); n += 1 }
        XCTAssertTrue(target.exists && target.isHittable, "o movimento não apareceu na lista")
        app.swipeUp()
    }

    private func capture(_ name: String) {
        let screen = app.screenshot(), dark = ProcessInfo.processInfo.environment["SALDO_ESCURO"] == "1"
        XCTAssertEqual(isDark(screen.image), dark, "aparência da tela diferente da declarada")
        let shot = XCTAttachment(screenshot: screen)
        shot.name = dark ? name + "-escuro" : name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Fundo no canto superior esquerdo.
    private func isDark(_ image: UIImage) -> Bool {
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        let corner = image.cgImage?.cropping(to: CGRect(x: 4, y: 300, width: 1, height: 1))
        if let context, let corner { context.draw(corner, in: CGRect(x: 0, y: 0, width: 1, height: 1)) }
        return pixel[3] > 0 && pixel[0] < 64
    }
}
