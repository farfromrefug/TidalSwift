//
//  PreferencesDisplayTab.swift
//  TidalSwift
//

import SwiftUI

struct PreferencesDisplayTab: View {
	@AppStorage("ShowCollectionInSidebar") var showCollectionInSidebar = true
	@AppStorage(AppPreferences.playerBackgroundKey) private var playerBackground = PlayerBackgroundStyle.color.rawValue
	@AppStorage(AppPreferences.showAudioMetadataKey) private var showAudioMetadata = true
	@AppStorage(AppPreferences.alphanumericKeysKey) private var alphanumericKeys = true

	var body: some View {
		Form {
			Section {
				VStack(alignment: .leading, spacing: 4) {
					Picker("Player background", selection: $playerBackground) {
						Text("Color").tag(PlayerBackgroundStyle.color.rawValue)
						Text("Blur").tag(PlayerBackgroundStyle.blur.rawValue)
					}
					.pickerStyle(.segmented)

					Text("Choose your preferred look for the player background.")
						.font(.caption)
						.foregroundStyle(.secondary)
				}

				Toggle(isOn: $showAudioMetadata) {
					VStack(alignment: .leading) {
						Text("Audio metadata")
						Text("Show additional fields (e.g. BPM) in track lists")
							.font(.caption)
							.foregroundStyle(.secondary)
					}
				}

				Toggle(isOn: $alphanumericKeys) {
					VStack(alignment: .leading) {
						Text("Alphanumeric keys")
						Text("Display keys in alphanumeric format (8A) rather than by name (Am)")
							.font(.caption)
							.foregroundStyle(.secondary)
					}
				}
				.disabled(!showAudioMetadata)

				Toggle(isOn: $showCollectionInSidebar) {
					VStack(alignment: .leading) {
						Text("Show collection in sidebar")
						Text("Show all collection items directly in the sidebar instead of a submenu.")
							.font(.caption)
							.foregroundStyle(.secondary)
					}
				}
			}
		}
		.formStyle(.grouped)
	}
}

/// How the expanded player's backdrop is drawn: a flat wash of the artwork's colour, or the
/// artwork itself, blurred.
enum PlayerBackgroundStyle: Int {
	case color
	case blur
}
