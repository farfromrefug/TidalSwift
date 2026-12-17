//
//  Scrobbler.swift
//  TidalSwift
//
//  Copyright © 2026 TidalSwift Contributors. All rights reserved.
//

import AppKit
import TidalSwiftLib

/// Sends what plays to ListenBrainz: the "now playing" line when a track starts, and a listen once
/// it has been listened to long enough (`PlayTracker`). The player feeds it a tick a second.
///
/// The user pastes the token from their ListenBrainz profile, so the app holds no credential of
/// its own. The server address defaults to listenbrainz.org and can point at a self-hosted server
/// that speaks the same API. The token lives in the Keychain; plays that could not be sent wait in
/// `UserDefaults` and go out with the next successful call.
@Observable
final class Scrobbler {
	static let shared = Scrobbler()

	enum Phase: Equatable {
		case idle
		/// The token is being checked.
		case working
	}

	private(set) var phase: Phase = .idle
	/// The ListenBrainz user listens go to, nil while not connected.
	private(set) var username: String?
	private(set) var pendingCount = 0
	/// What went wrong last, shown under the Connect row until the next attempt.
	private(set) var errorMessage: String?
	/// Shown again in Settings after a disconnect.
	private(set) var server: String

	private static let serverDefaultsKey = "listenBrainzServer"
	private static let usernameDefaultsKey = "listenBrainzUsername"
	private static let pendingDefaultsKey = "listenBrainzPendingListens"
	private static let tokenAccount = "listenbrainz.token"
	private static let pendingLimit = 1000

	@ObservationIgnored private var token: String?
	@ObservationIgnored private var pending: [Listen]
	@ObservationIgnored private var isFlushing = false

	/// The play being followed. Nil while nothing plays or scrobbling is off.
	@ObservationIgnored private var current: Play?

	private struct Play {
		let trackId: Int
		var tracker: PlayTracker
		var startedAt: Int
		var nowPlayingSent = false
	}

	private init() {
		let defaults = UserDefaults.standard
		server = defaults.string(forKey: Self.serverDefaultsKey) ?? ListenBrainzClient.officialServer
		token = KeychainStore.string(for: Self.tokenAccount)
		username = token == nil ? nil : defaults.string(forKey: Self.usernameDefaultsKey)
		if let data = defaults.data(forKey: Self.pendingDefaultsKey),
		   let decoded = try? JSONDecoder().decode([Listen].self, from: data) {
			pending = decoded
		} else {
			pending = []
		}
		pendingCount = pending.count
		flush()
	}

	var isConnected: Bool { token != nil }

	/// Whether plays are being followed right now.
	private var isActive: Bool { isConnected && AppPreferences.scrobbleEnabled }

	private var client: ListenBrainzClient? {
		guard let token else { return nil }
		return try? ListenBrainzClient(server: server, token: token)
	}

	// MARK: Connecting

	/// Checks the token with the server and keeps it when the server knows it.
	func connect(server: String, token: String) async {
		let server = server.trimmingCharacters(in: .whitespacesAndNewlines)
		let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !token.isEmpty else {
			errorMessage = "Paste the user token from your ListenBrainz profile."
			return
		}
		errorMessage = nil
		phase = .working
		defer { phase = .idle }
		do {
			let client = try ListenBrainzClient(server: server, token: token)
			let name = try await client.validateToken()
			self.server = server.isEmpty ? ListenBrainzClient.officialServer : server
			self.token = token
			username = name
			UserDefaults.standard.set(self.server, forKey: Self.serverDefaultsKey)
			UserDefaults.standard.set(name, forKey: Self.usernameDefaultsKey)
			KeychainStore.set(token, for: Self.tokenAccount)
			flush()
		} catch {
			errorMessage = Self.message(for: error)
		}
	}

	/// Forgets the account and the plays still waiting to be sent.
	func disconnect() {
		forgetToken()
		pending = []
		savePending()
		errorMessage = nil
	}

	private func forgetToken() {
		token = nil
		username = nil
		current = nil
		KeychainStore.set(nil, for: Self.tokenAccount)
		UserDefaults.standard.removeObject(forKey: Self.usernameDefaultsKey)
	}

	private static func message(for error: Error) -> String {
		if let error = error as? ListenBrainzError {
			return error.invalidatesToken ? "The server does not accept this token." : error.localizedDescription
		}
		return "Could not reach the server: \(error.localizedDescription)"
	}

	// MARK: Following playback

	/// Called by the player once a second with what it is doing.
	func tick(track: Track?, playing: Bool, position: Double) {
		guard let track, isActive else {
			current = nil
			return
		}
		if current?.trackId != track.id {
			current = Play(
				trackId: track.id,
				tracker: PlayTracker(duration: Double(track.duration)),
				startedAt: Self.now
			)
		}
		guard var play = current else { return }
		let event = play.tracker.observe(position: position, playing: playing)

		switch event {
		case .none:
			break
		case .reachedThreshold:
			enqueue(Self.listen(for: track, startedAt: play.startedAt))
		case .restarted:
			play.startedAt = Self.now - Int(position)
			play.nowPlayingSent = false
		}

		if playing, !play.nowPlayingSent {
			play.nowPlayingSent = true
			sendNowPlaying(Self.listen(for: track, startedAt: play.startedAt))
		}
		current = play
	}

	private static var now: Int { Int(Date.now.timeIntervalSince1970) }

	private static func listen(for track: Track, startedAt: Int) -> Listen {
		var names = track.artists.map(\.name)
		if names.isEmpty, let artist = track.artist?.name {
			names = [artist]
		}
		return Listen(
			artistName: names.joined(separator: ", "),
			trackName: track.title,
			artistNames: names,
			releaseName: track.album.title,
			durationSeconds: track.duration,
			isrc: track.isrc,
			originURL: track.url.absoluteString,
			listenedAt: startedAt
		)
	}

	private func sendNowPlaying(_ listen: Listen) {
		guard let client, !listen.artistName.isEmpty else { return }
		Task {
			do {
				try await client.submitPlayingNow(listen)
			} catch let error as ListenBrainzError where error.invalidatesToken {
				tokenRejected()
			} catch {
				// The line is a convenience; the listen that follows carries the play.
			}
		}
	}

	// MARK: Sending

	private func enqueue(_ listen: Listen) {
		// A listen without an artist or a title would only be refused.
		guard !listen.artistName.isEmpty, !listen.trackName.isEmpty else { return }
		pending.append(listen)
		if pending.count > Self.pendingLimit {
			pending.removeFirst(pending.count - Self.pendingLimit)
		}
		savePending()
		flush()
	}

	/// Sends what is waiting, a batch at a time, and stops at the first failure that a retry
	/// could fix. Whatever was not sent stays queued for the next listen or launch.
	private func flush() {
		guard !isFlushing, !pending.isEmpty, let client else { return }
		isFlushing = true
		Task {
			defer { isFlushing = false }
			while !pending.isEmpty {
				let batch = Array(pending.prefix(ListenBrainzClient.maximumListensPerRequest))
				do {
					try await client.submit(batch)
				} catch let error as ListenBrainzError {
					if error.invalidatesToken {
						tokenRejected()
						return
					}
					guard !error.isTransient else { return }
					// A batch the server refuses outright would block every later play if kept.
					print("[LISTENBRAINZ] dropping \(batch.count) listens: \(error.localizedDescription)")
				} catch {
					return
				}
				pending.removeFirst(min(batch.count, pending.count))
				savePending()
			}
		}
	}

	private func tokenRejected() {
		forgetToken()
		errorMessage = "The server no longer accepts this token. Connect again to keep scrobbling."
	}

	private func savePending() {
		pendingCount = pending.count
		if pending.isEmpty {
			UserDefaults.standard.removeObject(forKey: Self.pendingDefaultsKey)
		} else {
			UserDefaults.standard.set(try? JSONEncoder().encode(pending), forKey: Self.pendingDefaultsKey)
		}
	}
}
