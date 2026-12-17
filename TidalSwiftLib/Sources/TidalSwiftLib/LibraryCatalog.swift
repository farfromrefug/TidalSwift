//
//  LibraryCatalog.swift
//  TidalSwiftLib
//
//  Copyright © 2026 TidalSwift Contributors. All rights reserved.
//

import Foundation

/// The list of what the library holds: for every downloaded song, which file it is.
///
/// Kept as `.TidalSwift/library.json` inside the library folder, so the list travels with the
/// folder. A song is found by its TIDAL track id; the path is wherever the folder template put
/// the file. Nothing else in the folder belongs to TidalSwift: music added by hand next to the
/// downloads is neither listed, moved nor deleted, and a folder is only ever removed once it is
/// empty.
@MainActor
final class LibraryCatalog {
	struct Entry: Codable, Equatable {
		/// Relative to the library folder.
		var path: String
		/// `LibraryFormat.rawValue` the file is in.
		var format: String
		/// What TIDAL served: "atmos", "stereo:HIGH" (the tier), or "stereo" when unknown.
		var variant: String
		var bytes: Int
		var added: Date
		/// What the template saw, kept so a changed template can move the file without asking
		/// TIDAL again, and so the list reads as a table of the library.
		var fields: TrackFields
	}

	private struct Stored: Codable {
		var version = 1
		var tracks: [String: Entry] = [:]
	}

	static let folderName = ".TidalSwift"
	static let fileName = "library.json"

	private let root: () -> URL
	private(set) var entries: [Int: Entry] = [:]
	private var loadedFrom: URL?
	private var saveTask: Task<Void, Never>?

	init(root: @escaping () -> URL) {
		self.root = root
	}

	var folder: URL { root().appendingPathComponent(Self.folderName) }
	var fileURL: URL { folder.appendingPathComponent(Self.fileName) }

	// MARK: - Loading and saving

	/// Reads the list from the current library folder; reads again when the folder changed.
	func loadIfNeeded() {
		let current = root().standardizedFileURL
		guard loadedFrom != current else { return }
		loadedFrom = current
		entries = [:]
		guard let data = try? Data(contentsOf: fileURL) else { return }
		let decoder = JSONDecoder()
		decoder.dateDecodingStrategy = .iso8601
		if let stored = try? decoder.decode(Stored.self, from: data) {
			for (key, entry) in stored.tracks {
				if let id = Int(key) { entries[id] = entry }
			}
		}
	}

	/// Writes soon, once: a run that records many songs writes the list once at its end.
	func scheduleSave() {
		saveTask?.cancel()
		saveTask = Task { [weak self] in
			try? await Task.sleep(for: .milliseconds(400))
			guard !Task.isCancelled else { return }
			self?.saveNow()
		}
	}

	func saveNow() {
		saveTask?.cancel()
		var stored = Stored()
		for (id, entry) in entries {
			stored.tracks[String(id)] = entry
		}
		let encoder = JSONEncoder()
		encoder.dateEncodingStrategy = .iso8601
		encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
		do {
			try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
			try encoder.encode(stored).write(to: fileURL, options: .atomic)
		} catch {
			displayError(title: "Library: Couldn't save the list of downloads", content: error.localizedDescription)
		}
	}

	// MARK: - Lookup

	func entry(for id: Int) -> Entry? {
		loadIfNeeded()
		return entries[id]
	}

	/// The file for a song, when it is listed and still on disk.
	func url(for id: Int) -> URL? {
		loadIfNeeded()
		guard let entry = entries[id] else { return nil }
		let url = root().appendingPathComponent(entry.path)
		return FileManager.default.fileExists(atPath: url.path) ? url : nil
	}

	/// Every listed file that is still on disk, by track id.
	func urlsOnDisk() -> [Int: URL] {
		loadIfNeeded()
		var result: [Int: URL] = [:]
		let base = root()
		for (id, entry) in entries {
			let url = base.appendingPathComponent(entry.path)
			if FileManager.default.fileExists(atPath: url.path) {
				result[id] = url
			}
		}
		return result
	}

	/// Whether `url` is the file the list holds for `id`.
	func isEntry(for id: Int, at url: URL) -> Bool {
		loadIfNeeded()
		guard let entry = entries[id] else { return false }
		return root().appendingPathComponent(entry.path).standardizedFileURL.path == url.standardizedFileURL.path
	}

	/// The id whose entry is at `url`, if any.
	func id(at url: URL) -> Int? {
		loadIfNeeded()
		let target = url.standardizedFileURL.path
		let base = root()
		return entries.first { base.appendingPathComponent($0.value.path).standardizedFileURL.path == target }?.key
	}

	// MARK: - Changes

	func set(_ entry: Entry, for id: Int) {
		loadIfNeeded()
		entries[id] = entry
		scheduleSave()
	}

	func remove(_ id: Int) {
		loadIfNeeded()
		if entries.removeValue(forKey: id) != nil {
			scheduleSave()
		}
	}

	/// Forgets the songs whose file is gone (deleted by hand or by a removal) and removes the
	/// folders that leaves empty. Returns how many were forgotten.
	@discardableResult
	func reconcile() -> Int {
		loadIfNeeded()
		let base = root()
		var forgotten = 0
		for (id, entry) in entries {
			let url = base.appendingPathComponent(entry.path)
			if !FileManager.default.fileExists(atPath: url.path) {
				entries[id] = nil
				forgotten += 1
				Self.pruneEmptyDirectories(from: url.deletingLastPathComponent(), root: base)
			}
		}
		if forgotten > 0 {
			scheduleSave()
		}
		return forgotten
	}

	/// Removes empty folders from `directory` up to, never including, `root`. A folder that still
	/// holds anything (the user's own files included) stays.
	static func pruneEmptyDirectories(from directory: URL, root: URL) {
		let rootPath = root.standardizedFileURL.path
		var current = directory.standardizedFileURL
		while current.path.hasPrefix(rootPath + "/") {
			let contents = (try? FileManager.default.contentsOfDirectory(atPath: current.path)) ?? []
			guard contents.filter({ $0 != ".DS_Store" }).isEmpty else { return }
			try? FileManager.default.removeItem(at: current)
			current = current.deletingLastPathComponent()
		}
	}

	/// Every relative path the list holds, lower-cased, for collision checks on a file system
	/// that ignores case.
	func claimedPaths(excluding id: Int? = nil) -> [String: Int] {
		loadIfNeeded()
		var result: [String: Int] = [:]
		for (entryId, entry) in entries where entryId != id {
			result[entry.path.lowercased()] = entryId
		}
		return result
	}
}
