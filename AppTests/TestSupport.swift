import Foundation
import BeneficiosCore

enum Fx {
    static let walletA = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
    static let walletB = UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!
    static let userId = UUID(uuidString: "99999999-8888-7777-6666-555555555555")!
    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    static func session(_ perfil: Perfil = .colaborador, expiresIn: TimeInterval = 3600) -> Session {
        Session(accessToken: "tok", expiresAt: now.addingTimeInterval(expiresIn), perfil: perfil, userId: userId)
    }

    static func entry(_ id: Int64, _ tipo: EntryType = .debito, cents: Int64 = 1000) -> StatementEntry {
        StatementEntry(id: id, carteiraId: walletA, tipo: tipo, valorCentavos: cents,
                       estabelecimentoId: nil, lancamentoEstornadoId: nil, criadoEm: now)
    }

    static func page(_ ids: [Int64], number: Int, totalPages: Int) -> StatementPage {
        StatementPage(content: ids.map { entry($0) }, number: number, size: ids.count,
                      totalElements: Int64(ids.count * totalPages), totalPages: totalPages)
    }

    static func purchase(_ id: Int64, cents: Int64 = 2550) -> PurchaseReceipt {
        PurchaseReceipt(lancamentoId: id, carteiraId: walletA, valorCentavos: cents, criadoEm: now)
    }

    static func reversal(estorno: Int64, compra: Int64, cents: Int64 = 2550) -> ReversalReceipt {
        ReversalReceipt(estornoId: estorno, compraId: compra, valorCentavos: cents, criadoEm: now)
    }
}
