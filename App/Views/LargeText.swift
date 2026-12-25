import SwiftUI
import BeneficiosCore

/// Todo valor em dinheiro da tela passa por aqui: uma linha só, que reduz a letra em vez de quebrar ou cortar.
/// A escala mínima comporta o maior valor da API (`Int64.max` centavos) no maior texto; ver `MoneyTextTests`.
struct MoneyText: View {
    static let minimumScale: CGFloat = 0.2
    let text: String

    init(cents: Int64, prefix: String = "") { text = prefix + Money.format(cents: cents) }

    var body: some View {
        Text(text).lineLimit(1).minimumScaleFactor(Self.minimumScale)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Lado a lado quando cabe; empilhado nos tamanhos de acessibilidade ou quando um valor longo
/// não deixa espaço para o texto ao lado.
struct AdaptiveRow<Leading: View, Trailing: View>: View {
    var alignment: VerticalAlignment = .center
    @ViewBuilder let leading: Leading
    /// Recebe o alinhamento do lado em que ficou.
    @ViewBuilder let trailing: (HorizontalAlignment) -> Trailing
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            stacked
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: alignment) {
                    leading
                    Spacer(minLength: 8)
                    trailing(.trailing).layoutPriority(1)
                }
                stacked
            }
        }
    }

    private var stacked: some View {
        VStack(alignment: .leading, spacing: 8) {
            leading
            trailing(.leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension View {
    /// Texto que pode quebrar linha dentro de `AdaptiveRow`: pede só uma largura mínima razoável.
    func wrapsInRow() -> some View { 
        fixedSize(horizontal: false, vertical: true)
            .frame(idealWidth: 110, maxWidth: .infinity, alignment: .leading)
    }
}

/// Identificador completo da carteira, para conferência: o campo de uma linha corta o final, onde os UUIDs diferem.
struct WalletIdCheck: View {
    let id: String
    let identifier: String

    var body: some View {
        Text(id).font(.footnote.monospaced()).foregroundStyle(.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel("Identificador completo: \(id)")
            .accessibilityIdentifier(identifier)
    }
}

private struct ScreenTitle: ViewModifier {
    let title: String
    @Environment(\.dynamicTypeSize) private var typeSize

    func body(content: Content) -> some View {
        content.navigationTitle(title)
            .navigationBarTitleDisplayMode(typeSize >= .xxxLarge ? .inline : .automatic)
    }
}

extension View {
    /// O título grande não quebra linha e sai cortado com letra grande; o compacto cabe.
    func screenTitle(_ title: String) -> some View { modifier(ScreenTitle(title: title)) }
}
