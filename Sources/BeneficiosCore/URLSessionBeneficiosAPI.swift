import Foundation

/// Cliente HTTP da API de benefícios.
///
/// - Sessão `ephemeral` (sem URLCache em disco, sem cookies), timeout de 30 s
///   (o lock_timeout do backend é 5 s: o app precisa receber o 503 limpo).
/// - Nunca registra token, Authorization ou senha.
/// - Mapeamento de erros: ver `map(status:data:isLogin:)`.
public final class URLSessionBeneficiosAPI: BeneficiosAPI {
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

    public func login(username: String, password: String) async throws -> Session {
        struct Body: Encodable { let username: String; let password: String }
        struct Response: Decodable { let accessToken: String; let expiresAt: Date }
        let response: Response = try await send(
            "POST", "auth/login", body: Body(username: username, password: password),
            authenticated: false, isLogin: true
        )
        let claims = try JWTDecoder.decodeClaims(from: response.accessToken)
        return Session(accessToken: response.accessToken, expiresAt: response.expiresAt,
                       perfil: claims.perfil, userId: claims.userId)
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

    public func credit(carteiraId: UUID, valorCentavos: Int64) async throws -> CreditReceipt {
        struct Body: Encodable { let valorCentavos: Int64 }
        return try await send("POST", "carteiras/\(carteiraId.uuidString.lowercased())/creditos",
                              body: Body(valorCentavos: valorCentavos))
    }

    public func purchase(carteiraId: UUID, valorCentavos: Int64, idempotencyKey: String) async throws -> PurchaseReceipt {
        struct Body: Encodable { let carteiraId: String; let valorCentavos: Int64 }
        return try await send("POST", "compras",
                              body: Body(carteiraId: carteiraId.uuidString.lowercased(), valorCentavos: valorCentavos),
                              headers: ["Idempotency-Key": idempotencyKey])
    }

    public func reverse(compraId: Int64) async throws -> ReversalReceipt {
        try await send("POST", "compras/\(compraId)/estorno")
    }

    // MARK: Transporte

    private func send<Response: Decodable>(
        _ method: String,
        _ path: String,
        query: [URLQueryItem] = [],
        body: (any Encodable)? = nil,
        headers: [String: String] = [:],
        authenticated: Bool = true,
        isLogin: Bool = false
    ) async throws -> Response {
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
            throw Self.map(status: http.statusCode, data: data, isLogin: isLogin)
        }
        do {
            return try JSONDecoder.beneficios().decode(Response.self, from: data)
        } catch {
            throw APIError.decoding
        }
    }

    /// Mapeia status HTTP + corpo ProblemDetail (todos os campos opcionais) em `APIError`.
    /// 401: login => `invalidCredentials`; demais rotas => `sessionExpired`. 403 => `forbidden`.
    /// 503 => `lockTimeout`. Corpo não-JSON em outros status (ex.: 502 de proxy) => `server(code)`.
    static func map(status: Int, data: Data, isLogin: Bool) -> APIError {
        switch status {
        case 401: return isLogin ? .invalidCredentials : .sessionExpired
        case 403: return .forbidden
        case 503: return .lockTimeout
        default: break
        }
        guard let problem = try? JSONDecoder().decode(ProblemDetail.self, from: data) else {
            return .server(status)
        }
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
