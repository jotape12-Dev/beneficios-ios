import XCTest
@testable import BeneficiosCore

/// GET /v1/merchants/nearby contra respostas REAIS (feat/ops 406d411, ENABLE_MERCHANTS=true).
final class MerchantsTests: XCTestCase {
    func makeAPI() -> URLSessionDiagnosisAPI {
        URLSessionDiagnosisAPI(baseURL: URL(string: "http://127.0.0.1:18000")!, session: FakeURLProtocol.makeSession(),
                               tokenProvider: { "tok" })
    }

    func testPreciseLocationNeverLeavesDevice() throws {
        let q = try MerchantQuery.near(category: "REFEICAO", latitude: -23.547298, longitude: -46.635238)
        XCTAssertEqual(q.area, .approximateLocation(lat: -23.55, lon: -46.64, radiusM: 2000))
        let items = Dictionary(uniqueKeysWithValues: q.queryItems.map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(items, ["category": "REFEICAO", "lat": "-23.55", "lon": "-46.64", "radiusM": "2000"])
    }

    func testQueryValidation() {
        XCTAssertThrowsError(try MerchantQuery.near(category: "REFEICAO", latitude: 91, longitude: 0))
        XCTAssertThrowsError(try MerchantQuery.near(category: "REFEICAO", latitude: 0, longitude: 0, radiusM: 100))
        XCTAssertThrowsError(try MerchantQuery.near(category: "OUTRA", latitude: 0, longitude: 0))
        XCTAssertThrowsError(try MerchantQuery.inNeighborhood(category: "REFEICAO", "   "))
        XCTAssertThrowsError(try MerchantQuery.inNeighborhood(category: "REFEICAO", String(repeating: "b", count: 81)))
        XCTAssertNoThrow(try MerchantQuery.inNeighborhood(category: "REFEICAO", " Bairro Aurora "))
    }

    func testNearbyDecodesRealResponse() async throws {
        FakeURLProtocol.reset([try Fixture.load("merchants_200_proximos").reply])
        let r = try await makeAPI().nearbyMerchants(try .near(category: "REFEICAO", latitude: -23.55, longitude: -46.64))
        XCTAssertFalse(r.items.isEmpty)
        XCTAssertTrue(r.notice.contains("não garante"))
        XCTAssertTrue(r.items.allSatisfy { $0.category == "REFEICAO" && !$0.statusLabel.isEmpty && $0.approximateDistanceM != nil })
        XCTAssertTrue(r.items.allSatisfy { if case .unrecognized = $0.status { return false }; return true })
        let req = FakeURLProtocol.requests[0]
        XCTAssertEqual(req.url?.path, "/v1/merchants/nearby")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer tok")
    }

    func testNeighborhoodAndEmpty() async throws {
        FakeURLProtocol.reset([try Fixture.load("merchants_200_bairro").reply, try Fixture.load("merchants_200_vazio").reply])
        let api = makeAPI()
        let byName = try await api.nearbyMerchants(try .inNeighborhood(category: "REFEICAO", "Bairro Aurora"))
        XCTAssertTrue(byName.items.allSatisfy { $0.neighborhood == "Bairro Aurora" })
        XCTAssertEqual(URLComponents(url: FakeURLProtocol.requests[0].url!, resolvingAgainstBaseURL: false)?.queryItems,
                       [URLQueryItem(name: "category", value: "REFEICAO"), URLQueryItem(name: "neighborhood", value: "Bairro Aurora")])
        let none = try await api.nearbyMerchants(try .inNeighborhood(category: "REFEICAO", "Bairro Inexistente"))
        XCTAssertTrue(none.items.isEmpty)
    }

    func testErrors() async throws {
        let q = try MerchantQuery.inNeighborhood(category: "REFEICAO", "x")
        FakeURLProtocol.reset([try Fixture.load("merchants_401").reply])
        do { _ = try await makeAPI().nearbyMerchants(q); XCTFail() } catch { XCTAssertEqual(error as? APIError, .sessionExpired) }
        FakeURLProtocol.reset([try Fixture.load("merchants_403").reply])
        do { _ = try await makeAPI().nearbyMerchants(q); XCTFail() } catch { XCTAssertEqual(error as? DiagnosisError, .forbidden(requestId: nil)) }
        FakeURLProtocol.reset([try Fixture.load("merchants_422_ambos").reply])
        do { _ = try await makeAPI().nearbyMerchants(q); XCTFail() }
        catch { XCTAssertEqual(error as? DiagnosisError, .invalidInput(message: "Entrada inválida.", requestId: nil)) }
        FakeURLProtocol.reset([.http(status: 503, contentType: "application/json",
                                     body: Data(#"{"code":503,"message":"Serviço temporariamente indisponível."}"#.utf8))])
        do { _ = try await makeAPI().nearbyMerchants(q); XCTFail() } catch { XCTAssertEqual(error as? DiagnosisError, .unavailable(requestId: nil)) }
    }
}
