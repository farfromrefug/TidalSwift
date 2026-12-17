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
final class LibraryProjectionTests: XCTestCase {
	private nonisolated let library = TemporaryOfflineLibrary(label: "LibraryProjection")

	override func tearDown() {
		library.remove()
		super.tearDown()
	}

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

	private func storedFile(id: Int) throws -> URL {
		let store = library.root.appendingPathComponent("store")
		try FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
		let url = store.appendingPathComponent("\(id).high.m4a")
		try Data(repeating: UInt8(id % 255), count: 64).write(to: url)
		return url
	}

	private func projection() -> LibraryProjection {
		LibraryProjection(defaults: library.defaults, status: LibraryStatus())
	}

	private var treeRoot: URL { library.root.appendingPathComponent("tree") }

	func testBuildsTheTreeFromTheTemplateAndLinksTheStoredFile() async throws {
		let projection = projection()
		let track = makeTrack(id: 1)
		let file = try storedFile(id: 1)
		await projection.sync(sources: [.init(track: track, file: file, isAtmos: false)], settings: LibrarySettings(root: treeRoot), root: treeRoot, metadata: nil)

		let destination = treeRoot.appendingPathComponent("Solann/Les ogres/03 - Rome.m4a")
		XCTAssertTrue(FileManager.default.fileExists(atPath: destination.path))
		XCTAssertEqual(try Data(contentsOf: destination), try Data(contentsOf: file))
		// A hard link: no second copy of the audio.
		let links = try FileManager.default.attributesOfItem(atPath: file.path)[.referenceCount] as? Int
		XCTAssertEqual(links, 2)
	}

	func testChangingTheTemplateMovesTheFileInsteadOfRebuildingIt() async throws {
		let projection = projection()
		let track = makeTrack(id: 1)
		let file = try storedFile(id: 1)
		let source = LibraryProjection.Source(track: track, file: file, isAtmos: false)
		await projection.sync(sources: [source], settings: LibrarySettings(root: treeRoot), root: treeRoot, metadata: nil)
		var settings = LibrarySettings(root: treeRoot)
		settings.template = LibraryTemplate("{album}/{title}")
		await projection.sync(sources: [source], settings: settings, root: treeRoot, metadata: nil)

		XCTAssertTrue(FileManager.default.fileExists(atPath: treeRoot.appendingPathComponent("Les ogres/Rome.m4a").path))
		XCTAssertFalse(FileManager.default.fileExists(atPath: treeRoot.appendingPathComponent("Solann").path), "the emptied folders are removed")
	}

	func testTwoTracksThatRenderTheSamePathBothSurvive() async throws {
		let projection = projection()
		let first = makeTrack(id: 1)
		let second = makeTrack(id: 2)
		await projection.sync(
			sources: [
				.init(track: first, file: try storedFile(id: 1), isAtmos: false),
				.init(track: second, file: try storedFile(id: 2), isAtmos: false)
			],
			settings: LibrarySettings(root: treeRoot), root: treeRoot, metadata: nil
		)
		let folder = treeRoot.appendingPathComponent("Solann/Les ogres")
		let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
		XCTAssertEqual(names, ["03 - Rome [2].m4a", "03 - Rome.m4a"])
	}

	func testATrackThatLeavesTheStoreLeavesTheTree() async throws {
		let projection = projection()
		let track = makeTrack(id: 1)
		let source = LibraryProjection.Source(track: track, file: try storedFile(id: 1), isAtmos: false)
		await projection.sync(sources: [source], settings: LibrarySettings(root: treeRoot), root: treeRoot, metadata: nil)
		await projection.sync(sources: [], settings: LibrarySettings(root: treeRoot), root: treeRoot, metadata: nil)

		XCTAssertFalse(FileManager.default.fileExists(atPath: treeRoot.appendingPathComponent("Solann").path))
		XCTAssertTrue(projection.index.isEmpty)
	}

	func testAFileThatIsNotOursIsNeverOverwritten() async throws {
		let projection = projection()
		let destination = treeRoot.appendingPathComponent("Solann/Les ogres/03 - Rome.m4a")
		try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
		try Data("mine".utf8).write(to: destination)
		await projection.sync(sources: [.init(track: makeTrack(id: 1), file: try storedFile(id: 1), isAtmos: false)], settings: LibrarySettings(root: treeRoot), root: treeRoot, metadata: nil)

		XCTAssertEqual(try Data(contentsOf: destination), Data("mine".utf8))
		XCTAssertTrue(FileManager.default.fileExists(atPath: destination.deletingLastPathComponent().appendingPathComponent("03 - Rome [1].m4a").path))
	}

	func testConvertsToMP3WhenFFmpegIsAvailable() async throws {
		guard let ffmpeg = LibraryToolchain.ffmpegURL() else { throw XCTSkip("ffmpeg is not installed") }
		let source = library.root.appendingPathComponent("tone.m4a")
		try FileManager.default.createDirectory(at: library.root, withIntermediateDirectories: true)
		let make = Process()
		make.executableURL = ffmpeg
		make.arguments = ["-y", "-v", "error", "-f", "lavfi", "-i", "sine=frequency=440:duration=1", "-c:a", "aac", source.path]
		try make.run()
		make.waitUntilExit()
		XCTAssertEqual(make.terminationStatus, 0)

		let projection = projection()
		var settings = LibrarySettings(root: treeRoot)
		settings.format = .mp3320
		await projection.sync(sources: [.init(track: makeTrack(id: 5), file: source, isAtmos: false)], settings: settings, root: treeRoot, metadata: nil)

		let destination = treeRoot.appendingPathComponent("Solann/Les ogres/03 - Rome.mp3")
		XCTAssertTrue(FileManager.default.fileExists(atPath: destination.path), projection.status.lastError ?? "no error reported")
	}
}
