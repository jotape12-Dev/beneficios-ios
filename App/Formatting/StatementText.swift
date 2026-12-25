import Foundation
import BeneficiosCore

enum StatementText {
    static let unsupported = "O assistente deste ambiente ainda não responde sobre saldo. Consulte os saldos e o extrato em Minha carteira."
    static let incomplete = "Lista incompleta: há mais movimentos no período do que os mostrados aqui."

    static func wallet(_ w: BalanceStatement.Wallet) -> String {
        w.walletCategory.map(CategoryLabel.text) ?? "Outra carteira"
    }

    static func kind(_ k: MovementKind) -> String {
        switch k {
        case .credit: return "Crédito"
        case .purchase: return "Compra"
        case .reversal: return "Estorno"
        case .unrecognized: return "Outro movimento"
        }
    }

    /// Tipo desconhecido fica sem sinal: o app não sabe se soma ou subtrai.
    static func sign(_ k: MovementKind) -> String {
        switch k {
        case .credit, .reversal: return "+ "
        case .purchase: return "− "
        case .unrecognized: return ""
        }
    }

    static func details(_ m: BalanceStatement.Movement) -> [String] {
        var lines = [DateFormatting.formatService(m.occurredAt)]
        if let shop = m.demoShopName { lines.append("\(shop) (nome fictício da demo)") }
        if let bought = m.reversedOccurredAt {
            lines.append("Devolve a compra de \(DateFormatting.formatService(bought))")
        } else if m.kind == .reversal {
            lines.append("Compra original fora do trecho consultado")
        }
        return lines
    }

    static func footer(asOf: Date?) -> String {
        let zone = "Dias e horários de São Paulo."
        return asOf.map { "Consultado em \(DateFormatting.formatService($0)). \(zone)" } ?? zone
    }
}
