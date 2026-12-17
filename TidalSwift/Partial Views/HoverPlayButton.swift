//
//  HoverPlayButton.swift
//  TidalSwift
//
//  Copyright © 2026 TidalSwift Contributors. All rights reserved.
//

import SwiftUI

/// A round play button that fades in over a card's artwork while the pointer is on it, the
/// same as a double click. The card's own tap gestures sit on an enclosing view and the
/// innermost control wins, so pressing the button plays without also opening the card.
private struct HoverPlayButton: ViewModifier {
	let artworkSize: CGFloat
	let action: () -> Void

	@State private var isHovering = false
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	private var diameter: CGFloat {
		min(44, max(28, artworkSize * 0.26))
	}

	func body(content: Content) -> some View {
		content
			.overlay(alignment: .bottomLeading) {
				Button(action: action) {
					Image(systemName: "play.fill")
						.font(.system(size: diameter * 0.4, weight: .bold))
						.foregroundStyle(.white)
						.frame(width: diameter, height: diameter)
						.background(Circle().fill(Color.accentColor))
						.shadow(color: .black.opacity(0.35), radius: 4, y: 2)
						.contentShape(Circle())
				}
				.buttonStyle(.plain)
				.padding(8)
				.opacity(isHovering ? 1 : 0)
				.scaleEffect(isHovering ? 1 : 0.85)
				.allowsHitTesting(isHovering)
				// The card already exposes a Play action to VoiceOver.
				.accessibilityHidden(true)
				.help("Play")
			}
			.onHover { isHovering = $0 }
			.animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovering)
	}
}

extension View {
	/// Shows a play button over this artwork while hovered.
	func hoverPlayButton(artworkSize: CGFloat, action: @escaping () -> Void) -> some View {
		modifier(HoverPlayButton(artworkSize: artworkSize, action: action))
	}
}
