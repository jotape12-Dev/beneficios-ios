import XCTest
import BeneficiosCore

final class AppTestsPlaceholder: XCTestCase {
    func testCoreModuleLinks() {
        XCTAssertEqual(Money.format(cents: 12345), "R$ 123,45")
    }
}
