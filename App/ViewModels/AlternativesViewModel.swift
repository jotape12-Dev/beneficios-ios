import Foundation
import Observation
import CoreLocation
import BeneficiosCore

enum LocationOutcome: Equatable, Sendable {
    case located(latitude: Double, longitude: Double)
    case denied
    case unavailable
}

@MainActor
protocol LocationProviding: AnyObject {
    /// Pede permissão SÓ EM USO (se ainda não decidida) e uma posição de precisão ~1 km.
    func approximateLocation() async -> LocationOutcome
}

/// Parte do CLLocationManager usada (permite testar sem o sistema).
protocol LocationManaging: AnyObject {
    var authorizationStatus: CLAuthorizationStatus { get }
    func requestWhenInUseAuthorization()
    func requestLocation()
}
extension CLLocationManager: LocationManaging {}

/// CoreLocation com precisão reduzida: `kCLLocationAccuracyKilometer`, uma leitura, sem monitoramento contínuo.
@MainActor
final class CoreLocationProvider: NSObject, LocationProviding, @preconcurrency CLLocationManagerDelegate {
    private let manager: any LocationManaging
    /// Esperas acumuladas: chamadas concorrentes (toque duplo) compartilham um pedido ao sistema e todas retomam.
    private var authWaiters: [CheckedContinuation<Void, Never>] = []
    private var locationWaiters: [CheckedContinuation<LocationOutcome, Never>] = []
    /// Chamadas em espera (testes).
    private(set) var waitingCalls = 0

    init(manager: (any LocationManaging)? = nil) {
        if let manager {
            self.manager = manager
            super.init()
        } else {
            let real = CLLocationManager()
            real.desiredAccuracy = kCLLocationAccuracyKilometer
            self.manager = real
            super.init()
            real.delegate = self
        }
    }

    func approximateLocation() async -> LocationOutcome {
        waitingCalls += 1
        defer { waitingCalls -= 1 }
        if manager.authorizationStatus == .notDetermined {
            await withCheckedContinuation { c in
                authWaiters.append(c)
                if authWaiters.count == 1 { manager.requestWhenInUseAuthorization() }
            }
        }
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways: break
        case .denied, .restricted: return .denied
        default: return .unavailable
        }
        return await withCheckedContinuation { c in
            locationWaiters.append(c)
            if locationWaiters.count == 1 { manager.requestLocation() }
        }
    }

    func authorizationChanged(_ status: CLAuthorizationStatus) {
        guard status != .notDetermined else { return }
        let waiters = authWaiters; authWaiters = []
        waiters.forEach { $0.resume() }
    }

    func handle(_ outcome: LocationOutcome) {
        let waiters = locationWaiters; locationWaiters = []
        waiters.forEach { $0.resume(returning: outcome) }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) { authorizationChanged(manager.authorizationStatus) }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let c = locations.last?.coordinate else { return }
        handle(.located(latitude: c.latitude, longitude: c.longitude))
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        handle((error as? CLError)?.code == .denied ? .denied : .unavailable)
    }
}

/// "Ver alternativas próximas": lojas que aceitam a categoria da carteira, por posição aproximada ou bairro.
@MainActor
@Observable
final class AlternativesViewModel {
    enum State: Equatable {
        case idle
        case locating
        case loading
        case loaded(NearbyMerchants)
        /// Permissão negada/indisponível: a UI oferece o bairro (não insiste na localização).
        case locationDenied
        case locationUnavailable
        case failed(String)
    }

    let category: String
    private let api: any MerchantsAPI
    private let location: LocationProviding
    private let onSessionExpired: () -> Void
    private var generation = 0

    var neighborhood = ""
    private(set) var state: State = .idle
    /// Centro (arredondado) e raio pesquisados, para o mapa mostrar a ÁREA — o serviço não devolve posição de loja.
    private(set) var searchedArea: (latitude: Double, longitude: Double, radiusM: Int)?
    private(set) var neighborhoodError: String?

    init(category: String, api: any MerchantsAPI, location: LocationProviding, onSessionExpired: @escaping () -> Void) {
        self.category = category
        self.api = api
        self.location = location
        self.onSessionExpired = onSessionExpired
    }

    var result: NearbyMerchants? { if case .loaded(let r) = state { return r }; return nil }
    var isEmpty: Bool { result?.items.isEmpty == true }

    func searchNearMe() async {
        generation += 1
        let gen = generation
        state = .locating
        switch await location.approximateLocation() {
        case .located(let lat, let lon):
            guard gen == generation else { return }
            do {
                let query = try MerchantQuery.near(category: category, latitude: lat, longitude: lon)
                if case .approximateLocation(let rlat, let rlon, let r) = query.area { searchedArea = (rlat, rlon, r) }
                await run(query, gen)
            } catch {
                state = .failed(DiagnosisText.errorMessage(error))
            }
        case .denied:
            if gen == generation { state = .locationDenied }
        case .unavailable:
            if gen == generation { state = .locationUnavailable }
        }
    }

    func searchNeighborhood() async {
        neighborhoodError = nil
        let query: MerchantQuery
        do { query = try .inNeighborhood(category: category, neighborhood) }
        catch { neighborhoodError = "Informe um bairro com até 80 caracteres."; return }
        generation += 1
        searchedArea = nil
        await run(query, generation)
    }

    private func run(_ query: MerchantQuery, _ gen: Int) async {
        state = .loading
        do {
            let r = try await api.nearbyMerchants(query)
            guard gen == generation else { return }
            state = .loaded(r)
        } catch {
            guard gen == generation else { return }
            if ErrorMessageMapper.isSessionExpired(error) { state = .idle; onSessionExpired(); return }
            state = .failed(DiagnosisText.errorMessage(error))
        }
    }
}

enum MerchantText {
    static func symbol(_ s: MerchantSignal) -> String {
        switch s {
        case .recentActivity: return "checkmark.seal"
        case .underVerification: return "magnifyingglass"
        case .insufficientData, .unrecognized: return "questionmark.circle"
        }
    }

    static func count(_ n: Int) -> String {
        n == 1 ? "1 estabelecimento" : "\(n) estabelecimentos"
    }

    /// Frase única quando TODAS as lojas estão sem dados suficientes; nil caso contrário.
    static func sharedInsufficientLabel(_ items: [NearbyMerchant]) -> String? {
        guard items.count > 1, items.allSatisfy({ $0.status == .insufficientData }), let first = items.first else { return nil }
        return "Em todos: \(first.statusLabel)."
    }

    static func distance(_ m: Int?) -> String? {
        guard let m else { return nil }
        // O serviço arredonda para a faixa de 500 m MAIS PRÓXIMA: é aproximação, não limite superior.
        return m < 1000 ? "cerca de \(m) m" : String(format: "cerca de %.1f km", Double(m) / 1000).replacingOccurrences(of: ".", with: ",")
    }

    static func accessibility(_ m: NearbyMerchant) -> String {
        [m.name, m.neighborhood, distance(m.approximateDistanceM), m.statusLabel].compactMap { $0 }.joined(separator: ", ")
    }
}
