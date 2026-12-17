//
//  LibraryOrganizer.swift
//  TidalSwiftLib
//
//  Copyright © 2026 TidalSwift Contributors. All rights reserved.
//

import Foundation
import Observation

/// What the organiser is doing, for the settings screen.
@Observable
public final class LibraryStatus {
	public var isWorking = false
	public var completed = 0
	public var total = 0
	/// The last problem, cleared when a run starts.
	public var lastError: String?
	/// How many files the last run placed, moved, converted or removed.
	public var lastChangeCount = 0
	/// Songs whose file is in another format than the setting asks for and cannot be converted
	/// into it (a lossy file into a lossless format, an MP3 into anything else). Downloading them
	/// again is the only way to change those.
	public var keptInOtherFormat = 0
}

/// Puts downloaded files where the folder template says and keeps `LibraryCatalog` right.
///
/// A download lands in a hidden holding folder, still named by track id. The organiser tags it,
/// converts it when the format asks for that, and moves it to its place in the library: one file
/// per song, wherever the song was reached from. From then on the catalog is how the file is
/// found. Changing the template moves files; changing the format converts them where that is
/// possible. Only files the catalog lists are ever touched, so a library folder can hold music
/// added by hand.
@MainActor
final class LibraryOrganizer {
	struct Incoming {
		let track: Track
		let file: URL
		/// "atmos", "stereo:HIGH", or "stereo".
		let variant: String
		let added: Date

		var isAtmos: Bool { variant == "atmos" }
	}

	let catalog: LibraryCatalog
	let status: LibraryStatus

	init(catalog: LibraryCatalog, status: LibraryStatus) {
		self.catalog = catalog
		self.status = status
	}

	// MARK: - Run

	/// One pass: file the arrivals, then bring every listed file in line with the template and
	/// format. `metadata` nil skips tagging and cover download, which tests use.
	func run(incoming: [Incoming], settings: LibrarySettings, root: URL, metadata: Metadata?) async {
		catalog.loadIfNeeded()
		status.isWorking = true
		status.completed = 0
		status.total = incoming.count + catalog.entries.count
		status.lastError = nil
		status.lastChangeCount = 0
		status.keptInOtherFormat = 0
		defer {
			status.isWorking = false
			catalog.saveNow()
		}

		status.lastChangeCount += catalog.reconcile()
		let ffmpeg = LibraryToolchain.ffmpegURL(customPath: settings.ffmpegPath)
		var claimed = catalog.claimedPaths()

		for item in incoming.sorted(by: { $0.track.id < $1.track.id }) {
			if Task.isCancelled { return }
			await file(item, settings: settings, root: root, metadata: metadata, ffmpeg: ffmpeg, claimed: &claimed)
			status.completed += 1
		}

		for (id, entry) in catalog.entries.sorted(by: { $0.key < $1.key }) {
			if Task.isCancelled { return }
			await realign(id: id, entry: entry, settings: settings, root: root, ffmpeg: ffmpeg, claimed: &claimed)
			status.completed += 1
		}
	}

	// MARK: - New arrivals

	private func file(_ item: Incoming, settings: LibrarySettings, root: URL, metadata: Metadata?, ffmpeg: URL?, claimed: inout [String: Int]) async {
		let track = item.track
		let id = track.id
		let format: LibraryFormat = item.isAtmos ? .original : settings.effectiveFormat
		let fields = TrackFields(track: track)
		let fileExtension = format.fileExtension ?? item.file.pathExtension
		let relative = uniquePath(settings.template.relativePath(for: fields, fileExtension: fileExtension), id: id, claimed: claimed, root: root, ownedBy: catalog.entry(for: id)?.path)
		let destination = root.appendingPathComponent(relative)
		let previous = catalog.entry(for: id)

		do {
			try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
			if format == .original {
				if let metadata {
					await metadata.setMetadata(for: track, at: item.file)
				}
				if FileManager.default.fileExists(atPath: destination.path) {
					try FileManager.default.removeItem(at: destination)
				}
				try FileManager.default.moveItem(at: item.file, to: destination)
			} else {
				let tags = await metadata?.tags(for: track) ?? Metadata.tags(for: track, album: nil, cover: nil)
				try await LibraryConverter.convert(source: item.file, destination: destination, format: format, tags: tags, ffmpeg: ffmpeg, trackId: id)
				try? FileManager.default.removeItem(at: item.file)
			}
			// A newer copy replaces an older one the catalog listed under another name.
			if let previous, previous.path != relative {
				let old = root.appendingPathComponent(previous.path)
				try? FileManager.default.removeItem(at: old)
				LibraryCatalog.pruneEmptyDirectories(from: old.deletingLastPathComponent(), root: root)
			}
			claimed[relative.lowercased()] = id
			catalog.set(.init(path: relative, format: format.rawValue, variant: item.variant, bytes: Self.size(of: destination), added: previous?.added ?? item.added, fields: fields), for: id)
			status.lastChangeCount += 1
		} catch {
			status.lastError = "\(track.title): \(error.localizedDescription)"
		}
	}

	// MARK: - Listed files

	/// Moves a listed file to where the template now puts it, and converts it when the format
	/// setting changed and the file can become that format.
	private func realign(id: Int, entry: LibraryCatalog.Entry, settings: LibrarySettings, root: URL, ffmpeg: URL?, claimed: inout [String: Int]) async {
		let current = LibraryFormat(rawValue: entry.format) ?? .original
		let wanted: LibraryFormat = entry.variant == "atmos" ? .original : settings.effectiveFormat
		var target = current
		if wanted != current {
			if Self.canConvert(entry: entry, from: current, to: wanted) {
				target = wanted
			} else {
				status.keptInOtherFormat += 1
			}
		}

		let fileExtension = target == current
			? URL(fileURLWithPath: entry.path).pathExtension
			: (target.fileExtension ?? URL(fileURLWithPath: entry.path).pathExtension)
		var claimedWithoutSelf = claimed
		claimedWithoutSelf = claimedWithoutSelf.filter { $0.value != id }
		let relative = uniquePath(settings.template.relativePath(for: entry.fields, fileExtension: fileExtension), id: id, claimed: claimedWithoutSelf, root: root, ownedBy: entry.path)
		guard relative != entry.path || target != current else {
			claimed[relative.lowercased()] = id
			return
		}

		let source = root.appendingPathComponent(entry.path)
		let destination = root.appendingPathComponent(relative)
		do {
			try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
			var updated = entry
			updated.path = relative
			if target == current {
				// Only the name changed.
				if source.standardizedFileURL != destination.standardizedFileURL {
					if FileManager.default.fileExists(atPath: destination.path) {
						try FileManager.default.removeItem(at: destination)
					}
					try FileManager.default.moveItem(at: source, to: destination)
				}
			} else {
				guard let ffmpeg else {
					status.keptInOtherFormat += 1
					return
				}
				try await LibraryConverter.convertKeepingTags(source: source, destination: destination, format: target, ffmpeg: ffmpeg, trackId: id)
				if source.standardizedFileURL != destination.standardizedFileURL {
					try? FileManager.default.removeItem(at: source)
				}
				updated.format = target.rawValue
				updated.bytes = Self.size(of: destination)
			}
			LibraryCatalog.pruneEmptyDirectories(from: source.deletingLastPathComponent(), root: root)
			catalog.set(updated, for: id)
			claimed[relative.lowercased()] = id
			status.lastChangeCount += 1
		} catch {
			status.lastError = "\(entry.fields.title): \(error.localizedDescription)"
		}
	}

	/// Whether a stored file can become `target` without a download. A file never gains quality:
	/// lossy files only become the same lossy format, and a lossless format needs a lossless source.
	static func canConvert(entry: LibraryCatalog.Entry, from source: LibraryFormat, to target: LibraryFormat) -> Bool {
		if entry.variant == "atmos" { return false }
		if target == .original { return false }
		if source.isLossy { return source == target }
		let sourceIsLossless = source == .flac || source == .alac || entry.variant.hasSuffix("HIGH") || entry.variant.hasSuffix("MAX")
		return target.isLossy || sourceIsLossless
	}

	/// The songs the current format setting cannot reach by converting, for "download again".
	func idsNeedingDownloadForFormat(settings: LibrarySettings) -> [Int] {
		catalog.entries.compactMap { id, entry in
			let current = LibraryFormat(rawValue: entry.format) ?? .original
			let wanted: LibraryFormat = entry.variant == "atmos" ? .original : settings.effectiveFormat
			guard wanted != current, !Self.canConvert(entry: entry, from: current, to: wanted) else { return nil }
			// Going back to the original is a download; so is any lossless target from lossy.
			return id
		}
	}

	// MARK: - Helpers

	/// The path to use for a song: the template's own, or with the track id added when another
	/// listed song already holds it, or a file the library does not own is in the way. A file the
	/// catalog lists under `ownedBy` is the song's own.
	private func uniquePath(_ relative: String, id: Int, claimed: [String: Int], root: URL, ownedBy: String?) -> String {
		let taken = claimed[relative.lowercased()].map { $0 != id } ?? false
		let onDisk = FileManager.default.fileExists(atPath: root.appendingPathComponent(relative).path)
		let blockedByOtherFile = onDisk && ownedBy?.lowercased() != relative.lowercased()
		guard taken || blockedByOtherFile else { return relative }
		// String operations, not `URL`: a relative `URL(fileURLWithPath:)` resolves against the
		// working directory.
		let path = relative as NSString
		return "\(path.deletingPathExtension) [\(id)].\(path.pathExtension)"
	}

	static func size(of file: URL) -> Int {
		(try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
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
