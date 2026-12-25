import Foundation
import BeneficiosCore

enum DateFormatting {
    private static let ptBRFormatter = makeFormatter()
    private static let serviceFormatter: DateFormatter = {
        let formatter = makeFormatter()
        formatter.timeZone = DiagnosisRequest.serviceTimeZone
        return formatter
    }()

    private static func makeFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "pt_BR")
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter
    }

    static func formatPtBR(_ date: Date) -> String {
        ptBRFormatter.string(from: date)
    }

    /// No fuso do serviço, para a lista concordar com as datas escritas no texto dele.
    static func formatService(_ date: Date) -> String {
        serviceFormatter.string(from: date)
    }
}

#if canImport(UIKit)
import UIKit
#endif

enum ClipboardHelper {
    static func copy(_ text: String) {
        #if canImport(UIKit)
        UIPasteboard.general.string = text
        #endif
    }
}
