//
//  LibraryLayoutTests.swift
//  TidalSwiftLibTests
//
//  Copyright © 2026 TidalSwift Contributors. All rights reserved.
//

import XCTest
@testable import TidalSwiftLib

final class LibraryTemplateTests: XCTestCase {
	private func fields(artist: String = "Solann", album: String = "Les ogres", title: String = "Rome", track: Int = 3, disc: Int = 1, id: Int = 42) -> TrackFields {
		TrackFields(artist: artist, albumArtist: "", album: album, year: "2025", disc: disc, track: track, title: title, id: id)
	}

	func testDefaultTemplateMakesArtistAlbumTrackTitle() {
		let path = LibraryTemplate(LibraryTemplate.defaultText).relativePath(for: fields(), fileExtension: "m4a")
		XCTAssertEqual(path, "Solann/Les ogres/03 - Rome.m4a")
	}

	func testASlashInAValueNeverBecomesAFolder() {
		let path = LibraryTemplate("{artist}/{title}").relativePath(for: fields(artist: "AC/DC", title: "Back In Black"), fileExtension: "flac")
		XCTAssertEqual(path, "AC-DC/Back In Black.flac")
	}

	func testUnsafeCharactersAreCleaned() {
		let path = LibraryTemplate("{artist}/{title}").relativePath(for: fields(artist: "..Dots", title: "What? Who: Me*"), fileExtension: "m4a")
		XCTAssertEqual(path, "Dots/What Who - Me.m4a")
	}

	func testAnEmptyTokenLeavesNoEmptyBrackets() {
		var noYear = fields()
		noYear.year = ""
		let path = LibraryTemplate("{album} ({year})/{title}").relativePath(for: noYear, fileExtension: "m4a")
		XCTAssertEqual(path, "Les ogres/Rome.m4a")
	}

	func testTrackWidthAndAlbumArtistFallback() {
		let path = LibraryTemplate("{albumArtist}/{track:3} {title}").relativePath(for: fields(track: 7), fileExtension: "mp3")
		XCTAssertEqual(path, "Solann/007 Rome.mp3")
	}

	func testTheSameSongGivesTheSamePathWhereverItWasReachedFrom() {
		let template = LibraryTemplate("{artist}/{album}/{track} - {title}")
		XCTAssertEqual(
			template.relativePath(for: fields(), fileExtension: "m4a"),
			template.relativePath(for: fields(), fileExtension: "m4a")
		)
	}

	func testProblems() {
		XCTAssertEqual(LibraryTemplate("").problem, .empty)
		XCTAssertEqual(LibraryTemplate("{artist}/{nope}").problem, .unknownToken("nope"))
		XCTAssertEqual(LibraryTemplate("{artist}/{album}").problem, .noTitle)
		XCTAssertEqual(LibraryTemplate("{artist/{title}").problem, .unbalancedBrace)
		XCTAssertEqual(LibraryTemplate("{artist}//{title}").problem, .emptyFolder)
		XCTAssertEqual(LibraryTemplate("/{title}").problem, .notRelative)
		XCTAssertNil(LibraryTemplate("{id}").problem)
		XCTAssertNil(LibraryTemplate(LibraryTemplate.defaultText).problem)
	}

	func testAnUnusableTemplateFallsBackToTheDefault() {
		let path = LibraryTemplate("{nope}").relativePath(for: fields(), fileExtension: "m4a")
		XCTAssertEqual(path, "Solann/Les ogres/03 - Rome.m4a")
	}

	func testLongNamesStayUnderTheFileSystemLimit() {
		let long = String(repeating: "x", count: 400)
		let path = LibraryTemplate("{artist}/{title}").relativePath(for: fields(artist: long, title: long), fileExtension: "flac")
		for component in path.split(separator: "/") {
			XCTAssertLessThanOrEqual(component.utf8.count, 255)
		}
		XCTAssertTrue(path.hasSuffix(".flac"))
	}

	func testFFmpegArgumentsForMP3CarryTagsAndCover() {
		var tags = AudioTags(title: "Rome", artist: "Solann", album: "Les ogres", trackNumber: 3, discNumber: 1, isCompilation: false, isExplicit: false)
		tags.trackTotal = 12
		let arguments = LibraryConverter.ffmpegArguments(
			source: URL(fileURLWithPath: "/in.m4a"),
			output: URL(fileURLWithPath: "/out.mp3"),
			format: .mp3320,
			tags: tags,
			coverFile: URL(fileURLWithPath: "/cover.jpg")
		)
		XCTAssertTrue(arguments.contains("libmp3lame"))
		XCTAssertTrue(arguments.contains("320k"))
		XCTAssertTrue(arguments.contains("track=3/12"))
		XCTAssertTrue(arguments.contains("attached_pic"))
		XCTAssertEqual(arguments.last, "/out.mp3")
	}

	func testOpusSkipsTheCover() {
		let tags = AudioTags(title: "Rome", artist: nil, album: "Les ogres", trackNumber: 3, discNumber: 1, isCompilation: false, isExplicit: false)
		let arguments = LibraryConverter.ffmpegArguments(
			source: URL(fileURLWithPath: "/in.m4a"),
			output: URL(fileURLWithPath: "/out.opus"),
			format: .opus160,
			tags: tags,
			coverFile: URL(fileURLWithPath: "/cover.jpg")
		)
		XCTAssertFalse(arguments.contains("attached_pic"))
		XCTAssertTrue(arguments.contains("libopus"))
	}
}

@MainActor
final class LibraryOrganizerTests: XCTestCase {
	private nonisolated let library = TemporaryOfflineLibrary(label: "LibraryOrganizer")

	override func tearDown() {
		library.remove()
		super.tearDown()
	}

	private var root: URL { library.root.appendingPathComponent("lib") }
	private var incomingFolder: URL { root.appendingPathComponent(".TidalSwift/incoming") }

	private func makeTrack(id: Int, title: String = "Rome", album: String = "Les ogres", trackNumber: Int = 3) -> Track {
		let artist = Artist(id: 7, name: "Solann", artistTypes: nil, url: nil, picture: nil, popularity: nil, type: nil, banner: nil, relationType: nil)
		let albumValue = Album(
			id: 1, title: album, duration: nil, streamReady: nil, streamStartDate: nil, allowStreaming: nil,
			premiumStreamingOnly: nil, numberOfTracks: nil, numberOfVideos: nil, numberOfVolumes: nil,
			releaseDate: nil, copyright: nil, type: nil, version: nil, url: nil, cover: nil, videoCover: nil,
			explicit: false, upc: nil, popularity: nil, audioQuality: nil, audioModes: nil, artist: artist, artists: [artist]
		)
		return Track(
			id: id, title: title, duration: 1, replayGain: 0, peak: nil,
			allowStreaming: true, streamReady: true, streamStartDate: nil, premiumStreamingOnly: nil,
			trackNumber: trackNumber, volumeNumber: 1, version: nil, popularity: 1, copyright: nil,
			description: nil, url: URL(string: "https://tidal.com/track/\(id)")!, isrc: nil,
			editable: false, explicit: false, audioQuality: .high, audioModes: [.stereo],
			artist: artist, artists: [artist], album: albumValue, mixes: nil,
			dateAdded: nil, index: nil, itemUuid: nil, bpm: nil, key: nil, keyScale: nil
		)
	}

	private func makeOrganizer() -> (LibraryOrganizer, LibraryCatalog) {
		let rootURL = root
		let catalog = LibraryCatalog(root: { rootURL })
		return (LibraryOrganizer(catalog: catalog, status: LibraryStatus()), catalog)
	}

	private func arrival(id: Int, title: String = "Rome", variant: String = "stereo:HIGH", bytes: Int = 64) throws -> LibraryOrganizer.Incoming {
		try FileManager.default.createDirectory(at: incomingFolder, withIntermediateDirectories: true)
		let file = incomingFolder.appendingPathComponent("\(id).high.m4a")
		try Data(repeating: UInt8(id % 255), count: bytes).write(to: file)
		return .init(track: makeTrack(id: id, title: title), file: file, variant: variant, added: Date(timeIntervalSince1970: 1_700_000_000))
	}

	private func settings(template: String? = nil, format: LibraryFormat = .original) -> LibrarySettings {
		var settings = LibrarySettings(root: root)
		if let template { settings.template = LibraryTemplate(template) }
		settings.format = format
		return settings
	}

	func testAnArrivalIsFiledOnceAndTheHoldingFolderIsLeftEmpty() async throws {
		let (organizer, catalog) = makeOrganizer()
		let item = try arrival(id: 1)
		await organizer.run(incoming: [item], settings: settings(), root: root, metadata: nil)

		let destination = root.appendingPathComponent("Solann/Les ogres/03 - Rome.m4a")
		XCTAssertTrue(FileManager.default.fileExists(atPath: destination.path))
		XCTAssertFalse(FileManager.default.fileExists(atPath: item.file.path), "the song exists in one place only")
		XCTAssertEqual(catalog.entry(for: 1)?.path, "Solann/Les ogres/03 - Rome.m4a")
		XCTAssertEqual(catalog.entry(for: 1)?.variant, "stereo:HIGH")
		XCTAssertEqual(catalog.entry(for: 1)?.fields.title, "Rome")
	}

	func testASecondPassChangesNothing() async throws {
		// A pass that reports changes makes the app refresh its screens, and a refresh can ask for
		// another pass: a settled library must report none, or the app refreshes for ever.
		let (organizer, _) = makeOrganizer()
		await organizer.run(incoming: [try arrival(id: 1), try arrival(id: 2)], settings: settings(), root: root, metadata: nil)
		XCTAssertGreaterThan(organizer.status.lastChangeCount, 0)
		await organizer.run(incoming: [], settings: settings(), root: root, metadata: nil)
		XCTAssertEqual(organizer.status.lastChangeCount, 0)
		XCTAssertEqual(organizer.status.keptInOtherFormat, 0)
	}

	func testTheCatalogIsAFileThatSurvivesARestart() async throws {
		let (organizer, catalog) = makeOrganizer()
		await organizer.run(incoming: [try arrival(id: 1)], settings: settings(), root: root, metadata: nil)
		XCTAssertTrue(FileManager.default.fileExists(atPath: catalog.fileURL.path))

		let reopened = LibraryCatalog(root: { self.root })
		XCTAssertEqual(reopened.entry(for: 1)?.path, "Solann/Les ogres/03 - Rome.m4a")
		XCTAssertNotNil(reopened.url(for: 1))
	}

	func testTheSameSongFromTwoRoutesIsOneFile() async throws {
		let (organizer, catalog) = makeOrganizer()
		await organizer.run(incoming: [try arrival(id: 1)], settings: settings(), root: root, metadata: nil)
		// The song arrives again, as a re-download does.
		await organizer.run(incoming: [try arrival(id: 1, bytes: 128)], settings: settings(), root: root, metadata: nil)

		let folder = root.appendingPathComponent("Solann/Les ogres")
		XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["03 - Rome.m4a"])
		XCTAssertEqual(catalog.entries.count, 1)
		XCTAssertEqual(catalog.entry(for: 1)?.bytes, 128)
	}

	func testChangingTheTemplateMovesTheFileAndLeavesNeighboursAlone() async throws {
		let (organizer, catalog) = makeOrganizer()
		await organizer.run(incoming: [try arrival(id: 1)], settings: settings(), root: root, metadata: nil)
		// Music the user added by hand, in the same folder.
		let mine = root.appendingPathComponent("Solann/Les ogres/my-bootleg.mp3")
		try Data("mine".utf8).write(to: mine)

		await organizer.run(incoming: [], settings: settings(template: "{album}/{title}"), root: root, metadata: nil)

		XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("Les ogres/Rome.m4a").path))
		XCTAssertEqual(catalog.entry(for: 1)?.path, "Les ogres/Rome.m4a")
		XCTAssertEqual(try Data(contentsOf: mine), Data("mine".utf8), "a file that is not in the catalog is never touched")
		XCTAssertTrue(FileManager.default.fileExists(atPath: mine.deletingLastPathComponent().path), "a folder that still holds a file stays")
	}

	func testTwoSongsThatRenderTheSamePathBothSurvive() async throws {
		let (organizer, _) = makeOrganizer()
		await organizer.run(incoming: [try arrival(id: 1), try arrival(id: 2)], settings: settings(), root: root, metadata: nil)
		let names = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("Solann/Les ogres").path).sorted()
		XCTAssertEqual(names, ["03 - Rome [2].m4a", "03 - Rome.m4a"])
	}

	func testAFileThatIsNotOursIsNeverOverwritten() async throws {
		let (organizer, _) = makeOrganizer()
		let theirs = root.appendingPathComponent("Solann/Les ogres/03 - Rome.m4a")
		try FileManager.default.createDirectory(at: theirs.deletingLastPathComponent(), withIntermediateDirectories: true)
		try Data("mine".utf8).write(to: theirs)
		await organizer.run(incoming: [try arrival(id: 1)], settings: settings(), root: root, metadata: nil)

		XCTAssertEqual(try Data(contentsOf: theirs), Data("mine".utf8))
		XCTAssertTrue(FileManager.default.fileExists(atPath: theirs.deletingLastPathComponent().appendingPathComponent("03 - Rome [1].m4a").path))
	}

	func testASongDeletedByHandIsForgottenAndItsEmptyFoldersGo() async throws {
		let (organizer, catalog) = makeOrganizer()
		await organizer.run(incoming: [try arrival(id: 1)], settings: settings(), root: root, metadata: nil)
		try FileManager.default.removeItem(at: root.appendingPathComponent("Solann/Les ogres/03 - Rome.m4a"))

		await organizer.run(incoming: [], settings: settings(), root: root, metadata: nil)
		XCTAssertNil(catalog.entry(for: 1))
		XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("Solann").path))
	}

	// MARK: - Formats

	private func makeTone(at url: URL) throws {
		guard let ffmpeg = LibraryToolchain.ffmpegURL() else { throw XCTSkip("ffmpeg is not installed") }
		try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
		let make = Process()
		make.executableURL = ffmpeg
		make.arguments = ["-y", "-v", "error", "-f", "lavfi", "-i", "sine=frequency=440:duration=1", "-c:a", "aac", "-f", "ipod", url.path]
		try make.run()
		make.waitUntilExit()
		XCTAssertEqual(make.terminationStatus, 0)
	}

	func testAConvertedArrivalLeavesOneFileInTheNewFormat() async throws {
		let (organizer, catalog) = makeOrganizer()
		let item = try arrival(id: 5)
		try makeTone(at: item.file)
		await organizer.run(incoming: [item], settings: settings(format: .mp3320), root: root, metadata: nil)

		let folder = root.appendingPathComponent("Solann/Les ogres")
		XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["03 - Rome.mp3"], organizer.status.lastError ?? "")
		XCTAssertFalse(FileManager.default.fileExists(atPath: item.file.path), "the original is not kept beside it")
		XCTAssertEqual(catalog.entry(for: 5)?.format, "mp3320")
		XCTAssertEqual(catalog.entry(for: 5)?.variant, "stereo:HIGH", "the catalog still says what TIDAL served")
	}

	func testALosslessFileIsConvertedInPlaceWhenTheFormatChanges() async throws {
		let (organizer, catalog) = makeOrganizer()
		let item = try arrival(id: 6)
		try makeTone(at: item.file)
		await organizer.run(incoming: [item], settings: settings(), root: root, metadata: nil)
		await organizer.run(incoming: [], settings: settings(format: .mp3320), root: root, metadata: nil)

		let folder = root.appendingPathComponent("Solann/Les ogres")
		XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["03 - Rome.mp3"], organizer.status.lastError ?? "")
		XCTAssertEqual(catalog.entry(for: 6)?.format, "mp3320")
	}

	func testALossyFileCannotBecomeLossless() async throws {
		let (organizer, catalog) = makeOrganizer()
		let item = try arrival(id: 7, variant: "stereo:LOW")
		try makeTone(at: item.file)
		await organizer.run(incoming: [item], settings: settings(), root: root, metadata: nil)
		await organizer.run(incoming: [], settings: settings(format: .flac), root: root, metadata: nil)

		XCTAssertEqual(catalog.entry(for: 7)?.format, "original")
		XCTAssertEqual(organizer.status.keptInOtherFormat, 1)
		XCTAssertEqual(organizer.idsNeedingDownloadForFormat(settings: settings(format: .flac)), [7])
	}
}
