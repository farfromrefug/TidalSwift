//
//  PlayTracker.swift
//  TidalSwiftLib
//

import Foundation

/// Decides when a play counts, by the scrobbling convention: the track is longer than 30 seconds and
/// has been listened to for half its length or four minutes, whichever comes first.
///
/// Listening is accumulated from position ticks rather than read off the clock, so time spent
/// paused, buffering or after a seek does not count.
public struct PlayTracker {
	public enum Event: Equatable {
		case none
		/// The play has been listened to long enough to scrobble.
		case reachedThreshold
		/// The track began again from the start, so this is a new play of it.
		case restarted
	}

	public static let minimumDuration = 30.0
	public static let maximumThreshold = 240.0
	/// The largest position step between two ticks that still reads as listening, not a seek.
	static let maximumContiguousStep = 3.0

	public let duration: Double
	public private(set) var listened = 0.0
	public private(set) var hasScrobbled = false
	private var lastPosition: Double?

	public init(duration: Double) {
		self.duration = duration
	}

	/// Seconds of listening a play needs, or nil when the track is too short to scrobble.
	public var threshold: Double? {
		Self.threshold(forDuration: duration)
	}

	public static func threshold(forDuration duration: Double) -> Double? {
		guard duration > minimumDuration else { return nil }
		return min(duration / 2, maximumThreshold)
	}

	public mutating func observe(position: Double, playing: Bool) -> Event {
		defer { lastPosition = position }
		guard let last = lastPosition else { return .none }

		// Back to the start after a counted play: the same track again (repeat one, or a replay).
		if hasScrobbled, position < 5, last - position > Self.maximumContiguousStep {
			listened = 0
			hasScrobbled = false
			return .restarted
		}

		guard playing, !hasScrobbled, let threshold else { return .none }
		let step = position - last
		guard step > 0, step <= Self.maximumContiguousStep else { return .none }
		listened += step
		if listened >= threshold {
			hasScrobbled = true
			return .reachedThreshold
		}
		return .none
	}
}
