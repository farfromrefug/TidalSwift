//
//  AppPreferences.swift
//  TidalSwift
//
//  Copyright © 2026 TidalSwift Contributors. All rights reserved.
//

import Foundation
import CoreAudio

/// The settings the player and the shell read outside a view. Views bind the same keys with
/// `@AppStorage`, so there is one spelling and the player sees a change without new wiring.
enum AppPreferences {
	/// Keep playing similar tracks when the queue ends, as TIDAL's own clients do.
	static let autoplayKey = "autoplayEnabled"
	static let normalizeVolumeKey = "normalizeVolume"
	/// UID of the output device, empty for the system default.
	static let outputDeviceKey = "audioOutputDeviceUID"
	static let allowExplicitKey = "allowExplicitContent"
	/// Show BPM and key columns in track lists.
	static let showAudioMetadataKey = "showAudioMetadata"
	static let alphanumericKeysKey = "alphanumericKeys"
	static let showMenuBarIconKey = "showMenuBarIcon"
	/// Closing the window keeps the app running in the menu bar.
	static let keepRunningInMenuBarKey = "keepRunningInMenuBar"
	/// Hides the Dock icon while the window is closed.
	static let hideDockIconKey = "hideDockIcon"
	static let lyricsOverlayKey = "lyricsOverlayEnabled"
	static let playerBackgroundKey = "playerBackgroundStyle"
	/// Send plays to ListenBrainz while an account is connected.
	static let scrobbleEnabledKey = "scrobbleEnabled"

	static var autoplayEnabled: Bool { bool(autoplayKey, default: true) }
	static var normalizeVolume: Bool { bool(normalizeVolumeKey, default: false) }
	static var allowExplicit: Bool { bool(allowExplicitKey, default: true) }
	static var showMenuBarIcon: Bool { bool(showMenuBarIconKey, default: true) }
	static var keepRunningInMenuBar: Bool { bool(keepRunningInMenuBarKey, default: true) }
	static var hideDockIcon: Bool { bool(hideDockIconKey, default: false) }
	static var showAudioMetadata: Bool { bool(showAudioMetadataKey, default: true) }
	static var scrobbleEnabled: Bool { bool(scrobbleEnabledKey, default: true) }
	static var outputDeviceUID: String {
		UserDefaults.standard.string(forKey: outputDeviceKey) ?? ""
	}

	private static func bool(_ key: String, default fallback: Bool) -> Bool {
		guard UserDefaults.standard.object(forKey: key) != nil else { return fallback }
		return UserDefaults.standard.bool(forKey: key)
	}
}

/// An audio output the Mac offers, as the sound output setting lists it.
struct AudioOutputDevice: Identifiable, Hashable {
	let uid: String
	let name: String
	var id: String { uid }

	/// Every device with at least one output stream, in the order Core Audio reports them.
	static func all() -> [AudioOutputDevice] {
		var address = AudioObjectPropertyAddress(
			mSelector: kAudioHardwarePropertyDevices,
			mScope: kAudioObjectPropertyScopeGlobal,
			mElement: kAudioObjectPropertyElementMain
		)
		var size: UInt32 = 0
		guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr else {
			return []
		}
		var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
		guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr else {
			return []
		}
		return ids.compactMap { device(for: $0) }
	}

	private static func device(for id: AudioDeviceID) -> AudioOutputDevice? {
		guard hasOutput(id),
			  let uid = string(for: kAudioDevicePropertyDeviceUID, of: id),
			  let name = string(for: kAudioObjectPropertyName, of: id) else {
			return nil
		}
		return AudioOutputDevice(uid: uid, name: name)
	}

	private static func hasOutput(_ id: AudioDeviceID) -> Bool {
		var address = AudioObjectPropertyAddress(
			mSelector: kAudioDevicePropertyStreams,
			mScope: kAudioObjectPropertyScopeOutput,
			mElement: kAudioObjectPropertyElementMain
		)
		var size: UInt32 = 0
		return AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr && size > 0
	}

	private static func string(for selector: AudioObjectPropertySelector, of id: AudioDeviceID) -> String? {
		var address = AudioObjectPropertyAddress(
			mSelector: selector,
			mScope: kAudioObjectPropertyScopeGlobal,
			mElement: kAudioObjectPropertyElementMain
		)
		var value: Unmanaged<CFString>?
		var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
		guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr,
			  let value else {
			return nil
		}
		return value.takeRetainedValue() as String
	}
}

/// Artists and tracks the user does not want to hear. Kept on this Mac: the player skips them,
/// and Settings lists them so they can be taken back.
@Observable
final class BlockedContent {
	struct Entry: Codable, Identifiable, Hashable {
		enum Kind: String, Codable {
			case artist
			case track
		}

		let kind: Kind
		let itemId: Int
		var name: String
		var id: String { "\(kind.rawValue)-\(itemId)" }
	}

	static let shared = BlockedContent()
	private static let key = "blockedContent"

	private(set) var entries: [Entry] = []

	private init() {
		if let data = UserDefaults.standard.data(forKey: Self.key),
		   let decoded = try? JSONDecoder().decode([Entry].self, from: data) {
			entries = decoded
		}
	}

	func isArtistBlocked(_ id: Int) -> Bool {
		entries.contains { $0.kind == .artist && $0.itemId == id }
	}

	func isTrackBlocked(_ id: Int) -> Bool {
		entries.contains { $0.kind == .track && $0.itemId == id }
	}

	func block(_ entry: Entry) {
		guard !entries.contains(where: { $0.id == entry.id }) else { return }
		entries.append(entry)
		save()
	}

	func unblock(_ entry: Entry) {
		entries.removeAll { $0.id == entry.id }
		save()
	}

	private func save() {
		UserDefaults.standard.set(try? JSONEncoder().encode(entries), forKey: Self.key)
	}
}

import TidalSwiftLib

extension Track {
	/// The key as the Display setting wants it: Camelot ("8A") or the musical name ("Am", "F♯").
	func displayKey(alphanumeric: Bool) -> String {
		guard !alphanumeric, let key, !key.isEmpty else { return camelotKey }
		let name = key.prefix(1).uppercased() + key.dropFirst().replacingOccurrences(of: "#", with: "♯")
		return keyScale?.uppercased() == "MINOR" ? name + "m" : name
	}
}
