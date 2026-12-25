import XCTest
import BeneficiosCore
@testable import BeneficiosApp

@MainActor
final class LoginViewModelTests: XCTestCase {
    func testLoginSuccessSavesSessionAndNotifies() async {
        let api = MockBeneficiosAPI()
        api.enqueueLogin(.success(Fx.session(.rh)))
        let store = InMemorySessionStore()
        var got: Session?
        let vm = LoginViewModel(api: api, sessionStore: store) { got = $0 }
        vm.username = " rh "; vm.password = "password"
        await vm.submit()
        XCTAssertEqual(got, Fx.session(.rh))
        XCTAssertEqual(store.load(), Fx.session(.rh))
        XCTAssertEqual(vm.password, "")
        XCTAssertNil(vm.errorMessage)
    }

    func testLogin401ShowsInvalidCredentials() async {
        let api = MockBeneficiosAPI()
        api.enqueueLogin(.failure(APIError.sessionExpired))
        let vm = LoginViewModel(api: api, sessionStore: InMemorySessionStore()) { _ in XCTFail() }
        vm.username = "a"; vm.password = "b"
        await vm.submit()
        XCTAssertEqual(vm.errorMessage, "Usuário ou senha inválidos.")
    }

    func testLoginInvalidCredentialsAndEmptyFields() async {
        let api = MockBeneficiosAPI()
        api.enqueueLogin(.failure(APIError.invalidCredentials))
        let vm = LoginViewModel(api: api, sessionStore: InMemorySessionStore()) { _ in XCTFail() }
        await vm.submit()
        XCTAssertNotNil(vm.errorMessage)
        XCTAssertFalse(vm.canSubmit)
        vm.username = "a"; vm.password = "b"
        XCTAssertTrue(vm.canSubmit)
        await vm.submit()
        XCTAssertEqual(vm.errorMessage, "Usuário ou senha inválidos.")
    }

    func testLoginNetworkError() async {
        let api = MockBeneficiosAPI()
        api.enqueueLogin(.failure(APIError.network))
        let vm = LoginViewModel(api: api, sessionStore: InMemorySessionStore()) { _ in XCTFail() }
        vm.username = "a"; vm.password = "b"
        await vm.submit()
        XCTAssertTrue(vm.errorMessage?.contains("conectar") == true)
    }
}

@MainActor
final class AppViewModelTests: XCTestCase {
    func testRestoreValidSession() {
        let store = InMemorySessionStore(initialSession: Fx.session())
        let vm = AppViewModel(sessionStore: store, nowProvider: { Fx.now }, defaults: freshDefaults(self))
        XCTAssertEqual(vm.session, Fx.session())
    }

    func testExpiredStoredSessionIsClearedWithNotice() {
        let store = InMemorySessionStore(initialSession: Fx.session(expiresIn: 10))
        let vm = AppViewModel(sessionStore: store, nowProvider: { Fx.now }, defaults: freshDefaults(self))
        XCTAssertNil(vm.session)
        XCTAssertNil(store.load())
        XCTAssertNotNil(vm.sessionNotice)
    }

    func testSessionExpiryDuringUseReturnsToLogin() {
        var clock = Fx.now
        let store = InMemorySessionStore(initialSession: Fx.session(expiresIn: 600))
        let vm = AppViewModel(sessionStore: store, nowProvider: { clock }, defaults: freshDefaults(self))
        var ended = 0
        vm.onSessionEnded = { ended += 1 }
        XCTAssertTrue(vm.validateActiveSession())
        clock = Fx.now.addingTimeInterval(700)
        XCTAssertFalse(vm.validateActiveSession())
        XCTAssertNil(vm.session)
        XCTAssertNil(store.load())
        XCTAssertEqual(ended, 1)
    }

    func testLogoutClearsStoreAndNotifies() {
        let store = InMemorySessionStore(initialSession: Fx.session())
        let vm = AppViewModel(sessionStore: store, nowProvider: { Fx.now }, defaults: freshDefaults(self))
        var ended = 0
        vm.onSessionEnded = { ended += 1 }
        vm.logout()
        XCTAssertNil(vm.session); XCTAssertNil(store.load()); XCTAssertNil(vm.sessionNotice)
        XCTAssertEqual(ended, 1)
    }
}

@MainActor
final class RootViewModelTests: XCTestCase {
    func testLoginRoutesByProfileAndExpiredResponseReturnsToLogin() async {
        let api = MockBeneficiosAPI()
        api.enqueueLogin(.success(Fx.session(.colaborador)))
        api.enqueueBalances(.failure(APIError.sessionExpired))
        api.enqueueStatement(.failure(APIError.sessionExpired))
        let store = InMemorySessionStore()
        let root = RootViewModel(api: api, sessionStore: store, now: { Fx.now }, defaults: freshDefaults(self))
        XCTAssertNil(root.app.session)
        root.login.username = "c"; root.login.password = "p"
        await root.login.submit()
        XCTAssertEqual(root.app.session?.perfil, .colaborador)
        XCTAssertNotNil(root.collaborator)
        XCTAssertNil(root.merchant); XCTAssertNil(root.hr)
        await root.collaborator?.loadInitial()
        XCTAssertNil(root.app.session)
        XCTAssertNil(store.load())
        XCTAssertNil(root.collaborator)
        XCTAssertNotNil(root.app.sessionNotice)
    }

    func test401InPurchaseResetsAttemptAndReturnsToLogin() async {
        let api = MockBeneficiosAPI()
        let root = RootViewModel(api: api, sessionStore: InMemorySessionStore(initialSession: Fx.session(.estabelecimento)), now: { Fx.now }, defaults: freshDefaults(self))
        let m = root.merchant!
        api.enqueuePurchase(.failure(APIError.network))
        m.walletIdInput = Fx.walletA.uuidString; m.amountInput = "10,00"
        await m.submitPurchase()
        api.enqueuePurchase(.failure(APIError.sessionExpired))
        await m.submitPurchase()
        XCTAssertNil(root.app.session)
        XCTAssertNil(root.merchant)
        // nova sessão do mesmo valor: chave nova (a anterior foi descartada)
        api.enqueueLogin(.success(Fx.session(.estabelecimento)))
        api.enqueuePurchase(.success(Fx.purchase(1)))
        root.login.username = "e"; root.login.password = "p"
        await root.login.submit()
        let m2 = root.merchant!
        m2.walletIdInput = Fx.walletA.uuidString; m2.amountInput = "10,00"
        await m2.submitPurchase()
        let keys = api.recordedPurchases.map(\.idempotencyKey)
        XCTAssertEqual(keys.count, 3)
        XCTAssertEqual(keys[0], keys[1])
        XCTAssertNotEqual(keys[1], keys[2])
    }

    func testLogoutDiscardsRoleModels() {
        let root = RootViewModel(api: MockBeneficiosAPI(), sessionStore: InMemorySessionStore(initialSession: Fx.session(.rh)), now: { Fx.now }, defaults: freshDefaults(self))
        XCTAssertNotNil(root.hr)
        root.logout()
        XCTAssertNil(root.hr); XCTAssertNil(root.app.session)
    }
}

@MainActor
final class CollaboratorViewModelTests: XCTestCase {
    func testBalancesAndFirstPage() async {
        let api = MockBeneficiosAPI()
        api.enqueueBalances(.success([WalletBalance(carteiraId: Fx.walletA, categoria: "REFEICAO", saldoCentavos: 5000)]))
        api.enqueueStatement(.success(Fx.page([3, 2, 1], number: 0, totalPages: 2)))
        let vm = CollaboratorViewModel(api: api, pageSize: 3, onSessionExpired: { XCTFail() })
        await vm.loadInitial()
        XCTAssertEqual(vm.balances.count, 1)
        XCTAssertEqual(vm.entries.map(\.id), [3, 2, 1])
        XCTAssertTrue(vm.hasMorePages)
        XCTAssertEqual(api.recordedStatements.first?.page, 0); XCTAssertEqual(api.recordedStatements.first?.size, 3)
    }

    func testPaginationAppendsAndDedupes() async {
        let api = MockBeneficiosAPI()
        api.enqueueStatement(.success(Fx.page([5, 4, 3], number: 0, totalPages: 2)))
        // offset: um novo lançamento deslocou a página; o id 3 reaparece
        api.enqueueStatement(.success(Fx.page([3, 2, 1], number: 1, totalPages: 2)))
        let vm = CollaboratorViewModel(api: api, pageSize: 3, onSessionExpired: { XCTFail() })
        await vm.loadStatementFirstPage()
        await vm.loadNextPage()
        XCTAssertEqual(vm.entries.map(\.id), [5, 4, 3, 2, 1])
        XCTAssertFalse(vm.hasMorePages)
        XCTAssertEqual(api.recordedStatements.last?.page, 1); XCTAssertEqual(api.recordedStatements.last?.size, 3)
        await vm.loadNextPage() // sem mais páginas: nenhuma chamada
        XCTAssertEqual(api.recordedStatements.count, 2)
    }

    func testRefreshResetsList() async {
        let api = MockBeneficiosAPI()
        api.enqueueStatement(.success(Fx.page([3, 2], number: 0, totalPages: 2)))
        api.enqueueStatement(.success(Fx.page([9], number: 0, totalPages: 1)))
        let vm = CollaboratorViewModel(api: api, pageSize: 2, onSessionExpired: { XCTFail() })
        await vm.loadStatementFirstPage()
        await vm.loadStatementFirstPage()
        XCTAssertEqual(vm.entries.map(\.id), [9])
        XCTAssertFalse(vm.hasMorePages)
    }

    func testEmptyStatement() async {
        let api = MockBeneficiosAPI()
        api.enqueueStatement(.success(StatementPage(content: [], number: 0, size: 20, totalElements: 0, totalPages: 0)))
        let vm = CollaboratorViewModel(api: api, onSessionExpired: { XCTFail() })
        await vm.loadStatementFirstPage()
        XCTAssertTrue(vm.entries.isEmpty)
        XCTAssertNil(vm.statementError)
    }

    func testLoadMoreErrorKeepsEntriesAndAllowsRetry() async {
        let api = MockBeneficiosAPI()
        api.enqueueStatement(.success(Fx.page([2, 1], number: 0, totalPages: 2)))
        api.enqueueStatement(.failure(APIError.network))
        api.enqueueStatement(.success(Fx.page([0], number: 1, totalPages: 2)))
        let vm = CollaboratorViewModel(api: api, pageSize: 2, onSessionExpired: { XCTFail() })
        await vm.loadStatementFirstPage()
        await vm.loadNextPage()
        XCTAssertNotNil(vm.loadMoreError)
        XCTAssertEqual(vm.entries.count, 2)
        await vm.loadNextPage()
        XCTAssertNil(vm.loadMoreError)
        XCTAssertEqual(vm.entries.map(\.id), [2, 1, 0])
    }

    func testBalancesErrorMessage() async {
        let api = MockBeneficiosAPI()
        api.enqueueBalances(.failure(APIError.server(502)))
        let vm = CollaboratorViewModel(api: api, onSessionExpired: { XCTFail() })
        await vm.loadBalances()
        XCTAssertNotNil(vm.balancesError)
        XCTAssertTrue(vm.balances.isEmpty)
    }

    func testSessionExpiredCallsHandler() async {
        let api = MockBeneficiosAPI()
        api.enqueueBalances(.failure(APIError.sessionExpired))
        var called = 0
        let vm = CollaboratorViewModel(api: api, onSessionExpired: { called += 1 })
        await vm.loadBalances()
        XCTAssertEqual(called, 1)
        XCTAssertNil(vm.balancesError)
    }
}

@MainActor
final class HRViewModelTests: XCTestCase {
    func testShowsTheWholeWalletIdOnlyWhenValid() {
        let vm = HRViewModel(api: MockBeneficiosAPI(), onSessionExpired: { XCTFail() })
        XCTAssertNil(vm.walletIdToCheck)
        vm.walletIdInput = "  \(Fx.walletB.uuidString)\n"
        XCTAssertEqual(vm.walletIdToCheck, Fx.walletB.uuidString.lowercased())
        vm.walletIdInput = "10000000-0000"
        XCTAssertNil(vm.walletIdToCheck)
    }

    func testCreditSuccess() async {
        let api = MockBeneficiosAPI()
        api.enqueueCredit(.success(CreditReceipt(lancamentoId: 7, carteiraId: Fx.walletA, valorCentavos: 50000)))
        let vm = HRViewModel(api: api, onSessionExpired: { XCTFail() })
        vm.walletIdInput = " " + Fx.walletA.uuidString + " "; vm.amountInput = "500,00"
        XCTAssertTrue(vm.canSubmit)
        await vm.submitCredit()
        XCTAssertEqual(api.recordedCredits.count, 1); XCTAssertEqual(api.recordedCredits[0].carteiraId, Fx.walletA); XCTAssertEqual(api.recordedCredits[0].valorCentavos, 50000)
        XCTAssertEqual(vm.lastReceipt?.lancamentoId, 7)
    }

    func testInvalidInputsNeverCallAPI() async {
        let api = MockBeneficiosAPI()
        let vm = HRViewModel(api: api, onSessionExpired: { XCTFail() })
        vm.walletIdInput = "xyz"; vm.amountInput = "10"
        XCTAssertFalse(vm.canSubmit)
        await vm.submitCredit()
        XCTAssertEqual(vm.errorMessage, "Informe um identificador de carteira válido (UUID).")
        vm.walletIdInput = Fx.walletA.uuidString
        for bad in ["10.500", "1.000"] {
            vm.amountInput = bad
            XCTAssertEqual(vm.amountHelp, "Use vírgula para centavos: 1.000,00 ou 1000")
            await vm.submitCredit()
            XCTAssertEqual(vm.errorMessage, "Use vírgula para centavos: 1.000,00 ou 1000", bad)
        }
        vm.amountInput = "0"
        await vm.submitCredit()
        XCTAssertEqual(vm.errorMessage, "O valor deve ser maior que zero.")
        XCTAssertTrue(api.recordedCredits.isEmpty)
    }

    func testForbiddenAndNotFound() async {
        let api = MockBeneficiosAPI()
        api.enqueueCredit(.failure(APIError.forbidden))
        api.enqueueCredit(.failure(APIError.notFound("x")))
        let vm = HRViewModel(api: api, onSessionExpired: { XCTFail() })
        vm.walletIdInput = Fx.walletA.uuidString; vm.amountInput = "1"
        await vm.submitCredit()
        XCTAssertEqual(vm.errorMessage, "Você não tem permissão para realizar esta ação.")
        await vm.submitCredit()
        XCTAssertTrue(vm.errorMessage?.contains("não encontrado") == true)
    }

    func test422CreditShowsBackendDetailAndKeepsAmount() async {
        let api = MockBeneficiosAPI()
        let detail = "Cada crédito pode ser de no máximo R$ 10.000,00"
        api.enqueueCredit(.failure(APIError.unprocessable(detail)))
        api.enqueueCredit(.failure(APIError.unprocessable(" ")))
        let vm = HRViewModel(api: api, onSessionExpired: { XCTFail() })
        vm.walletIdInput = Fx.walletA.uuidString; vm.amountInput = "10.000,01"
        await vm.submitCredit()
        XCTAssertEqual(vm.errorMessage, detail)
        XCTAssertEqual(vm.amountInput, "10.000,01")
        XCTAssertNil(vm.lastReceipt)
        XCTAssertEqual(api.recordedCredits.count, 1, "A recusa não pode reenviar sozinha")
        await vm.submitCredit()
        XCTAssertEqual(vm.errorMessage, "Operação não permitida para os dados informados.")
    }

    private let ok = CreditReceipt(lancamentoId: 7, carteiraId: Fx.walletA, valorCentavos: 50000)

    /// Envia cada resultado em ordem e devolve as chaves usadas.
    private func keys(_ results: [Result<CreditReceipt, Error>], before: (HRViewModel, Int) -> Void = { _, _ in })
        async -> (HRViewModel, [String]) {
        let api = MockBeneficiosAPI()
        let vm = HRViewModel(api: api, onSessionExpired: { XCTFail() })
        for (index, result) in results.enumerated() {
            api.enqueueCredit(result)
            vm.walletIdInput = Fx.walletA.uuidString; vm.amountInput = "500,00"
            before(vm, index)
            await vm.submitCredit()
        }
        XCTAssertEqual(api.recordedCredits.count, results.count, "Cada toque envia uma requisição")
        return (vm, api.recordedCredits.map(\.idempotencyKey))
    }

    func testUncertainCreditReusesTheKeyUntilItIsResolved() async {
        for error in [APIError.network, .server(500), .server(502), .decoding, .lockTimeout] {
            let (vm, sent) = await keys([.failure(error), .failure(error), .success(ok), .success(ok)]) { vm, index in
                XCTAssertEqual(vm.isRetry, index == 1 || index == 2, "\(error) \(index)")
            }
            XCTAssertEqual(Set(sent[0...2]).count, 1, "\(error): repetição com outra chave")
            XCTAssertNotEqual(sent[2], sent[3], "\(error): após o sucesso, é outro crédito")
            XCTAssertEqual(sent[0], sent[0].lowercased())
            XCTAssertNotNil(UUID(uuidString: sent[0]))
            XCTAssertFalse(vm.isRetry)
        }
    }

    func testDefinitiveRefusalUsesANewKey() async {
        for error in [APIError.validation("x"), .forbidden, .notFound("x"), .conflict("x"), .unprocessable("x")] {
            let (_, sent) = await keys([.failure(error), .success(ok)]) { vm, _ in XCTAssertFalse(vm.isRetry, "\(error)") }
            XCTAssertNotEqual(sent[0], sent[1], "\(error)")
        }
    }

    private func uncertain500() async -> (HRViewModel, MockBeneficiosAPI) {
        let api = MockBeneficiosAPI()
        api.enqueueCredit(.failure(APIError.network))
        let vm = HRViewModel(api: api, onSessionExpired: { XCTFail() })
        vm.walletIdInput = Fx.walletA.uuidString; vm.amountInput = "500,00"
        await vm.submitCredit()
        return (vm, api)
    }

    /// Outro valor ou outra carteira, com o anterior incerto, pode virar dois créditos: nada sai sem confirmação.
    func testAnotherCreditAfterAnUncertainOneIsOnlySentWhenConfirmed() async throws {
        for (wallet, amount, cents) in [(Fx.walletA, "600,00", Int64(60000)), (Fx.walletB, "500,00", 50000)] {
            let (vm, api) = await uncertain500()
            vm.walletIdInput = wallet.uuidString; vm.amountInput = amount
            await vm.submitCredit()
            XCTAssertEqual(api.recordedCredits.count, 1, "Enviou sem confirmação")
            let warning = try XCTUnwrap(vm.warning)
            XCTAssertTrue(warning.message.contains("R$ 500,00 na carteira de final \(Fx.walletA.lowercasedString.suffix(8))"))
            XCTAssertTrue(warning.message.contains("Pode já ter sido feito"))
            XCTAssertNotNil(vm.errorMessage, "O aviso do crédito incerto não pode sumir")

            vm.cancelWarning()
            await vm.submitCredit()
            XCTAssertEqual(api.recordedCredits.count, 1, "Cancelar não vale como confirmação")

            let again = try XCTUnwrap(vm.warning)
            vm.amountInput = "9,99"
            api.enqueueCredit(.success(ok))
            await vm.confirmWarning(again)
            XCTAssertNil(vm.warning)
            XCTAssertEqual(api.recordedCredits.count, 2)
            XCTAssertEqual(api.recordedCredits[1].carteiraId, wallet)
            XCTAssertEqual(api.recordedCredits[1].valorCentavos, cents, "Envia o que o aviso mostrou")
            XCTAssertNotEqual(api.recordedCredits[0].idempotencyKey, api.recordedCredits[1].idempotencyKey)
            XCTAssertNotNil(vm.lastReceipt)
            XCTAssertTrue(vm.errorMessage?.contains("R$ 500,00") == true, "O anterior segue sem confirmação")
        }
    }

    /// Mesmo com outro crédito no meio, voltar ao incerto usa a chave dele e não pede confirmação.
    func testReturningToTheUncertainCreditReusesItsKey() async throws {
        let (vm, api) = await uncertain500()
        vm.walletIdInput = Fx.walletB.uuidString; vm.amountInput = "600,00"
        await vm.submitCredit()
        api.enqueueCredit(.success(ok))
        await vm.confirmWarning(try XCTUnwrap(vm.warning))
        vm.walletIdInput = Fx.walletB.uuidString; vm.amountInput = "1.234,56"
        await vm.submitCredit()
        vm.returnToPrevious(try XCTUnwrap(vm.warning))
        XCTAssertEqual(api.recordedCredits.count, 2, "Voltar não envia")
        XCTAssertEqual(vm.parsedWalletId, Fx.walletA)
        XCTAssertEqual(vm.parsedAmountCents, 50000)
        XCTAssertTrue(vm.isRetry)

        api.enqueueCredit(.success(ok))
        await vm.submitCredit()
        XCTAssertNil(vm.warning)
        XCTAssertEqual(api.recordedCredits[2].idempotencyKey, api.recordedCredits[0].idempotencyKey)
        XCTAssertNil(vm.errorMessage)

        vm.amountInput = "700,00"
        api.enqueueCredit(.success(ok))
        await vm.submitCredit()
        XCTAssertNil(vm.warning, "Resolvido o anterior, não há o que avisar")
        XCTAssertEqual(api.recordedCredits.count, 4)
    }

    func testReturnToPreviousKeepsLargeAmountsExact() async throws {
        let api = MockBeneficiosAPI()
        api.enqueueCredit(.failure(APIError.decoding))
        let vm = HRViewModel(api: api, onSessionExpired: { XCTFail() })
        vm.walletIdInput = Fx.walletA.uuidString; vm.amountInput = "10.000,07"
        await vm.submitCredit()
        vm.amountInput = "1"
        await vm.submitCredit()
        vm.returnToPrevious(try XCTUnwrap(vm.warning))
        XCTAssertEqual(vm.parsedAmountCents, 1_000_007)
    }

    func testDefinitiveRefusalDoesNotWarnAboutTheNextCredit() async {
        let api = MockBeneficiosAPI()
        api.enqueueCredit(.failure(APIError.unprocessable("x"))); api.enqueueCredit(.success(ok))
        let vm = HRViewModel(api: api, onSessionExpired: { XCTFail() })
        vm.walletIdInput = Fx.walletA.uuidString; vm.amountInput = "10.000,01"
        await vm.submitCredit()
        vm.amountInput = "500,00"
        await vm.submitCredit()
        XCTAssertNil(vm.warning)
        XCTAssertNotNil(vm.lastReceipt)
    }

    func testUncertainCreditSaysItMayHaveBeenMadeAndKeepsTheFields() async {
        let (vm, _) = await keys([.failure(APIError.network)])
        XCTAssertEqual(vm.errorMessage, "Não foi possível confirmar o crédito de R$ 500,00 na carteira de final "
            + "\(Fx.walletA.lowercasedString.suffix(8)). Ele pode ter sido feito. "
            + "Com a mesma carteira e o mesmo valor, toque em Tentar novamente: se já entrou, não será lançado de novo. "
            + "Se sair da conta ou fechar o app antes disso, peça ao colaborador que confira o extrato antes de creditar.")
        XCTAssertNil(vm.lastReceipt)
        XCTAssertTrue(vm.isRetry)
        XCTAssertTrue(vm.canSubmit)
        XCTAssertEqual(vm.amountInput, "500,00")
        vm.amountInput = "500,01"
        XCTAssertFalse(vm.isRetry, "O botão não pode oferecer repetição de um crédito que não foi enviado")
    }
}

@MainActor
final class MerchantViewModelTests: XCTestCase {
    private func make(_ api: MockBeneficiosAPI, expired: @escaping () -> Void = { XCTFail() }) -> MerchantViewModel {
        let vm = MerchantViewModel(api: api, onSessionExpired: expired)
        vm.walletIdInput = Fx.walletA.uuidString
        vm.amountInput = "25,50"
        return vm
    }

    private func refill(_ vm: MerchantViewModel, _ amount: String = "25,50") { vm.amountInput = amount }

    func testRetryAfter503AndNetworkUsesSameKeyThenNewKeyAfter201() async {
        let api = MockBeneficiosAPI()
        api.enqueuePurchase(.failure(APIError.lockTimeout))
        api.enqueuePurchase(.failure(APIError.network))
        api.enqueuePurchase(.success(Fx.purchase(10)))
        api.enqueuePurchase(.success(Fx.purchase(11)))
        let vm = make(api)
        await vm.submitPurchase()
        XCTAssertTrue(vm.canRetrySameKey)
        await vm.submitPurchase()
        XCTAssertTrue(vm.canRetrySameKey)
        await vm.submitPurchase()
        XCTAssertNil(vm.purchaseError)
        XCTAssertEqual(vm.lastPurchaseReceipt?.lancamentoId, 10)
        XCTAssertEqual(vm.amountInput, "")   // U3: valor limpo após 201
        refill(vm)
        await vm.submitPurchase() // nova compra após 201
        let keys = api.recordedPurchases.map(\.idempotencyKey)
        XCTAssertEqual(keys.count, 4)
        XCTAssertEqual(Set(keys[0...2]).count, 1)
        XCTAssertNotEqual(keys[2], keys[3])
        XCTAssertEqual(keys[0], keys[0].lowercased())
    }

    func testUncertainServerErrorsReuseKey() async {
        let api = MockBeneficiosAPI()
        api.enqueuePurchase(.failure(APIError.server(502)))
        api.enqueuePurchase(.failure(APIError.decoding))
        api.enqueuePurchase(.success(Fx.purchase(1)))
        let vm = make(api)
        await vm.submitPurchase(); await vm.submitPurchase(); await vm.submitPurchase()
        XCTAssertEqual(Set(api.recordedPurchases.map(\.idempotencyKey)).count, 1)
    }

    func testDefinitiveErrorThenNewActionUsesNewKey() async {
        let api = MockBeneficiosAPI()
        api.enqueuePurchase(.failure(APIError.unprocessable("Compra incompatível com a categoria ou saldo disponível")))
        api.enqueuePurchase(.success(Fx.purchase(2)))
        let vm = make(api)
        await vm.submitPurchase()
        XCTAssertEqual(vm.purchaseError, "Compra não permitida: saldo insuficiente ou categoria incompatível.")
        XCTAssertFalse(vm.canRetrySameKey)
        await vm.submitPurchase()
        let keys = api.recordedPurchases.map(\.idempotencyKey)
        XCTAssertNotEqual(keys[0], keys[1])
    }

    /// N2: alreadyInFlight (Core) é no-op para a UI: sem mensagem de erro e sem reset da chave.
    func testAlreadyInFlightFromCoreIsSilentNoOp() async {
        let api = MockBeneficiosAPI()
        let (stream, release) = AsyncStream<Void>.makeStream()
        api.setPurchaseGate { for await _ in stream { break } }
        api.enqueuePurchase(.success(Fx.purchase(20)))
        let shared = PurchaseAttempt()
        let a = MerchantViewModel(api: api, purchaseAttempt: shared, onSessionExpired: { XCTFail() })
        let b = MerchantViewModel(api: api, purchaseAttempt: shared, onSessionExpired: { XCTFail() })
        for vm in [a, b] { vm.walletIdInput = Fx.walletA.uuidString; vm.amountInput = "25,50" }
        let first = Task { await a.submitPurchase() }
        while api.recordedPurchases.isEmpty { await Task.yield() }
        await b.submitPurchase()           // o Core recusa: já há envio em voo
        XCTAssertNil(b.purchaseError)
        XCTAssertFalse(b.canRetrySameKey)
        XCTAssertNil(b.lastPurchaseReceipt)
        release.yield(())
        await first.value
        XCTAssertEqual(api.recordedPurchases.count, 1)
        XCTAssertEqual(a.lastPurchaseReceipt?.lancamentoId, 20)
    }

    func testChangingAmountAfterUncertainFailureUsesNewKey() async {
        let api = MockBeneficiosAPI()
        api.enqueuePurchase(.failure(APIError.lockTimeout))
        api.enqueuePurchase(.success(Fx.purchase(3)))
        let vm = make(api)
        await vm.submitPurchase()
        vm.amountInput = "30,00"
        await vm.submitPurchase()
        let keys = api.recordedPurchases.map(\.idempotencyKey)
        XCTAssertNotEqual(keys[0], keys[1])
    }

    func testPurchaseValidationAndNoApiCall() async {
        let api = MockBeneficiosAPI()
        let vm = make(api)
        for bad in ["10.500", "1.000"] {   // ambíguos (U1)
            vm.amountInput = bad
            XCTAssertFalse(vm.canSubmitPurchase)
            XCTAssertEqual(vm.amountHelp, "Use vírgula para centavos: 1.000,00 ou 1000", bad)
            await vm.submitPurchase()
            XCTAssertEqual(vm.purchaseError, "Use vírgula para centavos: 1.000,00 ou 1000", bad)
        }
        vm.amountInput = "0,00"
        XCTAssertEqual(vm.amountHelp, "O valor deve ser maior que zero.")
        vm.amountInput = "1.000,00"; XCTAssertNil(vm.amountHelp)
        vm.amountInput = ""; XCTAssertNil(vm.amountHelp)
        vm.amountInput = "10"; vm.walletIdInput = "abc"
        await vm.submitPurchase()
        XCTAssertTrue(api.recordedPurchases.isEmpty)
    }

    func testPasteWalletValidatesBeforeEnablingPurchase() {
        let vm = make(MockBeneficiosAPI())
        vm.pasteWallet("  \(Fx.walletB.uuidString)\n")
        XCTAssertEqual(vm.walletIdInput, Fx.walletB.lowercasedString)
        XCTAssertTrue(vm.canSubmitPurchase)
        vm.pasteWallet("texto sem identificador")
        XCTAssertTrue(vm.walletIdInput.isEmpty)
        XCTAssertFalse(vm.canSubmitPurchase)
        XCTAssertEqual(vm.walletIdHelp, AmountInput.walletHelp)
        vm.walletIdInput = Fx.walletA.uuidString
        XCTAssertNil(vm.walletIdHelp)
        XCTAssertTrue(vm.canSubmitPurchase)
    }

    /// M7: 202 é pendência sem débito — não vira recibo nem entra no histórico de estorno.
    func testPendingPurchaseIsNotReceiptNorHistory() async {
        let api = MockBeneficiosAPI()
        let pending = PendingPurchase(compraPendenteId: UUID(), expiraEm: Fx.now.addingTimeInterval(300))
        api.enqueuePurchaseResult(.success(.pending(pending)))
        let vm = make(api)
        await vm.submitPurchase()
        XCTAssertEqual(vm.lastPendingPurchase, pending)
        XCTAssertNil(vm.lastPurchaseReceipt)
        XCTAssertNil(vm.purchaseError)
        XCTAssertTrue(vm.sessionHistory.isEmpty)
        XCTAssertEqual(vm.amountInput, "")
    }

    private var syntheticCode: String {
        "0" + String((0..<5).map { _ in "0123456789".randomElement()! })
    }

    func testWrongCodeThenApprovalAndRepeatedTap() async {
        let api = MockBeneficiosAPI()
        let vm = make(api)
        let pending = PendingPurchase(compraPendenteId: UUID(), expiraEm: Date().addingTimeInterval(300))
        api.enqueuePurchaseResult(.success(.pending(pending)))
        api.enqueueConfirm(.failure(APIError.confirmationCodeInvalid))
        api.enqueueConfirm(.success(Fx.purchase(42)))
        await vm.submitPurchase()
        let id = pending.compraPendenteId
        await vm.confirm(id: id, code: "curto")
        XCTAssertTrue(api.recordedConfirmations.isEmpty)
        await vm.confirm(id: id, code: syntheticCode)
        XCTAssertTrue(vm.pendingItems.first?.error?.contains("incorreto") == true)
        XCTAssertNil(vm.lastPurchaseReceipt)
        XCTAssertTrue(vm.sessionHistory.isEmpty)
        let input = syntheticCode
        async let first: Void = vm.confirm(id: id, code: input)
        async let second: Void = vm.confirm(id: id, code: input)
        _ = await (first, second)
        XCTAssertEqual(api.recordedConfirmations, [id, id])
        XCTAssertEqual(vm.sessionHistory.map(\.id), [42])
        XCTAssertEqual(vm.lastPurchaseReceipt?.lancamentoId, 42)
        XCTAssertTrue(vm.pendingItems.isEmpty)
    }

    func testAmbiguousConfirmationKeepsPendingUntilAnotherTap() async {
        let api = MockBeneficiosAPI()
        let vm = make(api) { XCTFail("401 ambíguo não deve encerrar a sessão") }
        let id = UUID()
        let pending = PendingPurchase(compraPendenteId: id, expiraEm: Date().addingTimeInterval(300))
        api.enqueuePurchaseResult(.success(.pending(pending)))
        api.enqueueConfirm(.failure(APIError.confirmationUnauthorized))
        api.enqueueConfirm(.success(Fx.purchase(42)))
        await vm.submitPurchase()
        await vm.confirm(id: id, code: syntheticCode)
        XCTAssertEqual(api.recordedConfirmations, [id])
        XCTAssertEqual(vm.pendingItems.map(\.id), [id])
        XCTAssertTrue(vm.pendingItems.first?.error?.contains("pode ter sido contada") == true)
        XCTAssertTrue(vm.sessionHistory.isEmpty)
        await vm.confirm(id: id, code: syntheticCode)
        XCTAssertEqual(api.recordedConfirmations, [id, id])
        XCTAssertEqual(vm.sessionHistory.map(\.id), [42])
    }

    func testExpiredLocallyDoesNotSendCode() async {
        let api = MockBeneficiosAPI()
        let vm = make(api)
        let pending = PendingPurchase(compraPendenteId: UUID(), expiraEm: .distantPast)
        api.enqueuePurchaseResult(.success(.pending(pending)))
        await vm.submitPurchase()
        await vm.confirm(id: pending.compraPendenteId, code: syntheticCode)
        XCTAssertTrue(api.recordedConfirmations.isEmpty)
        XCTAssertTrue(vm.pendingItems.isEmpty)
        XCTAssertTrue(vm.purchaseError?.contains("expirou") == true)
    }

    func testQuotaPreservesBothPurchasesAndTerminalErrorsRetireOnlyTheirOwnID() async {
        let api = MockBeneficiosAPI()
        let vm = make(api)
        let ids = [UUID(), UUID()]
        for id in ids {
            let pending = PendingPurchase(compraPendenteId: id, expiraEm: Date().addingTimeInterval(300))
            api.enqueuePurchaseResult(.success(.pending(pending)))
            refill(vm, "200")
            await vm.submitPurchase()
        }
        api.enqueuePurchaseResult(.failure(APIError.conflict("Há confirmações pendentes demais para esta carteira")))
        refill(vm, "200")
        await vm.submitPurchase()
        XCTAssertTrue(vm.purchaseError?.contains("Limite de pendências") == true)
        XCTAssertEqual(vm.pendingItems.map(\.id), ids.reversed())
        api.enqueueConfirm(.failure(APIError.confirmationExpired))
        await vm.confirm(id: ids[0], code: syntheticCode)
        XCTAssertTrue(vm.purchaseError?.contains("expirou") == true)
        XCTAssertTrue(vm.purchaseError?.contains("Peça ao colaborador que confira o extrato") == true)
        XCTAssertEqual(vm.pendingItems.map(\.id), [ids[1]])
        api.enqueueConfirm(.failure(APIError.confirmationExhausted))
        await vm.confirm(id: ids[1], code: syntheticCode)
        XCTAssertTrue(vm.purchaseError?.contains("esgotadas") == true)
        XCTAssertTrue(vm.pendingItems.isEmpty)
        XCTAssertTrue(vm.sessionHistory.isEmpty)
        XCTAssertEqual(api.recordedConfirmations, ids)
    }

    func testCollaboratorLoadsCodesSeparatelyAndExpiresSession() async throws {
        let api = MockBeneficiosAPI()
        var expired = false
        let vm = CollaboratorViewModel(api: api) { expired = true }
        let item = PendingConfirmation(compraPendenteId: UUID(), estabelecimentoId: UUID(), categoria: "REFEICAO",
                                       valorCentavos: 20000, codigo: syntheticCode, expiraEm: Date().addingTimeInterval(300))
        api.enqueueConfirmations(.success([item]))
        let list = try await vm.loadConfirmations()
        XCTAssertEqual(list.map(\.id), [item.id])
        XCTAssertTrue(list.first?.codigo == item.codigo)
        XCTAssertTrue(SensitiveText.looksSensitive(item.codigo))
        api.enqueueConfirmations(.failure(APIError.sessionExpired))
        do {
            _ = try await vm.loadConfirmations()
            XCTFail()
        } catch APIError.sessionExpired {
            XCTAssertTrue(expired)
        }
    }

    func testOtpErrorMessagesAreDistinct() {
        let messages = [APIError.confirmationCodeInvalid, .confirmationExpired, .confirmationExhausted, .sessionExpired]
            .map { ErrorMessageMapper.message(for: $0, context: .purchase) }
        XCTAssertEqual(Set(messages).count, 4)
    }

    func testShowsTheWholeWalletIdOnlyWhenValid() {
        let vm = make(MockBeneficiosAPI())
        XCTAssertEqual(vm.walletIdToCheck, Fx.walletA.uuidString.lowercased())
        vm.pasteWallet("  10000000-0000-0000-0000-000000000002\n")
        XCTAssertEqual(vm.walletIdToCheck, "10000000-0000-0000-0000-000000000002")
        vm.walletIdInput = "10000000-0000"
        XCTAssertNil(vm.walletIdToCheck)
    }

    /// Sem isso, controles do sistema (como o botão Colar) aparecem em inglês.
    func testAppDeclaresBrazilianPortuguese() {
        XCTAssertEqual(Bundle.main.developmentLocalization, "pt-BR")
        XCTAssertEqual(Bundle.main.preferredLocalizations, ["pt-BR"])
    }

    func testSuccessAddsToSessionHistoryNewestFirstWithoutDuplicates() async {
        let api = MockBeneficiosAPI()
        api.enqueuePurchase(.success(Fx.purchase(1)))
        api.enqueuePurchase(.success(Fx.purchase(2)))
        api.enqueuePurchase(.success(Fx.purchase(2)))  // replay idempotente
        let vm = make(api)
        await vm.submitPurchase(); refill(vm); await vm.submitPurchase(); refill(vm); await vm.submitPurchase()
        XCTAssertEqual(vm.sessionHistory.map(\.lancamentoId), [2, 1])
    }

    func testReversalFromHistoryMarksAsReversed() async {
        let api = MockBeneficiosAPI()
        api.enqueuePurchase(.success(Fx.purchase(5)))
        api.enqueueReverse(.success(Fx.reversal(estorno: 6, compra: 5)))
        let vm = make(api)
        await vm.submitPurchase()
        await vm.reverseFromHistory(purchaseId: 5)
        XCTAssertEqual(api.recordedReversals, [5])
        XCTAssertTrue(vm.sessionHistory[0].estornada)
        XCTAssertEqual(vm.lastReversalReceipt?.estornoId, 6)
        XCTAssertNil(vm.reversalError)
    }

    func test409ReversalMarksReversedAndShowsMessage() async {
        let api = MockBeneficiosAPI()
        api.enqueuePurchase(.success(Fx.purchase(5)))
        api.enqueueReverse(.failure(APIError.conflict("x")))
        let vm = make(api)
        await vm.submitPurchase()
        await vm.reverseFromHistory(purchaseId: 5)
        XCTAssertEqual(vm.reversalError, "Esta compra já foi estornada.")
        XCTAssertTrue(vm.sessionHistory[0].estornada)
    }

    func test422ReversalUsesBackendDetail() async {
        let api = MockBeneficiosAPI()
        api.enqueueReverse(.failure(APIError.unprocessable("Somente lançamentos de compra podem ser estornados")))
        let vm = make(api)
        vm.manualReversalIdInput = "42"
        await vm.reverseManualId()
        XCTAssertEqual(vm.reversalError, "Somente lançamentos de compra podem ser estornados")
        XCTAssertEqual(api.recordedReversals, [42])
    }

    func testManualReversalValidationAndNotFound() async {
        let api = MockBeneficiosAPI()
        api.enqueueReverse(.failure(APIError.notFound("x")))
        let vm = make(api)
        vm.manualReversalIdInput = "abc"
        await vm.reverseManualId()
        XCTAssertTrue(api.recordedReversals.isEmpty)
        XCTAssertNotNil(vm.reversalError)
        vm.manualReversalIdInput = "9"
        await vm.reverseManualId()
        XCTAssertEqual(vm.reversalError, "Compra não encontrada. Verifique o ID informado.")
        XCTAssertEqual(vm.manualReversalIdInput, "9")
    }

    func testSessionExpiredOnReversalCallsHandler() async {
        let api = MockBeneficiosAPI()
        api.enqueueReverse(.failure(APIError.sessionExpired))
        var called = 0
        let vm = make(api, expired: { called += 1 })
        vm.manualReversalIdInput = "9"
        await vm.reverseManualId()
        XCTAssertEqual(called, 1)
    }
}

final class ErrorMessageMapperTests: XCTestCase {
    func testAllCasesProducePortugueseWithoutTechnicalDetail() {
        let errors: [APIError] = [.invalidCredentials, .sessionExpired, .forbidden, .notFound("SQL"), .validation("SQL"),
                                  .unprocessable("x"), .conflict("SQL"), .lockTimeout, .network, .server(502), .decoding]
        for ctx in [ErrorContext.general, .login, .purchase, .reversal] {
            for e in errors {
                let m = ErrorMessageMapper.message(for: e, context: ctx)
                XCTAssertFalse(m.isEmpty)
                XCTAssertFalse(m.contains("SQL"), "\(e) \(ctx)")
            }
        }
        XCTAssertFalse(ErrorMessageMapper.message(for: APIError.server(502)).contains("502"))
    }

    func testRetryableClassification() {
        XCTAssertTrue(ErrorMessageMapper.isUncertain(APIError.lockTimeout))
        XCTAssertTrue(ErrorMessageMapper.isUncertain(APIError.server(504)))
        XCTAssertFalse(ErrorMessageMapper.isUncertain(APIError.conflict("x")))
        XCTAssertFalse(ErrorMessageMapper.isUncertain(APIError.forbidden))
    }

    func testCategoryLabelAndLowercaseUUID() {
        XCTAssertEqual(CategoryLabel.text(for: "REFEICAO"), "Refeição")
        XCTAssertEqual(CategoryLabel.text(for: "ALIMENTACAO"), "Alimentação")
        XCTAssertEqual(CategoryLabel.text(for: "OUTRA"), "OUTRA")
        XCTAssertEqual(Fx.walletB.lowercasedString, "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee")
    }
}

// MARK: - Revisão da UI (U1–U6, N2)

final class StubbornStore: SessionStore, @unchecked Sendable {
    var session: Session?
    var failSave = false
    init(_ s: Session?) { session = s }
    func load() -> Session? { session }
    func save(_ s: Session) throws { if failSave { throw SessionStoreError.encodingFailure }; session = s }
    func clear() -> Bool { false }   // exclusão sempre falha: o token "ficou"
}

/// API que suspende `statement` até ser liberada (teste de refresh vs. loadNextPage).
private final class StatementGateAPI: BeneficiosAPI, @unchecked Sendable {
    struct Step {
        let gate: AsyncStream<Void>; let result: Result<StatementPage, Error>
        init(gate: AsyncStream<Void>, page: StatementPage) { self.gate = gate; self.result = .success(page) }
        init(gate: AsyncStream<Void>, error: Error) { self.gate = gate; self.result = .failure(error) }
    }
    private let lock = NSLock()
    private var steps: [Step]
    private(set) var calls: [Int] = []
    init(_ steps: [Step]) { self.steps = steps }
    func statement(page: Int, size: Int) async throws -> StatementPage {
        let step: Step = lock.withLock { calls.append(page); return steps.removeFirst() }
        for await _ in step.gate { break }
        return try step.result.get()
    }
    var callCount: Int { lock.withLock { calls.count } }
    func login(username: String, password: String) async throws -> Session { throw APIError.network }
    func balances() async throws -> [WalletBalance] { [] }
    func credit(carteiraId: UUID, valorCentavos: Int64, idempotencyKey: String) async throws -> CreditReceipt { throw APIError.network }
    func purchase(carteiraId: UUID, valorCentavos: Int64, idempotencyKey: String) async throws -> PurchaseResult { throw APIError.network }
    func reverse(compraId: Int64) async throws -> ReversalReceipt { throw APIError.network }
}

@MainActor
final class ReviewFixesTests: XCTestCase {
    // (a) clear() que não apaga: o estado em memória é zerado de qualquer forma
    func testLogoutAnd401ZeroMemoryEvenIfStoreClearFails() {
        let store = StubbornStore(Fx.session())
        let vm = AppViewModel(sessionStore: store, nowProvider: { Fx.now }, defaults: freshDefaults(self))
        XCTAssertNotNil(vm.session)
        vm.logout()
        XCTAssertNil(vm.session)
        let vm2 = AppViewModel(sessionStore: StubbornStore(Fx.session()), nowProvider: { Fx.now }, defaults: freshDefaults(self))
        vm2.handleSessionExpired()
        XCTAssertNil(vm2.session)
    }

    func testHandleSessionExpiredFromOtherSessionIsIgnored() {
        let vm = AppViewModel(sessionStore: InMemorySessionStore(initialSession: Fx.session()), nowProvider: { Fx.now }, defaults: freshDefaults(self))
        let other = Session(accessToken: "old", expiresAt: Fx.now.addingTimeInterval(3600), perfil: .colaborador, userId: Fx.userId)
        vm.handleSessionExpired(from: other)
        XCTAssertNotNil(vm.session)
        vm.handleSessionExpired(from: Fx.session())
        XCTAssertNil(vm.session)
    }

    // (b) duplo toque no mesmo ViewModel com gate: uma só requisição, sem erro
    func testDoubleTapWithGateSendsOneRequest() async {
        let api = MockBeneficiosAPI()
        let (stream, release) = AsyncStream<Void>.makeStream()
        api.setPurchaseGate { for await _ in stream { break } }
        api.enqueuePurchase(.success(Fx.purchase(30)))
        let vm = MerchantViewModel(api: api, onSessionExpired: { XCTFail() })
        vm.walletIdInput = Fx.walletA.uuidString; vm.amountInput = "25,50"
        let first = Task { await vm.submitPurchase() }
        while api.recordedPurchases.isEmpty { await Task.yield() }
        await vm.submitPurchase()
        XCTAssertNil(vm.purchaseError)
        release.yield(())
        await first.value
        XCTAssertEqual(api.recordedPurchases.count, 1)
        XCTAssertEqual(vm.sessionHistory.count, 1)
        XCTAssertEqual(vm.amountInput, "")
    }

    // N2: reset durante o voo => resultado antigo descartado (superseded) sem mensagem
    func testSupersededResultIsSilentNoOp() async {
        let api = MockBeneficiosAPI()
        let (stream, release) = AsyncStream<Void>.makeStream()
        api.setPurchaseGate { for await _ in stream { break } }
        api.enqueuePurchase(.success(Fx.purchase(40)))
        let vm = MerchantViewModel(api: api, onSessionExpired: { XCTFail() })
        vm.walletIdInput = Fx.walletA.uuidString; vm.amountInput = "25,50"
        let t = Task { await vm.submitPurchase() }
        while api.recordedPurchases.isEmpty { await Task.yield() }
        vm.resetPurchaseAttempt()
        release.yield(())
        await t.value
        XCTAssertNil(vm.purchaseError)
        XCTAssertNil(vm.lastPurchaseReceipt)
        XCTAssertTrue(vm.sessionHistory.isEmpty)
    }

    // (c) página antiga em voo não é anexada após refresh; refreshes concorrentes
    func testStaleNextPageDiscardedAfterRefreshAndLoadingFlagHoldsUntilLast() async {
        let g1 = AsyncStream<Void>.makeStream(), g2 = AsyncStream<Void>.makeStream(), g3 = AsyncStream<Void>.makeStream()
        let api = StatementGateAPI([
            .init(gate: g1.stream, page: Fx.page([5, 4], number: 0, totalPages: 2)),   // primeira carga
            .init(gate: g2.stream, page: Fx.page([3, 2], number: 1, totalPages: 2)),   // próxima página (antiga)
            .init(gate: g3.stream, page: Fx.page([9], number: 0, totalPages: 1))       // refresh
        ])
        let vm = CollaboratorViewModel(api: api, pageSize: 2, onSessionExpired: { XCTFail() })
        g1.continuation.yield(())
        await vm.loadStatementFirstPage()
        let next = Task { await vm.loadNextPage() }
        while api.callCount < 2 { await Task.yield() }
        let refresh = Task { await vm.loadStatementFirstPage() }
        while api.callCount < 3 { await Task.yield() }
        g3.continuation.yield(())
        await refresh.value
        XCTAssertEqual(vm.entries.map(\.id), [9])
        g2.continuation.yield(())      // a página antiga chega depois
        await next.value
        XCTAssertEqual(vm.entries.map(\.id), [9])
        XCTAssertFalse(vm.hasMorePages)
    }

    func testConcurrentRefreshesKeepLoadingFlag() async {
        let g1 = AsyncStream<Void>.makeStream(), g2 = AsyncStream<Void>.makeStream()
        let api = StatementGateAPI([
            .init(gate: g1.stream, page: Fx.page([1], number: 0, totalPages: 1)),
            .init(gate: g2.stream, page: Fx.page([2], number: 0, totalPages: 1))
        ])
        let vm = CollaboratorViewModel(api: api, onSessionExpired: { XCTFail() })
        let a = Task { await vm.loadStatementFirstPage() }
        while api.callCount < 1 { await Task.yield() }
        let b = Task { await vm.loadStatementFirstPage() }
        while api.callCount < 2 { await Task.yield() }
        g2.continuation.yield(())
        await b.value
        XCTAssertEqual(vm.entries.map(\.id), [2])
        // a ainda em voo: o indicador não pode ter zerado cedo
        XCTAssertTrue(vm.isLoadingStatement)
        g1.continuation.yield(())
        await a.value
        XCTAssertFalse(vm.isLoadingStatement)
        XCTAssertEqual(vm.entries.map(\.id), [2])   // o resultado velho não sobrescreve o novo
    }

    // (d) falha ao guardar a sessão
    func testLoginSaveFailureShowsUsefulMessage() async {
        let api = MockBeneficiosAPI()
        api.enqueueLogin(.success(Fx.session()))
        let store = StubbornStore(nil); store.failSave = true
        let vm = LoginViewModel(api: api, sessionStore: store) { _ in XCTFail() }
        vm.username = "u"; vm.password = "p"
        await vm.submit()
        XCTAssertEqual(vm.errorMessage, "Não foi possível guardar a sessão com segurança. Tente de novo.")
    }

    func testAmountInputHelpTable() {
        XCTAssertNil(AmountInput.help(for: ""))
        XCTAssertNil(AmountInput.help(for: "10,5"))
        XCTAssertEqual(AmountInput.help(for: "abc"), AmountInput.formatHelp)
        XCTAssertEqual(AmountInput.help(for: "10,999"), AmountInput.formatHelp)
        XCTAssertEqual(AmountInput.help(for: "0"), AmountInput.positiveHelp)
    }
}

/// API de teste com ganchos assíncronos por método (para suspender chamadas em voo).
private final class HookAPI: BeneficiosAPI, @unchecked Sendable {
    var onLogin: (@Sendable () async throws -> Session)?
    var onBalances: (@Sendable () async throws -> [WalletBalance])?
    var onStatement: (@Sendable () async throws -> StatementPage)?
    var onReverse: (@Sendable () async throws -> ReversalReceipt)?
    private let lock = NSLock()
    private var _started = 0
    var started: Int { lock.withLock { _started } }
    private func tick() { lock.withLock { _started += 1 } }
    func login(username: String, password: String) async throws -> Session { try await onLogin!() }
    func balances() async throws -> [WalletBalance] { tick(); return try await onBalances!() }
    func statement(page: Int, size: Int) async throws -> StatementPage { tick(); return try await onStatement!() }
    func credit(carteiraId: UUID, valorCentavos: Int64, idempotencyKey: String) async throws -> CreditReceipt { throw APIError.network }
    func purchase(carteiraId: UUID, valorCentavos: Int64, idempotencyKey: String) async throws -> PurchaseResult { throw APIError.network }
    func reverse(compraId: Int64) async throws -> ReversalReceipt { tick(); return try await onReverse!() }
}

/// UserDefaults isolado por teste (nenhum teste usa `.standard`); a suite é removida ao final.
@MainActor func freshDefaults(_ test: XCTestCase) -> UserDefaults {
    let name = "tests.\(UUID().uuidString)"
    let d = UserDefaults(suiteName: name)!
    test.addTeardownBlock { d.removePersistentDomain(forName: name) }
    return d
}

@MainActor
final class StaleSessionIntegrationTests: XCTestCase {
    private func sess(_ token: String, _ perfil: Perfil, user: UUID = Fx.userId) -> Session {
        Session(accessToken: token, expiresAt: Fx.now.addingTimeInterval(3600), perfil: perfil, userId: user)
    }

    /// U2/estorno: 401 do estorno antigo chega DEPOIS de logout + login de outro usuário.
    func testStaleReverse401DoesNotLogOutNewUser() async {
        let api = HookAPI()
        let (gate, release) = AsyncStream<Void>.makeStream()
        api.onReverse = { for await _ in gate { break }; throw APIError.sessionExpired }
        let userB = UUID()
        api.onLogin = { Session(accessToken: "B", expiresAt: Fx.now.addingTimeInterval(3600), perfil: .estabelecimento, userId: userB) }
        let root = RootViewModel(api: api, sessionStore: InMemorySessionStore(initialSession: sess("A", .estabelecimento)), now: { Fx.now }, defaults: freshDefaults(self))
        let mA = root.merchant!
        mA.manualReversalIdInput = "7"
        let t = Task { await mA.reverseManualId() }
        while api.started < 1 { await Task.yield() }
        root.logout()
        root.login.username = "b"; root.login.password = "p"
        await root.login.submit()
        XCTAssertEqual(root.app.session?.accessToken, "B")
        release.yield(())
        await t.value
        XCTAssertEqual(root.app.session?.accessToken, "B")
        XCTAssertNotNil(root.merchant)
    }

    /// U2/colaborador: balances e statement em voo recebem 401 depois da troca de sessão.
    func testStaleCollaboratorRequests401DoNotLogOutNewUser() async {
        let api = HookAPI()
        let (g1, r1) = AsyncStream<Void>.makeStream()
        let (g2, r2) = AsyncStream<Void>.makeStream()
        api.onBalances = { for await _ in g1 { break }; throw APIError.sessionExpired }
        api.onStatement = { for await _ in g2 { break }; throw APIError.sessionExpired }
        api.onLogin = { Session(accessToken: "B", expiresAt: Fx.now.addingTimeInterval(3600), perfil: .rh, userId: UUID()) }
        let root = RootViewModel(api: api, sessionStore: InMemorySessionStore(initialSession: sess("A", .colaborador)), now: { Fx.now }, defaults: freshDefaults(self))
        let cA = root.collaborator!
        let t = Task { await cA.loadInitial() }
        while api.started < 2 { await Task.yield() }
        root.logout()
        root.login.username = "b"; root.login.password = "p"
        await root.login.submit()
        XCTAssertEqual(root.app.session?.accessToken, "B")
        r1.yield(()); r2.yield(())
        await t.value
        XCTAssertEqual(root.app.session?.accessToken, "B")
        XCTAssertNotNil(root.hr)
    }

    // V2
    func testClearFailureShowsWarningOnLogoutAnd401AndExpiry() {
        let warning = "Não foi possível apagar a sessão deste aparelho. Você foi desconectado; o acesso será removido assim que possível."
        XCTAssertEqual(AppViewModel.clearFailedNotice, warning)
        let vm = AppViewModel(sessionStore: StubbornStore(Fx.session()), nowProvider: { Fx.now }, defaults: freshDefaults(self))
        vm.logout()
        XCTAssertEqual(vm.sessionNotice, warning)
        let vm2 = AppViewModel(sessionStore: StubbornStore(Fx.session()), nowProvider: { Fx.now }, defaults: freshDefaults(self))
        vm2.handleSessionExpired()
        XCTAssertEqual(vm2.sessionNotice, warning)
        let vm3 = AppViewModel(sessionStore: StubbornStore(Fx.session(expiresIn: 5)), nowProvider: { Fx.now }, defaults: freshDefaults(self))
        XCTAssertNil(vm3.session)
        XCTAssertEqual(vm3.sessionNotice, warning)
        XCTAssertTrue(vm3.purgePending)   // P5: a restauração de sessão expirada também grava a marca
        let ok = AppViewModel(sessionStore: InMemorySessionStore(initialSession: Fx.session()), nowProvider: { Fx.now }, defaults: freshDefaults(self))
        ok.logout()
        XCTAssertNil(ok.sessionNotice)
    }

    // V2: marca persistente purgePending
    func testPurgePendingMarkWrittenWhenClearFails() {
        let d = freshDefaults(self)
        let vm = AppViewModel(sessionStore: StubbornStore(Fx.session()), nowProvider: { Fx.now }, defaults: d)
        XCTAssertFalse(vm.purgePending)
        vm.logout()
        XCTAssertTrue(vm.purgePending)
        XCTAssertTrue(d.bool(forKey: AppViewModel.purgePendingKey))
    }

    func testColdStartWithPurgePendingDoesNotRestoreValidToken() {
        let d = freshDefaults(self)
        d.set(true, forKey: AppViewModel.purgePendingKey)
        let store = StubbornStore(Fx.session())          // token ainda válido no Keychain
        let vm = AppViewModel(sessionStore: store, nowProvider: { Fx.now }, defaults: d)
        XCTAssertNil(vm.session)
        XCTAssertTrue(vm.purgePending)                   // marca mantida
        XCTAssertEqual(vm.sessionNotice, AppViewModel.clearFailedNotice)
    }

    func testColdStartPurgesAndReturnsToNormalFlowWhenClearSucceeds() {
        let d = freshDefaults(self)
        d.set(true, forKey: AppViewModel.purgePendingKey)
        let store = InMemorySessionStore(initialSession: Fx.session())
        let vm = AppViewModel(sessionStore: store, nowProvider: { Fx.now }, defaults: d)
        XCTAssertNil(vm.session)
        XCTAssertNil(store.load())
        XCTAssertFalse(vm.purgePending)
        // fluxo normal: novo login restaura em reabertura
        vm.didLogin(session: Fx.session())
        try? store.save(Fx.session())
        let vm2 = AppViewModel(sessionStore: store, nowProvider: { Fx.now }, defaults: d)
        XCTAssertNotNil(vm2.session)
    }

    func testNewLoginClearsPurgeMark() {
        let d = freshDefaults(self)
        let vm = AppViewModel(sessionStore: StubbornStore(Fx.session()), nowProvider: { Fx.now }, defaults: d)
        vm.logout()
        XCTAssertTrue(vm.purgePending)
        vm.didLogin(session: Fx.session())
        XCTAssertFalse(vm.purgePending)
    }

    func testClearRetriesOnce() {
        final class Flaky: SessionStore, @unchecked Sendable {
            var calls = 0
            func load() -> Session? { Fx.session() }
            func save(_ s: Session) throws {}
            func clear() -> Bool { calls += 1; return calls >= 2 }
        }
        let store = Flaky()
        let vm = AppViewModel(sessionStore: store, nowProvider: { Fx.now }, defaults: freshDefaults(self))
        vm.logout()
        XCTAssertEqual(store.calls, 2)
        XCTAssertNil(vm.sessionNotice)
    }

    // V3: erro de chamada antiga não grava mensagem sobre dados novos
    func testStaleStatementErrorDoesNotOverwriteNewData() async {
        let g1 = AsyncStream<Void>.makeStream(), g2 = AsyncStream<Void>.makeStream()
        let api = StatementGateAPI([
            .init(gate: g1.stream, error: APIError.network),
            .init(gate: g2.stream, page: Fx.page([9], number: 0, totalPages: 1))
        ])
        let vm = CollaboratorViewModel(api: api, onSessionExpired: { XCTFail() })
        let old = Task { await vm.loadStatementFirstPage() }
        while api.callCount < 1 { await Task.yield() }
        let fresh = Task { await vm.loadStatementFirstPage() }
        while api.callCount < 2 { await Task.yield() }
        g2.continuation.yield(()); await fresh.value
        g1.continuation.yield(()); await old.value
        XCTAssertNil(vm.statementError)
        XCTAssertEqual(vm.entries.map(\.id), [9])
    }

    func testStaleLoadMoreErrorDoesNotOverwriteAfterRefresh() async {
        let g1 = AsyncStream<Void>.makeStream(), g2 = AsyncStream<Void>.makeStream(), g3 = AsyncStream<Void>.makeStream()
        let api = StatementGateAPI([
            .init(gate: g1.stream, page: Fx.page([5, 4], number: 0, totalPages: 2)),
            .init(gate: g2.stream, error: APIError.network),
            .init(gate: g3.stream, page: Fx.page([9], number: 0, totalPages: 1))
        ])
        let vm = CollaboratorViewModel(api: api, pageSize: 2, onSessionExpired: { XCTFail() })
        g1.continuation.yield(()); await vm.loadStatementFirstPage()
        let more = Task { await vm.loadNextPage() }
        while api.callCount < 2 { await Task.yield() }
        let refresh = Task { await vm.loadStatementFirstPage() }
        while api.callCount < 3 { await Task.yield() }
        g3.continuation.yield(()); await refresh.value
        g2.continuation.yield(()); await more.value
        XCTAssertNil(vm.loadMoreError)
        XCTAssertEqual(vm.entries.map(\.id), [9])
    }

    // Resíduo: ajuda do carteiraId
    func testWalletIdHelp() {
        let hr = HRViewModel(api: MockBeneficiosAPI(), onSessionExpired: {})
        XCTAssertNil(hr.walletIdHelp)
        hr.walletIdInput = "123"
        XCTAssertEqual(hr.walletIdHelp, "Informe um identificador de carteira válido (UUID).")
        hr.walletIdInput = Fx.walletA.uuidString
        XCTAssertNil(hr.walletIdHelp)
        let m = MerchantViewModel(api: MockBeneficiosAPI(), onSessionExpired: {})
        m.walletIdInput = "x"
        XCTAssertNotNil(m.walletIdHelp)
    }

    // V3: loadBalances com guarda de geração
    func testStaleBalancesErrorDoesNotOverwriteNewData() async {
        let api = HookAPI()
        let (g1, r1) = AsyncStream<Void>.makeStream()
        let calls = NSLock(); nonisolated(unsafe) var n = 0
        let fresh = WalletBalance(carteiraId: Fx.walletA, categoria: "REFEICAO", saldoCentavos: 100)
        api.onBalances = {
            let me: Int = calls.withLock { n += 1; return n }
            if me == 1 { for await _ in g1 { break }; throw APIError.network }
            return [fresh]
        }
        let vm = CollaboratorViewModel(api: api, onSessionExpired: { XCTFail() })
        let old = Task { await vm.loadBalances() }
        while api.started < 1 { await Task.yield() }
        await vm.loadBalances()                 // mais nova, termina antes
        XCTAssertEqual(vm.balances, [fresh])
        XCTAssertTrue(vm.isLoadingBalances)     // a antiga ainda está em voo
        r1.yield(()); await old.value
        XCTAssertNil(vm.balancesError)
        XCTAssertEqual(vm.balances, [fresh])
        XCTAssertFalse(vm.isLoadingBalances)
    }

    // V5
    func testWalletIdHelpWithSpacesAndUppercase() {
        let hr = HRViewModel(api: MockBeneficiosAPI(), onSessionExpired: {})
        hr.walletIdInput = "  " + Fx.walletA.uuidString.uppercased() + "  "
        XCTAssertNil(hr.walletIdHelp)
        XCTAssertEqual(hr.parsedWalletId, Fx.walletA)
        hr.walletIdInput = "   "
        XCTAssertNil(hr.walletIdHelp)
        hr.walletIdInput = " " + Fx.walletA.uuidString + "x "
        XCTAssertNotNil(hr.walletIdHelp)
        let m = MerchantViewModel(api: MockBeneficiosAPI(), onSessionExpired: {})
        m.walletIdInput = "\t" + Fx.walletB.uuidString + " "
        XCTAssertNil(m.walletIdHelp)
        XCTAssertEqual(m.parsedWalletId, Fx.walletB)
    }
}
