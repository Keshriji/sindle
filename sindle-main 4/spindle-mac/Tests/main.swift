@testable import Spindle
import XCTest

final class LRCParserTests: XCTestCase {
    func testParsesTimedLyrics() {
        let result = LRC.parse("[ar:Demo]\n[00:12.50][01:02,3]Echo\n[00:02]Start\n[00:99]Ignore\n[00:03.125]Next")
        XCTAssertEqual(result.map(\.text), ["Start", "Next", "Echo", "Echo"])
        XCTAssertTrue(zip(result.map(\.time), [2.0, 3.125, 12.5, 62.3]).allSatisfy { abs($0.0 - $0.1) < 0.001 })
    }

    func testNoTimestampsIsEmpty() {
        XCTAssertTrue(LRC.parse("No timestamps").isEmpty)
    }
}
