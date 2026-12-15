import SwiftUI
import BeneficiosCore

struct MerchantView: View {
    @Bindable var model: MerchantViewModel
    @State private var pendingReversal: Int64?
    @State private var confirmManual = false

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
                            Button("Estornar") { pendingReversal = item.lancamentoId }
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
                Button("Estornar") { confirmManual = true }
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
        .alert("Estornar compra?", isPresented: Binding(
            get: { pendingReversal != nil }, set: { if !$0 { pendingReversal = nil } })
        ) {
            Button("Cancelar", role: .cancel) { pendingReversal = nil }
            Button("Estornar", role: .destructive) {
                if let id = pendingReversal { Task { await model.reverseFromHistory(purchaseId: id) } }
                pendingReversal = nil
            }
        } message: {
            Text("O estorno devolve o valor total da compra #\(pendingReversal ?? 0) e não pode ser desfeito.")
        }
        .alert("Estornar compra?", isPresented: $confirmManual) {
            Button("Cancelar", role: .cancel) {}
            Button("Estornar", role: .destructive) { Task { await model.reverseManualId() } }
        } message: {
            Text("O estorno devolve o valor total da compra #\(model.manualReversalIdInput) e não pode ser desfeito.")
        }
    }
}

#Preview {
    NavigationStack { MerchantView(model: MerchantViewModel(api: MockBeneficiosAPI(), onSessionExpired: {})) }
}
