//
//  PlayTrackerTests.swift
//  TidalSwiftLibTests
//

import XCTest
@testable import TidalSwiftLib

@MainActor
final class PlayTrackerTests: XCTestCase {
	/// One tick a second from `from` to `to`, returning the events that were not `.none`.
	private func listen(_ tracker: inout PlayTracker, from: Double = 0, to: Double, playing: Bool = true) -> [PlayTracker.Event] {
		var events: [PlayTracker.Event] = []
		for second in Int(from)...Int(to) {
			let event = tracker.observe(position: Double(second), playing: playing)
			if event != .none { events.append(event) }
		}
		return events
	}

	func testAPlayCountsAtHalfItsLength() {
		var tracker = PlayTracker(duration: 200)
		XCTAssertEqual(listen(&tracker, to: 99), [])
		XCTAssertEqual(listen(&tracker, from: 100, to: 101), [.reachedThreshold])
	}

	func testALongTrackCountsAtFourMinutes() {
		var tracker = PlayTracker(duration: 900)
		XCTAssertEqual(listen(&tracker, to: 239), [])
		XCTAssertEqual(listen(&tracker, from: 240, to: 241), [.reachedThreshold])
	}

	func testATrackOfThirtySecondsOrLessNeverCounts() {
		var tracker = PlayTracker(duration: 30)
		XCTAssertNil(tracker.threshold)
		XCTAssertEqual(listen(&tracker, to: 30), [])
	}

	func testPausedTimeDoesNotCount() {
		var tracker = PlayTracker(duration: 100)
		XCTAssertEqual(listen(&tracker, to: 40), [])
		XCTAssertEqual(listen(&tracker, from: 41, to: 80, playing: false), [])
		XCTAssertEqual(tracker.listened, 40, accuracy: 0.001)
	}

	func testSeekingForwardDoesNotCountAsListening() {
		var tracker = PlayTracker(duration: 200)
		XCTAssertEqual(listen(&tracker, to: 10), [])
		XCTAssertEqual(tracker.observe(position: 150, playing: true), .none)
		XCTAssertEqual(tracker.listened, 10, accuracy: 0.001)
	}

	func testItCountsOnceNotOnEveryTickAfterTheThreshold() {
		var tracker = PlayTracker(duration: 100)
		XCTAssertEqual(listen(&tracker, to: 90), [.reachedThreshold])
	}

	func testReplayingACountedTrackIsANewPlay() {
		var tracker = PlayTracker(duration: 100)
		XCTAssertEqual(listen(&tracker, to: 60), [.reachedThreshold])
		XCTAssertEqual(tracker.observe(position: 0, playing: true), .restarted)
		XCTAssertFalse(tracker.hasScrobbled)
		XCTAssertEqual(listen(&tracker, from: 1, to: 60), [.reachedThreshold])
	}
}
