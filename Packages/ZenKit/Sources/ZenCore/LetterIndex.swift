import Foundation

/// The A–Z rail beside a grid sorted by name: the first letters present, in the grid's order,
/// and where each one starts. Built from sort names, which the server has already stripped
/// of a leading "The" or "A".
public struct LetterIndex: Equatable, Sendable {
    /// "#" for titles that start with a digit or symbol, then the letters "A" to "Z" that start a title.
    public let letters: [Character]
    /// The first letter of each title, in the grid's order.
    private let letterAt: [Character]
    private let starts: [Character: Int]

    public init(sortNames: [String]) {
        letterAt = sortNames.map(Self.letter)
        var starts: [Character: Int] = [:]
        for (index, letter) in letterAt.enumerated() where starts[letter] == nil {
            starts[letter] = index
        }
        self.starts = starts
        letters = starts.keys.sorted { ($0 == "#" ? 0 : 1, $0) < ($1 == "#" ? 0 : 1, $1) }
    }

    /// Where the grid's first title under `letter` is.
    public func firstIndex(of letter: Character) -> Int? { starts[letter] }

    /// The rail letter of the title at `index` in the grid.
    public func letter(at index: Int) -> Character? {
        letterAt.indices.contains(index) ? letterAt[index] : nil
    }

    /// "A" to "Z" by the name's first character, accents and case folded; "#" otherwise.
    public static func letter(for sortName: String) -> Character {
        guard let first = sortName.first else { return "#" }
        let folded = String(first).folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).uppercased()
        guard folded.count == 1, let letter = folded.first, ("A"..."Z").contains(letter) else { return "#" }
        return letter
    }
}
