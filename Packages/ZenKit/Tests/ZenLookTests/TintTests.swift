import Testing
@testable import ZenLook

/// `count` pixels of one colour, as RGBA bytes.
private func pixels(_ r: UInt8, _ g: UInt8, _ b: UInt8, count: Int) -> [UInt8] {
    Array(repeating: [r, g, b, 255], count: count).flatMap { $0 }
}

@Test func aPictureTakesTheColourMostOfItIs() {
    // The owner's reference: a teal wash round a face, with a lot of near-black.
    let tint = Tint(rgba: pixels(60, 110, 115, count: 500) + pixels(10, 10, 12, count: 400) + pixels(200, 170, 150, count: 100))
    #expect(tint.green > tint.red && tint.blue > tint.red, "teal, not \(tint)")
    #expect(abs(tint.red - 60.0 / 255) < 0.02)
}

@Test func aLargeMutedAreaBeatsASmallVividPatch() {
    let tint = Tint(rgba: pixels(90, 100, 130, count: 900) + pixels(240, 20, 20, count: 60))
    #expect(tint.blue > tint.red, "the blue-grey covering the picture, not the red patch: \(tint)")
}

@Test func aGreyPictureGivesItsAverageGrey() {
    let tint = Tint(rgba: pixels(40, 40, 40, count: 50) + pixels(120, 120, 120, count: 50))
    #expect(abs(tint.red - 80.0 / 255) < 0.01)
    #expect(tint.red == tint.green && tint.green == tint.blue)
}

@Test func anEmptyPictureIsBlack() {
    #expect(Tint(rgba: []) == Tint(red: 0, green: 0, blue: 0))
}

@Test func tonedKeepsTheHueAtTheGivenBrightness() {
    let teal = Tint(red: 0.1, green: 0.8, blue: 0.7)
    let deep = teal.toned(brightness: 0.2, saturation: 0.5)
    #expect(abs(max(deep.red, deep.green, deep.blue) - 0.2) < 0.0001)
    #expect(deep.green > deep.blue && deep.blue > deep.red, "still teal: \(deep)")
    let saturation = (deep.green - deep.red) / deep.green
    #expect(abs(saturation - 0.5) < 0.0001)
    // A colour already less saturated than the cap keeps its own saturation.
    let muted = Tint(red: 0.5, green: 0.6, blue: 0.6).toned(brightness: 0.3, saturation: 0.9)
    #expect(abs((muted.green - muted.red) / muted.green - 1.0 / 6) < 0.0001)
}
