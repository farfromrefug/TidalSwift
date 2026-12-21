//
//  TrackContextMenu.swift
//  TidalSwift
//
//  Created by Melvin Gundlach on 01.08.20.
//  Copyright © 2020 Melvin Gundlach. All rights reserved.
//

import SwiftUI
import TidalSwiftLib

struct TrackContextMenu: View {
	let track: Track
	let indexInPlaylist: Int? // This having a value implies TrackList is User Playlist
	let playlist: Playlist?
	let session: Session
	let player: Player

	@Environment(ViewState.self) private var viewState
	@Environment(PlaylistEditingValues.self) private var playlistEditingValues
	@State private var isFavorite: Bool? = nil
	@State private var isOffline: Bool = false

	private var source: QueueSource? {
		playlist.map { QueueSource(type: .playlist, title: $0.title, id: $0.uuid) }
	}

	/// The credits that have a page worth opening. A "Various Artists" compilation
	/// credit is skipped here as it is in the links, so the menu and the links
	/// always offer the same artists. So is a credit with no name, which some mix
	/// items carry and which would show up as a blank entry.
	private var linkedArtists: [Artist] {
		track.artists.filter { $0.name != "Various Artists" && !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
	}

	init(track: Track, indexInPlaylist: Int? = nil, playlist: Playlist? = nil, session: Session, player: Player) {
		self.track = track
		self.session = session
		self.player = player
		self.indexInPlaylist = indexInPlaylist
		self.playlist = playlist
	}

	/// One entry for a lone artist, a submenu naming each credit when there are several.
	@ViewBuilder
	private var blockArtistItems: some View {
		if linkedArtists.count == 1, let artist = linkedArtists.first {
			Button {
				toggleBlock(artist)
			} label: {
				Text(BlockedContent.shared.isArtistBlocked(artist.id) ? "Unblock Artist" : "Block Artist")
			}
		} else if linkedArtists.count > 1 {
			Menu {
				ForEach(linkedArtists) { artist in
					Button {
						toggleBlock(artist)
					} label: {
						Text(BlockedContent.shared.isArtistBlocked(artist.id) ? "Unblock \(artist.name)" : artist.name)
					}
				}
			} label: {
				Text("Block Artist")
			}
		}
	}

	private func toggleBlock(_ artist: Artist) {
		let entry = BlockedContent.Entry(kind: .artist, itemId: artist.id, name: artist.name)
		if BlockedContent.shared.isArtistBlocked(artist.id) {
			BlockedContent.shared.unblock(entry)
		} else {
			player.block(entry)
		}
	}

	var body: some View {
		Group {
			Group {
				if track.streamReady {
					Button {
						player.add(track: track, .now, source: source)
					} label: {
						Text("Add Now")
					}
					Button {
						player.add(track: track, .next, source: source)
					} label: {
						Text("Add Next")
					}
					Button {
						player.add(track: track, .last, source: source)
					} label: {
						Text("Add Last")
					}
				} else {
					Text("Track not available")
						.italic()
				}
			}
			Divider()
			Group {
				if !linkedArtists.isEmpty {
					ForEach(linkedArtists) { artist in
						Button {
							viewState.push(artist: artist)
						} label: {
							Text("Go to \(artist.name)")
						}
					}
					Divider()
				}
				Button {
					viewState.push(album: track.album)
				} label: {
					Text("Go to Album")
				}
			}
			Divider()
			Group {
				if isFavorite ?? false {
					Button {
						Task {
							print("Remove from Favorites")
							if await session.favorites?.removeTrack(trackId: track.id) == true {
								session.helpers.offline.asyncSyncFavoriteTracks()
								isFavorite = false
								NotificationCenter.default.post(name: .favoriteTrackChanged, object: nil, userInfo: ["trackId": track.id, "isFavorite": false])
							}
						}
					} label: {
						Text("Remove from Favorites")
					}
				} else {
					Button {
						Task {
							print("Add to Favorites")
							if await session.favorites?.addTrack(trackId: track.id) == true {
								session.helpers.offline.asyncSyncFavoriteTracks()
								isFavorite = true
								NotificationCenter.default.post(name: .favoriteTrackChanged, object: nil, userInfo: ["trackId": track.id, "isFavorite": true])
							}
						}
					} label: {
						Text("Add to Favorites")
					}
				}
				if track.streamReady {
					Button {
						print("Add \(track.title) to Playlist")
						playlistEditingValues.tracks = [track]
						playlistEditingValues.showAddTracksModal = true
					} label: {
						Text("Add to Playlist …")
					}
				}
				if indexInPlaylist != nil {
					Button {
						print("Remove \(track.title) from Playlist")
						playlistEditingValues.tracks = [track]
						playlistEditingValues.indexToRemove = indexInPlaylist
						playlistEditingValues.playlist = playlist
						playlistEditingValues.showRemoveTracksModal = true
					} label: {
						Text("Remove from Playlist …")
					}
				}
				Divider()
				if track.streamReady {
					if isOffline {
						Button {
							Task {
								print("Remove from Offline")
								await session.helpers.offline.remove(track: track)
								viewState.refreshCurrentView()
								NotificationCenter.default.post(name: .offlineChanged, object: nil)
							}
						} label: {
							Text("Remove Download")
						}
						Button {
							if let file = session.helpers.offline.libraryFileURL(forTrackId: track.id) {
								NSWorkspace.shared.activateFileViewerSelecting([file])
							}
						} label: {
							Text("Show in Finder")
						}
					} else {
						Button {
							Task {
								print("Make available offline")
								await session.helpers.offline.add(track: track)
								viewState.refreshCurrentView()
								NotificationCenter.default.post(name: .offlineChanged, object: nil)
							}
						} label: {
							Text("Download")
						}
					}
					Divider()
					Button {
						Task {
							print("Radio")
							if let radioTracks = await track.radio(session: session) {
								let artistSource = track.artist.map { QueueSource(type: .artist, title: $0.name, id: String($0.id)) }
								player.add(tracks: radioTracks, .now, source: artistSource)
							}
						}
					} label: {
						Text("Radio")
					}
					#if canImport(AppKit)
					if let coverUrl = track.album.getCoverUrl(session: session, resolution: 1280) {
						Button {
							print("Cover")
							let title = "\(track.title) – \(track.album.title)"
							let controller = ImageWindowController(
								imageUrl: coverUrl,
								title: title
							)
							controller.window?.title = title
							controller.showWindow(nil)
						} label: {
							Text("Cover")
						}
					}
					Button {
						print("Credits")
						let controller = ResizableWindowControllerFactory.create(rootView:
							CreditsView(session: session, track: track)
								.environment(viewState)
						)
						controller.window?.title = "Credits – \(track.title)"
						controller.showWindow(nil)
					} label: {
						Text("Credits")
					}
					#endif
					Button {
						print("Share Track")
						Pasteboard.copy(string: track.url.absoluteString)
					} label: {
						Text("Copy URL")
					}
					Divider()
					if BlockedContent.shared.isTrackBlocked(track.id) {
						Button("Unblock Track") {
							BlockedContent.shared.unblock(.init(kind: .track, itemId: track.id, name: track.title))
						}
					} else {
						Button("Block Track") {
							player.block(.init(kind: .track, itemId: track.id, name: track.title))
						}
					}
					blockArtistItems
				}
			}
		}
		.task(id: track.id) {
			isOffline = session.helpers.offline.isTrackOffline(track: track)
			isFavorite = await track.isInFavorites(session: session)
		}
	}
}
