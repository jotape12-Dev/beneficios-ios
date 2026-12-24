import SwiftUI
import BeneficiosCore

struct HRView: View {
    @Bindable var model: HRViewModel

    var body: some View {
        Form {
            Section("Creditar carteira") {
                TextField("ID da carteira (UUID)", text: $model.walletIdInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.body.monospaced())
                    .accessibilityLabel("Identificador da carteira")
                    .accessibilityIdentifier("hr.walletId")
                if let id = model.walletIdToCheck {
                    WalletIdCheck(id: id, identifier: "hr.walletFull")
                }
                if let help = model.walletIdHelp {
                    Text(help).font(.footnote).foregroundStyle(.textWarning)
                        .accessibilityIdentifier("hr.walletHelp")
                }
                TextField("Valor (ex.: 500,00)", text: $model.amountInput)
                    .keyboardType(.decimalPad)
                    .minimumScaleFactor(MoneyText.minimumScale)
                    .accessibilityLabel("Valor em reais")
                    .accessibilityIdentifier("hr.amount")
                if let help = model.amountHelp {
                    Text(help).font(.footnote).foregroundStyle(.textWarning)
                        .accessibilityIdentifier("hr.amountHelp")
                }
                Button {
                    dismissKeyboard()
                    Task { await model.submitCredit() }
                } label: {
                    if model.isSubmitting { ProgressView().accessibilityLabel("Creditando") } else { Text("Creditar") }
                }
                .disabled(!model.canSubmit)
                .accessibilityIdentifier("hr.submit")
            }
            if let error = model.errorMessage {
                Section { ErrorBanner(message: error, identifier: "hr.error") }
            }
            if let receipt = model.lastReceipt {
                Section("Crédito realizado") {
                    VStack(alignment: .leading) {
                        Text("Lançamento \(receipt.lancamentoId)")
                        MoneyText(cents: receipt.valorCentavos)
                        Text(receipt.carteiraId.lowercasedString).font(.caption.monospaced())
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("hr.receipt")
                }
            }
        }
        .screenTitle("RH")
    }
}

#Preview {
    NavigationStack { HRView(model: HRViewModel(api: MockBeneficiosAPI(), onSessionExpired: {})) }
}
