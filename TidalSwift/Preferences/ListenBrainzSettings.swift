//
//  ListenBrainzSettings.swift
//  TidalSwift
//
//  Copyright © 2026 TidalSwift Contributors. All rights reserved.
//

import SwiftUI
import TidalSwiftLib

/// The ListenBrainz rows of Settings ▸ General ▸ Connect: the user token and server before
/// connecting, the account and its switches after.
struct ListenBrainzSettings: View {
	@AppStorage(AppPreferences.scrobbleEnabledKey) private var scrobbleEnabled = true

	@State private var server = ""
	@State private var token = ""

	private let scrobbler = Scrobbler.shared
	private static let profileURL = URL(string: "https://listenbrainz.org/settings/")

	var body: some View {
		VStack(alignment: .leading, spacing: 10) {
			if let username = scrobbler.username {
				connected(as: username)
			} else {
				connectForm
			}

			if let message = scrobbler.errorMessage {
				Text(message)
					.font(.caption)
					.foregroundStyle(.red)
			}
		}
		.onAppear {
			if server.isEmpty {
				server = scrobbler.server
			}
		}
	}

	private func connected(as username: String) -> some View {
		VStack(alignment: .leading, spacing: 10) {
			HStack {
				VStack(alignment: .leading) {
					Text("ListenBrainz")
					Text("Connected as \(username) on \(scrobbler.server).")
						.font(.caption)
						.foregroundStyle(.secondary)
				}
				Spacer()
				Button("Disconnect") {
					scrobbler.disconnect()
				}
			}

			Toggle(isOn: $scrobbleEnabled) {
				VStack(alignment: .leading) {
					Text("Scrobble plays")
					Text("Sends the track you are playing, and counts it once you have listened to half of it or four minutes. Artist, title, album, length and ISRC are sent to the server.")
						.font(.caption)
						.foregroundStyle(.secondary)
				}
			}

			if scrobbler.pendingCount > 0 {
				Text("\(scrobbler.pendingCount) plays are waiting to be sent and go out with the next successful connection.")
					.font(.caption)
					.foregroundStyle(.secondary)
			}
		}
	}

	private var connectForm: some View {
		VStack(alignment: .leading, spacing: 10) {
			VStack(alignment: .leading) {
				Text("ListenBrainz")
				Text("Paste the user token from your ListenBrainz settings. The token stays in your Keychain.")
					.font(.caption)
					.foregroundStyle(.secondary)
				if let url = Self.profileURL {
					Link("Open ListenBrainz settings", destination: url)
						.font(.caption)
				}
			}

			SecureField("User token", text: $token)
			TextField("Server", text: $server, prompt: Text(ListenBrainzClient.officialServer))
			Text("For a self-hosted server use its ListenBrainz address, for Koito https://your-host/apis/listenbrainz.")
				.font(.caption)
				.foregroundStyle(.secondary)

			HStack {
				Spacer()
				Button("Connect") {
					Task { await scrobbler.connect(server: server, token: token) }
				}
				.disabled(
					scrobbler.phase == .working
						|| token.trimmingCharacters(in: .whitespaces).isEmpty
				)
			}
		}
	}
}
