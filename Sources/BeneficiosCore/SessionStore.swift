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

// Interface interna para testar erros do Security sem depender do estado do simulador.
protocol KeychainClient: Sendable {
    func read(_ query: CFDictionary) -> (OSStatus, Data?)
    func update(_ query: CFDictionary, attributes: CFDictionary) -> OSStatus
    func add(_ query: CFDictionary) -> OSStatus
    func delete(_ query: CFDictionary) -> OSStatus
}

private struct SystemKeychainClient: KeychainClient {
    func read(_ query: CFDictionary) -> (OSStatus, Data?) {
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query, &item)
        return (status, item as? Data)
    }
    func update(_ query: CFDictionary, attributes: CFDictionary) -> OSStatus {
        SecItemUpdate(query, attributes)
    }
    func add(_ query: CFDictionary) -> OSStatus { SecItemAdd(query, nil) }
    func delete(_ query: CFDictionary) -> OSStatus { SecItemDelete(query) }
}

/// Guarda o JSON da `Session` inteira no Keychain.
/// `load()` pode devolver uma sessão já expirada: o chamador deve checar `isExpired`.
/// Payload corrompido, perfil inválido ou userId inválido => o item é APAGADO e `nil` é devolvido.
public final class KeychainSessionStore: SessionStore {
    private let service: String
    private let account: String
    private let keychain: any KeychainClient

    public convenience init(service: String = "dev.beneficios.study.session", account: String = "current") {
        self.init(service: service, account: account, keychain: SystemKeychainClient())
    }

    init(service: String, account: String, keychain: any KeychainClient) {
        self.service = service
        self.account = account
        self.keychain = keychain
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

        let (status, data) = keychain.read(query as CFDictionary)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data else {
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
        let update = keychain.update(
            baseQuery as CFDictionary,
            attributes: [kSecValueData as String: data] as CFDictionary
        )
        if update == errSecSuccess { return }
        guard update == errSecItemNotFound else {
            throw SessionStoreError.keychainFailure(update)
        }
        var add = baseQuery
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        add[kSecValueData as String] = data
        var status = keychain.add(add as CFDictionary)
        if status == errSecDuplicateItem {
            _ = try? remove()
            status = keychain.add(add as CFDictionary)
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
        let status = keychain.delete(baseQuery as CFDictionary)
        if status == errSecSuccess { return true }
        if status == errSecItemNotFound { return false }
        throw SessionStoreError.keychainFailure(status)
    }
}
