//
//  LibraryTemplate.swift
//  TidalSwiftLib
//
//  Copyright © 2026 TidalSwift Contributors. All rights reserved.
//

import Foundation

/// What a library path template may say about a track.
///
/// Every field belongs to the track itself and never to the list it was reached from, so one
/// song resolves to one path whether it came from an album, a playlist, a radio or the Tracks
/// screen. That is what lets the library recognise a song it already holds.
public nonisolated struct TrackFields: Equatable, Sendable, Codable {
	public var artist: String
	public var albumArtist: String
	public var album: String
	public var year: String
	public var disc: Int
	public var track: Int
	public var title: String
	public var id: Int

	public init(artist: String, albumArtist: String, album: String, year: String, disc: Int, track: Int, title: String, id: Int) {
		self.artist = artist
		self.albumArtist = albumArtist
		self.album = album
		self.year = year
		self.disc = disc
		self.track = track
		self.title = title
		self.id = id
	}
}

/// A folder and file name pattern such as `{artist}/{album}/{track} - {title}`.
///
/// `/` separates folders and is the only thing that does; a `/` inside a value (AC/DC) becomes
/// part of the name, never a folder. The file extension is added by the caller.
public nonisolated struct LibraryTemplate: Equatable, Sendable {
	public static let defaultText = "{artist}/{album}/{track} - {title}"

	/// The tokens a template may use, with what each stands for.
	public static let tokens: [(name: String, summary: String)] = [
		("artist", "Track artists, joined with commas"),
		("albumArtist", "Album artist, or the track artist when the album has none"),
		("album", "Album title"),
		("year", "Release year"),
		("disc", "Disc number"),
		("track", "Track number, two digits (or {track:3} for three)"),
		("title", "Track title, with its version in brackets"),
		("id", "TIDAL track id")
	]

	public let text: String

	public init(_ text: String) {
		self.text = text
	}

	public enum Problem: Error, Equatable, LocalizedError {
		case empty
		case unknownToken(String)
		case unbalancedBrace
		case noTitle
		case emptyFolder
		case notRelative

		public var errorDescription: String? {
			switch self {
			case .empty: "The template is empty."
			case .unknownToken(let name): "{\(name)} is not a known token."
			case .unbalancedBrace: "A { or } is missing its partner."
			case .noTitle: "Include {title} or {id} so every song gets its own file name."
			case .emptyFolder: "A folder name between slashes is empty."
			case .notRelative: "The template must not start with a slash."
			}
		}
	}

	/// The first thing wrong with the template, or nil when it can be used.
	public var problem: Problem? {
		let trimmed = text.trimmingCharacters(in: .whitespaces)
		guard !trimmed.isEmpty else { return .empty }
		guard !trimmed.hasPrefix("/") else { return .notRelative }
		var names: [String] = []
		var depth = 0
		var current = ""
		for character in trimmed {
			if character == "{" {
				if depth > 0 { return .unbalancedBrace }
				depth = 1
				current = ""
			} else if character == "}" {
				if depth == 0 { return .unbalancedBrace }
				depth = 0
				names.append(current)
			} else if depth > 0 {
				current.append(character)
			}
		}
		if depth != 0 { return .unbalancedBrace }
		for raw in names {
			let name = raw.split(separator: ":", maxSplits: 1).first.map(String.init) ?? raw
			if !Self.tokens.contains(where: { $0.name == name }) { return .unknownToken(name) }
		}
		let tokenNames = names.map { $0.split(separator: ":", maxSplits: 1).first.map(String.init) ?? $0 }
		if !tokenNames.contains("title") && !tokenNames.contains("id") { return .noTitle }
		if trimmed.split(separator: "/", omittingEmptySubsequences: false).contains(where: { $0.trimmingCharacters(in: .whitespaces).isEmpty }) {
			return .emptyFolder
		}
		return nil
	}

	/// The relative path for a track, folders and file name with `fileExtension` appended.
	/// Falls back to the default template when this one is unusable.
	public func relativePath(for fields: TrackFields, fileExtension: String) -> String {
		let template = problem == nil ? text : Self.defaultText
		var components = template
			.split(separator: "/", omittingEmptySubsequences: true)
			.map { Self.sanitized(Self.withoutEmptyBrackets(Self.substituted(String($0), fields: fields))) }
			.filter { !$0.isEmpty }
		if components.isEmpty {
			components = [String(fields.id)]
		}
		let fileName = components.removeLast()
		return (components + [Self.truncated(fileName, reserving: fileExtension.count + 1) + "." + fileExtension])
			.joined(separator: "/")
	}

	/// The path to show as an example, so a template can be checked before it moves files.
	public func preview(for fields: TrackFields, fileExtension: String) -> String {
		relativePath(for: fields, fileExtension: fileExtension)
	}

	/// A token that had nothing to say (no year) leaves its brackets behind: "Album ()".
	private static func withoutEmptyBrackets(_ name: String) -> String {
		var result = name
		for pair in ["()", "[]", "( )", "[ ]"] {
			result = result.replacingOccurrences(of: pair, with: "")
		}
		return result
	}

	private static func substituted(_ component: String, fields: TrackFields) -> String {
		var result = ""
		var token = ""
		var inToken = false
		for character in component {
			if character == "{" {
				inToken = true
				token = ""
			} else if character == "}" && inToken {
				inToken = false
				result += value(of: token, fields: fields)
			} else if inToken {
				token.append(character)
			} else {
				result.append(character)
			}
		}
		return result
	}

	private static func value(of token: String, fields: TrackFields) -> String {
		let parts = token.split(separator: ":", maxSplits: 1).map(String.init)
		let name = parts.first ?? token
		let width = parts.count > 1 ? Int(parts[1]) : nil
		switch name {
		case "artist": return fields.artist
		case "albumArtist": return fields.albumArtist.isEmpty ? fields.artist : fields.albumArtist
		case "album": return fields.album
		case "year": return fields.year
		case "disc": return padded(fields.disc, width: width ?? 1)
		case "track": return padded(fields.track, width: width ?? 2)
		case "title": return fields.title
		case "id": return String(fields.id)
		default: return ""
		}
	}

	private static func padded(_ number: Int, width: Int) -> String {
		let text = String(max(number, 0))
		return String(repeating: "0", count: max(0, width - text.count)) + text
	}

	/// Makes one name safe for any common file system and for a path built from untrusted data:
	/// no separators, no control characters, no leading dot, no trailing dot or space.
	static func sanitized(_ name: String) -> String {
		var cleaned = name
			.replacingOccurrences(of: "/", with: "-")
			.replacingOccurrences(of: "\\", with: "-")
			.replacingOccurrences(of: ":", with: " -")
			.replacingOccurrences(of: "\"", with: "'")
			.replacingOccurrences(of: "*", with: "")
			.replacingOccurrences(of: "?", with: "")
			.replacingOccurrences(of: "<", with: "")
			.replacingOccurrences(of: ">", with: "")
			.replacingOccurrences(of: "|", with: "-")
		cleaned = cleaned.components(separatedBy: .controlCharacters).joined()
		while cleaned.contains("  ") {
			cleaned = cleaned.replacingOccurrences(of: "  ", with: " ")
		}
		cleaned = String(cleaned.drop(while: { $0 == "." || $0 == " " }))
		while let last = cleaned.last, last == "." || last == " " || last == "-" {
			cleaned.removeLast()
		}
		return truncated(cleaned, reserving: 0)
	}

	/// File systems cap a name at 255 bytes; this keeps well under it and leaves room for the
	/// extension and a collision suffix.
	private static func truncated(_ name: String, reserving extra: Int) -> String {
		let limit = 200 - extra
		guard name.utf8.count > limit else { return name }
		var result = name
		while result.utf8.count > limit {
			result.removeLast()
		}
		return result.trimmingCharacters(in: .whitespaces)
	}
}
