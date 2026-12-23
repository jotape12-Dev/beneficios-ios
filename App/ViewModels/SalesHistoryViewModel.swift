import Foundation
import Observation
import BeneficiosCore

/// Vendas do estabelecimento, da mais recente para a mais antiga.
/// O estorno fica em `MerchantViewModel`, para haver um só em andamento em todo o caixa.
@MainActor
@Observable
final class SalesHistoryViewModel {
    private let api: any SalesAPI
    private let pageSize: Int
    private let onSessionExpired: () -> Void
    private var generation = 0
    private var nextPage = 0
    private var totalPages = 0
    /// Estornos feitos aqui: uma página pedida antes do estorno não pode reabrir a venda.
    private var reversed: [Int64: Date?] = [:]

    private(set) var items: [Sale] = []
    private(set) var isLoading = false
    private(set) var isLoadingMore = false
    private(set) var hasLoaded = false
    private(set) var errorMessage: String?
    private(set) var loadMoreError: String?

    init(api: any SalesAPI, pageSize: Int = 20, onSessionExpired: @escaping () -> Void) {
        self.api = api
        self.pageSize = pageSize
        self.onSessionExpired = onSessionExpired
    }

    var hasMore: Bool { hasLoaded && nextPage < totalPages }

    /// Recomeça da página 0: é o que traz vendas novas.
    func loadFirst() async {
        generation += 1
        let current = generation
        isLoading = true
        isLoadingMore = false // a página em voo será descartada
        errorMessage = nil
        loadMoreError = nil
        defer { if current == generation { isLoading = false } }
        do {
            let page = try await api.sales(page: 0, size: pageSize)
            guard current == generation else { return }
            items = []
            append(page)
            hasLoaded = true
        } catch {
            guard current == generation, !(error is CancellationError) else { return }
            if ErrorMessageMapper.isSessionExpired(error) { onSessionExpired(); return }
            if case APIError.notFound = error {
                errorMessage = "Este servidor ainda não oferece o histórico de vendas."
            } else {
                errorMessage = ErrorMessageMapper.message(for: error)
            }
        }
    }

    func loadMore() async {
        guard hasMore, !isLoading, !isLoadingMore else { return }
        let current = generation
        isLoadingMore = true
        loadMoreError = nil
        defer { if current == generation { isLoadingMore = false } }
        do {
            let page = try await api.sales(page: nextPage, size: pageSize)
            guard current == generation else { return }
            append(page)
        } catch {
            guard current == generation, !(error is CancellationError) else { return }
            if ErrorMessageMapper.isSessionExpired(error) { onSessionExpired(); return }
            loadMoreError = ErrorMessageMapper.message(for: error)
        }
    }

    /// Vendas novas deslocam as páginas do servidor; o `lancamentoId` repetido é descartado.
    private func append(_ page: SalesPage) {
        var known = Set(items.map(\.id))
        for var sale in page.content where known.insert(sale.id).inserted {
            if !sale.estornada, let date = reversed[sale.id] {
                sale.estornada = true
                sale.estornadaEm = date
            }
            items.append(sale)
        }
        nextPage = page.number + 1
        totalPages = page.totalPages
    }

    func isReversed(_ id: Int64) -> Bool {
        reversed[id] != nil || items.contains { $0.id == id && $0.estornada }
    }

    func markReversed(_ id: Int64, at date: Date?) {
        reversed[id] = .some(date)
        guard let index = items.firstIndex(where: { $0.id == id }), !items[index].estornada else { return }
        items[index].estornada = true
        items[index].estornadaEm = date
    }

    /// Logout: nada da sessão anterior permanece.
    func reset() {
        generation += 1
        items = []; reversed = [:]; nextPage = 0; totalPages = 0
        isLoading = false; isLoadingMore = false; hasLoaded = false; errorMessage = nil; loadMoreError = nil
    }
}
