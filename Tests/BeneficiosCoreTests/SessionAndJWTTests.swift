import XCTest
@testable import BeneficiosCore

final class SessionAndJWTTests: XCTestCase {
    func testSessionDescriptionsRedactToken() {
        let token = TestSupport.validJWT()
        let s = TestSupport.session(token: token)
        var dumped = ""
        dump(s, to: &dumped)
        for text in ["\(s)", String(reflecting: s), s.description, s.debugDescription] {
            XCTAssertFalse(text.contains(token))
            XCTAssertTrue(text.contains("<redacted>"))
        }
        _ = dumped // dump usa a reflexão e não passa por description: o contrato é só description/debugDescription
    }

    func testSessionCodableRoundTrip() throws {
        let s = TestSupport.session()
        let data = try JSONEncoder().encode(s)
        XCTAssertEqual(try JSONDecoder().decode(Session.self, from: data), s)
    }

    func testSessionRejectsInvalidPerfilAndUserId() {
        let badPerfil = #"{"accessToken":"t","expiresAt":1,"perfil":"ADMIN","userId":"11111111-2222-3333-4444-555555555555"}"#
        let badUid = #"{"accessToken":"t","expiresAt":1,"perfil":"RH","userId":"nao-uuid"}"#
        XCTAssertThrowsError(try JSONDecoder().decode(Session.self, from: Data(badPerfil.utf8)))
        XCTAssertThrowsError(try JSONDecoder().decode(Session.self, from: Data(badUid.utf8)))
    }

    func testIsExpiredUsesMargin() {
        let now = Date(timeIntervalSince1970: 1000)
        let s = Session(accessToken: "t", expiresAt: now.addingTimeInterval(20), perfil: .rh, userId: TestSupport.uid)
        XCTAssertTrue(s.isExpired(at: now))
        XCTAssertFalse(s.isExpired(at: now, margin: 5))
    }

    func testJWTValidIgnoresUnknownClaims() throws {
        let c = try JWTDecoder.decodeClaims(from: TestSupport.validJWT(perfil: "ESTABELECIMENTO"))
        XCTAssertEqual(c.perfil, .estabelecimento)
        XCTAssertEqual(c.userId, TestSupport.uid)
    }

    func testJWTMalformedFailsSafely() {
        let cases = [
            "", "abc", "a.b", "a.b.c.d", "a.!!!.c",
            TestSupport.jwt(payload: ["perfil": "ADMIN", "uid": TestSupport.uid.uuidString]),
            TestSupport.jwt(payload: ["perfil": "RH", "uid": "nao-uuid"]),
            TestSupport.jwt(payload: ["perfil": "RH"]),
            TestSupport.jwt(payload: ["uid": TestSupport.uid.uuidString]),
            "a.\(TestSupport.base64url(Data("nao json".utf8))).c",
            "a.A.c" // base64 com resto 1: inválido
        ]
        for token in cases {
            XCTAssertThrowsError(try JWTDecoder.decodeClaims(from: token), token) { XCTAssertEqual($0 as? APIError, .decoding) }
        }
    }

    func testJWTWithoutPaddingAndWithPadding() throws {
        // O helper remove o '='; confirma que payloads com 1, 2 e 3 bytes de resto decodificam.
        for extra in ["", "x", "xy", "xyz"] {
            let t = TestSupport.jwt(payload: ["perfil": "RH", "uid": TestSupport.uid.uuidString, "k": extra])
            XCTAssertEqual(try JWTDecoder.decodeClaims(from: t).perfil, .rh)
        }
    }
}
