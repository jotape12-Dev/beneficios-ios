import SwiftUI
import BeneficiosCore

struct MerchantView: View {
    @Bindable var model: MerchantViewModel
    /// Um único alerta; o alvo é mantido até o próximo toque (não zera durante a animação de fechar).
    @State private var showReversalAlert = false
    @State private var reversalTarget: Int64 = 0
    @State private var reversalIsManual = false
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Com tamanhos de acessibilidade, o botão Colar não deixa espaço para o campo.
    private var walletLayout: AnyLayout {
        typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout())
    }

    var body: some View {
        Form {
            Section {
                walletLayout {
                    LabeledField("Carteira do cliente") {
                        TextField("00000000-0000-…", text: $model.walletIdInput)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.body.monospaced())
                            .accessibilityLabel("Identificador da carteira")
                            .accessibilityIdentifier("merchant.walletId")
                    }
                    PasteButton(payloadType: String.self) { strings in
                        if let text = strings.first { model.pasteWallet(text) }
                    }
                    .accessibilityLabel("Colar identificador da carteira")
                    .accessibilityIdentifier("merchant.pasteWallet")
                    // O texto do botão do sistema é branco: o azul claro do escuro não serve de fundo.
                    .tint(.actionFill)
                }
                if let id = model.walletIdToCheck {
                    WalletIdCheck(id: id, identifier: "merchant.walletFull")
                }
                if let help = model.walletIdHelp {
                    Text(help).font(.footnote).foregroundStyle(.textWarning)
                        .accessibilityIdentifier("merchant.walletHelp")
                }
                LabeledField("Valor (R$)") {
                    TextField("Ex.: 25,50", text: $model.amountInput)
                        .keyboardType(.decimalPad)
                        .minimumScaleFactor(MoneyText.minimumScale)
                        .accessibilityLabel("Valor em reais")
                        .accessibilityIdentifier("merchant.amount")
                }
                if let help = model.amountHelp {
                    Text(help).font(.footnote).foregroundStyle(.textWarning)
                        .accessibilityIdentifier("merchant.amountHelp")
                }
                PrimaryButton(title: model.canRetrySameKey ? "Tentar novamente" : "Cobrar", busyLabel: "Enviando compra",
                              isBusy: model.isSubmittingPurchase, isEnabled: model.canSubmitPurchase,
                              missing: FormHint.walletAndAmount(wallet: model.walletIdToCheck != nil,
                                                                amount: (Money.parse(model.amountInput) ?? 0) > 0),
                              identifier: "merchant.submit") {
                    dismissKeyboard()
                    Task { await model.submitPurchase() }
                }
            } header: {
                SectionTitle("Nova compra")
            }
            if let error = model.purchaseError {
                Section { ErrorBanner(message: error, identifier: "merchant.purchaseError") }
            }
            ForEach(model.pendingItems) { item in
                MerchantConfirmation(model: model, item: item)
            }
            if let receipt = model.lastPurchaseReceipt {
                Section {
                    VStack(alignment: .leading) {
                        Text("Lançamento \(receipt.lancamentoId)")
                        MoneyText(cents: receipt.valorCentavos)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("merchant.receipt")
                } header: {
                    SectionTitle("Compra registrada")
                }
            }
            if let sales = model.sales {
                Section {
                    NavigationLink {
                        SalesHistoryView(merchant: model, model: sales)
                    } label: {
                        Label("Histórico de vendas", systemImage: "clock.arrow.circlepath")
                    }
                    .accessibilityIdentifier("merchant.sales")
                }
            }
            Section {
                if model.sessionHistory.isEmpty {
                    Text("Nenhuma compra nesta sessão.")
                        .font(.footnote).foregroundStyle(.textSecondary)
                }
                ForEach(model.sessionHistory) { item in
                    AdaptiveRow {
                        VStack(alignment: .leading) {
                            MoneyText(cents: item.valorCentavos, prefix: "#\(item.lancamentoId) · ")
                            Text("Carteira \(AttemptText.shortId(item.carteiraId))").font(.caption).foregroundStyle(.textSecondary)
                                .wrapsInRow()
                        }
                    } trailing: { _ in
                        if item.estornada {
                            Text("Estornada").foregroundStyle(.textSecondary)
                                .accessibilityIdentifier("merchant.history.reversed.\(item.lancamentoId)")
                        } else {
                            Button("Estornar") {
                                reversalTarget = item.lancamentoId; reversalIsManual = false; showReversalAlert = true
                            }
                            .buttonStyle(.bordered)
                            .disabled(model.isReversing)
                            .accessibilityLabel("Estornar compra \(item.lancamentoId)")
                            .accessibilityIdentifier("merchant.history.reverse.\(item.lancamentoId)")
                        }
                    }
                }
            } header: {
                SectionTitle("Compras desta sessão")
            }
            Section {
                TextField("ID da compra", text: $model.manualReversalIdInput)
                    .keyboardType(.numberPad)
                    .accessibilityLabel("Identificador da compra")
                    .accessibilityIdentifier("merchant.manual.id")
                Button("Estornar por ID") {
                    dismissKeyboard()
                    reversalTarget = model.parsedManualReversalId ?? 0; reversalIsManual = true; showReversalAlert = true
                }
                    .disabled(model.parsedManualReversalId == nil || model.isReversing)
                    .accessibilityIdentifier("merchant.manual.submit")
            } header: {
                SectionTitle("Estornar por ID")
            }
            if let error = model.reversalError {
                Section { ErrorBanner(message: error, identifier: "merchant.reversalError") }
            }
            if let r = model.lastReversalReceipt {
                Section {
                    Text("Estorno \(r.estornoId) da compra \(r.compraId)")
                    MoneyText(cents: r.valorCentavos)
                } header: {
                    SectionTitle("Estorno realizado")
                }
            }
        }
        .screenTitle("Estabelecimento")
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

private struct MerchantConfirmation: View {
    let model: MerchantViewModel
    let item: MerchantViewModel.PendingItem
    @Environment(\.scenePhase) private var phase
    @State private var code = ""

    var body: some View {
        Section {
            MoneyText(cents: item.cents).font(.headline)
                .accessibilityIdentifier("merchant.pendingAmount")
            Text("Referência \(item.id.lowercasedString)").font(.footnote.monospaced())
            TimelineView(.periodic(from: .now, by: 1)) { tick in
                if tick.date >= item.purchase.expiraEm {
                    Text("Prazo encerrado. \(ErrorMessageMapper.checkStatement)")
                        .onAppear { code = "" }
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Peça ao colaborador que abra Minha carteira → Confirmações e confira o valor e a referência. Digite aqui o código informado.")
                        Text("Expira às \(item.purchase.expiraEm.formatted(date: .omitted, time: .standard))")
                            .foregroundStyle(.textSecondary)
                        SecureField("Código de 6 dígitos", text: $code)
                            .keyboardType(.numberPad)
                            .textFieldStyle(.roundedBorder)
                            .accessibilityIdentifier("merchant.code")
                        if let error = item.error {
                            Text(error).foregroundStyle(.textNegative).accessibilityIdentifier("merchant.confirmError")
                        }
                        Button("Confirmar compra") {
                            let input = code
                            code = ""
                            dismissKeyboard()
                            Task { await model.confirm(id: item.id, code: input) }
                        }
                        .filledButton()
                        .disabled(!MerchantViewModel.validCode(code) || model.isSubmittingPurchase)
                        .accessibilityIdentifier("merchant.confirm")
                    }
                }
            }
        } header: {
            SectionTitle("Aguardando confirmação")
        }
        .onChange(of: phase) { _, value in if value != .active { code = "" } }
    }
}
