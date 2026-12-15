import Foundation
import Observation
import BeneficiosCore

/// Composição: cria API, armazenamento de sessão e ViewModels por papel.
@MainActor
@Observable
final class RootViewModel {
    let api: any BeneficiosAPI
    let sessionStore: any SessionStore
    /// Revogação do refresh no servidor ao sair (best-effort; o estado local é limpo antes, sempre).
    private let sessionAPI: (any SessionAPI)?
    private let sessionManager: SessionManager?
    let app: AppViewModel
    private(set) var login: LoginViewModel!
    private(set) var collaborator: CollaboratorViewModel?
    private(set) var merchant: MerchantViewModel?
    private(set) var hr: HRViewModel?
    private var builtFor: UUID?

    init(api: any BeneficiosAPI, sessionStore: any SessionStore, now: @escaping () -> Date = Date.init,
         defaults: UserDefaults = .standard, sessionManager: SessionManager? = nil, sessionAPI: (any SessionAPI)? = nil) {
        self.api = api
        self.sessionStore = sessionStore
        self.sessionAPI = sessionAPI
        self.sessionManager = sessionManager
        self.app = AppViewModel(sessionStore: sessionStore, nowProvider: now, defaults: defaults,
                                sessionManager: sessionManager)
        self.login = LoginViewModel(api: api, sessionStore: sessionStore) { [weak self] session in
            self?.app.didLogin(session: session)
            self?.buildRoleModels()
        }
        app.onSessionEnded = { [weak self] in self?.tearDown() }
        buildRoleModels()
    }

    /// Instância real: Keychain + URLSessionBeneficiosAPI. A URL vem de APIConfiguration (https
    /// obrigatório fora de Debug); configuração inválida NÃO cai em localhost: devolve erro para a UI.
    static func live() -> Result<RootViewModel, APIConfigurationError> {
        let base: URL
        do { base = try APIConfiguration.baseURL() }
        catch let error as APIConfigurationError { return .failure(error) }
        catch { return .failure(.missingOrInvalidURL) }
        let store = KeychainSessionStore()
        let (api, auth) = AuthenticatedBeneficiosAPI.live(baseURL: base, store: store)
        return .success(RootViewModel(api: api, sessionStore: store, sessionManager: api.sessions, sessionAPI: auth))
    }

    func buildRoleModels() {
        guard let session = app.session else { return }
        guard builtFor != session.userId || collaborator == nil && merchant == nil && hr == nil else { return }
        builtFor = session.userId
        // U2: o 401 só vale para a sessão que originou a requisição.
        let origin = session
        let expired: () -> Void = { [weak self] in self?.app.handleSessionExpired(from: origin) }
        collaborator = nil; merchant = nil; hr = nil
        switch session.perfil {
        case .colaborador: collaborator = CollaboratorViewModel(api: api, onSessionExpired: expired)
        case .estabelecimento: merchant = MerchantViewModel(api: api, onSessionExpired: expired)
        case .rh: hr = HRViewModel(api: api, onSessionExpired: expired)
        }
    }

    func logout() {
        let refreshToken = sessionManager?.currentSession?.refreshToken
        app.logout()
        if let refreshToken, let sessionAPI {
            Task.detached { try? await sessionAPI.logout(refreshToken: refreshToken) }
        }
    }

    private func tearDown() {
        merchant?.resetPurchaseAttempt()
        collaborator = nil; merchant = nil; hr = nil; builtFor = nil
        login.password = ""
    }
}
