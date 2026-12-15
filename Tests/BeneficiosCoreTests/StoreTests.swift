import XCTest
import Security
@testable import BeneficiosCore

final class StoreTests: XCTestCase {
    func testInMemoryRoundTrip() throws {
        let store = InMemorySessionStore()
        XCTAssertNil(store.load())
        let s = TestSupport.session()
        try store.save(s); XCTAssertEqual(store.load(), s)
        store.clear(); XCTAssertNil(store.load())
    }

    func testMockEmptyQueueFailsExplicitlyAndNeverStoresPassword() async {
        let api = MockBeneficiosAPI()
        do { _ = try await api.login(username: "u", password: "segredo"); XCTFail() }
        catch { XCTAssertEqual(error as? MockBeneficiosAPIError, .emptyQueue("login")) }
        XCTAssertEqual(api.recordedLoginUsernames, ["u"])
    }

    // Keychain: roda no simulador (xcodebuild); em macOS o login keychain pode estar bloqueado.
    func testKeychainOverwriteClearAndCorruption() throws {
        #if os(macOS)
        throw XCTSkip("Keychain testado no simulador iOS")
        #else
        let service = "dev.beneficios.tests.\(UUID().uuidString)"
        let store = KeychainSessionStore(service: service, account: "t")
        defer { store.clear() }
        XCTAssertNil(store.load())
        let a = TestSupport.session(perfil: .colaborador)
        let b = TestSupport.session(token: TestSupport.validJWT(perfil: "RH"), perfil: .rh)
        try store.save(a); XCTAssertEqual(store.load(), a)
        try store.save(b); XCTAssertEqual(store.load(), b)
        store.clear(); XCTAssertNil(store.load())
        XCTAssertTrue(store.clear()) // idempotente (errSecItemNotFound)

        // P1: atributo de acessibilidade gravado
        try store.save(a)
        var attrs: CFTypeRef?
        XCTAssertEqual(SecItemCopyMatching([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                            kSecAttrAccount as String: "t", kSecReturnAttributes as String: true] as CFDictionary, &attrs), errSecSuccess)
        let accessible = (attrs as? [String: Any])?[kSecAttrAccessible as String] as? String
        XCTAssertEqual(accessible, kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String)
        XCTAssertTrue(store.clear()); XCTAssertNil(store.load())

        // P7: JSON VÁLIDO com perfil inválido / uid inválido => limpa e devolve nil
        let bad = [#"{"accessToken":"t","expiresAt":1,"perfil":"ADMIN","userId":"11111111-2222-3333-4444-555555555555"}"#,
                   #"{"accessToken":"t","expiresAt":1,"perfil":"RH","userId":"nao-uuid"}"#]
        for json in bad {
            let item: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                       kSecAttrAccount as String: "t", kSecValueData as String: Data(json.utf8)]
            XCTAssertEqual(SecItemAdd(item as CFDictionary, nil), errSecSuccess)
            XCTAssertNil(store.load())
            XCTAssertEqual(SecItemCopyMatching([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                                kSecAttrAccount as String: "t"] as CFDictionary, nil), errSecItemNotFound, "limpou")
        }

        // corrompido: grava lixo direto e espera limpeza
        let junk: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                   kSecAttrAccount as String: "t", kSecValueData as String: Data("lixo".utf8)]
        XCTAssertEqual(SecItemAdd(junk as CFDictionary, nil), errSecSuccess)
        XCTAssertNil(store.load())
        XCTAssertEqual(SecItemCopyMatching([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                            kSecAttrAccount as String: "t"] as CFDictionary, nil), errSecItemNotFound)
        #endif
    }
}
