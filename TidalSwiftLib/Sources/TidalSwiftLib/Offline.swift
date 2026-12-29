//
//  Offline.swift
//  TidalSwiftLib
//
//  Created by Melvin Gundlach on 12.12.19.
//  Copyright © 2019 Melvin Gundlach. All rights reserved.
//

import SwiftUI

// MARK: DB

public final class OfflineDB {
	private let defaults: UserDefaults

	/// Derived rather than stored, so a track is kept exactly as long as a favourite, album
	/// or playlist holds it.
	private(set) var tracks: Set<Track> = []

	/// Gives every wanted track a date and drops the dates of those that left; the whole set
	/// is checked, not only new ids, so a lost date can come back.
	@discardableResult
	private func updateTracks() -> Bool {
		let albumTracks = albums.flatMap { self.albumTracks[$0] ?? [] }
		let playlistTracks = playlists.flatMap { self.playlistTracks[$0] ?? [] }
		let newTracks = Set((favoriteTracks + standaloneOfflineTracks + albumTracks + playlistTracks).filter(\.isPlayable))
		let newIds = Set(newTracks.map(\.id))

		var datesChanged = false
		// The dates are only touched once the persisted state is loaded, so a half-loaded db
		// can't wipe a date for a track it has not read yet.
		if isLoaded {
			let onDisk = downloadDatesForTracksOnDisk?() ?? [:]
			for id in newIds where trackAddedDates[id] == nil {
				// A file on disk knows when the track was really downloaded.
				recordAddedDate(for: id, at: onDisk[id] ?? Date())
				datesChanged = true
			}
			for id in Set(trackAddedDates.keys).subtracting(newIds) {
				trackAddedDates[id] = nil
				datesChanged = true
			}
		}
		tracks = newTracks
		return datesChanged
	}

	private var isLoaded = false

	/// Set by `Offline` right after the db is created; a lost date is rebuilt from disk.
	var downloadDatesForTracksOnDisk: (() -> [Int: Date])? {
		didSet {
			if updateTracks() { save() }
		}
	}

	// [TrackId: DateAddedToOffline], persisted by `save()` alongside `tracks`.
	private(set) var trackAddedDates: [Int: Date] = [:]

	/// A date that already exists is never moved; a re-add must not reorder the library.
	func recordAddedDate(for trackId: Int, at date: Date = Date()) {
		guard trackAddedDates[trackId] == nil else { return }
		trackAddedDates[trackId] = date
	}

	private(set) var favoriteTracks: [Track] = [] {
		didSet {
			updateTracks()
			save()
		}
	}
	fileprivate func setFavoriteTracks(to tracks: [Track]) {
		favoriteTracks = tracks
	}

	fileprivate var albums: [Album] = [] {
		didSet {
			updateTracks()
			save()
		}
	}
	fileprivate func add(_ album: Album) {
		albums.append(album)
	}
	fileprivate func remove(_ album: Album) {
		albums.removeAll(where: { $0 == album })
	}

	fileprivate var albumTracks: [Album: [Track]] = [:] {
		didSet {
			updateTracks()
			save()
		}
	}
	fileprivate func setTracks(for album: Album, to tracks: [Track]?) {
		albumTracks[album] = tracks
	}

	fileprivate var playlists: [Playlist] = [] {
		didSet {
			updateTracks()
			save()
		}
	}
	fileprivate func add(_ playlist: Playlist) {
		playlists.append(playlist)
	}
	fileprivate func remove(_ playlist: Playlist) {
		playlists.removeAll(where: { $0 == playlist })
	}

	fileprivate var playlistTracks: [Playlist: [Track]] = [:] {
		didSet {
			updateTracks()
			save()
		}
	}
	fileprivate func setTracks(for playlist: Playlist, to tracks: [Track]?) {
		playlistTracks[playlist] = tracks
	}

	/// Pinned individually from the track context menu, stored as full records for the sync.
	private(set) var standaloneOfflineTracks: [Track] = [] {
		didSet {
			updateTracks()
			save()
		}
	}
	func addStandaloneOfflineTrack(_ track: Track) {
		guard !standaloneOfflineTracks.contains(track) else { return }
		standaloneOfflineTracks.append(track)
	}
	func removeStandaloneOfflineTrack(_ track: Track) {
		standaloneOfflineTracks.removeAll(where: { $0 == track })
	}

	init(defaults: UserDefaults = .standard) {
		self.defaults = defaults

		defaults.removeObject(forKey: "OfflineDB:Tracks")

		// A payload that is present but cannot be decoded is not a missing one: its section reads
		// as empty while its tracks are still on disk, so it is no sign its files are unwanted.
		var storedPayloadPresent = false
		var storedPayloadUnreadable = false
		func stored<T: Decodable>(_ type: T.Type, forKey key: String) -> T? {
			guard let data = defaults.data(forKey: key) else { return nil }
			storedPayloadPresent = true
			guard let value = try? JSONDecoder().decode(type, from: data) else {
				storedPayloadUnreadable = true
				return nil
			}
			return value
		}

		trackAddedDates = stored([Int: Date].self, forKey: "OfflineDB:TrackAddedDates") ?? [:]
		favoriteTracks = stored([Track].self, forKey: "OfflineDB:FavoriteTracks") ?? []
		albums = stored([Album].self, forKey: "OfflineDB:Albums") ?? []
		albumTracks = stored([Album: [Track]].self, forKey: "OfflineDB:AlbumTracks") ?? [:]
		playlists = stored([Playlist].self, forKey: "OfflineDB:Playlists") ?? []
		playlistTracks = stored([Playlist: [Track]].self, forKey: "OfflineDB:PlaylistTracks") ?? [:]
		standaloneOfflineTracks = stored([Track].self, forKey: "OfflineDB:StandaloneOfflineTracks") ?? []

		hasStoredState = storedPayloadPresent
		self.storedPayloadUnreadable = storedPayloadUnreadable

		let albums = self.albums
		let playlists = self.playlists
		self.albumTracks = self.albumTracks.filter { albums.contains($0.key) }
		self.playlistTracks = self.playlistTracks.filter { playlists.contains($0.key) }

		updateTracks()
		isLoaded = true
	}

	fileprivate func clear() {
		trackAddedDates = [:]
		favoriteTracks = []
		standaloneOfflineTracks = []
		albums = []
		albumTracks = [:]
		playlists = []
		playlistTracks = [:]
	}

	/// Set on read or write, so an empty wanted set after a save is genuinely empty.
	private(set) var hasStoredState = false

	/// A section that could not be decoded reads as empty while its tracks are on disk.
	private(set) var storedPayloadUnreadable = false

	private func save() {
		// Once anything is written, an empty database means the wanted set really is empty.
		hasStoredState = true
		let trackAddedDatesData = try? JSONEncoder().encode(trackAddedDates)
		defaults.set(trackAddedDatesData, forKey: "OfflineDB:TrackAddedDates")

		let favoriteTracksData = try? JSONEncoder().encode(favoriteTracks)
		defaults.set(favoriteTracksData, forKey: "OfflineDB:FavoriteTracks")

		let albumsData = try? JSONEncoder().encode(albums)
		defaults.set(albumsData, forKey: "OfflineDB:Albums")

		let albumTracksData = try? JSONEncoder().encode(albumTracks)
		defaults.set(albumTracksData, forKey: "OfflineDB:AlbumTracks")

		let playlistsData = try? JSONEncoder().encode(playlists)
		defaults.set(playlistsData, forKey: "OfflineDB:Playlists")

		let playlistTracksData = try? JSONEncoder().encode(playlistTracks)
		defaults.set(playlistTracksData, forKey: "OfflineDB:PlaylistTracks")

		let standaloneOfflineTracksData = try? JSONEncoder().encode(standaloneOfflineTracks)
		defaults.set(standaloneOfflineTracksData, forKey: "OfflineDB:StandaloneOfflineTracks")
	}
}

// MARK: - Offline

public final class Offline {
	private unowned let session: Session
	private let downloadStatus: DownloadStatus
	/// Where downloads land before the organiser files them: a hidden folder in the library, or the
	/// old folder name under a test root, which keeps its songs where the tests look for them.
	private var mainPath: String {
		offlineLibraryRoot == nil ? ".TidalSwift/incoming" : legacyStoreFolderName
	}
	/// The folder earlier versions kept every song in, named by track id. Its files are filed into
	/// the library the next time the organiser runs.
	private let legacyStoreFolderName = "TidalSwift Offline Library"
	@MainActor
	public var uiRefreshFunc: () -> Void = {}

	/// Read when the database is first touched, so redirecting it right after the session is
	/// built takes effect. Public so a caller that is not the app (a tool that must not touch
	/// the developer's real library or settings) can point the offline manager at its own
	/// private defaults suite.
	public var defaults: UserDefaults = .standard

	public var saveFavoritesOffline: Bool {
		get { defaults.bool(forKey: "SaveFavoritesOffline") }
		set { defaults.set(newValue, forKey: "SaveFavoritesOffline") }
	}

	public private(set) var preferDolbyAtmos: Bool {
		get { defaults.bool(forKey: "offlinePreferDolbyAtmos") }
		set { defaults.set(newValue, forKey: "offlinePreferDolbyAtmos") }
	}

	/// Plays a stored Atmos file whatever the play and offline ceilings say. Off, the file stays
	/// on disk but is not played below High (see `stream(for:ceiling:)`). Read live from the
	/// defaults, so the Preferences toggle needs no setter call.
	public var alwaysPlayOfflineAtmos: Bool {
		get { defaults.bool(forKey: "alwaysPlayOfflineAtmos") }
		set { defaults.set(newValue, forKey: "alwaysPlayOfflineAtmos") }
	}

	/// Middle path components: "<track ID>.atmos.m4a", "<track ID>.hires.flac",
	/// "<track ID>.<audio quality>.m4a".
	private let dolbyAtmosFileMarker = "atmos"
	/// The hi-res stereo files written before the HLS rewrite; a library that predates it
	/// still holds them, so the marker must be recognised or they are misread as lossless.
	private let hiresFileMarker = "hires"

	/// What a file on disk holds; nil quality for m4a files stored before it was in the name.
	private enum FileVariant: Equatable, Hashable {
		case dolbyAtmos
		case stereo(AudioQuality?)

		/// The stereo tier the file holds; nil for the Atmos rendition and for an unnamed legacy file.
		var quality: AudioQuality? {
			if case .stereo(let quality) = self { return quality }
			return nil
		}
	}

	/// Built on first use, so the launch task and a redirect of `defaults` both land first.
	private lazy var db = OfflineDB(defaults: defaults)
	private var hasStarted = false
	/// The disk lookup's first answer; cleared when the files change, so a later lookup re-reads.
	private var launchDiskDates: [Int: Date]?
	private var hydrationAttemptedAlbumIds: Set<Int> = []
	private let offlineLibraryRoot: URL?

	// MARK: Organised library

	/// What the settings screen shows while the organised tree is being built.
	public let libraryStatus = LibraryStatus()
	/// Writes tags; set by `Helpers`. Nil, as in tests, means the tree is built untagged.
	var metadata: Metadata?
	/// Tests that exercise the tree turn this on; the app builds it whenever the library has no
	/// test root.
	var libraryProjectionEnabled: Bool?
	private var cachedLibrarySettings: LibrarySettings?
	private lazy var catalog = LibraryCatalog(root: { [unowned self] in self.libraryRoot })
	private lazy var organizer = LibraryOrganizer(catalog: catalog, status: libraryStatus)
	private var projectionTask: Task<Void, Never>?
	private var projectionAgain = false
	private var isRelocating = false

	/// Where the library lives, its template and its format.
	public var librarySettings: LibrarySettings {
		if let cachedLibrarySettings { return cachedLibrarySettings }
		let loaded = LibrarySettings.load(from: defaults)
		cachedLibrarySettings = loaded
		return loaded
	}

	/// The folder the library is in: the test root, or the user's chosen one.
	public var libraryRoot: URL {
		offlineLibraryRoot ?? librarySettings.root
	}

	private var projectionEnabled: Bool {
		libraryProjectionEnabled ?? (offlineLibraryRoot == nil)
	}

	/// Test seam: the app leaves it nil and uses the track's own stream.
	var resolveOfflineStream: ((Track) async -> AudioStream?)?

	/// Test seam for the HLS branch: resolves one rung's playlist, so the sync's own ladder
	/// runs for real and a test can refuse the configured tier to see the step down.
	var resolveOfflineHLSPlaylist: ((Track, HLSRung) async throws -> URL)?

	/// Test seam: seeds the wanted set through the favourite source the app derives it from.
	func setOfflineTracksForTesting(_ tracks: [Track]) {
		db.setFavoriteTracks(to: tracks)
		startSync()
	}

	public init(session: Session, downloadStatus: DownloadStatus, offlineLibraryRoot: URL? = nil) {
		self.session = session
		self.downloadStatus = downloadStatus
		self.offlineLibraryRoot = offlineLibraryRoot

		migrateLegacyStoreIfNeeded()
		do {
			var path = try offlineBaseURL()
			path.appendPathComponent(mainPath)
			if !FileManager.default.fileExists(atPath: path.relativePath) {
				print("Offline: Library Folder doesn't exist. Redownloading all Songs.")
				try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
			}
		} catch {
			displayError(title: "Offline: Error while creating Offline management class", content: "Error: \(error)")
		}

		// Deferred out of `init`: the listing and stat must not run on the main actor before the
		// first frame.
		Task { await self.start() }
	}

	/// One-time launch work, run in a task so the first frame does not pay for the database build.
	private func start() async {
		guard !hasStarted else { return }
		hasStarted = true
		guard let directory = offlinePath(parentFolder: nil, name: mainPath, pathExtension: nil) else {
			startSync()
			return
		}
		// Resolved off the main actor; the listing exists to rebuild a date the database lost.
		catalog.loadIfNeeded()
		var launchDates = await Self.downloadDates(in: directory)
		for (id, entry) in catalog.entries {
			launchDates[id] = min(launchDates[id] ?? entry.added, entry.added)
		}
		launchDiskDates = launchDates
		db.downloadDatesForTracksOnDisk = { [weak self] in
			guard let self else { return [:] }
			if let snapshot = self.launchDiskDates {
				return snapshot
			}
			// The files changed since launch, so re-read them.
			return self.downloadDatesByTrackId()
		}
		// A sync the caller already asked for covers the launch; a second would double the work.
		if syncTask == nil {
			startSync()
		}
	}

	/// The library folder: the user's choice (`~/Music/TidalSwift` by default); tests pass a temporary directory.
	private func offlineBaseURL() throws -> URL {
		libraryRoot
	}

	/// With `offlineLibraryRoot`, the root replaces the library folder.
	private func offlinePath(parentFolder: String?, name: String, pathExtension: String?) -> URL? {
		let root = libraryRoot.standardizedFileURL
		var path = root
		if let parentFolder, !parentFolder.isEmpty {
			path.appendPathComponent(parentFolder)
		}
		path.appendPathComponent(name)
		if let pathExtension {
			path.appendPathExtension(pathExtension)
		}
		guard path.standardizedFileURL.path.hasPrefix(root.path + "/") else {
			displayError(title: "Path Building Error", content: "Refusing to build path outside of offline library root: \(name)")
			return nil
		}
		return path
	}

	/// The offline file to play for `track` at the play ceiling, or nil when no stored file may
	/// be served.
	///
	/// The library is a source, not an exception to the settings: a stored file is served only
	/// when a ceiling admits its rendition and the file is complete (`isPlayableStoredFile`).
	/// The play ceiling (`ceiling`, the Stream setting)
	/// governs this play and the offline ceiling governs the library, so an Atmos file needs both
	/// to admit Atmos. Below High it is kept on disk — until a settings change re-checks it, the
	/// policy the sync follows — but not played: the track is skipped the same way the streaming
	/// route skips a rendition it cannot serve. Refusing it here never prunes the file.
	public func stream(for track: Track, ceiling: AudioQuality) async -> AudioStream? {
		if !db.tracks.contains(track) {
			return nil
		}
		let files = localFiles(for: track.id)
		guard !files.isEmpty else {
			return nil
		}
		// The playable files are the ones a ceiling admits; more than one can be present, e.g.
		// before a re-download prunes the old one. The sync decides what to keep over the unfiltered
		// set, so a play can serve a file that same pass is about to prune: with the Stream setting
		// at Low and the Atmos replacement still downloading, the stereo leftover is served here
		// and pruned there. Closing that would mean giving the sync the play ceiling, which it has
		// no access to.
		let playable = files
			.filter { isPlayableStoredFile($0) }
			.filter { isAdmissible(variant(of: $0, track: track), at: ceiling) }
		guard let url = preferredFile(for: track, in: playable) else {
			return nil
		}
		let fileVariant = variant(of: url, track: track)
		return AudioStream(
			url: url,
			pathExtension: url.pathExtension,
			isDolbyAtmos: fileVariant == .dolbyAtmos,
			quality: fileVariant.quality
		)
	}

	/// Whether a stored file's rendition may be served at the play ceiling. A stereo file always
	/// plays: the offline library is what a play falls back to. An Atmos file needs the play
	/// ceiling and the offline ceiling to admit Atmos, so it is not played below High from either
	/// setting, unless `alwaysPlayOfflineAtmos` lifts that.
	private func isAdmissible(_ variant: FileVariant, at ceiling: AudioQuality) -> Bool {
		guard variant == .dolbyAtmos, !alwaysPlayOfflineAtmos else { return true }
		return ceiling.admitsDolbyAtmos && session.config.offlineAudioQuality.admitsDolbyAtmos
	}

	/// Replaces offline files in other qualities on the next sync
	public func setAudioQuality(to audioQuality: AudioQuality) {
		guard audioQuality != session.config.offlineAudioQuality else { return }
		session.config.offlineAudioQuality = audioQuality
		session.saveConfig()
		// A settings change re-checks every file against the new ceiling, so a lower tier is
		// replaced rather than kept; a plain sync would keep it (see `syncPlan`).
		startSync(redownloadBelowWanted: true)
	}

	/// Replaces the offline files of tracks with Dolby Atmos on the next sync
	public func setPreferDolbyAtmos(to preferDolbyAtmos: Bool) {
		guard preferDolbyAtmos != self.preferDolbyAtmos else { return }
		self.preferDolbyAtmos = preferDolbyAtmos
		startSync(redownloadBelowWanted: true)
	}

	/// Same choice as streaming: the Atmos preference or a track with no stereo picks Atmos,
	/// otherwise the file holds the configured quality. The ceiling gates Atmos here too, so a
	/// Low or Medium offline quality stores stereo (see `AudioQuality.admitsDolbyAtmos`).
	private func wantedVariant(of track: Track) -> FileVariant {
		if track.hasDolbyAtmos, session.config.offlineAudioQuality.admitsDolbyAtmos,
		   preferDolbyAtmos || !track.hasStereo {
			return .dolbyAtmos
		}
		return .stereo(session.config.offlineAudioQuality)
	}

	/// Every variant the sync's own rungs can land on.
	///
	/// The offline quality is a ceiling, so the ladder may step down when the chosen tier is
	/// refused, and may serve the Atmos rendition where the ceiling admits it. The file the sync
	/// would download is therefore the file it must accept, or it re-resolves every track on
	/// every sync for nothing. The direct-stream fallback, reached when the session has no HLS or
	/// every HLS rung is refused, needs no variant of its own: it is named by
	/// `servedByDirectStream`, which never rises above the request and so always lands on this
	/// ladder (`testTheDirectStreamTierIsAlreadyOnTheCeilingLadder`). That per-sync upgrade probe
	/// is gone by decision (2026-10-08): a file below the ceiling is kept until a settings change
	/// re-checks it and replaces what no longer matches. The playback cache has no such pass: it
	/// serves a cached file whenever its rung is on the ladder and never replaces it.
	private func acceptableVariants(of track: Track) -> Set<FileVariant> {
		let rungs = HLSStreaming.rungs(
			for: session.config.offlineAudioQuality,
			preferDolbyAtmos: preferDolbyAtmos,
			trackHasDolbyAtmos: track.hasDolbyAtmos
		)
		return Set(rungs.map(variant(of:)))
	}

	/// The file the library should keep and play when more than one is present. The wanted
	/// variant wins, then the best stereo tier the ceiling's ladder can serve, then the file name,
	/// so the same library always resolves to the same file rather than to directory order.
	private func preferredFile(for track: Track, in files: [URL]) -> URL? {
		files.min { rank(of: $0, for: track) < rank(of: $1, for: track) }
	}

	private func rank(of url: URL, for track: Track) -> (tier: Int, name: String) {
		let fileVariant = variant(of: url, track: track)
		let ladder = HLSStreaming.qualityLadder(for: session.config.offlineAudioQuality)
		let tier: Int
		if case .stereo(let quality) = fileVariant, let quality, let index = ladder.firstIndex(of: quality) {
			tier = index
		} else {
			// The Atmos rendition and an unnamed legacy file outrank nothing on the ladder.
			tier = ladder.count
		}
		let wanted = fileVariant == wantedVariant(of: track) ? 0 : 1
		return (wanted * 100 + tier, url.lastPathComponent)
	}

	private func variant(of url: URL, track: Track) -> FileVariant {
		// A file the library filed is described by its catalog entry; its name says nothing.
		if let entry = catalog.entry(for: track.id), catalog.isEntry(for: track.id, at: url) {
			return Self.variant(fromCatalog: entry.variant, defaultQuality: nil)
		}
		let marker = url.deletingPathExtension().pathExtension
		// Legacy Atmos-only tracks were stored without a marker; every marked name is read
		// from its marker alone, because the HLS route now serves stereo for such a track.
		if marker == dolbyAtmosFileMarker || (marker.isEmpty && track.hasDolbyAtmos && !track.hasStereo) {
			return .dolbyAtmos
		}
		// The pre-rewrite hi-res stereo file: a Max FLAC the current tier naming cannot say
		if marker == hiresFileMarker {
			return .stereo(.max)
		}
		if let audioQuality = AudioQuality(rawValue: marker.uppercased()) {
			return .stereo(audioQuality)
		}
		// Only lossless comes as FLAC
		return .stereo(url.pathExtension == "flac" ? .high : nil)
	}

	/// The catalog's spelling of a variant: "atmos", "stereo:HIGH", or "stereo" when the tier is unknown.
	private static func variant(fromCatalog text: String, defaultQuality: AudioQuality?) -> FileVariant {
		if text == "atmos" { return .dolbyAtmos }
		if text.hasPrefix("stereo:"), let quality = AudioQuality(rawValue: String(text.dropFirst("stereo:".count))) {
			return .stereo(quality)
		}
		return .stereo(defaultQuality)
	}

	private func catalogText(of variant: FileVariant) -> String {
		switch variant {
		case .dolbyAtmos: "atmos"
		case .stereo(let quality): quality.map { "stereo:\($0.rawValue)" } ?? "stereo"
		}
	}

	private func variant(of stream: AudioStream) -> FileVariant {
		stream.isDolbyAtmos ? .dolbyAtmos : .stereo(stream.quality ?? session.config.offlineAudioQuality)
	}

	/// Whether a stored file is a complete download rather than a truncated or half-written
	/// stub. A file that fails here is a miss, so it is never accepted by a later sync, never
	/// served, and never kept in place of a source that could replace it.
	///
	/// The HLS route assembles one MP4 file and the playback cache already verifies that shape,
	/// so the library reuses that verifier for it. The `.m4a` of a direct-stream answer is an MP4
	/// under that name, and the manifest fallback's E-AC-3 arrives as `.mp4`, so those take the
	/// same branch; the lossless direct stream writes FLAC, which that verifier cannot inspect, so
	/// it gets its own magic-byte check. Neither reads past the header, so a file truncated after
	/// it passes both; only a full decode would catch that.
	///
	/// An extension the writers never produce is not trusted. They write `.m4a` (the assembled HLS
	/// file and the v1 direct-stream answers, the low and medium stereo ones and every Atmos one),
	/// `.flac` (the v1 lossless stereo answer), and on the manifest fallback they keep the answer's
	/// own extension, or the requested tier's when the URL has none; that fallback is where `.mp4`
	/// comes from. That extension must follow the answer's URL, because only the URL says what
	/// format the manifest served; the tier label is a mapping of the request and cannot predict the
	/// format the manifest chose. An unknown format is not evidence of a good file, so the default
	/// rejects it.
	private func isPlayableStoredFile(_ url: URL) -> Bool {
		switch url.pathExtension.lowercased() {
		case "m4a", "mp4":
			HLSStreaming.isPlayableMP4File(at: url)
		case "flac":
			Self.isPlayableFLACFile(at: url)
		case "mp3":
			Self.hasHeader(at: url) { $0.starts(with: Data("ID3".utf8)) || ($0.count >= 2 && $0[0] == 0xFF && $0[1] & 0xE0 == 0xE0) }
		case "opus":
			Self.hasHeader(at: url) { $0.starts(with: Data("OggS".utf8)) }
		default:
			false
		}
	}

	/// A file big enough to be more than a stub whose first bytes satisfy `matches`.
	private static func hasHeader(at url: URL, _ matches: (Data) -> Bool) -> Bool {
		let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.flatMap { $0 }?.intValue ?? 0
		guard size >= 1024 else { return false }
		guard let handle = try? FileHandle(forReadingFrom: url), let header = try? handle.read(upToCount: 4) else { return false }
		try? handle.close()
		return matches(header)
	}

	/// FLAC starts with the `fLaC` magic; the size floor is the MP4 verifier's, so a
	/// header-only stub is rejected.
	private static func isPlayableFLACFile(at url: URL) -> Bool {
		let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
		let size = (attributes?[.size] as? NSNumber)?.intValue ?? 0
		guard size >= HLSStreaming.minimumPlayableFileBytes else { return false }
		guard let handle = try? FileHandle(forReadingFrom: url), let header = try? handle.read(upToCount: 4) else {
			return false
		}
		try? handle.close()
		return header == Data("fLaC".utf8)
	}

	/// What one track's download attempt achieved, so the sync can tell a failed download
	/// (worth retrying) from a file the source already serves (settled).
	private enum DownloadOutcome {
		case downloaded
		case keptExistingFile
		case failed
	}

	/// What it lands on disk is the assembled HLS file for the tier that was served, or the
	/// direct stream for a track the HLS route cannot serve.
	private func downloadOfflineTrack(_ track: Track, existingFiles: [URL]) async -> DownloadOutcome {
		guard let source = await downloadSource(for: track) else {
			reportMissingDownloadSource(for: track, existingFiles: existingFiles)
			return .failed
		}
		// The Atmos stream can be unavailable, in which case the existing file can be what we'd download again.
		// The keep asks the verifier too, so a stub named for the source's variant is replaced
		// rather than kept on its name alone.
		let streamVariant = variant(of: source)
		if existingFiles.contains(where: { isPlayableStoredFile($0) && variant(of: $0, track: track) == streamVariant }) {
			print("Offline: Keeping existing file of \(track.title)")
			return .keptExistingFile
		}
		print("Offline: Downloading \(track.title)")
		let pathExtension = pathExtension(of: source)
		let name = "\(track.id).\(fileMarker(of: source))"
		guard let path = offlinePath(parentFolder: mainPath, name: name, pathExtension: pathExtension) else {
			displayError(title: "Offline: Error while loading offline track", content: "Error while building path to: \(mainPath)/\(name).\(pathExtension)")
			return .failed
		}
		do {
			try await write(source, to: path)
		} catch {
			if Task.isCancelled { return .failed }
			// `localizedDescription`, not the error itself: `String(describing:)` on a
			// `URLError` appends the failing URL, whose query carries a token.
			displayError(title: "Offline: Error while loading offline track", content: "Network error: \(error.localizedDescription)")
			return .failed
		}
		for file in existingFiles where file.standardizedFileURL != path.standardizedFileURL {
			do {
				try FileManager.default.removeItem(at: file)
			} catch {
				displayError(title: "Offline: Error while removing old offline file", content: "Error: \(error)")
			}
		}
		print("Offline: Finished Download of \(track.title)")
		invalidateOfflineTrackIdsCache()
		uiRefreshFunc()
		return .downloaded
	}

	/// HLS serves the tier ladder, so the file takes the tier that was served; the direct
	/// stream is the fallback for a track it cannot serve, so an otherwise-refused rendition
	/// still lands. The Atmos rendition lands only where the ceiling admits it: the direct-stream
	/// manifest refuses an Atmos answer at a Low or Medium ceiling, same as the request is gated.
	private func downloadSource(for track: Track) async -> OfflineDownloadSource? {
		if PlaybackRoutingPolicy.usesHLS(sessionHasDesktopPlaybackAccess: session.hasDesktopPlaybackAccess),
		   let manifest = await resolveHLSPlaylist(for: track) {
			return .hls(manifest)
		}
		if let resolveOfflineStream {
			return await resolveOfflineStream(track).map(OfflineDownloadSource.stream)
		}
		return await track.audioStream(session: session, audioQuality: session.config.offlineAudioQuality, preferDolbyAtmos: preferDolbyAtmos).map(OfflineDownloadSource.stream)
	}

	/// A cancelled sync gives up quietly, so "remove all offline content" does not toast.
	private func reportMissingDownloadSource(for track: Track, existingFiles: [URL]) {
		if Task.isCancelled { return }
		// A stereo file at or below the ceiling is the best available tier already settled on;
		// a resolve that fails (usually offline) keeps it quietly rather than crying failure.
		if existingFiles.contains(where: { isSettledStereoFile($0, for: track) }) { return }
		// An Atmos file is the same kind of keep: a source that serves no stereo (a device
		// session, or a track with no stereo rendition) leaves it as the best available file,
		// so a failed resolve is not a library error.
		if existingFiles.contains(where: { variant(of: $0, track: track) == .dolbyAtmos }) { return }
		if !existingFiles.isEmpty {
			// The old file stays, so a refused quality never shrinks the library
			displayError(title: "Offline: Error while loading offline track", content: "Couldn't get Audio URL for \(track.title). Keeping the existing file.")
		} else {
			displayError(title: "Offline: Error while loading offline track", content: "Couldn't get Audio URL for \(track.title)")
		}
	}

	/// A stereo file whose tier is on the current ceiling's ladder. The sync only reaches here
	/// when the exact wanted tier is not on disk, so this is a stepped-down best-available file.
	private func isSettledStereoFile(_ url: URL, for track: Track) -> Bool {
		guard case .stereo(let quality) = variant(of: url, track: track), let quality else { return false }
		return HLSStreaming.qualityLadder(for: session.config.offlineAudioQuality).contains(quality)
	}

	private func write(_ source: OfflineDownloadSource, to path: URL) async throws {
		switch source {
		case .hls(let manifest):
			try await HLSStreaming.download(manifest.playlistURL, to: path, fetch: HLSStreaming.defaultFetch(userAgent: AuthInformation.tidalClientUserAgent))
		case .stream(let stream):
			try await Network.download(stream.url, path: path, overwrite: true)
		}
	}

	private enum OfflineDownloadSource {
		case hls(HLSManifest)
		case stream(AudioStream)
	}

	private func variant(of source: OfflineDownloadSource) -> FileVariant {
		switch source {
		case .hls(let manifest):
			variant(of: manifest.rung)
		case .stream(let stream):
			variant(of: stream)
		}
	}

	/// The disk variant a served HLS rung lands as.
	private func variant(of rung: HLSRung) -> FileVariant {
		switch rung {
		case .stereo(let quality):
			.stereo(quality)
		case .dolbyAtmos:
			.dolbyAtmos
		}
	}

	private func pathExtension(of source: OfflineDownloadSource) -> String {
		switch source {
		case .hls:
			"m4a"
		case .stream(let stream):
			stream.pathExtension
		}
	}

	/// The name carries the rung the source actually holds. For HLS that is the rung Tidal
	/// served (the ladder may have stepped down from the ceiling, or to the Atmos rung), so
	/// the file and the variant check read the same thing and the sync can tell what is on
	/// disk.
	private func fileMarker(of source: OfflineDownloadSource) -> String {
		switch source {
		case .hls(let manifest):
			switch manifest.rung {
			case .stereo(let quality):
				return quality.rawValue.lowercased()
			case .dolbyAtmos:
				return dolbyAtmosFileMarker
			}
		case .stream(let stream):
			guard !stream.isDolbyAtmos else { return dolbyAtmosFileMarker }
			// The tier the direct-stream path served, not the tier that was configured: a `HI_RES_LOSSLESS`
			// request is answered with the 16-bit lossless file, so the name must say `lossless`.
			let served = stream.quality ?? session.config.offlineAudioQuality
			return served.rawValue.lowercased()
		}
	}

	/// A test substitutes `resolveOfflineHLSPlaylist`, so the sync needs no account. The
	/// configured offline quality is a ceiling: the ladder steps down when it is refused, so
	/// a track added offline at Max downloads its best available tier rather than failing. The
	/// served rung comes back with the playlist, so the file is named for what it holds.
	private func resolveHLSPlaylist(for track: Track) async -> HLSManifest? {
		let resolve: (Int, HLSRung) async throws -> URL
		if let resolveOfflineHLSPlaylist {
			resolve = { _, rung in try await resolveOfflineHLSPlaylist(track, rung) }
		} else {
			resolve = { trackId, rung in try await self.session.hlsManifestRequest(trackId: trackId, rung: rung) }
		}
		return try? await HLSStreaming.resolveManifest(
			trackId: track.id,
			rungs: HLSStreaming.rungs(
				for: session.config.offlineAudioQuality,
				preferDolbyAtmos: preferDolbyAtmos,
				trackHasDolbyAtmos: track.hasDolbyAtmos
			),
			resolve: resolve
		)
	}

	// These always show the goal state (planned), after all downloads have finished
	public func numberOfOfflineTracks() async -> Int {
		db.tracks.count
	}
	public func allOfflineTracks() async -> [Track] {
		Array(db.tracks)
	}

	/// Downloads from before dates were recorded have none.
	public func addedDate(forTrackId trackId: Int) -> Date? {
		db.trackAddedDates[trackId]
	}

	public func numberOfOfflineAlbums() async -> Int {
		db.albums.count
	}
	public func allOfflineAlbums() async -> [Album] {
		db.albums
	}

	/// Returns the stored albums, refetching any saved without full metadata.
	///
	/// Albums from a page or search response carry only `{id, title, cover, releaseDate}`,
	/// which leaves the Collection card without an artist and the context menu without its
	/// streaming actions. A failed fetch keeps the stored entry; attempted ids are skipped
	/// unless `retryFailed`.
	public func completeOfflineAlbums(retryFailed: Bool = false) async -> [Album] {
		var albums = db.albums
		var didChange = false
		for (index, album) in albums.enumerated() where album.streamReady == nil || album.artists == nil {
			if !retryFailed, hydrationAttemptedAlbumIds.contains(album.id) { continue }
			hydrationAttemptedAlbumIds.insert(album.id)
			guard let complete = await session.album(albumId: album.id) else { continue }
			albums[index] = complete
			didChange = true
		}
		if didChange {
			db.albums = albums
		}
		return db.albums
	}

	public func numberOfOfflinePlaylists() async -> Int {
		db.playlists.count
	}
	public func allOfflinePlaylists() async -> [Playlist] {
		db.playlists
	}

	public func isTrackMarkedForOffline(track: Track) async -> Bool {
		db.tracks.contains(track)
	}

	// MARK: - Organised library

	/// The store used to sit directly in the Music folder. It moves into the library folder, so
	/// the folder holds both the store and the readable tree built from it.
	private func migrateLegacyStoreIfNeeded() {
		guard offlineLibraryRoot == nil, defaults.string(forKey: LibrarySettings.rootKey) == nil else { return }
		let music = FileManager.default.urls(for: .musicDirectory, in: .userDomainMask).first
		guard let legacy = music?.appendingPathComponent(mainPath),
			  FileManager.default.fileExists(atPath: legacy.path) else { return }
		let root = libraryRoot
		let target = root.appendingPathComponent(mainPath)
		guard !FileManager.default.fileExists(atPath: target.path) else { return }
		do {
			try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
			try FileManager.default.moveItem(at: legacy, to: target)
			print("Offline: Moved the store from \(legacy.path) to \(target.path)")
		} catch {
			displayError(title: "Offline: Couldn't move the library", content: error.localizedDescription)
		}
	}

	/// Builds or refreshes the readable tree. Runs one pass at a time; a request that arrives
	/// during a pass asks for another when it ends.
	func requestProjection() {
		guard projectionEnabled, !isRelocating else { return }
		if projectionTask != nil {
			projectionAgain = true
			return
		}
		projectionTask = Task { [self] in
			repeat {
				projectionAgain = false
				await runProjection()
			} while projectionAgain && !Task.isCancelled
			projectionTask = nil
		}
	}

	private func runProjection() async {
		// The sync is still adding and removing files; it asks again when it finishes.
		guard !syncRunning else { return }
		let tracksById = Dictionary(db.tracks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
		var incoming: [LibraryOrganizer.Incoming] = []
		for directory in incomingDirectories() {
			let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.creationDateKey])) ?? []
			var byId: [Int: [URL]] = [:]
			for url in urls {
				if let id = url.lastPathComponent.split(separator: ".").first.flatMap({ Int($0) }) {
					byId[id, default: []].append(url)
				}
			}
			for (id, files) in byId {
				guard let track = tracksById[id] else { continue }
				let playable = files.filter { isPlayableStoredFile($0) }
				guard let file = preferredFile(for: track, in: playable) else { continue }
				let added = db.trackAddedDates[id] ?? (try? file.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
				incoming.append(.init(track: track, file: file, variant: catalogText(of: variant(of: file, track: track)), added: added))
			}
		}
		downloadStatus.startTask()
		defer { downloadStatus.finishTask() }
		await organizer.run(incoming: incoming, settings: librarySettings, root: libraryRoot, metadata: metadata)
		// Only a pass that changed something has anything to tell the screens. A refresh after every
		// pass loops: refreshing a playlist page syncs the playlist, the sync ends by asking for a
		// pass, and the pass would refresh the page again.
		if libraryStatus.lastChangeCount > 0 {
			invalidateOfflineTrackIdsCache()
			uiRefreshFunc()
		}
	}

	/// Applies a new template, format or ffmpeg path and rebuilds the tree to match.
	public func updateLibrary(template: LibraryTemplate? = nil, format: LibraryFormat? = nil, ffmpegPath: String?? = nil) {
		var settings = librarySettings
		if let template { settings.template = template }
		if let format { settings.format = format }
		if let ffmpegPath { settings.ffmpegPath = ffmpegPath }
		settings.save(to: defaults)
		cachedLibrarySettings = settings
		requestProjection()
	}

	/// Moves the library, the store and the tree, to another folder. Returns false and leaves
	/// everything where it was when the move cannot be done.
	public func relocateLibrary(to newRoot: URL) async -> Bool {
		let oldRoot = libraryRoot
		guard newRoot.standardizedFileURL != oldRoot.standardizedFileURL else { return true }
		isRelocating = true
		defer { isRelocating = false }

		projectionTask?.cancel()
		while projectionTask != nil {
			try? await Task.sleep(for: .milliseconds(100))
		}
		_ = await awaitOngoingSync(timeout: 60)

		do {
			try FileManager.default.createDirectory(at: newRoot, withIntermediateDirectories: true)
			catalog.saveNow()
			// Every listed file, then the hidden folder that holds the list and the downloads that
			// are waiting, then the old store folder. Nothing else in the old folder is touched: it
			// may hold music that is not TidalSwift's.
			for (_, entry) in catalog.entries {
				let old = oldRoot.appendingPathComponent(entry.path)
				let new = newRoot.appendingPathComponent(entry.path)
				guard FileManager.default.fileExists(atPath: old.path) else { continue }
				try FileManager.default.createDirectory(at: new.deletingLastPathComponent(), withIntermediateDirectories: true)
				if FileManager.default.fileExists(atPath: new.path) { continue }
				try FileManager.default.moveItem(at: old, to: new)
				LibraryCatalog.pruneEmptyDirectories(from: old.deletingLastPathComponent(), root: oldRoot)
			}
			for name in [LibraryCatalog.folderName, legacyStoreFolderName] {
				try moveFolder(oldRoot.appendingPathComponent(name), to: newRoot.appendingPathComponent(name))
			}
		} catch {
			displayError(title: "Couldn't move the library", content: error.localizedDescription)
			return false
		}

		var settings = librarySettings
		settings.root = newRoot
		settings.save(to: defaults)
		cachedLibrarySettings = settings
		catalog.loadIfNeeded()
		invalidateOfflineTrackIdsCache()
		startSync()
		requestProjection()
		return true
	}

	/// Moves a folder, merging into one that is already there rather than replacing it.
	private func moveFolder(_ old: URL, to new: URL) throws {
		guard FileManager.default.fileExists(atPath: old.path) else { return }
		guard FileManager.default.fileExists(atPath: new.path) else {
			try FileManager.default.createDirectory(at: new.deletingLastPathComponent(), withIntermediateDirectories: true)
			try FileManager.default.moveItem(at: old, to: new)
			return
		}
		for url in try FileManager.default.contentsOfDirectory(at: old, includingPropertiesForKeys: nil) {
			let target = new.appendingPathComponent(url.lastPathComponent)
			if !FileManager.default.fileExists(atPath: target.path) {
				try FileManager.default.moveItem(at: url, to: target)
			}
		}
		try? FileManager.default.removeItem(at: old)
	}

	/// Bytes the downloaded music takes, from the catalog and the holding folders.
	public func storeSizeBytes() -> Int {
		catalog.loadIfNeeded()
		var total = catalog.entries.values.reduce(0) { $0 + $1.bytes }
		for directory in incomingDirectories() {
			for url in (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])) ?? [] {
				total += (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
			}
		}
		return total
	}

	/// The file a downloaded song is in, for "Show in Finder" and for the Downloads screen.
	public func libraryFileURL(forTrackId trackId: Int) -> URL? {
		localFiles(for: trackId).first
	}

	/// The list of downloads, `.TidalSwift/library.json` in the library folder.
	public var libraryCatalogURL: URL {
		catalog.fileURL
	}

	/// How many songs are in the library folder, filed.
	public var libraryCatalogCount: Int {
		catalog.loadIfNeeded()
		return catalog.entries.count
	}

	/// Files again whatever is waiting and applies the template and format to what is filed.
	public func reorganizeLibrary() {
		requestProjection()
	}

	/// Removes the songs the format setting cannot reach by converting, so the next sync downloads
	/// them again in the new format. Returns how many.
	@discardableResult
	public func redownloadForCurrentFormat() -> Int {
		let ids = organizer.idsNeedingDownloadForFormat(settings: librarySettings)
		for id in ids {
			if let url = catalog.url(for: id) {
				try? FileManager.default.removeItem(at: url)
				LibraryCatalog.pruneEmptyDirectories(from: url.deletingLastPathComponent(), root: libraryRoot)
			}
			catalog.remove(id)
		}
		if !ids.isEmpty {
			invalidateOfflineTrackIdsCache()
			uiRefreshFunc()
			startSync()
		}
		return ids.count
	}

	// MARK: - Track

	public func add(track: Track) async {
		db.addStandaloneOfflineTrack(track)
		startSync()
	}

	/// The track stays offline if a favourite, album or playlist still contains it.
	public func remove(track: Track) async {
		db.removeStandaloneOfflineTrack(track)
		deleteFilesNoLongerWanted([track.id])
		startSync()
	}


	/// Where downloads wait to be filed: the holding folder, and the folder earlier versions used.
	private func incomingDirectories() -> [URL] {
		var directories: [URL] = []
		if let path = offlinePath(parentFolder: nil, name: mainPath, pathExtension: nil) {
			directories.append(path)
		}
		if offlineLibraryRoot == nil, let legacy = offlinePath(parentFolder: nil, name: legacyStoreFolderName, pathExtension: nil) {
			directories.append(legacy)
		}
		return directories
	}

	/// Files on disk by track ID: the ones filed in the library (found through the catalog) and the
	/// ones still waiting in a holding folder (named by id). Any extension, so files stay usable
	/// after the quality or the format changes.
	private func localFilesByTrackId() -> [Int: [URL]]? {
		do {
			var files: [Int: [URL]] = [:]
			for (index, directory) in incomingDirectories().enumerated() {
				guard FileManager.default.fileExists(atPath: directory.path) || index == 0 else { continue }
				let directoryContents = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: [])
					// Sorted so a positional `files.first` is deterministic: directory order is
					// unspecified. `preferredFile` ranks the files itself, so it does not depend on this
					// order.
					.sorted { $0.lastPathComponent < $1.lastPathComponent }
				for url in directoryContents {
					if let idString = url.lastPathComponent.split(separator: ".").first, let id = Int(idString) {
						files[id, default: []].append(url)
					}
				}
			}
			if offlineLibraryRoot == nil || libraryProjectionEnabled == true {
				for (id, url) in catalog.urlsOnDisk() {
					files[id, default: []].append(url)
				}
			}
			return files
		} catch {
			displayError(title: "Offline: Couldn't load Track IDs from Disk", content: error.localizedDescription)
			return nil
		}
	}

	/// The files of one song, without reading the whole library.
	private func localFiles(for trackId: Int) -> [URL] {
		var result: [URL] = []
		if offlineLibraryRoot == nil || libraryProjectionEnabled == true, let url = catalog.url(for: trackId) {
			result.append(url)
		}
		for directory in incomingDirectories() {
			let contents = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
			result += contents.filter { $0.lastPathComponent.split(separator: ".").first.flatMap { Int($0) } == trackId }
		}
		return result.sorted { $0.lastPathComponent < $1.lastPathComponent }
	}

	private func loadOfflineTrackIds() -> [Int]? {
		localFilesByTrackId().map { Array($0.keys) }
	}

	/// A file's creation date is when the download wrote it and survives relaunches.
	private func downloadDatesByTrackId() -> [Int: Date] {
		guard let files = localFilesByTrackId() else { return [:] }
		var dates: [Int: Date] = [:]
		for (id, urls) in files {
			let creationDates = urls.compactMap { url in
				try? url.resourceValues(forKeys: [.creationDateKey]).creationDate
			}
			if let earliest = creationDates.min() {
				dates[id] = earliest
			}
		}
		for (id, entry) in catalog.entries {
			dates[id] = min(dates[id] ?? entry.added, entry.added)
		}
		return dates
	}

	/// The same lookup off the main actor, for the launch path.
	@concurrent
	private nonisolated static func downloadDates(in directory: URL) async -> [Int: Date] {
		let urls = (try? FileManager.default.contentsOfDirectory(
			at: directory, includingPropertiesForKeys: [.creationDateKey], options: []
		)) ?? []
		var dates: [Int: Date] = [:]
		for url in urls {
			guard let idString = url.lastPathComponent.split(separator: ".").first,
				  let id = Int(idString),
				  let creation = try? url.resourceValues(forKeys: [.creationDateKey]).creationDate else { continue }
			dates[id] = min(dates[id] ?? creation, creation)
		}
		return dates
	}

	private var offlineTrackIdsCache: [Int]?
	private var offlineTrackIdsCacheIntact = false
	private func invalidateOfflineTrackIdsCache() {
		offlineTrackIdsCacheIntact = false
		// The files changed, so the launch snapshot of their dates is stale.
		launchDiskDates = nil
	}

	public func offlineTrackIds() -> [Int]? {
		if !offlineTrackIdsCacheIntact {
			offlineTrackIdsCache = loadOfflineTrackIds()
			offlineTrackIdsCacheIntact = true
		}
		let ids = offlineTrackIdsCache
		return ids
	}

	public func isTrackOffline(track: Track) -> Bool {
		offlineTrackIds()?.contains(track.id) ?? false
	}

	// MARK: - Sync

	private var syncRunning = false
	private var syncAgain = false
	/// Set when a settings change asked for the sync: the files the new wish rejects are re-checked
	/// rather than accepted as a below-ceiling tier. Persisted in the offline store, so the wish
	/// survives a relaunch, and carried across the sync's own restart, so a pass already running
	/// when the setting changed still re-checks. Sticky while a rejected file still failed to
	/// download, so a network error or a refused rung does not quietly cancel the change; a
	/// rejected file the source only serves at a lower tier is kept and does not hold it.
	private var redownloadBelowWanted: Bool {
		get { defaults.bool(forKey: "offlineRedownloadBelowWanted") }
		set { defaults.set(newValue, forKey: "offlineRedownloadBelowWanted") }
	}

	/// The tracks whose stored file the current wish rejected and has not replaced or settled yet.
	/// The wish re-checks only these, so a replacement that keeps failing does not put the whole
	/// below-wanted library back on the per-sync probe. Empty while a fresh settings change has not
	/// been applied, which is how the first pass knows to re-check every file.
	private var wishRejectedTrackIds: Set<Int> {
		get { Set(defaults.array(forKey: "offlineWishRejectedTrackIds") as? [Int] ?? []) }
		set { defaults.set(newValue.sorted(), forKey: "offlineWishRejectedTrackIds") }
	}

	private func sync() async {

		// The organiser moves files between folders, and a listing taken meanwhile would see a song
		// in neither place and download it again.
		while projectionTask != nil {
			try? await Task.sleep(for: .milliseconds(100))
		}

		print("Offline: --- Starting Sync ---")

		downloadStatus.startTask()
		defer { downloadStatus.finishTask() }

		guard let localFiles = localFilesByTrackId() else {
			displayError(title: "Offline: Sync Error", content: "Couldn't load Tracks from Disk")
			syncAgain = false
			redownloadBelowWanted = false
			wishRejectedTrackIds = []
			syncRunning = false
			return
		}
		let dbTracks = Array(db.tracks)
		print("Offline: DB IDs: \(dbTracks.map { $0.id })")
		print("Offline: Track IDs: \(Array(localFiles.keys))")

		removeOrphanedTemporaryFiles()
		let plan = syncPlan(
			dbTracks: dbTracks,
			localFiles: localFiles,
			redownloadBelowWanted: redownloadBelowWanted,
			wishRejectedTrackIds: wishRejectedTrackIds
		)

		// Download first, so nothing is deleted before its replacement is on disk.
		// Only a file the wish itself rejected keeps the wish alive on a failed pass: a track
		// that never had a file (a new add) failing, or one `reportMissingDownloadSource`
		// deliberately keeps quietly, must not hold the whole library in re-check mode for ever.
		// A rejection that downloaded, or settled at the best tier the source serves, is no longer
		// rejected.
		var settledWishRejections: Set<Int> = []
		for track in plan.toAdd {
			// `removeAll()` cancels this sync; the rest of the pass would resolve every
			// remaining track only to report a failed download.
			if Task.isCancelled { break }
			let outcome = await downloadOfflineTrack(track, existingFiles: localFiles[track.id] ?? [])
			if plan.wishRejected.contains(track.id), outcome != .failed {
				settledWishRejections.insert(track.id)
			}
		}

		removeLeftoverFiles(plan.leftoverFiles)
		removeDepartedTracks(keptTrackIdsWhenDatabaseUnreadable(plan.toRemove), localFiles: localFiles)

		if syncAgain {
			syncAgain = false
			print("Offline: Something changed. Restarting Sync")
			await sync()
		} else {
			// Keep the settings-change wish for the rejections the pass could not replace, so the next
			// sync re-checks those alone instead of accepting the old tier for good.
			wishRejectedTrackIds = plan.wishRejected.subtracting(settledWishRejections)
			redownloadBelowWanted = !wishRejectedTrackIds.isEmpty
			syncRunning = false
			print("Offline: --- Finished Sync ---")
			requestProjection()
		}
	}

	/// One pass: what to remove, what to download, and the files a re-download made stale.
	private struct SyncPlan {
		var toRemove: [Int] = []
		var toAdd: [Track] = []
		var leftoverFiles: [URL] = []
		/// The tracks whose stored file the current wish rejects, so the sync can tell a failed
		/// replacement from a new track or a file the wish never touched.
		var wishRejected: Set<Int> = []
	}

	/// A wanted track keeps at most one file, matching an acceptable variant; the rest is a
	/// replacement or a stale file to prune.
	///
	/// A plain sync accepts any tier the ceiling's ladder can serve, so a stepped-down file is kept
	/// instead of re-resolved every pass (the per-sync upgrade probe was dropped by decision,
	/// 2026-10-08). A settings change sets `redownloadBelowWanted`: then only the wanted variant is
	/// accepted for the tracks the wish rejected, so a lower tier or the other rendition is replaced,
	/// which is what "kept until the quality setting changes" means. `wishRejectedTrackIds` is empty
	/// on the first pass of a wish, which re-checks every file; afterwards the wish re-checks only
	/// the tracks whose replacement still failed, leaving the rest on the broad acceptance.
	private func syncPlan(
		dbTracks: [Track],
		localFiles: [Int: [URL]],
		redownloadBelowWanted: Bool,
		wishRejectedTrackIds: Set<Int>
	) -> SyncPlan {
		var plan = SyncPlan()
		for trackId in localFiles.keys where !dbTracks.contains(where: { $0.id == trackId }) {
			plan.toRemove.append(trackId)
		}
		for track in dbTracks {
			guard let files = localFiles[track.id] else {
				plan.toAdd.append(track)
				continue
			}
			// A settings change re-checks the whole library once (empty set) and afterwards only the
			// tracks whose replacement still failed; every other track keeps the broad acceptance, so
			// one stuck replacement cannot put the below-wanted library back on the per-sync probe.
			let recheck = redownloadBelowWanted
				&& (wishRejectedTrackIds.isEmpty || wishRejectedTrackIds.contains(track.id))
			// Any acceptable variant already satisfies the wish; the rest are leftovers once a
			// replacement is on disk. The kept file is the preferred one, so a second file is pruned
			// deterministically.
			let acceptable = recheck
				? Set([wantedVariant(of: track)])
				: acceptableVariants(of: track)
			// A stub is not a stored file: the whole pass treats it as absent, so a track whose
			// only file is damaged is re-resolved rather than accepted on its name alone.
			let playable = files.filter { isPlayableStoredFile($0) }
			if playable.contains(where: { acceptable.contains(variant(of: $0, track: track)) }) {
				if let keep = preferredFile(for: track, in: playable) {
					plan.leftoverFiles += files.filter { $0 != keep }
				}
			} else {
				if recheck {
					plan.wishRejected.insert(track.id)
				}
				plan.toAdd.append(track)
			}
		}
		return plan
	}

	/// Removes the hidden temporary siblings `HLSStreaming.assemble` writes while it
	/// downloads a track. Its `defer` removes one on the normal error paths, but a hard
	/// crash mid-download skips it: `localFilesByTrackId` cannot parse the leading dot and
	/// `removeAll` iterates only indexed files, so without this the file sits in the
	/// library forever.
	private func removeOrphanedTemporaryFiles() {
		for path in incomingDirectories() {
			guard let contents = try? FileManager.default.contentsOfDirectory(at: path, includingPropertiesForKeys: nil, options: []) else { continue }
			for url in contents where HLSStreaming.isTemporarySibling(url) {
				try? FileManager.default.removeItem(at: url)
			}
		}
	}

	/// Prunes the variants a successful re-download made stale, so one file per track remains.
	private func removeLeftoverFiles(_ files: [URL]) {
		for file in files {
			if Task.isCancelled { break }
			print("Offline: Removing leftover file \(file.lastPathComponent)")
			do {
				try FileManager.default.removeItem(at: file)
			} catch {
				displayError(title: "Offline: Error while removing old offline file", content: "Error: \(error)")
			}
		}
	}

	/// A wanted set that could not be read in full next to files on disk is not
	/// "nothing is wanted any more": it is a database that never loaded or was lost.
	/// `removeAll()` clears the database and deletes its files itself, so a deliberate
	/// removal never depends on this inference. A lost logout wipe cost a 22-file library.
	private func keptTrackIdsWhenDatabaseUnreadable(_ toRemove: [Int]) -> [Int] {
		let databaseUnreadable = !db.hasStoredState || db.storedPayloadUnreadable
		guard databaseUnreadable, !toRemove.isEmpty else { return toRemove }
		displayError(
			title: "Offline: Nothing marked for offline",
			content: "Your offline list is empty or unreadable, so \(toRemove.count) downloaded \(toRemove.count == 1 ? "track was" : "tracks were") kept."
		)
		return []
	}

	/// Tracks that genuinely left the offline set are removed in the same sync.
	private func removeDepartedTracks(_ trackIds: [Int], localFiles: [Int: [URL]]) {
		guard !trackIds.isEmpty else { return }
		for trackId in trackIds {
			if Task.isCancelled { break }
			print("Offline: Removing \(trackId)")
			do {
				guard let files = localFiles[trackId], !files.isEmpty else {
					displayError(title: "Offline: Error while removing offline track", content: "File to remove doesn't exist: \(mainPath)/\(trackId)")
					continue
				}
				for file in files {
					try FileManager.default.removeItem(at: file)
				}
				print("Offline: Removed \(trackId)")
			} catch {
				displayError(title: "Offline: Error while removing offline track", content: "Error: \(error)")
			}
		}
		invalidateOfflineTrackIdsCache()
		uiRefreshFunc()
	}

	private var syncTask: Task<Void, Never>?

	private func startSync(redownloadBelowWanted: Bool = false) {
		if redownloadBelowWanted {
			self.redownloadBelowWanted = true
			// A new settings change re-checks the whole library, so the previous wish's re-check set
			// is stale: an empty set is how the next pass knows to look at every file.
			self.wishRejectedTrackIds = []
		}
		if syncRunning {
			syncAgain = true // If Sync is requested while running, do another one afterwards
			return
		}
		// Set before the task starts, so a second call in the meantime can't start another sync
		syncRunning = true

		syncTask = Task { await sync() }
	}

	/// Waits for the sync `init` starts (and any pass it restarts), so a caller can assert on
	/// the files, and the verify-playback tool can wait for the library to settle before it
	/// measures and cleans up. A test seam and a tool seam, not a play path.
	@discardableResult
	public func awaitOngoingSync(timeout: TimeInterval = 5) async -> Bool {
		// `syncTask` is only set once the launch task reaches `startSync`.
		let deadline = Date().addingTimeInterval(timeout)
		while syncTask == nil {
			if Date() >= deadline { return false }
			await Task.yield()
		}
		await syncTask?.value
		return true
	}

	// MARK: - All

	public func removeAll() {
		Task {
			print("Offline: Removing all \(db.tracks.count) tracks in \(db.albums.count) albums & \(db.playlists.count) playlists")
		}

		syncTask?.cancel()
		syncFavoriteTracksTask?.cancel()
		syncPlaylistsTask?.cancel()
		playlistsToSync = []

		saveFavoritesOffline = false
		let files = localFilesByTrackId() ?? [:]
		Task {
			db.clear()
			// An empty database no longer means "delete what is on disk".
			for (_, trackFiles) in files {
				for file in trackFiles {
					try? FileManager.default.removeItem(at: file)
				}
			}
			invalidateOfflineTrackIdsCache()
			// The removal happened here, the sync that follows finds nothing left to remove, so
			// without this the displays keep their offline mark until the next relaunch.
			uiRefreshFunc()
			startSync()
		}
	}

	/// A track another source still wants keeps its file, or the next sync would download it again.
	private func deleteFilesNoLongerWanted(_ trackIds: [Int]) {
		let wanted = db.tracks
		deleteFiles(for: trackIds.filter { id in !wanted.contains { $0.id == id } })
	}

	/// The deliberate removal paths use this, not the sync's database-diff inference.
	private func deleteFiles(for trackIds: [Int]) {
		guard !trackIds.isEmpty, let localFiles = localFilesByTrackId() else { return }
		for trackId in trackIds {
			for file in localFiles[trackId] ?? [] {
				do {
					try FileManager.default.removeItem(at: file)
					print("Offline: Removed \(file.lastPathComponent)")
				} catch {
					displayError(title: "Offline: Error while removing offline track", content: "Error: \(error)")
				}
			}
		}
		invalidateOfflineTrackIdsCache()
		uiRefreshFunc()
	}

	// MARK: - Favorite Tracks

	private var favTracksSyncRunning = false
	private var favTracksSyncAgain = false

	private func syncFavoriteTracks() async {

		// A cancelled sync leaves the stored set alone: `removeAll()` owns the removal.
		if Task.isCancelled {
			favTracksSyncAgain = false
			favTracksSyncRunning = false
			return
		}

		guard let loaded = await favoritesForSync() else {
			favTracksSyncAgain = false
			favTracksSyncRunning = false
			// A cancelled request is not a failure: the sync was asked to stop.
			if !Task.isCancelled {
				displayError(title: "Offline: Error while synchronizing Favorite Tracks", content: "")
			}
			return
		}

		var tracks = loaded
		// Turned off while loading, e.g. by removing everything.
		if !saveFavoritesOffline {
			deleteFilesNoLongerWanted(db.favoriteTracks.map(\.id))
			tracks = []
		}
		db.setFavoriteTracks(to: tracks)
		print("Offline: Favorite Tracks synchronized")

		if favTracksSyncAgain {
			favTracksSyncAgain = false
			await syncFavoriteTracks()
		} else {
			favTracksSyncRunning = false
			startSync()
		}
	}

	/// nil means the request failed; an empty array is a genuinely empty set.
	private func favoritesForSync() async -> [Track]? {
		guard saveFavoritesOffline else { return [] }
		guard let favTracks = await session.favorites?.tracks() else { return nil }
		return favTracks.map { $0.item }
	}

	private var syncFavoriteTracksTask: Task<Void, Never>?

	private func startFavoriteTracksSync() {
		if favTracksSyncRunning {
			favTracksSyncAgain = true // If Sync is requested while running, do another one afterwards
			return
		}
		favTracksSyncRunning = true

		syncFavoriteTracksTask = Task { await syncFavoriteTracks() }
	}

	@MainActor
	public func asyncSyncFavoriteTracks() {
		Task { startFavoriteTracksSync() }
	}

	// MARK: - Album

	public func isAlbumOffline(album: Album) async -> Bool {
		db.albums.contains(album)
	}

	public func getTracks(for album: Album) async -> [Track]? {
		db.albumTracks[album]
	}

	public func add(album: Album) async {
		if db.albums.contains(album) {
			print("Offline: Album \(album.title) is offline already. This suggests a bug.")
			return
		}
		// Albums from pages and search results arrive without `artists`/`streamReady`.
		var albumToStore = album
		if album.streamReady == nil || album.artists == nil {
			if let complete = await session.album(albumId: album.id) {
				albumToStore = complete
			}
		}
		guard let tracks = await session.albumTracks(albumId: album.id) else {
			return
		}
		db.add(albumToStore)
		db.setTracks(for: albumToStore, to: tracks)
		startSync()
	}

	public func remove(album: Album) async {
		// The ids are read before the database forgets them: the sync no longer treats "not in
		// the database" as "delete".
		let trackIds = (db.albumTracks[album] ?? []).map(\.id)
		db.remove(album)
		db.setTracks(for: album, to: nil)
		deleteFilesNoLongerWanted(trackIds)
		startSync()
	}

	// MARK: - Playlist

	private var playlistsToSync: [Playlist] = []
	private var playlistSyncRunning = false

	public func isPlaylistOffline(playlist: Playlist) async -> Bool {
		db.playlists.contains(playlist)
	}

	public func getTracks(for playlist: Playlist) async -> [Track]? {
		db.playlistTracks[playlist]
	}

	private func syncPlaylists() async {

		print("Offline: --- Sync Playlist ---")

		// A cancelled sync stops rather than fetching every queued playlist.
		if Task.isCancelled {
			playlistSyncRunning = false
			print("Offline: --- Sync Playlists cancelled ---")
			return
		}

		if playlistsToSync.isEmpty {
			print("Offline: No more Playlists to sync.")
			print("Offline: --- Sync Playlists finished ---")
			playlistSyncRunning = false
			return
		}
		let playlist = playlistsToSync[0]
		playlistsToSync.remove(at: 0)

		print("Offline: Sync Playlist: \(playlist.title)")
		await syncPlaylistTracks(playlist)

		if !playlistsToSync.isEmpty {
			print("Offline: Another Playlist to Sync")
			await syncPlaylists()
		} else {
			playlistSyncRunning = false
			print("Offline: --- Sync Playlists finished ---")
			startSync()
		}
	}

	/// A playlist removed while loading has its tracks cleared; a failed request keeps them.
	private func syncPlaylistTracks(_ playlist: Playlist) async {
		guard db.playlists.contains(playlist) else {
			print("Offline: Playlist isn't marked to be offline, so deleting offline tracks, if there are any")
			db.setTracks(for: playlist, to: nil)
			return
		}
		guard let tracks = await session.playlistTracks(playlistId: playlist.id) else {
			// Keep the stored tracks; a cancelled request is not a failure.
			if !Task.isCancelled {
				displayError(title: "Offline: Error while synchronizing Playlist Tracks", content: "Couldn't load playlist tracks from Tidal API.")
			}
			return
		}
		print("Offline: Playlist tracks: \(tracks.map { $0.id })")
		// Removed while loading, e.g. by removing everything
		if db.playlists.contains(playlist) {
			db.setTracks(for: playlist, to: tracks)
		}
	}

	private var syncPlaylistsTask: Task<Void, Never>?

	public func syncPlaylist(_ playlist: Playlist) {
		if !playlistsToSync.contains(playlist) {
			playlistsToSync.append(playlist)
		}
		if !playlistSyncRunning {
			playlistSyncRunning = true
			syncPlaylistsTask = Task { await syncPlaylists() }
		}
	}

	public func add(playlist: Playlist) async {
		db.add(playlist)
		syncPlaylist(playlist)
	}

	public func remove(playlist: Playlist) async {
		let trackIds = (db.playlistTracks[playlist] ?? []).map(\.id)
		db.remove(playlist)
		db.setTracks(for: playlist, to: nil)
		deleteFilesNoLongerWanted(trackIds)
		startSync()
	}

	public func syncAllOfflinePlaylistsAndFavoriteTracks() async {
		for playlist in db.playlists {
			syncPlaylist(playlist)
		}
		startFavoriteTracksSync()
	}
}
