import Foundation
import Security
import CryptoKit
import StrandCore

// LOCAL PATCH 230: where the lock of Kern's backups keeps its secret (`KernBackupLock` holds the format).
//
// - Recovery code (the default): the code sits in the iCloud Keychain (synchronizable), so another iPhone on the
//   same Apple ID opens the backups with nothing typed. Each backup gets its own salt.
// - Password: Kern never keeps the password. It keeps the key made from it and this install's salt, on this
//   device only, so the nightly backup runs without asking; restoring elsewhere needs the password typed.
enum KernBackupKeys {
    enum Mode: String { case none, recoveryCode, password }

    private static let modeKey = "kern.backup.lock.mode"
    private static let saltKey = "kern.backup.lock.salt"
    private static let service = "kern.backup.lock"
    private static let codeAccount = "recovery-code"
    private static let passwordKeyAccount = "password-key"

    static var mode: Mode {
        Mode(rawValue: UserDefaults.standard.string(forKey: modeKey) ?? "") ?? .none
    }
    static var isLocked: Bool { mode != .none && writeKey() != nil }

    // MARK: Setting up

    /// A new recovery code, kept in the iCloud Keychain; backups from now on are locked with it. The caller shows
    /// it once. Returns nil when the keychain refused it.
    static func setUpRecoveryCode() -> String? {
        let code = KernBackupLock.newRecoveryCode()
        guard store(Data(code.utf8), account: codeAccount, synchronizable: true) else { return nil }
        UserDefaults.standard.set(Mode.recoveryCode.rawValue, forKey: modeKey)
        return code
    }

    /// Backups from now on are locked with `password`. Slow (600 000 rounds): call off the main thread.
    static func setUpPassword(_ password: String) -> Bool {
        let salt = KernBackupLock.newSalt()
        let key = KernBackupLock.key(password: password, salt: salt)
        guard store(key.withUnsafeBytes { Data($0) }, account: passwordKeyAccount, synchronizable: false) else { return false }
        UserDefaults.standard.set(salt.base64EncodedString(), forKey: saltKey)
        UserDefaults.standard.set(Mode.password.rawValue, forKey: modeKey)
        return true
    }

    /// After a locked backup was restored on this phone: lock the next backups the same way, with the code or
    /// password that opened it, so setting up again is not needed. A code typed by hand goes into the keychain;
    /// one the keychain already had stays. Slow for a password: call off the main thread.
    static func adoptAfterRestore(_ header: KernBackupLock.Header, typed: String?) {
        switch header.mode {
        case .recoveryCode:
            if let typed, let canonical = KernBackupLock.normalise(typed) {
                let code = KernBackupLock.format(canonical)
                guard store(Data(code.utf8), account: codeAccount, synchronizable: true) else { return }
            } else if storedRecoveryCode == nil { return }
            UserDefaults.standard.set(Mode.recoveryCode.rawValue, forKey: modeKey)
        case .password:
            if let typed, !typed.isEmpty { _ = setUpPassword(typed) }
        }
    }

    static var storedRecoveryCode: String? {
        read(account: codeAccount, synchronizable: true).flatMap { String(data: $0, encoding: .utf8) }
    }

    // MARK: Writing

    /// The header and key a new backup is locked with, or nil when backups are not locked.
    static func writeKey() -> (KernBackupLock.Header, SymmetricKey)? {
        switch mode {
        case .none: return nil
        case .recoveryCode:
            guard let code = storedRecoveryCode else { return nil }
            let header = KernBackupLock.Header(mode: .recoveryCode, salt: KernBackupLock.newSalt())
            return KernBackupLock.key(recoveryCode: code, salt: header.salt).map { (header, $0) }
        case .password:
            guard let saltText = UserDefaults.standard.string(forKey: saltKey), let salt = Data(base64Encoded: saltText),
                  let raw = read(account: passwordKeyAccount, synchronizable: false), raw.count == 32 else { return nil }
            return (KernBackupLock.Header(mode: .password, salt: salt), SymmetricKey(data: raw))
        }
    }

    // MARK: Reading

    /// The key for a locked file without asking: the keychain's code, or this install's password key when the
    /// file was locked with it. Nil means the wearer has to type the code or password.
    static func storedKey(for header: KernBackupLock.Header) -> SymmetricKey? {
        switch header.mode {
        case .recoveryCode:
            return storedRecoveryCode.flatMap { KernBackupLock.key(recoveryCode: $0, salt: header.salt) }
        case .password:
            guard let saltText = UserDefaults.standard.string(forKey: saltKey), Data(base64Encoded: saltText) == header.salt,
                  let raw = read(account: passwordKeyAccount, synchronizable: false), raw.count == 32 else { return nil }
            return SymmetricKey(data: raw)
        }
    }

    /// The key from what the wearer typed (a code or a password, as the file's header says).
    static func typedKey(_ text: String, for header: KernBackupLock.Header) -> SymmetricKey? {
        switch header.mode {
        case .recoveryCode: return KernBackupLock.key(recoveryCode: text, salt: header.salt)
        case .password: return text.isEmpty ? nil : KernBackupLock.key(password: text, salt: header.salt)
        }
    }

    /// A readable copy of `url` in the temporary folder: the file itself when it is not locked; nil when it is
    /// locked and neither the keychain nor `typed` opens it. `failure` says which.
    static func openable(_ url: URL, typed: String? = nil) -> (url: URL?, failure: KernBackupLock.Failure?, header: KernBackupLock.Header?) {
        guard let header = KernBackupLock.header(of: url) else { return (url, nil, nil) }
        guard let key = typed.flatMap({ typedKey($0, for: header) }) ?? storedKey(for: header) else {
            return (nil, .wrongKey, header)
        }
        let out = FileManager.default.temporaryDirectory
            .appendingPathComponent("kern-restore-\(UUID().uuidString).noopbak")
        do {
            try KernBackupLock.unlock(url, to: out, key: key)
            return (out, nil, header)
        } catch let failure as KernBackupLock.Failure {
            try? FileManager.default.removeItem(at: out)
            return (nil, failure, header)
        } catch {
            try? FileManager.default.removeItem(at: out)
            return (nil, .io(error.localizedDescription), header)
        }
    }

    // MARK: Keychain

    private static func query(account: String, synchronizable: Bool) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account,
         kSecAttrSynchronizable as String: synchronizable ? kCFBooleanTrue! : kCFBooleanFalse!]
    }

    private static func store(_ data: Data, account: String, synchronizable: Bool) -> Bool {
        SecItemDelete(query(account: account, synchronizable: synchronizable) as CFDictionary)
        var item = query(account: account, synchronizable: synchronizable)
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = synchronizable ? kSecAttrAccessibleAfterFirstUnlock
                                                            : kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        lastStoreStatus = status
        return status == errSecSuccess
    }

    /// The keychain's answer to the last store, shown when it refused (`errSecMissingEntitlement` is -34018).
    nonisolated(unsafe) private(set) static var lastStoreStatus: OSStatus = errSecSuccess

    private static func read(account: String, synchronizable: Bool) -> Data? {
        var q = query(account: account, synchronizable: synchronizable)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess else { return nil }
        return out as? Data
    }
}
