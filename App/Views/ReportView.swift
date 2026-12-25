import SwiftUI
import BeneficiosCore

struct ReportView: View {
    @State var model: ReportViewModel

    var body: some View {
        List {
            Section {
                LabeledContent("Valor") { MoneyText(cents: model.header.amountCents) }.readableValue()
                LabeledContent("Local", value: AttemptText.merchant(model.header.merchantId)).readableValue()
                LabeledContent("Quando", value: DateFormatting.formatPtBR(model.header.occurredAt)).readableValue()
                LabeledContent("Motivo registrado", value: AttemptText.reason(.categoryMismatch)).readableValue()
            } header: {
                SectionTitle("Compra recusada")
            }
            switch model.state {
            case .editing: editing
            case .reviewing(let report): review(report, sending: false)
            case .sending(let report): review(report, sending: true)
            case .sent(let deleteAfter):
                Section {
                    InfoLabel(text: "Relato enviado. Fica guardado até \(ReportText.day(deleteAfter)).",
                              symbol: "checkmark.circle")
                        .accessibilityIdentifier("report.sent")
                    Text("O relato não muda o resultado da compra. A equipe ainda precisa verificar o cadastro da loja.")
                        .font(.callout).foregroundStyle(.textSecondary)
                }
            case .alreadyReported:
                Section {
                    InfoLabel(text: "Você já enviou um relato sobre esta loja hoje. Este envio não criou outro relato.", symbol: "info.circle")
                        .accessibilityIdentifier("report.already")
                }
            }
        }
        .navigationTitle("Relatar esta recusa")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private var editing: some View {
        Section {
            TextField("O que aconteceu na loja?", text: $model.text, axis: .vertical)
                .lineLimit(3...8)
                .textInputAutocapitalization(.sentences)
                .accessibilityIdentifier("report.text")
            if let error = model.errorMessage { ErrorBanner(message: error, identifier: "report.error") }
            Button("Revisar relato") { model.review() }
                .accessibilityIdentifier("report.review")
        } header: {
            SectionTitle("Seu relato")
        } footer: {
            Text("Não informe códigos, senhas, documentos ou números de cartão. Nada é enviado antes da revisão.")
                .foregroundStyle(.textSecondary)
        }
    }

    @ViewBuilder private func review(_ report: DeclineReport, sending: Bool) -> some View {
        Section {
            Text(report.text).accessibilityIdentifier("report.preview")
            if let error = model.errorMessage { ErrorBanner(message: error, identifier: "report.error") }
            if sending {
                HStack { ProgressView(); Text("Enviando o relato…") }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("report.sending")
            } else if !model.isClosed {
                Button("Enviar relato") { Task { await model.confirm() } }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("report.send")
                Button("Editar") { model.edit() }
                    .accessibilityIdentifier("report.edit")
            }
        } header: {
            SectionTitle(model.isClosed ? "Relato não enviado" : "Revise antes de enviar")
        } footer: {
            if !model.isClosed { Text(ReportText.whatIsKept).foregroundStyle(.textSecondary).accessibilityIdentifier("report.kept") }
        }
    }
}
