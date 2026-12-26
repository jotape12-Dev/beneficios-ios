import SwiftUI

/// Campo com rótulo visível: o texto de exemplo some ao digitar e não serve de rótulo.
/// O campo já tem o seu rótulo de acessibilidade, então este fica fora da leitura.
struct LabeledField<Content: View>: View {
    let label: String
    @ViewBuilder let content: Content

    init(_ label: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.subheadline).foregroundStyle(.textSecondary).accessibilityHidden(true)
            content
        }
    }
}

/// Ação principal de um formulário. Desativada, continua com cara de botão e o texto abaixo diz o que falta.
struct PrimaryButton: View {
    let title: String
    let busyLabel: String
    var isBusy = false
    let isEnabled: Bool
    var missing: String?
    let identifier: String
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: action) {
                Group {
                    if isBusy { ProgressView().accessibilityLabel(busyLabel) } else { Text(title) }
                }
                .frame(maxWidth: .infinity)
            }
            .filledButton()
            .controlSize(.large)
            .disabled(!isEnabled)
            .accessibilityIdentifier(identifier)
            if let missing, !isEnabled, !isBusy {
                Text(missing).font(.footnote).foregroundStyle(.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("\(identifier).missing")
            }
        }
    }
}

enum FormHint {
    /// O que falta para cobrar ou creditar. `nil` quando carteira e valor já são válidos.
    static func walletAndAmount(wallet: Bool, amount: Bool) -> String? {
        switch (wallet, amount) {
        case (false, false): return "Falta informar a carteira e o valor."
        case (false, true): return "Falta informar a carteira."
        case (true, false): return "Falta informar o valor."
        case (true, true): return nil
        }
    }
}
