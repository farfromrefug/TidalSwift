//
//  LibraryProjection.swift
//  TidalSwiftLib
//
//  Copyright © 2026 TidalSwift Contributors. All rights reserved.
//

import Foundation
import Observation

/// What the organised library is doing, for the settings screen.
@Observable
public final class LibraryStatus {
	public var isWorking = false
	public var completed = 0
	public var total = 0
	/// The last problem, cleared when a run starts.
	public var lastError: String?
	/// How many files the last run wrote, moved or removed.
	public var lastChangeCount = 0
}

/// The folder tree the user sees: `<root>/<template>.<ext>` for every stored track.
///
/// The offline library stays what it was, one file per track id in a folder of its own, because
/// that is what the sync and playback key on. This type builds the readable tree from it and
/// keeps it right as tracks arrive, leave, or the template or format changes.
///
/// A track is "downloaded" because the store holds its id, never because of where this tree put
/// it, so every list shows the same state whatever path a template produces. The tree holds one
/// path per track id: the template only sees track fields, so a song reached from an album, a
/// playlist or a radio lands on the same file.
@MainActor
final class LibraryProjection {
	struct Source {
		let track: Track
		let file: URL
		let isAtmos: Bool
	}

	struct Entry: Codable, Equatable {
		var relativePath: String
		var format: String
		/// Size and modification time of the stored file this entry was built from.
		var sourceSignature: String
		/// The signature the stored file had once its tags were written.
		var taggedSignature: String?
	}

	private static let indexKey = "libraryProjectionIndex"

	private let defaults: UserDefaults
	let status: LibraryStatus
	private(set) var index: [Int: Entry] = [:]

	init(defaults: UserDefaults, status: LibraryStatus) {
		self.defaults = defaults
		self.status = status
		if let data = defaults.data(forKey: Self.indexKey),
		   let decoded = try? JSONDecoder().decode([Int: Entry].self, from: data) {
			index = decoded
		}
	}

	private func saveIndex() {
		defaults.set(try? JSONEncoder().encode(index), forKey: Self.indexKey)
	}

	// MARK: - Sync

	/// Brings the tree in line with `sources`. `metadata` nil skips tagging, which tests use so
	/// they need no network.
	func sync(sources: [Source], settings: LibrarySettings, root: URL, metadata: Metadata?) async {
		status.isWorking = true
		status.completed = 0
		status.total = sources.count
		status.lastError = nil
		status.lastChangeCount = 0
		defer {
			status.isWorking = false
			saveIndex()
		}

		let ffmpeg = LibraryToolchain.ffmpegURL(customPath: settings.ffmpegPath)
		var claimed: [String: Int] = [:]
		let ordered = sources.sorted { $0.track.id < $1.track.id }

		for source in ordered {
			if Task.isCancelled { return }
			let id = source.track.id
			// Atmos cannot be turned into a stereo format, so it keeps its own.
			let format: LibraryFormat = source.isAtmos ? .original : settings.effectiveFormat
			let fileExtension = format.fileExtension ?? source.file.pathExtension
			var relative = settings.template.relativePath(for: TrackFields(track: source.track), fileExtension: fileExtension)
			relative = uniquePath(relative, id: id, claimed: &claimed, root: root)
			claimed[relative.lowercased()] = id
			await update(source: source, relativePath: relative, format: format, root: root, metadata: metadata, ffmpeg: ffmpeg)
			status.completed += 1
		}

		let kept = Set(sources.map(\.track.id))
		for (id, entry) in index where !kept.contains(id) {
			removeFile(root.appendingPathComponent(entry.relativePath), root: root)
			index[id] = nil
			status.lastChangeCount += 1
		}
	}

	/// Builds, moves or leaves alone the tree file for one track.
	private func update(source: Source, relativePath: String, format: LibraryFormat, root: URL, metadata: Metadata?, ffmpeg: URL?) async {
		let id = source.track.id
		let destination = root.appendingPathComponent(relativePath)
		let signature = Self.signature(of: source.file)
		let existing = index[id]

		if let existing, existing.format == format.rawValue, existing.sourceSignature == signature {
			if existing.relativePath == relativePath, FileManager.default.fileExists(atPath: destination.path) {
				return
			}
			// Same content under another name: a template change moves the file, it does not
			// rebuild it, so converted files are not converted again.
			let old = root.appendingPathComponent(existing.relativePath)
			if FileManager.default.fileExists(atPath: old.path) {
				do {
					try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
					if FileManager.default.fileExists(atPath: destination.path) {
						try FileManager.default.removeItem(at: destination)
					}
					try FileManager.default.moveItem(at: old, to: destination)
					pruneEmptyDirectories(from: old.deletingLastPathComponent(), root: root)
					index[id] = Entry(relativePath: relativePath, format: format.rawValue, sourceSignature: signature, taggedSignature: existing.taggedSignature)
					status.lastChangeCount += 1
					return
				} catch {
					status.lastError = "Couldn't move \(source.track.title): \(error.localizedDescription)"
				}
			}
		}

		if let existing {
			removeFile(root.appendingPathComponent(existing.relativePath), root: root)
		}

		do {
			try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
			if format == .original {
				var tagged = existing?.taggedSignature
				var currentSignature = signature
				if let metadata, tagged != signature {
					await metadata.setMetadata(for: source.track, at: source.file)
					currentSignature = Self.signature(of: source.file)
					tagged = currentSignature
				}
				if FileManager.default.fileExists(atPath: destination.path) {
					try FileManager.default.removeItem(at: destination)
				}
				do {
					try FileManager.default.linkItem(at: source.file, to: destination)
				} catch {
					try FileManager.default.copyItem(at: source.file, to: destination)
				}
				index[id] = Entry(relativePath: relativePath, format: format.rawValue, sourceSignature: currentSignature, taggedSignature: tagged)
			} else {
				let tags = await metadata?.tags(for: source.track) ?? Metadata.tags(for: source.track, album: nil, cover: nil)
				try await LibraryConverter.convert(source: source.file, destination: destination, format: format, tags: tags, ffmpeg: ffmpeg)
				index[id] = Entry(relativePath: relativePath, format: format.rawValue, sourceSignature: signature, taggedSignature: nil)
			}
			status.lastChangeCount += 1
		} catch {
			index[id] = nil
			status.lastError = "\(source.track.title): \(error.localizedDescription)"
		}
	}

	/// The path to use for `id`: the template's own, or with the track id added when another
	/// track already holds it or a file this tree does not own is in the way.
	private func uniquePath(_ relative: String, id: Int, claimed: inout [String: Int], root: URL) -> String {
		let taken = claimed[relative.lowercased()].map { $0 != id } ?? false
		let onDisk = FileManager.default.fileExists(atPath: root.appendingPathComponent(relative).path)
		let blockedByOtherFile = onDisk && index[id]?.relativePath != relative
		guard taken || blockedByOtherFile else { return relative }
		// String operations, not `URL`: a relative `URL(fileURLWithPath:)` resolves against the
		// working directory.
		let path = relative as NSString
		return "\(path.deletingPathExtension) [\(id)].\(path.pathExtension)"
	}

	// MARK: - Removing and moving

	/// Deletes every tree file and forgets them. The store is untouched.
	func removeAll(root: URL) {
		for (_, entry) in index {
			removeFile(root.appendingPathComponent(entry.relativePath), root: root)
		}
		index = [:]
		saveIndex()
	}

	/// Moves every tree file from one root to another, for a change of library location.
	func move(from oldRoot: URL, to newRoot: URL) {
		for (id, entry) in index {
			let old = oldRoot.appendingPathComponent(entry.relativePath)
			let new = newRoot.appendingPathComponent(entry.relativePath)
			guard FileManager.default.fileExists(atPath: old.path) else {
				index[id] = nil
				continue
			}
			do {
				try FileManager.default.createDirectory(at: new.deletingLastPathComponent(), withIntermediateDirectories: true)
				if FileManager.default.fileExists(atPath: new.path) {
					try FileManager.default.removeItem(at: new)
				}
				try FileManager.default.moveItem(at: old, to: new)
				pruneEmptyDirectories(from: old.deletingLastPathComponent(), root: oldRoot)
			} catch {
				// The next sync rebuilds a file that could not be moved.
				index[id] = nil
			}
		}
		saveIndex()
	}

	private func removeFile(_ url: URL, root: URL) {
		try? FileManager.default.removeItem(at: url)
		pruneEmptyDirectories(from: url.deletingLastPathComponent(), root: root)
	}

	/// Removes the now-empty folders a removed file leaves, up to but never including the root.
	private func pruneEmptyDirectories(from directory: URL, root: URL) {
		let rootPath = root.standardizedFileURL.path
		var current = directory.standardizedFileURL
		while current.path.hasPrefix(rootPath + "/") {
			let contents = (try? FileManager.default.contentsOfDirectory(atPath: current.path)) ?? []
			let visible = contents.filter { $0 != ".DS_Store" }
			guard visible.isEmpty else { return }
			try? FileManager.default.removeItem(at: current)
			current = current.deletingLastPathComponent()
		}
	}

	// MARK: - Helpers

	static func signature(of file: URL) -> String {
		let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
		let size = (attributes?[.size] as? NSNumber)?.intValue ?? 0
		let modified = (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
		return "\(size)-\(Int(modified))"
	}
}

extension TrackFields {
	/// The fields a template sees for a track.
	public init(track: Track) {
		var title = track.title
		if let version = track.version, !version.isEmpty {
			title += " (\(version))"
		}
		let artist = track.artists.isEmpty ? (track.artist?.name ?? "Unknown Artist") : track.artists.formArtistString()
		let albumArtist = track.album.artists.map { $0.isEmpty ? "" : $0.formArtistString() } ?? track.album.artist?.name ?? ""
		let year = track.album.releaseDate.map { String(Calendar(identifier: .gregorian).component(.year, from: $0)) } ?? ""
		self.init(
			artist: artist,
			albumArtist: albumArtist,
			album: track.album.title,
			year: year,
			disc: track.volumeNumber,
			track: track.trackNumber,
			title: title,
			id: track.id
		)
	}
}
