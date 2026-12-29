//
//  InfoSheetView.swift
//  TidalSwift
//
//  Copyright © 2026 Melvin Gundlach. All rights reserved.
//

import SwiftUI
import TidalSwiftLib

/// Details that open in front of the page
enum InfoSheet: Identifiable {
	case artistBio(Artist)
	case albumCredits(Album)
	case trackCredits(Track)
	/// A cover or another picture in large
	case image(URL, title: String)
	case account

	var id: String {
		switch self {
		case .artistBio(let artist):
			"artistBio-\(artist.id)"
		case .albumCredits(let album):
			"albumCredits-\(album.id)"
		case .trackCredits(let track):
			"trackCredits-\(track.id)"
		case .image(let url, _):
			"image-\(url.absoluteString)"
		case .account:
			"account"
		}
	}
}

/// A glass panel in the colors of the artwork, with the content scrolling below its close button. A picture fills all of it.
struct InfoSheetView: View {
	let sheet: InfoSheet
	let session: Session
	/// The sheet stays smaller than this
	let windowSize: CGSize

	@Environment(\.dismiss) private var dismiss

	var body: some View {
		Group {
			if case .image(let url, let title) = sheet {
				image(url, title: title)
			} else {
				content
					.padding(.top, 52)
					.frame(width: min(620, windowSize.width - 80), height: min(580, windowSize.height - 80))
			}
		}
		.overlay(alignment: .topLeading) {
			Button("Close", systemImage: "xmark") {
				dismiss()
			}
			.labelStyle(.iconOnly)
			.buttonStyle(.plain)
			.frame(width: 32, height: 32)
			.contentShape(.circle)
			.glassSurface(in: .circle)
			.keyboardShortcut(.cancelAction)
			.help("Close")
			.padding(16)
		}
		.presentationBackground {
			InfoSheetBackground(artworkUrl: artworkUrl)
		}
	}

	@ViewBuilder
	private func image(_ url: URL, title: String) -> some View {
		let side = max(200, min(800, windowSize.width - 80, windowSize.height - 80))
		AsyncImage(url: url) { image in
			image
				.resizable()
				.scaledToFit()
		} placeholder: {
			Color.clear
		}
		.frame(width: side, height: side)
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(title)
		.accessibilityAddTraits(.isImage)
	}

	@ViewBuilder private var content: some View {
		switch sheet {
		case .artistBio(let artist):
			ArtistBioView(session: session, artist: artist)
		case .albumCredits(let album):
			CreditsView(session: session, album: album)
		case .trackCredits(let track):
			CreditsView(session: session, track: track)
		case .image:
			EmptyView()
		case .account:
			AccountInfoView(session: session)
		}
	}

	private var artworkUrl: URL? {
		switch sheet {
		case .artistBio(let artist):
			artist.pictureUrl(session: session, resolution: 320)
		case .albumCredits(let album):
			album.getCoverUrl(session: session, resolution: 320)
		case .trackCredits(let track):
			track.getCoverUrl(session: session, resolution: 320)
		case .image(let url, _):
			url
		case .account:
			nil
		}
	}
}

private struct InfoSheetBackground: View {
	let artworkUrl: URL?

	@Environment(\.colorScheme) private var colorScheme

	var body: some View {
		ZStack {
			if #available(macOS 26.0, *) {
				Color.clear
					.glassEffect(.regular, in: .rect)
			} else {
				Rectangle()
					.fill(.regularMaterial)
			}
			if let artworkUrl {
				Color.clear
					.overlay {
						AsyncImage(url: artworkUrl) { image in
							image
								.resizable()
								.aspectRatio(contentMode: .fill)
						} placeholder: {
							Color.clear
						}
					}
					.clipped()
					.blur(radius: 80, opaque: true)
					.overlay {
						colorScheme == .dark ? Color.black.opacity(0.5) : Color.white.opacity(0.6)
					}
					.compositingGroup()
					.opacity(0.8)
			}
		}
		.ignoresSafeArea()
		.accessibilityHidden(true)
	}
}
