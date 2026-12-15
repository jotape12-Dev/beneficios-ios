import SwiftUI
import BeneficiosCore

struct LoginView: View {
    @Bindable var model: LoginViewModel
    var notice: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Usuário", text: $model.username)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityLabel("Usuário")
                    SecureField("Senha", text: $model.password)
                        .textContentType(.password)
                        .accessibilityLabel("Senha")
                }
                if let notice {
                    Section { Text(notice).foregroundStyle(.orange) }
                }
                if let error = model.errorMessage {
                    Section { ErrorBanner(message: error) }
                }
                Section {
                    Button {
                        Task { await model.submit() }
                    } label: {
                        if model.isLoading { ProgressView().accessibilityLabel("Entrando") } else { Text("Entrar") }
                    }
                    .disabled(!model.canSubmit)
                }
                Section {
                    Text("App de estudo com dados fictícios. Não é produção.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Benefícios")
        }
    }
}

#Preview {
    LoginView(model: LoginViewModel(api: MockBeneficiosAPI(), sessionStore: InMemorySessionStore()) { _ in }, notice: nil)
}
