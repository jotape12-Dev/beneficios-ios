import Foundation
import BeneficiosCore

enum ErrorContext {
    case login
    case general
    case purchase
    case reversal
    case credit
}

enum ErrorMessageMapper {
    static let checkStatement = "Peça ao colaborador que confira o extrato antes de cobrar de novo."
    static let purchaseRefused = "Compra não permitida: saldo insuficiente ou categoria incompatível."

    /// Resposta perdida ou ilegível: o crédito pode ter entrado, e o RH não tem extrato para conferir.
    static func uncertainCredit(_ credit: String) -> String {
        "Não foi possível confirmar o crédito de \(credit). Ele pode ter sido feito. "
            + "Com a mesma carteira e o mesmo valor, toque em Tentar novamente: se já entrou, não será lançado de novo. "
            + "Se sair da conta ou fechar o app antes disso, peça ao colaborador que confira o extrato antes de creditar."
    }

    /// Aviso antes de enviar outro crédito com um ainda sem resposta.
    static func anotherCredit(previous: [String], new: String) -> String {
        "Sem confirmação até agora: \(previous.joined(separator: "; ")). Pode já ter sido feito, e crédito não tem estorno. "
            + "Creditar também \(new) será um lançamento a mais. Para saber do anterior, volte a ele e tente novamente."
    }

    static func message(for error: Error, context: ErrorContext = .general) -> String {
        guard let apiError = error as? APIError else {
            return "Ocorreu um erro inesperado. Tente novamente."
        }

        switch apiError {
        case .invalidCredentials:
            return "Usuário ou senha inválidos."
        case .sessionExpired:
            return context == .login
                ? "Usuário ou senha inválidos."
                : "Sua sessão expirou. Faça login novamente."
        case .forbidden:
            return "Você não tem permissão para realizar esta ação."
        case .notFound:
            return context == .reversal
                ? "Compra não encontrada. Verifique o ID informado."
                : "Registro não encontrado. Verifique o identificador informado."
        case .validation:
            return "Dados inválidos. Confira os campos preenchidos e tente novamente."
        case .unprocessable(let detail):
            switch context {
            case .reversal:
                // Estorno: usa o detail do backend (sanitizado) — "lançamento não é compra".
                let clean = detail.trimmingCharacters(in: .whitespacesAndNewlines)
                return clean.isEmpty ? "Este lançamento não é uma compra e não pode ser estornado." : clean
            case .credit:
                // Crédito: o detail diz qual limite foi ultrapassado.
                let clean = detail.trimmingCharacters(in: .whitespacesAndNewlines)
                return clean.isEmpty ? "Operação não permitida para os dados informados." : clean
            case .purchase:
                // A17: saldo insuficiente e categoria incompatível têm o mesmo detail; mensagem única.
                return purchaseRefused
            default:
                return "Operação não permitida para os dados informados."
            }
        case .conflict("Há confirmações pendentes demais para esta carteira") where context == .purchase:
            return "Limite de pendências atingido. Conclua uma compra pendente ou aguarde o fim do prazo."
        case .conflict:
            switch context {
            case .reversal: return "Esta compra já foi estornada."
            case .credit: return "O crédito não foi feito: esta tentativa já foi usada com outros dados. Toque em Creditar de novo."
            case .purchase: return "Conflito na requisição: esta tentativa já foi usada com outros dados. Inicie uma nova compra."
            default: return "Operação não concluída por conflito de estado."
            }
        case .confirmationCodeInvalid:
            return "Código de confirmação incorreto. Confira com o colaborador e tente novamente."
        case .confirmationUnauthorized:
            return "Confirmação recusada. A tentativa pode ter sido contada. Confira o código antes de tentar novamente."
        case .reversalUnauthorized:
            return "O estorno não foi feito porque a sessão precisou ser renovada. Toque em Estornar de novo."
        case .confirmationExpired:
            return "A confirmação expirou ou já foi usada. \(ErrorMessageMapper.checkStatement)"
        case .confirmationExhausted:
            return "Tentativas de confirmação esgotadas. Esta compra ainda conta para o limite até o fim do prazo."
        case .lockTimeout:
            return "O sistema está ocupado no momento. Tente novamente."
        case .network where context == .reversal, .server where context == .reversal, .decoding where context == .reversal:
            // A resposta se perdeu ou não foi entendida: o estorno pode ter sido feito.
            return "Não foi possível confirmar o estorno. Atualize o histórico de vendas antes de tentar de novo."
        case .network:
            return "Não foi possível conectar ao servidor. Verifique sua conexão e tente novamente."
        case .server:
            return "Erro temporário no servidor. Tente novamente em instantes."
        case .decoding:
            return "Resposta inesperada do servidor. Tente novamente."
        }
    }

    /// Resultado incerto/transitório: o reenvio reutiliza a MESMA chave de idempotência (P3/A8).
    static func isUncertain(_ error: Error) -> Bool {
        guard let apiError = error as? APIError else { return true }
        switch apiError {
        case .lockTimeout, .network, .server, .decoding: return true
        default: return false
        }
    }

    static func isSessionExpired(_ error: Error) -> Bool {
        (error as? APIError) == .sessionExpired
    }
}

enum AmountInput {
    static let formatHelp = "Use vírgula para centavos: 1.000,00 ou 1000"
    static let positiveHelp = "O valor deve ser maior que zero."
    static let walletHelp = "Informe um identificador de carteira válido (UUID)."

    /// Texto de ajuda inline: nil quando vazio ou válido. Desacoplado da regra "> 0".
    static func help(for text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty || Money.parse(t) != nil { return nil }
        let onlyZeros = t.allSatisfy { "0.,".contains($0) } && t.contains("0")
        return onlyZeros ? positiveHelp : formatHelp
    }
}

enum CategoryLabel {
    static func text(for raw: String) -> String {
        switch raw.uppercased() {
        case "REFEICAO", "REFEIÇÃO": return "Refeição"
        case "ALIMENTACAO", "ALIMENTAÇÃO": return "Alimentação"
        default: return raw
        }
    }
}

extension UUID {
    /// A4: exibição, cópia e Idempotency-Key em minúsculas.
    var lowercasedString: String { uuidString.lowercased() }
}
