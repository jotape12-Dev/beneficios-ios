import XCTest
import BeneficiosCore
@testable import BeneficiosApp

/// M7(a): SessionManager plugado no App — refresh em runtime, logout limpo, troca de usuário sem vazamento.
@MainActor
final class SessionRuntimeTests: XCTestCase {
    func refreshable(_ token: String = "A", perfil: Perfil = .colaborador, user: UUID = Fx.userId,
                     expiresIn: TimeInterval = 3600, refreshIn: TimeInterval = 86_400) -> Session {
        Session(accessToken: token, expiresAt: Fx.now.addingTimeInterval(expiresIn), perfil: perfil, userId: user,
                refreshToken: "rt-\(token)", refreshExpiresAt: Fx.now.addingTimeInterval(refreshIn))
    }

    func makeRoot(_ initial: Session?, api: MockBeneficiosAPI, clock: @escaping @Sendable () -> Date = { Fx.now })
        -> (RootViewModel, SessionManager, InMemorySessionStore) {
        let store = InMemorySessionStore(initialSession: initial)
        let manager = SessionManager(store: store, now: clock) { try await api.refresh(refreshToken: $0) }
        let authed = AuthenticatedBeneficiosAPI(base: api, sessions: manager)
        let root = RootViewModel(api: authed, sessionStore: store, now: clock, defaults: freshDefaults(self),
                                 sessionManager: manager, sessionAPI: api)
        return (root, manager, store)
    }

    func testRestoreKeepsSessionWithExpiredAccessButValidRefresh() {
        let api = MockBeneficiosAPI()
        let (root, manager, store) = makeRoot(refreshable(expiresIn: -60), api: api)
        XCTAssertNotNil(root.app.session)
        XCTAssertTrue(root.app.validateActiveSession())
        XCTAssertEqual(manager.accessToken, "A")
        XCTAssertNotNil(store.load())
    }

    func testRestoreClearsWhenRefreshAlsoExpired() {
        let api = MockBeneficiosAPI()
        let (root, manager, store) = makeRoot(refreshable(expiresIn: -60, refreshIn: -1), api: api)
        XCTAssertNil(root.app.session)
        XCTAssertNil(manager.currentSession)
        XCTAssertNil(store.load())
        XCTAssertEqual(root.app.sessionNotice, AppViewModel.expiredNotice)
    }

    func testRequestWithExpiredAccessRefreshesTransparently() async {
        let api = MockBeneficiosAPI()
        api.enqueueRefresh(.success(refreshable("A2")))
        api.enqueueBalances(.success([]))
        api.enqueueStatement(.success(Fx.page([], number: 0, totalPages: 0)))
        let (root, manager, store) = makeRoot(refreshable(expiresIn: 10), api: api)
        await root.collaborator!.loadInitial()
        XCTAssertNotNil(root.app.session, "usuário continua logado")
        XCTAssertEqual(api.recordedRefreshTokens, ["rt-A"], "single-flight: balances+statement → um refresh")
        XCTAssertEqual(manager.accessToken, "A2")
        XCTAssertEqual(store.load()?.refreshToken, "rt-A2")
    }

    func testRejectedRefreshReturnsToLoginWithNotice() async {
        let api = MockBeneficiosAPI()
        api.enqueueRefresh(.failure(APIError.sessionExpired))
        let (root, _, store) = makeRoot(refreshable(expiresIn: 10), api: api)
        await root.collaborator!.loadInitial()
        XCTAssertNil(root.app.session)
        XCTAssertNil(root.collaborator)
        XCTAssertNil(store.load())
        XCTAssertEqual(root.app.sessionNotice, AppViewModel.expiredNotice)
    }

    func testValidateNoticesManagerEndedSession() async {
        let api = MockBeneficiosAPI()
        let (root, manager, _) = makeRoot(refreshable(), api: api)
        manager.end()
        XCTAssertFalse(root.app.validateActiveSession())
        XCTAssertNil(root.app.session)
    }

    func testLogoutClearsLocalStateAndRevokesRefreshOnServer() async {
        let api = MockBeneficiosAPI()
        api.enqueueLogout(.success(()))
        let (root, manager, store) = makeRoot(refreshable(), api: api)
        root.logout()
        XCTAssertNil(root.app.session)
        XCTAssertNil(manager.currentSession)
        XCTAssertNil(store.load())
        XCTAssertNil(root.collaborator)
        for _ in 0..<200 where api.logoutCallCount == 0 { try? await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertEqual(api.logoutCallCount, 1)
    }

    func testLogoutOfflineStillClearsLocally() async {
        let api = MockBeneficiosAPI()
        api.enqueueLogout(.failure(APIError.network))
        let (root, manager, store) = makeRoot(refreshable(), api: api)
        root.logout()
        XCTAssertNil(root.app.session)
        XCTAssertNil(manager.currentSession)
        XCTAssertNil(store.load())
    }

    func testUserSwitchInstallsNewTokenAndDropsOldModels() async {
        let api = MockBeneficiosAPI()
        let userB = UUID()
        api.enqueueLogout(.success(()))
        api.enqueueLogin(.success(refreshable("B", perfil: .estabelecimento, user: userB)))
        let (root, manager, store) = makeRoot(refreshable("A"), api: api)
        let oldCollaborator = root.collaborator
        XCTAssertNotNil(oldCollaborator)
        root.logout()
        root.login.username = "b"; root.login.password = "p"
        await root.login.submit()
        XCTAssertEqual(manager.accessToken, "B")
        XCTAssertEqual(store.load()?.userId, userB)
        XCTAssertNil(root.collaborator)
        XCTAssertNotNil(root.merchant)
    }
}
