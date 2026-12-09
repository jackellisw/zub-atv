import Testing
import ZenCore

// Sort names as Jellyfin writes them: lower case, a leading article already dropped.
private let grid = ["12 monkeys", "300", "alien", "amélie", "batman", "Brazil", "école", "zodiac"]

@Test func theRailListsOnlyTheLettersPresentWithSymbolsFirst() {
    #expect(LetterIndex(sortNames: grid).letters == ["#", "A", "B", "E", "Z"])
    #expect(LetterIndex(sortNames: []).letters == [])
}

@Test func aLetterJumpsToItsFirstTitleInTheGrid() {
    let index = LetterIndex(sortNames: grid)
    #expect(index.firstIndex(of: "#") == 0)
    #expect(index.firstIndex(of: "A") == 2)
    #expect(index.firstIndex(of: "B") == 4)
    #expect(index.firstIndex(of: "E") == 6)
    #expect(index.firstIndex(of: "Z") == 7)
    #expect(index.firstIndex(of: "C") == nil)
}

@Test func eachTitleKnowsItsRailLetter() {
    let index = LetterIndex(sortNames: grid)
    #expect(index.letter(at: 1) == "#")
    #expect(index.letter(at: 3) == "A")
    #expect(index.letter(at: 5) == "B")
    #expect(index.letter(at: 8) == nil)
}

@Test func accentsAndCaseFoldAndAnythingElseIsASymbol() {
    #expect(LetterIndex.letter(for: "Émile") == "E")
    #expect(LetterIndex.letter(for: "zulu") == "Z")
    #expect(LetterIndex.letter(for: "'71") == "#")
    #expect(LetterIndex.letter(for: "") == "#")
    #expect(LetterIndex.letter(for: "東京") == "#")
}
