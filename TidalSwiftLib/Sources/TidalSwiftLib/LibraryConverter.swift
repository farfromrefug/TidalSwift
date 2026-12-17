//
//  LibraryConverter.swift
//  TidalSwiftLib
//
//  Copyright © 2026 TidalSwift Contributors. All rights reserved.
//

import Foundation
import AVFoundation

/// Turns a stored file into one of the library formats.
///
/// ffmpeg does the work whenever it is installed, because it writes the tags and the cover in
/// the same pass and handles every format. Without it, FLAC, ALAC and AAC are written with
/// AVFoundation and tagged afterwards by the tag writers; MP3 and Opus need ffmpeg.
nonisolated enum LibraryConverter {
	enum ConversionError: Error, LocalizedError {
		case ffmpegMissing(LibraryFormat)
		case ffmpegFailed(String)
		case noAudioTrack
		case readerFailed(String)
		case writerFailed(String)

		var errorDescription: String? {
			switch self {
			case .ffmpegMissing(let format): "\(format.title) needs ffmpeg, which was not found."
			case .ffmpegFailed(let message): "ffmpeg failed: \(message)"
			case .noAudioTrack: "The stored file has no audio track."
			case .readerFailed(let message): "Couldn't read the stored file: \(message)"
			case .writerFailed(let message): "Couldn't write the converted file: \(message)"
			}
		}
	}

	/// Converts `source` to `destination`, writing through a partial file so a failed run leaves
	/// nothing behind that looks finished.
	@concurrent
	static func convert(source: URL, destination: URL, format: LibraryFormat, tags: AudioTags, ffmpeg: URL?, trackId: Int? = nil) async throws {
		guard let fileExtension = format.fileExtension else { return }
		let directory = destination.deletingLastPathComponent()
		try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
		let partial = directory.appendingPathComponent(".partial-\(UUID().uuidString).\(fileExtension)")
		defer { try? FileManager.default.removeItem(at: partial) }

		if let ffmpeg {
			try await runFFmpeg(ffmpeg, source: source, output: partial, format: format, tags: tags, trackId: trackId)
		} else if format.needsFFmpeg {
			throw ConversionError.ffmpegMissing(format)
		} else {
			try await convertNatively(source: source, output: partial, format: format)
			try await tagNatively(partial, tags: tags, format: format)
		}
		if FileManager.default.fileExists(atPath: destination.path) {
			try FileManager.default.removeItem(at: destination)
		}
		try FileManager.default.moveItem(at: partial, to: destination)
	}

	// MARK: - ffmpeg

	/// The encoder arguments for a format.
	private static func codecArguments(for format: LibraryFormat) -> [String] {
		switch format {
		case .original: []
		case .flac: ["-c:a", "flac"]
		case .alac: ["-c:a", "alac", "-f", "ipod"]
		case .aac256: ["-c:a", "aac", "-b:a", "256k", "-f", "ipod"]
		case .mp3V0: ["-c:a", "libmp3lame", "-q:a", "0", "-ar", "44100", "-id3v2_version", "3"]
		case .mp3320: ["-c:a", "libmp3lame", "-b:a", "320k", "-ar", "44100", "-id3v2_version", "3"]
		case .opus160: ["-c:a", "libopus", "-b:a", "160k", "-f", "opus"]
		}
	}

	/// The arguments for one conversion; separate from running it so a test can check them.
	/// `trackId` is written as a tag, so the file says which TIDAL track it is.
	static func ffmpegArguments(source: URL, output: URL, format: LibraryFormat, tags: AudioTags, coverFile: URL?, trackId: Int? = nil) -> [String] {
		var arguments = ["-y", "-v", "error", "-nostdin", "-i", source.path]
		let embedsCover = coverFile != nil && format != .opus160
		if let coverFile, embedsCover {
			arguments += ["-i", coverFile.path]
		}
		arguments += ["-map", "0:a:0"]
		if embedsCover {
			arguments += ["-map", "1:v:0", "-c:v", "copy", "-disposition:v:0", "attached_pic"]
		} else {
			arguments += ["-vn"]
		}
		arguments += codecArguments(for: format)
		arguments += ["-map_metadata", "-1"]
		var pairs = metadataPairs(for: tags, format: format)
		if let trackId { pairs.append(("TIDAL_TRACK_ID", String(trackId))) }
		for (key, value) in pairs {
			arguments += ["-metadata", "\(key)=\(value)"]
		}
		arguments.append(output.path)
		return arguments
	}

	/// The arguments for converting a file that is already tagged: the tags and the cover are
	/// carried over rather than written again.
	static func ffmpegArgumentsKeepingTags(source: URL, output: URL, format: LibraryFormat, trackId: Int?) -> [String] {
		var arguments = ["-y", "-v", "error", "-nostdin", "-i", source.path, "-map", "0:a:0"]
		if format != .opus160 {
			arguments += ["-map", "0:v:0?", "-c:v", "copy", "-disposition:v:0", "attached_pic"]
		} else {
			arguments += ["-vn"]
		}
		arguments += codecArguments(for: format)
		arguments += ["-map_metadata", "0"]
		if let trackId { arguments += ["-metadata", "TIDAL_TRACK_ID=\(trackId)"] }
		arguments.append(output.path)
		return arguments
	}

	private static func metadataPairs(for tags: AudioTags, format: LibraryFormat) -> [(String, String)] {
		var pairs: [(String, String)] = [("title", tags.title), ("album", tags.album)]
		if let artist = tags.artist { pairs.append(("artist", artist)) }
		if let albumArtist = tags.albumArtist { pairs.append(("album_artist", albumArtist)) }
		if let date = tags.releaseDate { pairs.append(("date", date)) }
		if let copyright = tags.copyright { pairs.append(("copyright", copyright)) }
		if let isrc = tags.isrc, !isrc.isEmpty { pairs.append(("isrc", isrc)) }
		let slashPairs = format == .mp3V0 || format == .mp3320 || format == .alac || format == .aac256
		if slashPairs {
			pairs.append(("track", tags.trackTotal.map { "\(tags.trackNumber)/\($0)" } ?? "\(tags.trackNumber)"))
			pairs.append(("disc", tags.discTotal.map { "\(tags.discNumber)/\($0)" } ?? "\(tags.discNumber)"))
		} else {
			pairs.append(("track", "\(tags.trackNumber)"))
			pairs.append(("disc", "\(tags.discNumber)"))
			if let total = tags.trackTotal { pairs.append(("tracktotal", "\(total)")) }
			if let total = tags.discTotal { pairs.append(("disctotal", "\(total)")) }
		}
		if tags.isCompilation { pairs.append(("compilation", "1")) }
		return pairs
	}

	private static func runFFmpeg(_ ffmpeg: URL, source: URL, output: URL, format: LibraryFormat, tags: AudioTags, trackId: Int?) async throws {
		var coverFile: URL?
		if let cover = tags.cover {
			let file = output.deletingLastPathComponent().appendingPathComponent(".partial-cover-\(UUID().uuidString).jpg")
			try cover.write(to: file)
			coverFile = file
		}
		defer { coverFile.map { try? FileManager.default.removeItem(at: $0) } }

		try await run(ffmpeg, arguments: ffmpegArguments(source: source, output: output, format: format, tags: tags, coverFile: coverFile, trackId: trackId))
	}

	/// Converts a file that already carries its tags, keeping them and the cover.
	@concurrent
	static func convertKeepingTags(source: URL, destination: URL, format: LibraryFormat, ffmpeg: URL, trackId: Int?) async throws {
		guard let fileExtension = format.fileExtension else { return }
		let directory = destination.deletingLastPathComponent()
		try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
		let partial = directory.appendingPathComponent(".partial-\(UUID().uuidString).\(fileExtension)")
		defer { try? FileManager.default.removeItem(at: partial) }
		try await run(ffmpeg, arguments: ffmpegArgumentsKeepingTags(source: source, output: partial, format: format, trackId: trackId))
		if FileManager.default.fileExists(atPath: destination.path) {
			try FileManager.default.removeItem(at: destination)
		}
		try FileManager.default.moveItem(at: partial, to: destination)
	}

	private static func run(_ ffmpeg: URL, arguments: [String]) async throws {
		let process = Process()
		process.executableURL = ffmpeg
		process.arguments = arguments
		let errorPipe = Pipe()
		process.standardError = errorPipe
		process.standardOutput = FileHandle.nullDevice

		try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
			process.terminationHandler = { finished in
				let message = String(data: errorPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
				if finished.terminationStatus == 0 {
					continuation.resume()
				} else {
					continuation.resume(throwing: ConversionError.ffmpegFailed(String(message.suffix(400))))
				}
			}
			do {
				try process.run()
			} catch {
				continuation.resume(throwing: error)
			}
		}
	}

	// MARK: - AVFoundation

	/// Decodes the stored file and writes it in the target format without ffmpeg.
	private static func convertNatively(source: URL, output: URL, format: LibraryFormat) async throws {
		let asset = AVURLAsset(url: source)
		guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
			throw ConversionError.noAudioTrack
		}
		let descriptions = try await track.load(.formatDescriptions)
		let basic = descriptions.first.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee }
		let sampleRate = basic?.mSampleRate ?? 44100
		let channels = max(1, Int(basic?.mChannelsPerFrame ?? 2))
		let bitDepth = sourceBitDepth(basic)

		let reader = try AVAssetReader(asset: asset)
		let readerOutput = AVAssetReaderTrackOutput(track: track, outputSettings: [
			AVFormatIDKey: kAudioFormatLinearPCM,
			AVLinearPCMBitDepthKey: bitDepth,
			AVLinearPCMIsFloatKey: false,
			AVLinearPCMIsBigEndianKey: false,
			AVLinearPCMIsNonInterleaved: false
		])
		reader.add(readerOutput)
		guard reader.startReading() else {
			throw ConversionError.readerFailed(reader.error?.localizedDescription ?? "unknown error")
		}

		switch format {
		case .flac:
			try writeFLAC(from: readerOutput, reader: reader, to: output, sampleRate: sampleRate, channels: channels, bitDepth: bitDepth)
		case .alac, .aac256:
			try await writeM4A(from: readerOutput, reader: reader, to: output, format: format, sampleRate: sampleRate, channels: channels, bitDepth: bitDepth)
		default:
			throw ConversionError.ffmpegMissing(format)
		}
	}

	/// The bit depth the source holds: FLAC says so in its format flags, anything else decodes at 16.
	private static func sourceBitDepth(_ basic: AudioStreamBasicDescription?) -> Int {
		guard let basic else { return 16 }
		if basic.mFormatID == kAudioFormatFLAC {
			switch basic.mFormatFlags {
			case 1: return 16
			case 2: return 24
			case 3: return 24
			case 4: return 32
			default: return basic.mBitsPerChannel > 0 ? Int(basic.mBitsPerChannel) : 16
			}
		}
		if basic.mFormatID == kAudioFormatAppleLossless {
			switch basic.mFormatFlags {
			case 1: return 16
			case 2: return 20
			case 3: return 24
			case 4: return 32
			default: return 16
			}
		}
		return 16
	}

	private static func writeFLAC(from readerOutput: AVAssetReaderTrackOutput, reader: AVAssetReader, to output: URL, sampleRate: Double, channels: Int, bitDepth: Int) throws {
		let settings: [String: Any] = [
			AVFormatIDKey: kAudioFormatFLAC,
			AVSampleRateKey: sampleRate,
			AVNumberOfChannelsKey: channels,
			AVEncoderBitDepthHintKey: bitDepth
		]
		let file = try AVAudioFile(forWriting: output, settings: settings, commonFormat: .pcmFormatInt32, interleaved: false)
		while let buffer = readerOutput.copyNextSampleBuffer() {
			guard let pcmBuffer = pcmBuffer(from: buffer, bitDepth: bitDepth, sampleRate: sampleRate, channels: channels, targetFormat: file.processingFormat) else { continue }
			try file.write(from: pcmBuffer)
		}
		if reader.status == .failed {
			throw ConversionError.readerFailed(reader.error?.localizedDescription ?? "unknown error")
		}
	}

	/// Copies a decoded sample buffer into a buffer of the writer's own format.
	private static func pcmBuffer(from sample: CMSampleBuffer, bitDepth: Int, sampleRate: Double, channels: Int, targetFormat: AVAudioFormat) -> AVAudioPCMBuffer? {
		guard let block = CMSampleBufferGetDataBuffer(sample) else { return nil }
		let frames = AVAudioFrameCount(CMSampleBufferGetNumSamples(sample))
		guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: frames) else { return nil }
		buffer.frameLength = frames
		let length = CMBlockBufferGetDataLength(block)
		var data = Data(count: length)
		let copied = data.withUnsafeMutableBytes { pointer -> Bool in
			guard let base = pointer.baseAddress else { return false }
			return CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: base) == kCMBlockBufferNoErr
		}
		guard copied, let channelData = buffer.int32ChannelData else { return nil }
		let bytesPerSample = bitDepth / 8
		let frameCount = Int(frames)
		data.withUnsafeBytes { raw in
			for frame in 0..<frameCount {
				for channel in 0..<channels {
					let offset = (frame * channels + channel) * bytesPerSample
					var value: Int32 = 0
					switch bytesPerSample {
					case 2:
						value = Int32(raw.loadUnaligned(fromByteOffset: offset, as: Int16.self)) << 16
					case 3:
						let b0 = Int32(raw[offset]), b1 = Int32(raw[offset + 1]), b2 = Int32(raw[offset + 2])
						value = (b2 << 24) | (b1 << 16) | (b0 << 8)
					default:
						value = raw.loadUnaligned(fromByteOffset: offset, as: Int32.self)
					}
					if channel < Int(targetFormat.channelCount) {
						channelData[channel][frame] = value
					}
				}
			}
		}
		return buffer
	}

	private static func writeM4A(from readerOutput: AVAssetReaderTrackOutput, reader: AVAssetReader, to output: URL, format: LibraryFormat, sampleRate: Double, channels: Int, bitDepth: Int) async throws {
		let writer = try AVAssetWriter(outputURL: output, fileType: .m4a)
		var settings: [String: Any] = [
			AVSampleRateKey: sampleRate,
			AVNumberOfChannelsKey: channels
		]
		if format == .alac {
			settings[AVFormatIDKey] = kAudioFormatAppleLossless
			settings[AVEncoderBitDepthHintKey] = min(bitDepth, 24)
		} else {
			settings[AVFormatIDKey] = kAudioFormatMPEG4AAC
			settings[AVEncoderBitRateKey] = 256_000
		}
		let input = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
		writer.add(input)
		guard writer.startWriting() else {
			throw ConversionError.writerFailed(writer.error?.localizedDescription ?? "unknown error")
		}
		writer.startSession(atSourceTime: .zero)

		nonisolated(unsafe) let unsafeInput = input
		nonisolated(unsafe) let unsafeOutput = readerOutput
		await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
			let queue = DispatchQueue(label: "io.hosh.TidalSwift.convert")
			unsafeInput.requestMediaDataWhenReady(on: queue) {
				while unsafeInput.isReadyForMoreMediaData {
					if let sample = unsafeOutput.copyNextSampleBuffer() {
						if !unsafeInput.append(sample) {
							unsafeInput.markAsFinished()
							continuation.resume()
							return
						}
					} else {
						unsafeInput.markAsFinished()
						continuation.resume()
						return
					}
				}
			}
		}
		await writer.finishWriting()
		if writer.status != .completed {
			throw ConversionError.writerFailed(writer.error?.localizedDescription ?? "unknown error")
		}
		if reader.status == .failed {
			throw ConversionError.readerFailed(reader.error?.localizedDescription ?? "unknown error")
		}
	}

	/// ffmpeg writes tags itself; the AVFoundation route tags the finished file.
	private static func tagNatively(_ url: URL, tags: AudioTags, format: LibraryFormat) async throws {
		switch format {
		case .flac:
			try await FLACTagWriter.write(tags, to: url)
		case .alac, .aac256:
			try await MP4TagWriter.write(tags, to: url)
		default:
			break
		}
	}
}
