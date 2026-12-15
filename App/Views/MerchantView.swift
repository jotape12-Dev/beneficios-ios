import SwiftUI
import BeneficiosCore

struct MerchantView: View {
    @Bindable var model: MerchantViewModel
    /// Um único alerta; o alvo é mantido até o próximo toque (não zera durante a animação de fechar).
    @State private var showReversalAlert = false
    @State private var reversalTarget: Int64 = 0
    @State private var reversalIsManual = false

    var body: some View {
        Form {
            Section("Nova compra") {
                TextField("ID da carteira (UUID)", text: $model.walletIdInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.body.monospaced())
                    .accessibilityLabel("Identificador da carteira")
                if let help = model.walletIdHelp {
                    Text(help).font(.footnote).foregroundStyle(.orange)
                }
                TextField("Valor (ex.: 25,50)", text: $model.amountInput)
                    .keyboardType(.decimalPad)
                    .accessibilityLabel("Valor em reais")
                if let help = model.amountHelp {
                    Text(help).font(.footnote).foregroundStyle(.orange)
                }
                Button {
                    Task { await model.submitPurchase() }
                } label: {
                    if model.isSubmittingPurchase { ProgressView().accessibilityLabel("Enviando compra") }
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
                                reversalTarget = item.lancamentoId; reversalIsManual = false; showReversalAlert = true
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
                Button("Estornar") {
                    reversalTarget = model.parsedManualReversalId ?? 0; reversalIsManual = true; showReversalAlert = true
                }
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
        .alert("Estornar compra?", isPresented: $showReversalAlert) {
            Button("Cancelar", role: .cancel) {}
            Button("Estornar", role: .destructive) {
                let id = reversalTarget
                if reversalIsManual { Task { await model.reverseManualId() } }
                else { Task { await model.reverseFromHistory(purchaseId: id) } }
            }
        } message: {
            Text("O estorno devolve o valor total da compra #\(reversalTarget) e não pode ser desfeito.")
        }
    }
}

#Preview {
    NavigationStack { MerchantView(model: MerchantViewModel(api: MockBeneficiosAPI(), onSessionExpired: {})) }
}
