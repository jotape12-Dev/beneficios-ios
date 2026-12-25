import SwiftUI
import BeneficiosCore

struct CollaboratorView: View {
    @Bindable var model: CollaboratorViewModel
    var attempts: AttemptsViewModel?

    var body: some View {
        List {
            NavigationLink {
                ConfirmationsView(model: model)
            } label: {
                Label("Confirmações", systemImage: "lock.shield")
            }
            .accessibilityIdentifier("collaborator.confirmations")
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
                        MoneyText(cents: wallet.saldoCentavos).font(.title2.bold())
                            .accessibilityLabel("Saldo \(Money.format(cents: wallet.saldoCentavos))")
                            .accessibilityIdentifier("collaborator.balance.\(wallet.categoria)")
                        HStack {
                            Text(wallet.carteiraId.lowercasedString)
                                .font(.caption.monospaced())
                                .fixedSize(horizontal: false, vertical: true)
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
            if let balanceChange = attempts?.makeBalanceChange() {
                Section {
                    NavigationLink {
                        BalanceChangeView(model: balanceChange)
                    } label: {
                        Label("Por que meu saldo mudou?", systemImage: "questionmark.bubble")
                    }
                    .accessibilityHint("Consulta os movimentos dos últimos 7 dias")
                    .accessibilityIdentifier("collaborator.balanceChange")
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
        .screenTitle("Minha carteira")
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
        AdaptiveRow {
            VStack(alignment: .leading) {
                Text(title).font(.body)
                Text(DateFormatting.formatPtBR(entry.criadoEm)).font(.caption).foregroundStyle(.secondary)
            }
            .wrapsInRow()
        } trailing: { _ in
            MoneyText(cents: entry.valorCentavos, prefix: "\(sign) ")
                .foregroundStyle(entry.tipo == .debito ? Color.textNegative : Color.textPositive)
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

private struct ConfirmationsView: View {
    let model: CollaboratorViewModel
    @Environment(\.scenePhase) private var phase
    @State private var items: [PendingConfirmation] = []
    @State private var revealed: UUID?
    @State private var error: String?
    @State private var loading = false
    @State private var generation = 0

    var body: some View {
        List {
            Text("Confira o valor e a referência com o estabelecimento. Só informe o código no caixa se reconhecer a compra. Nunca o envie ao assistente.")
            if loading {
                ProgressView("Buscando confirmações…")
            } else if let error {
                Text(error).foregroundStyle(.textNegative)
            } else if items.isEmpty {
                Text("Nenhuma compra aguardando confirmação.")
            }
            if phase == .active {
                ForEach(items) { item in
                    Section(CategoryLabel.text(for: item.categoria)) {
                        MoneyText(cents: item.valorCentavos).font(.title2.bold())
                        Text("Referência \(item.id.lowercasedString)").font(.footnote.monospaced())
                        Text("Expira às \(item.expiraEm.formatted(date: .omitted, time: .standard))")
                        if revealed == item.id {
                            Text(verbatim: item.codigo)
                                .font(.largeTitle.monospacedDigit())
                                .privacySensitive()
                        }
                        Button(revealed == item.id ? "Ocultar código" : "Mostrar código") {
                            revealed = revealed == item.id ? nil : item.id
                        }
                        .accessibilityIdentifier("confirmation.reveal")
                    }
                }
            }
            Button("Atualizar") { generation += 1 }.disabled(loading)
        }
        .screenTitle("Confirmações")
        .task(id: generation) {
            guard phase == .active else { return }
            loading = true
            revealed = nil
            items = []
            error = nil
            do {
                let result = try await model.loadConfirmations()
                guard !Task.isCancelled else { return }
                items = result.filter { $0.expiraEm > Date() }
            } catch {
                guard !Task.isCancelled else { return }
                self.error = ErrorMessageMapper.message(for: error)
            }
            loading = false
            while let next = items.map(\.expiraEm).min() {
                do { try await Task.sleep(for: .seconds(max(0, next.timeIntervalSinceNow))) }
                catch { return }
                guard !Task.isCancelled else { return }
                items.removeAll { $0.expiraEm <= Date() }
            }
        }
        .onChange(of: phase) { _, _ in
            clear()
            generation += 1
        }
        .onDisappear { clear() }
    }

    private func clear() {
        revealed = nil
        items = []
    }
}
