import Foundation

public enum DiagnosisStreamEvent: Equatable, Sendable {
    /// Progresso genérico (`stage: CHECKING`); o app só mostra "verificando".
    case progress(requestId: String)
    case result(DiagnosisResponse)
}

public protocol DiagnosisAPI: Sendable {
    func diagnose(_ request: DiagnosisRequest) async throws -> DiagnosisResponse
    /// SSE. Erros ANTES do stream (401/403/404/422/429/503) chegam como `throw` do HTTP; evento `error` vira `throw`;
    /// fim sem `result`/`error` => `DiagnosisError.connectionDropped`.
    func diagnoseStream(_ request: DiagnosisRequest) -> AsyncThrowingStream<DiagnosisStreamEvent, Error>
    func candidateAttempts(_ query: AttemptQuery) async throws -> DiagnosisAttemptsPage
}

/// Cliente HTTP do serviço de diagnóstico. Envia SOMENTE pergunta, seletor, locale e cursor; o Bearer é o mesmo
/// JWT do Java (o serviço repassa ao Java para autorizar). Nunca envia OTP, senha, Idempotency-Key ou extrato.
public final class URLSessionDiagnosisAPI: DiagnosisAPI, @unchecked Sendable {
    private let baseURL: URL
    private let session: URLSession
    private let tokenProvider: @Sendable () -> String?

    public init(baseURL: URL, session: URLSession = URLSessionBeneficiosAPI.makeSession(),
                tokenProvider: @escaping @Sendable () -> String?) {
        self.baseURL = baseURL
        self.session = session
        self.tokenProvider = tokenProvider
    }

    public func diagnose(_ request: DiagnosisRequest) async throws -> DiagnosisResponse {
        let (data, status) = try await send(try makeRequest("POST", "v1/diagnoses", body: request.jsonBody))
        guard status == 200 else { throw Self.map(status: status, data: data) }
        return try Self.decode(DiagnosisResponse.self, data)
    }

    public func candidateAttempts(_ query: AttemptQuery) async throws -> DiagnosisAttemptsPage {
        try await get("v1/attempts", query: query.queryItems)
    }

    func get<T: Decodable>(_ path: String, query: [URLQueryItem]) async throws -> T {
        let (data, status) = try await send(try makeRequest("GET", path, query: query))
        guard status == 200 else { throw Self.map(status: status, data: data) }
        return try Self.decode(T.self, data)
    }

    public func diagnoseStream(_ request: DiagnosisRequest) -> AsyncThrowingStream<DiagnosisStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var urlRequest = try self.makeRequest("POST", "v1/diagnoses/stream", body: request.jsonBody)
                    urlRequest.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    let (bytes, response): (URLSession.AsyncBytes, URLResponse)
                    do { (bytes, response) = try await self.session.bytes(for: urlRequest) }
                    catch { throw Self.transport(error) }
                    guard let http = response as? HTTPURLResponse else { throw DiagnosisError.network }
                    guard http.statusCode == 200 else {
                        var data = Data()
                        for try await byte in bytes { data.append(byte); if data.count > 64 * 1024 { break } }
                        let error = Self.map(status: http.statusCode, data: data)
                        if case DiagnosisError.unavailable = error { throw DiagnosisError.streamUnavailable }
                        throw error
                    }
                    var parser = SSEParser()
                    var finished = false
                    do {
                        for try await byte in bytes {
                            guard let event = parser.feed(byte) else { continue }
                            if try Self.handle(event, continuation) { finished = true; break }
                        }
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch let error as URLError where error.code == .cancelled {
                        throw CancellationError()
                    } catch let error as DiagnosisError {
                        throw error
                    } catch let error as APIError {
                        throw error
                    } catch {
                        throw DiagnosisError.connectionDropped
                    }
                    try Task.checkCancellation()
                    if !finished, let event = parser.finish(), try Self.handle(event, continuation) { finished = true }
                    guard finished else { throw DiagnosisError.connectionDropped }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Devolve true quando o evento é terminal (`result`).
    private static func handle(_ event: SSEParser.Event,
                               _ continuation: AsyncThrowingStream<DiagnosisStreamEvent, Error>.Continuation) throws -> Bool {
        let data = Data(event.data.utf8)
        switch event.name {
        case "progress":
            struct Progress: Decodable { let requestId: String }
            continuation.yield(.progress(requestId: try decode(Progress.self, data).requestId))
            return false
        case "result":
            continuation.yield(.result(try decode(DiagnosisResponse.self, data)))
            return true
        case "error":
            let body = try decode(DiagnosisErrorBody.self, data)
            throw map(status: body.code, data: data)
        default:
            return false // evento desconhecido: ignora (compatibilidade futura)
        }
    }

    // MARK: transporte

    func makeRequest(_ method: String, _ path: String, body: [String: Any]? = nil,
                             query: [URLQueryItem] = []) throws -> URLRequest {
        var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query }
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        }
        // Sem token não há sessão: falha como 401 local, sem ir à rede.
        guard let token = tokenProvider() else { throw APIError.sessionExpired }
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return request
    }

    func send(_ request: URLRequest) async throws -> (Data, Int) {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw DiagnosisError.network }
            return (data, http.statusCode)
        } catch let error as DiagnosisError {
            throw error
        } catch {
            throw Self.transport(error)
        }
    }

    private static func transport(_ error: Error) -> Error {
        if error is CancellationError || (error as? URLError)?.code == .cancelled { return CancellationError() }
        return DiagnosisError.network
    }

    private static func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do { return try JSONDecoder.beneficios().decode(T.self, from: data) }
        catch { throw DiagnosisError.decoding }
    }

    static func map(status: Int, data: Data) -> Error {
        struct LooseError: Decodable { let requestId: String?; let message: String? }
        let body = try? JSONDecoder().decode(LooseError.self, from: data)
        let id = body?.requestId
        switch status {
        case 401: return APIError.sessionExpired
        case 403: return DiagnosisError.forbidden(requestId: id)
        case 404: return DiagnosisError.notFound(requestId: id)
        case 422: return DiagnosisError.invalidInput(message: String((body?.message ?? "Entrada inválida.").prefix(200)), requestId: id)
        case 429: return DiagnosisError.rateLimited(requestId: id)
        case 503: return DiagnosisError.unavailable(requestId: id)
        default: return DiagnosisError.server(status)
        }
    }
}

/// Parser SSE mínimo (WHATWG): linhas `event:`/`data:`, despacho na linha vazia, comentários `:` ignorados,
/// `\n`, `\r\n` e `\r` como fim de linha. Não usa `AsyncBytes.lines`, que descarta as linhas vazias.
struct SSEParser {
    struct Event: Equatable { let name: String; let data: String }

    private var line = [UInt8]()
    private var name = ""
    private var dataLines: [String] = []
    private var lastWasCR = false

    mutating func feed(_ byte: UInt8) -> Event? {
        if byte == 0x0A, lastWasCR { lastWasCR = false; return nil }
        lastWasCR = byte == 0x0D
        guard byte == 0x0A || byte == 0x0D else { line.append(byte); return nil }
        let text = String(decoding: line, as: UTF8.self)
        line.removeAll(keepingCapacity: true)
        return process(text)
    }

    /// Fim do corpo: despacha um evento completo pendente (sem linha vazia final ele é descartado pela spec).
    mutating func finish() -> Event? {
        if !line.isEmpty { _ = process(String(decoding: line, as: UTF8.self)); line.removeAll() }
        return nil
    }

    private mutating func process(_ text: String) -> Event? {
        if text.isEmpty {
            defer { name = ""; dataLines = [] }
            guard !dataLines.isEmpty else { return nil }
            return Event(name: name.isEmpty ? "message" : name, data: dataLines.joined(separator: "\n"))
        }
        if text.hasPrefix(":") { return nil }
        let (field, value): (Substring, Substring)
        if let colon = text.firstIndex(of: ":") {
            field = text[..<colon]
            var v = text[text.index(after: colon)...]
            if v.hasPrefix(" ") { v = v.dropFirst() }
            value = v
        } else {
            field = Substring(text); value = ""
        }
        switch field {
        case "event": name = String(value)
        case "data": dataLines.append(String(value))
        default: break
        }
        return nil
    }
}

/// Política do app para um diagnóstico: tenta o stream; se o stream estiver desligado (503 antes de abrir) ou a
/// conexão cair sem resultado, refaz pela rota normal. O resultado parcial anterior é descartado (só `result` conta).
/// Evento `error` é resposta definitiva do serviço: não há repetição.
public struct DiagnosisRunner: Sendable {
    private let api: any DiagnosisAPI
    private let streaming: Bool

    public init(api: any DiagnosisAPI, streaming: Bool = true) {
        self.api = api
        self.streaming = streaming
    }

    /// Uma consulta pela rota normal, sem stream e sem refazer em caso de falha. Um 401 ainda segue a política
    /// de sessão: renova e repete, porque o serviço não chegou a atender o pedido.
    public func runOnce(_ request: DiagnosisRequest) async throws -> DiagnosisResponse {
        try await api.diagnose(request)
    }

    public func run(_ request: DiagnosisRequest,
                    onProgress: @Sendable () async -> Void = {}) async throws -> DiagnosisResponse {
        guard streaming else { return try await api.diagnose(request) }
        do {
            for try await event in api.diagnoseStream(request) {
                switch event {
                case .progress: await onProgress()
                case .result(let response): return response
                }
            }
            // Iteração encerrada sem resultado: pode ser cancelamento do usuário (o stream termina em silêncio).
            try Task.checkCancellation()
            throw DiagnosisError.connectionDropped
        } catch DiagnosisError.streamUnavailable {
            try Task.checkCancellation()
            return try await api.diagnose(request)
        } catch DiagnosisError.connectionDropped {
            // Cancelamento pelo usuário NUNCA repete a chamada pela rota normal.
            try Task.checkCancellation()
            return try await api.diagnose(request)
        }
    }
}

/// Aplica a política de sessão (refresh + uma repetição após 401) ao diagnóstico.
public final class AuthenticatedDiagnosisAPI: DiagnosisAPI, @unchecked Sendable {
    let base: any DiagnosisAPI
    let sessions: SessionManager

    public init(base: any DiagnosisAPI, sessions: SessionManager) {
        self.base = base
        self.sessions = sessions
    }

    public static func live(baseURL: URL, sessions: SessionManager,
                            session: URLSession = URLSessionBeneficiosAPI.makeSession()) -> AuthenticatedDiagnosisAPI {
        let raw = URLSessionDiagnosisAPI(baseURL: baseURL, session: session, tokenProvider: { sessions.accessToken })
        return AuthenticatedDiagnosisAPI(base: raw, sessions: sessions)
    }

    public func diagnose(_ request: DiagnosisRequest) async throws -> DiagnosisResponse {
        try await sessions.perform { try await self.base.diagnose(request) }
    }

    public func candidateAttempts(_ query: AttemptQuery) async throws -> DiagnosisAttemptsPage {
        try await sessions.perform { try await self.base.candidateAttempts(query) }
    }

    /// 401 só ocorre antes de o stream abrir (resposta HTTP), então repetir o stream inteiro é seguro.
    public func diagnoseStream(_ request: DiagnosisRequest) -> AsyncThrowingStream<DiagnosisStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await self.sessions.perform {
                        for try await event in self.base.diagnoseStream(request) { continuation.yield(event) }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
