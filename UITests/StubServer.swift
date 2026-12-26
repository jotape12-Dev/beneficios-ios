import Foundation
import Network

/// Servidor HTTP mínimo dentro do teste, em 127.0.0.1: faz as vezes do Java e do BI com respostas roteirizadas.
/// O resultado não depende de histórico, Docker nem rede.
final class StubServer: @unchecked Sendable {
    struct Reply { var status = 200; var json: String }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "stub")
    private var answers: [Reply] = []
    private var bodies: [[String: Any]] = []

    var url: String { "http://127.0.0.1:\(listener.port!.rawValue)" }
    /// Pedidos de diagnóstico recebidos, em ordem.
    var diagnoses: [[String: Any]] { queue.sync { bodies } }

    init(answers: [Reply]) throws {
        self.answers = answers
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            connection.start(queue: self.queue)
            self.read(connection, Data())
        }
        listener.start(queue: queue)
        guard ready.wait(timeout: .now() + 5) == .success else { throw URLError(.cannotConnectToHost) }
    }

    func stop() { listener.cancel() }

    private func read(_ connection: NWConnection, _ buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, done, _ in
            guard let self else { return }
            let all = buffer + (data ?? Data())
            guard let end = all.range(of: Data("\r\n\r\n".utf8)) else {
                if done { connection.cancel() } else { self.read(connection, all) }
                return
            }
            let head = String(decoding: all[..<end.lowerBound], as: UTF8.self)
            let length = head.components(separatedBy: "\r\n").first { $0.lowercased().hasPrefix("content-length:") }
                .flatMap { Int($0.split(separator: ":")[1].trimmingCharacters(in: .whitespaces)) } ?? 0
            let body = all[end.upperBound...]
            guard body.count >= length else { self.read(connection, all); return }
            let path = head.split(separator: " ").dropFirst().first.map(String.init) ?? ""
            let reply = self.reply(path: path, body: Data(body))
            let payload = Data(reply.json.utf8)
            let header = "HTTP/1.1 \(reply.status) X\r\nContent-Type: application/json\r\nContent-Length: \(payload.count)\r\nConnection: close\r\n\r\n"
            connection.send(content: Data(header.utf8) + payload, completion: .contentProcessed { _ in connection.cancel() })
        }
    }

    private func reply(path: String, body: Data) -> Reply {
        switch path.split(separator: "?").first.map(String.init) ?? "" {
        case "/auth/login": return Reply(json: Self.login)
        case "/carteiras/me/saldo":
            return Reply(json: #"[{"carteiraId":"10000000-0000-0000-0000-000000000001","categoria":"REFEICAO","saldoCentavos":5000}]"#)
        case "/carteiras/me/extrato":
            return Reply(json: #"{"content":[],"number":0,"size":20,"totalElements":0,"totalPages":0}"#)
        case "/carteiras/me/confirmacoes": return Reply(json: "[]")
        case "/carteiras/me/tentativas":
            return Reply(json: #"{"asOf":"2026-12-26T12:00:00Z","items":[],"nextCursor":null}"#)
        case "/v1/diagnoses":
            bodies.append((try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:])
            return answers.isEmpty ? Self.error(503) : answers.removeFirst()
        default: return Self.error(503) // inclui o stream: o app cai na rota normal
        }
    }

    static func error(_ code: Int) -> Reply {
        Reply(status: code, json: #"{"requestId":"ref-\#(code)","code":\#(code),"message":"Entrada inválida."}"#)
    }

    /// JWT fictício: o app só lê o perfil do conteúdo, sem conferir assinatura.
    private static var login: String {
        func part(_ text: String) -> String {
            Data(text.utf8).base64EncodedString().replacingOccurrences(of: "=", with: "")
                .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        }
        let claims = #"{"sub":"teste","perfil":"COLABORADOR","uid":"99999999-8888-7777-6666-555555555555"}"#
        let token = [part(#"{"alg":"none"}"#), part(claims), part("ficticio")].joined(separator: ".")
        return #"{"accessToken":"\#(token)","expiresAt":"2099-01-01T00:00:00Z"}"#
    }
}
