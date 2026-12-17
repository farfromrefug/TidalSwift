//
//  ListenBrainzTests.swift
//  TidalSwiftLibTests
//

import Foundation
import XCTest
@testable import TidalSwiftLib

/// Answers every ListenBrainz request from a script and records what was sent, so the client is
/// exercised end to end without the network or an account.
final class ListenBrainzStubURLProtocol: URLProtocol {
	nonisolated(unsafe) static var statusCode = 200
	nonisolated(unsafe) static var body = "{}"
	nonisolated(unsafe) static var requests: [URLRequest] = []
	nonisolated(unsafe) static var bodies: [Data] = []

	static func reset(statusCode: Int = 200, body: String = "{}") {
		self.statusCode = statusCode
		self.body = body
		requests = []
		bodies = []
	}

	override class func canInit(with request: URLRequest) -> Bool { true }

	override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

	override func startLoading() {
		guard let url = request.url,
			  let response = HTTPURLResponse(url: url, statusCode: Self.statusCode, httpVersion: "HTTP/1.1", headerFields: nil) else {
			client?.urlProtocol(self, didFailWithError: URLError(.badURL))
			return
		}
		Self.requests.append(request)
		Self.bodies.append(Self.sentBody(of: request))
		client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
		client?.urlProtocol(self, didLoad: Data(Self.body.utf8))
		client?.urlProtocolDidFinishLoading(self)
	}

	override func stopLoading() {}

	/// The URL loading system moves `httpBody` into a stream before the protocol sees it.
	private static func sentBody(of request: URLRequest) -> Data {
		if let body = request.httpBody { return body }
		guard let stream = request.httpBodyStream else { return Data() }
		stream.open()
		defer { stream.close() }
		var data = Data()
		var buffer = [UInt8](repeating: 0, count: 4096)
		while stream.hasBytesAvailable {
			let count = stream.read(&buffer, maxLength: buffer.count)
			if count <= 0 { break }
			data.append(buffer, count: count)
		}
		return data
	}
}

@MainActor
final class ListenBrainzTests: XCTestCase {
	private func makeClient(server: String = "https://lb.example") throws -> ListenBrainzClient {
		let configuration = URLSessionConfiguration.ephemeral
		configuration.protocolClasses = [ListenBrainzStubURLProtocol.self]
		ListenBrainzStubURLProtocol.reset()
		return try ListenBrainzClient(server: server, token: " tok-123 ", urlSession: URLSession(configuration: configuration))
	}

	private func sentJSON() throws -> [String: Any] {
		let data = try XCTUnwrap(ListenBrainzStubURLProtocol.bodies.first)
		return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
	}

	private let sample = Listen(
		artistName: "Daft Punk",
		trackName: "One More Time",
		releaseName: "Discovery",
		durationSeconds: 320,
		isrc: "GBDUW0000059",
		originURL: "https://tidal.com/track/1",
		listenedAt: 1_700_000_000
	)

	func testValidateTokenSendsTheTokenAndReadsTheUser() async throws {
		let client = try makeClient()
		ListenBrainzStubURLProtocol.body = #"{"code":200,"message":"Token valid.","valid":true,"user_name":"rj"}"#

		let user = try await client.validateToken()

		XCTAssertEqual(user, "rj")
		let request = try XCTUnwrap(ListenBrainzStubURLProtocol.requests.first)
		XCTAssertEqual(request.url?.absoluteString, "https://lb.example/1/validate-token")
		XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Token tok-123")
	}

	func testAnInvalidTokenAnswersOKWithValidFalseAndStillFails() async throws {
		let client = try makeClient()
		ListenBrainzStubURLProtocol.body = #"{"code":200,"message":"Token invalid.","valid":false}"#

		do {
			_ = try await client.validateToken()
			XCTFail("an invalid token must throw")
		} catch let error as ListenBrainzError {
			XCTAssertTrue(error.invalidatesToken)
		}
	}

	func testASingleListenIsSentWithItsMetadataAndTimestamp() async throws {
		let client = try makeClient()
		ListenBrainzStubURLProtocol.body = #"{"status":"ok"}"#

		try await client.submit([sample])

		let json = try sentJSON()
		XCTAssertEqual(json["listen_type"] as? String, "single")
		let entry = try XCTUnwrap((json["payload"] as? [[String: Any]])?.first)
		XCTAssertEqual(entry["listened_at"] as? Int, 1_700_000_000)
		let metadata = try XCTUnwrap(entry["track_metadata"] as? [String: Any])
		XCTAssertEqual(metadata["artist_name"] as? String, "Daft Punk")
		XCTAssertEqual(metadata["track_name"] as? String, "One More Time")
		XCTAssertEqual(metadata["release_name"] as? String, "Discovery")
		let info = try XCTUnwrap(metadata["additional_info"] as? [String: Any])
		XCTAssertEqual(info["duration_ms"] as? Int, 320_000)
		XCTAssertEqual(info["isrc"] as? String, "GBDUW0000059")
		XCTAssertEqual(info["music_service"] as? String, "tidal.com")
		XCTAssertEqual(info["submission_client"] as? String, "TidalSwift")
		XCTAssertNil(info["artist_names"], "a single artist adds nothing beyond artist_name")
	}

	func testSeveralListensAreAnImportAndKeepEveryArtist() async throws {
		let client = try makeClient()
		let duet = Listen(artistName: "A, B", trackName: "t", artistNames: ["A", "B"], listenedAt: 5)

		try await client.submit([sample, duet])

		let json = try sentJSON()
		XCTAssertEqual(json["listen_type"] as? String, "import")
		let payload = try XCTUnwrap(json["payload"] as? [[String: Any]])
		XCTAssertEqual(payload.count, 2)
		let info = try XCTUnwrap((payload[1]["track_metadata"] as? [String: Any])?["additional_info"] as? [String: Any])
		XCTAssertEqual(info["artist_names"] as? [String], ["A", "B"])
	}

	func testPlayingNowCarriesNoTimestamp() async throws {
		let client = try makeClient()

		try await client.submitPlayingNow(sample)

		let json = try sentJSON()
		XCTAssertEqual(json["listen_type"] as? String, "playing_now")
		let entry = try XCTUnwrap((json["payload"] as? [[String: Any]])?.first)
		XCTAssertNil(entry["listened_at"])
	}

	func testErrorStatusesAreClassified() async throws {
		let client = try makeClient()
		ListenBrainzStubURLProtocol.statusCode = 401
		ListenBrainzStubURLProtocol.body = #"{"code":401,"error":"Invalid authorization token."}"#

		do {
			try await client.submit([sample])
			XCTFail("a rejected token must throw")
		} catch let error as ListenBrainzError {
			XCTAssertEqual(error, .http(statusCode: 401, message: "Invalid authorization token."))
			XCTAssertTrue(error.invalidatesToken)
			XCTAssertFalse(error.isTransient)
		}

		XCTAssertTrue(ListenBrainzError.http(statusCode: 429, message: nil).isTransient)
		XCTAssertTrue(ListenBrainzError.http(statusCode: 503, message: nil).isTransient)
		XCTAssertFalse(ListenBrainzError.http(statusCode: 400, message: nil).isTransient)
	}

	func testAServerAddressWithItsVersionSegmentOrSlashStillReachesTheRightPath() async throws {
		for address in [
			"https://lb.example/apis/listenbrainz",
			"https://lb.example/apis/listenbrainz/",
			"https://lb.example/apis/listenbrainz/1",
			"https://lb.example/apis/listenbrainz/1/"
		] {
			let client = try makeClient(server: address)
			ListenBrainzStubURLProtocol.body = #"{"valid":true,"user_name":"rj"}"#
			_ = try await client.validateToken()
			XCTAssertEqual(
				ListenBrainzStubURLProtocol.requests.first?.url?.absoluteString,
				"https://lb.example/apis/listenbrainz/1/validate-token",
				address
			)
		}
	}

	func testServerAddressIsValidatedAndDefaulted() throws {
		XCTAssertThrowsError(try ListenBrainzClient(server: "not a url", token: "t"))
		XCTAssertThrowsError(try ListenBrainzClient(server: "ftp://lb.example", token: "t"))
		XCTAssertNoThrow(try ListenBrainzClient(server: "", token: "t"))
		XCTAssertNoThrow(try ListenBrainzClient(server: "http://localhost:8100/", token: "t"))
	}
}
