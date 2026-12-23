import Foundation
import Observation
import BeneficiosCore

@MainActor
@Observable
final class HRViewModel {
    private let api: any BeneficiosAPI
    private let onSessionExpired: () -> Void

    var walletIdInput: String = ""
    var amountInput: String = ""
    private(set) var isSubmitting: Bool = false
    private(set) var errorMessage: String?
    private(set) var lastReceipt: CreditReceipt?

    init(
        api: any BeneficiosAPI,
        onSessionExpired: @escaping () -> Void
    ) {
        self.api = api
        self.onSessionExpired = onSessionExpired
    }

    var parsedWalletId: UUID? {
        UUID(uuidString: walletIdInput.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    var parsedAmountCents: Int64? {
        Money.parse(amountInput)
    }

    /// Identificador completo, para conferir antes de creditar (o campo corta o final).
    var walletIdToCheck: String? { parsedWalletId?.lowercasedString }

    /// Explica o botão desabilitado quando o identificador digitado não é um UUID.
    var walletIdHelp: String? {
        let t = walletIdInput.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty || parsedWalletId != nil ? nil : AmountInput.walletHelp
    }

    var amountHelp: String? { AmountInput.help(for: amountInput) }

    var canSubmit: Bool {
        !isSubmitting && parsedWalletId != nil && parsedAmountCents != nil
    }

    func submitCredit() async {
        guard !isSubmitting else { return }
        errorMessage = nil
        lastReceipt = nil

        guard let carteiraId = parsedWalletId else {
            errorMessage = AmountInput.walletHelp
            return
        }
        guard let valorCentavos = parsedAmountCents, valorCentavos > 0 else {
            errorMessage = AmountInput.help(for: amountInput) ?? AmountInput.formatHelp
            return
        }

        isSubmitting = true
        defer { isSubmitting = false }

        do {
            let receipt = try await api.credit(
                carteiraId: carteiraId,
                valorCentavos: valorCentavos
            )
            lastReceipt = receipt
            amountInput = ""
        } catch {
            if ErrorMessageMapper.isSessionExpired(error) { onSessionExpired(); return }
            errorMessage = ErrorMessageMapper.message(for: error, context: .credit)
        }
    }
}
