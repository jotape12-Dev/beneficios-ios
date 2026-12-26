import SwiftUI
import BeneficiosCore

struct LoginView: View {
    @Bindable var model: LoginViewModel
    var notice: String?
    /// Com letra grande a senha fica atrás do teclado: "próximo" leva o foco, e a rolagem, até ela.
    @FocusState private var passwordFocused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledField("Usuário") {
                        TextField("nome@exemplo.com", text: $model.username)
                            .textContentType(.username)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .accessibilityLabel("Usuário")
                            .submitLabel(.next)
                            .onSubmit { passwordFocused = true }
                            .accessibilityIdentifier("login.username")
                    }
                    LabeledField("Senha") {
                        SecureField("Senha", text: $model.password)
                            .textContentType(.password)
                            .focused($passwordFocused)
                            .accessibilityLabel("Senha")
                            .accessibilityIdentifier("login.password")
                    }
                }
                if let notice {
                    Section { Text(notice).foregroundStyle(.textWarning) }
                }
                if let error = model.errorMessage {
                    Section { ErrorBanner(message: error, identifier: "login.error") }
                }
                Section {
                    PrimaryButton(title: "Entrar", busyLabel: "Entrando", isBusy: model.isLoading,
                                  isEnabled: model.canSubmit, missing: "Falta preencher usuário e senha.",
                                  identifier: "login.submit") {
                        dismissKeyboard()
                        Task { await model.submit() }
                    }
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
