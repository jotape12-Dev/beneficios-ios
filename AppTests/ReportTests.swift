import XCTest
import BeneficiosCore
@testable import BeneficiosApp

final class FakeReportsAPI: ReportsAPI, @unchecked Sendable {
    private let lock = NSLock()
    private var queue: [Result<ReportReceipt, Error>]
    private var _sent: [DeclineReport] = []
    init(_ queue: [Result<ReportReceipt, Error>] = []) { self.queue = queue }
    var sent: [DeclineReport] { lock.withLock { _sent } }
    func send(_ report: DeclineReport) async throws -> ReportReceipt {
        try lock.withLock { () -> Result<ReportReceipt, Error> in
            _sent.append(report)
            return queue.isEmpty ? .failure(ReportError.unavailable) : queue.removeFirst()
        }.get()
    }
}

@MainActor
final class ReportViewModelTests: XCTestCase {
    let receipt = ReportReceipt(requestId: "r1", deleteAfter: "2026-12-31")
    let text = "O caixa tentou duas vezes."

    func header(_ status: AttemptStatus = .declined, _ reason: AttemptReason? = .categoryMismatch,
                at: Date = Date()) -> AttemptDetailViewModel.Header {
        .init(attemptId: UUID(), status: status, reason: reason, amountCents: 1101, merchantId: AFx.merchant,
              occurredAt: at, walletCategory: "ALIMENTACAO", acceptedCategory: "REFEICAO")
    }

    func make(_ api: FakeReportsAPI, expired: @escaping () -> Void = {}) -> ReportViewModel {
        ReportViewModel(header: header(), api: api, onSessionExpired: expired)
    }

    func testNothingLeavesBeforeExplicitConfirmation() async {
        let api = FakeReportsAPI([.success(receipt)])
        let vm = make(api)
        XCTAssertEqual(vm.text, "", "sem texto pronto")
        await vm.confirm()
        vm.text = text
        await vm.confirm()
        XCTAssertEqual(vm.state, .editing)
        vm.review()
        guard case .reviewing(let report) = vm.state else { return XCTFail() }
        XCTAssertEqual(report.text, text)
        XCTAssertTrue(api.sent.isEmpty, "revisar não envia")
        await vm.confirm()
        XCTAssertEqual(api.sent, [report])
        XCTAssertEqual(vm.state, .sent(deleteAfter: "2026-12-31"))
        await vm.confirm()
        vm.review()
        XCTAssertEqual(api.sent.count, 1, "depois de enviado, nada reenvia")
    }

    func testEditingReturnsToTheText() {
        let vm = make(FakeReportsAPI())
        vm.text = text
        vm.review(); vm.edit()
        XCTAssertEqual(vm.state, .editing)
        XCTAssertEqual(vm.text, text)
    }

    func testInvalidTextStaysOnDevice() {
        let api = FakeReportsAPI()
        let vm = make(api)
        vm.text = "curto"
        vm.review()
        XCTAssertEqual(vm.errorMessage, "Escreva de 10 a 500 caracteres.")
        vm.text = "Minha senha: gatinho não passou"
        vm.review()
        XCTAssertEqual(vm.state, .editing)
        XCTAssertTrue(vm.errorMessage?.contains("senhas") == true)
        XCTAssertTrue(api.sent.isEmpty)
    }

    func testFailureKeepsReviewAndNeverResendsAlone() async {
        let api = FakeReportsAPI([.failure(ReportError.unknownOutcome), .failure(ReportError.alreadyReported)])
        let vm = make(api)
        vm.text = text
        vm.review()
        await vm.confirm()
        XCTAssertEqual(api.sent.count, 1)
        guard case .reviewing = vm.state else { return XCTFail() }
        XCTAssertTrue(vm.errorMessage?.contains("Não foi possível confirmar") == true)
        await vm.confirm()
        XCTAssertEqual(api.sent.count, 2)
        XCTAssertEqual(vm.state, .alreadyReported)
    }

    func testDefinitiveRefusalClosesTheReport() async {
        let off = "Este ambiente não recebe relatos."
        let api = FakeReportsAPI([.failure(ReportError.notAccepted(message: off))])
        let vm = make(api)
        vm.text = text
        vm.review()
        XCTAssertFalse(vm.isClosed)
        await vm.confirm()
        await vm.confirm()
        XCTAssertEqual(api.sent.count, 1, "o segundo toque não envia")
        XCTAssertTrue(vm.isClosed)
        XCTAssertEqual(vm.errorMessage, off)
        guard case .reviewing = vm.state else { return XCTFail("o texto continua na tela") }
    }

    func testRefusedTextCanBeRewrittenAndSent() async {
        let api = FakeReportsAPI([.failure(ReportError.refused(message: "Reescreva.")), .success(receipt)])
        let vm = make(api)
        vm.text = text
        vm.review()
        await vm.confirm()
        XCTAssertFalse(vm.isClosed)
        vm.edit(); vm.review()
        await vm.confirm()
        XCTAssertEqual(vm.state, .sent(deleteAfter: "2026-12-31"))
    }

    func testDeadSessionEndsIt() async {
        var expired = 0
        let vm = make(FakeReportsAPI([.failure(APIError.sessionExpired)]), expired: { expired += 1 })
        vm.text = text
        vm.review()
        await vm.confirm()
        XCTAssertEqual(expired, 1)
    }

    func testOnlyRecentCategoryDeclines() {
        let now = ISO8601DateFormatter().date(from: "2026-12-24T03:30:00Z")! // 00:30 em São Paulo
        func at(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }
        XCTAssertTrue(ReportViewModel.canReport(header(at: at("2026-12-24T03:10:00Z")), now: now))
        XCTAssertTrue(ReportViewModel.canReport(header(at: at("2026-12-22T03:00:00Z")), now: now))
        XCTAssertFalse(ReportViewModel.canReport(header(at: at("2026-12-22T02:59:00Z")), now: now))
        XCTAssertFalse(ReportViewModel.canReport(header(.approved, nil, at: now), now: now))
        XCTAssertFalse(ReportViewModel.canReport(header(.declined, .insufficientFunds, at: now), now: now))
    }

    func testEntryNeedsServiceAndFollowsTheAttemptInFocus() {
        func summary(_ reason: AttemptReason) -> AttemptSummary {
            AttemptSummary(attemptId: UUID(), status: .declined, reasonCode: reason, occurredAt: Date(), amountCents: 1101,
                           currency: "BRL", walletCategory: "ALIMENTACAO", acceptedCategory: "REFEICAO",
                           merchantId: AFx.merchant, version: 1)
        }
        let api = MockBeneficiosAPI()
        let with = AttemptsViewModel(api: api, diagnosis: nil, reports: FakeReportsAPI(), onSessionExpired: {})
        let detail = with.makeDetail(for: summary(.categoryMismatch))
        XCTAssertEqual(detail.makeReport?().header.attemptId, detail.summary.attemptId)
        XCTAssertNil(with.makeDetail(for: summary(.insufficientFunds)).makeReport)
        detail.switchFocus(to: UUID())
        XCTAssertNil(detail.makeReport, "outra tentativa em foco e ainda sem detalhe")
        let without = AttemptsViewModel(api: api, diagnosis: nil, onSessionExpired: {})
        XCTAssertNil(without.makeDetail(for: summary(.categoryMismatch)).makeReport)
    }

    func testDayFormat() { XCTAssertEqual(ReportText.day("2026-12-31"), "31/12/2026") }
}
