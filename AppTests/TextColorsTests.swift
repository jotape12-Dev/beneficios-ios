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

    private func contrast(_ a: Double, _ b: Double) -> Double { (max(a, b) + 0.05) / (min(a, b) + 0.05) }

    func testTextColorsReachMinimumContrastAndKeepDarkSystemColors() {
        let colors: [(UIColor, UIColor)] = [(.textPositive, .systemGreen), (.textWarning, .systemOrange),
                                            (.textNegative, .systemRed), (.action, .systemBlue)]
        for style in [UIUserInterfaceStyle.light, .dark] {
            let traits = UITraitCollection(userInterfaceStyle: style)
            let cell = luminance(components(.secondarySystemGroupedBackground, traits))
            let screen = luminance(components(.systemGroupedBackground, traits))
            for (color, system) in colors {
                let text = luminance(components(color, traits))
                XCTAssertGreaterThanOrEqual(contrast(text, cell), 4.5)
                if style == .dark {
                    // A de ação é própria também no escuro; as demais são as do sistema.
                    if color != .action { XCTAssertEqual(components(color, traits), components(system, traits)) }
                } else { XCTAssertGreaterThanOrEqual(contrast(text, screen), 4.5) }
            }
        }
        // Só no claro: no escuro o secundário é o do sistema (translúcido).
        let light = UITraitCollection(userInterfaceStyle: .light)
        let secondary = luminance(components(.textSecondary, light))
        for background in [UIColor.secondarySystemGroupedBackground, .systemGroupedBackground] {
            XCTAssertGreaterThanOrEqual(contrast(secondary, luminance(components(background, light))), 4.5)
        }
        // Texto branco do botão preenchido, nos dois modos.
        for style in [UIUserInterfaceStyle.light, .dark] {
            let fill = luminance(components(.actionFill, UITraitCollection(userInterfaceStyle: style)))
            XCTAssertGreaterThanOrEqual(contrast(1, fill), 4.5)
        }
    }
}
