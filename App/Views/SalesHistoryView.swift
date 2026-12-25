import SwiftUI
import BeneficiosCore

struct SalesHistoryView: View {
    let merchant: MerchantViewModel
    let model: SalesHistoryViewModel
    @State private var showReversalAlert = false
    /// Mantido até o próximo toque (não zera durante a animação de fechar).
    @State private var target: Sale?

    var body: some View {
        List {
            if let error = merchant.reversalError {
                ErrorBanner(message: error, identifier: "sales.reversalError")
            }
            if let error = model.errorMessage {
                ErrorBanner(message: error, retryTitle: "Tentar novamente", identifier: "sales.error") {
                    Task { await model.loadFirst() }
                }
            } else if model.isLoading && model.items.isEmpty {
                ProgressView("Carregando vendas…").accessibilityIdentifier("sales.loading")
            } else if model.hasLoaded && model.items.isEmpty {
                ContentUnavailableView("Nenhuma venda registrada", systemImage: "cart",
                                       description: Text("As vendas concluídas aparecem aqui."))
                    .accessibilityIdentifier("sales.empty")
            }
            ForEach(model.items) { row($0) }
            if let error = model.loadMoreError {
                ErrorBanner(message: error, identifier: "sales.loadMoreError")
            }
            if model.hasMore {
                Button {
                    Task { await model.loadMore() }
                } label: {
                    if model.isLoadingMore { ProgressView().accessibilityLabel("Carregando mais") } else { Text("Carregar mais") }
                }
                .disabled(model.isLoading || model.isLoadingMore)
                .accessibilityIdentifier("sales.loadMore")
            }
        }
        .screenTitle("Histórico de vendas")
        .refreshable {
            await model.loadFirst()
            // A lista recarregada responde ao aviso de estorno não confirmado.
            if model.errorMessage == nil { merchant.clearReversalFeedback() }
        }
        // Reabrir a tela recarrega da página 0, para incluir vendas feitas no caixa.
        .task {
            merchant.clearReversalFeedback()
            await model.loadFirst()
        }
        .alert("Estornar venda?", isPresented: $showReversalAlert, presenting: target) { sale in
            Button("Cancelar", role: .cancel) {}
            Button("Estornar", role: .destructive) {
                Task { await merchant.reverseFromHistory(purchaseId: sale.id) }
            }
        } message: { sale in
            Text("O estorno devolve \(Money.format(cents: sale.valorCentavos)) da venda #\(String(sale.id)) e não pode ser desfeito.")
        }
    }

    private func row(_ sale: Sale) -> some View {
        AdaptiveRow {
            VStack(alignment: .leading, spacing: 2) {
                MoneyText(cents: sale.valorCentavos).font(.body.monospacedDigit())
                Text("#\(String(sale.id)) · \(DateFormatting.formatPtBR(sale.criadoEm))")
                    .font(.caption).foregroundStyle(.textSecondary)
                    .wrapsInRow()
                if sale.estornada {
                    Text(sale.estornadaEm.map { "Estornada em \(DateFormatting.formatPtBR($0))" } ?? "Estornada")
                        .font(.caption.weight(.semibold))
                        .accessibilityIdentifier("sales.reversed.\(sale.id)")
                }
            }
        } trailing: { _ in
            if merchant.reversingPurchaseId == sale.id {
                ProgressView().accessibilityLabel("Estornando")
            } else if !sale.estornada {
                Button("Estornar") { target = sale; showReversalAlert = true }
                    .buttonStyle(.bordered)
                    .disabled(merchant.isReversing)
                    .accessibilityLabel("Estornar venda \(String(sale.id)), \(Money.format(cents: sale.valorCentavos))")
                    .accessibilityIdentifier("sales.reverse.\(sale.id)")
            }
        }
    }
}

#Preview {
    let api = MockBeneficiosAPI()
    api.enqueueSales(.success(SalesPage(content: [
        Sale(lancamentoId: 2, valorCentavos: 2550, criadoEm: Date()),
        Sale(lancamentoId: 1, valorCentavos: 1000, criadoEm: Date(), estornada: true, estornadaEm: Date())
    ], number: 0, size: 20, totalElements: 2, totalPages: 1)))
    let merchant = MerchantViewModel(api: api, onSessionExpired: {})
    return NavigationStack { if let sales = merchant.sales { SalesHistoryView(merchant: merchant, model: sales) } }
}
