import XCTest
@testable import BeneficiosCore

final class SessionManagerTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    let user = TestSupport.uid

    func session(_ access: String, refresh: String? = "rt-1", expiresIn: TimeInterval = 600,
                 refreshIn: TimeInterval = 86_400, user: UUID? = nil) -> Session {
        Session(accessToken: access, expiresAt: t0.addingTimeInterval(expiresIn), perfil: .colaborador,
                userId: user ?? self.user, refreshToken: refresh, refreshExpiresAt: refresh == nil ? nil : t0.addingTimeInterval(refreshIn))
    }

    func manager(_ initial: Session?, api: MockBeneficiosAPI, store: (any SessionStore)? = nil) -> (SessionManager, any SessionStore) {
        let s = store ?? InMemorySessionStore(initialSession: initial)
        let t0 = self.t0
        return (SessionManager(store: s, now: { t0 }, refresher: { try await api.refresh(refreshToken: $0) }), s)
    }

    func testValidSessionDoesNotRefresh() async throws {
        let api = MockBeneficiosAPI()
        let (m, _) = manager(session("a1"), api: api)
        let s = try await m.validSession()
        XCTAssertEqual(s.accessToken, "a1")
        XCTAssertTrue(api.recordedRefreshTokens.isEmpty)
    }

    func testPreemptiveRefreshInsideMarginPersists() async throws {
        let api = MockBeneficiosAPI()
        api.enqueueRefresh(.success(session("a2", refresh: "rt-2", expiresIn: 900)))
        let (m, store) = manager(session("a1", expiresIn: 10), api: api)
        let s = try await m.validSession()
        XCTAssertEqual(s.accessToken, "a2")
        XCTAssertEqual(api.recordedRefreshTokens, ["rt-1"])
        XCTAssertEqual(store.load()?.refreshToken, "rt-2", "refresh rotacionado salvo no store")
        XCTAssertEqual(m.accessToken, "a2")
    }

    func testConcurrentRefreshIsSingleFlight() async throws {
        let api = MockBeneficiosAPI()
        api.enqueueRefresh(.success(session("a2", refresh: "rt-2", expiresIn: 900)))
        api.setRefreshGate { try? await Task.sleep(nanoseconds: 50_000_000) }
        let (m, _) = manager(session("a1", expiresIn: 10), api: api)
        let tokens = try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0..<8 { group.addTask { try await m.validSession().accessToken } }
            return try await group.reduce(into: [String]()) { $0.append($1) }
        }
        XCTAssertEqual(Set(tokens), ["a2"])
        XCTAssertEqual(api.recordedRefreshTokens, ["rt-1"], "refresh rotativo: reapresentar revogaria a família")
    }

    func testPerformRetriesOnceAfterSessionExpired() async throws {
        let api = MockBeneficiosAPI()
        api.enqueueRefresh(.success(session("a2", refresh: "rt-2")))
        api.enqueueBalances(.failure(APIError.sessionExpired))
        api.enqueueBalances(.success([]))
        let (m, _) = manager(session("a1"), api: api)
        let result = try await m.perform { try await api.balances() }
        XCTAssertEqual(result, [])
        XCTAssertEqual(api.balancesCallCount, 2)
        XCTAssertEqual(api.recordedRefreshTokens, ["rt-1"])
    }

    func testPerformDoesNotLoopWhenRetryAlsoExpires() async throws {
        let api = MockBeneficiosAPI()
        api.enqueueRefresh(.success(session("a2", refresh: "rt-2")))
        api.enqueueBalances(.failure(APIError.sessionExpired))
        api.enqueueBalances(.failure(APIError.sessionExpired))
        let (m, _) = manager(session("a1"), api: api)
        do { _ = try await m.perform { try await api.balances() }; XCTFail("deveria falhar") }
        catch { XCTAssertEqual(error as? APIError, .sessionExpired) }
        XCTAssertEqual(api.balancesCallCount, 2, "uma única repetição")
        XCTAssertEqual(api.recordedRefreshTokens.count, 1)
    }

    func testOtpCodeInvalidNeverTriggersRefresh() async throws {
        let api = MockBeneficiosAPI()
        api.enqueueConfirm(.failure(APIError.confirmationCodeInvalid))
        let (m, _) = manager(session("a1"), api: api)
        do { _ = try await m.perform { try await api.confirmPurchase(pendingId: UUID(), code: "000000") }; XCTFail() }
        catch { XCTAssertEqual(error as? APIError, .confirmationCodeInvalid) }
        XCTAssertTrue(api.recordedRefreshTokens.isEmpty)
        XCTAssertNotNil(m.currentSession, "OTP errado não encerra sessão")
    }

    func testRefreshRejectedEndsSessionAndClearsStore() async throws {
        let api = MockBeneficiosAPI()
        api.enqueueRefresh(.failure(APIError.sessionExpired))
        let (m, store) = manager(session("a1", expiresIn: 10), api: api)
        let ended = expectation(description: "onSessionEnded")
        m.onSessionEnded { ended.fulfill() }
        do { _ = try await m.validSession(); XCTFail() } catch { XCTAssertEqual(error as? APIError, .sessionExpired) }
        await fulfillment(of: [ended], timeout: 1)
        XCTAssertNil(m.currentSession)
        XCTAssertNil(store.load())
    }

    func testNetworkFailureDuringRefreshKeepsSession() async throws {
        let api = MockBeneficiosAPI()
        api.enqueueRefresh(.failure(APIError.network))
        api.enqueueRefresh(.success(session("a2", refresh: "rt-2", expiresIn: 900)))
        let (m, store) = manager(session("a1", expiresIn: 10), api: api)
        do { _ = try await m.validSession(); XCTFail() } catch { XCTAssertEqual(error as? APIError, .network) }
        XCTAssertEqual(store.load()?.accessToken, "a1", "refresh pode seguir válido")
        let s = try await m.validSession()
        XCTAssertEqual(s.accessToken, "a2", "falha anterior não fica presa na tarefa compartilhada")
    }

    func testStaleTokenUsesAlreadyRenewedSession() async throws {
        let api = MockBeneficiosAPI()
        api.enqueueRefresh(.success(session("a2", refresh: "rt-2")))
        let (m, _) = manager(session("a1"), api: api)
        _ = try await m.refresh(replacing: "a1")
        let again = try await m.refresh(replacing: "a1")
        XCTAssertEqual(again.accessToken, "a2")
        XCTAssertEqual(api.recordedRefreshTokens, ["rt-1"])
    }

    func testNoRefreshTokenOrExpiredRefreshRequiresLogin() async throws {
        for initial in [session("a1", refresh: nil, expiresIn: 10), session("a1", expiresIn: 10, refreshIn: 5)] {
            let api = MockBeneficiosAPI()
            let (m, store) = manager(initial, api: api)
            do { _ = try await m.validSession(); XCTFail() } catch { XCTAssertEqual(error as? APIError, .sessionExpired) }
            XCTAssertTrue(api.recordedRefreshTokens.isEmpty)
            XCTAssertNil(store.load())
        }
    }

    func testEndDuringRefreshDiscardsLateResult() async throws {
        let api = MockBeneficiosAPI()
        api.enqueueRefresh(.success(session("a2", refresh: "rt-2", expiresIn: 900)))
        let release = AsyncGate()
        api.setRefreshGate { await release.wait() }
        let (m, store) = manager(session("a1", expiresIn: 10), api: api)
        let pending = Task { try await m.validSession() }
        while api.recordedRefreshTokens.isEmpty { await Task.yield() }
        m.end()
        await release.open()
        do { _ = try await pending.value; XCTFail() } catch { XCTAssertEqual(error as? APIError, .sessionExpired) }
        XCTAssertNil(m.currentSession, "renovação tardia não reinstala sessão encerrada")
        XCTAssertNil(store.load())
    }

    /// Troca de usuário durante requisição em voo: o 401 de A não é reexecutado com o token de B.
    func testStale401AfterUserSwitchIsNotReplayedWithNewUser() async throws {
        let api = MockBeneficiosAPI()
        let (m, _) = manager(session("a1"), api: api)
        let release = AsyncGate()
        let calls = Counter()
        let pending = Task {
            try await m.perform { () -> String in
                let n = await calls.next()
                if n == 1 { await release.wait(); throw APIError.sessionExpired }
                return m.accessToken ?? "nil"
            }
        }
        while await calls.value == 0 { await Task.yield() }
        m.discard()
        m.adopt(session("b1", refresh: "rt-b", user: UUID()))
        await release.open()
        do { _ = try await pending.value; XCTFail("não pode repetir com a sessão de B") }
        catch { XCTAssertEqual(error as? APIError, .sessionExpired) }
        let total = await calls.value
        XCTAssertEqual(total, 1)
        XCTAssertTrue(api.recordedRefreshTokens.isEmpty)
        XCTAssertEqual(m.accessToken, "b1", "sessão de B intacta")
    }

    func testAdoptAndDiscardDoNotTouchStore() {
        let api = MockBeneficiosAPI()
        let (m, store) = manager(session("a1"), api: api)
        m.discard()
        XCTAssertNil(m.currentSession)
        XCTAssertEqual(store.load()?.accessToken, "a1", "limpeza persistente é do AppViewModel")
        m.adopt(session("a2"))
        XCTAssertEqual(m.accessToken, "a2")
    }

    func testStartReplacesSessionAndPersists() throws {
        let api = MockBeneficiosAPI()
        let (m, store) = manager(nil, api: api)
        XCTAssertNil(m.accessToken)
        try m.start(session("b1", user: UUID()))
        XCTAssertEqual(store.load()?.accessToken, "b1")
        XCTAssertEqual(m.accessToken, "b1")
    }

    func testRefreshForDifferentUserIsRejected() async throws {
        let api = MockBeneficiosAPI()
        api.enqueueRefresh(.success(session("x", refresh: "rt-x", user: UUID())))
        let (m, store) = manager(session("a1", expiresIn: 10), api: api)
        let ended = expectation(description: "onSessionEnded")
        m.onSessionEnded { ended.fulfill() }
        do { _ = try await m.validSession(); XCTFail() } catch { XCTAssertEqual(error as? APIError, .sessionExpired) }
        await fulfillment(of: [ended], timeout: 1)
        XCTAssertNil(m.currentSession)
        XCTAssertNil(store.load(), "IOS-1: Keychain limpo na divergência de identidade")
    }

    /// IOS-2: chamadores concorrentes da mesma renovação persistem uma única vez.
    func testConcurrentRefreshPersistsOnce() async throws {
        let api = MockBeneficiosAPI()
        api.enqueueRefresh(.success(session("a2", refresh: "rt-2", expiresIn: 900)))
        api.setRefreshGate { try? await Task.sleep(nanoseconds: 50_000_000) }
        let store = CountingStore(initialSession: session("a1", expiresIn: 10))
        let (m, _) = manager(nil, api: api, store: store)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<6 { group.addTask { _ = try await m.validSession() } }
            try await group.waitForAll()
        }
        XCTAssertEqual(store.saves, 1)
    }
}

final class CountingStore: SessionStore, @unchecked Sendable {
    private let inner: InMemorySessionStore
    private let countLock = NSLock()
    private var _saves = 0
    var saves: Int { countLock.withLock { _saves } }
    init(initialSession: Session?) { inner = InMemorySessionStore(initialSession: initialSession) }
    func load() -> Session? { inner.load() }
    func save(_ session: Session) throws {
        countLock.withLock { _saves += 1 }
        try inner.save(session)
    }
    func clear() -> Bool { inner.clear() }
}

actor Counter {
    private(set) var value = 0
    func next() -> Int { value += 1; return value }
}

actor AsyncGate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        waiters.forEach { $0.resume() }
        waiters.removeAll()
    }
}
