import Foundation
import Observation
import BeneficiosCore

/// Composição: cria API, armazenamento de sessão e ViewModels por papel.
@MainActor
@Observable
final class RootViewModel {
    let api: any BeneficiosAPI
    let sessionStore: any SessionStore
    let app: AppViewModel
    private(set) var login: LoginViewModel!
    private(set) var collaborator: CollaboratorViewModel?
    private(set) var merchant: MerchantViewModel?
    private(set) var hr: HRViewModel?
    private var builtFor: UUID?

    init(api: any BeneficiosAPI, sessionStore: any SessionStore, now: @escaping () -> Date = Date.init) {
        self.api = api
        self.sessionStore = sessionStore
        self.app = AppViewModel(sessionStore: sessionStore, nowProvider: now)
        self.login = LoginViewModel(api: api, sessionStore: sessionStore) { [weak self] session in
            self?.app.didLogin(session: session)
            self?.buildRoleModels()
        }
        app.onSessionEnded = { [weak self] in self?.tearDown() }
        buildRoleModels()
    }

    /// Instância real: Keychain + URLSessionBeneficiosAPI; API_BASE_URL vem do Info.plist (xcconfig).
    static func live() -> RootViewModel {
        let store = KeychainSessionStore()
        let urlString = Bundle.main.object(forInfoDictionaryKey: "API_BASE_URL") as? String ?? "http://localhost:8080"
        let base = URL(string: urlString) ?? URL(string: "http://localhost:8080")!
        let api = URLSessionBeneficiosAPI(baseURL: base, tokenProvider: { store.load()?.accessToken })
        return RootViewModel(api: api, sessionStore: store)
    }

    func buildRoleModels() {
        guard let session = app.session else { return }
        guard builtFor != session.userId || collaborator == nil && merchant == nil && hr == nil else { return }
        builtFor = session.userId
        let expired: () -> Void = { [weak self] in self?.app.handleSessionExpired() }
        collaborator = nil; merchant = nil; hr = nil
        switch session.perfil {
        case .colaborador: collaborator = CollaboratorViewModel(api: api, onSessionExpired: expired)
        case .estabelecimento: merchant = MerchantViewModel(api: api, onSessionExpired: expired)
        case .rh: hr = HRViewModel(api: api, onSessionExpired: expired)
        }
    }

    func logout() { app.logout() }

    private func tearDown() {
        merchant?.resetPurchaseAttempt()
        collaborator = nil; merchant = nil; hr = nil; builtFor = nil
        login.password = ""
    }
}
