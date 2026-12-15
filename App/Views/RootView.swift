import SwiftUI
import BeneficiosCore

struct RootView: View {
    @Bindable var root: RootViewModel

    var body: some View {
        Group {
            if let session = root.app.session {
                NavigationStack {
                    content(for: session)
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("Sair") { root.logout() }
                                    .accessibilityLabel("Sair da conta")
                            }
                        }
                }
            } else {
                LoginView(model: root.login, notice: root.app.sessionNotice)
            }
        }
        .task(id: root.app.session?.accessToken) {
            _ = root.app.validateActiveSession()
        }
    }

    @ViewBuilder
    private func content(for session: Session) -> some View {
        switch session.perfil {
        case .colaborador:
            if let vm = root.collaborator { CollaboratorView(model: vm) }
        case .estabelecimento:
            if let vm = root.merchant { MerchantView(model: vm) }
        case .rh:
            if let vm = root.hr { HRView(model: vm) }
        }
    }
}

struct ErrorBanner: View {
    let message: String
    var retryTitle: String?
    var retry: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(message, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.red)
                .accessibilityLabel("Erro: \(message)")
            if let retryTitle, let retry {
                Button(retryTitle, action: retry).buttonStyle(.bordered)
            }
        }
    }
}
