import SwiftUI
import BeneficiosCore

struct CollaboratorView: View {
    @Bindable var model: CollaboratorViewModel

    var body: some View {
        List {
            Section("Saldos") {
                if model.isLoadingBalances && model.balances.isEmpty {
                    ProgressView("Carregando saldos…")
                } else if let error = model.balancesError {
                    ErrorBanner(message: error, retryTitle: "Tentar novamente") {
                        Task { await model.loadBalances() }
                    }
                } else if model.balances.isEmpty {
                    Text("Nenhuma carteira encontrada.").foregroundStyle(.secondary)
                }
                ForEach(model.balances) { wallet in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(CategoryLabel.text(for: wallet.categoria)).font(.headline)
                        Text(Money.format(cents: wallet.saldoCentavos)).font(.title2.bold())
                            .accessibilityLabel("Saldo \(Money.format(cents: wallet.saldoCentavos))")
                        HStack {
                            Text(wallet.carteiraId.lowercasedString)
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                            Spacer()
                            Button {
                                model.copyWalletId(wallet.carteiraId)
                            } label: {
                                Image(systemName: model.copiedWalletId == wallet.carteiraId ? "checkmark" : "doc.on.doc")
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Copiar identificador da carteira")
                        }
                    }
                }
            }
            Section("Extrato") {
                if model.isLoadingStatement && model.entries.isEmpty {
                    ProgressView("Carregando extrato…")
                } else if let error = model.statementError {
                    ErrorBanner(message: error, retryTitle: "Tentar novamente") {
                        Task { await model.loadStatementFirstPage() }
                    }
                } else if model.entries.isEmpty {
                    Text("Sem movimentações.").foregroundStyle(.secondary)
                }
                ForEach(model.entries) { entry in
                    StatementRow(entry: entry)
                }
                if let error = model.loadMoreError {
                    ErrorBanner(message: error, retryTitle: "Tentar novamente") {
                        Task { await model.loadNextPage() }
                    }
                }
                if model.hasMorePages {
                    Button {
                        Task { await model.loadNextPage() }
                    } label: {
                        if model.isLoadingMore { ProgressView() } else { Text("Carregar mais") }
                    }
                    .disabled(model.isLoadingMore)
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
