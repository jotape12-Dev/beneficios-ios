import Foundation
import Observation
import BeneficiosCore

@MainActor
@Observable
final class LoginViewModel {
    private let api: any BeneficiosAPI
    private let sessionStore: any SessionStore
    private let onAuthenticated: (Session) -> Void

    var username: String = ""
    var password: String = ""
    private(set) var isLoading: Bool = false
    private(set) var errorMessage: String?

    init(
        api: any BeneficiosAPI,
        sessionStore: any SessionStore,
        onAuthenticated: @escaping (Session) -> Void
    ) {
        self.api = api
        self.sessionStore = sessionStore
        self.onAuthenticated = onAuthenticated
    }

    var canSubmit: Bool {
        !isLoading &&
        !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !password.isEmpty
    }

    func submit() async {
        guard !isLoading else { return }
        let trimmedUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedUser.isEmpty, !password.isEmpty else {
            errorMessage = "Informe usuário e senha para entrar."
            return
        }

        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let session = try await api.login(username: trimmedUser, password: password)
            do {
                try sessionStore.save(session)
            } catch {
                errorMessage = "Não foi possível guardar a sessão com segurança. Tente de novo."
                return
            }
            password = ""
            onAuthenticated(session)
        } catch {
            errorMessage = ErrorMessageMapper.message(for: error, context: .login)
        }
    }
}
