//
//  ListenBrainz.swift
//  TidalSwiftLib
//

import Foundation

/// One play, as ListenBrainz wants it. `listenedAt` is when the play started, in UTC seconds.
public struct Listen: Codable, Equatable {
	public let artistName: String
	public let trackName: String
	/// Every credited artist, when the track has more than one.
	public let artistNames: [String]
	public let releaseName: String?
	public let durationSeconds: Int?
	public let isrc: String?
	public let originURL: String?
	public let listenedAt: Int

	public init(
		artistName: String,
		trackName: String,
		artistNames: [String] = [],
		releaseName: String? = nil,
		durationSeconds: Int? = nil,
		isrc: String? = nil,
		originURL: String? = nil,
		listenedAt: Int
	) {
		self.artistName = artistName
		self.trackName = trackName
		self.artistNames = artistNames
		self.releaseName = releaseName
		self.durationSeconds = durationSeconds
		self.isrc = isrc
		self.originURL = originURL
		self.listenedAt = listenedAt
	}
}

public enum ListenBrainzError: Error, Equatable {
	case http(statusCode: Int, message: String?)
	case invalidResponse
	case invalidServerURL

	/// The token is not accepted, so the user has to enter a new one.
	public var invalidatesToken: Bool {
		guard case .http(let statusCode, _) = self else { return false }
		return statusCode == 401
	}

	/// A failure that says nothing about the data sent, so the same call may succeed later.
	public var isTransient: Bool {
		switch self {
		case .http(let statusCode, _):
			return statusCode == 429 || statusCode >= 500
		case .invalidResponse:
			return true
		case .invalidServerURL:
			return false
		}
	}
}

extension ListenBrainzError: LocalizedError {
	public var errorDescription: String? {
		switch self {
		case .http(let statusCode, let message):
			return message ?? "The server answered with HTTP \(statusCode)."
		case .invalidResponse:
			return "The server sent an answer this app could not read."
		case .invalidServerURL:
			return "The server address is not a valid http or https URL."
		}
	}
}

/// The ListenBrainz calls scrobbling needs. The base URL is configurable because other servers
/// speak the same API, a self-hosted ListenBrainz among them.
public struct ListenBrainzClient {
	public static let officialServer = "https://api.listenbrainz.org"
	/// ListenBrainz accepts at most this many listens in one import request.
	public static let maximumListensPerRequest = 1000
	static let clientName = "TidalSwift"

	private let baseURL: URL
	private let token: String
	private let urlSession: URLSession

	/// Fails for an address that is not an http or https URL. A trailing slash is ignored, and so
	/// is a trailing `/1`: every call adds it, but a server's own docs often show the address with it.
	public init(server: String, token: String, urlSession: URLSession = .shared) throws {
		var trimmed = server.trimmingCharacters(in: .whitespacesAndNewlines)
		while trimmed.hasSuffix("/") { trimmed.removeLast() }
		if trimmed.hasSuffix("/1") { trimmed.removeLast(2) }
		guard let url = URL(string: trimmed.isEmpty ? Self.officialServer : trimmed),
			  let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
			  url.host != nil else {
			throw ListenBrainzError.invalidServerURL
		}
		self.baseURL = url
		self.token = token.trimmingCharacters(in: .whitespacesAndNewlines)
		self.urlSession = urlSession
	}

	/// The user the token belongs to. Throws a 401 for a token the server does not know.
	public func validateToken() async throws -> String {
		let json = try await call(path: "1/validate-token", body: nil)
		guard json["valid"] as? Bool == true, let name = json["user_name"] as? String else {
			throw ListenBrainzError.http(statusCode: 401, message: json["message"] as? String ?? "The token is not valid.")
		}
		return name
	}

	/// The "now playing" line. It is never stored as a listen.
	public func submitPlayingNow(_ listen: Listen) async throws {
		_ = try await call(path: "1/submit-listens", body: Self.body(type: "playing_now", listens: [listen]))
	}

	/// Submits finished plays. A single play is sent as `single`, several as `import`.
	public func submit(_ listens: [Listen]) async throws {
		guard !listens.isEmpty else { return }
		precondition(listens.count <= Self.maximumListensPerRequest, "ListenBrainz takes 1000 listens per call")
		let type = listens.count == 1 ? "single" : "import"
		_ = try await call(path: "1/submit-listens", body: Self.body(type: type, listens: listens))
	}

	static func body(type: String, listens: [Listen]) -> [String: Any] {
		let payload: [[String: Any]] = listens.map { listen in
			var additionalInfo: [String: Any] = [
				"media_player": clientName,
				"submission_client": clientName,
				"music_service": "tidal.com"
			]
			if listen.artistNames.count > 1 { additionalInfo["artist_names"] = listen.artistNames }
			if let duration = listen.durationSeconds, duration > 0 { additionalInfo["duration_ms"] = duration * 1000 }
			if let isrc = listen.isrc, !isrc.isEmpty { additionalInfo["isrc"] = isrc }
			if let originURL = listen.originURL { additionalInfo["origin_url"] = originURL }

			var metadata: [String: Any] = [
				"artist_name": listen.artistName,
				"track_name": listen.trackName,
				"additional_info": additionalInfo
			]
			if let release = listen.releaseName, !release.isEmpty { metadata["release_name"] = release }

			var entry: [String: Any] = ["track_metadata": metadata]
			// A now-playing payload must not carry a timestamp.
			if type != "playing_now" { entry["listened_at"] = listen.listenedAt }
			return entry
		}
		return ["listen_type": type, "payload": payload]
	}

	// MARK: Transport

	private func call(path: String, body: [String: Any]?) async throws -> [String: Any] {
		var request = URLRequest(url: baseURL.appendingPathComponent(path))
		request.setValue("Token \(token)", forHTTPHeaderField: "Authorization")
		request.timeoutInterval = 20
		if let body {
			request.httpMethod = "POST"
			request.setValue("application/json", forHTTPHeaderField: "Content-Type")
			request.httpBody = try JSONSerialization.data(withJSONObject: body)
		}

		let (data, response) = try await urlSession.data(for: request)
		let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
		if let statusCode = (response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(statusCode) {
			throw ListenBrainzError.http(statusCode: statusCode, message: json?["error"] as? String ?? json?["message"] as? String)
		}
		guard let json else { throw ListenBrainzError.invalidResponse }
		return json
	}
}
