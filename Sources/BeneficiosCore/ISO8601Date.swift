import Foundation

/// Parser de datas ISO-8601 emitidas pelo backend (`java.time.Instant`).
///
/// O backend emite fração de segundo variável (0 a 9 dígitos: medido 9 no `expiresAt` do login
/// e 6 no `criadoEm`). `ISO8601DateFormatter` do Foundation não aceita de forma confiável
/// frações com mais de 3 dígitos, então a fração é separada e somada manualmente.
public enum ISO8601Date {
    public static func parse(_ text: String) -> Date? {
        var base = text
        var fraction: TimeInterval = 0

        if let dot = text.firstIndex(of: ".") {
            var end = text.index(after: dot)
            while end < text.endIndex, text[end].isASCII, text[end].isNumber {
                end = text.index(after: end)
            }
            let digits = text[text.index(after: dot)..<end]
            guard (1...9).contains(digits.count) else { return nil }
            var divisor: Double = 1
            var value: Double = 0
            for ch in digits {
                guard let d = ch.wholeNumberValue else { return nil }
                value = value * 10 + Double(d)
                divisor *= 10
            }
            fraction = value / divisor
            base = String(text[..<dot]) + String(text[end...])
        }

        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        guard let date = formatter.date(from: base) else { return nil }
        return date.addingTimeInterval(fraction)
    }

    public static func decodingStrategy() -> JSONDecoder.DateDecodingStrategy {
        .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            guard let date = parse(text) else {
                throw DecodingError.dataCorruptedError(
                    in: container,
                    debugDescription: "Data ISO-8601 inválida"
                )
            }
            return date
        }
    }
}

extension JSONDecoder {
    /// Decoder padrão para respostas do backend.
    public static func beneficios() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = ISO8601Date.decodingStrategy()
        return decoder
    }
}

extension ISO8601Date {
    /// Formata em UTC com milissegundos (aceito pelo `OffsetDateTime.parse` do backend).
    public static func format(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter.string(from: date)
    }
}
