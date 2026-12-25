import SwiftUI
import BeneficiosCore

struct HRView: View {
    @Bindable var model: HRViewModel

    var body: some View {
        Form {
            Section {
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
                    if model.isSubmitting { ProgressView().accessibilityLabel("Creditando") }
                    else { Text(model.isRetry ? "Tentar novamente" : "Creditar") }
                }
                .disabled(!model.canSubmit)
                .accessibilityIdentifier("hr.submit")
            } header: {
                SectionTitle("Creditar carteira")
            }
            if let error = model.errorMessage {
                Section { ErrorBanner(message: error, identifier: "hr.error") }
            }
            if let receipt = model.lastReceipt {
                Section {
                    VStack(alignment: .leading) {
                        Text("Lançamento \(receipt.lancamentoId)")
                        MoneyText(cents: receipt.valorCentavos)
                        Text(receipt.carteiraId.lowercasedString).font(.caption.monospaced())
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("hr.receipt")
                } header: {
                    SectionTitle("Crédito realizado")
                }
            }
        }
        .screenTitle("RH")
        .alert("O crédito anterior pode ter sido feito", isPresented: Binding(
            get: { model.warning != nil }, set: { if !$0 { model.cancelWarning() } }
        ), presenting: model.warning) { warning in
            Button("Voltar ao anterior") { model.returnToPrevious(warning) }
            Button("Creditar mesmo assim", role: .destructive) { Task { await model.confirmWarning(warning) } }
            Button("Cancelar", role: .cancel) {}
        } message: { Text($0.message) }
    }
}

#Preview {
    NavigationStack { HRView(model: HRViewModel(api: MockBeneficiosAPI(), onSessionExpired: {})) }
}
