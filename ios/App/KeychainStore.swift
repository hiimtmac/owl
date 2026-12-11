import Foundation
import Security

/// Stores the node identity's exported JSON as one generic-password Keychain item, readable
/// only on this device after its first unlock, so the node can reconnect in the background.
/// The bytes are secrets: callers keep copies short-lived.
struct KeychainStore: Sendable {
	let service: String
	let account: String

	init(service: String = "owl.node-identity", account: String = "default") {
		self.service = service
		self.account = account
	}

	private var query: [String: Any] {
		[
			kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
			kSecAttrAccount as String: account,
		]
	}

	func load() throws(KeychainError) -> [UInt8]? {
		var request = query
		request[kSecReturnData as String] = true
		request[kSecMatchLimit as String] = kSecMatchLimitOne
		var result: CFTypeRef?
		// The Security API returns the item through an out-pointer; this is the only unsafe use in Owl.
		let status = unsafe SecItemCopyMatching(request as CFDictionary, &result)
		switch status {
		case errSecSuccess:
			guard let data = result as? Data else { throw .unexpectedItem }
			return Array(data)
		case errSecItemNotFound:
			return nil
		default:
			throw .status(status)
		}
	}

	func save(_ bytes: [UInt8]) throws(KeychainError) {
		let data = Data(bytes)
		let update = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
		if update == errSecSuccess { return }
		guard update == errSecItemNotFound else { throw .status(update) }
		var item = query
		item[kSecValueData as String] = data
		item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
		let added = SecItemAdd(item as CFDictionary, nil)
		guard added == errSecSuccess else { throw .status(added) }
	}

	func delete() throws(KeychainError) {
		let status = SecItemDelete(query as CFDictionary)
		guard status == errSecSuccess || status == errSecItemNotFound else { throw .status(status) }
	}
}

enum KeychainError: Error, CustomStringConvertible {
	case status(OSStatus)
	case unexpectedItem

	var description: String {
		switch self {
		case .status(let status): "Keychain error \(status)."
		case .unexpectedItem: "The Keychain returned an unexpected item."
		}
	}
}
