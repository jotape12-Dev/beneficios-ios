import XCTest
@testable import BeneficiosCore

final class PurchaseAttemptTests: XCTestCase {
    let cart = TestSupport.uid

    func submit(_ a: PurchaseAttempt, _ api: MockBeneficiosAPI, value: Int64 = 1000) async -> Result<PurchaseReceipt, Error> {
        do {
            let result = try await a.submit(carteiraId: cart, valorCentavos: value, using: api)
            guard let receipt = result.receipt else { return .failure(APIError.decoding) }
            return .success(receipt)
        } catch { return .failure(error) }
    }

    func testDefaultKeyIsLowercaseUUID() async {
        let api = MockBeneficiosAPI(); api.enqueuePurchase(.success(TestSupport.receipt()))
        _ = await submit(PurchaseAttempt(), api)
        let key = api.recordedPurchases[0].idempotencyKey
        XCTAssertEqual(key, key.lowercased())
        XCTAssertNotNil(UUID(uuidString: key))
    }

    func testSameKeyAfterUncertainErrors() async {
        let errors: [Error] = [APIError.lockTimeout, APIError.network, APIError.server(500), APIError.server(502),
                               APIError.server(504), APIError.decoding]
        for error in errors {
            let api = MockBeneficiosAPI(); let a = PurchaseAttempt()
            api.enqueuePurchase(.failure(error)); api.enqueuePurchase(.success(TestSupport.receipt()))
            _ = await submit(a, api); _ = await submit(a, api)
            let keys = api.recordedPurchases.map(\.idempotencyKey)
            XCTAssertEqual(keys.count, 2); XCTAssertEqual(keys[0], keys[1], "\(error)")
        }
    }

    func testNewKeyAfterSuccessAndDefinitiveErrors() async {
        let definitive: [APIError] = [.validation("x"), .forbidden, .notFound("x"), .conflict("x"), .unprocessable("x"), .sessionExpired]
        for error in definitive {
            let api = MockBeneficiosAPI(); let a = PurchaseAttempt()
            api.enqueuePurchase(.failure(error)); api.enqueuePurchase(.success(TestSupport.receipt()))
            _ = await submit(a, api); _ = await submit(a, api)
            XCTAssertNotEqual(api.recordedPurchases[0].idempotencyKey, api.recordedPurchases[1].idempotencyKey, "\(error)")
        }
        let api = MockBeneficiosAPI(); let a = PurchaseAttempt()
        api.enqueuePurchase(.success(TestSupport.receipt())); api.enqueuePurchase(.success(TestSupport.receipt(id: 2)))
        _ = await submit(a, api); _ = await submit(a, api)
        XCTAssertNotEqual(api.recordedPurchases[0].idempotencyKey, api.recordedPurchases[1].idempotencyKey)
        XCTAssertNil(a.currentIdempotencyKey)
    }

    func testNewKeyWhenOrderChanges() async {
        let api = MockBeneficiosAPI(); let a = PurchaseAttempt()
        api.enqueuePurchase(.failure(APIError.lockTimeout)); api.enqueuePurchase(.failure(APIError.lockTimeout))
        _ = await submit(a, api, value: 1000); _ = await submit(a, api, value: 2000)
        XCTAssertNotEqual(api.recordedPurchases[0].idempotencyKey, api.recordedPurchases[1].idempotencyKey)
    }

    func testResetClearsKey() async {
        let api = MockBeneficiosAPI(); let a = PurchaseAttempt()
        api.enqueuePurchase(.failure(APIError.network)); api.enqueuePurchase(.success(TestSupport.receipt()))
        _ = await submit(a, api)
        XCTAssertNotNil(a.currentIdempotencyKey)
        a.reset()
        XCTAssertNil(a.currentIdempotencyKey)
        _ = await submit(a, api)
        XCTAssertNotEqual(api.recordedPurchases[0].idempotencyKey, api.recordedPurchases[1].idempotencyKey)
    }

    func testReentrancyIgnoresSecondSubmitWithoutSecondRequest() async {
        let api = MockBeneficiosAPI(); let a = PurchaseAttempt()
        api.enqueuePurchase(.success(TestSupport.receipt()))
        let (stream, cont) = AsyncStream<Void>.makeStream()
        let started = expectation(description: "purchase em voo")
        api.setPurchaseGate { started.fulfill(); for await _ in stream { break } }

        let first = Task { await self.submit(a, api) }
        await fulfillment(of: [started], timeout: 5)
        XCTAssertTrue(a.isInFlight)

        let second = await submit(a, api)
        XCTAssertEqual(second.failureError as? PurchaseAttemptError, .alreadyInFlight)
        XCTAssertEqual(api.recordedPurchases.count, 1)

        cont.yield(); 
        if case .failure = await first.value { XCTFail("primeiro deveria ter sucesso") }
        XCTAssertFalse(a.isInFlight)
    }

    /// A em voo -> reset -> B começa e define chave -> A termina -> chave/estado de B intactos.
    func testResetDuringFlightThenNewSubmitKeepsLaterKeyAndDiscardsOldResult() async {
        let api = MockBeneficiosAPI(); let a = PurchaseAttempt()
        api.enqueuePurchase(.failure(APIError.conflict("antigo")))   // resultado de A
        api.enqueuePurchase(.failure(APIError.network))              // resultado de B (mantém chave)
        let (streamA, contA) = AsyncStream<Void>.makeStream()
        let startedA = expectation(description: "A em voo")
        api.setPurchaseGate { startedA.fulfill(); for await _ in streamA { break } }
        let first = Task { await self.submit(a, api, value: 1000) }
        await fulfillment(of: [startedA], timeout: 5)

        a.reset()                                  // logout/401: libera inFlight
        XCTAssertFalse(a.isInFlight)
        XCTAssertNil(a.currentIdempotencyKey)

        api.setPurchaseGate(nil)                   // B não suspende
        let b = await submit(a, api, value: 2000)  // B começa na hora
        XCTAssertEqual(b.failureError as? APIError, .network)
        let keyB = a.currentIdempotencyKey
        XCTAssertNotNil(keyB)

        contA.yield()                              // A termina (geração antiga)
        let resultA = await first.value
        XCTAssertEqual(resultA.failureError as? PurchaseAttemptError, .superseded)
        XCTAssertEqual(a.currentIdempotencyKey, keyB, "chave de B intacta")
        XCTAssertFalse(a.isInFlight)
        XCTAssertEqual(api.recordedPurchases.count, 2)
        XCTAssertNotEqual(api.recordedPurchases[0].idempotencyKey, api.recordedPurchases[1].idempotencyKey)
    }

    func testOldSuccessAfterResetIsDiscarded() async {
        let api = MockBeneficiosAPI(); let a = PurchaseAttempt()
        api.enqueuePurchase(.success(TestSupport.receipt()))
        let (stream, cont) = AsyncStream<Void>.makeStream()
        let started = expectation(description: "em voo")
        api.setPurchaseGate { started.fulfill(); for await _ in stream { break } }
        let first = Task { await self.submit(a, api) }
        await fulfillment(of: [started], timeout: 5)
        a.reset(); cont.yield()
        let old = await first.value
        XCTAssertEqual(old.failureError as? PurchaseAttemptError, .superseded)
    }
}

private extension Result {
    var failureError: Failure? { if case .failure(let e) = self { return e }; return nil }
}
