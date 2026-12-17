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
	@State private var window: NSWindow?
	/// Where the window and the pointer were when the drag began; the window follows the pointer's
	/// travel from there.
	@State private var dragStart: (origin: NSPoint, pointer: NSPoint)?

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
		.background(WindowReader { window = $0 })
		.gesture(moveGesture)
		.contextMenu {
			Button("Hide Lyrics Overlay", action: onClose)
		}
		.task(id: "\(track?.id ?? -1)#\(useLRCLIBFallback)") {
			await load()
		}
	}

	/// Moves the whole card with a drag anywhere on it. Done by hand because a SwiftUI hosting view
	/// does not take part in AppKit's own background dragging.
	private var moveGesture: some Gesture {
		DragGesture(minimumDistance: 2, coordinateSpace: .global)
			.onChanged { _ in
				guard let window else { return }
				let pointer = NSEvent.mouseLocation
				let start = dragStart ?? (window.frame.origin, pointer)
				dragStart = start
				window.setFrameOrigin(NSPoint(
					x: start.origin.x + pointer.x - start.pointer.x,
					y: start.origin.y + pointer.y - start.pointer.y
				))
			}
			.onEnded { _ in dragStart = nil }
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

/// Hands back the window a SwiftUI view ended up in.
private struct WindowReader: NSViewRepresentable {
	let onWindow: (NSWindow?) -> Void

	func makeNSView(context: Context) -> NSView {
		let view = NSView()
		DispatchQueue.main.async { onWindow(view.window) }
		return view
	}

	func updateNSView(_ nsView: NSView, context: Context) {
		DispatchQueue.main.async { onWindow(nsView.window) }
	}
}

/// A hosting view that lets a drag anywhere on it move the window. `isMovableByWindowBackground`
/// alone does nothing here: it asks each view whether a click may start a move, and a SwiftUI
/// hosting view answers no.
final class DraggableHostingView<Content: View>: NSHostingView<Content> {
	override var mouseDownCanMoveWindow: Bool { true }

	required init(rootView: Content) {
		super.init(rootView: rootView)
		// The panel's size is the user's, and is saved. Left to its defaults the hosting view
		// resizes the window to whatever the lyric line currently needs.
		sizingOptions = []
	}

	@available(*, unavailable)
	required init?(coder: NSCoder) {
		fatalError("init(coder:) has not been implemented")
	}
}

/// Owns the overlay's panel. One instance lives for the app's lifetime; showing and hiding
/// only orders the same panel in and out, so it keeps the position the user dragged it to. The
/// frame is also written to the defaults, so it survives a relaunch.
@MainActor
final class LyricsOverlayController {
	private static let frameKey = "LyricsOverlayFrame"
	private static let defaultSize = NSSize(width: 640, height: 120)

	private var panel: NSPanel?
	private var observers: [NSObjectProtocol] = []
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
			contentRect: NSRect(origin: .zero, size: Self.defaultSize),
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
		panel.setFrame(initialFrame(), display: false)

		// A move or a resize is saved as it ends, which is as often as the frame needs writing.
		for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
			observers.append(NotificationCenter.default.addObserver(forName: name, object: panel, queue: .main) { [weak panel] _ in
				MainActor.assumeIsolated {
					guard let panel else { return }
					UserDefaults.standard.set(NSStringFromRect(panel.frame), forKey: Self.frameKey)
				}
			})
		}
		return panel
	}

	/// The saved frame when it still lands on a screen, otherwise near the bottom of the main
	/// screen where subtitles usually are.
	private func initialFrame() -> NSRect {
		if let saved = UserDefaults.standard.string(forKey: Self.frameKey) {
			let frame = NSRectFromString(saved)
			if frame.width >= 320, frame.height >= 90, NSScreen.screens.contains(where: { $0.visibleFrame.intersects(frame) }) {
				return frame
			}
		}
		let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
		return NSRect(
			x: visible.midX - Self.defaultSize.width / 2,
			y: visible.minY + 90,
			width: Self.defaultSize.width,
			height: Self.defaultSize.height
		)
	}
}
