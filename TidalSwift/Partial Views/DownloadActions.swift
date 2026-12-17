//
//  DownloadActions.swift
//  TidalSwift
//
//  Copyright © 2026 TidalSwift Contributors. All rights reserved.
//

import SwiftUI
import TidalSwiftLib

/// A "Download" menu that acts on every item a screen lists: all of them, or only those
/// that are not downloaded yet.
///
/// The screen decides what a download is (`download`) and how to tell that an item is
/// already stored (`isDownloaded`), so the same menu serves playlists, albums and tracks.
/// "Missing" is counted when the menu appears and again whenever the offline library
/// announces a change, so the numbers in the labels stay honest while downloads land.
struct BulkDownloadMenu<Item: Identifiable>: View {
	let items: [Item]
	/// Singular noun for the toast, e.g. "playlist".
	let noun: String
	/// The items from `items` that are not stored yet. Takes the whole list so a screen can read the
	/// library once rather than once per item.
	let notDownloaded: ([Item]) async -> [Item]
	let download: ([Item]) async -> Void

	@Environment(ToastCenter.self) private var toastCenter

	@State private var missing: [Item] = []
	@State private var isWorking = false
	@State private var recountTask: Task<Void, Never>?

	var body: some View {
		Menu {
			Button {
				start(items, alreadyDownloaded: items.count - missing.count)
			} label: {
				Label("Download All (\(items.count))", systemImage: "arrow.down.circle")
			}
			.disabled(items.isEmpty)

			Button {
				start(missing, alreadyDownloaded: items.count - missing.count)
			} label: {
				Label("Download Missing (\(missing.count))", systemImage: "arrow.down.circle.dotted")
			}
			.disabled(missing.isEmpty)
		} label: {
			Label("Download", systemImage: "arrow.down.circle")
		}
		.menuStyle(.borderlessButton)
		.fixedSize()
		.disabled(isWorking)
		.help("Download everything listed here, or only what is not downloaded yet")
		.task(id: items.map(\.id)) {
			scheduleRecount()
		}
		.onReceive(NotificationCenter.default.publisher(for: .offlineChanged)) { _ in
			scheduleRecount()
		}
		.onDisappear { recountTask?.cancel() }
	}

	/// Counts again shortly, replacing a count already waiting: typing in the filter and a run of
	/// downloads each change what is listed or stored many times a second.
	private func scheduleRecount() {
		recountTask?.cancel()
		recountTask = Task {
			try? await Task.sleep(for: .milliseconds(300))
			guard !Task.isCancelled else { return }
			let result = await notDownloaded(items)
			guard !Task.isCancelled else { return }
			missing = result
		}
	}

	private func start(_ selection: [Item], alreadyDownloaded: Int) {
		guard !selection.isEmpty else { return }
		isWorking = true
		let plural = selection.count == 1 ? noun : "\(noun)s"
		var message = "Downloading \(selection.count) \(plural)"
		if alreadyDownloaded > 0 {
			message += " · \(alreadyDownloaded) already downloaded"
		}
		toastCenter.show(message)
		Task {
			await download(selection)
			NotificationCenter.default.post(name: .offlineChanged, object: nil)
			isWorking = false
			scheduleRecount()
		}
	}
}

/// Download controls for a single album or playlist, shown in its detail header.
///
/// "Download" keeps the item in the offline library, which fetches every track that is not
/// on disk yet; "Download Missing Tracks" asks an already stored item to fetch only what it
/// lacks; "Save Files…" exports the audio files to the Downloads folder.
struct ItemDownloadMenu: View {
	let isOffline: Bool
	let onToggleOffline: () -> Void
	/// Re-checks a stored item so tracks missing from disk are fetched. Nil hides the entry.
	var onDownloadMissing: (() -> Void)?
	var onSaveFiles: (() -> Void)?

	var body: some View {
		Menu {
			Button(action: onToggleOffline) {
				if isOffline {
					Label("Remove Download", systemImage: "icloud.slash")
				} else {
					Label("Download", systemImage: "arrow.down.circle")
				}
			}
			if isOffline, let onDownloadMissing {
				Button(action: onDownloadMissing) {
					Label("Download Missing Tracks", systemImage: "arrow.down.circle.dotted")
				}
			}
			if let onSaveFiles {
				Divider()
				Button(action: onSaveFiles) {
					Label("Save Files to Downloads Folder", systemImage: "folder")
				}
			}
		} label: {
			Label(isOffline ? "Downloaded" : "Download", systemImage: isOffline ? "checkmark.circle.fill" : "arrow.down.circle")
				.font(.system(size: 13, weight: .semibold))
				.padding(.horizontal, 14)
				.frame(height: 32)
				.background(Color.secondary.opacity(0.15), in: Capsule())
		}
		.menuStyle(.borderlessButton)
		.menuIndicator(.hidden)
		.fixedSize()
	}
}

/// What "Download" means for each kind of collection item, kept out of the views.
@MainActor
enum DownloadBatch {
	static func playlists(_ playlists: [Playlist], session: Session) async {
		for playlist in playlists {
			if await session.helpers.offline.isPlaylistOffline(playlist: playlist) {
				// Already stored: ask it to fetch whatever is missing from disk.
				session.helpers.offline.syncPlaylist(playlist)
			} else {
				await session.helpers.offline.add(playlist: playlist)
			}
		}
	}

	static func albums(_ albums: [Album], session: Session) async {
		for album in albums where await !session.helpers.offline.isAlbumOffline(album: album) {
			await session.helpers.offline.add(album: album)
		}
		// One pass checks the files of every stored item, so a half-downloaded album resumes.
		await session.helpers.offline.syncAllOfflinePlaylistsAndFavoriteTracks()
	}

	static func tracks(_ tracks: [Track], session: Session) async {
		for track in tracks where !session.helpers.offline.isTrackOffline(track: track) {
			await session.helpers.offline.add(track: track)
		}
	}
}
