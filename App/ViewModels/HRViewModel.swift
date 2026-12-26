import Foundation
import Observation
import BeneficiosCore

@MainActor
@Observable
final class HRViewModel {
    struct Credit: Equatable, Identifiable {
        var id: String { "\(carteiraId.lowercasedString)-\(valorCentavos)" }
        let carteiraId: UUID
        let valorCentavos: Int64

        /// O campo corta o identificador, e carteiras podem diferir só no fim.
        var text: String {
            "\(Money.format(cents: valorCentavos)) na carteira de final \(carteiraId.lowercasedString.suffix(8))"
        }
    }

    /// Pedido de confirmação: há crédito sem resultado conhecido e o RH quer enviar outro.
    struct Warning: Equatable {
        let new: Credit
        let previous: Credit
        let message: String
    }

    private let api: any BeneficiosAPI
    /// Créditos sem resultado conhecido, na ordem de envio, cada um com sua chave. Só na memória desta sessão.
    private var uncertain: [(credit: Credit, key: String)] = []
    private(set) var warning: Warning?
    /// Crédito que espera a conferência do RH. Nada foi enviado.
    private(set) var review: Credit?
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

    /// O crédito preenchido já foi enviado e não se sabe se entrou: o próximo toque o repete com a mesma chave.
    var isRetry: Bool {
        guard let carteiraId = parsedWalletId, let valorCentavos = parsedAmountCents else { return false }
        return key(for: Credit(carteiraId: carteiraId, valorCentavos: valorCentavos)) != nil
    }

    private func key(for credit: Credit) -> String? { uncertain.first { $0.credit == credit }?.key }

    var canSubmit: Bool {
        !isSubmitting && parsedWalletId != nil && parsedAmountCents != nil
    }

    /// Toque no botão. Um crédito novo passa antes pela conferência. O resto segue direto para `submitCredit()`:
    /// repetir um incerto usa a mesma chave, outro crédito com um incerto já abre o aviso, e campo inválido mostra o erro.
    func requestCredit() async {
        guard !isSubmitting else { return }
        guard let carteiraId = parsedWalletId, let valorCentavos = parsedAmountCents, valorCentavos > 0,
              uncertain.isEmpty else {
            await submitCredit()
            return
        }
        review = Credit(carteiraId: carteiraId, valorCentavos: valorCentavos)
    }

    /// Envia o que a conferência mostrou, não o que estiver nos campos. Cada conferência vale um envio só.
    func confirmReview(_ confirmed: Credit) async {
        guard review == confirmed else { return }
        review = nil
        guard !isSubmitting else { return }
        await send(confirmed)
    }

    func cancelReview() { review = nil }

    /// Repetir um crédito incerto é seguro. Enviar outro não: o anterior pode ter entrado e não há estorno.
    /// Nesse caso nada é enviado até `confirmWarning()`.
    func submitCredit() async {
        guard !isSubmitting else { return }
        warning = nil

        guard let carteiraId = parsedWalletId else {
            fail(AmountInput.walletHelp)
            return
        }
        guard let valorCentavos = parsedAmountCents, valorCentavos > 0 else {
            fail(AmountInput.help(for: amountInput) ?? AmountInput.formatHelp)
            return
        }

        let credit = Credit(carteiraId: carteiraId, valorCentavos: valorCentavos)
        if key(for: credit) == nil, let previous = uncertain.last?.credit {
            warning = Warning(new: credit, previous: previous, message: ErrorMessageMapper.anotherCredit(
                previous: uncertain.map(\.credit.text), new: credit.text))
            return
        }
        await send(credit)
    }

    /// O RH leu o aviso e quer o novo crédito mesmo assim. Envia o que o aviso mostrou.
    func confirmWarning(_ confirmed: Warning) async {
        warning = nil
        guard !isSubmitting else { return }
        await send(confirmed.new)
    }

    /// Volta ao crédito incerto, sem enviar: repeti-lo é o que permite saber se ele entrou.
    func returnToPrevious(_ dismissed: Warning) {
        warning = nil
        walletIdInput = dismissed.previous.carteiraId.lowercasedString
        amountInput = Money.format(cents: dismissed.previous.valorCentavos).replacingOccurrences(of: "R$ ", with: "")
    }

    func cancelWarning() { warning = nil }

    private func fail(_ message: String) {
        lastReceipt = nil
        errorMessage = message
    }

    private func send(_ credit: Credit) async {
        errorMessage = nil
        lastReceipt = nil
        isSubmitting = true
        defer { isSubmitting = false }

        let key = key(for: credit) ?? UUID().lowercasedString
        if self.key(for: credit) == nil { uncertain.append((credit, key)) }
        do {
            lastReceipt = try await api.credit(
                carteiraId: credit.carteiraId,
                valorCentavos: credit.valorCentavos,
                idempotencyKey: key
            )
            uncertain.removeAll { $0.credit == credit }
            amountInput = ""
            // Outro crédito pode continuar sem resposta: o sucesso deste não o esconde.
            errorMessage = uncertain.last.map { ErrorMessageMapper.uncertainCredit($0.credit.text) }
        } catch {
            if ErrorMessageMapper.isSessionExpired(error) { onSessionExpired(); return }
            if ErrorMessageMapper.isUncertain(error) {
                errorMessage = ErrorMessageMapper.uncertainCredit(credit.text)
            } else {
                uncertain.removeAll { $0.credit == credit }
                errorMessage = ErrorMessageMapper.message(for: error, context: .credit)
            }
        }
    }
}
