//
//  LibrarySettings.swift
//  TidalSwiftLib
//
//  Copyright © 2026 TidalSwift Contributors. All rights reserved.
//

import Foundation

/// The file format of the organised library.
///
/// TIDAL serves AAC (Low, Medium) and FLAC inside MP4 (High, Max), plus E-AC-3 for Atmos, and
/// never MP3. `original` keeps whatever was served. The rest are converted from the stored
/// file; a lossy source converted again loses quality twice, which the settings screen says.
public nonisolated enum LibraryFormat: String, CaseIterable, Sendable, Codable {
	case original
	case flac
	case alac
	case aac256
	case mp3V0
	case mp3320
	case opus160

	public var title: String {
		switch self {
		case .original: "Original (as TIDAL serves it)"
		case .flac: "FLAC"
		case .alac: "Apple Lossless (ALAC)"
		case .aac256: "AAC 256 kbps"
		case .mp3V0: "MP3 VBR V0 (about 245 kbps)"
		case .mp3320: "MP3 320 kbps"
		case .opus160: "Opus 160 kbps"
		}
	}

	/// The extension a converted file gets; nil for `original`, which keeps the stored file's.
	public var fileExtension: String? {
		switch self {
		case .original: nil
		case .flac: "flac"
		case .alac, .aac256: "m4a"
		case .mp3V0, .mp3320: "mp3"
		case .opus160: "opus"
		}
	}

	/// Whether macOS alone cannot write it.
	public var needsFFmpeg: Bool {
		switch self {
		case .mp3V0, .mp3320, .opus160: true
		default: false
		}
	}

	public var isLossy: Bool {
		switch self {
		case .aac256, .mp3V0, .mp3320, .opus160: true
		default: false
		}
	}
}

/// Finds ffmpeg, which MP3 and Opus need. A GUI app does not inherit the shell's PATH, so the
/// usual install locations are tried as well as a path the user chose.
public nonisolated enum LibraryToolchain {
	public static func ffmpegURL(customPath: String? = nil) -> URL? {
		var candidates: [String] = []
		if let customPath, !customPath.isEmpty {
			candidates.append(customPath)
		}
		candidates += ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg", "/opt/local/bin/ffmpeg", "/usr/bin/ffmpeg"]
		return candidates
			.first { FileManager.default.isExecutableFile(atPath: $0) }
			.map { URL(fileURLWithPath: $0) }
	}
}

/// Where the library lives, how it is laid out and which format it holds. Stored in the
/// offline manager's defaults, so a test with a private suite never reads the real settings.
public nonisolated struct LibrarySettings: Equatable, Sendable {
	static let rootKey = "libraryRootPath"
	static let templateKey = "libraryTemplate"
	static let formatKey = "libraryFormat"
	static let ffmpegKey = "libraryFFmpegPath"

	/// `~/Music/TidalSwift`.
	public static var defaultRoot: URL {
		let music = FileManager.default.urls(for: .musicDirectory, in: .userDomainMask).first
			?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Music")
		return music.appendingPathComponent("TidalSwift")
	}

	public var root: URL
	public var template: LibraryTemplate
	public var format: LibraryFormat
	public var ffmpegPath: String?

	public init(root: URL = LibrarySettings.defaultRoot, template: LibraryTemplate = LibraryTemplate(LibraryTemplate.defaultText), format: LibraryFormat = .original, ffmpegPath: String? = nil) {
		self.root = root
		self.template = template
		self.format = format
		self.ffmpegPath = ffmpegPath
	}

	public static func load(from defaults: UserDefaults) -> LibrarySettings {
		var settings = LibrarySettings()
		if let path = defaults.string(forKey: rootKey), !path.isEmpty {
			settings.root = URL(fileURLWithPath: path, isDirectory: true)
		}
		if let text = defaults.string(forKey: templateKey), !text.isEmpty {
			settings.template = LibraryTemplate(text)
		}
		if let raw = defaults.string(forKey: formatKey), let format = LibraryFormat(rawValue: raw) {
			settings.format = format
		}
		settings.ffmpegPath = defaults.string(forKey: ffmpegKey)
		return settings
	}

	public func save(to defaults: UserDefaults) {
		defaults.set(root.path, forKey: Self.rootKey)
		defaults.set(template.text, forKey: Self.templateKey)
		defaults.set(format.rawValue, forKey: Self.formatKey)
		if let ffmpegPath, !ffmpegPath.isEmpty {
			defaults.set(ffmpegPath, forKey: Self.ffmpegKey)
		} else {
			defaults.removeObject(forKey: Self.ffmpegKey)
		}
	}

	/// The path the format can actually be written with: `original` when ffmpeg is needed and
	/// missing, so a library never silently stops filling.
	public var effectiveFormat: LibraryFormat {
		if format.needsFFmpeg, LibraryToolchain.ffmpegURL(customPath: ffmpegPath) == nil {
			return .original
		}
		return format
	}
}
