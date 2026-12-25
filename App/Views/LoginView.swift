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
                        .accessibilityIdentifier("login.username")
                    SecureField("Senha", text: $model.password)
                        .textContentType(.password)
                        .accessibilityLabel("Senha")
                        .accessibilityIdentifier("login.password")
                }
                if let notice {
                    Section { Text(notice).foregroundStyle(.textWarning) }
                }
                if let error = model.errorMessage {
                    Section { ErrorBanner(message: error, identifier: "login.error") }
                }
                Section {
                    Button {
                        dismissKeyboard()
                        Task { await model.submit() }
                    } label: {
                        if model.isLoading { ProgressView().accessibilityLabel("Entrando") } else { Text("Entrar") }
                    }
                    .disabled(!model.canSubmit)
                    .accessibilityIdentifier("login.submit")
                }
                Section {
                    Text("App de estudo com dados fictícios. Não é produção.")
                        .font(.footnote).foregroundStyle(.textSecondary)
                }
            }
            .navigationTitle("Benefícios")
        }
    }
}

#Preview {
    LoginView(model: LoginViewModel(api: MockBeneficiosAPI(), sessionStore: InMemorySessionStore()) { _ in }, notice: nil)
}
