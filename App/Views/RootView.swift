import SwiftUI
import BeneficiosCore

struct RootView: View {
    @Bindable var root: RootViewModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if let session = root.app.session {
                NavigationStack {
                    content(for: session)
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("Sair") { root.logout() }
                                    .accessibilityLabel("Sair da conta")
                                    .accessibilityIdentifier("root.logout")
                            }
                        }
                }
            } else {
                LoginView(model: root.login, notice: root.app.sessionNotice)
            }
        }
        .tint(.action)
        .task(id: root.app.session?.accessToken) {
            _ = root.app.validateActiveSession()
        }
        .onChange(of: scenePhase) { _, phase in
            // Ao voltar a ativo, confere a expiração e volta ao login se preciso.
            if phase == .active { _ = root.app.validateActiveSession() }
        }
    }

    @ViewBuilder
    private func content(for session: Session) -> some View {
        switch session.perfil {
        case .colaborador:
            if let vm = root.collaborator { CollaboratorView(model: vm, attempts: root.attempts) }
        case .estabelecimento:
            if let vm = root.merchant { MerchantView(model: vm) }
        case .rh:
            if let vm = root.hr { HRView(model: vm) }
        }
    }
}

/// Fecha o teclado/foco (usado ao submeter para o recibo e o histórico ficarem visíveis).
@MainActor func dismissKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}

struct ConfigErrorView: View {
    let error: APIConfigurationError

    var body: some View {
        ContentUnavailableView(
            "Configuração inválida",
            systemImage: "exclamationmark.triangle",
            description: Text(error == .insecureURL
                ? "A URL da API precisa usar https neste build."
                : "A URL da API (API_BASE_URL) está ausente ou inválida.")
        )
    }
}

struct ErrorBanner: View {
    let message: String
    var retryTitle: String?
    /// Identificador único por tela (ex.: "login.error", "merchant.purchaseError").
    var identifier: String = "errorBanner.message"
    var retry: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(message, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.textNegative)
                .accessibilityLabel("Erro: \(message)")
                .accessibilityIdentifier(identifier)
            if let retryTitle, let retry {
                Button(retryTitle, action: retry).buttonStyle(.bordered)
            }
        }
    }
}
