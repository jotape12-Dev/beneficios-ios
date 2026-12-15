import SwiftUI
import MapKit
import BeneficiosCore

/// Alternativas próximas. A LISTA é o conteúdo; o mapa só mostra a área aproximada pesquisada (o serviço não
/// devolve posição das lojas). Estado de cada loja sempre por texto + ícone, nunca só por cor.
struct AlternativesView: View {
    @State var model: AlternativesViewModel
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var neighborhoodFocused: Bool

    /// Com tamanhos de acessibilidade, campo e botão ficam empilhados (lado a lado o texto é cortado).
    private var fieldLayout: AnyLayout {
        typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout())
    }

    private func searchNeighborhood() {
        neighborhoodFocused = false // o teclado não pode cobrir os resultados
        Task { await model.searchNeighborhood() }
    }

    var body: some View {
        List {
            Section {
                Button {
                    Task { await model.searchNearMe() }
                } label: {
                    Label("Usar minha localização aproximada", systemImage: "location")
                }
                .accessibilityHint("Pede permissão só durante o uso. A posição é arredondada para cerca de 1 km.")
                .disabled(model.state == .locating || model.state == .loading)
                .accessibilityIdentifier("alternatives.nearMe")
                fieldLayout {
                    TextField("Ou digite um bairro", text: $model.neighborhood)
                        .textInputAutocapitalization(.words)
                        .submitLabel(.search)
                        .focused($neighborhoodFocused)
                        .onSubmit { searchNeighborhood() }
                        .accessibilityIdentifier("alternatives.neighborhood")
                    Button("Buscar", action: searchNeighborhood)
                        .disabled(model.neighborhood.trimmingCharacters(in: .whitespaces).isEmpty)
                        .accessibilityIdentifier("alternatives.searchNeighborhood")
                }
                if let error = model.neighborhoodError { ErrorBanner(message: error, identifier: "alternatives.neighborhoodError") }
            } footer: {
                Text("Mostrando estabelecimentos que aceitam \(CategoryLabel.text(for: model.category)).")
            }

            switch model.state {
            case .idle:
                EmptyView()
            case .locating:
                ProgressView("Obtendo localização aproximada…").accessibilityIdentifier("alternatives.locating")
            case .loading:
                ProgressView("Buscando estabelecimentos…").accessibilityIdentifier("alternatives.loading")
            case .locationDenied:
                Label("Sem permissão de localização. Busque por bairro acima ou permita o acesso nos Ajustes.",
                      systemImage: "location.slash")
                    .accessibilityIdentifier("alternatives.denied")
            case .locationUnavailable:
                Label("Não foi possível obter a localização agora. Busque por bairro.", systemImage: "location.slash")
                    .accessibilityIdentifier("alternatives.locationUnavailable")
            case .failed(let message):
                ErrorBanner(message: message, identifier: "alternatives.error")
            case .loaded(let result):
                if let area = model.searchedArea {
                    Section {
                        AreaMap(latitude: area.latitude, longitude: area.longitude, radiusM: area.radiusM)
                            .frame(height: 180)
                            .listRowInsets(EdgeInsets())
                            .accessibilityLabel("Mapa da área pesquisada, raio de \(area.radiusM / 1000) quilômetros. A lista abaixo traz os mesmos resultados.")
                            .accessibilityIdentifier("alternatives.map")
                    }
                }
                Section {
                    if result.items.isEmpty {
                        ContentUnavailableView("Nenhum estabelecimento encontrado", systemImage: "mappin.slash",
                                               description: Text("Tente outro bairro ou um raio maior."))
                            .accessibilityIdentifier("alternatives.empty")
                    }
                    ForEach(result.items) { m in
                        MerchantRow(merchant: m).accessibilityIdentifier("alternatives.row.\(m.merchantId)")
                    }
                } footer: {
                    Text(result.notice).accessibilityIdentifier("alternatives.notice")
                }
            }
        }
        .navigationTitle("Alternativas próximas")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct MerchantRow: View {
    let merchant: NearbyMerchant

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(merchant.name).font(.body.weight(.semibold))
            Text([merchant.neighborhood, MerchantText.distance(merchant.approximateDistanceM)]
                .compactMap { $0 }.joined(separator: " · "))
            .font(.callout).foregroundStyle(.secondary)
            Label(merchant.statusLabel, systemImage: MerchantText.symbol(merchant.status)).font(.caption)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(MerchantText.accessibility(merchant))
    }
}

private struct AreaMap: View {
    let latitude: Double
    let longitude: Double
    let radiusM: Int

    var body: some View {
        let center = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        let span = Double(radiusM) * 2.6
        Map(initialPosition: .region(MKCoordinateRegion(center: center, latitudinalMeters: span, longitudinalMeters: span)),
            interactionModes: [.pan, .zoom]) {
            MapCircle(center: center, radius: CLLocationDistance(radiusM))
                .foregroundStyle(.tint.opacity(0.15))
                .stroke(.tint, lineWidth: 2)
        }
    }
}
