import XCTest
import Security
@testable import BeneficiosCore

final class KeychainFailureTests: XCTestCase {
    // Fake síncrono, restrito a cada teste; não exercita acesso concorrente.
    private final class FakeKeychain: KeychainClient, @unchecked Sendable {
        var readStatus = errSecSuccess
        var updateStatus = errSecSuccess
        var addStatus = errSecSuccess
        var deleteStatus = errSecSuccess
        var data: Data?
        var addCalls = 0
        var deleteCalls = 0

        func read(_ query: CFDictionary) -> (OSStatus, Data?) { (readStatus, data) }
        func update(_ query: CFDictionary, attributes: CFDictionary) -> OSStatus {
            if updateStatus == errSecSuccess {
                data = (attributes as NSDictionary)[kSecValueData as String] as? Data
            }
            return updateStatus
        }
        func add(_ query: CFDictionary) -> OSStatus {
            addCalls += 1
            if addStatus == errSecSuccess {
                data = (query as NSDictionary)[kSecValueData as String] as? Data
            }
            return addStatus
        }
        func delete(_ query: CFDictionary) -> OSStatus {
            deleteCalls += 1
            if deleteStatus == errSecSuccess { data = nil }
            return deleteStatus
        }
    }

    func testReadFailureDoesNotExposeValidPayloadOrDeleteIt() throws {
        let keychain = FakeKeychain()
        let session = TestSupport.session()
        keychain.data = try JSONEncoder().encode(session)
        keychain.readStatus = errSecInteractionNotAllowed
        let store = KeychainSessionStore(service: "test", account: "synthetic", keychain: keychain)
        XCTAssertNil(store.load())
        XCTAssertEqual(keychain.deleteCalls, 0)
        keychain.readStatus = errSecSuccess
        XCTAssertEqual(store.load(), session)
    }

    func testUpdateFailureReportsStatusWithoutAddingOrChangingToken() throws {
        let keychain = FakeKeychain()
        let previous = try JSONEncoder().encode(TestSupport.session())
        keychain.data = previous
        keychain.updateStatus = errSecAuthFailed
        let store = KeychainSessionStore(service: "test", account: "synthetic", keychain: keychain)
        XCTAssertThrowsError(try store.save(TestSupport.session(token: "synthetic-new-token"))) {
            XCTAssertEqual($0 as? SessionStoreError, .keychainFailure(errSecAuthFailed))
        }
        XCTAssertEqual(keychain.addCalls, 0)
        XCTAssertEqual(keychain.data, previous)
    }

    func testAddFailureAfterMissingItemReportsAddStatus() {
        let keychain = FakeKeychain()
        keychain.updateStatus = errSecItemNotFound
        keychain.addStatus = errSecNotAvailable
        let store = KeychainSessionStore(service: "test", account: "synthetic", keychain: keychain)
        XCTAssertThrowsError(try store.save(TestSupport.session())) {
            XCTAssertEqual($0 as? SessionStoreError, .keychainFailure(errSecNotAvailable))
        }
        XCTAssertEqual(keychain.addCalls, 1)
        XCTAssertNil(keychain.data)
    }

    func testDeleteFailureReturnsFalseAndRemoveThrowsWithoutErasingToken() throws {
        let keychain = FakeKeychain()
        let previous = try JSONEncoder().encode(TestSupport.session())
        keychain.data = previous
        keychain.deleteStatus = errSecInteractionNotAllowed
        let store = KeychainSessionStore(service: "test", account: "synthetic", keychain: keychain)
        XCTAssertFalse(store.clear())
        XCTAssertEqual(keychain.data, previous)
        XCTAssertThrowsError(try store.remove()) {
            XCTAssertEqual($0 as? SessionStoreError, .keychainFailure(errSecInteractionNotAllowed))
        }
        XCTAssertEqual(keychain.deleteCalls, 2)
        XCTAssertEqual(keychain.data, previous)
    }

    func testMissingItemIsSuccessfulClear() throws {
        let keychain = FakeKeychain()
        keychain.deleteStatus = errSecItemNotFound
        let store = KeychainSessionStore(service: "test", account: "synthetic", keychain: keychain)
        XCTAssertTrue(store.clear())
        XCTAssertFalse(try store.remove())
    }
}
