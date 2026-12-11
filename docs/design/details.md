# Details page: cinema first, the rest on demand

Issue #76. The owner rejected the Infuse-style page from #45 as bloated: "You shouldn't be able
to see the More Like This or anything until you go down. There should only be the big backdrop,
with cleanly placed buttons, in a modern minimalistic style."

Claude Opus and Gemini Neon High argued this spec out over two rounds. It is Gemini's section 3
from round 1, with round 2's diff applied: three scroll stages, the hero lockup as the live
episode readout (the round 1 "Focused Episode Inspector" is gone), a Stage 1 reading scrim, at
most 3 hero ratings inline, 1 genre in the hero, and a meta row up to 960 pt. "As built" at the
end lists where the app differs and why.

## Canvas and margins (1920 × 1080 pt)

- Safe margins: `x = 80 pt` left and right (usable width 1760 pt).
- Hero viewport: `.containerRelativeFrame(.vertical)`, the full 1080 pt. Nothing below the fold
  shows in Stage 0.
- Hero lockup: bottom-leading at `x = 80`, bottom edge at `y = 1000` (80 pt bottom padding,
  which leaves room under the buttons for their focus captions). Text up to 840 pt wide
  (`x = 80..920`); the meta row up to 960 pt.

## Stages

`DetailsStage` is one enum: `.hero`, `.episodes` (shows only), `.below`. Focus sets it.

| Stage | What is on screen | Backdrop |
| --- | --- | --- |
| `.hero` | The backdrop and the lockup at its bottom left, nothing else | Two-layer scrim under the lockup; top half and right untouched |
| `.episodes` | The lockup lifted above the season tabs and episode strip, describing the focused episode | Unblurred, with the Stage 1 reading scrim crossfaded in (0.30 s) |
| `.below` | Cast & Crew, More Like This, About and the file | Pre-blurred `BlurredArtwork` under `theme.background` at 0.84 (0.35 s) |

Movies go straight from `.hero` to `.below`.

## Backdrop and scrims (`.backdrop` look)

- Full-bleed 1920 × 1080 `ArtworkView`, `.ignoresSafeArea()`.
- Stage 0, layer 1: top-to-bottom `LinearGradient` in `theme.background`: opacity 0 from 0.00
  to 0.52 (the top 562 pt untouched), 0.28 at 0.70, 0.72 at 0.88, 0.90 at 1.00.
- Stage 0, layer 2: `RadialGradient` centred bottom-left (`UnitPoint(x: 0, y: 1)`), radius
  0 to 1150 pt: 0.58 at 0.00, 0.28 at 0.45, 0 at 1.00.
- Stage 1 reading scrim: left-to-right `theme.background` at 0.68 (0.00), 0.54 (0.50), 0.20
  (0.80), 0.14 (1.00), plus a bottom fade from 0 at 0.55 to 0.85 at 1.00, behind the tabs and
  cards. The lockup reads on any still while the right of the artwork stays vivid.
- Stage 2: pre-rendered `BlurredArtwork` with `theme.background` at 0.84 over it, crossfaded
  with `.opacity` (never a live `.blur(radius:)`).
- `.poster` look: the same full-height hero, with a 260 × 390 pt poster
  (`cornerRadius: theme.cornerRadius + 4`) at the bottom right (`x = 1580`, `y = 610..1000`) over
  the blurred backdrop. `.minimal`: `theme.background` with the same lockup.

## Hero lockup

One left column, bottom at `y = 1000`, top to bottom:

1. **Logo or title.** Logo up to 520 × 140 pt, `.fit`, bottom-leading. Fallback text 60 pt
   bold, tracking -0.5, 2 lines, `minimumScaleFactor(0.7)`, white with a black 35% shadow
   (radius 12, y 4). Gap below: 20 pt for a movie, 18 pt for a show.
2. **Episode heading (shows).** `S2 · E1 — Chapter 2`, 28 pt semibold, white at 96%, one line.
   Gap below: 10 pt.
3. **Meta line.** 24 pt medium, white at 74%, `HStack(spacing: 14)`, one line, at most 960 pt:
   - Movie: `2024 · 2h 18m`, the official rating chip, at most 2 standout format chips (4K, HDR,
     Dolby Vision, Atmos), 1 primary genre.
   - Show: `43 min · 3 Jan 2024`, the chip, at most 2 standout chips, 1 genre.
   - Chips (`FactBadge`) are hairline: 18 pt bold, white at 80%, padding 8 × 2, 1.5 pt stroke at
     45%, corner radius 4.
   - Ratings: the first 3 enabled `RatingSource`s that have a score, always inline after a 20 pt
     gap, never on a second line. Monochrome: a 17 pt heavy mark (`IMDb`, `RT`, `AUD`, `TMDB`,
     `★`) at 62% and a 22 pt semibold tabular score at 92%; 6 pt within a pair, 18 pt between.
   - Gap below: 14 pt.
4. **Overview.** 25 pt regular, white at 84%, line spacing 4, 2 lines, 840 pt. Gap below: 28 pt.
5. **Action row** (`y = 928..1000`, `HStack(spacing: 18)`):
   - **Play pill:** height 72, width 260 to 440, horizontal padding 34, capsule. Leading
     `play.fill` (22 pt), 12 pt, then a 28 pt semibold label: `Play`, `Resume · 23m left`,
     `Play S2 E1`, `Resume S2 E1 · 23m`. Unfocused white glass at 72% with black ink at 90%;
     focused white at 96%, ink at 95%, scale 1.08.
   - **Round glass buttons** (72 × 72): Start Over (`arrow.counterclockwise`, while in
     progress), Watched (`eye` / `eye.slash`), Trailer (`film`, when one plays). 26 pt medium
     glyph. Unfocused clear glass at 12% with a 1 pt rim at 22% and a white glyph at 92%;
     focused white at 95%, glyph black at 92%, scale 1.10.
   - **Focus-only caption** under a round button: 18 pt medium, white at 78%, 10 pt under the
     circle, fading in over 0.15 s.
   - Focus animates `easeOut` over 0.16 s; a press scales to 1.03 over 0.10 s.

The heading, meta line, overview and Play label follow focus along a show's episodes, crossfading
over 0.15 s. A show's overview keeps room for two lines, so the lockup holds still.

## Below the fold

`VStack(spacing: 52)`, 72 pt bottom padding. A movie's first row has 56 pt above it; a show's
season tabs follow the hero directly, its 80 pt bottom padding being the gap.

1. **Seasons and episodes (shows).** `SeasonTabs`: 24 pt semibold, padding 22 × 11, at most
   420 pt each, 14 pt apart. The selected tab is white glass at 14%; focus fills it with
   `theme.focusFill` in `theme.onAccent`, scale 1.06. A long press marks the season watched or
   unwatched. 16 pt under them, the `EpisodeCard` strip (`theme.cardSpacing`,
   `theme.cornerRadius`, accent focus ring) opens scrolled to the selected episode; selecting one
   plays it, focusing one selects it. 100 pt of clearance under the strip ends at the sentinel
   `details.stage1Bottom`, before Cast & Crew.
2. **Cast & Crew.** `Shelf` of `PersonCard`s (150 pt circles, 5 pt accent focus ring).
3. **More Like This.** `Shelf` of `ItemCard`s.
4. **About and facts.** Hidden when it has nothing to say.
   - A focusable borderless panel (padding 24, `RoundedRectangle(cornerRadius:
     theme.cornerRadius)`): clear at rest, white glass at 8% and scale 1.015 when focused.
     Focusable so Down always reaches the foot of the page.
   - Header `About`, 24 pt semibold at 55%, then 18 pt.
   - The full overview (24 pt regular at 85%, 960 pt) only when the hero's two lines cut it short.
   - A 3-column grid (64 pt between columns, 22 pt between rows): label 18 pt semibold
     uppercase at 48% over value 24 pt medium at 92%, 2 lines. Every enabled fact (Director,
     Writers, Studio or Network, Country, Status, Years) and the full genre list.
   - A Ratings row with every enabled source that has a score, in the hero's monochrome marks.
5. **File footer** (when `fields.shows(.file)`). A 1 pt hairline at 8%, 20 pt, then
   `HStack(alignment: .lastTextBaseline)`: on the left `on <server>` (20 pt medium at 45%), 6 pt,
   the file name (21 pt medium at 72%, middle truncation); on the right `format.fileFacts`
   (21 pt medium, `monospacedDigit()`, at 65%, 22 pt apart).

## Focus, scroll and remote

- Focus starts on Play, on the first frame (the synchronous SQLite read before it).
- Left and right in the hero run along one rail: Play, Start Over, Watched, Trailer.
- Down from the hero enters `.episodes` for a show, `.below` for a movie.
- Entering `.episodes` (from `.hero` or `.below`) calls
  `scrollTo("details.stage1Bottom", anchor: .bottom)` once, `easeOut` over 0.35 s. Moving along
  the tabs or episodes never scrolls the page.
- Back from `.episodes` or `.below` scrolls to `details.hero`, sets `.hero` and focuses Play.
  Back in `.hero` leaves the page.

## Cut entirely

- The 62% hero and the rows peeking above the fold.
- Infuse's two-column hero and the second row of buttons.
- Dimming the top half of the backdrop.
- The coloured `RatingBadge` fills (yellow IMDb, red RT, cyan TMDB).
- The hero's title facts (Director, Writers, Studio, Country, Status, Years), now in About.
- Low-signal format badges in the hero (SD, HD, 2.0, 5.1), left to the file footer.
- The 460 × 84 bare-text Play pill and the 200 pt logo cap.
- Centre-anchored season tab scrolling.
- The focused-episode inspector under the episode strip, and a second line of hero ratings.

## As built

Where the app differs from the spec above, and why. Measured on the tvOS 27.2 simulator.

- **Focused buttons are solid white**, not white glass at 95–96%. Glass that pale still lenses
  the backdrop at its edges, so a focused Play read green or lavender over the test stills. No
  drop shadow on focus, as decided in `docs/decisions.tsv` (2026-12-09): over glass it shades
  the label.
- **Stage scrolls run one main-queue turn after the focus change.** Issued in the same turn, the
  focus engine's own scroll to the newly focused view replaced them: Down onto the tabs left them
  at y = 843 instead of 563.5.
- **The clearance under the episode strip is 152 pt, not 100.** At 100, moving focus from the tabs
  onto an episode made the focus engine scroll the card 52 pt further up. At 152 the page is
  already where the engine keeps a focused card, so tabs and episodes share one position
  (tabs at y = 511.5 either way) and Cast & Crew starts at 1140, off screen.
- **Entering `.below` scrolls the rows to the top of the screen** (60 pt in). Left to the focus
  engine, a movie's lockup stayed on screen above Cast & Crew and More Like This was cut by the
  bottom edge. The rows' 60 pt top margin replaces the movie's 56 pt gap.
- **Scroll targets are the stage values** (`DetailsStage.hero`, `.episodes`, `.below`), not the
  strings `details.hero` and `details.stage1Bottom`.
- **Season tabs scroll only as far as the selected tab needs**, not to `.leading`: a leading
  anchor pushes the tabs before it off the left edge on open. A tab's name, not its capsule,
  lines up with the 80 pt margin.
- **The meta line** joins year, runtime or air date and the genre with ` · `, then the chips,
  then the scores, as the Apple TV app does; no dots between chips. Chips keep the app's names
  (`HDR10`, `Dolby Vision`, `Dolby Atmos`, `DTS:X`). Time left reads `Resume · 23 min left`, in
  the app's runtime format.
- **About and the file are one focusable panel**, the footer under a hairline inside it, so Down
  always reaches the foot of the page; no separate hairline above About. There is no
  full-synopsis sheet: About gives the whole overview itself when the hero cut it short, and
  always gives a show's own overview when the hero shows an episode's. Ratings get a row of their
  own under the fact grid, which starts with the genres.
- **The episode strip keeps its 28 pt of room for a focused card's lift**, so the cards sit 34 pt
  under the tabs rather than 16.
