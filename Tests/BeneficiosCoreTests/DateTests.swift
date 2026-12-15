import XCTest
@testable import BeneficiosCore

final class DateTests: XCTestCase {
    private struct Box: Decodable { let at: Date }

    private func decode(_ s: String) throws -> Date {
        try JSONDecoder.beneficios().decode(Box.self, from: Data(#"{"at":"\#(s)"}"#.utf8)).at
    }

    func testFractionDigits0To9() throws {
        let base = 1_700_000_000.0 // 2023-11-14T22:13:20Z
        XCTAssertEqual(try decode("2023-11-14T22:13:20Z").timeIntervalSince1970, base, accuracy: 1e-6)
        for digits in 1...9 {
            let frac = String(repeating: "5", count: 1) + String(repeating: "0", count: digits - 1)
            XCTAssertEqual(try decode("2023-11-14T22:13:20.\(frac)Z").timeIntervalSince1970, base + 0.5, accuracy: 1e-6, "\(digits)")
        }
        XCTAssertEqual(try decode("2023-11-14T22:13:20.123456Z").timeIntervalSince1970, base + 0.123456, accuracy: 1e-5)
        XCTAssertEqual(try decode("2023-11-14T22:13:20.123456789Z").timeIntervalSince1970, base + 0.123456789, accuracy: 1e-5)
    }

    func testOffsetAndInvalid() throws {
        XCTAssertEqual(try decode("2023-11-14T19:13:20.250-03:00").timeIntervalSince1970, 1_700_000_000.25, accuracy: 1e-6)
        XCTAssertThrowsError(try decode("ontem"))
        XCTAssertThrowsError(try decode("2023-11-14T22:13:20.1234567890Z"))
        XCTAssertThrowsError(try decode("2023-11-14T22:13:20.Z"))
    }
}
