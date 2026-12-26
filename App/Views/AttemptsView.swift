import SwiftUI
import BeneficiosCore

struct AttemptsListView: View {
    @Bindable var model: AttemptsViewModel

    var body: some View {
        List {
            if model.isLoading && model.items.isEmpty {
                ProgressView("Carregando tentativas…").accessibilityIdentifier("attempts.loading")
            } else if let error = model.errorMessage {
                ErrorBanner(message: error, retryTitle: "Tentar novamente", identifier: "attempts.error") {
                    Task { await model.loadFirst() }
                }
            } else if model.hasLoaded && model.items.isEmpty {
                ContentUnavailableView("Nenhuma tentativa nos últimos 30 dias", systemImage: "cart",
                                       description: Text("Compras aprovadas, recusadas e pendentes aparecem aqui.").foregroundStyle(.textSecondary))
                    .accessibilityIdentifier("attempts.empty")
            }
            if let general = model.makeGeneralDiagnosis() {
                Section {
                    NavigationLink {
                        GeneralDiagnosisView(model: general)
                    } label: {
                        Label("Perguntar sobre uma compra", systemImage: "questionmark.bubble")
                    }
                    .accessibilityIdentifier("attempts.ask")
                }
            }
            ForEach(model.items) { attempt in
                NavigationLink {
                    AttemptDetailView(model: model.makeDetail(for: attempt))
                } label: {
                    AttemptRow(attempt: attempt)
                }
                .accessibilityIdentifier("attempts.row.\(attempt.attemptId.uuidString.lowercased())")
            }
            if let error = model.loadMoreError {
                ErrorBanner(message: error, retryTitle: "Tentar novamente", identifier: "attempts.loadMoreError") {
                    Task { await model.loadMore() }
                }
            }
            if model.hasMore {
                Button {
                    Task { await model.loadMore() }
                } label: {
                    if model.isLoadingMore { ProgressView().accessibilityLabel("Carregando mais") } else { Text("Carregar mais") }
                }
                .disabled(model.isLoadingMore)
                .accessibilityIdentifier("attempts.loadMore")
            }
            if let asOf = model.asOf {
                Text("Atualizado em \(DateFormatting.formatPtBR(asOf))").font(.footnote).foregroundStyle(.textSecondary)
                    .accessibilityIdentifier("attempts.asOf")
            }
        }
        .screenTitle("Tentativas recentes")
        .refreshable { await model.loadFirst() }
        .task { if !model.hasLoaded { await model.loadFirst() } }
    }
}

struct AttemptRow: View {
    let attempt: AttemptSummary
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Com tamanhos de acessibilidade, o ícone ao lado ainda estreita a linha a ponto de partir a data.
    private var rowLayout: AnyLayout {
        typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
    }

    var body: some View {
        rowLayout {
            Image(systemName: AttemptText.symbol(attempt.status)).accessibilityHidden(true)
            AdaptiveRow(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(AttemptText.merchant(attempt.merchantId)).font(.body)
                    Text(DateFormatting.formatPtBR(attempt.occurredAt)).font(.caption).foregroundStyle(.textSecondary)
                }
                .wrapsInRow()
            } trailing: { side in
                VStack(alignment: side, spacing: 2) {
                    MoneyText(cents: attempt.amountCents).font(.body.monospacedDigit())
                    Text(AttemptText.status(attempt.status)).font(.caption.weight(.semibold))
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AttemptText.rowAccessibility(attempt))
    }
}

struct AttemptDetailView: View {
    @State var model: AttemptDetailViewModel

    var body: some View {
        List {
            if let h = model.header {
                Section {
                    AttemptHeader(status: h.status, cents: h.amountCents, merchantId: h.merchantId,
                                  occurredAt: h.occurredAt)
                    LabeledContent("Carteira usada", value: CategoryLabel.text(for: h.walletCategory)).readableValue()
                    LabeledContent("Categoria aceita", value: CategoryLabel.text(for: h.acceptedCategory)).readableValue()
                    if let reason = h.reason {
                        LabeledContent("Motivo registrado", value: AttemptText.reason(reason)).readableValue()
                            .accessibilityIdentifier("attempt.reason")
                    }
                }
                if h.status == .pendingConfirmation {
                    Section {
                        InfoLabel(text: "Compra pendente, sem débito. " + DiagnosisText.confirmationInstructions,
                                  symbol: "clock")
                            .accessibilityIdentifier("attempt.pendingNotice")
                    }
                }
            } else {
                ProgressView("Carregando a tentativa escolhida…").accessibilityIdentifier("attempt.switching")
            }
            if let makeAlternatives = model.makeAlternatives {
                Section {
                    NavigationLink {
                        AlternativesView(model: makeAlternatives())
                    } label: {
                        Label("Ver alternativas próximas", systemImage: "mappin.and.ellipse")
                    }
                    .accessibilityHint("Estabelecimentos que aceitam a sua carteira")
                    .accessibilityIdentifier("attempt.alternatives")
                }
            }
            if let makeReport = model.makeReport {
                Section {
                    NavigationLink {
                        ReportView(model: makeReport())
                    } label: {
                        Label("Relatar esta recusa", systemImage: "square.and.pencil")
                    }
                    .accessibilityHint("Você revisa o texto antes de enviar")
                    .accessibilityIdentifier("attempt.report")
                }
            }
            if let diagnosis = model.diagnosis {
                DiagnosisSection(model: diagnosis, decisionDate: model.header?.occurredAt)
            }
            if let detail = model.detail, !detail.events.isEmpty {
                Section {
                    ForEach(detail.events.sorted { $0.sequence < $1.sequence }) { event in
                        VStack(alignment: .leading) {
                            Text(AttemptText.event(event.type))
                            Text(DateFormatting.formatPtBR(event.occurredAt)).font(.caption).foregroundStyle(.textSecondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                } header: {
                    SectionTitle("Histórico")
                }
            } else if model.isLoading {
                ProgressView()
            } else if let error = model.errorMessage {
                ErrorBanner(message: error, retryTitle: "Tentar novamente", identifier: "attempt.error") {
                    Task { await model.load() }
                }
            }
        }
        .navigationTitle("Tentativa")
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.load() }
        .onDisappear { model.diagnosis?.cancel() } // voltar descarta a consulta em voo
    }
}

/// Primeiro bloco do detalhe: o que aconteceu, quanto, onde e quando.
private struct AttemptHeader: View {
    let status: AttemptStatus
    let cents: Int64
    let merchantId: UUID
    let occurredAt: Date

    private var statusColor: Color {
        switch status {
        case .approved: return .textPositive
        case .declined: return .textNegative
        case .pendingConfirmation: return .textWarning
        default: return .textSecondary
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label {
                Text(AttemptText.status(status))
            } icon: {
                // Informativo: nunca na cor de ação.
                Image(systemName: AttemptText.symbol(status)).foregroundStyle(statusColor)
            }
            .font(.headline)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Situação: \(AttemptText.status(status))")
                .accessibilityIdentifier("attempt.status")
            MoneyText(cents: cents).font(.largeTitle.bold().monospacedDigit())
                .accessibilityLabel("Valor \(Money.format(cents: cents))")
                .accessibilityIdentifier("attempt.amount")
            Text(AttemptText.merchant(merchantId))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("Local: \(AttemptText.merchant(merchantId))")
            Text(DateFormatting.formatPtBR(occurredAt)).font(.subheadline).foregroundStyle(.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("Quando: \(DateFormatting.formatPtBR(occurredAt))")
                .accessibilityIdentifier("attempt.occurredAt")
        }
        .padding(.vertical, 4)
    }
}

struct DiagnosisSection: View {
    @Bindable var model: DiagnosisViewModel
    let decisionDate: Date?
    @State private var showDetails = false
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Lado a lado, com letra grande, os dois botões partiam a palavra ao meio.
    private var draftActions: AnyLayout {
        typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout())
    }

    var body: some View {
        Section {
            switch model.state {
            case .idle, .failed:
                TextField("Pergunta (opcional)", text: $model.question, axis: .vertical)
                    .lineLimit(1...4)
                    .textInputAutocapitalization(.sentences)
                    .accessibilityIdentifier("diagnosis.question")
                Text("Não informe códigos, senhas ou números de cartão.").font(.caption).foregroundStyle(.textSecondary)
                if let error = model.questionError {
                    ErrorBanner(message: error, identifier: "diagnosis.questionError")
                }
                if case .failed(let message, let requestId) = model.state {
                    ErrorBanner(message: message, identifier: "diagnosis.error")
                    if let requestId { Text("Referência: \(requestId)").font(.caption2.monospaced()).textSelection(.enabled) }
                }
                Button("Entender esta compra") { model.ask() }
                    .filledButton()
                    .accessibilityIdentifier("diagnosis.ask")
            case .checking:
                HStack {
                    ProgressView()
                    Text("Verificando o registro da compra…")
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("diagnosis.progress")
                Button("Cancelar", role: .cancel) { model.cancel() }
                    .accessibilityIdentifier("diagnosis.cancel")
            case .answered(let r):
                answer(r)
            }
        } header: {
            SectionTitle("Entender esta compra")
        }
    }

    @ViewBuilder
    private func answer(_ r: DiagnosisResponse) -> some View {
        if let statement = r.statement, !statement.complete { IncompleteStatementNotice() }
        DiagnosisMessage(text: r.message)
            .accessibilityIdentifier("diagnosis.message")
        OriginLine(response: r).accessibilityIdentifier("diagnosis.origin")
        if let statement = r.statement {
            ForEach(Array(statement.wallets.enumerated()), id: \.offset) { _, wallet in
                Text(StatementText.wallet(wallet)).font(.headline)
                StatementMovements(wallet: wallet)
            }
            Text(StatementText.footer(asOf: r.asOf)).font(.footnote).foregroundStyle(.textSecondary)
        }
        if r.outcome == .needsSelection {
            ForEach(r.candidates) { c in
                Button {
                    model.select(c)
                } label: {
                    AdaptiveRow {
                        Text(DateFormatting.formatPtBR(c.occurredAt)).wrapsInRow()
                    } trailing: { _ in
                        MoneyText(cents: c.amountCents)
                    }
                }
                .accessibilityLabel("Escolher tentativa de \(Money.format(cents: c.amountCents)) em \(DateFormatting.formatPtBR(c.occurredAt))")
                .accessibilityIdentifier("diagnosis.candidate.\(c.attemptId.uuidString.lowercased())")
            }
        }
        continuation
        if let step = DiagnosisText.nextStep(r.nextAction) {
            InfoLabel(text: step, symbol: "info.circle").accessibilityIdentifier("diagnosis.nextStep")
        }
        if let draft = r.supportDraft, !model.draftDiscarded {
            VStack(alignment: .leading, spacing: 6) {
                Text("Resumo para o atendimento").font(.headline)
                Text(draft.plainText).font(.callout).textSelection(.enabled)
                    .accessibilityIdentifier("diagnosis.draft")
                draftActions {
                    ShareLink(item: draft.plainText) {
                        // No tamanho de acessibilidade o ícone se sobrepõe ao texto e a palavra quebra:
                        // fica só o texto, numa linha, reduzindo o necessário.
                        Group {
                            if typeSize.isAccessibilitySize {
                                Text("Compartilhar").lineLimit(1).minimumScaleFactor(0.6)
                            } else {
                                Label("Compartilhar", systemImage: "square.and.arrow.up")
                            }
                        }
                        .frame(minHeight: 44)
                    }
                        .accessibilityIdentifier("diagnosis.draft.share")
                    if !typeSize.isAccessibilitySize { Spacer() }
                    // A cor vai no rótulo: com `role: .destructive`, o `tint` não vale e o vermelho do sistema fica em 3,57.
                    Button(role: .destructive) { model.discardDraft() } label: {
                        Text("Descartar").foregroundStyle(.textNegative).frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("diagnosis.draft.discard")
                }
                .buttonStyle(.borderless)
            }
        }
        if let decisionDate {
            LabeledContent("Data da decisão", value: DateFormatting.formatPtBR(decisionDate)).readableValue()
                .accessibilityIdentifier("diagnosis.decisionDate")
        }
        DisclosureGroup("Detalhes", isExpanded: $showDetails) {
            if let asOf = r.asOf {
                LabeledContent("Consultado em", value: DateFormatting.formatPtBR(asOf)).readableValue()
            }
            ForEach(Array(r.evidence.enumerated()), id: \.offset) { _, e in
                LabeledContent("Fonte", value: DiagnosisText.source(e)).readableValue()
            }
            LabeledContent("Referência", value: r.requestId).font(.caption.monospaced()).readableValue()
        }
        .accessibilityIdentifier("diagnosis.details")
        if model.canChangeSearch {
            Button("Mudar a busca") { model.changeSearch() }
                .disabled(model.isContinuing)
                .accessibilityIdentifier("diagnosis.changeSearch")
        }
        Button("Perguntar de novo") { model.ask() }
            .accessibilityIdentifier("diagnosis.askAgain")
    }

    /// Restam páginas: continua do ponto em que a busca parou, sem perder as opções já mostradas.
    @ViewBuilder
    private var continuation: some View {
        if let queries = model.searchQueries {
            Text(DiagnosisText.searchProgress(queries)).font(.footnote).foregroundStyle(.textSecondary)
                .accessibilityIdentifier("diagnosis.searchProgress")
        }
        if let failure = model.continueFailure {
            ErrorBanner(message: failure.message, retryTitle: failure.restart ? "Buscar de novo" : "Tentar novamente",
                        identifier: "diagnosis.continueError") {
                if failure.restart { model.ask() } else { model.continueSearch() }
            }
            if let requestId = failure.requestId {
                Text("Referência: \(requestId)").font(.caption2.monospaced()).textSelection(.enabled)
            }
        } else if model.canContinue {
            PrimaryButton(title: "Continuar a busca", busyLabel: "Buscando mais tentativas", isBusy: model.isContinuing,
                          isEnabled: !model.isContinuing, identifier: "diagnosis.continue") { model.continueSearch() }
        }
    }
}

/// Nos tamanhos de acessibilidade, o rótulo e o seletor lado a lado passam da largura da célula e saem cortados.
/// O rótulo sobe e o botão da data, que não quebra linha, para de crescer no maior tamanho que cabe no iPhone SE.
private struct PurchaseDatePicker: View {
    @Binding var date: Date
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                Text("Data da compra").accessibilityHidden(true)
                picker.labelsHidden().dynamicTypeSize(...DynamicTypeSize.accessibility2)
            }
        } else {
            picker
        }
    }

    private var picker: some View {
        DatePicker("Data da compra", selection: $date, in: ...Date(), displayedComponents: .date)
            .accessibilityIdentifier("diagnosis.date")
    }
}

/// Pergunta sem tentativa definida: o serviço pode pedir escolha (NEEDS_SELECTION) ou não achar evidência.
struct GeneralDiagnosisView: View {
    @State var model: DiagnosisViewModel

    var body: some View {
        List {
            if model.state == .idle || { if case .failed = model.state { return true }; return false }() {
                Section {
                    TextField("Valor (opcional), ex.: 81,00", text: $model.amountInput)
                        .keyboardType(.decimalPad)
                        .minimumScaleFactor(MoneyText.minimumScale)
                        .accessibilityIdentifier("diagnosis.amount")
                    PurchaseDatePicker(date: $model.date)
                } footer: {
                    Text("Sem valor, a pergunta vale para as tentativas recentes.").foregroundStyle(.textSecondary)
                }
            }
            if let c = model.selectedCandidate {
                Section {
                    LabeledContent("Valor") { MoneyText(cents: c.amountCents) }.readableValue()
                        .accessibilityIdentifier("diagnosis.selected.amount")
                    LabeledContent("Quando", value: DateFormatting.formatPtBR(c.occurredAt)).readableValue()
                        .accessibilityIdentifier("diagnosis.selected.occurredAt")
                } header: {
                    SectionTitle("Tentativa escolhida")
                }
            }
            DiagnosisSection(model: model, decisionDate: model.selectedCandidate?.occurredAt)
        }
        .navigationTitle("Perguntar sobre uma compra")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { model.cancel() }
    }
}
