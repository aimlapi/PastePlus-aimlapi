import Foundation
import PastePlusSync
import Security

/// 同步用的设备密钥和空间密钥，整份存成钥匙串里的一项。
struct SyncKeychainStore: SyncSecretStore {
    struct Failure: LocalizedError {
        let status: OSStatus

        var errorDescription: String? {
            SecCopyErrorMessageString(status, nil) as String? ?? "Keychain error \(status)"
        }
    }

    private static var item: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "local.pasteplus.sync", kSecAttrAccount: "device"]
    }

    func read() throws -> Data? {
        let query = Self.item.merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 }
        var result: AnyObject?
        switch SecItemCopyMatching(query as CFDictionary, &result) {
        case errSecSuccess: return result as? Data
        case errSecItemNotFound: return nil
        // 用户拒绝访问等情况不能当成「还没有」，否则会换掉这台设备的身份。
        case let status: throw Failure(status: status)
        }
    }

    func write(_ data: Data) throws {
        let values: [CFString: Any] = [
            kSecValueData: data,
            kSecAttrLabel: "PastePlus Sync",
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        var status = SecItemUpdate(Self.item as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(Self.item.merging(values) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    func delete() throws {
        let status = SecItemDelete(Self.item as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure(status: status) }
    }
}

#if PASTEPLUS_DEBUG_TOOLS
/// 调试实例把密钥放在自己的隔离目录里：可以同时开几个实例，也不碰用户的钥匙串。
struct SyncDebugSecretStore: SyncSecretStore {
    let file: URL

    func read() throws -> Data? {
        FileManager.default.fileExists(atPath: file.path) ? try Data(contentsOf: file) : nil
    }

    func write(_ data: Data) throws {
        try data.write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    func delete() throws {
        if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
    }
}
#endif
