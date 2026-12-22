@testable import LoomDesktop
import XCTest

final class StringsTests: XCTestCase {
    func testStringsParserReadsLFAndCRLFRecords() throws {
        let records = [#""Title" = "Settings";"#, #""Count" = "One\nTwo";"#, #""City" = "東京";"#]
        let expected = ["Title": "Settings", "Count": "One\nTwo", "City": "東京"]
        for ending in ["\n", "\r\n"] {
            let text = records.joined(separator: ending)
            XCTAssertEqual(try Environment.parse(text), expected)
            XCTAssertEqual(try Environment.parse(text + ending), expected)
        }
        XCTAssertThrowsError(try Environment.parse(records.joined(separator: "\r\n") + "\r\n\"broken\""))
    }
}
