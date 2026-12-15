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
                if let help = model.walletIdHelp {
                    Text(help).font(.footnote).foregroundStyle(.orange)
                }
                TextField("Valor (ex.: 500,00)", text: $model.amountInput)
                    .keyboardType(.decimalPad)
                    .accessibilityLabel("Valor em reais")
                if let help = model.amountHelp {
                    Text(help).font(.footnote).foregroundStyle(.orange)
                }
                Button {
                    Task { await model.submitCredit() }
                } label: {
                    if model.isSubmitting { ProgressView().accessibilityLabel("Creditando") } else { Text("Creditar") }
                }
                .disabled(!model.canSubmit)
            }
            if let error = model.errorMessage {
                Section { ErrorBanner(message: error) }
            }
            if let receipt = model.lastReceipt {
                Section("Crédito realizado") {
                    Text("Lançamento \(receipt.lancamentoId)")
                    Text(Money.format(cents: receipt.valorCentavos))
                    Text(receipt.carteiraId.lowercasedString).font(.caption.monospaced())
                }
            }
        }
        .navigationTitle("RH")
    }
}

#Preview {
    NavigationStack { HRView(model: HRViewModel(api: MockBeneficiosAPI(), onSessionExpired: {})) }
}
