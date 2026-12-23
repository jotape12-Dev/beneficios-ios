import XCTest
import SwiftUI
import BeneficiosCore
@testable import BeneficiosApp

@MainActor
final class MoneyTextTests: XCTestCase {
    /// A API guarda centavos em BIGINT, sem teto: o maior valor é `Int64.max`.
    func testLargestApiAmountFitsOneLineAtEveryTextSize() {
        let text = "+ " + Money.format(cents: .max)
        XCTAssertEqual(text, "+ R$ 92.233.720.368.547.758,07")
        // Linha com seta no iPhone de 320 pt (SE com zoom de tela), o caso mais estreito.
        let narrowest: CGFloat = 210
        let sizes: [UIContentSizeCategory] = [.extraSmall, .small, .medium, .large, .extraLarge, .extraExtraLarge,
            .extraExtraExtraLarge, .accessibilityMedium, .accessibilityLarge, .accessibilityExtraLarge,
            .accessibilityExtraExtraLarge, .accessibilityExtraExtraExtraLarge]
        for size in sizes {
            let traits = UITraitCollection(preferredContentSizeCategory: size)
            for style in [UIFont.TextStyle.body, .headline, .title2] {
                let points = UIFont.preferredFont(forTextStyle: style, compatibleWith: traits).pointSize
                let width = (text as NSString).size(withAttributes: [.font: UIFont.monospacedDigitSystemFont(ofSize: points, weight: .bold)]).width
                XCTAssertLessThanOrEqual(width * MoneyText.minimumScale, narrowest, "\(style.rawValue) em \(size.rawValue)")
            }
        }
    }

    /// Valor longo não pode ocupar mais altura que um curto: isso seria quebra de linha.
    func testLongAmountStaysOnOneLine() {
        func height(_ cents: Int64) -> CGFloat {
            let view = MoneyText(cents: cents).font(.title2.bold()).environment(\.dynamicTypeSize, .accessibility5)
            return UIHostingController(rootView: view).sizeThatFits(in: CGSize(width: 270, height: 2000)).height
        }
        XCTAssertGreaterThan(height(100), 0)
        XCTAssertLessThanOrEqual(height(.max), height(100))
    }
}
