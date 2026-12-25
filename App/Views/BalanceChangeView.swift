import SwiftUI
import BeneficiosCore

struct BalanceChangeView: View {
    @State var model: BalanceChangeViewModel

    var body: some View {
        List {
            switch model.state {
            case .idle, .checking:
                ProgressView("Consultando saldo e extrato…").accessibilityIdentifier("balanceChange.progress")
            case .answered(let response, let statement):
                Section {
                    if !statement.complete { IncompleteStatementNotice() }
                    DiagnosisMessage(text: response.message).accessibilityIdentifier("balanceChange.message")
                    OriginLine(response: response).accessibilityIdentifier("balanceChange.origin")
                } footer: {
                    Text(StatementText.footer(asOf: response.asOf)).foregroundStyle(.textSecondary)
                        .accessibilityIdentifier("balanceChange.footer")
                }
                ForEach(Array(statement.wallets.enumerated()), id: \.offset) { _, wallet in
                    Section { StatementMovements(wallet: wallet) } header: { SectionTitle(StatementText.wallet(wallet)) }
                }
                askAgain
            case .unanswered(let message):
                NoticeLabel(text: message).accessibilityIdentifier("balanceChange.unanswered")
                askAgain
            case .unsupported:
                NoticeLabel(text: StatementText.unsupported).accessibilityIdentifier("balanceChange.unsupported")
            case .failed(let message, let requestId):
                ErrorBanner(message: message, retryTitle: "Tentar novamente", identifier: "balanceChange.error") {
                    Task { await model.ask() }
                }
                if let requestId { Text("Referência: \(requestId)").font(.caption2.monospaced()).textSelection(.enabled) }
            }
        }
        .navigationTitle("Mudança no saldo")
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.askOnOpen() }
    }

    private var askAgain: some View {
        Button("Consultar de novo") { Task { await model.ask() } }
            .accessibilityIdentifier("balanceChange.askAgain")
    }
}

/// De onde veio a resposta: regras, simulação ou modelo.
struct OriginLine: View {
    let response: DiagnosisResponse
    var body: some View {
        Text(DiagnosisText.origin(mode: response.mode, stages: response.realModelStages))
            .font(.footnote).foregroundStyle(.textSecondary)
    }
}

/// Resposta de várias linhas: só a primeira em destaque. De uma linha: toda ela.
struct DiagnosisMessage: View {
    let text: String

    var body: some View {
        Text(Self.styled(text)).fixedSize(horizontal: false, vertical: true)
    }

    static func styled(_ text: String) -> AttributedString {
        let end = text.firstIndex(of: "\n") ?? text.endIndex
        var first = AttributedString(text[..<end])
        first.font = .body.weight(.semibold)
        return first + AttributedString(text[end...])
    }
}

struct NoticeLabel: View {
    let text: String
    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle").foregroundStyle(.textWarning)
    }
}

struct IncompleteStatementNotice: View {
    var body: some View {
        NoticeLabel(text: StatementText.incomplete).accessibilityIdentifier("statement.incomplete")
    }
}

/// Movimentos de uma carteira, na ordem e com os valores do serviço.
struct StatementMovements: View {
    let wallet: BalanceStatement.Wallet

    var body: some View {
        if wallet.movements.isEmpty {
            Text("Sem movimentos no período.").foregroundStyle(.textSecondary)
        }
        ForEach(wallet.movements) { movement in
            AdaptiveRow {
                VStack(alignment: .leading, spacing: 2) {
                    Text(StatementText.kind(movement.kind))
                    ForEach(StatementText.details(movement), id: \.self) {
                        Text($0).font(.caption).foregroundStyle(.textSecondary)
                    }
                }
                .wrapsInRow()
            } trailing: { _ in
                MoneyText(cents: movement.amountCents, prefix: StatementText.sign(movement.kind))
                    .foregroundStyle(color(movement.kind))
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("statement.movement.\(movement.entryId)")
        }
    }

    private func color(_ kind: MovementKind) -> Color {
        switch kind {
        case .credit, .reversal: return .textPositive
        case .purchase: return .textNegative
        case .unrecognized: return .primary
        }
    }
}
