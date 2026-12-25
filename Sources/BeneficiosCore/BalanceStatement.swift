import Foundation

// Contrato: benefits-intelligence `contracts/diagnosis.openapi.json`, evidência `STATEMENT` (bf24fae).

public enum MovementKind: TolerantEnum {
    case credit, purchase, reversal
    case unrecognized(String)

    public init?(rawValue: String) {
        switch rawValue {
        case "CREDIT": self = .credit
        case "PURCHASE": self = .purchase
        case "REVERSAL": self = .reversal
        default: return nil
        }
    }

    public var rawValue: String {
        switch self {
        case .credit: return "CREDIT"
        case .purchase: return "PURCHASE"
        case .reversal: return "REVERSAL"
        case .unrecognized(let raw): return raw
        }
    }
}

/// Saldo e extrato como o serviço respondeu. O app não soma nem confere: só mostra. Fica em memória, sem gravar nem logar.
public struct BalanceStatement: Codable, Equatable, Sendable {
    public struct Movement: Codable, Equatable, Identifiable, Sendable {
        public let entryId: Int64
        public let kind: MovementKind
        public let amountCents: Int64
        public let occurredAt: Date
        /// Nome do catálogo fictício do serviço; o Java só tem identificador e categoria.
        public let demoShopName: String?
        public let reversedEntryId: Int64?
        /// nil quando a compra estornada está fora do trecho lido.
        public let reversedOccurredAt: Date?
        public var id: Int64 { entryId }

        public init(entryId: Int64, kind: MovementKind, amountCents: Int64, occurredAt: Date, demoShopName: String? = nil,
                    reversedEntryId: Int64? = nil, reversedOccurredAt: Date? = nil) {
            self.entryId = entryId
            self.kind = kind
            self.amountCents = amountCents
            self.occurredAt = occurredAt
            self.demoShopName = demoShopName
            self.reversedEntryId = reversedEntryId
            self.reversedOccurredAt = reversedOccurredAt
        }
    }

    public struct Wallet: Codable, Equatable, Sendable {
        public let walletCategory: String?
        /// nil quando a lista está incompleta.
        public let openingCents: Int64?
        public let currentCents: Int64
        public let movements: [Movement]

        public init(walletCategory: String?, openingCents: Int64?, currentCents: Int64, movements: [Movement]) {
            self.walletCategory = walletCategory
            self.openingCents = openingCents
            self.currentCents = currentCents
            self.movements = movements
        }
    }

    public let id: String
    public let since: Date
    public let complete: Bool
    public let wallets: [Wallet]

    public init(id: String, since: Date, complete: Bool, wallets: [Wallet]) {
        self.id = id
        self.since = since
        self.complete = complete
        self.wallets = wallets
    }
}

extension DiagnosisResponse {
    public var statement: BalanceStatement? {
        for case .statement(let statement) in evidence { return statement }
        return nil
    }
}
