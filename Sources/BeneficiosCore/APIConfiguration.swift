import Foundation

public enum APIConfigurationError: Error, Equatable, Sendable {
    case missingOrInvalidURL
    case insecureURL
}

public enum APIConfiguration {
    /// `true` quando este módulo é compilado com a flag DEBUG.
    public static let isDebugBuild: Bool = {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }()

    /// Lê `API_BASE_URL` do Info.plist. Fora de Debug exige `https`.
    public static func baseURL(infoDictionary: [String: Any]? = Bundle.main.infoDictionary) throws -> URL {
        try validate(infoDictionary?["API_BASE_URL"] as? String, requireHTTPS: !isDebugBuild)
    }

    /// `DIAGNOSIS_BASE_URL` (opcional). Ausente ou inválida => nil: o app esconde "Entender esta compra" em vez de
    /// cair num destino padrão. Fora de Debug exige `https`, como a API principal.
    public static func diagnosisBaseURL(infoDictionary: [String: Any]? = Bundle.main.infoDictionary) -> URL? {
        let raw = (infoDictionary?["DIAGNOSIS_BASE_URL"] as? String)?.trimmingCharacters(in: .whitespaces)
        guard let raw, !raw.isEmpty, !raw.hasPrefix("$(") else { return nil }
        return try? validate(raw, requireHTTPS: !isDebugBuild)
    }

    /// Função pura (testável): valida a URL e, se `requireHTTPS`, rejeita `http`.
    public static func validate(_ raw: String?, requireHTTPS: Bool) throws -> URL {
        guard let raw, let url = URL(string: raw), url.host != nil, let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https"
        else { throw APIConfigurationError.missingOrInvalidURL }
        if requireHTTPS && scheme != "https" { throw APIConfigurationError.insecureURL }
        return url
    }
}
