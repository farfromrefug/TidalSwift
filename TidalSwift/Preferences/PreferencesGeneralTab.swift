//
//  PreferencesGeneralTab.swift
//  TidalSwift
//

import SwiftUI
import ServiceManagement
import TidalSwiftLib

struct PreferencesGeneralTab: View {
	@Environment(TidalSwiftAppModel.self) private var appModel

	@AppStorage("SaveFavoritesOffline") public var saveFavoritesOffline = false
	@AppStorage("UseLRCLIBFallback") public var useLRCLIBFallback = true
	@AppStorage(TidalLinkHandlingPreferences.enabledKey) private var handleTidalLinks = TidalLinkHandlingPreferences.defaultEnabled
	@AppStorage(AppPreferences.showMenuBarIconKey) private var showMenuBarIcon = true
	@AppStorage(AppPreferences.keepRunningInMenuBarKey) private var keepRunningInMenuBar = true
	@AppStorage(AppPreferences.hideDockIconKey) private var hideDockIcon = false
	@AppStorage(AppPreferences.allowExplicitKey) private var allowExplicit = true

	@State private var launchesAtLogin = SMAppService.mainApp.status == .enabled
	@State private var launchAtLoginError: String?
	@State private var showingBlocked = false

	var body: some View {
		Form {
			Section("General") {
				Toggle("Save Favorites Offline", isOn: $saveFavoritesOffline)
			}

			Section {
				Toggle(isOn: $showMenuBarIcon) {
					VStack(alignment: .leading) {
						Text("Show menu bar icon")
						Text("Playback controls and the lyrics overlay, one click from anywhere.")
							.font(.caption)
							.foregroundStyle(.secondary)
					}
				}

				Toggle(isOn: $keepRunningInMenuBar) {
					VStack(alignment: .leading) {
						Text("Keep playing when the window is closed")
						Text("Closing the window leaves TidalSwift running in the menu bar instead of quitting.")
							.font(.caption)
							.foregroundStyle(.secondary)
					}
				}
				.disabled(!showMenuBarIcon)

				Toggle(isOn: $hideDockIcon) {
					VStack(alignment: .leading) {
						Text("Hide Dock icon when the window is closed")
						Text("TidalSwift then lives only in the menu bar. Choose Show TidalSwift there to bring the window and the Dock icon back.")
							.font(.caption)
							.foregroundStyle(.secondary)
					}
				}
				.disabled(!showMenuBarIcon || !keepRunningInMenuBar)

				Toggle(isOn: Binding(
					get: { appModel.isLyricsOverlayVisible },
					set: { appModel.setLyricsOverlay($0) }
				)) {
					VStack(alignment: .leading) {
						Text("Lyrics overlay")
						Text("A floating card with the current lyric line that stays on top while the window is closed or another app is in front. Drag it anywhere.")
							.font(.caption)
							.foregroundStyle(.secondary)
					}
				}
			} header: {
				Text("Menu Bar")
			}

			Section("Links") {
				Toggle(isOn: Binding(
					get: { handleTidalLinks },
					set: { newValue in
						handleTidalLinks = newValue
						// Claim or hand back `tidal://` for the new value without a relaunch.
						Task { await TidalLinkRegistration.applyCurrentRegistration() }
					}
				)) {
					VStack(alignment: .leading) {
						Text("Handle TIDAL links")
						Text("Keeps tidal:// links opening in TidalSwift, and lets the browser login return here after you sign in. When off, links open in the official TIDAL app if you have it, and login uses a device code instead.")
							.font(.caption)
							.foregroundStyle(.secondary)
					}
				}
			}

			Section("Content") {
				Toggle(isOn: $allowExplicit) {
					VStack(alignment: .leading) {
						Text("Allow explicit content")
						Text("When on, music labeled with the E badge will be playable. To prevent explicit music from playing, switch this off.")
							.font(.caption)
							.foregroundStyle(.secondary)
					}
				}

				Toggle(isOn: .constant(true)) {
					VStack(alignment: .leading) {
						Text("Allow AI content")
							.foregroundStyle(.secondary)
						Text("TIDAL does not mark AI-labeled music in the data this app receives yet, so it cannot be filtered.")
							.font(.caption)
							.foregroundStyle(.secondary)
					}
				}
				.disabled(true)

				Button {
					showingBlocked = true
				} label: {
					HStack {
						VStack(alignment: .leading) {
							Text("Blocked")
							Text("View and edit the artists and tracks you have blocked on this Mac.")
								.font(.caption)
								.foregroundStyle(.secondary)
						}
						Spacer()
						Image(systemName: "chevron.right")
							.foregroundStyle(.secondary)
					}
					.contentShape(Rectangle())
				}
				.buttonStyle(.plain)
				.sheet(isPresented: $showingBlocked) {
					BlockedContentSheet()
				}
			}

			Section("Lyrics") {
				Toggle(isOn: $useLRCLIBFallback) {
					VStack(alignment: .leading) {
						Text("Use LRCLIB when TIDAL has no timed lyrics")
						Text("Track, artist and album names are sent to lrclib.net.")
							.font(.caption)
							.foregroundStyle(.secondary)
					}
				}
			}

			Section("Connect") {
				HStack {
					VStack(alignment: .leading) {
						Text("Last.fm")
							.foregroundStyle(.secondary)
						Text("Scrobbling needs a Last.fm API account that this app does not ship with, so it is not available yet.")
							.font(.caption)
							.foregroundStyle(.secondary)
					}
					Spacer()
					Button("Connect") {}
						.disabled(true)
				}
				.disabled(true)
			}

			Section("Preferences") {
				HStack {
					VStack(alignment: .leading) {
						Text("Language")
						Text("TidalSwift follows the language macOS uses for it.")
							.font(.caption)
							.foregroundStyle(.secondary)
					}
					Spacer()
					Button("Open Language Settings") {
						if let url = URL(string: "x-apple.systempreferences:com.apple.Localization-Settings.extension") {
							NSWorkspace.shared.open(url)
						}
					}
				}

				Toggle(isOn: Binding(
					get: { launchesAtLogin },
					set: { setLaunchAtLogin($0) }
				)) {
					VStack(alignment: .leading) {
						Text("Startup")
						if let launchAtLoginError {
							Text(launchAtLoginError)
								.font(.caption)
								.foregroundStyle(.red)
						} else if SMAppService.mainApp.status == .requiresApproval {
							Text("Approve TidalSwift in System Settings ▸ General ▸ Login Items to finish turning this on.")
								.font(.caption)
								.foregroundStyle(.orange)
						} else {
							Text("Open TidalSwift automatically after you log into the computer")
								.font(.caption)
								.foregroundStyle(.secondary)
						}
					}
				}
			}
		}
		.formStyle(.grouped)
		.onAppear {
			launchesAtLogin = SMAppService.mainApp.status == .enabled
		}
	}

	private func setLaunchAtLogin(_ enabled: Bool) {
		do {
			if enabled {
				try SMAppService.mainApp.register()
			} else {
				try SMAppService.mainApp.unregister()
			}
			launchAtLoginError = nil
		} catch {
			launchAtLoginError = "Couldn't change this: \(error.localizedDescription)"
		}
		launchesAtLogin = SMAppService.mainApp.status == .enabled
	}
}

/// The artists and tracks blocked on this Mac, each with a way to take the block back.
private struct BlockedContentSheet: View {
	@Environment(\.dismiss) private var dismiss
	private let blocked = BlockedContent.shared

	var body: some View {
		VStack(alignment: .leading, spacing: 12) {
			Text("Blocked")
				.font(.title2)
			Text("Blocked artists and tracks are skipped when they come up in a queue.")
				.foregroundStyle(.secondary)

			if blocked.entries.isEmpty {
				ContentUnavailableView {
					Label("Nothing Blocked", systemImage: "nosign")
				} description: {
					Text("Use Block in an artist's or track's menu.")
				}
				.frame(maxWidth: .infinity, minHeight: 160)
			} else {
				List(blocked.entries) { entry in
					HStack {
						Image(systemName: entry.kind == .artist ? "person.fill" : "music.note")
							.foregroundStyle(.secondary)
						Text(entry.name)
						Spacer()
						Button("Unblock") {
							blocked.unblock(entry)
						}
					}
				}
				.frame(minHeight: 200)
			}

			HStack {
				Spacer()
				Button("Done") { dismiss() }
					.keyboardShortcut(.defaultAction)
			}
		}
		.padding(20)
		.frame(width: 440)
	}
}
