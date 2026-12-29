//
//  View+GlassSurface.swift
//  TidalSwift
//
//  Copyright © 2026 Melvin Gundlach. All rights reserved.
//

import SwiftUI

extension View {
	/// Liquid Glass where it exists, otherwise a translucent material with a hairline border.
	/// Only for controls floating above the content, like the player bar.
	@ViewBuilder
	func glassSurface(in shape: some InsettableShape) -> some View {
		if #available(macOS 26.0, *) {
			glassEffect(.regular, in: shape)
		} else {
			materialSurface(in: shape)
		}
	}

	private func materialSurface(in shape: some InsettableShape) -> some View {
		background(.regularMaterial, in: shape)
			.overlay {
				shape
					.strokeBorder(.separator)
					.allowsHitTesting(false)
			}
	}
}
