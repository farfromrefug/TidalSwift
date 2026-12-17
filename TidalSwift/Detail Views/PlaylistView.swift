//
//  PlaylistView.swift
//  SwiftUI Player
//
//  Created by Melvin Gundlach on 02.08.19.
//  Copyright © 2019 Melvin Gundlach. All rights reserved.
//

import SwiftUI
import TidalSwiftLib

struct PlaylistView: View {
	let session: Session
	let player: Player

	@Environment(ViewState.self) var viewState
	@State var isFavorite: Bool? = nil
	@State var isOffline: Bool = false

	var isUserPlaylist: Bool {
		viewState.stack.last?.playlist?.creator.id == session.userId
	}

	var body: some View {
		ScrollView {
			VStack(alignment: .leading) {
				// The header needs only the playlist. It used to wait for a cover URL as well, so a
				// playlist the home feed delivers without artwork opened as a blank page.
				if let playlist = viewState.stack.last?.playlist {
					header(playlist)
					if let tracks = viewState.stack.last?.tracks {
						actionRow(playlist, tracks: tracks)
						TrackList(wrappedTracks: tracks.wrapped(), showCover: true, showAlbumTrackNumber: false,
								  showArtist: true, showAlbum: true, playlist: isUserPlaylist ? playlist : nil,
								  session: session, player: player,
								  source: QueueSource(type: .playlist, title: playlist.title, id: playlist.uuid))
					} else if viewState.stack.last?.loadingState == .error {
						ContentUnavailableView {
							Label("Couldn't Load Playlist", systemImage: "wifi.exclamationmark")
						} description: {
							Text("Check your internet connection, then try again.")
						} actions: {
							Button("Try Again") { viewState.reloadCurrentView() }
						}
						.frame(maxWidth: .infinity, minHeight: 240)
					} else {
						FullscreenLoadingSpinner(.loading)
							.frame(maxWidth: .infinity, minHeight: 240)
					}
				}

				Spacer(minLength: 0)
			}
		}
		.task(id: viewState.stack.last?.playlist?.uuid) {
			guard let playlist = viewState.stack.last?.playlist else { return }
			isFavorite = viewState.cache.favoritedPlaylistUuids?.contains(playlist.uuid)
			isOffline = await playlist.isOffline(session: session)
		}
		.onReceive(NotificationCenter.default.publisher(for: .favoritePlaylistChanged)) { _ in
			guard let playlist = viewState.stack.last?.playlist else { return }
			isFavorite = viewState.cache.favoritedPlaylistUuids?.contains(playlist.uuid)
		}
		.onReceive(NotificationCenter.default.publisher(for: .offlineChanged)) { _ in
			guard let playlist = viewState.stack.last?.playlist else { return }
			Task { isOffline = await playlist.isOffline(session: session) }
		}
	}
}

extension PlaylistView {
	@ViewBuilder
	private func cover(_ playlist: Playlist) -> some View {
		if let imageUrlSmall = playlist.imageUrl(session: session, resolution: 320) {
			let image = ArtworkImage(url: imageUrlSmall, size: 100)
			#if canImport(AppKit)
			if let imageUrlBig = playlist.imageUrl(session: session, resolution: 750) {
				Button {
					let controller = ImageWindowController(
						imageUrl: imageUrlBig,
						title: playlist.title
					)
					controller.window?.title = playlist.title
					controller.showWindow(nil)
				} label: {
					image
						.help("Show image in new window")
				}
				.buttonStyle(.plain)
				.accessibilityLabel("Show image in new window")
			} else {
				image
			}
			#else
			image
				.accessibilityHidden(true)
			#endif
		} else {
			// Editorial and generated playlists often ship no cover of their own; TIDAL draws
			// the first four album covers instead.
			PlaylistMosaicImage(playlistId: playlist.uuid, session: session, size: 100)
				.cornerRadius(CORNERRADIUS)
				.shadow(radius: SHADOWRADIUS, y: SHADOWY)
				.accessibilityHidden(true)
		}
	}

	private func header(_ playlist: Playlist) -> some View {
		HStack(alignment: .top, spacing: 16) {
			cover(playlist)

			VStack(alignment: .leading, spacing: 4) {
				HStack {
					Text(playlist.title)
						.font(.title)
						.lineLimit(2)
					Button {
						toggleFavorite(playlist)
					} label: {
						Image(systemName: isFavorite == true ? "heart.fill" : "heart")
							.accessibilityLabel("Favorite")
							.accessibilityAddTraits(isFavorite == true ? .isSelected : [])
					}
					.buttonStyle(.plain)
					ShareLink(item: playlist.url, preview: SharePreview(playlist.title)) {
						Image(systemName: "square.and.arrow.up")
							.accessibilityLabel("Share")
							.help("Share")
					}
					.buttonStyle(.plain)
				}
				if let description = playlist.description, !description.isEmpty {
					Text(description)
						.lineLimit(2)
						.foregroundColor(.secondary)
				}
				if let creator = playlist.creator.name, !creator.isEmpty {
					Text(creator)
				}
				Text(summary(of: playlist))
					.foregroundColor(.secondary)
				if playlist.created > .distantPast {
					Text("Created \(DateFormatter.dateOnly.string(from: playlist.created)) · Updated \(DateFormatter.dateOnly.string(from: playlist.lastUpdated))")
						.font(.caption)
						.foregroundColor(.secondary)
						.lineLimit(1)
				}
			}
			Spacer(minLength: 0)
		}
		.padding(EdgeInsets(top: 10, leading: 20, bottom: 6, trailing: 20))
	}

	/// "48 tracks · 3 hr 12 min", dropping what the playlist did not report.
	private func summary(of playlist: Playlist) -> String {
		var parts: [String] = []
		if playlist.numberOfTracks > 0 {
			parts.append("\(playlist.numberOfTracks) \(playlist.numberOfTracks == 1 ? "track" : "tracks")")
		}
		if playlist.duration > 0 {
			parts.append(secondsToHoursMinutesSecondsString(seconds: playlist.duration))
		}
		return parts.joined(separator: " · ")
	}

	private func actionRow(_ playlist: Playlist, tracks: [Track]) -> some View {
		HStack(spacing: 10) {
			PlayShuffleHeader(onPlay: { play(playlist, tracks: tracks, shuffled: false) },
							  onShuffle: { play(playlist, tracks: tracks, shuffled: true) })
				.disabled(tracks.isEmpty)

			ItemDownloadMenu(
				isOffline: isOffline,
				onToggleOffline: { toggleOffline(playlist) },
				onDownloadMissing: {
					session.helpers.offline.syncPlaylist(playlist)
				},
				onSaveFiles: {
					Task { _ = await session.helpers.download.download(playlist: playlist) }
				}
			)
			Spacer(minLength: 0)
		}
		.padding(.horizontal, 20)
		.padding(.bottom, 8)
	}

	private func play(_ playlist: Playlist, tracks: [Track], shuffled: Bool) {
		guard !tracks.isEmpty else { return }
		player.playbackInfo.shuffle = shuffled
		player.add(tracks: tracks, .now, source: QueueSource(type: .playlist, title: playlist.title, id: playlist.uuid))
	}

	private func toggleFavorite(_ playlist: Playlist) {
		Task {
			if isFavorite == true {
				if await session.favorites?.removePlaylist(playlistId: playlist.uuid) == true {
					isFavorite = false
					viewState.cache.favoritedPlaylistUuids?.remove(playlist.uuid)
					NotificationCenter.default.post(name: .favoritePlaylistChanged, object: nil)
					viewState.refreshCurrentView()
				}
			} else {
				if await session.favorites?.addPlaylist(playlistId: playlist.uuid) == true {
					isFavorite = true
					viewState.cache.favoritedPlaylistUuids?.insert(playlist.uuid)
					NotificationCenter.default.post(name: .favoritePlaylistChanged, object: nil)
					viewState.refreshCurrentView()
				}
			}
		}
	}

	private func toggleOffline(_ playlist: Playlist) {
		Task {
			if isOffline {
				await playlist.removeOffline(session: session)
			} else {
				await playlist.addOffline(session: session)
			}
			viewState.refreshCurrentView()
			NotificationCenter.default.post(name: .offlineChanged, object: nil)
		}
	}
}
