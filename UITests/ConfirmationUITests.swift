import XCTest

/// Requer Java local isolado com seed padrão. O `.xcresult` pode registrar o texto enviado por `typeText`.
/// Capturas explícitas só com campo vazio ou código oculto.
@MainActor
final class ConfirmationUITests: XCTestCase {
    private let wallet = "10000000-0000-0000-0000-000000000001"
    private let app = XCUIApplication()
    private let session = URLSession(configuration: .ephemeral)
    private var base = ""

    private func request(_ path: String, token: String? = nil, body: [String: Any]? = nil,
                         key: String? = nil, status: Int = 200) async throws -> Data {
        var request = URLRequest(url: try XCTUnwrap(URL(string: base + path)))
        if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        if let key { request.setValue(key, forHTTPHeaderField: "Idempotency-Key") }
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await session.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, status)
        return data
    }

    private func login(_ role: String) async throws -> String {
        let data = try await request("/auth/login", body: [
            "username": role + ".demo@example.invalid", "password": "password"
        ])
        struct Login: Decodable { let accessToken: String }
        return try JSONDecoder().decode(Login.self, from: data).accessToken
    }

    private func balance(_ token: String) async throws -> Int {
        struct Wallet: Decodable { let carteiraId: String; let saldoCentavos: Int }
        let data = try await request("/carteiras/me/saldo", token: token)
        let wallets = try JSONDecoder().decode([Wallet].self, from: data)
        return try XCTUnwrap(wallets.first { $0.carteiraId == wallet }?.saldoCentavos)
    }

    private func enter(_ value: String, in field: XCUIElement) {
        XCTAssertTrue(field.waitForExistence(timeout: 15))
        // O campo pode existir antes de receber foco. Um teclado físico também
        // permite digitar, mesmo sem teclado na tela. Repita só o toque.
        let focus = NSPredicate(format: "hasKeyboardFocus == true")
        for _ in 0..<3 {
            guard field.wait(for: \.isHittable, toEqual: true, timeout: 5) else { continue }
            field.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            let ready = XCTNSPredicateExpectation(predicate: focus, object: field)
            if XCTWaiter.wait(for: [ready], timeout: 3) == .completed {
                field.typeText(value)
                return
            }
        }
        XCTFail("Campo sem foco de teclado: \(field.identifier)")
    }

    private func launch(_ role: String, textSize: String? = nil) {
        app.launchEnvironment["BENEFICIOS_API_BASE_URL"] = base
        app.launchEnvironment["BENEFICIOS_DIAGNOSIS_BASE_URL"] = base
        app.launchArguments = ["-uiTestResetSession"]
        if let textSize { app.launchArguments += ["-UIPreferredContentSizeCategoryName", textSize] }
        app.launch()
        // Na maior letra o teclado pode cobrir a senha: como a pessoa, avance com "próximo"
        // (o app leva o foco e a rolagem até ela) em vez de tocar no campo.
        enter(role + ".demo@example.invalid\n", in: app.textFields["login.username"])
        let password = app.secureTextFields["login.password"]
        let focused = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasKeyboardFocus == true"), object: password)
        if XCTWaiter.wait(for: [focused], timeout: 3) == .completed {
            password.typeText("password")
        } else {
            enter("password", in: password)
        }
        app.buttons["login.submit"].tap()
        let target = switch role {
        case "estabelecimento": app.textFields["merchant.walletId"]
        case "rh": app.textFields["hr.walletId"]
        default: app.buttons["collaborator.confirmations"]
        }
        XCTAssertTrue(target.waitForExistence(timeout: 15))
        let deadline = Date().addingTimeInterval(12)
        repeat {
            for title in ["Not Now", "Agora Não"] {
                let cancel = app.buttons[title].firstMatch
                if cancel.waitForExistence(timeout: 1), cancel.isHittable { cancel.tap() }
            }
        } while !target.isHittable && Date() < deadline
        XCTAssertTrue(target.isHittable)
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func configureLocalAPI() throws {
        continueAfterFailure = false
        guard let url = ProcessInfo.processInfo.environment["CONFIRMATION_LOCAL_URL"],
              url.range(of: #"^http://127\.0\.0\.1:[0-9]+$"#, options: .regularExpression) != nil
        else { throw XCTSkip("Defina o endereço da API local isolada.") }
        base = url
    }

    func testWalletPaste() throws {
        try configureLocalAPI()
        launch("colaborador")
        let copy = app.buttons["collaborator.copy.REFEICAO"]
        XCTAssertTrue(copy.waitForExistence(timeout: 20))
        copy.tap()
        app.terminate()
        launch("estabelecimento")
        let field = app.textFields["merchant.walletId"]
        let paste = app.buttons["merchant.pasteWallet"]
        XCTAssertTrue(paste.waitForExistence(timeout: 10))
        XCTAssertTrue(paste.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        XCTAssertNotEqual(field.value as? String, wallet)
        paste.tap()
        let pasted = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", wallet), object: field)
        wait(for: [pasted], timeout: 10)
        XCTAssertEqual(app.staticTexts["merchant.walletFull"].label, "Identificador completo: " + wallet)
        capture("caixa-colar")
    }

    /// Cola pelo menu do sistema e mostra o identificador inteiro antes de creditar.
    func testHRWalletPaste() throws {
        try configureLocalAPI()
        launch("colaborador")
        let copy = app.buttons["collaborator.copy.REFEICAO"]
        XCTAssertTrue(copy.waitForExistence(timeout: 20))
        copy.tap()
        app.terminate()
        launch("rh")
        let field = app.textFields["hr.walletId"]
        XCTAssertFalse(app.staticTexts["hr.walletFull"].exists)
        field.tap()
        field.press(forDuration: 1.2)
        let paste = app.descendants(matching: .any).matching(NSPredicate(format: "label IN {'Colar', 'Paste'}")).firstMatch
        XCTAssertTrue(paste.waitForExistence(timeout: 5))
        paste.tap()
        let full = app.staticTexts["hr.walletFull"]
        XCTAssertTrue(full.waitForExistence(timeout: 5))
        XCTAssertEqual(full.label, "Identificador completo: " + wallet)
        XCTAssertFalse(app.buttons["hr.submit"].isEnabled, "colar não pode liberar o crédito sem valor")
        capture("rh-colar")
    }

    /// No maior tamanho, botão ao lado do texto partia palavras ("Es-tor-nar") e escondia a carteira.
    func testLargestTextStacksRows() async throws {
        try configureLocalAPI()
        let hr = try await login("rh"), merchant = try await login("estabelecimento")
        _ = try await request("/carteiras/\(wallet)/creditos", token: hr,
                              body: ["valorCentavos": 1000], key: UUID().uuidString, status: 201)
        var purchase = URLRequest(url: try XCTUnwrap(URL(string: base + "/compras")))
        purchase.httpMethod = "POST"
        purchase.setValue("Bearer " + merchant, forHTTPHeaderField: "Authorization")
        purchase.setValue("application/json", forHTTPHeaderField: "Content-Type")
        purchase.setValue(UUID().uuidString, forHTTPHeaderField: "Idempotency-Key")
        purchase.httpBody = try JSONSerialization.data(withJSONObject: ["carteiraId": wallet, "valorCentavos": 1000])
        let (_, response) = try await session.data(for: purchase)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 201)

        launch("estabelecimento", textSize: "UICTContentSizeCategoryAccessibilityXXXL")
        XCTAssertGreaterThanOrEqual(app.buttons["merchant.pasteWallet"].frame.minY, app.textFields["merchant.walletId"].frame.maxY)
        let open = app.buttons["merchant.sales"]
        for _ in 0..<6 where !open.isHittable { app.swipeUp() }
        open.tap()
        let reverse = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'sales.reverse.'")).firstMatch
        XCTAssertTrue(reverse.waitForExistence(timeout: 15))
        XCTAssertGreaterThan(reverse.frame.width, reverse.frame.height)
        capture("vendas-maior-texto")
    }

    /// Pagina além da primeira página, estorna uma venda e confere no servidor que houve um só estorno.
    func testSalesHistoryReversal() async throws {
        try configureLocalAPI()
        let hr = try await login("rh"), owner = try await login("colaborador"), merchant = try await login("estabelecimento")
        _ = try await request("/carteiras/\(wallet)/creditos", token: hr,
                              body: ["valorCentavos": 60000], key: UUID().uuidString, status: 201)
        struct Receipt: Decodable { let lancamentoId: Int64 }
        var ids: [Int64] = []
        for _ in 0..<21 {
            var purchase = URLRequest(url: try XCTUnwrap(URL(string: base + "/compras")))
            purchase.httpMethod = "POST"
            purchase.setValue("Bearer " + merchant, forHTTPHeaderField: "Authorization")
            purchase.setValue("application/json", forHTTPHeaderField: "Content-Type")
            purchase.setValue(UUID().uuidString, forHTTPHeaderField: "Idempotency-Key")
            purchase.httpBody = try JSONSerialization.data(withJSONObject: ["carteiraId": wallet, "valorCentavos": 1234])
            let (data, _) = try await session.data(for: purchase)
            ids.append(try JSONDecoder().decode(Receipt.self, from: data).lancamentoId)
        }
        let newest = try XCTUnwrap(ids.last), oldest = try XCTUnwrap(ids.first)
        let before = try await balance(owner)

        launch("estabelecimento")
        let open = app.buttons["merchant.sales"]
        for _ in 0..<4 where !open.isHittable { app.swipeUp() }
        open.tap()
        let reverse = app.buttons["sales.reverse.\(newest)"]
        XCTAssertTrue(reverse.waitForExistence(timeout: 15))
        capture("historico-de-vendas")
        reverse.tap()
        let alert = app.alerts["Estornar venda?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "R$ 12,34")).firstMatch.exists)
        alert.buttons["Estornar"].tap()
        XCTAssertTrue(app.staticTexts["sales.reversed.\(newest)"].waitForExistence(timeout: 10))
        XCTAssertFalse(reverse.exists)
        let after = try await balance(owner)
        XCTAssertEqual(after, before + 1234)
        _ = try await request("/compras/\(newest)/estorno", token: merchant, body: [:], status: 409)
        capture("historico-estornada")

        let more = app.buttons["sales.loadMore"]
        for _ in 0..<8 where !(more.exists && more.isHittable) { app.swipeUp() }
        more.tap()
        let last = app.buttons["sales.reverse.\(oldest)"]
        for _ in 0..<4 where !last.exists { app.swipeUp() }
        XCTAssertTrue(last.waitForExistence(timeout: 10))
    }

    private func submitAndWaitForCode() -> XCUIElement {
        let submit = app.buttons["merchant.submit"]
        XCTAssertTrue(submit.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        submit.tap()
        // Aguarde o 202 antes de procurar o campo, que pode ficar abaixo da dobra no 17e.
        let pending = app.staticTexts["merchant.pendingAmount"]
        XCTAssertTrue(pending.waitForExistence(timeout: 35), "A cobrança não exibiu a pendência")
        let field = app.secureTextFields["merchant.code"]
        if !field.isHittable { app.swipeUp() }
        XCTAssertTrue(field.wait(for: \.isHittable, toEqual: true, timeout: 10))
        return field
    }

    func testConfirmation() async throws {
        try configureLocalAPI()
        let hr = try await login("rh")
        let owner = try await login("colaborador")
        _ = try await request("/carteiras/\(wallet)/creditos", token: hr,
                              body: ["valorCentavos": 60000], key: UUID().uuidString, status: 201)
        let before = try await balance(owner)
        launch("estabelecimento")
        enter(wallet, in: app.textFields["merchant.walletId"])
        enter("200", in: app.textFields["merchant.amount"])
        let field = submitAndWaitForCode()
        let pending = try await balance(owner)
        XCTAssertEqual(pending, before)
        struct Confirmation: Decodable { let codigo: String; let compraPendenteId: String }
        let data = try await request("/carteiras/me/confirmacoes", token: owner)
        let items = try JSONDecoder().decode([Confirmation].self, from: data)
        XCTAssertEqual(items.count, 1)
        let item = try XCTUnwrap(items.first)
        let wrong = (item.codigo.first == "0" ? "1" : "0") + item.codigo.dropFirst()
        enter(wrong, in: field)
        app.buttons["merchant.confirm"].tap()
        XCTAssertTrue(app.staticTexts["merchant.confirmError"].waitForExistence(timeout: 5))
        let afterError = try await balance(owner)
        XCTAssertEqual(afterError, before)
        enter(item.codigo, in: field)
        app.buttons["merchant.confirm"].tap()
        XCTAssertTrue(app.staticTexts["merchant.receipt"].waitForExistence(timeout: 10))
        let merchant = try await login("estabelecimento")
        _ = try await request("/compras/\(item.compraPendenteId)/confirmar", token: merchant,
                              body: ["codigo": item.codigo], status: 409)
        let after = try await balance(owner)
        XCTAssertEqual(after, before - 20000)

        enter("200", in: app.textFields["merchant.amount"])
        _ = submitAndWaitForCode()
        capture("caixa")
        app.terminate()
        launch("colaborador")
        app.buttons["collaborator.confirmations"].tap()
        XCTAssertTrue(app.buttons["confirmation.reveal"].waitForExistence(timeout: 10))
        capture("carteira")
    }
}
