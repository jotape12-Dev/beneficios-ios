import XCTest

/// Continuar a busca quando restam páginas, com serviços roteirizados dentro do teste (não usa histórico nem Docker).
final class SearchContinuationUITests: XCTestCase {
    private var app: XCUIApplication!
    private var server: StubServer!
    private let chosen = "30000000-0000-0000-0000-000000000001"

    override func setUp() { continueAfterFailure = false }
    override func tearDown() { server?.stop() }

    func testContinuesUntilFoundThenExplains() throws {
        try open([more("c1"), more("c2"), found(), explained()])
        search("81,00")
        XCTAssertTrue(message("Restam páginas").waitForExistence(timeout: 10))
        capture("busca-restam-paginas")
        tap("diagnosis.continue")
        XCTAssertTrue(element("diagnosis.searchProgress").waitForExistence(timeout: 10))
        capture("busca-segunda-consulta")
        tap("diagnosis.continue")
        let option = app.buttons["diagnosis.candidate.\(chosen)"]
        XCTAssertTrue(option.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["diagnosis.continue"].exists, "não há mais páginas")
        capture("busca-encontrada")
        option.tap()
        XCTAssertTrue(message("Recusada por saldo").waitForExistence(timeout: 10))
        let sent = server.diagnoses
        XCTAssertEqual(sent.map { $0["cursor"] as? String }, [nil, "c1", "c2", nil])
        XCTAssertEqual(sent.prefix(3).map { cents($0) }, [8100, 8100, 8100])
        XCTAssertEqual(sent[3]["attemptId"] as? String, chosen)
    }

    func testChangingAmountStartsOver() throws {
        try open([more("c1"), nothing()])
        search("81,00")
        tap("diagnosis.changeSearch")
        let amount = app.textFields["diagnosis.amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        XCTAssertEqual(amount.value as? String, "81,00", "o valor digitado continua no campo")
        type(XCUIKeyboardKey.delete.rawValue + "1", into: amount, atEnd: true)
        tap("diagnosis.ask")
        XCTAssertTrue(message("Nenhuma tentativa").waitForExistence(timeout: 10))
        let sent = server.diagnoses
        XCTAssertNil(sent[1]["cursor"], "cursor da busca anterior não vale")
        XCTAssertEqual(cents(sent[1]), 8101)
    }

    func testFailureRetriesAndRejectedCursorRestarts() throws {
        try open([more("c1"), StubServer.error(503), StubServer.error(422), more("c9")])
        search("81,00")
        tap("diagnosis.continue")
        XCTAssertTrue(element("diagnosis.continueError").waitForExistence(timeout: 10))
        XCTAssertTrue(message("Restam páginas").exists, "a resposta anterior continua na tela")
        capture("busca-falha")
        tapButton("Tentar novamente")
        XCTAssertTrue(app.buttons["Buscar de novo"].waitForExistence(timeout: 10))
        capture("busca-cursor-recusado")
        tapButton("Buscar de novo")
        XCTAssertTrue(app.buttons["diagnosis.continue"].waitForExistence(timeout: 10))
        XCTAssertEqual(server.diagnoses.map { $0["cursor"] as? String }, [nil, "c1", "c1", nil])
    }

    func testNothingUntilTheEnd() throws {
        try open([more("c1"), nothing()])
        search("81,00")
        tap("diagnosis.continue")
        XCTAssertTrue(message("Nenhuma tentativa").waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["diagnosis.continue"].exists)
        XCTAssertTrue(app.buttons["diagnosis.changeSearch"].exists || reveal(app.buttons["diagnosis.changeSearch"]))
        capture("busca-vazia-ate-o-fim")
    }

    func testLargestText() throws {
        try open([more("c1"), more("c2")], textSize: "UICTContentSizeCategoryAccessibilityXXXL")
        search("81,00")
        tap("diagnosis.continue")
        XCTAssertTrue(reveal(element("diagnosis.searchProgress")))
        XCTAssertTrue(reveal(app.buttons["diagnosis.continue"]))
        let button = app.buttons["diagnosis.continue"].frame
        XCTAssertGreaterThanOrEqual(button.height, 44)
        XCTAssertLessThanOrEqual(button.maxX, app.frame.maxX)
        capture("busca-texto-maximo")
    }

    // MARK: respostas

    private func answer(_ outcome: String, _ text: String, _ action: String, _ extra: String = "") -> StubServer.Reply {
        .init(json: #"{"requestId":"ref","outcome":"\#(outcome)","message":"\#(text)","nextAction":"\#(action)","evidence":[],"mode":"RULES","realModelStages":[]\#(extra)}"#)
    }

    private func more(_ cursor: String) -> StubServer.Reply {
        answer("INSUFFICIENT_EVIDENCE", "Restam páginas. Continue a busca para confirmar a tentativa.", "NONE",
               #","candidates":[],"candidatesHasMore":true,"candidatesNextCursor":"\#(cursor)""#)
    }

    private func found() -> StubServer.Reply {
        answer("NEEDS_SELECTION", "Confirme a tentativa ou consulte as demais opções antes de continuar.", "SELECT_ATTEMPT",
               #","candidates":[{"attemptId":"\#(chosen)","occurredAt":"2026-12-26T12:00:00Z","amountCents":8100}],"candidatesHasMore":false"#)
    }

    private func explained() -> StubServer.Reply { answer("EXPLAINED", "Recusada por saldo.", "VIEW_WALLET") }

    private func nothing() -> StubServer.Reply {
        answer("INSUFFICIENT_EVIDENCE", "Nenhuma tentativa correspondente foi encontrada na consulta.", "NONE")
    }

    // MARK: tela

    private func open(_ answers: [StubServer.Reply], textSize: String? = nil) throws {
        server = try StubServer(answers: answers)
        app = XCUIApplication()
        app.launchEnvironment["BENEFICIOS_API_BASE_URL"] = server.url
        app.launchEnvironment["BENEFICIOS_DIAGNOSIS_BASE_URL"] = server.url
        app.launchArguments += ["-uiTestResetSession"]
        if let textSize { app.launchArguments += ["-UIPreferredContentSizeCategoryName", textSize] }
        app.launch()
        let user = app.textFields["login.username"]
        XCTAssertTrue(user.waitForExistence(timeout: 15))
        type("pessoa@example.invalid", into: user)
        type("password", into: app.secureTextFields["login.password"])
        app.buttons["login.submit"].tap()
        let entry = app.buttons["collaborator.attempts"], ask = app.buttons["attempts.ask"]
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        // A folha "Salvar senha?" do sistema chega atrasada e engole o toque.
        for _ in 0..<12 where !ask.exists {
            for button in [app.buttons["Not Now"], app.buttons["Agora Não"], system.buttons["Not Now"]] where button.exists { button.tap() }
            if entry.exists && entry.isHittable { entry.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() } else { app.swipeUp() }
            _ = ask.waitForExistence(timeout: 3)
        }
        XCTAssertTrue(ask.exists)
        ask.tap()
    }

    private func search(_ value: String) {
        let amount = app.textFields["diagnosis.amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 10))
        type(value, into: amount)
        tap("diagnosis.ask")
        _ = message("").waitForExistence(timeout: 10)
    }

    /// Em máquina lenta (CI) o campo ganha o cursor antes de o teclado abrir, e digitar nesse intervalo falha.
    /// O teclado pode estar aberto por causa do campo anterior: vale o foco deste.
    private func type(_ text: String, into field: XCUIElement, atEnd: Bool = false) {
        let ready = NSPredicate { _, _ in
            self.app.keyboards.firstMatch.exists && field.value(forKey: "hasKeyboardFocus") as? Bool == true
        }
        var focused = false
        for _ in 0..<3 where !focused {
            if atEnd { field.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)).tap() } else { field.tap() }
            focused = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: ready, object: nil)], timeout: 10) == .completed
        }
        XCTAssertTrue(focused, "o campo não recebeu o teclado")
        field.typeText(text)
    }

    private func cents(_ body: [String: Any]) -> Int? { (body["filters"] as? [String: Any])?["amountCents"] as? Int }
    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    private func message(_ prefix: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "identifier == 'diagnosis.message' AND label BEGINSWITH %@", prefix)).firstMatch
    }

    private func tap(_ id: String) {
        XCTAssertTrue(reveal(app.buttons[id]), "\(id) não apareceu")
        app.buttons[id].tap()
    }

    private func tapButton(_ title: String) {
        XCTAssertTrue(reveal(app.buttons[title]), "\(title) não apareceu")
        app.buttons[title].tap()
    }

    /// Arrasta só na área visível: no iPhone SE o teclado cobre metade da tela, e um arrasto sobre ele não rola a lista.
    @discardableResult
    private func reveal(_ target: XCUIElement) -> Bool {
        _ = target.waitForExistence(timeout: 3)
        for _ in 0..<20 where !isVisible(target) {
            let top = app.navigationBars.firstMatch.frame.maxY + 10
            point(visibleBottom - 10).press(forDuration: 0.05, thenDragTo: point(top))
        }
        return isVisible(target)
    }

    private var visibleBottom: CGFloat {
        let keyboard = app.keyboards.firstMatch
        // O painel do teclado começa acima das teclas, que é o que `frame` informa.
        return (keyboard.exists ? min(keyboard.frame.minY, app.frame.maxY) : app.frame.maxY) - 40
    }

    private func isVisible(_ target: XCUIElement) -> Bool {
        // O toque cai no centro.
        target.exists && target.isHittable && target.frame.midY < visibleBottom
    }

    private func point(_ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: app.frame.midX, dy: y))
    }

    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
