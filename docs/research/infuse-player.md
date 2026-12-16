# Infuse's player, and what this player takes from it

Issue #55 asks for a player revamp modelled on Infuse 8 for tvOS. This page records what Infuse's player does, which parts this app took, and which it left out and why. The design is in `PlayerControls` (the overlay's state machine) and `PlayerPanel` (the options panel's table), both in `Packages/ZenKit/Sources/ZenPlayer/`.

## Sources and confidence

The Infuse facts come from Firecore's support pages and release notes: [Playback Controls](https://support.firecore.com/hc/en-us/articles/215564857-Playback-Controls), [Using Subtitles](https://support.firecore.com/hc/en-us/articles/215654577-Using-Subtitles), [Settings Overview](https://support.firecore.com/hc/en-us/articles/217534437-Settings-Overview) and [release notes](https://firecore.com/releases). Firecore does not document layout, sizes or tab order. Layout and tab order follow tvOS 26's Liquid Glass and Apple's own player instead. The options panel's sizes are measured, as below.

## What Infuse does

- At rest, Infuse shows the video and subtitles only. The playback stats overlay stays up if the viewer turned it on.
- A click on select toggles pause and shows the scrubber with elapsed and remaining time.
- Holding select plays at double speed until it is let go (8.3.2).
- A click on the left or right edge skips 10 seconds. With chapter skip on, it jumps a chapter instead. Holding the edge fast-forwards or rewinds.
- A swipe down opens a tabbed options panel. Its tabs are Info, Subtitles, Audio, Video and Chapters.
- Subtitles has the track list, a time offset and subtitle styling. Audio has the track list, audio delay and volume boost.
- Video has zoom, playback speed, deinterlacing, ambient mode and the stats toggle.
- Chapters lists chapter names and times as text.
- The stats overlay (8.3.3) shows video codec, resolution, frame rate, bit depth, HDR format and bitrate.
- Skip Intro and Skip Credits come from server markers. Infuse can also skip them automatically.

## Measured sizes

Measured on 2026-12-16 from two pictures in Firecore's [Infuse 8 announcement thread](https://community.firecore.com/t/51308): Firecore's own capture of the player, and a viewer's photo of the open panel. Sizes are in points on a 1920-point-wide screen, found by fitting the system font to the width of known words. The photo's are within a point or two.

| Part | Infuse 8 | Here |
|---|---|---|
| Tab names | 31, semibold | 31, semibold |
| Focused tab's height | 73 | 72 |
| Row text | 32 | 31 |
| Column titles | 22 to 23 | 23 |
| Panel width | 1760, the safe area | 1760 |

Rows here are taller than Infuse's, 88 against 52, because each has a second line for the track's format.

## What this player takes

| Infuse feature | Here |
|---|---|
| Nothing on screen at rest | `ControlsMode.hidden` |
| Click toggles pause and shows the scrubber | `.select` acts when let go. A click toggles pause and moves to `.scrubber` |
| Hold select for double speed | A hold past 0.4 s while playing sends `PlayerCommand.doubleSpeed(true)`, and letting go returns to the chosen speed |
| Subtitle offset and audio delay | Steppers in Subtitles and Audio, 0.1 s and 0.05 s a press. mpv only: AVPlayer cannot shift either, so the row is left out |
| Zoom and playback speed | Video tab. Zoom (fit, fill, stretch) is kept in `PlayerSettings`. Speed, offset and delay reset for each file |
| Elapsed and remaining time | Below the progress track, with the play state |
| Click left or right skips 10 seconds, or a chapter | Chapters tab, **Left and Right Clicks**. The choice is kept in `PlayerSettings.clickSkipsChapters` |
| Swipe down opens a tabbed panel | `ControlsMode.panel(PanelTab)`. Down opens it on the tab last shown. Back, or up past the tabs, closes it |
| Inline track pickers | Subtitles and Audio tabs. A choice applies at once and the panel stays open |
| Chapter list | Chapters tab. Each card shows a trickplay frame where the server has one. Infuse shows text only |
| Stats overlay toggle in Video | Video tab, **Playback Stats** |

This player also adds three things Infuse lacks. The scrubber shows when playback ends, as **Ends at**. Chapter marks sit on the progress track. The scrub preview names the chapter it is in.

## What this player leaves out

- Subtitle styling. mpv and AVPlayer style subtitles differently, and no Settings row exists to keep a style. It needs its own issue.
- OpenSubtitles downloads. They need an account and a network client this app does not have.
- Volume boost, center channel boost, deinterlacing and AI upscaling. They are mpv filters with no AVPlayer equivalent, and no viewer has asked for them.
- Ambient mode. It needs a second render pass over the letterbox bars.
- Automatic skip of intros and credits. The Skip Intro card stays manual. Automatic skip needs a Settings row (issue #52).
- Next and previous video on edge clicks. The Next Episode card already covers the common case.
- The plot synopsis in Info. `PlaybackSource` has no overview, and `ZenCore` is outside this change.

## How input maps to modes

`PlayerControls` holds one `ControlsMode` and turns each remote input into a new mode and a list of `PlayerCommand`s. The screen never decides anything.

| Mode | Select | Left or right | Down | Up | Back |
|---|---|---|---|---|---|
| `hidden` | toggle pause, show scrubber | skip, or scrub when held | open panel | none | leave the player |
| `scrubber` | toggle pause | skip, or scrub when held | open panel | hide | hide |
| `scrubbing` | seek and play | step the target | none | none | cancel the scrub |
| `panel(tab)` | the focused row | focus moves | focus moves | close, from the tabs | close |

A Skip Intro or Next Episode card takes select and Back first.
