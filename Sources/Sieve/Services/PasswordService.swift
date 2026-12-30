import Foundation
import CommonCrypto
import Security

public enum PasswordKind: String, CaseIterable {
    case unlock = "password.unlock.v1"
    case settings = "password.settings.v1"

    public var displayName: String {
        switch self {
        case .unlock: return "一時解除パスワード"
        case .settings: return "設定変更パスワード"
        }
    }
}

public enum SettingsOperation {
    case addBlockRule
    case enableBlockRule
    case tightenBlockRule
    case enableStrictMode
    case deleteRule
    case disableBlockRule
    case loosenBlockRule
    case addAllowRule
    case editAllowRule
    case changePasswords
    case disableStrictMode
    case changeResetHour
    case quitApp
    case disableLaunchAtLogin
    case updateApp
}

public enum PasswordError: Error, LocalizedError {
    case emptyPassword
    case keyDerivationFailed(Int32)
    case randomBytesFailed(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .emptyPassword: return "パスワードを入力してください"
        case .keyDerivationFailed(let code): return "ハッシュ生成に失敗しました (\(code))"
        case .randomBytesFailed(let status): return "乱数生成に失敗しました (\(status))"
        }
    }
}

private struct StoredPasswordHash: Codable {
    let algorithm: String
    let iterations: UInt32
    let saltBase64: String
    let hashBase64: String
}

public final class PasswordService {
    public static let githubTokenKey = "github.pat.v1"
    private static let iterations: UInt32 = 120_000
    private static let saltLength = 32
    private static let keyLength = 32

    private let store: SecretStore
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(store: SecretStore = KeychainManager.shared) {
        self.store = store
    }

    public func setPassword(_ password: String, for kind: PasswordKind) throws {
        guard !password.isEmpty else {
            throw PasswordError.emptyPassword
        }
        let salt = try Self.generateRandomBytes(count: Self.saltLength)
        let derived = try Self.deriveKeyPBKDF2(password: password, salt: salt, iterations: Self.iterations, keyLength: Self.keyLength)
        let record = StoredPasswordHash(
            algorithm: "PBKDF2-HMAC-SHA256",
            iterations: Self.iterations,
            saltBase64: salt.base64EncodedString(),
            hashBase64: derived.base64EncodedString()
        )
        let data = try encoder.encode(record)
        try store.save(data, forKey: kind.rawValue)
    }

    public func verify(_ password: String, for kind: PasswordKind) -> Bool {
        guard !password.isEmpty else { return false }
        guard let data = try? store.load(forKey: kind.rawValue),
              let record = try? decoder.decode(StoredPasswordHash.self, from: data),
              let salt = Data(base64Encoded: record.saltBase64),
              let expectedHash = Data(base64Encoded: record.hashBase64),
              let actualHash = try? Self.deriveKeyPBKDF2(
                password: password,
                salt: salt,
                iterations: record.iterations,
                keyLength: expectedHash.count
              ) else {
            return false
        }
        return Self.constantTimeEqual(expectedHash, actualHash)
    }

    public func hasPassword(for kind: PasswordKind) -> Bool {
        guard let data = try? store.load(forKey: kind.rawValue) else { return false }
        return !data.isEmpty
    }

    public var hasBothPasswords: Bool {
        hasPassword(for: .unlock) && hasPassword(for: .settings)
    }

    public func deletePassword(for kind: PasswordKind) throws {
        try store.delete(forKey: kind.rawValue)
    }

    public func requiresSettingsPassword(for operation: SettingsOperation, strictMode: Bool) -> Bool {
        guard hasPassword(for: .settings) else { return false }
        switch operation {
        case .addBlockRule, .enableBlockRule, .tightenBlockRule, .enableStrictMode:
            return !strictMode
        case .deleteRule, .disableBlockRule, .loosenBlockRule,
             .addAllowRule, .editAllowRule, .changePasswords,
             .disableStrictMode, .changeResetHour, .quitApp,
             .disableLaunchAtLogin, .updateApp:
            return true
        }
    }

    // MARK: - GitHub Personal Access Token

    public func saveGitHubToken(_ token: String) throws {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try deleteGitHubToken()
            return
        }
        guard let data = trimmed.data(using: .utf8) else { return }
        try store.save(data, forKey: Self.githubTokenKey)
    }

    public func loadGitHubToken() -> String? {
        guard let data = try? store.load(forKey: Self.githubTokenKey),
              let token = String(data: data, encoding: .utf8) else {
            return nil
        }
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public func deleteGitHubToken() throws {
        try store.delete(forKey: Self.githubTokenKey)
    }

    // MARK: - Crypto Helpers

    public static func generateRandomBytes(count: Int) throws -> Data {
        var data = Data(count: count)
        let status = data.withUnsafeMutableBytes { ptr -> OSStatus in
            guard let baseAddress = ptr.baseAddress else { return errSecParam }
            return SecRandomCopyBytes(kSecRandomDefault, count, baseAddress)
        }
        guard status == errSecSuccess else {
            throw PasswordError.randomBytesFailed(status)
        }
        return data
    }

    public static func generateRandomHexToken(byteCount: Int = 32) -> String {
        let data = (try? generateRandomBytes(count: byteCount)) ?? Data(UUID().uuidString.utf8)
        return data.map { String(format: "%02x", $0) }.joined()
    }

    private static func deriveKeyPBKDF2(
        password: String,
        salt: Data,
        iterations: UInt32,
        keyLength: Int
    ) throws -> Data {
        let passwordData = Data(password.utf8)
        var derived = Data(count: keyLength)

        let status = derived.withUnsafeMutableBytes { derivedPtr in
            salt.withUnsafeBytes { saltPtr in
                passwordData.withUnsafeBytes { passPtr in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        passPtr.bindMemory(to: Int8.self).baseAddress,
                        passwordData.count,
                        saltPtr.bindMemory(to: UInt8.self).baseAddress,
                        salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        iterations,
                        derivedPtr.bindMemory(to: UInt8.self).baseAddress,
                        keyLength
                    )
                }
            }
        }
        guard status == kCCSuccess else {
            throw PasswordError.keyDerivationFailed(status)
        }
        return derived
    }

    public static func constantTimeEqual(_ lhs: Data, _ rhs: Data) -> Bool {
        guard lhs.count == rhs.count else { return false }
        var diff: UInt8 = 0
        for (a, b) in zip(lhs, rhs) {
            diff |= (a ^ b)
        }
        return diff == 0
    }

    public static func constantTimeEqual(_ lhs: String, _ rhs: String) -> Bool {
        constantTimeEqual(Data(lhs.utf8), Data(rhs.utf8))
    }
}
