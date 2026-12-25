import SwiftUI
import BeneficiosCore

struct ReportView: View {
    @State var model: ReportViewModel

    var body: some View {
        List {
            Section("Compra recusada") {
                LabeledContent("Valor") { MoneyText(cents: model.header.amountCents) }
                LabeledContent("Local", value: AttemptText.merchant(model.header.merchantId))
                LabeledContent("Quando", value: DateFormatting.formatPtBR(model.header.occurredAt))
                LabeledContent("Motivo registrado", value: AttemptText.reason(.categoryMismatch))
            }
            switch model.state {
            case .editing: editing
            case .reviewing(let report): review(report, sending: false)
            case .sending(let report): review(report, sending: true)
            case .sent(let deleteAfter):
                Section {
                    Label("Relato enviado. Fica guardado até \(ReportText.day(deleteAfter)).",
                          systemImage: "checkmark.circle")
                        .accessibilityIdentifier("report.sent")
                    Text("O relato não muda o resultado da compra. A equipe ainda precisa verificar o cadastro da loja.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            case .alreadyReported:
                Section {
                    Label("Você já enviou um relato sobre esta loja hoje. Este envio não criou outro relato.", systemImage: "info.circle")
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
            Text("Seu relato")
        } footer: {
            Text("Não informe códigos, senhas, documentos ou números de cartão. Nada é enviado antes da revisão.")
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
            Text(model.isClosed ? "Relato não enviado" : "Revise antes de enviar")
        } footer: {
            if !model.isClosed { Text(ReportText.whatIsKept).accessibilityIdentifier("report.kept") }
        }
    }
}
