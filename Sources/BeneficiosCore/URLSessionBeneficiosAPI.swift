import Foundation

/// Cliente HTTP da API de benefícios.
///
/// - Sessão `ephemeral` (sem URLCache em disco, sem cookies), timeout de 30 s
///   (o lock_timeout do backend é 5 s: o app precisa receber o 503 limpo).
/// - Nunca registra token, Authorization ou senha.
/// - Mapeamento de erros: ver `map(status:data:route:)` — depende da ROTA (401 da confirmação de OTP ≠ sessão).
public final class URLSessionBeneficiosAPI: BeneficiosAPI, SessionAPI, PurchaseConfirmationAPI, AttemptsAPI, SalesAPI {
    /// Contexto de mapeamento de erro por rota.
    enum ErrorRoute: Equatable {
        case general
        case login
        case refresh
        case confirmation
    }

    /// Este detalhe permite mostrar uma mensagem específica. Outros 401 da confirmação são
    /// ambíguos e o decorador autenticado os trata sem repetir o POST nem encerrar a sessão.
    static let confirmationCodeInvalidDetail = "Código de confirmação inválido"

    public let baseURL: URL
    /// Interno (visível a `@testable`): permite testar a configuração da sessão padrão sem reflexão.
    let session: URLSession
    private let tokenProvider: @Sendable () -> String?

    public static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 60
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        return URLSession(configuration: configuration)
    }

    public init(
        baseURL: URL,
        session: URLSession = URLSessionBeneficiosAPI.makeSession(),
        tokenProvider: @escaping @Sendable () -> String? = { nil }
    ) {
        #if !DEBUG
        precondition(baseURL.scheme?.lowercased() == "https", "API_BASE_URL deve ser https fora de Debug")
        #endif
        self.baseURL = baseURL
        self.session = session
        self.tokenProvider = tokenProvider
    }

    // MARK: BeneficiosAPI

    private struct TokenResponse: Decodable {
        let accessToken: String
        let expiresAt: Date
        let refreshToken: String?
        let refreshExpiresAt: Date?
    }

    public func login(username: String, password: String) async throws -> Session {
        struct Body: Encodable { let username: String; let password: String }
        let response: TokenResponse = try await send(
            "POST", "auth/login", body: Body(username: username, password: password),
            authenticated: false, route: .login
        )
        return try Self.session(from: response)
    }

    // MARK: SessionAPI

    public func refresh(refreshToken: String) async throws -> Session {
        struct Body: Encodable { let refreshToken: String }
        let response: TokenResponse = try await send(
            "POST", "auth/refresh", body: Body(refreshToken: refreshToken), authenticated: false, route: .refresh
        )
        return try Self.session(from: response)
    }

    public func logout(refreshToken: String) async throws {
        struct Body: Encodable { let refreshToken: String }
        _ = try await sendRaw("POST", "auth/logout", body: Body(refreshToken: refreshToken),
                              authenticated: false, route: .refresh)
    }

    private static func session(from response: TokenResponse) throws -> Session {
        let claims = try JWTDecoder.decodeClaims(from: response.accessToken)
        return Session(accessToken: response.accessToken, expiresAt: response.expiresAt,
                       perfil: claims.perfil, userId: claims.userId,
                       refreshToken: response.refreshToken, refreshExpiresAt: response.refreshExpiresAt)
    }

    public func balances() async throws -> [WalletBalance] {
        try await send("GET", "carteiras/me/saldo")
    }

    public func statement(page: Int, size: Int) async throws -> StatementPage {
        try await send("GET", "carteiras/me/extrato", query: [
            URLQueryItem(name: "page", value: String(page)),
            URLQueryItem(name: "size", value: String(size))
        ])
    }

    public func credit(carteiraId: UUID, valorCentavos: Int64, idempotencyKey: String) async throws -> CreditReceipt {
        struct Body: Encodable { let valorCentavos: Int64 }
        return try await send("POST", "carteiras/\(carteiraId.uuidString.lowercased())/creditos",
                              body: Body(valorCentavos: valorCentavos),
                              headers: ["Idempotency-Key": idempotencyKey])
    }

    public func purchase(carteiraId: UUID, valorCentavos: Int64, idempotencyKey: String) async throws -> PurchaseResult {
        struct Body: Encodable { let carteiraId: String; let valorCentavos: Int64 }
        let (status, data) = try await sendRaw(
            "POST", "compras",
            body: Body(carteiraId: carteiraId.uuidString.lowercased(), valorCentavos: valorCentavos),
            headers: ["Idempotency-Key": idempotencyKey])
        // 202 = pendência (sem débito); qualquer outro 2xx precisa ser um recibo de débito.
        if status == 202 { return .pending(try Self.decode(PendingPurchase.self, from: data)) }
        return .approved(try Self.decode(PurchaseReceipt.self, from: data))
    }

    // MARK: PurchaseConfirmationAPI

    public func confirmations() async throws -> [PendingConfirmation] {
        try await send("GET", "carteiras/me/confirmacoes")
    }

    public func confirmPurchase(pendingId: UUID, code: String) async throws -> PurchaseReceipt {
        struct Body: Encodable { let codigo: String }
        return try await send("POST", "compras/\(pendingId.uuidString.lowercased())/confirmar",
                              body: Body(codigo: code), route: .confirmation)
    }

    // MARK: AttemptsAPI

    public func attempts(_ query: AttemptQuery) async throws -> AttemptPage {
        try await send("GET", "carteiras/me/tentativas", query: query.queryItems)
    }

    public func attempt(id: UUID) async throws -> AttemptDetail {
        try await send("GET", "carteiras/me/tentativas/\(id.uuidString.lowercased())")
    }

    public func reverse(compraId: Int64) async throws -> ReversalReceipt {
        try await send("POST", "compras/\(compraId)/estorno")
    }

    // MARK: SalesAPI

    public func sales(page: Int, size: Int) async throws -> SalesPage {
        try await send("GET", "estabelecimentos/me/vendas", query: [
            URLQueryItem(name: "page", value: String(page)),
            URLQueryItem(name: "size", value: String(size))
        ])
    }

    // MARK: Transporte

    private func send<Response: Decodable>(
        _ method: String,
        _ path: String,
        query: [URLQueryItem] = [],
        body: (any Encodable)? = nil,
        headers: [String: String] = [:],
        authenticated: Bool = true,
        route: ErrorRoute = .general
    ) async throws -> Response {
        let (_, data) = try await sendRaw(method, path, query: query, body: body, headers: headers,
                                          authenticated: authenticated, route: route)
        return try Self.decode(Response.self, from: data)
    }

    private static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder.beneficios().decode(T.self, from: data)
        } catch {
            throw APIError.decoding
        }
    }

    /// Envia e devolve (status 2xx, corpo). Erros HTTP já mapeados para `APIError`.
    private func sendRaw(
        _ method: String,
        _ path: String,
        query: [URLQueryItem] = [],
        body: (any Encodable)? = nil,
        headers: [String: String] = [:],
        authenticated: Bool = true,
        route: ErrorRoute = .general
    ) async throws -> (Int, Data) {
        var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)
        if !query.isEmpty { components?.queryItems = query }
        guard let url = components?.url else { throw APIError.network }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if authenticated, let token = tokenProvider() {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(AnyEncodable(body))
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw APIError.network
        }
        guard let http = response as? HTTPURLResponse else { throw APIError.server(0) }

        guard (200..<300).contains(http.statusCode) else {
            throw Self.map(status: http.statusCode, data: data, route: route)
        }
        return (http.statusCode, data)
    }

    /// Compatibilidade com testes/chamadas anteriores.
    static func map(status: Int, data: Data, isLogin: Bool) -> APIError {
        map(status: status, data: data, route: isLogin ? .login : .general)
    }

    /// Mapeia status HTTP + corpo ProblemDetail (todos os campos opcionais) em `APIError`, por rota.
    /// - 401: login => `invalidCredentials`; confirmação com detail de OTP incorreto => `confirmationCodeInvalid`;
    ///   demais (inclusive refresh rejeitado) => `sessionExpired`.
    /// - Confirmação: 409 => `confirmationExpired`; 423 => `confirmationExhausted`.
    /// - 403 => `forbidden`; 503 => `lockTimeout`. Corpo não-JSON em outros status (ex.: 502) => `server(code)`.
    static func map(status: Int, data: Data, route: ErrorRoute) -> APIError {
        let problem = try? JSONDecoder().decode(ProblemDetail.self, from: data)
        switch status {
        case 401:
            if route == .login { return .invalidCredentials }
            if route == .confirmation, sanitize(problem?.detail) == confirmationCodeInvalidDetail {
                return .confirmationCodeInvalid
            }
            return .sessionExpired
        case 403: return .forbidden
        case 503: return .lockTimeout
        case 409 where route == .confirmation: return .confirmationExpired
        case 423 where route == .confirmation: return .confirmationExhausted
        default: break
        }
        guard let problem else { return .server(status) }
        let detail = sanitize(problem.detail)
        switch status {
        case 400: return .validation(detail)
        case 404: return .notFound(detail)
        case 409: return .conflict(detail)
        case 422: return .unprocessable(detail)
        default: return .server(status)
        }
    }

    private static func sanitize(_ text: String?) -> String {
        guard let text else { return "" }
        let cleaned = String(text.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(cleaned.prefix(200))
    }
}

private struct AnyEncodable: Encodable {
    let value: any Encodable
    init(_ value: any Encodable) { self.value = value }
    func encode(to encoder: Encoder) throws { try value.encode(to: encoder) }
}
