//
//  LyricsOverlay.swift
//  TidalSwift
//
//  Copyright © 2026 TidalSwift Contributors. All rights reserved.
//

import SwiftUI
import AppKit
import TidalSwiftLib

/// The synced line that is playing, and the one after it, on a floating card.
///
/// The card stays above other windows and follows the user across Spaces, so lyrics remain
/// readable while the main window is closed or another app is in front. It never takes focus:
/// typing in the app underneath carries on as usual.
struct LyricsOverlayView: View {
	let session: Session
	let onClose: () -> Void

	@Environment(PlaybackInfo.self) private var playbackInfo
	@Environment(QueueInfo.self) private var queueInfo

	@AppStorage(LyricsSettings.useLRCLIBFallbackKey) private var useLRCLIBFallback = true
	@State private var resolver: LyricsResolver
	@State private var lines: [LyricLine] = []
	@State private var hasLyrics = false

	init(session: Session, onClose: @escaping () -> Void) {
		self.session = session
		self.onClose = onClose
		_resolver = State(initialValue: LyricsResolver(session: session))
	}

	private var track: Track? {
		queueInfo.currentItem?.track
	}

	private var currentIndex: Int? {
		LyricLine.currentIndex(at: playbackInfo.playbackPosition, in: lines)
	}

	private var currentText: String {
		guard let currentIndex else { return "" }
		let text = lines[currentIndex].text
		return text.isEmpty ? "♪" : text
	}

	private var nextText: String {
		let next = (currentIndex ?? -1) + 1
		guard lines.indices.contains(next) else { return "" }
		return lines[next].text
	}

	var body: some View {
		VStack(spacing: 6) {
			if let track {
				if hasLyrics {
					Text(currentText.isEmpty ? " " : currentText)
						.font(.system(size: 26, weight: .semibold, design: .rounded))
						.foregroundStyle(.white)
						.lineLimit(2)
						.minimumScaleFactor(0.6)
						.id(currentIndex)
						.transition(.opacity)
					Text(nextText.isEmpty ? " " : nextText)
						.font(.system(size: 17, weight: .medium, design: .rounded))
						.foregroundStyle(.white.opacity(0.55))
						.lineLimit(1)
						.minimumScaleFactor(0.6)
				} else {
					Text(track.title)
						.font(.system(size: 20, weight: .semibold, design: .rounded))
						.foregroundStyle(.white)
						.lineLimit(1)
					Text(lyricsStateText(for: track))
						.font(.system(size: 14, weight: .medium, design: .rounded))
						.foregroundStyle(.white.opacity(0.55))
				}
			} else {
				Text("Nothing playing")
					.font(.system(size: 16, weight: .medium, design: .rounded))
					.foregroundStyle(.white.opacity(0.55))
			}
		}
		.multilineTextAlignment(.center)
		.padding(.horizontal, 28)
		.padding(.vertical, 16)
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.background(.black.opacity(0.62), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
		.background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
		.animation(.easeInOut(duration: 0.25), value: currentIndex)
		.environment(\.colorScheme, .dark)
		.contextMenu {
			Button("Hide Lyrics Overlay", action: onClose)
		}
		.task(id: "\(track?.id ?? -1)#\(useLRCLIBFallback)") {
			await load()
		}
	}

	private func lyricsStateText(for track: Track) -> String {
		track.artists.formArtistString()
	}

	private func load() async {
		lines = []
		hasLyrics = false
		guard let track else { return }
		let outcome = await resolver.lyrics(for: track, preferLRCLIB: useLRCLIBFallback)
		guard !Task.isCancelled else { return }
		if case .found(let result) = outcome, !result.lines.isEmpty {
			lines = result.lines
			hasLyrics = true
		}
	}
}

/// Owns the overlay's panel. One instance lives for the app's lifetime; showing and hiding
/// only orders the same panel in and out, so it keeps the position the user dragged it to.
@MainActor
final class LyricsOverlayController {
	private var panel: NSPanel?
	private let makeContent: () -> NSView

	init(makeContent: @escaping () -> NSView) {
		self.makeContent = makeContent
	}

	var isVisible: Bool {
		panel?.isVisible ?? false
	}

	func show() {
		let panel = panel ?? makePanel()
		self.panel = panel
		panel.orderFrontRegardless()
	}

	func hide() {
		panel?.orderOut(nil)
	}

	private func makePanel() -> NSPanel {
		let panel = NSPanel(
			contentRect: NSRect(x: 0, y: 0, width: 640, height: 120),
			styleMask: [.borderless, .nonactivatingPanel, .resizable],
			backing: .buffered,
			defer: false
		)
		panel.level = .floating
		panel.isOpaque = false
		panel.backgroundColor = .clear
		panel.hasShadow = true
		panel.isMovableByWindowBackground = true
		panel.hidesOnDeactivate = false
		panel.isReleasedWhenClosed = false
		panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
		panel.minSize = NSSize(width: 320, height: 90)
		panel.contentView = makeContent()
		// An autosave name restores the position the user chose; the first time, the panel
		// sits near the bottom of the screen where subtitles usually are.
		if !panel.setFrameUsingName("LyricsOverlay") {
			if let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame {
				panel.setFrameOrigin(NSPoint(x: visible.midX - 320, y: visible.minY + 90))
			}
		}
		panel.setFrameAutosaveName("LyricsOverlay")
		return panel
	}
}
