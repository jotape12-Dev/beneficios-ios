import XCTest
import BeneficiosCore
@testable import BeneficiosApp

@MainActor
final class SalesHistoryTests: XCTestCase {
    /// Segura as chamadas até `open()`; `waitUntilHeld` confirma que uma chamada chegou.
    private actor Gate {
        private var held: [CheckedContinuation<Void, Never>] = []
        private var isOpen = false
        func hold() async { if !isOpen { await withCheckedContinuation { held.append($0) } } }
        func open() { isOpen = true; held.forEach { $0.resume() }; held = [] }
        func waitUntilHeld() async { while held.isEmpty { await Task.yield() } }
    }

    private func page(_ ids: [Int64], number: Int = 0, totalPages: Int = 1, reversed: Set<Int64> = []) -> SalesPage {
        SalesPage(content: ids.map {
            Sale(lancamentoId: $0, valorCentavos: 1000, criadoEm: Fx.now, estornada: reversed.contains($0),
                 estornadaEm: reversed.contains($0) ? Fx.now : nil)
        }, number: number, size: 20, totalElements: Int64(ids.count), totalPages: totalPages)
    }

    private func make(_ api: MockBeneficiosAPI, expired: @escaping () -> Void = { XCTFail("sessão") })
        throws -> (MerchantViewModel, SalesHistoryViewModel) {
        let merchant = MerchantViewModel(api: api, onSessionExpired: expired)
        return (merchant, try XCTUnwrap(merchant.sales))
    }

    func testPagesDiscardRepeatedSalesAndStopAtTheEnd() async throws {
        let api = MockBeneficiosAPI()
        api.enqueueSales(.success(page([9, 8, 7], totalPages: 2)))
        api.enqueueSales(.success(page([8, 7, 6], number: 1, totalPages: 2)))
        let (_, sales) = try make(api)
        await sales.loadFirst()
        XCTAssertTrue(sales.hasMore)
        await sales.loadMore()
        XCTAssertEqual(sales.items.map(\.id), [9, 8, 7, 6])
        XCTAssertFalse(sales.hasMore)
        await sales.loadMore()
        XCTAssertEqual(api.recordedSales.map(\.page), [0, 1])
        XCTAssertEqual(api.recordedSales.map(\.size), [20, 20])
    }

    func testReloadRestartsFromPageZeroWithNewSales() async throws {
        let api = MockBeneficiosAPI()
        api.enqueueSales(.success(page([2, 1], totalPages: 2)))
        api.enqueueSales(.success(page([0], number: 1, totalPages: 2)))
        api.enqueueSales(.success(page([3, 2], totalPages: 2)))
        let (_, sales) = try make(api)
        await sales.loadFirst(); await sales.loadMore(); await sales.loadFirst()
        XCTAssertEqual(sales.items.map(\.id), [3, 2])
        XCTAssertEqual(api.recordedSales.map(\.page), [0, 1, 0])
        XCTAssertTrue(sales.hasMore)
    }

    func testReloadDiscardsPageStillInFlight() async throws {
        let api = MockBeneficiosAPI(), gate = Gate()
        api.enqueueSales(.success(page([2], totalPages: 2)))
        api.enqueueSales(.success(page([1], number: 1, totalPages: 2)))
        api.enqueueSales(.success(page([3], totalPages: 1)))
        let (_, sales) = try make(api)
        await sales.loadFirst()
        api.setSalesGate { await gate.hold() }
        let old = Task { await sales.loadMore() }
        await gate.waitUntilHeld()
        api.setSalesGate(nil)
        XCTAssertTrue(sales.isLoadingMore)
        await sales.loadFirst()
        XCTAssertFalse(sales.isLoadingMore, "a página antiga ainda em voo não pode prender o botão")
        await gate.open(); await old.value
        XCTAssertEqual(sales.items.map(\.id), [3])
        XCTAssertFalse(sales.isLoadingMore)
    }

    func testErrorsKeepTheListAndAllowRetry() async throws {
        let api = MockBeneficiosAPI()
        api.enqueueSales(.failure(APIError.network))
        api.enqueueSales(.success(page([2], totalPages: 2)))
        api.enqueueSales(.failure(APIError.server(500)))
        api.enqueueSales(.success(page([1], number: 1, totalPages: 2)))
        let (_, sales) = try make(api)
        await sales.loadFirst()
        XCTAssertNotNil(sales.errorMessage); XCTAssertFalse(sales.hasLoaded)
        await sales.loadFirst()
        XCTAssertNil(sales.errorMessage)
        await sales.loadMore()
        XCTAssertNotNil(sales.loadMoreError); XCTAssertEqual(sales.items.map(\.id), [2])
        await sales.loadMore()
        XCTAssertNil(sales.loadMoreError); XCTAssertEqual(sales.items.map(\.id), [2, 1])
    }

    func testServerWithoutTheRouteExplainsItself() async throws {
        let api = MockBeneficiosAPI()
        api.enqueueSales(.failure(APIError.notFound("")))
        let (_, sales) = try make(api)
        await sales.loadFirst()
        XCTAssertEqual(sales.errorMessage, "Este servidor ainda não oferece o histórico de vendas.")
    }

    func testReversalMarksHistoryAndSessionAndNeverRepeats() async throws {
        let api = MockBeneficiosAPI()
        api.enqueuePurchase(.success(Fx.purchase(5)))
        api.enqueueSales(.success(page([5, 4])))
        api.enqueueReverse(.success(Fx.reversal(estorno: 6, compra: 5)))
        let (merchant, sales) = try make(api)
        merchant.walletIdInput = Fx.walletA.uuidString; merchant.amountInput = "25,50"
        await merchant.submitPurchase()
        await sales.loadFirst()
        await merchant.reverseFromHistory(purchaseId: 5)
        await merchant.reverseFromHistory(purchaseId: 5)
        XCTAssertEqual(api.recordedReversals, [5])
        XCTAssertEqual(sales.items.map(\.estornada), [true, false])
        XCTAssertEqual(sales.items[0].estornadaEm, Fx.now)
        XCTAssertTrue(merchant.sessionHistory[0].estornada)
        XCTAssertNil(merchant.reversalError)
        merchant.manualReversalIdInput = "5"
        await merchant.reverseManualId()
        XCTAssertEqual(api.recordedReversals, [5])
        XCTAssertEqual(merchant.reversalError, "Esta compra já foi estornada.")
    }

    func testOnlyOneReversalInFlightAcrossTheWholeScreen() async throws {
        let api = MockBeneficiosAPI(), gate = Gate()
        api.enqueueSales(.success(page([5, 4])))
        api.enqueueReverse(.success(Fx.reversal(estorno: 6, compra: 5)))
        api.setReverseGate { await gate.hold() }
        let (merchant, sales) = try make(api)
        await sales.loadFirst()
        let first = Task { await merchant.reverseFromHistory(purchaseId: 5) }
        await gate.waitUntilHeld()
        api.setReverseGate(nil) // um envio indevido falha na hora, em vez de travar o teste
        XCTAssertTrue(merchant.isReversing)
        await merchant.reverseFromHistory(purchaseId: 5)
        await merchant.reverseFromHistory(purchaseId: 4)
        merchant.manualReversalIdInput = "4"
        await merchant.reverseManualId()
        await gate.open(); await first.value
        XCTAssertEqual(api.recordedReversals, [5])
        XCTAssertFalse(merchant.isReversing)
    }

    func testFailedReversalIsNotResentAndCanBeTriedAgainByHand() async throws {
        for error in [APIError.network, .server(500), .decoding] {
            let api = MockBeneficiosAPI()
            api.enqueueSales(.success(page([5])))
            api.enqueueReverse(.failure(error))
            api.enqueueReverse(.failure(APIError.conflict("")))
            let (merchant, sales) = try make(api)
            await sales.loadFirst()
            await merchant.reverseFromHistory(purchaseId: 5)
            XCTAssertEqual(api.recordedReversals, [5], "\(error)")
            XCTAssertFalse(sales.items[0].estornada)
            XCTAssertEqual(merchant.reversalError,
                           "Não foi possível confirmar o estorno. Atualize o histórico de vendas antes de tentar de novo.")
            // O primeiro envio tinha funcionado: o servidor responde 409 e a venda fica como estornada.
            await merchant.reverseFromHistory(purchaseId: 5)
            XCTAssertTrue(sales.items[0].estornada)
            XCTAssertNil(sales.items[0].estornadaEm)
        }
    }

    func testPageRequestedBeforeReversalDoesNotReopenTheSale() async throws {
        let api = MockBeneficiosAPI(), gate = Gate()
        api.enqueueSales(.success(page([5])))
        api.enqueueSales(.success(page([5])))
        api.enqueueReverse(.success(Fx.reversal(estorno: 6, compra: 5)))
        let (merchant, sales) = try make(api)
        await sales.loadFirst()
        api.setSalesGate { await gate.hold() }
        let reload = Task { await sales.loadFirst() }
        await gate.waitUntilHeld()
        await merchant.reverseFromHistory(purchaseId: 5)
        await gate.open(); await reload.value
        XCTAssertTrue(sales.items[0].estornada)
    }

    func testExpiredSessionAndLogoutClearTheHistory() async throws {
        let api = MockBeneficiosAPI()
        api.enqueueSales(.success(page([5])))
        api.enqueueSales(.failure(APIError.sessionExpired))
        var expired = 0
        let (merchant, sales) = try make(api, expired: { expired += 1 })
        await sales.loadFirst()
        XCTAssertFalse(sales.items.isEmpty)
        await sales.loadFirst()
        XCTAssertNotNil(merchant.sales) // mantém vivo o dono do histórico, como faz a tela
        XCTAssertEqual(expired, 1)
        XCTAssertTrue(sales.items.isEmpty)
        XCTAssertFalse(sales.hasLoaded)
    }

    func testRenewedSessionAsksForANewTapWithoutLoggingOut() async throws {
        let api = MockBeneficiosAPI()
        api.enqueueSales(.success(page([5])))
        api.enqueueReverse(.failure(APIError.reversalUnauthorized))
        let (merchant, sales) = try make(api)
        await sales.loadFirst()
        await merchant.reverseFromHistory(purchaseId: 5)
        XCTAssertEqual(api.recordedReversals, [5])
        XCTAssertFalse(sales.items[0].estornada)
        XCTAssertEqual(merchant.reversalError,
                       "O estorno não foi feito porque a sessão precisou ser renovada. Toque em Estornar de novo.")
    }

    func testOpeningHistoryClearsOldReversalMessage() async throws {
        let api = MockBeneficiosAPI()
        api.enqueueReverse(.failure(APIError.notFound("")))
        let (merchant, _) = try make(api)
        merchant.manualReversalIdInput = "9"
        await merchant.reverseManualId()
        XCTAssertNotNil(merchant.reversalError)
        merchant.clearReversalFeedback()
        XCTAssertNil(merchant.reversalError)
    }
}
