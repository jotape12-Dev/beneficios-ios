import SwiftUI
import UIKit

/// Cores de texto do app. No claro, as do sistema ficam abaixo de 4,5:1 sobre os fundos das listas; no escuro, são as do sistema,
/// menos a de ação: o azul do sistema fica em 3,71 sobre o fundo dos botões tingidos.
extension UIColor {
    static let textPositive = textColor(light: 0x007A2D, dark: .systemGreen)
    static let textWarning = textColor(light: 0xB34B00, dark: .systemOrange)
    static let textNegative = textColor(light: 0xC00012, dark: .systemRed)
    static let textSecondary = textColor(light: 0x5C5C61, dark: .secondaryLabel)
    /// Botões e links. Aplicado como `tint` na raiz.
    static let action = textColor(light: 0x0060C0, dark: rgb(0x5EB0FF))
    /// Fundo de botão preenchido, com texto branco por cima (6,1:1). Igual no claro e no escuro.
    static let actionFill = rgb(0x0060C0)

    private static func rgb(_ value: Int) -> UIColor {
        UIColor(red: CGFloat(value >> 16 & 0xFF) / 255, green: CGFloat(value >> 8 & 0xFF) / 255,
                blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    private static func textColor(light: Int, dark: UIColor) -> UIColor {
        UIColor { traits in
            guard traits.userInterfaceStyle != .dark else { return dark.resolvedColor(with: traits) }
            return rgb(light)
        }
    }
}

extension ShapeStyle where Self == Color {
    static var textPositive: Color { Color(uiColor: .textPositive) }
    static var textWarning: Color { Color(uiColor: .textWarning) }
    static var textNegative: Color { Color(uiColor: .textNegative) }
    static var textSecondary: Color { Color(uiColor: .textSecondary) }
    static var action: Color { Color(uiColor: .action) }
    static var actionFill: Color { Color(uiColor: .actionFill) }
}

extension View {
    /// Para `LabeledContent`: o valor sai na cor de texto principal. O cinza do sistema fica abaixo de 4,5:1 no claro.
    func readableValue() -> some View { foregroundStyle(.primary, Color.textSecondary) }
}

extension View {
    /// Botão preenchido: o texto é sempre branco, então o fundo não pode acompanhar o `tint` claro do escuro.
    func filledButton() -> some View { buttonStyle(.borderedProminent).tint(.actionFill) }
}

/// Cabeçalho de seção: o cinza do sistema fica abaixo de 4,5:1 no claro.
struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).foregroundStyle(.textSecondary) }
}

/// Informação que não é botão: ícone neutro, nunca na cor de ação.
struct InfoLabel: View {
    let text: String
    let symbol: String
    var body: some View {
        Label { Text(text) } icon: { Image(systemName: symbol).foregroundStyle(.textSecondary) }
    }
}
