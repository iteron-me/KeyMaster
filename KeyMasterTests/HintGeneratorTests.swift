import XCTest
@testable import KeyMaster

final class HintGeneratorTests: XCTestCase {
    func testGenerateUsesPrefixFreeSingleAndDoubleLetterHints() {
        let hints = HintGenerator.generate(count: 5, alphabet: ["A", "S", "D"])
        XCTAssertEqual(hints, ["A", "S", "DA", "DS", "DD"])
        assertPrefixFree(hints)
    }

    func testGenerateReturnsSingleLettersWhenWithinAlphabetSize() {
        XCTAssertEqual(
            HintGenerator.generate(count: 3, alphabet: ["A", "S", "D"]),
            ["A", "S", "D"]
        )
    }

    func testGenerateReturnsUniquePrefixFreeHintsForMaximum() {
        let hints = HintGenerator.generate(count: 120)

        XCTAssertEqual(hints.count, 120)
        XCTAssertEqual(Set(hints).count, 120)
        assertPrefixFree(hints)
    }

    func testGenerateHandlesEmptyInput() {
        XCTAssertEqual(HintGenerator.generate(count: 0), [])
        XCTAssertEqual(HintGenerator.generate(count: 5, alphabet: []), [])
    }

    private func assertPrefixFree(_ hints: [String], file: StaticString = #filePath, line: UInt = #line) {
        let set = Set(hints)
        for hint in hints where hint.count > 1 {
            let prefix = String(hint.dropLast())
            XCTAssertFalse(
                set.contains(prefix),
                "Hint \(hint) collides with prefix \(prefix)",
                file: file,
                line: line
            )
        }
    }
}
