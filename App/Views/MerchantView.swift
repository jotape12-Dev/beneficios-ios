import SwiftUI
import BeneficiosCore

struct MerchantView: View {
    @Bindable var model: MerchantViewModel

    var body: some View {
        Form {
            Section("Nova compra") {
                TextField("ID da carteira (UUID)", text: $model.walletIdInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.body.monospaced())
                    .accessibilityLabel("Identificador da carteira")
                TextField("Valor (ex.: 25,50)", text: $model.amountInput)
                    .keyboardType(.decimalPad)
                    .accessibilityLabel("Valor em reais")
                Button {
                    Task { await model.submitPurchase() }
                } label: {
                    if model.isSubmittingPurchase { ProgressView() }
                    else { Text(model.canRetrySameKey ? "Tentar novamente" : "Cobrar") }
                }
                .disabled(!model.canSubmitPurchase)
            }
            if let error = model.purchaseError {
                Section { ErrorBanner(message: error) }
            }
            if let receipt = model.lastPurchaseReceipt {
                Section("Compra registrada") {
                    Text("Lançamento \(receipt.lancamentoId)")
                    Text(Money.format(cents: receipt.valorCentavos))
                }
            }
            Section("Compras desta sessão") {
                if model.sessionHistory.isEmpty {
                    Text("Nenhuma compra nesta sessão. O histórico é perdido ao sair.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(model.sessionHistory) { item in
                    HStack {
                        VStack(alignment: .leading) {
                            Text("#\(item.lancamentoId) · \(Money.format(cents: item.valorCentavos))")
                            Text(item.carteiraId.lowercasedString).font(.caption2.monospaced()).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if item.estornada {
                            Text("Estornada").foregroundStyle(.secondary)
                        } else {
                            Button("Estornar") {
                                Task { await model.reverseFromHistory(purchaseId: item.lancamentoId) }
                            }
                            .buttonStyle(.bordered)
                            .disabled(model.reversingPurchaseId != nil || model.isReversingManual)
                            .accessibilityLabel("Estornar compra \(item.lancamentoId)")
                        }
                    }
                }
            }
            Section("Estornar por ID") {
                TextField("ID da compra", text: $model.manualReversalIdInput)
                    .keyboardType(.numberPad)
                    .accessibilityLabel("Identificador da compra")
                Button("Estornar") { Task { await model.reverseManualId() } }
                    .disabled(model.parsedManualReversalId == nil || model.isReversingManual || model.reversingPurchaseId != nil)
            }
            if let error = model.reversalError {
                Section { ErrorBanner(message: error) }
            }
            if let r = model.lastReversalReceipt {
                Section("Estorno realizado") {
                    Text("Estorno \(r.estornoId) da compra \(r.compraId)")
                    Text(Money.format(cents: r.valorCentavos))
                }
            }
        }
        .navigationTitle("Estabelecimento")
    }
}
