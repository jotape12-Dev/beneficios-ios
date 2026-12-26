import SwiftUI
import BeneficiosCore

struct HRView: View {
    @Bindable var model: HRViewModel

    var body: some View {
        Form {
            Section {
                LabeledField("Carteira do colaborador") {
                    TextField("00000000-0000-…", text: $model.walletIdInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.body.monospaced())
                        .accessibilityLabel("Identificador da carteira")
                        .accessibilityIdentifier("hr.walletId")
                }
                if let id = model.walletIdToCheck {
                    WalletIdCheck(id: id, identifier: "hr.walletFull")
                }
                if let help = model.walletIdHelp {
                    Text(help).font(.footnote).foregroundStyle(.textWarning)
                        .accessibilityIdentifier("hr.walletHelp")
                }
                LabeledField("Valor (R$)") {
                    TextField("Ex.: 500,00", text: $model.amountInput)
                        .keyboardType(.decimalPad)
                        .minimumScaleFactor(MoneyText.minimumScale)
                        .accessibilityLabel("Valor em reais")
                        .accessibilityIdentifier("hr.amount")
                }
                if let help = model.amountHelp {
                    Text(help).font(.footnote).foregroundStyle(.textWarning)
                        .accessibilityIdentifier("hr.amountHelp")
                }
                PrimaryButton(title: model.isRetry ? "Tentar novamente" : "Revisar crédito", busyLabel: "Creditando",
                              isBusy: model.isSubmitting, isEnabled: model.canSubmit,
                              missing: FormHint.walletAndAmount(wallet: model.parsedWalletId != nil,
                                                                amount: (model.parsedAmountCents ?? 0) > 0),
                              identifier: "hr.submit") {
                    dismissKeyboard()
                    Task { await model.requestCredit() }
                }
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
        // Antes de mover dinheiro: valor e carteira inteiros, fora do campo que corta o final.
        // Folha, e não alerta: o alerta mostra os dois em letra pequena e deixa o botão de trás aparecer por baixo.
        .sheet(item: Binding(get: { model.review }, set: { if $0 == nil { model.cancelReview() } })) { review in
            CreditReview(review: review) {
                Task { await model.confirmReview(review) }
            } cancel: {
                model.cancelReview()
            }
        }
        .alert("O crédito anterior pode ter sido feito", isPresented: Binding(
            get: { model.warning != nil }, set: { if !$0 { model.cancelWarning() } }
        ), presenting: model.warning) { warning in
            Button("Voltar ao anterior") { model.returnToPrevious(warning) }
            Button("Creditar mesmo assim", role: .destructive) { Task { await model.confirmWarning(warning) } }
            Button("Cancelar", role: .cancel) {}
        } message: { Text($0.message) }
    }
}

/// O que será creditado. Fechar a folha, de qualquer jeito, não envia nada.
private struct CreditReview: View {
    let review: HRViewModel.Credit
    let confirm: () -> Void
    let cancel: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Valor").font(.subheadline).foregroundStyle(.textSecondary)
                        MoneyText(cents: review.valorCentavos).font(.largeTitle.bold().monospacedDigit())
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("hr.review.amount")
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Carteira").font(.subheadline).foregroundStyle(.textSecondary)
                        Text(review.carteiraId.lowercasedString).font(.body.monospaced())
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("hr.review.wallet")
                } footer: {
                    Text("Confira com o colaborador. Crédito não tem estorno.").foregroundStyle(.textSecondary)
                }
                Section {
                    Button(action: confirm) {
                        Text("Creditar \(Money.format(cents: review.valorCentavos))").frame(maxWidth: .infinity)
                    }
                    .filledButton()
                    .controlSize(.large)
                    .accessibilityIdentifier("hr.review.confirm")
                }
            }
            .navigationTitle("Conferir crédito")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar", action: cancel).accessibilityIdentifier("hr.review.cancel")
                }
            }
        }
    }
}

#Preview {
    NavigationStack { HRView(model: HRViewModel(api: MockBeneficiosAPI(), onSessionExpired: {})) }
}
