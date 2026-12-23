import SwiftUI

/// Lado a lado nos tamanhos comuns; empilhado nos de acessibilidade, em que duas colunas
/// partem valores, datas e botões no meio da palavra.
struct AdaptiveRow<Leading: View, Trailing: View>: View {
    var alignment: VerticalAlignment = .center
    @ViewBuilder let leading: Leading
    @ViewBuilder let trailing: Trailing
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                leading
                trailing
            }
        } else {
            HStack(alignment: alignment) {
                leading
                Spacer(minLength: 8)
                trailing.layoutPriority(1) // o valor não quebra; quem quebra é o texto ao lado
            }
        }
    }
}

/// Identificador completo da carteira, para conferência: o campo de uma linha corta o final, onde os UUIDs diferem.
struct WalletIdCheck: View {
    let id: String
    let identifier: String

    var body: some View {
        Text(id).font(.footnote.monospaced()).foregroundStyle(.secondary)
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
