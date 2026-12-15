import Foundation

public enum APIConfigurationError: Error, Equatable, Sendable {
    case missingOrInvalidURL
    case insecureURL
}

public enum APIConfiguration {
    /// Lê `API_BASE_URL` do Info.plist. Em builds não-Debug exige `https`.
    public static func baseURL(infoDictionary: [String: Any]? = Bundle.main.infoDictionary) throws -> URL {
        guard let raw = infoDictionary?["API_BASE_URL"] as? String,
              let url = URL(string: raw), url.host != nil, let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https"
        else { throw APIConfigurationError.missingOrInvalidURL }
        #if !DEBUG
        guard scheme == "https" else { throw APIConfigurationError.insecureURL }
        #endif
        return url
    }
}
