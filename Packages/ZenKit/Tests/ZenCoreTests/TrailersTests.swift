import Foundation
import Testing
import ZenCore

private let youtube = URL(string: "https://www.youtube.com/watch?v=aqz-KE-bpKQ")!
private let vimeo = URL(string: "https://vimeo.com/798022")!

@Test func aTrailerFileOnTheServerComesFirst() {
    let trailers = Trailers(local: 1, remote: [youtube])
    #expect(trailers.playback { _ in true } == .server)
}

@Test func aWebTrailerOpensInTheFirstAppInstalled() {
    let trailers = Trailers(remote: [URL(string: "https://example.com/trailer")!, youtube, vimeo])
    #expect(trailers.playback { _ in true } == .app(URL(string: "youtube://https://www.youtube.com/watch?v=aqz-KE-bpKQ")!))
    #expect(trailers.playback { $0.scheme == "vimeo" } == .app(URL(string: "vimeo://video/798022")!))
}

@Test func noTrailerWhenNothingCanPlay() {
    #expect(Trailers().playback { _ in true } == nil)
    #expect(Trailers(remote: [youtube]).playback { _ in false } == nil, "no YouTube app, no button")
}

@Test func appLinksCoverTheWaysSitesWriteTheirPages() {
    let link = { TrailerApp.link(for: URL(string: $0)!)?.absoluteString }
    #expect(link("https://youtu.be/aqz-KE-bpKQ") == "youtube://https://www.youtube.com/watch?v=aqz-KE-bpKQ")
    #expect(link("https://m.youtube.com/watch?v=abc&t=10") == "youtube://https://www.youtube.com/watch?v=abc")
    #expect(link("http://youtube.com/watch?v=abc") == "youtube://https://www.youtube.com/watch?v=abc")
    #expect(link("https://www.youtube.com/channel/abc") == nil)
    #expect(link("https://player.vimeo.com/video/798022") == "vimeo://video/798022")
    #expect(link("https://vimeo.com/channels/staffpicks") == nil)
    #expect(link("https://notyoutube.com/watch?v=abc") == nil)
}
