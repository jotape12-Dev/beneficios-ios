import Foundation
@testable import BeneficiosCore

enum TestSupport {
    static let uid = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!

    static func base64url(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func jwt(payload: [String: Any]) -> String {
        let header = base64url(Data(#"{"alg":"HS256","typ":"JWT"}"#.utf8))
        let body = base64url(try! JSONSerialization.data(withJSONObject: payload))
        return "\(header).\(body).assinatura"
    }

    static func validJWT(perfil: String = "COLABORADOR", uid: UUID = TestSupport.uid) -> String {
        jwt(payload: [
            "iss": "beneficios-api", "sub": "maria", "perfil": perfil, "uid": uid.uuidString,
            "iat": 1_700_000_000, "exp": 1_700_003_600, "extra": "ignorado"
        ])
    }

    static func session(token: String? = nil, perfil: Perfil = .colaborador) -> Session {
        Session(accessToken: token ?? validJWT(perfil: perfil.rawValue), expiresAt: Date(timeIntervalSince1970: 1_700_003_600),
                perfil: perfil, userId: uid)
    }

    static func receipt(id: Int64 = 1) -> PurchaseReceipt {
        PurchaseReceipt(lancamentoId: id, carteiraId: uid, valorCentavos: 1000, criadoEm: Date(timeIntervalSince1970: 1_700_000_000))
    }
}
