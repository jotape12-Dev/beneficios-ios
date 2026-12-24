import XCTest
import UIKit
@testable import BeneficiosApp

final class TextColorsTests: XCTestCase {
    private func components(_ color: UIColor, _ traits: UITraitCollection) -> [Double] {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
        color.resolvedColor(with: traits).getRed(&r, green: &g, blue: &b, alpha: nil)
        return [r, g, b].map(Double.init)
    }

    private func luminance(_ rgb: [Double]) -> Double {
        let c = rgb.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
        return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]
    }

    func testTextColorsReachMinimumContrastAndKeepDarkSystemColors() {
        let colors: [(UIColor, UIColor)] = [(.textPositive, .systemGreen), (.textWarning, .systemOrange), (.textNegative, .systemRed)]
        for style in [UIUserInterfaceStyle.light, .dark] {
            let traits = UITraitCollection(userInterfaceStyle: style)
            let cell = luminance(components(.secondarySystemGroupedBackground, traits))
            for (color, system) in colors {
                let text = luminance(components(color, traits))
                XCTAssertGreaterThanOrEqual((max(text, cell) + 0.05) / (min(text, cell) + 0.05), 4.5)
                if style == .dark { XCTAssertEqual(components(color, traits), components(system, traits)) }
            }
        }
    }
}
