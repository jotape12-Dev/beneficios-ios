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

/// CoreLocation com precisão reduzida: `kCLLocationAccuracyKilometer`, uma leitura, sem monitoramento contínuo.
@MainActor
final class CoreLocationProvider: NSObject, LocationProviding, @preconcurrency CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var authContinuation: CheckedContinuation<Void, Never>?
    private var locationContinuation: CheckedContinuation<LocationOutcome, Never>?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    func approximateLocation() async -> LocationOutcome {
        if manager.authorizationStatus == .notDetermined {
            await withCheckedContinuation { authContinuation = $0; manager.requestWhenInUseAuthorization() }
        }
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways: break
        case .denied, .restricted: return .denied
        default: return .unavailable
        }
        return await withCheckedContinuation { locationContinuation = $0; manager.requestLocation() }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard manager.authorizationStatus != .notDetermined else { return }
        authContinuation?.resume(); authContinuation = nil
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let c = locations.last?.coordinate else { return }
        locationContinuation?.resume(returning: .located(latitude: c.latitude, longitude: c.longitude))
        locationContinuation = nil
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        let denied = (error as? CLError)?.code == .denied
        locationContinuation?.resume(returning: denied ? .denied : .unavailable)
        locationContinuation = nil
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

    static func distance(_ m: Int?) -> String? {
        guard let m else { return nil }
        return m < 1000 ? "até \(m) m" : String(format: "até %.1f km", Double(m) / 1000).replacingOccurrences(of: ".", with: ",")
    }

    static func accessibility(_ m: NearbyMerchant) -> String {
        [m.name, m.neighborhood, distance(m.approximateDistanceM), m.statusLabel].compactMap { $0 }.joined(separator: ", ")
    }
}
