//
//  ResizableSplit.swift
//  TidalSwift
//
//  Copyright © 2026 TidalSwift Contributors. All rights reserved.
//

import SwiftUI
import AppKit

/// Two panes stacked vertically with a draggable divider. The top pane's height is remembered.
///
/// Written in SwiftUI rather than `VSplitView`: that is an `NSSplitView` underneath, and inside
/// this app's navigation split view it kept the width it was first laid out at instead of
/// following the window.
struct ResizableSplit<Top: View, Bottom: View>: View {
	var storageKey: String
	var defaultTopHeight: CGFloat = 340
	var minTopHeight: CGFloat = 120
	var minBottomHeight: CGFloat = 220
	@ViewBuilder let top: Top
	@ViewBuilder let bottom: Bottom

	@State private var topHeight: CGFloat?
	@State private var dragStartHeight: CGFloat?

	private static var dividerHeight: CGFloat { 10 }

	var body: some View {
		GeometryReader { geometry in
			let maxTop = max(minTopHeight, geometry.size.height - minBottomHeight - Self.dividerHeight)
			let height = min(max(topHeight ?? storedHeight, minTopHeight), maxTop)
			VStack(spacing: 0) {
				top
					.frame(maxWidth: .infinity)
					.frame(height: height)
				divider
					.gesture(
						DragGesture(minimumDistance: 1, coordinateSpace: .global)
							.onChanged { value in
								let start = dragStartHeight ?? height
								dragStartHeight = start
								topHeight = min(max(start + value.translation.height, minTopHeight), maxTop)
							}
							.onEnded { _ in
								dragStartHeight = nil
								if let topHeight {
									UserDefaults.standard.set(Double(topHeight), forKey: storageKey)
								}
							}
					)
				bottom
					.frame(maxWidth: .infinity, maxHeight: .infinity)
			}
		}
	}

	private var storedHeight: CGFloat {
		let stored = UserDefaults.standard.double(forKey: storageKey)
		return stored > 0 ? CGFloat(stored) : defaultTopHeight
	}

	private var divider: some View {
		ZStack {
			Divider()
			Capsule()
				.fill(Color.secondary.opacity(0.4))
				.frame(width: 36, height: 4)
		}
		.frame(height: Self.dividerHeight)
		.frame(maxWidth: .infinity)
		.contentShape(Rectangle())
		.onHover { inside in
			if inside {
				NSCursor.resizeUpDown.push()
			} else {
				NSCursor.pop()
			}
		}
		.help("Drag to resize")
		.accessibilityLabel("Resize panes")
	}
}
