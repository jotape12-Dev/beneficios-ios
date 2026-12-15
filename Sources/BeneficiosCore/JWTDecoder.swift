import Foundation

public struct JWTClaims: Equatable, Sendable {
    public let perfil: Perfil
    public let userId: UUID
    public let subject: String?

    public init(perfil: Perfil, userId: UUID, subject: String? = nil) {
        self.perfil = perfil
        self.userId = userId
        self.subject = subject
    }
}

public enum JWTDecoder {
    private struct Payload: Decodable {
        let sub: String?
        let perfil: String?
        let uid: String?
    }

    /// Decodifica apenas o payload base64url do JWT para roteamento de tela na UI.
    /// NÃO valida assinatura criptográfica: a autorização é responsabilidade exclusiva do backend.
    public static func decodeClaims(from jwt: String) throws -> JWTClaims {
        let segments = jwt.split(separator: ".", omittingEmptySubsequences: false)
        guard segments.count == 3 else {
            throw APIError.decoding
        }

        let payloadSegment = String(segments[1])
        guard let data = decodeBase64URL(payloadSegment) else {
            throw APIError.decoding
        }

        guard let payload = try? JSONDecoder().decode(Payload.self, from: data),
              let perfilRaw = payload.perfil,
              let perfil = Perfil(rawValue: perfilRaw),
              let uidRaw = payload.uid,
              let userId = UUID(uuidString: uidRaw)
        else {
            throw APIError.decoding
        }

        return JWTClaims(perfil: perfil, userId: userId, subject: payload.sub)
    }

    private static func decodeBase64URL(_ input: String) -> Data? {
        var base64 = input
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder == 2 {
            base64.append("==")
        } else if remainder == 3 {
            base64.append("=")
        } else if remainder == 1 {
            return nil
        }
        return Data(base64Encoded: base64)
    }
}
