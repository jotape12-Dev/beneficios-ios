import SwiftUI

/// Anúncio ao VoiceOver sem mover o foco. Prioridade alta: o botão tocado some quando a resposta chega,
/// e a leitura do novo elemento em foco não deve cortar o anúncio. Trocável em teste.
@MainActor
enum Announcer {
    static var post: (String) -> Void = { text in
        var message = AttributedString(text)
        message.accessibilitySpeechAnnouncementPriority = .high
        AccessibilityNotification.Announcement(message).post()
    }
}
