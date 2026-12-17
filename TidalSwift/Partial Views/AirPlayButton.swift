//
//  AirPlayButton.swift
//  TidalSwift
//
//  Copyright © 2026 TidalSwift Contributors. All rights reserved.
//

import SwiftUI
import AVKit

/// The system's own AirPlay route picker, which lists the speakers and displays on the
/// network and moves the audio to the one chosen.
struct AirPlayButton: NSViewRepresentable {
	func makeNSView(context: Context) -> AVRoutePickerView {
		let picker = AVRoutePickerView()
		picker.isRoutePickerButtonBordered = false
		picker.setRoutePickerButtonColor(.secondaryLabelColor, for: .normal)
		picker.setRoutePickerButtonColor(.controlAccentColor, for: .active)
		return picker
	}

	func updateNSView(_ nsView: AVRoutePickerView, context: Context) {}
}
