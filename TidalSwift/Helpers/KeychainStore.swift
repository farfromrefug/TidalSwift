//
//  KeychainStore.swift
//  TidalSwift
//
//  Copyright © 2026 TidalSwift Contributors. All rights reserved.
//

import Foundation
import Security

/// Small secrets that must not sit in the preferences file: one generic password per name.
enum KeychainStore {
	private static let service = "io.hosh.TidalSwift"

	private static func query(for account: String) -> [String: Any] {
		[
			kSecClass as String: kSecClassGenericPassword,
			kSecAttrService as String: service,
			kSecAttrAccount as String: account
		]
	}

	static func string(for account: String) -> String? {
		var request = query(for: account)
		request[kSecReturnData as String] = true
		request[kSecMatchLimit as String] = kSecMatchLimitOne
		var result: CFTypeRef?
		guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
			  let data = result as? Data else {
			return nil
		}
		return String(data: data, encoding: .utf8)
	}

	/// Stores `value`, or removes the item when it is nil or empty.
	static func set(_ value: String?, for account: String) {
		guard let value, !value.isEmpty else {
			SecItemDelete(query(for: account) as CFDictionary)
			return
		}
		let data = Data(value.utf8)
		let status = SecItemUpdate(query(for: account) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
		if status == errSecItemNotFound {
			var item = query(for: account)
			item[kSecValueData as String] = data
			SecItemAdd(item as CFDictionary, nil)
		}
	}
}
