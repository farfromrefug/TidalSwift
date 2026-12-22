//
//  DownloadsView.swift
//  TidalSwift
//
//  Copyright © 2026 TidalSwift Contributors. All rights reserved.
//

import SwiftUI
import AppKit
import TidalSwiftLib

/// Everything that is downloaded, browsable by song, album, artist and playlist, and playable
/// straight from here.
///
/// The lists are built from the songs that are on disk, not from the albums and playlists they
/// were downloaded with: a song fetched through a radio, a playlist or on its own sits beside
/// the ones from an album, because the library knows a song by its id and nothing else. Reading
/// the local library means the screen works with no connection too.
struct DownloadsView: View {
	let session: Session
	let player: Player

	private enum Tab: String, CaseIterable, Identifiable {
		case songs = "Songs"
		case albums = "Albums"
		case artists = "Artists"
		case playlists = "Playlists"

		var id: Self { self }
	}

	private enum SongSort: CaseIterable, Hashable {
		case dateAdded
		case title
		case artist
		case album

		var label: String {
			switch self {
			case .dateAdded: "Date added"
			case .title: "Title"
			case .artist: "Artist"
			case .album: "Album"
			}
		}
	}

	private struct ArtistEntry: Identifiable {
		let artist: Artist
		let trackCount: Int
		let coverTrack: Track
		var id: Int { artist.id }
	}

	@Environment(ViewState.self) private var viewState
	@Environment(DownloadStatus.self) private var downloadStatus
	@Environment(\.layoutMode) private var layoutMode

	@AppStorage("DownloadsTab") private var tabRaw = Tab.songs.rawValue
	@State private var filterText = ""
	@State private var sort: SongSort = .dateAdded
	@State private var artistFilter: Artist?

	@State private var tracks: [Track] = []
	@State private var storedAlbums: [Album] = []
	@State private var playlists: [Playlist] = []
	@State private var pendingCount = 0
	@State private var sizeBytes = 0
	@State private var didLoad = false

	private var offline: Offline {
		session.helpers.offline
	}

	private var tab: Tab {
		get { Tab(rawValue: tabRaw) ?? .songs }
		nonmutating set { tabRaw = newValue.rawValue }
	}

	// MARK: - Derived lists

	private var matchingTracks: [Track] {
		var result = tracks
		if let artistFilter {
			result = result.filter { track in track.artists.contains { $0.id == artistFilter.id } }
		}
		if !filterText.isEmpty {
			result = result.filter {
				$0.title.localizedCaseInsensitiveContains(filterText) ||
					$0.artists.formArtistString().localizedCaseInsensitiveContains(filterText) ||
					$0.album.title.localizedCaseInsensitiveContains(filterText)
			}
		}
		switch sort {
		case .dateAdded:
			return result.sorted { (offline.addedDate(forTrackId: $0.id) ?? .distantPast) > (offline.addedDate(forTrackId: $1.id) ?? .distantPast) }
		case .title:
			return result.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
		case .artist:
			return result.sorted { $0.artists.formArtistString().localizedStandardCompare($1.artists.formArtistString()) == .orderedAscending }
		case .album:
			return result.sorted { ($0.album.title, $0.trackNumber) < ($1.album.title, $1.trackNumber) }
		}
	}

	/// One entry per album that has a song on disk. The stored album, which carries the artists
	/// and the release date, replaces the sparse copy a track brings along when there is one.
	private var albums: [Album] {
		var byId: [Int: Album] = [:]
		for track in tracks where byId[track.album.id] == nil {
			byId[track.album.id] = track.album
		}
		for album in storedAlbums where byId[album.id] != nil {
			byId[album.id] = album
		}
		var result = Array(byId.values)
		if !filterText.isEmpty {
			result = result.filter {
				$0.title.localizedCaseInsensitiveContains(filterText) ||
					($0.artists?.formArtistString() ?? $0.artist?.name ?? "").localizedCaseInsensitiveContains(filterText)
			}
		}
		return result.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
	}

	private var artists: [ArtistEntry] {
		var grouped: [Int: (artist: Artist, count: Int, cover: Track)] = [:]
		for track in tracks {
			guard let artist = track.artists.first ?? track.artist else { continue }
			if let existing = grouped[artist.id] {
				grouped[artist.id] = (existing.artist, existing.count + 1, existing.cover)
			} else {
				grouped[artist.id] = (artist, 1, track)
			}
		}
		var result = grouped.values.map { ArtistEntry(artist: $0.artist, trackCount: $0.count, coverTrack: $0.cover) }
		if !filterText.isEmpty {
			result = result.filter { $0.artist.name.localizedCaseInsensitiveContains(filterText) }
		}
		return result.sorted { $0.artist.name.localizedStandardCompare($1.artist.name) == .orderedAscending }
	}

	private var filteredPlaylists: [Playlist] {
		let result = filterText.isEmpty ? playlists : playlists.filter { $0.title.localizedCaseInsensitiveContains(filterText) }
		return result.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
	}

	// MARK: - Body

	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: 12) {
				header
				if tracks.isEmpty && didLoad {
					emptyState
				} else {
					controls
					content
				}
			}
			.padding()
		}
		.task {
			await reload()
		}
		.onReceive(NotificationCenter.default.publisher(for: .offlineChanged)) { _ in
			Task { await reload() }
		}
	}

	private var header: some View {
		VStack(alignment: .leading, spacing: 8) {
			HStack(alignment: .firstTextBaseline) {
				Text("Downloads")
					.font(.largeTitle)
					.lineLimit(1)
				Spacer()
				if downloadStatus.downloadingTasks > 0 || pendingCount > 0 {
					HStack(spacing: 6) {
						ProgressView()
							.controlSize(.small)
						Text(pendingCount > 0 ? "Downloading \(pendingCount) more…" : "Working…")
							.font(.caption)
							.foregroundStyle(.secondary)
					}
				}
			}
			if !tracks.isEmpty {
				Text(summary)
					.foregroundStyle(.secondary)
				HStack(spacing: 10) {
					PlayShuffleHeader(onPlay: { play(shuffled: false) }, onShuffle: { play(shuffled: true) })
					Button {
						NSWorkspace.shared.activateFileViewerSelecting([offline.libraryRoot])
					} label: {
						Label("Show in Finder", systemImage: "folder")
							.font(.system(size: 13, weight: .semibold))
							.padding(.horizontal, 14)
							.frame(height: 32)
							.background(Color.secondary.opacity(0.15), in: Capsule())
					}
					.buttonStyle(.plain)
					.help(offline.libraryRoot.path)
					Spacer(minLength: 0)
				}
			}
		}
	}

	private var summary: String {
		let size = ByteCountFormatter.string(fromByteCount: Int64(sizeBytes), countStyle: .file)
		return "\(tracks.count) \(tracks.count == 1 ? "song" : "songs") · \(albums.count) \(albums.count == 1 ? "album" : "albums") · \(size)"
	}

	private var controls: some View {
		VStack(alignment: .leading, spacing: 10) {
			Picker("", selection: Binding(get: { tab }, set: { tab = $0 })) {
				ForEach(Tab.allCases) { option in
					Text(option.rawValue).tag(option)
				}
			}
			.pickerStyle(.segmented)
			.labelsHidden()

			FilterBar {
				FilterField(placeholder: "Filter downloads", text: $filterText)
			} controls: {
				if tab == .songs {
					SortMenu(options: SongSort.allCases, label: { $0.label }, selection: $sort, triggerStyle: .label)
				}
			}

			if let artistFilter {
				HStack(spacing: 6) {
					Label(artistFilter.name, systemImage: "person.fill")
						.font(.callout)
					Button {
						self.artistFilter = nil
					} label: {
						Image(systemName: "xmark.circle.fill")
					}
					.buttonStyle(.plain)
					.help("Show all artists")
				}
				.padding(.horizontal, 10)
				.padding(.vertical, 4)
				.background(Color.accentColor.opacity(0.18), in: Capsule())
			}
		}
	}

	@ViewBuilder
	private var content: some View {
		switch tab {
		case .songs:
			songs
		case .albums:
			if albums.isEmpty {
				CollectionNoResultsState()
			} else {
				AlbumGrid(albums: albums, showArtists: true, session: session, player: player)
			}
		case .artists:
			if artists.isEmpty {
				CollectionNoResultsState()
			} else {
				LazyVGrid(columns: [GridItem(.adaptive(minimum: 170))]) {
					ForEach(artists) { entry in
						artistCard(entry)
					}
				}
			}
		case .playlists:
			if filteredPlaylists.isEmpty {
				CollectionEmptyState(
					systemImage: "list.bullet",
					message: filterText.isEmpty ? "No downloaded playlists. Download a playlist to see it here." : "No playlists match."
				)
				.frame(minHeight: 200)
			} else {
				PlaylistGrid(playlists: filteredPlaylists, session: session, player: player, showItemCount: true, showsMosaic: true)
			}
		}
	}

	@ViewBuilder
	private var songs: some View {
		let list = matchingTracks
		if list.isEmpty {
			CollectionNoResultsState()
		} else {
			TrackList(
				wrappedTracks: list.wrapped(), showCover: true, showAlbumTrackNumber: false,
				showArtist: true, showAlbum: !layoutMode.isCompact, playlist: nil,
				session: session, player: player,
				source: QueueSource(type: .favorite, title: "Downloads", id: QueueSource.downloadsId)
			)
			.padding(.horizontal, -10)
		}
	}

	private var emptyState: some View {
		CollectionEmptyState(
			systemImage: "arrow.down.circle",
			message: pendingCount > 0
				? "Your first downloads are on their way."
				: "Nothing is downloaded yet. Choose Download on an album, playlist, mix or song and it appears here, ready to play without a connection."
		)
		.frame(minHeight: 300)
	}

	private func artistCard(_ entry: ArtistEntry) -> some View {
		VStack {
			Group {
				if let url = entry.coverTrack.album.getCoverUrl(session: session, resolution: 320) {
					ArtworkImage(url: url, size: 160, cornerRadius: 80)
				} else {
					Circle()
						.fill(Color.secondary.opacity(0.15))
						.frame(width: 160, height: 160)
						.overlay(Image(systemName: "person.fill").font(.largeTitle).foregroundStyle(.secondary))
				}
			}
			.hoverPlayButton(artworkSize: 160) {
				play(tracks: tracks.filter { track in track.artists.contains { $0.id == entry.artist.id } }, title: entry.artist.name)
			}
			Text(entry.artist.name)
				.lineLimit(1)
				.frame(width: 160)
			Text("\(entry.trackCount) \(entry.trackCount == 1 ? "song" : "songs")")
				.font(.caption)
				.foregroundStyle(.secondary)
		}
		.padding(5)
		.contentShape(Rectangle())
		.onTapGesture {
			artistFilter = entry.artist
			tab = .songs
		}
		.help("Show \(entry.artist.name)'s downloaded songs")
		.accessibilityElement(children: .combine)
		.accessibilityAddTraits(.isButton)
		.contextMenu {
			Button("Open Artist Page") {
				viewState.push(artist: entry.artist)
			}
		}
	}

	// MARK: - Actions

	private func play(shuffled: Bool) {
		let list = tab == .songs ? matchingTracks : tracks
		play(tracks: list, title: "Downloads", shuffled: shuffled)
	}

	private func play(tracks list: [Track], title: String, shuffled: Bool = false) {
		guard !list.isEmpty else { return }
		player.playbackInfo.shuffle = shuffled
		let id = title == "Downloads" ? QueueSource.downloadsId : nil
		player.add(tracks: list, .now, source: QueueSource(type: .favorite, title: title, id: id))
	}

	private func reload() async {
		let onDisk = Set(offline.offlineTrackIds() ?? [])
		let wanted = await offline.allOfflineTracks()
		tracks = wanted.filter { onDisk.contains($0.id) }
		pendingCount = wanted.count - tracks.count
		storedAlbums = await offline.completeOfflineAlbums()
		playlists = await offline.allOfflinePlaylists()
		sizeBytes = offline.storeSizeBytes()
		didLoad = true
	}
}
