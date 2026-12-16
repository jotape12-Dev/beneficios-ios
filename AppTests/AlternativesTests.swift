import XCTest
import CoreLocation
import BeneficiosCore
@testable import BeneficiosApp

@MainActor
final class FakeLocation: LocationProviding {
    var outcome: LocationOutcome
    private(set) var calls = 0
    init(_ outcome: LocationOutcome) { self.outcome = outcome }
    func approximateLocation() async -> LocationOutcome { calls += 1; return outcome }
}

final class FakeMerchantsAPI: MerchantsAPI, @unchecked Sendable {
    private let lock = NSLock()
    private var queue: [Result<NearbyMerchants, Error>] = []
    private var _queries: [MerchantQuery] = []
    func enqueue(_ r: Result<NearbyMerchants, Error>) { lock.withLock { queue.append(r) } }
    var queries: [MerchantQuery] { lock.withLock { _queries } }
    func nearbyMerchants(_ query: MerchantQuery) async throws -> NearbyMerchants {
        try lock.withLock { () -> Result<NearbyMerchants, Error> in
            _queries.append(query)
            return queue.isEmpty ? .failure(DiagnosisError.network) : queue.removeFirst()
        }.get()
    }
}

@MainActor
final class AlternativesViewModelTests: XCTestCase {
    let merchant = NearbyMerchant(merchantId: "m1", name: "Cantina Fictícia", category: "REFEICAO", neighborhood: "Bairro Aurora",
                                  approximateDistanceM: 500, status: .underVerification, statusLabel: "informação em verificação",
                                  dataAsOf: "2026-12-13")
    func page(_ items: [NearbyMerchant]) -> NearbyMerchants { NearbyMerchants(items: items, notice: "Aviso.") }

    func testNearMeSendsRoundedPositionAndShowsArea() async {
        let api = FakeMerchantsAPI(); api.enqueue(.success(page([merchant])))
        let vm = AlternativesViewModel(category: "REFEICAO", api: api, location: FakeLocation(.located(latitude: -23.547298, longitude: -46.635238)),
                                       onSessionExpired: {})
        await vm.searchNearMe()
        XCTAssertEqual(api.queries.first?.area, .approximateLocation(lat: -23.55, lon: -46.64, radiusM: 2000))
        XCTAssertEqual(vm.result?.items, [merchant])
        XCTAssertEqual(vm.searchedArea?.latitude, -23.55)
    }

    func testDeniedOffersNeighborhoodWithoutCallingAPI() async {
        let api = FakeMerchantsAPI(); api.enqueue(.success(page([merchant])))
        let vm = AlternativesViewModel(category: "REFEICAO", api: api, location: FakeLocation(.denied), onSessionExpired: {})
        await vm.searchNearMe()
        XCTAssertEqual(vm.state, .locationDenied)
        XCTAssertTrue(api.queries.isEmpty)
        vm.neighborhood = "Bairro Aurora"
        await vm.searchNeighborhood()
        XCTAssertEqual(api.queries.first?.area, .neighborhood("Bairro Aurora"))
        XCTAssertNil(vm.searchedArea, "busca por bairro não mostra mapa de posição")
        XCTAssertEqual(vm.result?.items.count, 1)
    }

    func testUnavailableEmptyAndErrorStates() async {
        let api = FakeMerchantsAPI()
        api.enqueue(.success(page([])))
        api.enqueue(.failure(DiagnosisError.unavailable(requestId: nil)))
        let vm = AlternativesViewModel(category: "REFEICAO", api: api, location: FakeLocation(.unavailable), onSessionExpired: {})
        await vm.searchNearMe()
        XCTAssertEqual(vm.state, .locationUnavailable)
        vm.neighborhood = "Inexistente"
        await vm.searchNeighborhood()
        XCTAssertTrue(vm.isEmpty)
        await vm.searchNeighborhood()
        guard case .failed(let message) = vm.state else { return XCTFail("\(vm.state)") }
        XCTAssertFalse(message.isEmpty)
    }

    func testInvalidNeighborhoodIsLocal() async {
        let api = FakeMerchantsAPI()
        let vm = AlternativesViewModel(category: "REFEICAO", api: api, location: FakeLocation(.denied), onSessionExpired: {})
        vm.neighborhood = "   "
        await vm.searchNeighborhood()
        XCTAssertNotNil(vm.neighborhoodError)
        XCTAssertTrue(api.queries.isEmpty)
    }

    func testSessionExpiredDelegates() async {
        let api = FakeMerchantsAPI(); api.enqueue(.failure(APIError.sessionExpired))
        var expired = 0
        let vm = AlternativesViewModel(category: "REFEICAO", api: api, location: FakeLocation(.denied), onSessionExpired: { expired += 1 })
        vm.neighborhood = "x"
        await vm.searchNeighborhood()
        XCTAssertEqual(expired, 1)
        XCTAssertEqual(vm.state, .idle)
    }

    func testStatusIsTextNotColorAndAccessible() {
        XCTAssertEqual(MerchantText.accessibility(merchant), "Cantina Fictícia, Bairro Aurora, cerca de 500 m, informação em verificação")
        XCTAssertEqual(MerchantText.distance(1500), "cerca de 1,5 km")
    }

    func testAlternativesOnlyForCategoryMismatch() {
        let vm = AttemptsViewModel(api: MockBeneficiosAPI(), diagnosis: nil, merchants: FakeMerchantsAPI(),
                                   location: { FakeLocation(.denied) }, onSessionExpired: {})
        XCTAssertNotNil(vm.makeDetail(for: AFx.summary(.init(), .declined, reason: .categoryMismatch)).makeAlternatives)
        XCTAssertNil(vm.makeDetail(for: AFx.summary(.init(), .declined, reason: .insufficientFunds)).makeAlternatives)
        XCTAssertNil(vm.makeDetail(for: AFx.summary(.init(), .approved, reason: nil)).makeAlternatives)
        let noService = AttemptsViewModel(api: MockBeneficiosAPI(), diagnosis: nil, onSessionExpired: {})
        XCTAssertNil(noService.makeDetail(for: AFx.summary()).makeAlternatives)
    }
}

/// Gerenciador de localização falso: conta pedidos; o teste dispara os retornos do delegate.
final class FakeLocationManager: LocationManaging {
    var authorizationStatus: CLAuthorizationStatus
    private(set) var authRequests = 0
    private(set) var locationRequests = 0
    init(_ status: CLAuthorizationStatus) { authorizationStatus = status }
    func requestWhenInUseAuthorization() { authRequests += 1 }
    func requestLocation() { locationRequests += 1 }
}

@MainActor
final class CoreLocationProviderTests: XCTestCase {
    /// Mira (BAIXA): toque duplo não pode perder a primeira espera (continuation sobrescrita nunca retomada).
    func testConcurrentRequestsShareOneFixAndBothResume() async {
        let manager = FakeLocationManager(.authorizedWhenInUse)
        let provider = CoreLocationProvider(manager: manager)
        let resumed = expectation(description: "as duas esperas retomam"); resumed.expectedFulfillmentCount = 2
        var outcomes: [LocationOutcome] = []
        for _ in 0..<2 { Task { outcomes.append(await provider.approximateLocation()); resumed.fulfill() } }
        while provider.waitingCalls < 2 { await Task.yield() }
        XCTAssertEqual(manager.locationRequests, 1, "um pedido ao sistema para as duas esperas")
        provider.handle(.located(latitude: -23.5, longitude: -46.6))
        await fulfillment(of: [resumed], timeout: 2)
        XCTAssertEqual(outcomes, [.located(latitude: -23.5, longitude: -46.6), .located(latitude: -23.5, longitude: -46.6)])
    }

    func testConcurrentPermissionPromptsBothResume() async {
        let manager = FakeLocationManager(.notDetermined)
        let provider = CoreLocationProvider(manager: manager)
        let resumed = expectation(description: "as duas esperas retomam"); resumed.expectedFulfillmentCount = 2
        var outcomes: [LocationOutcome] = []
        for _ in 0..<2 { Task { outcomes.append(await provider.approximateLocation()); resumed.fulfill() } }
        while provider.waitingCalls < 2 { await Task.yield() }
        XCTAssertEqual(manager.authRequests, 1)
        manager.authorizationStatus = .denied
        provider.authorizationChanged(.denied)
        await fulfillment(of: [resumed], timeout: 2)
        XCTAssertEqual(outcomes, [.denied, .denied])
        XCTAssertEqual(manager.locationRequests, 0)
    }
}
