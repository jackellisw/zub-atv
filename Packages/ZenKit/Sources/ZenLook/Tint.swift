import Foundation

/// An sRGB colour taken from artwork, for backgrounds that wear the colour of what is on screen.
public struct Tint: Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// The colour most of an image is: pixels vote for their hue, each with its chroma, so greys
    /// and near-blacks barely count and a small vivid patch loses to a large muted area. The
    /// winning hue's pixels are averaged. An image with no colour to speak of gives its average grey.
    /// - Parameter rgba: the pixels as 8-bit red, green, blue and alpha, alpha ignored.
    public init(rgba: [UInt8]) {
        self = rgba.withUnsafeBufferPointer(Self.init(rgbaBuffer:))
    }

    /// Zero-copy variant for callers holding a raw RGBA pixel buffer (e.g. from a `CGContext`).
    public init(rgbaBuffer rgba: UnsafeBufferPointer<UInt8>) {
        let bins = 24
        var votes = [Double](repeating: 0, count: bins)
        var sums = [(Double, Double, Double)](repeating: (0, 0, 0), count: bins)
        var average = (0.0, 0.0, 0.0)
        let pixels = rgba.count / 4
        for p in 0..<pixels {
            let base = p &* 4
            let (r, g, b) = (Double(rgba[base]) / 255, Double(rgba[base &+ 1]) / 255, Double(rgba[base &+ 2]) / 255)
            average = (average.0 + r, average.1 + g, average.2 + b)
            let chroma = max(r, g, b) - min(r, g, b)
            guard chroma > 0.04 else { continue }
            let bin = min(bins - 1, Int(Self.hue(r, g, b) * Double(bins)))
            votes[bin] += chroma
            sums[bin] = (sums[bin].0 + r * chroma, sums[bin].1 + g * chroma, sums[bin].2 + b * chroma)
        }
        guard pixels > 0 else {
            self.init(red: 0, green: 0, blue: 0)
            return
        }
        // A hue split across two neighbouring bins still wins as one.
        let scored = votes.indices.map { votes[$0] + 0.5 * (votes[($0 + bins - 1) % bins] + votes[($0 + 1) % bins]) }
        let winner = scored.indices.max { scored[$0] < scored[$1] } ?? 0
        guard votes[winner] > 0.01 * Double(pixels) else {
            self.init(red: average.0 / Double(pixels), green: average.1 / Double(pixels), blue: average.2 / Double(pixels))
            return
        }
        let sum = sums[winner]
        self.init(red: sum.0 / votes[winner], green: sum.1 / votes[winner], blue: sum.2 / votes[winner])
    }

    /// The same hue at `brightness` (the largest component), with saturation held to `saturation`
    /// at most: how a colour from artwork becomes a background white text reads well on.
    public func toned(brightness: Double, saturation: Double) -> Tint {
        let top = max(red, green, blue)
        guard top > 0 else { return Tint(red: brightness, green: brightness, blue: brightness) }
        let current = (top - min(red, green, blue)) / top
        let kept = current > 0 ? min(current, saturation) / current : 0
        // Scale each component's distance below the top, then scale the whole to the new brightness.
        func channel(_ value: Double) -> Double { (1 - (1 - value / top) * kept) * brightness }
        return Tint(red: channel(red), green: channel(green), blue: channel(blue))
    }

    /// 0 up to 1, red at 0.
    private static func hue(_ r: Double, _ g: Double, _ b: Double) -> Double {
        let top = max(r, g, b), chroma = top - min(r, g, b)
        let sector: Double
        if top == r {
            sector = ((g - b) / chroma).truncatingRemainder(dividingBy: 6)
        } else if top == g {
            sector = (b - r) / chroma + 2
        } else {
            sector = (r - g) / chroma + 4
        }
        let hue = sector / 6
        return hue < 0 ? hue + 1 : hue
    }
}
