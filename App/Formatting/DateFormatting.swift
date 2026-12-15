import Foundation

enum DateFormatting {
    private static let ptBRFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "pt_BR")
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter
    }()

    static func formatPtBR(_ date: Date) -> String {
        ptBRFormatter.string(from: date)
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
