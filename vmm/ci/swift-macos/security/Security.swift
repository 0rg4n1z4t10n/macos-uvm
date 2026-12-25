import Darwin
import Foundation

public typealias CFTypeRef = Any
public typealias CFDictionary = [String: Any]
public typealias OSStatus = Int32

public let kSecClass = "class", kSecClassInternetPassword = "internet password", kSecAttrServer = "server", kSecAttrLabel = "label", kSecAttrAccount = "account"
public let kSecValueData = "data", kSecReturnAttributes = "return attributes", kSecReturnData = "return data", kSecMatchLimit = "limit", kSecMatchLimitOne = "one"
public let errSecSuccess: OSStatus = 0, errSecItemNotFound: OSStatus = -25300

private func text(_ query: CFDictionary, _ key: String) -> String { query[key] as? String ?? "" }

public func SecItemAdd(_ item: CFDictionary, _ result: UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus {
    let secret = item[kSecValueData] as? Data ?? Data()
    return secret.withUnsafeBytes { uvm_keychain_add(text(item, kSecAttrServer), text(item, kSecAttrLabel), text(item, kSecAttrAccount), $0.baseAddress, $0.count) }
}

public func SecItemCopyMatching(_ query: CFDictionary, _ result: UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus {
    var account: UnsafeMutablePointer<CChar>?, secret: UnsafeMutableRawPointer?, size = 0
    let status = uvm_keychain_find(text(query, kSecAttrServer), text(query, kSecAttrLabel), &account, &secret, &size)
    defer { free(account); free(secret) }
    if status == errSecSuccess, let account { result?.pointee = [kSecAttrAccount: String(cString: account), kSecValueData: secret.map { Data(bytes: $0, count: size) } ?? Data()] as [String: Any] }
    return status
}

public func SecItemDelete(_ query: CFDictionary) -> OSStatus { uvm_keychain_delete(text(query, kSecAttrServer), text(query, kSecAttrLabel)) }
