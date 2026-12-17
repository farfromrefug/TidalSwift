//
//  PreferencesLibraryTab.swift
//  TidalSwift
//

import SwiftUI
import AppKit
import TidalSwiftLib

/// Where downloads live, how their folders are named and which format they are kept in.
///
/// Every setting here only decides where a file is and what it is. Whether a song counts as
/// downloaded depends on the offline store alone (it is keyed by TIDAL's track id), so an
/// album, a playlist, a radio and the Tracks screen always agree, whatever template is chosen.
struct PreferencesLibraryTab: View {
	@Environment(TidalSwiftAppModel.self) private var appModel

	@State private var root: URL = LibrarySettings.defaultRoot
	@State private var savedTemplate = LibraryTemplate.defaultText
	@State private var draftTemplate = LibraryTemplate.defaultText
	@State private var format: LibraryFormat = .original
	@State private var ffmpegPath = ""
	@State private var isMoving = false
	@State private var moveFailed = false

	private var offline: Offline {
		appModel.session.helpers.offline
	}

	private var status: LibraryStatus {
		offline.libraryStatus
	}

	private var draft: LibraryTemplate {
		LibraryTemplate(draftTemplate)
	}

	private var ffmpeg: URL? {
		LibraryToolchain.ffmpegURL(customPath: ffmpegPath.isEmpty ? nil : ffmpegPath)
	}

	/// The playing track makes the most telling example; without one, a stand-in.
	private var sample: TrackFields {
		if let track = appModel.player.queueInfo.currentItem?.track {
			return TrackFields(track: track)
		}
		return TrackFields(artist: "Zaho de Sagazan", albumArtist: "", album: "La symphonie des éclairs", year: "2023", disc: 1, track: 3, title: "Tristesse", id: 1)
	}

	var body: some View {
		Form {
			locationSection
			organisationSection
			formatSection
			statusSection
		}
		.formStyle(.grouped)
		.onAppear(perform: load)
	}

	// MARK: - Location

	private var locationSection: some View {
		Section("Location") {
			HStack {
				VStack(alignment: .leading, spacing: 2) {
					Text("Library folder")
					Text(root.path)
						.font(.caption)
						.foregroundStyle(.secondary)
						.lineLimit(1)
						.truncationMode(.middle)
						.textSelection(.enabled)
				}
				Spacer()
				if isMoving {
					ProgressView()
						.controlSize(.small)
				}
				Button("Choose…", action: chooseFolder)
					.disabled(isMoving)
				Button {
					NSWorkspace.shared.activateFileViewerSelecting([root])
				} label: {
					Image(systemName: "folder")
				}
				.help("Show in Finder")
			}
			if moveFailed {
				Text("The library couldn't be moved. Nothing was changed.")
					.font(.caption)
					.foregroundStyle(.red)
			}
			Text("Downloaded songs are saved here, organised as set below, one file per song. The folder can also hold music you added yourself: TidalSwift only touches files it downloaded, which it lists in .TidalSwift/library.json inside the folder.")
				.font(.caption)
				.foregroundStyle(.secondary)
		}
	}

	// MARK: - Folder organisation

	private var organisationSection: some View {
		Section {
			VStack(alignment: .leading, spacing: 6) {
				Text("Folder structure")
				TextField("", text: $draftTemplate, prompt: Text(LibraryTemplate.defaultText))
					.labelsHidden()
					.textFieldStyle(.roundedBorder)
					.font(.system(.body, design: .monospaced))
					.onSubmit(applyTemplate)
			}

			HStack {
				Menu("Insert") {
					ForEach(LibraryTemplate.tokens, id: \.name) { token in
						Button("{\(token.name)}  \(token.summary)") {
							draftTemplate += "{\(token.name)}"
						}
					}
					Divider()
					Button("Artist / Album / Track - Title") { draftTemplate = LibraryTemplate.defaultText }
					Button("Artist - Album / Track - Title") { draftTemplate = "{artist} - {album}/{track} - {title}" }
					Button("Album Artist / Album (Year) / Disc-Track Title") { draftTemplate = "{albumArtist}/{album} ({year})/{disc}-{track} {title}" }
				}
				.fixedSize()
				Spacer()
				Button("Apply", action: applyTemplate)
					.disabled(draftTemplate == savedTemplate || draft.problem != nil)
			}

			if let problem = draft.problem {
				Label(problem.localizedDescription, systemImage: "exclamationmark.triangle.fill")
					.font(.caption)
					.foregroundStyle(.orange)
			} else {
				VStack(alignment: .leading, spacing: 2) {
					Text("Example")
						.font(.caption)
						.foregroundStyle(.secondary)
					Text(draft.preview(for: sample, fileExtension: format.fileExtension ?? "m4a"))
						.font(.system(.callout, design: .monospaced))
						.textSelection(.enabled)
				}
			}
		} header: {
			Text("Organisation")
		} footer: {
			Text("A song gets the same path wherever you download it from, so it is saved once. Changing this moves the files already there.")
		}
	}

	// MARK: - Format

	private var formatSection: some View {
		Section {
			Picker("Format", selection: $format) {
				ForEach(LibraryFormat.allCases, id: \.self) { option in
					Text(option.title + (option.needsFFmpeg && ffmpeg == nil ? " (needs ffmpeg)" : ""))
						.tag(option)
				}
			}
			.onChange(of: format) { _, newValue in
				offline.updateLibrary(format: newValue)
			}

			if format.isLossy {
				Text("Lossless downloads are encoded to this format. Songs TIDAL only serves as AAC are encoded a second time, which costs quality.")
					.font(.caption)
					.foregroundStyle(.secondary)
			}
			if format != .original {
				Text("Dolby Atmos songs always keep their original file.")
					.font(.caption)
					.foregroundStyle(.secondary)
			}

			HStack {
				VStack(alignment: .leading, spacing: 2) {
					Text("ffmpeg")
					if let ffmpeg {
						Text(ffmpeg.path)
							.font(.caption)
							.foregroundStyle(.secondary)
							.lineLimit(1)
							.truncationMode(.middle)
					} else {
						Text("Not found. MP3 and Opus need it: brew install ffmpeg")
							.font(.caption)
							.foregroundStyle(.secondary)
					}
				}
				Spacer()
				Button("Choose…", action: chooseFFmpeg)
			}
		} header: {
			Text("Format")
		} footer: {
			Text("TIDAL serves AAC and FLAC, never MP3. Converting happens on this Mac after each download, and files already in the library are converted in place: the original is not kept. A lossy file can't be turned back into a lossless one.")
		}
	}

	// MARK: - Status

	@ViewBuilder
	private var statusSection: some View {
		Section("Library") {
			if status.isWorking {
				VStack(alignment: .leading, spacing: 4) {
					ProgressView(value: Double(status.completed), total: Double(max(status.total, 1)))
					Text("Organising \(status.completed) of \(status.total)…")
						.font(.caption)
						.foregroundStyle(.secondary)
				}
			} else {
				Text("\(offline.libraryCatalogCount) \(offline.libraryCatalogCount == 1 ? "song" : "songs") in the library" + (status.lastChangeCount > 0 ? " · updated \(status.lastChangeCount) \(status.lastChangeCount == 1 ? "file" : "files")" : ""))
					.font(.caption)
					.foregroundStyle(.secondary)
			}
			if status.keptInOtherFormat > 0 {
				HStack {
					Text("\(status.keptInOtherFormat) \(status.keptInOtherFormat == 1 ? "song stays" : "songs stay") in the format it was saved in: it can't be converted to \(format.title). Download it again to change that.")
						.font(.caption)
						.foregroundStyle(.orange)
					Spacer()
					Button("Download Again") {
						offline.redownloadForCurrentFormat()
					}
				}
			}
			if let error = status.lastError {
				Text(error)
					.font(.caption)
					.foregroundStyle(.red)
			}
			HStack {
				Text("Files the template or format would place differently are fixed on every sync; this does it now.")
					.font(.caption)
					.foregroundStyle(.secondary)
				Spacer()
				Button("Organise Now") {
					offline.reorganizeLibrary()
				}
				.disabled(status.isWorking)
				Button {
					NSWorkspace.shared.activateFileViewerSelecting([offline.libraryCatalogURL])
				} label: {
					Image(systemName: "list.bullet.rectangle")
				}
				.help("Show the list of downloaded songs (library.json)")
			}
		}
	}

	// MARK: - Actions

	private func load() {
		let settings = offline.librarySettings
		root = settings.root
		savedTemplate = settings.template.text
		draftTemplate = settings.template.text
		format = settings.format
		ffmpegPath = settings.ffmpegPath ?? ""
	}

	private func applyTemplate() {
		guard draft.problem == nil, draftTemplate != savedTemplate else { return }
		savedTemplate = draftTemplate
		offline.updateLibrary(template: draft)
	}

	private func chooseFolder() {
		let panel = NSOpenPanel()
		panel.canChooseFiles = false
		panel.canChooseDirectories = true
		panel.canCreateDirectories = true
		panel.allowsMultipleSelection = false
		panel.directoryURL = root.deletingLastPathComponent()
		panel.prompt = "Use Folder"
		panel.message = "Choose where TidalSwift keeps downloaded music. The library is moved there."
		guard panel.runModal() == .OK, let url = panel.url else { return }
		isMoving = true
		moveFailed = false
		Task {
			let moved = await offline.relocateLibrary(to: url)
			isMoving = false
			moveFailed = !moved
			if moved {
				root = url
			}
		}
	}

	private func chooseFFmpeg() {
		let panel = NSOpenPanel()
		panel.canChooseFiles = true
		panel.canChooseDirectories = false
		panel.allowsMultipleSelection = false
		panel.directoryURL = URL(fileURLWithPath: "/opt/homebrew/bin")
		panel.prompt = "Use ffmpeg"
		guard panel.runModal() == .OK, let url = panel.url else { return }
		ffmpegPath = url.path
		offline.updateLibrary(ffmpegPath: .some(url.path))
	}
}
