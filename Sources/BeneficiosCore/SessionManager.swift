import Foundation

/// Mantém a sessão do app e renova o access token com o refresh ROTATIVO do Java.
///
/// Regras (SPEC §9.4: reutilizar Keychain e a política do app; sem segunda autenticação):
/// - **Uma renovação por vez (single-flight).** O refresh é rotativo e reapresentar um refresh já usado
///   revoga a família inteira no servidor; duas renovações paralelas derrubariam a sessão. Chamadas
///   concorrentes aguardam a MESMA tarefa.
/// - **Token obsoleto.** Se a requisição falhou com um access token que já foi substituído por outra
///   renovação, repete com o token atual sem renovar de novo.
/// - **Uma única repetição** após `sessionExpired`. Só `sessionExpired` dispara renovação: OTP incorreto
///   (`confirmationCodeInvalid`), 403 e demais erros passam direto.
/// - **Refresh rejeitado (401)** encerra a sessão (Keychain limpo) => novo login. Falha de rede na renovação
///   NÃO encerra a sessão (o refresh pode continuar válido) e é repassada como `.network`.
/// - **Encerramento** incrementa a geração: uma renovação em voo de uma sessão anterior é descartada e nunca
///   reinstala tokens de outro usuário.
public final class SessionManager: @unchecked Sendable {
    public typealias Refresher = @Sendable (_ refreshToken: String) async throws -> Session

    private let lock = NSLock()
    private let store: SessionStore
    private let refresher: Refresher
    private let now: @Sendable () -> Date
    private let margin: TimeInterval
    private var session: Session?
    private var generation = 0
    private var refreshTask: (generation: Int, task: Task<Session, Error>)?
    private var onEnded: [@Sendable () -> Void] = []

    public init(store: SessionStore, margin: TimeInterval = 30,
                now: @escaping @Sendable () -> Date = { Date() }, refresher: @escaping Refresher) {
        self.store = store
        self.refresher = refresher
        self.now = now
        self.margin = margin
        self.session = store.load()
    }

    /// Access token corrente (síncrono, para o `tokenProvider` do cliente HTTP).
    public var accessToken: String? { lock.withLock { session?.accessToken } }

    public var currentSession: Session? { lock.withLock { session } }

    /// Observador chamado quando a sessão termina por refresh rejeitado ou `end()`.
    public func onSessionEnded(_ handler: @escaping @Sendable () -> Void) {
        lock.withLock { onEnded.append(handler) }
    }

    /// Instala uma sessão recém-obtida (login). Invalida renovações em voo da sessão anterior.
    public func start(_ newSession: Session) throws {
        try store.save(newSession)
        lock.withLock {
            generation += 1
            refreshTask = nil
            session = newSession
        }
    }

    /// Adota em memória uma sessão JÁ persistida por quem chama (login/restauração). Invalida renovações em voo.
    public func adopt(_ newSession: Session) {
        lock.withLock {
            generation += 1
            refreshTask = nil
            session = newSession
        }
    }

    /// Esquece a sessão em memória SEM tocar no store nem avisar observadores: quem chama cuida da limpeza
    /// persistente (ex.: `AppViewModel`, que repete o `clear` e grava a marca de purga).
    public func discard() {
        lock.withLock {
            generation += 1
            refreshTask = nil
            session = nil
        }
    }

    /// Encerra localmente (logout/troca de usuário). Devolve o resultado de `store.clear()`.
    @discardableResult
    public func end() -> Bool {
        let handlers: [@Sendable () -> Void] = lock.withLock {
            generation += 1
            refreshTask = nil
            session = nil
            return onEnded
        }
        let cleared = store.clear()
        handlers.forEach { $0() }
        return cleared
    }

    /// Sessão válida agora: renova preventivamente se o access token estiver dentro da margem.
    public func validSession() async throws -> Session {
        guard let current = currentSession else { throw APIError.sessionExpired }
        if !current.isExpired(at: now(), margin: margin) { return current }
        return try await refresh(replacing: current.accessToken)
    }

    /// A renovação preventiva pode suspender enquanto o usuário troca de conta.
    private func prepareRequest() async throws -> (generation: Int, token: String) {
        let gen = currentGeneration
        let token = try await validSession().accessToken
        guard currentGeneration == gen else { throw APIError.sessionExpired }
        return (gen, token)
    }

    /// Para operações enviadas no máximo uma vez: as que consomem tentativa mesmo com 401.
    func performOnce<T: Sendable>(_ operation: @Sendable () async throws -> T) async throws -> T {
        _ = try await prepareRequest()
        return try await operation()
    }

    /// Envia no máximo uma vez. Em `sessionExpired`, renova a sessão, não repete e lança `notSent`:
    /// quem decide enviar de novo é o usuário. Renovação rejeitada encerra a sessão.
    func performOnce<T: Sendable>(renewingWith notSent: any Error, _ operation: @Sendable () async throws -> T) async throws -> T {
        let (gen, used) = try await prepareRequest()
        do {
            return try await operation()
        } catch APIError.sessionExpired {
            guard currentGeneration == gen else { throw APIError.sessionExpired }
            _ = try await refresh(replacing: used)
            throw notSent
        }
    }

    /// Executa `operation` com sessão válida; em `sessionExpired`, renova uma vez e repete uma vez.
    /// `operation` deve ler o token do `tokenProvider` (via `accessToken`) no momento do envio.
    ///
    /// A repetição só acontece se a sessão for a MESMA (geração inalterada): um 401 de uma requisição do usuário A
    /// que chega depois de logout + login de B nunca é reexecutado com o token de B.
    /// Limite: entre a checagem e o envio há uma janela curta em que uma troca de sessão faria o envio sair com o
    /// token novo (mesma janela do `tokenProvider` anterior); o servidor continua autorizando por token.
    public func perform<T: Sendable>(_ operation: @Sendable () async throws -> T) async throws -> T {
        let (gen, used) = try await prepareRequest()
        do {
            return try await operation()
        } catch APIError.sessionExpired {
            guard currentGeneration == gen else { throw APIError.sessionExpired }
            _ = try await refresh(replacing: used)
            guard currentGeneration == gen else { throw APIError.sessionExpired }
            return try await operation()
        }
    }

    private var currentGeneration: Int { lock.withLock { generation } }

    /// Renova se `staleAccessToken` ainda for o token corrente; senão devolve a sessão já renovada.
    public func refresh(replacing staleAccessToken: String) async throws -> Session {
        let started: (task: Task<Session, Error>, generation: Int)? = try lock.withLock {
            guard let current = session else { throw APIError.sessionExpired }
            if current.accessToken != staleAccessToken { return (Task { current }, generation) }
            if let running = refreshTask, running.generation == generation { return (running.task, running.generation) }
            guard current.canRefresh(at: now(), margin: margin), let token = current.refreshToken else {
                return nil // sem refresh utilizável: sessão morta
            }
            let refresher = self.refresher
            let task = Task { try await refresher(token) }
            refreshTask = (generation, task)
            return (task, generation)
        }
        guard let (task, gen) = started else {
            end()
            throw APIError.sessionExpired
        }

        do {
            let renewed = try await task.value
            enum Install { case stale, alreadyInstalled, installed, identityMismatch }
            let outcome: Install = lock.withLock {
                guard generation == gen else { return .stale }
                if refreshTask?.generation == gen { refreshTask = nil }
                if session?.accessToken == renewed.accessToken { return .alreadyInstalled }
                guard session?.userId == renewed.userId else { return .identityMismatch }
                session = renewed
                return .installed
            }
            switch outcome {
            case .stale:
                throw APIError.sessionExpired // sessão encerrada/trocada durante a renovação: não encerra a nova
            case .identityMismatch:
                end() // identidade divergente: encerra já (memória + Keychain + observadores), por segurança
                throw APIError.sessionExpired
            case .alreadyInstalled:
                return renewed // outro chamador da mesma tarefa já instalou e persistiu
            case .installed:
                try? store.save(renewed) // Keychain falhou: a sessão segue em memória; no próximo boot, novo login.
                return renewed
            }
        } catch APIError.sessionExpired {
            let isCurrent = lock.withLock { generation == gen }
            if isCurrent { end() }
            throw APIError.sessionExpired
        } catch {
            lock.withLock { if refreshTask?.generation == gen { refreshTask = nil } }
            throw error
        }
    }
}
