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
                    .accessibilityIdentifier("merchant.walletId")
                if let help = model.walletIdHelp {
                    Text(help).font(.footnote).foregroundStyle(.orange)
                        .accessibilityIdentifier("merchant.walletHelp")
                }
                TextField("Valor (ex.: 25,50)", text: $model.amountInput)
                    .keyboardType(.decimalPad)
                    .accessibilityLabel("Valor em reais")
                    .accessibilityIdentifier("merchant.amount")
                if let help = model.amountHelp {
                    Text(help).font(.footnote).foregroundStyle(.orange)
                        .accessibilityIdentifier("merchant.amountHelp")
                }
                Button {
                    dismissKeyboard()
                    Task { await model.submitPurchase() }
                } label: {
                    if model.isSubmittingPurchase { ProgressView().accessibilityLabel("Enviando compra") }
                    else { Text(model.canRetrySameKey ? "Tentar novamente" : "Cobrar") }
                }
                .disabled(!model.canSubmitPurchase)
                .accessibilityIdentifier("merchant.submit")
            }
            if let error = model.purchaseError {
                Section { ErrorBanner(message: error, identifier: "merchant.purchaseError") }
            }
            if let pending = model.lastPendingPurchase {
                Section("Aguardando confirmação") {
                    Text("Valor alto: o colaborador precisa informar o código de confirmação. Nenhum valor foi debitado.")
                    Text("Expira \(pending.expiraEm.formatted(date: .omitted, time: .shortened))")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .accessibilityIdentifier("merchant.pending")
            }
            if let receipt = model.lastPurchaseReceipt {
                Section("Compra registrada") {
                    VStack(alignment: .leading) {
                        Text("Lançamento \(receipt.lancamentoId)")
                        Text(Money.format(cents: receipt.valorCentavos))
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("merchant.receipt")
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
                                .accessibilityIdentifier("merchant.history.reversed.\(item.lancamentoId)")
                        } else {
                            Button("Estornar") {
                                reversalTarget = item.lancamentoId; reversalIsManual = false; showReversalAlert = true
                            }
                            .buttonStyle(.bordered)
                            .disabled(model.reversingPurchaseId != nil || model.isReversingManual)
                            .accessibilityLabel("Estornar compra \(item.lancamentoId)")
                            .accessibilityIdentifier("merchant.history.reverse.\(item.lancamentoId)")
                        }
                    }
                }
            }
            Section("Estornar por ID") {
                TextField("ID da compra", text: $model.manualReversalIdInput)
                    .keyboardType(.numberPad)
                    .accessibilityLabel("Identificador da compra")
                    .accessibilityIdentifier("merchant.manual.id")
                Button("Estornar por ID") {
                    dismissKeyboard()
                    reversalTarget = model.parsedManualReversalId ?? 0; reversalIsManual = true; showReversalAlert = true
                }
                    .disabled(model.parsedManualReversalId == nil || model.isReversingManual || model.reversingPurchaseId != nil)
                    .accessibilityIdentifier("merchant.manual.submit")
            }
            if let error = model.reversalError {
                Section { ErrorBanner(message: error, identifier: "merchant.reversalError") }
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
