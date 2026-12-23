import Foundation
import Observation
import BeneficiosCore

struct SessionPurchaseItem: Identifiable, Equatable {
    let lancamentoId: Int64
    let carteiraId: UUID
    let valorCentavos: Int64
    var estornada: Bool

    var id: Int64 { lancamentoId }
}

@MainActor
@Observable
final class MerchantViewModel {
    private let api: any BeneficiosAPI
    private let purchaseAttempt: PurchaseAttempt
    private let onSessionExpired: () -> Void

    private var invalidPaste = false
    var walletIdInput: String = "" {
        didSet { invalidPaste = false }
    }
    var amountInput: String = ""
    private(set) var isSubmittingPurchase: Bool = false
    private(set) var purchaseError: String?
    private(set) var canRetrySameKey: Bool = false
    private(set) var lastPurchaseReceipt: PurchaseReceipt?
    /// 202: compra aguardando OTP do colaborador. NÃO houve débito; não entra no histórico de estorno.
    struct PendingItem: Identifiable {
        let purchase: PendingPurchase
        let cents: Int64
        var id: UUID { purchase.compraPendenteId }
        var error: String?
    }

    private(set) var pendingItems: [PendingItem] = []
    var lastPendingPurchase: PendingPurchase? { pendingItems.first?.purchase }
    private var generation = 0

    /// Histórico do servidor (nil se a API não o oferece).
    private(set) var sales: SalesHistoryViewModel?
    private(set) var sessionHistory: [SessionPurchaseItem] = []

    var manualReversalIdInput: String = ""
    private(set) var reversingPurchaseId: Int64?
    private(set) var isReversingManual: Bool = false
    private(set) var reversalError: String?
    private(set) var lastReversalReceipt: ReversalReceipt?

    init(
        api: any BeneficiosAPI,
        purchaseAttempt: PurchaseAttempt = PurchaseAttempt(),
        onSessionExpired: @escaping () -> Void
    ) {
        self.api = api
        self.purchaseAttempt = purchaseAttempt
        self.onSessionExpired = onSessionExpired
        sales = (api as? any SalesAPI).map {
            SalesHistoryViewModel(api: $0) { [weak self] in self?.handleExpired() }
        }
    }

    var isReversing: Bool { reversingPurchaseId != nil || isReversingManual }

    /// A mensagem de um estorno anterior não deve aparecer ao abrir o histórico.
    func clearReversalFeedback() {
        guard !isReversing else { return }
        reversalError = nil
        lastReversalReceipt = nil
    }

    var parsedWalletId: UUID? {
        UUID(uuidString: walletIdInput.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// O campo corta o identificador, e carteiras podem diferir só no fim: a tela mostra o valor inteiro à parte.
    var walletIdToCheck: String? { parsedWalletId?.lowercasedString }

    func pasteWallet(_ text: String) {
        let id = UUID(uuidString: text.trimmingCharacters(in: .whitespacesAndNewlines))
        // Uma colagem inválida não pode deixar a carteira anterior pronta para cobrança.
        walletIdInput = id?.lowercasedString ?? ""
        invalidPaste = id == nil
    }

    var parsedAmountCents: Int64? {
        Money.parse(amountInput)
    }

    /// Explica o botão desabilitado quando o identificador digitado não é um UUID.
    var walletIdHelp: String? {
        if invalidPaste { return AmountInput.walletHelp }
        let t = walletIdInput.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty || parsedWalletId != nil ? nil : AmountInput.walletHelp
    }

    var amountHelp: String? { AmountInput.help(for: amountInput) }

    var canSubmitPurchase: Bool {
        !isSubmittingPurchase && parsedWalletId != nil && parsedAmountCents != nil
    }

    var parsedManualReversalId: Int64? {
        let trimmed = manualReversalIdInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Int64(trimmed), value > 0 else { return nil }
        return value
    }

    /// Logout / 401 (P18): descarta a tentativa e a chave de idempotência pendentes.
    func resetPurchaseAttempt() {
        generation += 1
        pendingItems.removeAll()
        sales?.reset()
        purchaseAttempt.reset()
        canRetrySameKey = false
    }

    private func handleExpired() {
        resetPurchaseAttempt()
        onSessionExpired()
    }

    func submitPurchase() async {
        // A8a (camada de UI): duplo toque enquanto há requisição em voo é ignorado.
        guard !isSubmittingPurchase else { return }
        purchaseError = nil
        canRetrySameKey = false
        lastPurchaseReceipt = nil
        pendingItems.removeAll { $0.purchase.expiraEm <= Date() }

        guard let carteiraId = parsedWalletId else {
            purchaseError = AmountInput.walletHelp
            return
        }
        guard let valorCentavos = parsedAmountCents, valorCentavos > 0 else {
            purchaseError = AmountInput.help(for: amountInput) ?? AmountInput.formatHelp
            return
        }

        isSubmittingPurchase = true
        defer { isSubmittingPurchase = false }

        do {
            let result = try await purchaseAttempt.submit(
                carteiraId: carteiraId,
                valorCentavos: valorCentavos,
                using: api
            )
            guard case .approved(let receipt) = result else {
                if let pending = result.pending {
                    pendingItems.insert(PendingItem(purchase: pending, cents: valorCentavos), at: 0)
                }
                amountInput = ""
                return
            }
            amountInput = ""
            record(receipt)
        } catch {
            // N2: alreadyInFlight e superseded (geração antiga) são no-op: sem mensagem e sem reset.
            if error is PurchaseAttemptError { return }
            if ErrorMessageMapper.isSessionExpired(error) { handleExpired(); return }
            canRetrySameKey = ErrorMessageMapper.isRetryablePurchaseError(error)
            purchaseError = ErrorMessageMapper.message(for: error, context: .purchase)
        }
    }

    private func record(_ receipt: PurchaseReceipt) {
        lastPurchaseReceipt = receipt
        if !sessionHistory.contains(where: { $0.lancamentoId == receipt.lancamentoId }) {
            sessionHistory.insert(
                SessionPurchaseItem(
                    lancamentoId: receipt.lancamentoId,
                    carteiraId: receipt.carteiraId,
                    valorCentavos: receipt.valorCentavos,
                    estornada: false
                ),
                at: 0
            )
        }
    }

    static func validCode(_ code: String) -> Bool {
        code.utf8.count == 6 && code.utf8.allSatisfy { (48...57).contains($0) }
    }

    func confirm(id: UUID, code: String) async {
        guard !isSubmittingPurchase, Self.validCode(code),
              let index = pendingItems.firstIndex(where: { $0.id == id }),
              let confirmations = api as? any PurchaseConfirmationAPI else { return }
        guard pendingItems[index].purchase.expiraEm > Date() else {
            pendingItems.remove(at: index)
            purchaseError = ErrorMessageMapper.message(for: APIError.confirmationExpired)
            return
        }
        let current = generation
        isSubmittingPurchase = true
        defer { isSubmittingPurchase = false }
        pendingItems[index].error = nil
        purchaseError = nil
        lastPurchaseReceipt = nil
        do {
            let receipt = try await confirmations.confirmPurchase(pendingId: id, code: code)
            guard generation == current else { return }
            pendingItems.remove(at: index)
            record(receipt)
        } catch {
            guard generation == current else { return }
            if ErrorMessageMapper.isSessionExpired(error) { handleExpired(); return }
            switch error as? APIError {
            case .confirmationExpired, .confirmationExhausted, .notFound:
                pendingItems.remove(at: index)
                purchaseError = ErrorMessageMapper.message(for: error)
            case .unprocessable:
                pendingItems[index].error = "Saldo insuficiente. A compra continua pendente."
            case .network, .server, .decoding:
                pendingItems[index].error = "Resultado incerto. \(ErrorMessageMapper.checkStatement)"
            default:
                pendingItems[index].error = ErrorMessageMapper.message(for: error)
            }
        }
    }

    func reverseFromHistory(purchaseId: Int64) async {
        // Um segundo toque que chegue depois do primeiro estorno também não envia nada.
        guard !isReversing, !isReversed(purchaseId) else { return }

        reversalError = nil
        lastReversalReceipt = nil
        reversingPurchaseId = purchaseId
        defer { reversingPurchaseId = nil }

        await executeReversal(purchaseId: purchaseId)
    }

    func reverseManualId() async {
        guard !isReversing else { return }
        reversalError = nil
        lastReversalReceipt = nil

        guard let purchaseId = parsedManualReversalId else {
            reversalError = "Informe um ID numérico válido de compra."
            return
        }
        guard !isReversed(purchaseId) else {
            reversalError = ErrorMessageMapper.message(for: APIError.conflict(""), context: .reversal)
            return
        }

        isReversingManual = true
        defer { isReversingManual = false }

        await executeReversal(purchaseId: purchaseId)
        if lastReversalReceipt != nil {
            manualReversalIdInput = ""
        }
    }

    private func isReversed(_ id: Int64) -> Bool {
        sales?.isReversed(id) == true || sessionHistory.contains { $0.lancamentoId == id && $0.estornada }
    }

    private func markReversed(_ id: Int64, at date: Date?) {
        sales?.markReversed(id, at: date)
        if let index = sessionHistory.firstIndex(where: { $0.lancamentoId == id }) {
            sessionHistory[index].estornada = true
        }
    }

    private func executeReversal(purchaseId: Int64) async {
        do {
            let receipt = try await api.reverse(compraId: purchaseId)
            lastReversalReceipt = receipt
            markReversed(receipt.compraId, at: receipt.criadoEm)
        } catch {
            if ErrorMessageMapper.isSessionExpired(error) { handleExpired(); return }
            if case APIError.conflict = error { markReversed(purchaseId, at: nil) }
            reversalError = ErrorMessageMapper.message(for: error, context: .reversal)
        }
    }
}
