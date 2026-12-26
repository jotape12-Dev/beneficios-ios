import Foundation
import BeneficiosCore

/// Textos pt-BR das tentativas. Estado sempre por TEXTO (nunca só cor).
enum AttemptText {
    static func status(_ s: AttemptStatus) -> String {
        switch s {
        case .approved: return "Aprovada"
        case .declined: return "Recusada"
        case .pendingConfirmation: return "Aguardando confirmação"
        case .expired: return "Expirada"
        case .exhausted: return "Confirmação esgotada"
        case .reversed: return "Estornada"
        case .unrecognized: return "Situação não confirmada"
        }
    }

    static func symbol(_ s: AttemptStatus) -> String {
        switch s {
        case .approved: return "checkmark.circle"
        case .declined: return "xmark.circle"
        case .pendingConfirmation: return "clock"
        case .expired, .exhausted: return "exclamationmark.circle"
        case .reversed: return "arrow.uturn.backward.circle"
        case .unrecognized: return "questionmark.circle"
        }
    }

    static func reason(_ r: AttemptReason) -> String {
        switch r {
        case .insufficientFunds: return "Saldo insuficiente na carteira usada"
        case .categoryMismatch: return "Categoria do estabelecimento diferente da carteira"
        case .pendingLimitReached: return "Limite de confirmações pendentes atingido"
        case .confirmationCodeInvalid: return "Código de confirmação incorreto"
        case .confirmationExpired: return "Confirmação expirada"
        case .confirmationAttemptsExhausted: return "Tentativas de confirmação esgotadas"
        case .unrecognized: return "Motivo não informado"
        }
    }

    static func event(_ t: AttemptEventType) -> String {
        switch t {
        case .decided: return "Decisão registrada"
        case .pendingCreated: return "Confirmação solicitada"
        case .confirmationFailed: return "Falha na confirmação"
        case .confirmationDeclined: return "Confirmação recusada"
        case .confirmed: return "Confirmada"
        case .expired: return "Expirou"
        case .exhausted: return "Tentativas esgotadas"
        case .reversed: return "Estornada"
        case .unrecognized: return "Evento"
        }
    }

    /// O Java não tem nome de loja (lacuna D4): mostramos um identificador curto, nunca um nome inventado.
    static func merchant(_ id: UUID) -> String {
        "Estabelecimento \(id.uuidString.lowercased().suffix(4))"
    }

    /// Para listas: final do identificador. Conferência e detalhe mostram o completo.
    static func shortId(_ id: UUID) -> String {
        "…\(id.uuidString.lowercased().suffix(4))"
    }

    /// Frase acessível da linha: "Recusada, R$ 82,00, Estabelecimento 0002, 15/12/2026 18:51".
    static func rowAccessibility(_ a: AttemptSummary) -> String {
        [status(a.status), Money.format(cents: a.amountCents), merchant(a.merchantId),
         DateFormatting.formatPtBR(a.occurredAt)].joined(separator: ", ")
    }
}

enum DiagnosisText {
    static let unknownOrigin = "Origem não identificada"

    /// Linha de origem, só a partir de `mode` e `realModelStages`. Combinação desconhecida ou contraditória
    /// nunca vira "regras".
    static func origin(mode: DiagnosisMode, stages: [String]) -> String {
        if case .unrecognized = mode { return unknownOrigin }
        if stages.isEmpty {
            switch mode {
            case .rules: return "Resposta por regras, sem modelo"
            case .replay: return "Resposta de simulação, sem modelo"
            case .live, .unrecognized: return unknownOrigin
            }
        }
        let names = ["intent": "intenção", "explanation": "explicação",
                     "embedding": "busca por semelhança", "retrieval": "busca de trechos"]
        let used = stages.compactMap { names[$0] }
        guard mode != .rules, used.count == stages.count else { return unknownOrigin }
        return "Modelo local usado para: \(used.joined(separator: ", "))"
    }

    static let confirmationInstructions = "Abra Minha carteira → Confirmações. Confira o valor e a referência e informe o código apenas ao estabelecimento."

    static func nextStep(_ a: DiagnosisAction) -> String? {
        switch a {
        case .viewWallet: return "Confira o saldo das suas carteiras."
        case .viewEligibleCategory: return "Use a carteira da categoria aceita pelo estabelecimento."
        case .openOfficialFlow: return confirmationInstructions + " O assistente não pede o código."
        case .viewReceipt: return "Consulte o comprovante no extrato."
        case .selectAttempt: return "Escolha a tentativa que você quer entender."
        case .reviewSupportDraft: return "Revise o resumo antes de enviá-lo ao atendimento."
        case .none, .unrecognized: return nil
        }
    }

    static let searchEnded = "A busca terminou sem outras opções. Escolha uma das tentativas abaixo ou mude a busca."
    static let searchRestart = "Não foi possível continuar de onde a busca parou. Busque de novo desde o começo."

    static func searchProgress(_ queries: Int) -> String { "Consultas feitas nesta busca: \(queries)" }

    static func source(_ e: DiagnosisEvidence) -> String {
        switch e {
        case .decision: return "Registro da decisão da compra"
        case .policy(_, let document, let version, let section): return "\(document) \(version), \(section)"
        case .statement: return "Saldo e extrato das suas carteiras"
        case .unrecognized: return "Outra fonte"
        }
    }

    /// As mensagens comuns falam de compra. Aqui a pergunta é sobre o saldo.
    static func balanceErrorMessage(_ error: Error) -> String {
        switch error as? DiagnosisError {
        case .forbidden?: return "Seu perfil não pode consultar este saldo."
        case .notFound?: return StatementText.unsupported
        case .unavailable?, .streamUnavailable?, .server?:
            return "O assistente está indisponível agora. Seus saldos e o extrato continuam em Minha carteira."
        default: return errorMessage(error)
        }
    }

    static func errorMessage(_ error: Error) -> String {
        switch error as? DiagnosisError {
        case .forbidden?: return "Seu perfil não pode consultar este diagnóstico."
        case .notFound?: return "Não encontramos esta tentativa para a sua conta."
        case .invalidInput(let message, _)?: return message
        case .rateLimited?: return "Muitas consultas seguidas. Aguarde um minuto e tente de novo."
        case .unavailable?, .streamUnavailable?, .server?: return "O assistente está indisponível agora. A situação da compra não mudou."
        case .sensitiveQuestion?: return "Não informe códigos, senhas ou números de cartão."
        case .network?, .connectionDropped?: return "Sem conexão com o assistente. Tente novamente."
        case .decoding?: return "Resposta inesperada do assistente. Tente novamente."
        case nil: return ErrorMessageMapper.message(for: error)
        }
    }
}
