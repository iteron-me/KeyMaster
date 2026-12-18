import Foundation

enum HintGenerator {
    static let defaultAlphabet = [
        "A", "S", "D", "F", "J", "K", "L",
        "Q", "W", "E", "R", "U", "I", "O",
        "G", "H", "Z", "X", "C", "V", "B", "N", "M",
        "P", "T", "Y"
    ]

    /// Generates prefix-free hints so no single-letter hint can ever be shadowed by a two-letter hint.
    static func generate(count: Int, alphabet: [String] = defaultAlphabet) -> [String] {
        guard count > 0, !alphabet.isEmpty else {
            return []
        }

        let letterCount = alphabet.count
        if count <= letterCount {
            return Array(alphabet.prefix(count))
        }

        guard letterCount > 1 else {
            return [alphabet[0]]
        }

        let overflow = count - letterCount
        let reservedPrefixCount = min(letterCount, (overflow + letterCount - 2) / (letterCount - 1))
        let singleLetterCount = letterCount - reservedPrefixCount

        var hints: [String] = []
        hints.reserveCapacity(min(count, singleLetterCount + reservedPrefixCount * letterCount))

        for letter in alphabet.prefix(singleLetterCount) {
            hints.append(letter)
        }

        for first in alphabet.suffix(reservedPrefixCount) {
            for second in alphabet {
                hints.append(first + second)
                if hints.count == count {
                    return hints
                }
            }
        }

        return hints
    }
}
