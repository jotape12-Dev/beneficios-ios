import Foundation

public enum APIError: Error, Equatable, Sendable {
    case invalidCredentials
    case sessionExpired
    case forbidden
    case notFound(String)
    case validation(String)
    /// 422: na compra, saldo/categoria; no estorno, "lançamento não é compra".
    case unprocessable(String)
    case conflict(String)
    /// `POST /compras/{id}/confirmar` 401 com detail do domínio: código OTP incorreto (conta tentativa).
    /// NÃO é sessão expirada: não encerrar a sessão nem tentar refresh.
    case confirmationCodeInvalid
    /// 401 na confirmação sem causa inequívoca. Pode já ter consumido uma tentativa.
    case confirmationUnauthorized
    /// 401 no estorno: nada foi feito, a sessão foi renovada e o envio não se repete sozinho.
    case reversalUnauthorized
    /// `POST /compras/{id}/confirmar` 409: pendência expirada ou já utilizada.
    case confirmationExpired
    /// `POST /compras/{id}/confirmar` 423: tentativas de código esgotadas.
    case confirmationExhausted
    case lockTimeout
    case network
    case server(Int)
    case decoding

}
