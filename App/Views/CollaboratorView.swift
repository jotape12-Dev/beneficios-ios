import SwiftUI
import BeneficiosCore

struct CollaboratorView: View {
    @Bindable var model: CollaboratorViewModel
    var attempts: AttemptsViewModel?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var phase

    var body: some View {
        List {
            // Só aparece quando há pendência: tem prazo e, depois dos saldos, ficaria fora da tela.
            if let notice = model.pendingNotice {
                Section {
                    NavigationLink {
                        ConfirmationsView(model: model)
                    } label: {
                        // Nos tamanhos de acessibilidade o recuo do ícone quebra as palavras: ele vai para cima.
                        let layout = dynamicTypeSize.isAccessibilitySize
                            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                            : AnyLayout(HStackLayout(spacing: 12))
                        layout {
                            Image(systemName: "clock").foregroundStyle(.textWarning)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(notice.title).font(.headline)
                                Text(notice.deadline).font(.subheadline).foregroundStyle(.textSecondary)
                            }
                        }
                    }
                    .accessibilityIdentifier("collaborator.pendingNotice")
                }
            }
            Section {
                if model.isLoadingBalances && model.balances.isEmpty {
                    ProgressView("Carregando saldos…")
                } else if let error = model.balancesError {
                    ErrorBanner(message: error, retryTitle: "Tentar novamente", identifier: "collaborator.balancesError") {
                        Task { await model.loadBalances() }
                    }
                } else if model.balances.isEmpty {
                    Text("Nenhuma carteira encontrada.").foregroundStyle(.textSecondary)
                }
                ForEach(model.balances) { wallet in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(CategoryLabel.text(for: wallet.categoria)).font(.headline)
                            .accessibilityIdentifier("collaborator.wallet.\(wallet.categoria)")
                        MoneyText(cents: wallet.saldoCentavos).font(.title2.bold())
                            .accessibilityLabel("Saldo \(Money.format(cents: wallet.saldoCentavos))")
                            .accessibilityIdentifier("collaborator.balance.\(wallet.categoria)")
                        HStack {
                            Text(AttemptText.shortId(wallet.carteiraId))
                                .font(.footnote.monospaced())
                                .foregroundStyle(.textSecondary)
                                .accessibilityLabel("Identificador da carteira, final \(wallet.carteiraId.lowercasedString.suffix(4))")
                                .accessibilityIdentifier("collaborator.walletId.\(wallet.categoria)")
                            Spacer()
                            Button {
                                model.copyWalletId(wallet.carteiraId)
                            } label: {
                                Image(systemName: model.copiedWalletId == wallet.carteiraId ? "checkmark" : "doc.on.doc")
                                    .frame(minWidth: 44, minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Copiar identificador da carteira \(CategoryLabel.text(for: wallet.categoria))")
                            .accessibilityIdentifier("collaborator.copy.\(wallet.categoria)")
                        }
                    }
                }
            } header: {
                SectionTitle("Saldos")
            }
            Section {
                NavigationLink {
                    ConfirmationsView(model: model)
                } label: {
                    Label("Confirmações", systemImage: "lock.shield")
                }
                .accessibilityIdentifier("collaborator.confirmations")
                if let attempts {
                    NavigationLink {
                        AttemptsListView(model: attempts)
                    } label: {
                        Label("Tentativas recentes", systemImage: "list.bullet.rectangle")
                    }
                    .accessibilityHint("Compras aprovadas, recusadas e pendentes, independente do extrato")
                    .accessibilityIdentifier("collaborator.attempts")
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
            statement
        }
        .screenTitle("Minha carteira")
        .refreshable {
            await model.loadInitial()
            await model.loadPendingNotice()
        }
        .task { await model.loadInitial() }
        // Volta a consultar ao reaparecer e ao voltar para o app.
        .task(id: phase) { if phase == .active { await model.loadPendingNotice() } }
        // Some quando o prazo mais próximo acaba.
        .task(id: model.pendingNotice?.expiresAt) {
            guard let expiresAt = model.pendingNotice?.expiresAt else { return }
            do { try await Task.sleep(for: .seconds(max(0, expiresAt.timeIntervalSinceNow))) } catch { return }
            await model.loadPendingNotice()
        }
    }

    /// Um bloco por dia, na ordem do serviço. O título "Extrato" abre o primeiro.
    @ViewBuilder private var statement: some View {
        let days = StatementDay.group(model.entries)
        if days.isEmpty {
            Section {
                if model.isLoadingStatement {
                    ProgressView("Carregando extrato…")
                } else if let error = model.statementError {
                    statementError(error)
                } else {
                    Text("Sem movimentações.").foregroundStyle(.textSecondary)
                }
            } header: {
                SectionTitle("Extrato")
            }
        }
        ForEach(days) { day in
            let isFirst = day.id == days.first?.id
            Section {
                if isFirst, let error = model.statementError { statementError(error) }
                ForEach(day.entries) { entry in
                    StatementRow(entry: entry, wallet: walletName(entry.carteiraId))
                        .accessibilityIdentifier("collaborator.statement.\(entry.id)")
                }
            } header: {
                VStack(alignment: .leading, spacing: 4) {
                    if isFirst { SectionTitle("Extrato") }
                    SectionTitle(day.title)
                }
            }
        }
        if model.loadMoreError != nil || model.hasMorePages {
            Section {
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
    }

    private func statementError(_ error: String) -> some View {
        ErrorBanner(message: error, retryTitle: "Tentar novamente", identifier: "collaborator.statementError") {
            Task { await model.loadStatementFirstPage() }
        }
    }

    private func walletName(_ id: UUID) -> String {
        model.balances.first { $0.carteiraId == id }.map { CategoryLabel.text(for: $0.categoria) }
            ?? "Carteira \(AttemptText.shortId(id))"
    }
}

struct StatementRow: View {
    let entry: StatementEntry
    let wallet: String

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
                Text("\(wallet) · \(DateFormatting.formatTime(entry.criadoEm))").font(.caption).foregroundStyle(.textSecondary)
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
                // Repetir é seguro: é só consulta.
                ErrorBanner(message: error, retryTitle: "Tentar novamente", identifier: "confirmations.error") {
                    generation += 1
                }
            } else if items.isEmpty {
                ContentUnavailableView("Nenhuma compra aguardando confirmação", systemImage: "lock.shield",
                                       description: Text("Compras que pedem código aparecem aqui até o prazo acabar.")
                                           .foregroundStyle(.textSecondary))
                    .accessibilityIdentifier("confirmations.empty")
            }
            if phase == .active {
                ForEach(items) { item in
                    Section {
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
                    } header: {
                        SectionTitle(CategoryLabel.text(for: item.categoria))
                    }
                }
            }
            if error == nil { Button("Atualizar") { generation += 1 }.disabled(loading) }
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
