import Foundation
import CryptoKit
import LocalAuthentication
import Security

enum PasscodeHasher {
    static func hash(_ passcode: String, salt: Data) -> Data {
        var data = salt
        data.append(Data(passcode.utf8))
        // Iterated SHA-256 stretching.
        var digest = Data(SHA256.hash(data: data))
        for _ in 0..<10_000 { digest = Data(SHA256.hash(data: digest + salt)) }
        return digest
    }
}

enum KeychainStore {
    static func set(_ data: Data, for key: String) {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrAccount as String: key]
        SecItemDelete(query as CFDictionary)
        var add = query; add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }
    static func get(_ key: String) -> Data? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrAccount as String: key,
                                    kSecReturnData as String: true]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }
    static func delete(_ key: String) {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword,
                       kSecAttrAccount as String: key] as CFDictionary)
    }
}

@MainActor
final class SecurityService: ObservableObject {
    @Published var isLocked: Bool
    var lockEnabled: Bool { UserDefaults.standard.bool(forKey: "scanova.lockEnabled") }
    var hasPasscode: Bool { KeychainStore.get("passcodeHash") != nil }

    init() { isLocked = UserDefaults.standard.bool(forKey: "scanova.lockEnabled") }

    func setLockEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: "scanova.lockEnabled")
        if !enabled { isLocked = false }
    }
    func setPasscode(_ code: String) {
        let salt = Data((0..<16).map { _ in UInt8.random(in: 0...255) })
        KeychainStore.set(salt, for: "passcodeSalt")
        KeychainStore.set(PasscodeHasher.hash(code, salt: salt), for: "passcodeHash")
    }
    func verifyPasscode(_ code: String) -> Bool {
        guard let salt = KeychainStore.get("passcodeSalt"),
              let expected = KeychainStore.get("passcodeHash") else { return false }
        return PasscodeHasher.hash(code, salt: salt) == expected
    }
    func unlockWithBiometrics(reason: String) async -> Bool {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else {
            return false
        }
        do {
            let ok = try await context.evaluatePolicy(
                .deviceOwnerAuthenticationWithBiometrics, localizedReason: reason)
            if ok { isLocked = false }
            return ok
        } catch { return false }
    }
    func lockNow() { if lockEnabled { isLocked = true } }

    // AES-GCM file encryption with a Keychain-held key.
    private func encryptionKey() -> SymmetricKey {
        if let data = KeychainStore.get("fileKey"), data.count == 32 {
            return SymmetricKey(data: data)
        }
        let key = SymmetricKey(size: .bits256)
        KeychainStore.set(key.withUnsafeBytes { Data($0) }, for: "fileKey")
        return key
    }
    func encrypt(_ data: Data) -> Data? {
        try? AES.GCM.seal(data, using: encryptionKey()).combined
    }
    func decrypt(_ data: Data) -> Data? {
        guard let box = try? AES.GCM.SealedBox(combined: data) else { return nil }
        return try? AES.GCM.open(box, using: encryptionKey())
    }
}
