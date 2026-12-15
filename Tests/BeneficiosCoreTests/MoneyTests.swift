import XCTest
@testable import BeneficiosCore

final class MoneyTests: XCTestCase {
    func testParseTable() {
        let valid: [(String, Int64)] = [
            ("10", 1000), ("10,5", 1050), ("10,50", 1050), ("10.5", 1050), ("10.50", 1050),
            ("1.000,00", 100000), ("1.234,56", 123456), ("1.234.567", 123456700), ("0,50", 50),
            ("0,01", 1), ("1000", 100000), ("R$ 1.234,56", 123456), ("  25 ", 2500), ("999.999,99", 99999999)
        ]
        for (text, cents) in valid { XCTAssertEqual(Money.parse(text), cents, text) }

        let invalid = [
            "", "  ", "0", "0,00", "0.00", "-10", "-10,00", "+10", "10,555", "10.555", "1,2,3",
            "0.001", "10.500", "1.000", "00.123", "01.000", "007", "1.00.000", "1..000", ".50", ",50", "10,",
            "10,5.5", "1,000.50", "abc", "10 reais", "1.2345", "12345678901234567890",
            "92233720368547758,08", "9223372036854775807"
        ]
        for text in invalid { XCTAssertNil(Money.parse(text), text) }
    }

    func testParseMaxBoundary() {
        // Int64.max = 9223372036854775807 centavos = 92233720368547758,07
        XCTAssertEqual(Money.parse("92233720368547758,07"), Int64.max)
        XCTAssertNil(Money.parse("92233720368547758,08"))
        XCTAssertEqual(Money.parse("92233720368547757,99"), 9_223_372_036_854_775_799)
    }

    func testFormat() {
        XCTAssertEqual(Money.format(cents: 0), "R$ 0,00")
        XCTAssertEqual(Money.format(cents: 5), "R$ 0,05")
        XCTAssertEqual(Money.format(cents: 123456), "R$ 1.234,56")
        XCTAssertEqual(Money.format(cents: -150), "-R$ 1,50")
        XCTAssertEqual(Money.format(cents: Int64.max), "R$ 92.233.720.368.547.758,07")
        XCTAssertEqual(Money.format(cents: Int64.min), "-R$ 92.233.720.368.547.758,08")
    }
}
