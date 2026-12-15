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
        let vm = AppViewModel(sessionStore: store, nowProvider: { Fx.now })
        XCTAssertEqual(vm.session, Fx.session())
    }

    func testExpiredStoredSessionIsClearedWithNotice() {
        let store = InMemorySessionStore(initialSession: Fx.session(expiresIn: 10))
        let vm = AppViewModel(sessionStore: store, nowProvider: { Fx.now })
        XCTAssertNil(vm.session)
        XCTAssertNil(store.load())
        XCTAssertNotNil(vm.sessionNotice)
    }

    func testSessionExpiryDuringUseReturnsToLogin() {
        var clock = Fx.now
        let store = InMemorySessionStore(initialSession: Fx.session(expiresIn: 600))
        let vm = AppViewModel(sessionStore: store, nowProvider: { clock })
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
        let vm = AppViewModel(sessionStore: store, nowProvider: { Fx.now })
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
        let root = RootViewModel(api: api, sessionStore: store, now: { Fx.now })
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
        let root = RootViewModel(api: api, sessionStore: InMemorySessionStore(initialSession: Fx.session(.estabelecimento)), now: { Fx.now })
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
        let root = RootViewModel(api: MockBeneficiosAPI(), sessionStore: InMemorySessionStore(initialSession: Fx.session(.rh)), now: { Fx.now })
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
        XCTAssertNotNil(vm.errorMessage)
        vm.walletIdInput = Fx.walletA.uuidString; vm.amountInput = "0"
        await vm.submitCredit()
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
}

@MainActor
final class MerchantViewModelTests: XCTestCase {
    private func make(_ api: MockBeneficiosAPI, expired: @escaping () -> Void = { XCTFail() }) -> MerchantViewModel {
        let vm = MerchantViewModel(api: api, onSessionExpired: expired)
        vm.walletIdInput = Fx.walletA.uuidString
        vm.amountInput = "25,50"
        return vm
    }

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
        vm.amountInput = "10.500"   // ambíguo
        XCTAssertFalse(vm.canSubmitPurchase)
        await vm.submitPurchase()
        XCTAssertNotNil(vm.purchaseError)
        vm.amountInput = "10"; vm.walletIdInput = "abc"
        await vm.submitPurchase()
        XCTAssertTrue(api.recordedPurchases.isEmpty)
    }

    func testSuccessAddsToSessionHistoryNewestFirstWithoutDuplicates() async {
        let api = MockBeneficiosAPI()
        api.enqueuePurchase(.success(Fx.purchase(1)))
        api.enqueuePurchase(.success(Fx.purchase(2)))
        api.enqueuePurchase(.success(Fx.purchase(2)))  // replay idempotente
        let vm = make(api)
        await vm.submitPurchase(); await vm.submitPurchase(); await vm.submitPurchase()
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
        XCTAssertTrue(ErrorMessageMapper.isRetryablePurchaseError(APIError.lockTimeout))
        XCTAssertTrue(ErrorMessageMapper.isRetryablePurchaseError(APIError.server(504)))
        XCTAssertFalse(ErrorMessageMapper.isRetryablePurchaseError(APIError.conflict("x")))
        XCTAssertFalse(ErrorMessageMapper.isRetryablePurchaseError(APIError.forbidden))
    }

    func testCategoryLabelAndLowercaseUUID() {
        XCTAssertEqual(CategoryLabel.text(for: "REFEICAO"), "Refeição")
        XCTAssertEqual(CategoryLabel.text(for: "ALIMENTACAO"), "Alimentação")
        XCTAssertEqual(CategoryLabel.text(for: "OUTRA"), "OUTRA")
        XCTAssertEqual(Fx.walletB.lowercasedString, "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee")
    }
}
