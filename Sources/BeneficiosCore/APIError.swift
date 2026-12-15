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
