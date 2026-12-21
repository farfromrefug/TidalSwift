//
//  ArtistStringTests.swift
//  TidalSwiftLibTests
//

import XCTest
@testable import TidalSwiftLib

@MainActor
final class ArtistStringTests: XCTestCase {
	private func contributor(_ id: Int, _ name: String) -> Contributor {
		Contributor(id: id, name: name)
	}

	func testCreditsAreJoinedWithCommasAndAnAmpersand() {
		let names = [contributor(1, "Joachim Pastor"), contributor(2, "Joris Delacroix"), contributor(3, "Teho")]
		XCTAssertEqual(names.formContributorString(), "Joachim Pastor, Joris Delacroix & Teho")
	}

	func testACreditWithNoNameLeavesNoStraySeparator() {
		let names = [contributor(0, ""), contributor(1, "Joachim Pastor"), contributor(2, "Teho")]
		XCTAssertEqual(names.formContributorString(), "Joachim Pastor & Teho")
	}

	func testALoneNamedCreditBesideAnEmptyOneHasNoAmpersand() {
		let names = [contributor(0, " "), contributor(1, "Teho")]
		XCTAssertEqual(names.formContributorString(), "Teho")
	}
}
