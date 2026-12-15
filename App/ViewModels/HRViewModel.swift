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

    var canSubmit: Bool {
        !isSubmitting && parsedWalletId != nil && parsedAmountCents != nil
    }

    func submitCredit() async {
        guard !isSubmitting else { return }
        errorMessage = nil
        lastReceipt = nil

        guard let carteiraId = parsedWalletId else {
            errorMessage = "Informe um UUID de carteira válido."
            return
        }
        guard let valorCentavos = parsedAmountCents, valorCentavos > 0 else {
            errorMessage = "Informe um valor maior que zero (ex.: 500,00)."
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
            errorMessage = ErrorMessageMapper.message(for: error)
        }
    }
}
