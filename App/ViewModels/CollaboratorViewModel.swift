import Foundation
import Observation
import BeneficiosCore

@MainActor
@Observable
final class CollaboratorViewModel {
    private let api: any BeneficiosAPI
    private let onSessionExpired: () -> Void
    private let pageSize: Int

    func loadConfirmations() async throws -> [PendingConfirmation] {
        guard let service = api as? any PurchaseConfirmationAPI else { throw APIError.forbidden }
        do {
            return try await service.confirmations()
        } catch {
            if !Task.isCancelled && ErrorMessageMapper.isSessionExpired(error) { onSessionExpired() }
            throw error
        }
    }

    /// Resumo para o destaque na carteira. Só a quantidade e o prazo: os códigos não são guardados.
    struct PendingNotice: Equatable {
        let count: Int
        let expiresAt: Date

        var title: String {
            count == 1 ? "1 compra a confirmar" : "\(count) compras a confirmar"
        }
        var deadline: String {
            (count == 1 ? "Confirme até " : "A primeira vence às ")
                + expiresAt.formatted(date: .omitted, time: .shortened)
        }
    }

    private(set) var pendingNotice: PendingNotice?

    /// Falha na consulta só esconde o destaque: a tela de Confirmações continua ao alcance e mostra o erro.
    func loadPendingNotice() async {
        let open = ((try? await loadConfirmations()) ?? []).map(\.expiraEm).filter { $0 > Date() }
        guard !Task.isCancelled else { return }
        pendingNotice = open.min().map { PendingNotice(count: open.count, expiresAt: $0) }
    }

    private(set) var balances: [WalletBalance] = []
    var isLoadingBalances: Bool { balanceLoads > 0 }
    private(set) var balancesError: String?

    private(set) var entries: [StatementEntry] = []
    private var firstPageLoads = 0
    private var statementGeneration = 0
    private var balancesGeneration = 0
    private var balanceLoads = 0
    var isLoadingStatement: Bool { firstPageLoads > 0 }
    private(set) var isLoadingMore: Bool = false
    private(set) var statementError: String?
    private(set) var loadMoreError: String?
    private(set) var currentPage: Int = 0
    private(set) var totalPages: Int = 0

    private(set) var copiedWalletId: UUID?

    init(
        api: any BeneficiosAPI,
        pageSize: Int = 20,
        onSessionExpired: @escaping () -> Void
    ) {
        self.api = api
        self.pageSize = pageSize
        self.onSessionExpired = onSessionExpired
    }

    var hasMorePages: Bool {
        currentPage + 1 < totalPages
    }

    func loadInitial() async {
        async let b: Void = loadBalances()
        async let s: Void = loadStatementFirstPage()
        _ = await (b, s)
    }

    func loadBalances() async {
        balanceLoads += 1
        balancesGeneration += 1
        let generation = balancesGeneration
        balancesError = nil
        defer { balanceLoads -= 1 }

        do {
            let result = try await api.balances()
            guard generation == balancesGeneration else { return }   // chamada mais nova venceu
            balances = result
        } catch {
            if ErrorMessageMapper.isSessionExpired(error) { onSessionExpired(); return }
            guard generation == balancesGeneration else { return }   // V3: erro antigo não sobrescreve dado novo
            balancesError = ErrorMessageMapper.message(for: error)
        }
    }

    func loadStatementFirstPage() async {
        firstPageLoads += 1
        statementGeneration += 1
        let generation = statementGeneration
        statementError = nil
        loadMoreError = nil
        defer { firstPageLoads -= 1 }

        do {
            let page = try await api.statement(page: 0, size: pageSize)
            guard generation == statementGeneration else { return }   // refresh mais novo venceu
            entries = page.content
            currentPage = page.number
            totalPages = page.totalPages
        } catch {
            if ErrorMessageMapper.isSessionExpired(error) { onSessionExpired(); return }
            guard generation == statementGeneration else { return }   // V3: erro de chamada antiga é descartado
            statementError = ErrorMessageMapper.message(for: error)
        }
    }

    func loadNextPage() async {
        guard hasMorePages, !isLoadingMore, !isLoadingStatement else { return }

        isLoadingMore = true
        loadMoreError = nil
        defer { isLoadingMore = false }

        let nextPage = currentPage + 1
        let generation = statementGeneration
        do {
            let page = try await api.statement(page: nextPage, size: pageSize)
            guard generation == statementGeneration else { return }   // refresh ocorreu: descarta página antiga
            // A9: paginação por offset; deduplica por id ao anexar.
            let known = Set(entries.map(\.id))
            entries.append(contentsOf: page.content.filter { !known.contains($0.id) })
            currentPage = page.number
            totalPages = page.totalPages
        } catch {
            if ErrorMessageMapper.isSessionExpired(error) { onSessionExpired(); return }
            guard generation == statementGeneration else { return }   // V3
            loadMoreError = ErrorMessageMapper.message(for: error)
        }
    }

    func copyWalletId(_ id: UUID) {
        ClipboardHelper.copy(id.lowercasedString)
        copiedWalletId = id
    }
}
