//
//  LayoutMode.swift
//  TidalSwift
//
//  Copyright © 2026 TidalSwift Contributors. All rights reserved.
//

import SwiftUI

/// How much room the main window has. macOS has no size classes, so the window measures its
/// own width once and hands the answer down; screens read the mode and never the width.
/// `docs/adaptive-layout.md` explains where the thresholds come from.
enum LayoutMode: Equatable {
	/// Sidebar folded away, dense tables drop their secondary columns, the player bar keeps
	/// only what a small window can hold.
	case compact
	/// Sidebar and full player bar.
	case regular
	/// As regular, with room to dock the queue beside the content.
	case wide

	static let compactBelow: CGFloat = 780
	static let wideFrom: CGFloat = 1200

	init(width: CGFloat) {
		if width < Self.compactBelow {
			self = .compact
		} else if width < Self.wideFrom {
			self = .regular
		} else {
			self = .wide
		}
	}

	var isCompact: Bool { self == .compact }
}

private struct LayoutModeKey: EnvironmentKey {
	static let defaultValue = LayoutMode.regular
}

extension EnvironmentValues {
	var layoutMode: LayoutMode {
		get { self[LayoutModeKey.self] }
		set { self[LayoutModeKey.self] = newValue }
	}
}
