# Artwork quality on a 4K TV

Measured 2026-12-09 on the Apple TV 4K (3rd generation) simulator, which draws 1920x1080 points at a scale of 2, against the local Jellyfin 12.4 test servers. The goal: every image decoded with at least as many pixels as it covers on screen, a focused card included, without raising memory.

## The check

Debug builds check every artwork view, TMDB image and grid cell against its size on screen (`App/Sources/Shared/ImageCheck.swift`). An image the app asked too few pixels for is logged once (`category == "image-check"`) and, with `-image-check`, counted in a corner of the screen. `ImageQualityUITests` walks Home, the Movies page, the full grid and a details page in Zen, Cinema, Compact and Paramount+ Style, and the 425-movie grid and a details page with a logo, and fails on any such image. An image whose source has fewer pixels (the test servers' 1920-wide backdrops and 800-wide logos) is counted apart and allowed.

Before the change (decoded vs needed, in pixels):

| Image | Decoded | Needed | Short by |
| --- | --- | --- | --- |
| Grid poster, Zen (240 pt, lift) | 480x720 | 534x801 | 1.11x |
| Grid landscape card, Cinema (394 pt, lift) | 788x443 | 868x488 | 1.10x |
| Wide card, Paramount+ Style (425 pt, border) | 850x478 | 906x453 | 1.07x |
| Details backdrop | 1920x1080 | 3840x2160 | 2.00x |
| Details logo (640 pt wide at most) | 1200 wide | 1280 wide | 1.07x |
| Home poster, Zen (200 pt, lift) | 400x600 | 456x684 | 1.14x |
| Home poster, Compact (160 pt, lift) | 320x480 | 376x564 | 1.18x |

After: none short on any of those screens.

The focused Test Pattern poster in the Zen grid, before and after, both at quality 96 (`docs/screenshots/image-quality/`): `focused-poster-1to1.png` at 1:1, and `focused-poster-detail-4x.png`, a 200 px patch enlarged 4 times with nearest neighbour. Mean difference between neighbouring pixels, a rough measure of sharpness, rose from 11.5 to 12.4 over the poster and from 40.5 to 44.9 in the patch.

## How much the lift grows a card

From screenshots, unfocused against focused: the lift grows a card's longer side by 42 points, whatever its size, in SwiftUI's `hoverEffect(.highlight)` and UIKit's `adjustsImageWhenAncestorFocused` alike. Posters 160, 200 and 240 points wide grow 1.18, 1.14 and 1.11 times; landscape cards 340, 394 and 420 points wide 1.12, 1.10 and 1.10 times. `liftScale(_:)` in `Cards.swift` encodes it; the grid check measures the focused frame on screen, so a wrong figure fails the test.

## JPEG quality

Jellyfin's default is quality 100: a request without `quality` returns the same bytes as `quality=100`. A request at or above the source's width returns the stored file untouched, at any quality.

Bytes for one poster resized to 640 px wide (the Zen grid's focused size):

| Source | q90 | q96 | q100 |
| --- | --- | --- | --- |
| Test server poster, Jellyfin's encoder | 51 KB | 74 KB | 109 KB |
| Three real TMDB posters, libjpeg-turbo | 94-202 KB | 147-290 KB | 261-498 KB |
| SSIM against the lossless resize, real posters | 0.910-0.966 | 0.944-0.980 | 0.975-0.990 |

The app asks for 96: it goes about half the way from 90 to 100 in SSIM for 1.4 to 1.7 times the bytes of 90, where 100 costs 1.5 to 1.8 times 96 again. WebP at 96 was half the size of JPEG at 96, but decodes in software; not worth it on a LAN.

The on-disk artwork cache now names files after the request URL (path and query), so a changed quality fetches anew instead of serving the old files.

## Memory

Scrolling the 425-movie grid (scripts/perf-ui.sh's test, Release build), sampled once a second:

| | Before | After |
| --- | --- | --- |
| Decoded images (`CG Raster Data`), median / max | 276 / 292 MB | 277 / 297 MB |
| `phys_footprint` median, first browse / later session | 82 / 60 MB | 83 / 60 MB |
| One decoded Zen grid poster | 1.38 MB | 1.71 MB |

Decoded memory stays at the artwork cache's 256 MB cost limit plus what is on screen; the limit now holds about 150 grid posters instead of 185. The simulator leaves decoded images out of `phys_footprint`, so that figure barely moves either way.
