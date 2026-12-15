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
    /// `POST /compras/{id}/confirmar` 409: pendência expirada ou já utilizada.
    case confirmationExpired
    /// `POST /compras/{id}/confirmar` 423: tentativas de código esgotadas.
    case confirmationExhausted
    case lockTimeout
    case network
    case server(Int)
    case decoding

    public var userMessage: String {
        switch self {
        case .invalidCredentials:
            return "Usuário ou senha inválidos."
        case .sessionExpired:
            return "Sua sessão expirou. Faça login novamente."
        case .forbidden:
            return "Você não tem permissão para realizar esta operação."
        case .notFound:
            return "Registro não encontrado. Verifique os dados informados."
        case .validation:
            return "Dados inválidos. Revise os campos e tente novamente."
        case .unprocessable:
            return "Operação não permitida para este registro."
        case .conflict:
            return "Conflito na operação. Verifique se já foi processada anteriormente."
        case .confirmationCodeInvalid:
            return "Código de confirmação incorreto."
        case .confirmationExpired:
            return "A confirmação expirou ou já foi usada. Inicie uma nova compra."
        case .confirmationExhausted:
            return "Tentativas de confirmação esgotadas para esta compra."
        case .lockTimeout:
            return "Serviço temporariamente ocupado. Tente novamente."
        case .network:
            return "Não foi possível conectar ao servidor. Verifique sua conexão e tente novamente."
        case .server:
            return "Erro interno no servidor. Tente novamente mais tarde."
        case .decoding:
            return "Resposta inesperada do servidor."
        }
    }
}
