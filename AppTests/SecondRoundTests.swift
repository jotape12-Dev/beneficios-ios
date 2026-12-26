import XCTest
import BeneficiosCore
@testable import BeneficiosApp

@MainActor
final class CreditReviewTests: XCTestCase {
    private let wallet = UUID()

    private func model(_ api: MockBeneficiosAPI) -> HRViewModel {
        let vm = HRViewModel(api: api, onSessionExpired: {})
        vm.walletIdInput = wallet.uuidString
        vm.amountInput = "50,00"
        return vm
    }

    private func receipt() -> CreditReceipt {
        CreditReceipt(lancamentoId: 1, carteiraId: wallet, valorCentavos: 5000)
    }

    func testFirstTapOnlyAsksForReviewAndCancelSendsNothing() async {
        let api = MockBeneficiosAPI()
        let vm = model(api)
        await vm.requestCredit()
        XCTAssertEqual(vm.review, HRViewModel.Credit(carteiraId: wallet, valorCentavos: 5000))
        XCTAssertTrue(api.recordedCredits.isEmpty)
        vm.cancelReview()
        XCTAssertNil(vm.review)
        XCTAssertTrue(api.recordedCredits.isEmpty)
    }

    func testConfirmSendsWhatWasReviewedEvenIfTheFieldsChanged() async {
        let api = MockBeneficiosAPI()
        api.enqueueCredit(.success(receipt()))
        let vm = model(api)
        await vm.requestCredit()
        let review = vm.review!
        vm.amountInput = "900,00"
        await vm.confirmReview(review)
        XCTAssertEqual(api.recordedCredits.map(\.valorCentavos), [5000])
        XCTAssertNil(vm.review)
    }

    /// Crédito não tem estorno: a mesma conferência vale um envio só, mesmo que o botão dispare duas vezes.
    func testConfirmingTheSameReviewTwiceSendsOnce() async {
        let api = MockBeneficiosAPI()
        api.enqueueCredit(.success(receipt()))
        api.enqueueCredit(.success(receipt()))
        let vm = model(api)
        await vm.requestCredit()
        let review = vm.review!
        await vm.confirmReview(review)
        await vm.confirmReview(review)
        XCTAssertEqual(api.recordedCredits.count, 1)
    }

    /// Resultado incerto: repetir vai direto, com a mesma chave. Outro crédito continua pedindo o aviso.
    func testRetryAfterUncertainResultKeepsTheKeyAndSkipsReview() async {
        let api = MockBeneficiosAPI()
        api.enqueueCredit(.failure(APIError.network))
        api.enqueueCredit(.success(receipt()))
        let vm = model(api)
        await vm.requestCredit()
        await vm.confirmReview(vm.review!)
        XCTAssertTrue(vm.isRetry)
        vm.amountInput = "60,00"
        await vm.requestCredit()
        XCTAssertNil(vm.review)
        XCTAssertNotNil(vm.warning)
        XCTAssertEqual(api.recordedCredits.count, 1)
        vm.cancelWarning()
        vm.amountInput = "50,00"
        await vm.requestCredit()
        XCTAssertNil(vm.review)
        XCTAssertEqual(api.recordedCredits.count, 2)
        XCTAssertEqual(Set(api.recordedCredits.map(\.idempotencyKey)).count, 1)
    }

    func testPendingNoticeCountsOnlyOpenPurchasesAndKeepsNoCode() {
        let notice = CollaboratorViewModel.PendingNotice(count: 2, expiresAt: Date())
        XCTAssertEqual(notice.title, "2 compras a confirmar")
        XCTAssertFalse(Mirror(reflecting: notice).children.contains { $0.label == "codigo" })
    }
}
