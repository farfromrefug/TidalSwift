//
//  NewPlaylistPopover.swift
//  TidalSwift
//
//  Copyright © 2026 TidalSwift Contributors. All rights reserved.
//

import SwiftUI
import TidalSwiftLib

/// The orderings the sidebar's playlist list offers.
enum SidebarPlaylistSort: String, CaseIterable, Identifiable {
	case dateAdded
	case name
	case lastUpdated
	case created

	var id: Self { self }

	var title: String {
		switch self {
		case .dateAdded: return "Date Added"
		case .name: return "Name"
		case .lastUpdated: return "Recently Updated"
		case .created: return "Newest"
		}
	}

	func sorted(_ playlists: [Playlist]) -> [Playlist] {
		switch self {
		case .dateAdded:
			return playlists
		case .name:
			return playlists.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
		case .lastUpdated:
			return playlists.sorted { $0.lastUpdated > $1.lastUpdated }
		case .created:
			return playlists.sorted { $0.created > $1.created }
		}
	}
}

/// A small form for a new, empty playlist. Creating one opens it, ready for tracks.
struct NewPlaylistPopover: View {
	let session: Session
	let onCreated: (Playlist) -> Void

	@Environment(\.dismiss) private var dismiss
	@Environment(ToastCenter.self) private var toastCenter

	@State private var title = ""
	@State private var details = ""
	@State private var isCreating = false
	@FocusState private var titleFocused: Bool

	var body: some View {
		VStack(alignment: .leading, spacing: 10) {
			Text("New Playlist")
				.font(.headline)
			TextField("Title", text: $title)
				.focused($titleFocused)
				.onSubmit(create)
			TextField("Description (optional)", text: $details)
				.onSubmit(create)
			HStack {
				Spacer()
				Button("Cancel") { dismiss() }
					.keyboardShortcut(.cancelAction)
				Button("Create", action: create)
					.keyboardShortcut(.defaultAction)
					.disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || isCreating)
			}
		}
		.textFieldStyle(.roundedBorder)
		.padding(16)
		.frame(width: 280)
		.onAppear { titleFocused = true }
	}

	private func create() {
		let name = title.trimmingCharacters(in: .whitespaces)
		guard !name.isEmpty, !isCreating else { return }
		isCreating = true
		Task {
			defer { isCreating = false }
			guard let playlist = await session.playlistEditing.create(title: name, description: details) else {
				toastCenter.show("Couldn't create the playlist")
				return
			}
			NotificationCenter.default.post(name: .playlistListChanged, object: nil)
			dismiss()
			onCreated(playlist)
		}
	}
}
