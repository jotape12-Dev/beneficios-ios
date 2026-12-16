import SwiftUI
import BeneficiosCore

struct CollaboratorView: View {
    @Bindable var model: CollaboratorViewModel
    var attempts: AttemptsViewModel?

    var body: some View {
        List {
            if let attempts {
                Section {
                    NavigationLink {
                        AttemptsListView(model: attempts)
                    } label: {
                        Label("Tentativas recentes", systemImage: "list.bullet.rectangle")
                    }
                    .accessibilityHint("Compras aprovadas, recusadas e pendentes, independente do extrato")
                    .accessibilityIdentifier("collaborator.attempts")
                }
            }
            Section("Saldos") {
                if model.isLoadingBalances && model.balances.isEmpty {
                    ProgressView("Carregando saldos…")
                } else if let error = model.balancesError {
                    ErrorBanner(message: error, retryTitle: "Tentar novamente", identifier: "collaborator.balancesError") {
                        Task { await model.loadBalances() }
                    }
                } else if model.balances.isEmpty {
                    Text("Nenhuma carteira encontrada.").foregroundStyle(.secondary)
                }
                ForEach(model.balances) { wallet in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(CategoryLabel.text(for: wallet.categoria)).font(.headline)
                            .accessibilityIdentifier("collaborator.wallet.\(wallet.categoria)")
                        Text(Money.format(cents: wallet.saldoCentavos)).font(.title2.bold())
                            .accessibilityLabel("Saldo \(Money.format(cents: wallet.saldoCentavos))")
                            .accessibilityIdentifier("collaborator.balance.\(wallet.categoria)")
                        HStack {
                            Text(wallet.carteiraId.lowercasedString)
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                                .accessibilityIdentifier("collaborator.walletId.\(wallet.categoria)")
                            Spacer()
                            Button {
                                model.copyWalletId(wallet.carteiraId)
                            } label: {
                                Image(systemName: model.copiedWalletId == wallet.carteiraId ? "checkmark" : "doc.on.doc")
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Copiar identificador da carteira \(CategoryLabel.text(for: wallet.categoria))")
                            .accessibilityIdentifier("collaborator.copy.\(wallet.categoria)")
                        }
                    }
                }
            }
            Section("Extrato") {
                if model.isLoadingStatement && model.entries.isEmpty {
                    ProgressView("Carregando extrato…")
                } else if let error = model.statementError {
                    ErrorBanner(message: error, retryTitle: "Tentar novamente", identifier: "collaborator.statementError") {
                        Task { await model.loadStatementFirstPage() }
                    }
                } else if model.entries.isEmpty {
                    Text("Sem movimentações.").foregroundStyle(.secondary)
                }
                ForEach(model.entries) { entry in
                    StatementRow(entry: entry)
                        .accessibilityIdentifier("collaborator.statement.\(entry.id)")
                }
                if let error = model.loadMoreError {
                    ErrorBanner(message: error, retryTitle: "Tentar novamente", identifier: "collaborator.loadMoreError") {
                        Task { await model.loadNextPage() }
                    }
                }
                if model.hasMorePages {
                    Button {
                        Task { await model.loadNextPage() }
                    } label: {
                        if model.isLoadingMore { ProgressView().accessibilityLabel("Carregando mais") } else { Text("Carregar mais") }
                    }
                    .disabled(model.isLoadingMore)
                    .accessibilityIdentifier("collaborator.loadMore")
                }
            }
        }
        .navigationTitle("Minha carteira")
        .refreshable { await model.loadInitial() }
        .task { await model.loadInitial() }
    }
}

struct StatementRow: View {
    let entry: StatementEntry

    private var title: String {
        switch entry.tipo {
        case .credito: return "Crédito"
        case .debito: return "Compra"
        case .estorno: return "Estorno"
        }
    }
    private var sign: String { entry.tipo == .debito ? "−" : "+" }

    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(title).font(.body)
                Text(DateFormatting.formatPtBR(entry.criadoEm)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text("\(sign) \(Money.format(cents: entry.valorCentavos))")
                .foregroundStyle(entry.tipo == .debito ? Color.red : Color.green)
        }
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    let api = MockBeneficiosAPI()
    let wallet = WalletBalance(carteiraId: UUID(), categoria: "REFEICAO", saldoCentavos: 12345)
    api.enqueueBalances(.success([wallet]))
    api.enqueueStatement(.success(StatementPage(
        content: [StatementEntry(id: 1, carteiraId: wallet.carteiraId, tipo: .credito, valorCentavos: 50000,
                                 estabelecimentoId: nil, lancamentoEstornadoId: nil, criadoEm: Date())],
        number: 0, size: 20, totalElements: 1, totalPages: 1)))
    return NavigationStack { CollaboratorView(model: CollaboratorViewModel(api: api, onSessionExpired: {})) }
}
