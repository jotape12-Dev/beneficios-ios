import Foundation
import Security

public protocol SessionStore: Sendable {
    func load() -> Session?
    func save(_ session: Session) throws
    /// Apaga a sessão. Devolve `true` se nenhum item ficou; `false` se a exclusão falhou
    /// (o token pode ter ficado no Keychain). A UI limpa o estado em memória de qualquer forma.
    @discardableResult
    func clear() -> Bool
}

public enum SessionStoreError: Error, Equatable, Sendable {
    case keychainFailure(OSStatus)
    case encodingFailure
}

public final class InMemorySessionStore: SessionStore, @unchecked Sendable {
    private let lock = NSLock()
    private var storedSession: Session?

    public init(initialSession: Session? = nil) {
        self.storedSession = initialSession
    }

    public func load() -> Session? {
        lock.lock()
        defer { lock.unlock() }
        return storedSession
    }

    public func save(_ session: Session) throws {
        lock.lock()
        defer { lock.unlock() }
        storedSession = session
    }

    @discardableResult
    public func clear() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        storedSession = nil
        return true
    }
}

/// Guarda o JSON da `Session` inteira no Keychain.
/// `load()` pode devolver uma sessão já expirada: o chamador deve checar `isExpired`.
/// Payload corrompido, perfil inválido ou userId inválido => o item é APAGADO e `nil` é devolvido.
public final class KeychainSessionStore: SessionStore {
    private let service: String
    private let account: String

    public init(service: String = "dev.beneficios.study.session", account: String = "current") {
        self.service = service
        self.account = account
    }

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    public func load() -> Session? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else {
            return nil
        }
        guard let session = try? JSONDecoder().decode(Session.self, from: data),
              !session.accessToken.isEmpty
        else {
            _ = try? remove()
            return nil
        }
        return session
    }

    public func save(_ session: Session) throws {
        guard let data = try? JSONEncoder().encode(session) else {
            throw SessionStoreError.encodingFailure
        }
        let update = SecItemUpdate(
            baseQuery as CFDictionary,
            [kSecValueData as String: data] as CFDictionary
        )
        if update == errSecSuccess { return }
        guard update == errSecItemNotFound else {
            throw SessionStoreError.keychainFailure(update)
        }
        var add = baseQuery
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        add[kSecValueData as String] = data
        var status = SecItemAdd(add as CFDictionary, nil)
        if status == errSecDuplicateItem {
            _ = try? remove()
            status = SecItemAdd(add as CFDictionary, nil)
        }
        guard status == errSecSuccess else {
            throw SessionStoreError.keychainFailure(status)
        }
    }

    @discardableResult
    public func clear() -> Bool {
        do { _ = try remove(); return true } catch { return false }
    }

    /// Remove o item e reporta falha (errSecItemNotFound conta como sucesso).
    @discardableResult
    public func remove() throws -> Bool {
        let status = SecItemDelete(baseQuery as CFDictionary)
        if status == errSecSuccess { return true }
        if status == errSecItemNotFound { return false }
        throw SessionStoreError.keychainFailure(status)
    }
}
