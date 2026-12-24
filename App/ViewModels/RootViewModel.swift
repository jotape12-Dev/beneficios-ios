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
    /// Tentativas + diagnóstico do colaborador; recriado por sessão e descartado no logout.
    private(set) var attempts: AttemptsViewModel?
    private let diagnosisRunner: DiagnosisRunner?
    private let merchantsAPI: (any MerchantsAPI)?
    private let reportsAPI: (any ReportsAPI)?
    private(set) var merchant: MerchantViewModel?
    private(set) var hr: HRViewModel?
    private var builtFor: UUID?

    init(api: any BeneficiosAPI, sessionStore: any SessionStore, now: @escaping () -> Date = Date.init,
         defaults: UserDefaults = .standard, sessionManager: SessionManager? = nil, sessionAPI: (any SessionAPI)? = nil,
         diagnosis: DiagnosisRunner? = nil, merchants: (any MerchantsAPI)? = nil,
         reports: (any ReportsAPI)? = nil) {
        self.api = api
        self.diagnosisRunner = diagnosis
        self.merchantsAPI = merchants
        self.reportsAPI = reports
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
        var info = Bundle.main.infoDictionary ?? [:]
        let store = KeychainSessionStore()
        #if DEBUG
        // Somente Debug (XCUITest contra stack local): destino por variável de lançamento e sessão limpa.
        let env = ProcessInfo.processInfo.environment
        for key in ["API_BASE_URL", "DIAGNOSIS_BASE_URL"] {
            if let value = env["BENEFICIOS_" + key] { info[key] = value }
        }
        if ProcessInfo.processInfo.arguments.contains("-uiTestResetSession") { _ = store.clear() }
        #endif
        let base: URL
        do { base = try APIConfiguration.baseURL(infoDictionary: info) }
        catch let error as APIConfigurationError { return .failure(error) }
        catch { return .failure(.missingOrInvalidURL) }
        let (api, auth) = AuthenticatedBeneficiosAPI.live(baseURL: base, store: store)
        // Diagnóstico opcional: sem DIAGNOSIS_BASE_URL válida, "Entender esta compra" não aparece.
        let intelligence = APIConfiguration.diagnosisBaseURL(infoDictionary: info).map {
            AuthenticatedDiagnosisAPI.live(baseURL: $0, sessions: api.sessions)
        }
        var diagnosisAPI: (any DiagnosisAPI)? = intelligence
        #if DEBUG
        // Só XCUITest: atraso para exercitar "Cancelar" de forma determinística (modo regras responde em ms).
        if let ms = env["BENEFICIOS_UITEST_DIAGNOSIS_DELAY_MS"].flatMap(UInt64.init), ms > 0, let inner = diagnosisAPI {
            diagnosisAPI = UITestDelayedDiagnosisAPI(base: inner, delayNanoseconds: ms * 1_000_000)
        }
        #endif
        return .success(RootViewModel(api: api, sessionStore: store, sessionManager: api.sessions, sessionAPI: auth,
                                      diagnosis: diagnosisAPI.map { DiagnosisRunner(api: $0) }, merchants: intelligence,
                                      reports: intelligence))
    }

    func buildRoleModels() {
        guard let session = app.session else { return }
        guard builtFor != session.userId || collaborator == nil && merchant == nil && hr == nil else { return }
        builtFor = session.userId
        // U2: o 401 só vale para a sessão que originou a requisição.
        let origin = session
        let expired: () -> Void = { [weak self] in self?.app.handleSessionExpired(from: origin) }
        collaborator = nil; merchant = nil; hr = nil; attempts?.reset(); attempts = nil
        switch session.perfil {
        case .colaborador:
            collaborator = CollaboratorViewModel(api: api, onSessionExpired: expired)
            if let attemptsAPI = api as? any AttemptsAPI {
                attempts = AttemptsViewModel(api: attemptsAPI, diagnosis: diagnosisRunner, merchants: merchantsAPI,
                                             reports: reportsAPI,
                                             onSessionExpired: expired)
            }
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
        attempts?.reset()
        collaborator = nil; merchant = nil; hr = nil; attempts = nil; builtFor = nil
        login.password = ""
    }
}

#if DEBUG
/// Só Debug/XCUITest: atrasa cada consulta de diagnóstico (cancelável) antes de delegar ao serviço real.
struct UITestDelayedDiagnosisAPI: DiagnosisAPI {
    let base: any DiagnosisAPI
    let delayNanoseconds: UInt64

    func diagnose(_ request: DiagnosisRequest) async throws -> DiagnosisResponse {
        try await Task.sleep(nanoseconds: delayNanoseconds)
        return try await base.diagnose(request)
    }

    func diagnoseStream(_ request: DiagnosisRequest) -> AsyncThrowingStream<DiagnosisStreamEvent, Error> {
        let base = self.base, delay = delayNanoseconds
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await Task.sleep(nanoseconds: delay)
                    for try await event in base.diagnoseStream(request) { continuation.yield(event) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func candidateAttempts(_ query: AttemptQuery) async throws -> DiagnosisAttemptsPage {
        try await base.candidateAttempts(query)
    }
}
#endif
