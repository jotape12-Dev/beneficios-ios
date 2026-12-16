import XCTest
@testable import BeneficiosCore

/// Composição real (URLSession falsa): refresh em runtime transparente para as ViewModels.
final class AuthenticatedAPITests: XCTestCase {
    let base = URL(string: "http://localhost:8080")!
    let t0 = Date()

    func tokenBody(access: String, refresh: String) throws -> Data {
        var body = try Fixture.load("refresh_200").bodyJSON
        body["accessToken"] = access
        body["refreshToken"] = refresh
        body["expiresAt"] = ISO8601Date.format(t0.addingTimeInterval(900))
        body["refreshExpiresAt"] = ISO8601Date.format(t0.addingTimeInterval(86_400))
        return try JSONSerialization.data(withJSONObject: body)
    }

    func stored(access: String, expiresIn: TimeInterval) -> Session {
        Session(accessToken: access, expiresAt: t0.addingTimeInterval(expiresIn), perfil: .colaborador,
                userId: TestSupport.uid, refreshToken: "rt-1", refreshExpiresAt: t0.addingTimeInterval(86_400))
    }

    func testExpired401IsRefreshedAndRetriedWithNewToken() async throws {
        let newJWT = TestSupport.validJWT()
        FakeURLProtocol.reset([
            try Fixture.load("auth_401_token_expirado").reply,
            .http(status: 200, contentType: "application/json", body: try tokenBody(access: newJWT, refresh: "rt-2")),
            try Fixture.load("tentativas_200_vazia").reply
        ])
        let store = InMemorySessionStore(initialSession: stored(access: "old", expiresIn: 600))
        let (api, _) = AuthenticatedBeneficiosAPI.live(baseURL: base, store: store, session: FakeURLProtocol.makeSession())
        let page = try await api.attempts(try AttemptQuery())
        XCTAssertTrue(page.items.isEmpty)
        let reqs = FakeURLProtocol.requests
        XCTAssertEqual(reqs.map { $0.url?.path }, ["/carteiras/me/tentativas", "/auth/refresh", "/carteiras/me/tentativas"])
        XCTAssertEqual(reqs[0].value(forHTTPHeaderField: "Authorization"), "Bearer old")
        XCTAssertNil(reqs[1].value(forHTTPHeaderField: "Authorization"))
        XCTAssertEqual(reqs[2].value(forHTTPHeaderField: "Authorization"), "Bearer \(newJWT)")
        XCTAssertEqual(store.load()?.refreshToken, "rt-2")
    }

    func testPreemptiveRefreshBeforeRequest() async throws {
        let newJWT = TestSupport.validJWT()
        FakeURLProtocol.reset([
            .http(status: 200, contentType: "application/json", body: try tokenBody(access: newJWT, refresh: "rt-2")),
            try Fixture.load("saldo_200").reply
        ])
        let store = InMemorySessionStore(initialSession: stored(access: "old", expiresIn: 5))
        let (api, _) = AuthenticatedBeneficiosAPI.live(baseURL: base, store: store, session: FakeURLProtocol.makeSession())
        _ = try await api.balances()
        XCTAssertEqual(FakeURLProtocol.requests.map { $0.url?.path }, ["/auth/refresh", "/carteiras/me/saldo"])
        XCTAssertEqual(FakeURLProtocol.requests[1].value(forHTTPHeaderField: "Authorization"), "Bearer \(newJWT)")
    }

    func testRejectedRefreshSurfacesSessionExpiredAndClears() async throws {
        FakeURLProtocol.reset([try Fixture.load("auth_401_token_expirado").reply, try Fixture.load("refresh_401_reuso").reply])
        let store = InMemorySessionStore(initialSession: stored(access: "old", expiresIn: 600))
        let (api, _) = AuthenticatedBeneficiosAPI.live(baseURL: base, store: store, session: FakeURLProtocol.makeSession())
        do { _ = try await api.balances(); XCTFail() } catch { XCTAssertEqual(error as? APIError, .sessionExpired) }
        XCTAssertNil(store.load())
        XCTAssertNil(api.sessions.currentSession)
        XCTAssertEqual(FakeURLProtocol.requests.count, 2, "sem segunda tentativa após refresh rejeitado")
    }

    func testWrongOtpDoesNotRefresh() async throws {
        FakeURLProtocol.reset([try Fixture.load("confirmar_401_codigo").reply])
        let store = InMemorySessionStore(initialSession: stored(access: "old", expiresIn: 600))
        let (api, _) = AuthenticatedBeneficiosAPI.live(baseURL: base, store: store, session: FakeURLProtocol.makeSession())
        do { _ = try await api.confirmPurchase(pendingId: UUID(), code: "000000"); XCTFail() }
        catch { XCTAssertEqual(error as? APIError, .confirmationCodeInvalid) }
        XCTAssertEqual(FakeURLProtocol.requests.count, 1)
        XCTAssertNotNil(store.load())
    }
}
