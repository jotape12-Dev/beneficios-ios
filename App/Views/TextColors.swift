import SwiftUI
import UIKit

/// Cores de texto do app. No claro, as do sistema ficam abaixo de 4,5:1 sobre a célula branca; no escuro, são as do sistema.
extension UIColor {
    static let textPositive = textColor(light: 0x007A2D, dark: .systemGreen)
    static let textWarning = textColor(light: 0xB34B00, dark: .systemOrange)
    static let textNegative = textColor(light: 0xD70015, dark: .systemRed)

    private static func textColor(light: Int, dark: UIColor) -> UIColor {
        UIColor { traits in
            guard traits.userInterfaceStyle != .dark else { return dark.resolvedColor(with: traits) }
            return UIColor(red: CGFloat(light >> 16 & 0xFF) / 255, green: CGFloat(light >> 8 & 0xFF) / 255,
                           blue: CGFloat(light & 0xFF) / 255, alpha: 1)
        }
    }
}

extension ShapeStyle where Self == Color {
    static var textPositive: Color { Color(uiColor: .textPositive) }
    static var textWarning: Color { Color(uiColor: .textWarning) }
    static var textNegative: Color { Color(uiColor: .textNegative) }
}
