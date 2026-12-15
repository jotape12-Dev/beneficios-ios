import Foundation

public struct Money: Sendable {
    private init() {}

    /// Formata centavos inteiros (`Int64`) em moeda brasileira (`R$ 1.234,56`) sem usar `Double`/`Float`.
    public static func format(cents: Int64) -> String {
        let negative = cents < 0
        let magnitude: UInt64 = cents == Int64.min
            ? UInt64(Int64.max) + 1
            : UInt64(negative ? -cents : cents)

        let reais = magnitude / 100
        let centavos = magnitude % 100

        let reaisString = formatThousands(reais)
        let centavosString = centavos < 10 ? "0\(centavos)" : "\(centavos)"
        let sign = negative ? "-" : ""
        return "\(sign)R$ \(reaisString),\(centavosString)"
    }

    /// Converte texto monetário digitado para centavos (`Int64`) usando só aritmética inteira.
    ///
    /// REGRA FECHADA (risco financeiro: erro de separador multiplicaria o valor por 100):
    /// - A vírgula é o separador decimal (1 ou 2 dígitos depois dela).
    /// - O ponto só é aceito como separador de MILHAR quando há grupos de exatamente 3 dígitos
    ///   e o primeiro grupo tem 1 a 3 dígitos sem zero à esquerda ("1.234,56", "1.234.567").
    /// - Ponto como decimal ("10.50", "10.5") só é aceito com 1 ou 2 dígitos após o ponto e SEM vírgula.
    /// - Ponto único seguido de exatamente 3 dígitos sem vírgula ("1.000", "10.500", "0.001") é
    ///   AMBÍGUO e retorna nil; o usuário deve digitar "1.000,00" ou "1000".
    /// - Zero à esquerda ("01.000", "00.123", "007") retorna nil; "0,50" é válido.
    /// - Mais de 2 casas decimais, valor <= 0, texto vazio, sinais, letras e overflow retornam nil.
    /// Aceita prefixo opcional "R$".
    public static func parse(_ text: String) -> Int64? {
        var cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("R$") || cleaned.hasPrefix("r$") {
            cleaned = String(cleaned.dropFirst(2)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if cleaned.isEmpty { return nil }
        guard cleaned.unicodeScalars.allSatisfy({ ("0"..."9").contains($0) || $0 == "." || $0 == "," }) else {
            return nil
        }

        let commaParts = cleaned.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        guard commaParts.count <= 2 else { return nil }

        let integerDigits: String
        var fraction = ""

        if commaParts.count == 2 {
            fraction = commaParts[1]
            guard (1...2).contains(fraction.count), fraction.allSatisfy({ $0.isASCII && $0.isNumber }) else {
                return nil
            }
            guard let digits = groupedDigits(fromGrouped: commaParts[0]) else { return nil }
            integerDigits = digits
        } else {
            let dotParts = cleaned.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
            if dotParts.count == 1 {
                guard let digits = groupedDigits(fromGrouped: cleaned) else { return nil }
                integerDigits = digits
            } else if dotParts.count == 2 {
                // Ponto único sem vírgula: decimal (1-2 dígitos) ou ambíguo/inválido.
                let frac = dotParts[1]
                guard (1...2).contains(frac.count), let digits = groupedDigits(fromGrouped: dotParts[0]),
                      !dotParts[0].contains(".") else { return nil }
                integerDigits = digits
                fraction = frac
            } else {
                guard let digits = groupedDigits(fromGrouped: cleaned) else { return nil }
                integerDigits = digits
            }
        }

        var reais: Int64 = 0
        for ch in integerDigits {
            guard let d = ch.wholeNumberValue else { return nil }
            let (mul, o1) = reais.multipliedReportingOverflow(by: 10)
            let (sum, o2) = mul.addingReportingOverflow(Int64(d))
            if o1 || o2 { return nil }
            reais = sum
        }
        var centavos: Int64 = 0
        for (i, ch) in fraction.enumerated() {
            guard let d = ch.wholeNumberValue else { return nil }
            centavos += Int64(d) * (i == 0 ? 10 : 1)
        }
        let (cents, o3) = reais.multipliedReportingOverflow(by: 100)
        let (total, o4) = cents.addingReportingOverflow(centavos)
        if o3 || o4 || total <= 0 { return nil }
        return total
    }

    /// Valida a parte inteira (com ou sem separadores de milhar) e devolve só os dígitos.
    private static func groupedDigits(fromGrouped value: String) -> String? {
        guard !value.isEmpty else { return nil }
        let groups = value.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard let first = groups.first, (1...3).contains(first.count) || groups.count == 1 else { return nil }
        guard groups.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } }) else { return nil }
        // Sem zero à esquerda no primeiro grupo (exceto "0" isolado).
        if first.count > 1 && first.hasPrefix("0") { return nil }
        if groups.count > 1 {
            if first == "0" { return nil }
            guard groups.dropFirst().allSatisfy({ $0.count == 3 }) else { return nil }
        }
        return groups.joined()
    }

    private static func formatThousands(_ value: UInt64) -> String {
        let digits = String(value)
        if digits.count <= 3 { return digits }
        var result = ""
        result.reserveCapacity(digits.count + (digits.count - 1) / 3)
        for (index, ch) in digits.enumerated() {
            let remaining = digits.count - index
            if index > 0 && remaining % 3 == 0 {
                result.append(".")
            }
            result.append(ch)
        }
        return result
    }
}
