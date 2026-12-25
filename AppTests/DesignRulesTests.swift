import XCTest
import BeneficiosCore
@testable import BeneficiosApp

@MainActor
final class DesignRulesTests: XCTestCase {
    func testOriginLineNeverAssumesRules() {
        XCTAssertEqual(DiagnosisText.origin(mode: .rules, stages: []), "Resposta por regras, sem modelo")
        XCTAssertEqual(DiagnosisText.origin(mode: .replay, stages: []), "Resposta de simulação, sem modelo")
        XCTAssertEqual(DiagnosisText.origin(mode: .live, stages: ["intent", "explanation"]),
                       "Modelo local usado para: intenção, explicação")
        let unknown: [(DiagnosisMode, [String])] = [
            (.unrecognized("NOVO"), []), (.unrecognized("NOVO"), ["intent"]), (.live, []),
            (.rules, ["intent"]), (.live, ["intent", "rerank"])
        ]
        for (mode, stages) in unknown {
            XCTAssertEqual(DiagnosisText.origin(mode: mode, stages: stages), "Origem não identificada", "\(mode) \(stages)")
        }
    }

    func testStatementIsGroupedByDayKeepingServiceOrder() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Sao_Paulo"))
        func entry(_ id: Int64, _ iso: String) throws -> StatementEntry {
            StatementEntry(id: id, carteiraId: UUID(), tipo: .credito, valorCentavos: 1, estabelecimentoId: nil,
                           lancamentoEstornadoId: nil, criadoEm: try XCTUnwrap(ISO8601DateFormatter().date(from: iso)))
        }
        // 02:00Z ainda é dia 24 em São Paulo.
        let days = StatementDay.group([try entry(3, "2026-12-25T15:00:00Z"), try entry(2, "2026-12-25T02:00:00Z"),
                                       try entry(1, "2026-12-24T12:00:00Z")], calendar: calendar)
        XCTAssertEqual(days.map(\.title), ["25/12/2026", "24/12/2026"])
        XCTAssertEqual(days.map { $0.entries.map(\.id) }, [[3], [2, 1]])
    }

    func testStatementTimeAlwaysHasTwoDigitHour() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "America/Sao_Paulo"))
        for (iso, text) in [("2026-12-25T12:00:00Z", "09:00"), ("2026-12-25T03:00:00Z", "00:00"),
                            ("2026-12-25T18:05:00Z", "15:05")] {
            let date = try XCTUnwrap(ISO8601DateFormatter().date(from: iso))
            XCTAssertEqual(DateFormatting.formatTime(date, timeZone: zone), text)
        }
    }

    func testShortIdKeepsTheEnd() throws {
        let id = try XCTUnwrap(UUID(uuidString: "10000000-0000-0000-0000-00000000ABCD"))
        XCTAssertEqual(AttemptText.shortId(id), "…abcd")
    }

    func testAnswerAndErrorAreAnnounced() async {
        var said: [String] = []
        let original = Announcer.post
        Announcer.post = { said.append($0) }
        defer { Announcer.post = original }
        let api = FakeDiagnosisAPI()
        api.enqueue(.success(AFx.answer(message: "Recusada por categoria.")))
        api.enqueue(.failure(DiagnosisError.network))
        let model = DiagnosisViewModel(attemptId: UUID(), runner: DiagnosisRunner(api: api, streaming: false),
                                       onSessionExpired: {})
        model.ask()
        await model.waitForCompletion()
        model.ask()
        await model.waitForCompletion()
        model.question = "meu código é 482913"
        model.ask()
        XCTAssertEqual(said, ["Recusada por categoria.",
                              "Erro: Sem conexão com o assistente. Tente novamente.",
                              "Erro: Não informe códigos, senhas ou números de cartão. Reformule a pergunta."])
    }

    func testInsufficientDataIsSaidOnceOnlyWhenAllShareIt() {
        func shop(_ status: MerchantSignal, _ label: String) -> NearbyMerchant {
            NearbyMerchant(merchantId: UUID().uuidString, name: "Loja Fictícia", category: "REFEICAO",
                           neighborhood: "Bairro Aurora", approximateDistanceM: nil, status: status,
                           statusLabel: label, dataAsOf: nil)
        }
        let none = shop(.insufficientData, "dados insuficientes"), some = shop(.recentActivity, "atividade recente")
        XCTAssertEqual(MerchantText.sharedInsufficientLabel([none, none]), "Em todos: dados insuficientes.")
        XCTAssertNil(MerchantText.sharedInsufficientLabel([none, some]))
        XCTAssertNil(MerchantText.sharedInsufficientLabel([some, some]))
        XCTAssertNil(MerchantText.sharedInsufficientLabel([none]))
        XCTAssertEqual(MerchantText.count(1), "1 estabelecimento")
    }
}
