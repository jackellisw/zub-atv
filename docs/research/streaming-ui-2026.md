# Streaming TV app looks, December 2026

Checked on 2026-12-09. This file is the spec for rebuilding the four look presets in `Packages/ZenKit/Sources/ZenLook/Preset.swift`. Each service's section gives what its current Apple TV / living-room app looks like, then a recipe in our preset fields. Bracketed tags such as [N3] point to the source list at the end.

Pixel values are at 1920x1080. A value marked "est." was measured from a screenshot or video frame, not published by the service. A claim marked UNCONFIRMED had no source that showed it. Marketing renders are not device captures, so treat their sizes as close, not exact.

We never use the services' logos, wordmarks or brand fonts. Where an app shows its logo, our preset shows nothing or a plain symbol. Where an app uses a custom typeface, we use SF Pro at the weight described.

## Read this first

- All four current presets copy looks that are one or two redesigns old.
  - **Netflix** went to a top bar, an inset hero card and a row whose focused card widens from poster to 16:9. That rolled out from 2025-05-19, and to Apple TV with app v3.0 on 2025-08-13 [N1][N3][N6]. Our preset has a side menu, small landscape cards and a growing border.
  - **Apple TV app** uses a left sidebar (tvOS 17.2 onward) and, since tvOS 26, 2:3 poster tiles with Liquid Glass controls [A1][A5][A29]. Our preset has top tabs and landscape cards.
  - **HBO Max** is near-black and monochrome with white as its only accent [H1][H7]. Our navy-to-purple wash is the 2020–22 HBO Max app, and cobalt is the 2023 Max brand [H21][H22].
  - **Paramount+** uses a left icon rail on TV, not top tabs, on a slate near-black, not saturated navy [P1][P2].
- Three of the four (HBO Max, Paramount+, and Netflix's 2026 test) share a pattern our model cannot express: the top of Home shows the **focused card's** artwork and details, and the rows scroll under it. It is the most important addition below.
- "Netflix's new 2026 theme" is probably a test, not a launch. On 2026-11-03 Netflix began testing a left icon rail, full-bleed background video and rows of six equal tiles [N9][N10]. Netflix has made no 2026 design announcement for TV (searched; none found). This spec builds the shipping 2025 design by default and lists the test as a variant. **Ask the owner one question:** on his Apple TV, is Netflix's menu across the top or down the left? Top means build A, left means build B.
- No service changed its TV app look during 2026 apart from the Netflix test, Apple's tvOS 26.4 Genius Browse row, and small Netflix badge tweaks [N12][A26][H19][P17].

## 1. Netflix

### Timeline

- 2025-05-07: the redesign is announced. Rolling out from 2025-05-19 [N1][N2][N3].
- 2025-08-13: on Apple TV with app v3.0 [N6][N7].
- 2026-04-02: Netflix moves to its own player on tvOS and loses the system player UI [N13].
- 2026-07-29: tests put the Top 10 badge in the card's top-left corner and make the Games and Podcasts icons white on dark instead of red [N12].
- 2026-11-03: left-rail test (variant B below) [N9][N10][N16].
- 2026-12-01: "Set The Mood" row of mood cards, shown in the same test UI [N11].

### A. Shipping design (default)

**Navigation** [N2][N4][N5]
- Top bar, always visible. It never collapses. Rows scroll under it with no backing plate (est. from [N1]).
- Profile avatar (~46 px) with a small caret at far left. The brand mark is at far right. We show neither: the profile chip goes left, and the right side stays empty.
- Centred group: a search icon, then Home, Shows, Movies, Games, My Netflix. Bar centre at y≈70–75, side margins ~70 px (est.).
- The selected tab is a pill. When the bar has focus, the pill is solid white with black text. When focus is in the page, it is dark grey #262626 (sampled [N2]).
- Back from anywhere on Home jumps to the bar [N4].
- Categories and New & Popular are gone. Genres live under Search [N4].

**Home hero** [N1][N7][N14]
- An inset rounded card under the bar, not full-bleed. About x 73–1845, y 134–894 (~1772x760), radius ~16–20 px (est.).
- Bottom-left of the card, top to bottom: a tiny letter-spaced caps eyebrow ("SERIES" or "FILM"); title logo art ~70–90 px tall; bold white metadata ("Show • Fantasy • 2022 • TV-14"); up to 3 lines of synopsis, ~40–45% of the card width; then a white pill with black text and icon (Play) and a translucent grey pill (More Info), both ~80 px tall (est.).
- A dark translucent callout chip sits at bottom-right ("Season 2 Coming Soon").
- The page around the card is tinted from the artwork: a vertical gradient from an art colour to near-black. Sampled: #552108 to #110702 for one title, #3A3A37 for another [N1][N2]. Netflix calls these "adaptive background colours" [N9].
- Moving down scrolls the hero fully off. The first row docks under the bar [N1].

**Rows: the defining pattern** [N1][N2][N3][N8][N15]
- Only one row shows fully at a time, docked under the bar. Its title sits at y≈160–180.
- The focused card is 16:9 and wide, ~785–900 x 440–500 (~41–47% of the screen width).
- Every other card in that row is a tall poster, ~267–305 x 433–497 (ratio ~0.61). Visible: one wide card, three posters, and a fourth cut off by the right edge. There is no right margin (est. [N1][N8]).
- Under the row: bold white metadata, then 2–3 lines of synopsis in grey, starting at y≈680. This replaces any caption under the cards.
- The next row's title is dimmed at y≈985, with its cards peeking at the bottom edge.
- Inside the wide card: title logo art at bottom-left, chips at bottom-right. Chips are dark translucent rounded rectangles with an icon and bold text: "New Season", "Recently Added", "#1 in TV Shows", "Leaving Soon" [N2][N3][N15].
- **Top 10:** the title is "Top 10 TV Shows in <country> Today". Very large numerals in a dark fill with a grey outline sit left of each card, and the focused card widens beside its numeral (device tour, 2025-07-15 [N15]).
- **Continue Watching:** moved to the My Netflix tab [N2][N3], but the device tour also shows it on Home [N15]. Thin red progress bar under the art (est. [N15]).

**Focus** [N1][N2][N8]
- The card changes shape (poster to 16:9) instead of scaling. Width grows ~2.9x (est.).
- Solid white ring, ~3–4 px, flush with the art and following its radius. No glow, no shadow.
- A video preview plays inside the focused card, starting ~2.5 s after focus (est. [N15]).

**Colour** [N1][N2]
- Background pure black #000000, plus the artwork-tinted gradient behind the hero.
- Text: white #FEFCFC. Synopsis #B3B3B3–#C8C8C8. Unfocused row titles about white at 40% (#5E5E5E–#6D6D6D).
- Surfaces: #262626 pills, dark translucent chips.
- Red #E50914 (our `crimson`) only for the progress bar, the Top 10 badge, "Live" pills and the brand mark. Focus and selection are white, never red.

**Type (SF Pro stands in)** [N1][N2]
- Row titles bold, Title Case, ~32–36 px.
- Nav labels regular, ~30 px.
- Metadata bold, ~26–28 px, with "•" separators. Synopsis regular, ~28–30 px on ~40 px leading.
- Chips bold, ~22–24 px. Eyebrows tiny, in letter-spaced caps.

**Spacing (est.)** [N1][N8]
- Side margin ~70 px. Card gap ~20–29 px. Row title to cards ~20–25 px.
- Card radius ~8–12 px, hero card ~16–20 px. Pills fully round.

**Details page:** UNCONFIRMED. No 2025–2026 source shows the TV title page. Netflix moved most details into the focus state (synopsis, rating, awards, Top 10 history) [N2][N3]. Use our `backdrop` style.

**Motion (est. from the 30 fps official GIF [N1])**
- Row to row: the row slides up and docks in under 0.5 s.
- Left and right: the focus slot stays fixed at the left and the row slides one card. The outgoing card shrinks to a poster as the incoming one widens, in ~0.3–0.4 s.
- The metadata under the row crossfades.
- Netflix calls the new transitions "snappier and more fluid" [N5].

### B. 2026 left-rail test (variant)

[N9][N10][N11][N16]
- **Rail, collapsed:** a floating dark capsule ~50x210 px, vertically centred at x≈76, holding three icons: search, home, My Netflix bookmark. The profile avatar is alone at top-left (~44 px). The brand mark is bottom-left (we omit it).
- **Rail, expanded:** a tall floating panel with a large radius (~32–40 px est.) and a vertical gradient fill from #282828 to #0E0E0E; the page behind dims. At the top, a #2D2D2D profile chip (avatar, bold name, "Switch Profile" in #999). Then Search, Home, Shows, Movies, Games, My Netflix, each with an outline icon and a regular #BABABA label. The selected item is a full-width #E8E8E8 pill with a bold black label and a filled icon.
- **Background:** the focused title's video plays full-bleed behind the whole page, under a dark scrim from the left and bottom. The title block sits at x≈146: logo art at y≈420–490, metadata at y≈532, then 3 lines of synopsis ~740 px wide. It follows the focused tile.
- **Rows:** six equal landscape tiles per row, ~290x195 (ratio ~1.5; may be 16:9), ~12 px gaps. They start at x≈146 and the sixth ends flush with the screen edge. A label is centred at the bottom inside each tile ("New Season", "#1 in Shows").
- **Focus:** the tile barely grows (<5%, est.) and gets a white ring of ~2–3 px.
- **Mood cards:** a white or cream ring with a soft outer glow tinted from the artwork (sampled lavender #9080A7, amber, teal).

### Netflix Style recipe

| Field | Today | Build A | Build B |
|---|---|---|---|
| navigation | sideMenu | tabBar, centred (new: profile chip left) | iconRail (new) |
| hero | billboard | inset (new) | spotlight (new), full screen |
| cards.titles / resume | landscape / landscape | poster / landscape | landscape / landscape |
| focus | border | expand (new) | ring (new: border without growth) |
| captions | inside | spotlight details under the row (new, part of `expand`) | inside, centred label |
| posterSize | small | medium (poster ~280 wide) | cardsPerRow 6 (new) |
| corners | square | rounded (12) | rounded |
| palette / accent | black / crimson | black / crimson, focusTint white (new) | same |
| background | solid | artworkTint (new) | spotlight video or art |
| rowTitles | bold | bold, unfocused rows dimmed (new) | bold |
| spacing | tight | tight (cards 20) | tight, cards 12 (new value) |
| ranked rows | numbersRanked | beside (keep) | beside |

## 2. Apple TV app (tvOS 26 and 27)

tvOS 26 (2025-09) brought the Liquid Glass redesign of the TV app [A1][A2]. tvOS 27 (2026-06 announcement, autumn release) did not restyle it. Its changes are speed, Larger Text, natural-language Search, and the same sidebar in Podcasts and Music [A9][A11][A22][A23]. Treat the tvOS 26 look as current. Apple TV+ became "Apple TV" on 2025-10-13 with a pastel-iridescent glass mark on black [A24][A25]. We describe that mark but never draw it.

**Navigation** [A5][A10][A21]
- A left sidebar, not a top tab bar. SwiftUI `TabView` with `.sidebarAdaptable` is the system version, and on tvOS it always shows a sidebar [A21]. Our `sideMenu` already uses it.
- **Collapsed:** a small glass capsule at top-left holding "‹", the section icon and the section name (~x 34–223, y 50–109, est.) [A6][A7].
- **Expanded:** a floating glass slab inset ~37 px from the top, left and bottom, ~336 px wide, radius ~40 px (est.). Items: profile (avatar, name), Search, Home, Apple TV, sport and channel entries, Store, Library, at a ~78 px pitch. The focused item is an opaque #E9E9E9 capsule ~70 px tall with black text. The slab overlays the page and does not push it [A5].
- Open with Back or a swipe. Close by swiping right or by choosing an item [A5].
- Glass is the regular variant, more opaque on large elements like sidebars [A15][A17].

**Home hero** [A6][A7]
- Full-bleed art over the whole screen, with a dark scrim on the left and bottom. The top stays mostly clear.
- Left block at x≈80, the HIG side inset [A12]: title logo art bottom-anchored near y≈600; metadata at y≈636 (provider glyph · "TV Show · Comedy" · outlined rating badge); a 1–2 line grey tagline at y≈660–690; buttons at y≈737–802.
- Buttons: a white "Play" capsule ~228x65 (#F2F2F2, black text and glyph), dark glass circles ~65 px (watchlist +/✓, info i), then a bare "›" chevron that pages forward. Gaps ~20 px.
- Page dots centred at y≈896 on a dark glass capsule. The active dot is an elongated pill.
- The first row peeks: its title at y≈923, its cards from y≈960. The hero is ~83% of the screen.
- Left and right page through titles [A9]. An auto-advance timer is UNCONFIRMED.
- Auto-play previews exist. Users turn them off under Accessibility > Motion [A28]. The start delay is UNCONFIRMED.
- Scrolling down moves the hero off. Rows then sit on a plain dark background with no art behind them [A3].

**Rows** [A1][A2][A3][A4][A12]
- **Titles:** 2:3 poster tiles are the default since tvOS 26, replacing 16:9. About 260x390 with 40 px gaps, which is the HIG six-column grid. Six fit, plus a peek of the seventh (est., consistent with the HIG).
- **Captions:** none under the card. Title logo art is on the artwork. The focused poster reveals a "TV Show · Comedy" line at its foot [A4][A18].
- **Top 10:** a 2:3 poster with a large bold white numeral (~65–70 px) inside the art at top-left. The genre sits under the logo, inside the card [A3]. This is not Netflix's numeral beside the card.
- **Continue Watching / Up Next:** 16:9 cards ~320 wide, 40 px gaps (HIG five-column), exactly five across x 80–1840 [A6]. At the foot of the art: a play glyph, a short progress bar, "S1, E2 • 35m", and a provider badge in a dark circle at bottom-right. A small glass "New" tag sits at top-left.
- **Episodes (details page):** 16:9, ~410 wide, four across (HIG four-column) [A7].
- **Genius Browse** (tvOS 26.4, 2026-03-24): a Home row of 2:3 cards filled with vivid mesh gradients, with a bold white label at bottom-left [A26][A27]. Optional for us.

**Focus** [A13][A14][A15]
- System parallax: the item lifts, sways with the remote and catches a specular highlight.
- Measured scale ~1.085–1.10 (est., no HIG number).
- tvOS 26 adds a thin frosted light rim (~2–3 px) round the focused poster and a soft dark shadow below [A3].
- Focused buttons are opaque white with black labels. Unfocused buttons are translucent glass.
- Our `lift` is this effect.

**Colour** [A3][A4][A6][A8]
- Background near-black, not pure black: sampled #15161A, #1A1A1A, #1B1B1D.
- Text white. Secondary grey; unfocused row titles ~#848484.
- Focus and selection fill #E9E9E9–#F2F2F2 with black text.
- Glass circles over dark art read ~#323130.
- No brand accent in the chrome. Colour comes from artwork only.
- Light mode in the TV app is UNCONFIRMED. Every screenshot is dark.

**Type: SF Pro, HIG tvOS styles in pt** [A16]
- Title 1 76/96 Medium, Title 2 57/66, Title 3 48/56, Headline 38/46, Body 29/36, Callout 31/38, Caption 1 25/32, Caption 2 23/30.
- Observed (est.): row titles ~36–38 semibold, Title Case; sidebar items and buttons 29–31; hero metadata and tagline 25–27; card overlays 23–25.
- No all-caps in the chrome.

**Spacing** [A12][A3]
- Safe area 60 pt top and bottom, 80 pt sides. Grid gaps 40 pt across and at least 100 pt between grid rows.
- Observed: row title to cards ~40, card bottom to the next title ~88.
- Card radius ~12–16 px (est.). Buttons, chips, the nav capsule and the dots tray are full capsules. Sidebar slab ~40.

**Details page (tvOS 26)** [A7]
- Full-bleed key art with a dark scrim on the left and bottom.
- Left column at x≈80: title logo art (y≈494–623), metadata (y≈660), up to 4 lines of synopsis ~660 wide, a facts line at y≈851 (date · runtime · age rating, then outlined badges: 4K, Dolby Vision, Atmos, CC, AD), and buttons at y≈898–963 (white "Play First Episode" capsule ~360 wide, glass circles for + and episodes).
- Bottom-right: grey "Starring" with names in white.
- The episodes row peeks at y≈1038. Further down: episodes, trailers, related titles [A9].
- tvOS 27 changes: UNCONFIRMED (none found).

**Motion:** tvOS 27 claims "smoother animations" [A22]. No source gives focus, crossfade or carousel timings (UNCONFIRMED). Use system focus animations, which come free with `lift`.

### Apple TV Style recipe

| Field | Today | Should be |
|---|---|---|
| navigation | tabBar | sideMenu (system sidebarAdaptable is the real thing) |
| hero | banner | billboard, retuned: ~83% tall, white Play capsule, glass circle buttons, dots on a glass tray |
| cards.titles / resume | landscape / wide | poster / landscape |
| card sizes | posterSize medium | posters 6 per row (~260), resume 5 per row (~320): needs cardsPerRow (new) |
| captions | under | hidden, focus reveals a type line (new: `Captions.onFocus`) |
| focus | lift | lift |
| corners | round (20) | rounded (12), or a new 14 |
| palette / accent | black / white | charcoal (new, #161719) / white |
| rowTitles | large | large, unfocused rows dimmed (new) |
| spacing | roomy | standard (cards 44 ≈ HIG 40) |
| ranked rows | off | inside (new: numeral inside the poster) |
| details | backdrop | backdrop, with the facts-and-badges line and glass circle buttons |

## 3. HBO Max

### Timeline

- 2025-01-28: the top tab bar on TV moves into a left menu. "What's New" and "Categories" are added. The layout varies by region [H4][H5][H6].
- 2025-04-01: the brand goes monochrome black and silver [H1].
- 2025-06-17: Home gets focus-driven video previews at the top of the page, with audio, which users can switch off. Tiles change from vertical to landscape [H7][H8][H9][H10].
- 2025-07-09: the name goes back to HBO Max. Branding only; the app underneath is unchanged [H2].
- 2026: no TV redesign. Paramount's purchase of WBD closed 2026-10-06. A bundle is due in early 2027, with no UI change announced [H16][H17][H18]. Liquid Glass appears only in iOS notes [H12].

**Navigation** [H4][H7][H11]
- **Collapsed:** a left icon rail with no panel fill, over a dark left scrim (~#0C0E14). Icons ~28 px, centred at x≈68, pitch ~65 px, block starting at y≈310 (est.). Order: Search, Home, Series, Movies, the brand hub (a wordmark; we would use a plain icon), What's New (flame), Sports (trophy).
- **Expanded:** profile avatar and name at the top (y≈86), then My Stuff. After a gap: Search, Home, Series, Movies, HBO, What's New, Sports, News, Categories, at a 66 px pitch. Settings is pinned at the bottom (y≈996). Labels are regular ~26 px white from x≈129. The current page has a bold label and a 3 px white vertical bar between icon and label, no pill.
- Expanding adds no panel. A black overlay darkens the screen, heaviest at the left: content keeps ~13% of its brightness at x=300 and ~60% at x=1600 (measured). No blur.
- No top bar.

**Home** [H4][H7][H8][H10]
- **Hero mode (focus in the hero):** full-bleed art or video under a black scrim on the left and bottom. Title art at x≈130–520, y≈335–505. Metadata at y≈545 (outlined "New" badge, rating, season count). A 4-line synopsis, ~28 px on 36 leading, max ~670 wide. One button, "Go to Series", 233x84. Page dots at y≈923, active white, inactive #393939. The first row peeks at y≈979, so the hero is ~90% of the height.
- **Preview mode (focus in a row), the "spotlight" pattern:** the hero shrinks to the top ~57% and fades to black by y≈600. Top-left shows the focused card's title art (y≈105–265), metadata (~22 px, y≈301) and a 3-line synopsis, with no button and no dots. The focused row's title sits at y≈586 and its cards at y≈625–840; the page scrolls so the focused row always sits there.

**Rows** [H7][H10][H11]
- Home rows are 16:9 landscape with the title baked into the art and no label under the card.
- Preview shot: 386x217 cards, ~40 px gaps, four plus a peek (est.). A press shot shows 300x169, ~5.3 visible, so sizes vary by build.
- Movies, HBO and genre pages: 2:3 posters ~300x450, 40 px gaps, five plus a peek.
- Category pages: a large bold title (~60 px), a backdrop tinted by the art, and sub-tabs (Featured, A–Z, Series, Movies). The selected sub-tab is a white 2 px outlined pill.
- "Top 10 Series" and "Top 10 Movies" rows exist [H13]. Their numbered look on TV is UNCONFIRMED.
- Continue Watching is on Home and in My Stuff [H13]. Its progress-bar style is UNCONFIRMED.

**Focus** [H7]
- A 3 px pure white ring with a 6 px gap between ring and art. Ring corners ~4 px.
- No scale (focused 387 px against 385 px for its neighbours), no glow, no shadow, no dimming.
- Buttons: focused solid #F5F5F7 with near-black bold text. Unfocused dark translucent grey ~#393939 [H4][H11].
- Our `outline` is this effect already.

**Colour** [H7][H15]
- Background black #000000–#050505. A 2026 web screenshot reads #040607–#0F1012.
- No blue or purple anywhere in the chrome. Colour comes only from artwork.
- Scrims run from black to clear. Text is white, secondary ~#BFBFBF–#D0D0D0.
- Accent white only. No glass or blur on TV.

**Type (SF Pro stands in)** [H4][H7]
- One clean sans, slightly geometric, with open tracking in body text.
- Row titles bold, Title Case, ~28 px.
- Synopsis regular, sentence case, ~28 on 36. Metadata regular, ~22–24, separated by gaps, not bullets.
- Nav regular ~26, bold when selected. Buttons bold ~28. No all-caps.

**Spacing (est.)** [H7][H15]
- Content left edge x≈129–130 on every screen. The rail lives in x 0–100.
- Card gap ~40. Row title to cards ~25–40. Card bottom to the next title ~55. Landscape row pitch ~310.
- Cards and posters have square corners (0 px). Buttons ~8 px, badges ~3 px, sub-tab pills fully round.

**Details page:** UNCONFIRMED. Series pages have an Episodes tab with a season picker, and the rating shows there [H14]. Assume the hero layout (text block left, art right, one white primary button) as a guess.

**Motion (est. from WBD's 11 fps homepage GIF [H10])**
- Focus moving down a row scrolls the page so the focused row sits at a fixed height (~55–58%).
- The hero crossfades to the new title's still in ~0.2 s.
- The still holds ~1.2–1.5 s, then the preview fades in over ~0.5–0.9 s and plays ~20 s.
- Rail expand timing: UNCONFIRMED.

### Max Style recipe (rename to "HBO Max Style")

| Field | Today | Should be |
|---|---|---|
| name | Max Style | HBO Max Style (id stays `max-style`, so saved selections survive) |
| navigation | sideMenu | iconRail (new), or sideMenu until it exists |
| hero | banner | spotlight (new): ~90% hero at the top, ~57% preview area once focus is in the rows |
| cards.titles / resume | landscape / landscape | landscape / landscape |
| card sizes | posterSize medium (420) | ~386 wide, four plus a peek: medium is close |
| captions | under | hidden (the spotlight names the focused title) |
| focus | outline | outline: 3 px ring, 6 px gap, no scale |
| corners | rounded | square, with square meaning 0 (today it is 4) |
| palette / accent | midnight / cobalt | black / white |
| background | solid | solid |
| rowTitles | bold | bold |
| spacing | standard | standard (cards 44 ≈ 40) |
| grids | landscape | movies poster, shows poster (library pages use 2:3) |

## 4. Paramount+

### Status

- No Paramount+ TV redesign after the Skydance merger (Aug 2025) is documented.
- Documented 2026 work: backend convergence [P5][P10], an iPhone short-video feed [P7][P8][P9], a mobile live guide [P11], and a Pluto TV rebuild on the shared stack that moved Pluto's TV navigation from a left rail to a top bar [P3][P4][P6].
- App Store release notes from 2026-02-23 to 2026-11-30 announce no new look [P17].
- A Paramount+ move to a top bar is plausible, given Pluto and the coming HBO Max alignment [P10], but UNCONFIRMED.
- The newest TV evidence is a device photo from 2025-08-20 [P1] (probably Fire TV) and a Six Colors note on Apple TV from 2026-07-03 [P2]. Proportions below come from that perspective photo, so they are rough.

**Navigation** [P1][P2][P12]
- A left icon rail. While browsing, it shows icons only: search, home, shows, movies, collections (2x2 dots), live TV, sports, news, My List (+).
- A forum post from Oct 2026 lists the same items and says the old "Setup" item is gone [P12].
- Settings is at the bottom of the menu on Apple TV [P2].
- Icon column centre ~115 px from the left, icons ~32–36 px, pitch ~70 px, block from y≈230 to 800 (est.).
- Left from the first card of a row opens the menu [P13].
- Labels on expand, and profile placement on TV: UNCONFIRMED.

**Home** [P1][P2]
- A "spotlight" top area instead of a separate billboard tile.
- The art is anchored right, covering ~60% of the width and the top ~55%, fading to the background on the left and bottom.
- Top-left text block: title logo art ~260x170, starting ~50 px down and ~210 px in; metadata in small bold caps (genre, runtime, seasons, year, rating, then format badges: 4K, HDR, 5.1, Dolby Vision); a bold "S3 E6" code with the episode title in regular weight; a 2-line synopsis ending in an ellipsis, ~640 wide.
- No buttons in the spotlight.
- It follows the focused card. In the photo the focused Keep Watching card and the spotlight show the same title (inferred from one photo).
- Rows start ~53% down the screen.
- Previews auto-play, and the in-app toggle does not stop them. Holding Select on a preview enters a full-screen "immersive preview" [P2].

**Rows** [P1]
- **Keep Watching:** 16:9, unfocused ~300x170, ~5.5 visible. The focused card is ~420–440x230. A thin (~4 px) progress bar is inset at the foot of the art, bright blue on a translucent grey track.
- **Standard rows** ("Unmissable Action"): smaller 16:9 cards ~230x140, ~7.5 visible.
- Titles are baked into the art, with a small network bug at bottom-left. No label under the card.
- A numbered Top 10 row on TV: UNCONFIRMED. Brand hub tile style: UNCONFIRMED.

**Focus** [P1]
- The focused card scales up a lot, ~1.3–1.45x by width (est.). It looks lifted, with a slight sheen.
- No coloured outline and no thick white border.

**Colour** [P1][P15]
- TV background: dark, desaturated slate blue-grey, not saturated navy. A glare-inflated photo suggests a true value of roughly #12151C–#1C2130 (UNCONFIRMED). Web reads neutral #121212–#161513.
- Accent: a bright royal blue. The CTA is a gradient from ~#023CC8 to #015EFA, and the TV progress bar matches.
- Deep blue-to-black backgrounds with light streaks appear in marketing only, not in the app.
- No glass or blur seen.

**Type (SF Pro stands in)** [P1]
- Row titles semibold, Title Case, ~26–30 px.
- Metadata small (~16–18 px), bold caps, tight tracking. Episode line ~24 px.
- Synopsis regular ~22–24, white slightly transparent.

**Spacing (est.)** [P1]
- Card gap ~12–16. Row title to cards ~18–24. 16:9 row pitch ~320.
- Content left edge ~210 with the rail collapsed. Card radius ~6–8 px.

**Details page:** opening a tile shows a details page that auto-plays a trailer [P1]. In Oct 2026, behaviour differs by device: some start the next episode from Keep Watching [P12]. Layout UNCONFIRMED.

**Motion:** no measurements found (UNCONFIRMED).

### Paramount+ Style recipe

| Field | Today | Should be |
|---|---|---|
| navigation | tabBar | iconRail (new), or sideMenu until it exists |
| hero | billboard | spotlight (new), with no buttons and art on the right ~60% |
| cards.titles / resume | wide / wide | landscape / landscape |
| card sizes | posterSize small | titles ~230 wide (7.5 per row), resume ~300 (5.5 per row): cardsPerRow (new) |
| captions | under | hidden |
| focus | border | grow (new): scale ~1.35, no border, soft shadow, no tilt |
| corners | square | rounded, at about 8 |
| palette / accent | navy / blue | slate (new, #141821) / royal (new, #0A5CF5) |
| rowTitles | bold | quiet weight in white: semibold, primary colour (new, or reuse bold) |
| spacing | tight | tight, with cards 14 (new value) |

## 5. What the model cannot express, and the smallest additions

Ordered by how much each closes the gap. Each addition decodes leniently, with a default that keeps today's look, as `Preset` already does.

1. **`HeroStyle.spotlight`.** The top ~55% of Home shows the focused card's backdrop (or still), title, metadata and synopsis. The focused row docks just under it, and other rows scroll beneath. Used by HBO Max and Paramount+, and by Netflix B. `FocusedArtwork` already reports the focused card's art, so the spotlight reads that plus the item. Fields it needs inside the style: whether a button shows (HBO shows one in hero mode; Paramount none), and where the art sits (full-bleed or right 60%).
2. **`HeroStyle.inset`.** Netflix A: a rounded card under the top bar, ~1772x760, with Play and More Info pills and a callout chip. Retune `billboard` for Apple: ~83% tall, white Play capsule, glass circle buttons, "›" chevron, dots on a glass tray (`glassEffect` on tvOS 26+). Today `billboard` is 70% tall and `banner` 60% (`App/Sources/Browse/HeroBanner.swift:120`).
3. **`FocusEffect` additions.** `expand`: the focused poster widens to 16:9 and the row's details show under it (Netflix A); it is a row layout as much as a focus effect, so it decides card shapes for the focused row. `ring`: `border` without the 1.08 growth (Netflix B), or drop the growth from `border`, since after this rebuild no preset relies on it. `grow`: scale ~1.35 with a shadow and no tilt (Paramount+). Keep `lift` (Apple) and `outline` (HBO Max), but give `outline` a 3 px ring with a 6 px gap; today the ring is 4 px (`App/Sources/Browse/PosterGrid.swift:426`).
4. **A focus colour separate from the accent.** Today the accent fills focused buttons, the progress bar and the hero dots (`Theme.swift:206`, `Cards.swift:388`, `HeroBanner.swift:236`). Netflix needs a red progress bar with white focused buttons, and Paramount a blue bar with white focus. Add `focusTint: Accent?`, where nil means the accent. Netflix, Paramount+ and HBO Max set it to white.
5. **`Navigation.iconRail`.** An always-visible column of icons (HBO Max, Paramount+, Netflix B) that expands to labels with a left-heavy dim when focus enters it. The system sidebar on tvOS collapses to a top-left capsule instead, so this is a custom view. Until it exists, those presets use `sideMenu`. Also: the top bar should put the profile on the left with the tabs centred (Netflix A). tvOS's own tab bar already centres its tabs.
6. **Card size per row kind, by cards per row.** One `posterSize` sizes every shape today (`LookViews.swift:73`), so Apple's 260-wide posters force 520-wide resume cards. Replace or supplement it with `CardStyles.perRow` for titles and resume (Apple 6 and 5, Paramount 7.5 and 5.5, Netflix B 6, HBO 4.5). Card width = (1760 − gaps) / count. The smallest version is `resumeSize: PosterSize?`, nil meaning `posterSize`, plus retuned widths.
7. **Ranked style: `none`, `beside`, `inside`.** Replace `numbersRanked: Bool`. Decode `true` as `beside`. Apple puts the numeral inside the poster at top-left.
8. **Row titles dim when their row lacks focus.** Netflix and Apple both do this: white when focused, ~40–50% white otherwise. A Bool next to `rowTitles`.
9. **Palette and accent values.** Add palettes `charcoal` #161719 (Apple; `graphite` is #0D0E11, too dark and cool) and `slate` #141821 (Paramount+), and accent `royal` #0A5CF5 (Paramount+; today's `blue` is #3B82F6 and `cobalt` #2746FF). `crimson` already equals Netflix red #E50914. Make `square` corners 0 instead of 4 (HBO Max). `rounded` at 12 serves Netflix, Apple and Paramount within ~4 px.
10. **`BackgroundMode.artworkTint`.** A vertical gradient from a colour sampled from the focused or hero artwork down to black (Netflix A). `focusedBackdrop` blurs the image itself, which reads differently.
11. **`Captions.onFocus`.** Hidden until focus, then a one-line type and genre label inside the foot of the card (Apple).
12. **Spacing values.** Netflix B wants 12 and Paramount 14 between cards. Today `tight` is 20. Lowering `tight` to 14 is the smallest change and moves Netflix A to 14, inside its 12–29 range.

**Not worth building now.** Video previews (all four auto-play them) need a trailer source and a second player; use still art and the crossfade timings above. Netflix's callout chips ("#1 in TV Shows", "Leaving Soon") need data we lack, though "New" can come from Jellyfin. Skip Apple's mesh-gradient Genius cards. Title logo art on cards is possible from Jellyfin's Logo images but costs a second fetch per card; revisit after the presets ship.

## Sources

Dates are publication dates. "Undated" pages were read on 2026-12-09.

**Netflix**
- [N1] https://about.netflix.com/en/news/unveiling-our-innovative-new-tv-experience — Netflix, "Unveiling Our Innovative New TV Experience", with a GIF — 2025-05-07
- [N2] https://www.netflix.com/tudum/articles/netflix-new-tv-layout — Tudum, "Netflix's New Layout" — 2025-05-07
- [N3] https://www.netflix.com/tudum/articles/netflix-new-homepage-layout-user-guide — Tudum, user guide — 2025-05-19
- [N4] https://help.netflix.com/en/node/321880164349028 — Netflix Help, "An update to the Netflix TV experience" — undated
- [N5] https://www.engadget.com/entertainment/streaming/netflix-overhauls-its-tv-app-with-a-fresh-ui-and-responsive-recommendations-121511958.html — Engadget — 2025-05-07
- [N6] https://www.macrumors.com/2025/08/13/netflix-rolls-out-redesigned-interface-apple-tv/ — MacRumors — 2025-08-13
- [N7] https://9to5mac.com/2025/08/13/netflix-just-rolled-out-a-big-tvos-redesign-for-apple-tv-4k-users/ — 9to5Mac — 2025-08-13
- [N8] https://www.howtogeek.com/netflix-is-testing-a-redesigned-tv-app/ — How-To Geek, 2024 test images — 2024-06-10
- [N9] https://www.whats-on-netflix.com/news/netflix-tv-app-redesign-test-sidebar-menu/ — What's on Netflix, left-rail test — 2026-11-03
- [N10] https://www.youtube.com/watch?v=Q8GCY8jbSpA — What's on Netflix, test video — 2026-11-03
- [N11] https://www.whats-on-netflix.com/news/netflix-choosing-row-us-international-rollout/ — "Set The Mood" row — 2026-12-01
- [N12] https://www.whats-on-netflix.com/news/first-look-netflix-new-tv-video-player-redesign/ — player and badge tests — 2026-07-29
- [N13] https://www.flatpanelshd.com/news.php?subaction=showfull&id=1775109419 — FlatpanelsHD, Netflix's own player on Apple TV — 2026-04-02
- [N14] https://www.youtube.com/watch?v=mLRbltNrEBk — Netflix, "How To Use The New Netflix Experience" — 2025-05-07
- [N15] https://www.youtube.com/watch?v=R9Dou8S-YEg — real-device UI tour — 2025-07-15
- [N16] https://www.comicbasics.com/netflix-is-testing-a-major-change-to-its-tv-app-redesign/ — test summary — 2026-11-04

**Apple TV app**
- [A1] https://www.apple.com/newsroom/2025/06/apple-tv-brings-a-beautiful-redesign-and-enhanced-home-entertainment-experience/ — Apple Newsroom — 2025-06-09
- [A2] https://9to5mac.com/2025/07/16/apples-tv-app-gets-fresh-design-in-ios-26-and-tvos-26-heres-whats-new/ — 9to5Mac — 2025-07-16
- [A3] https://www.macstories.net/news/tvos-26-the-macstories-overview/ — MacStories — 2025-06 (day inferred)
- [A4] https://sixcolors.com/post/2025/06/tvos-26-brings-minor-additions-and-weird-priorities/ — Six Colors — 2025-06-18
- [A5] https://support.apple.com/en-us/guide/tv/atvb59b423ba/26/tvos/26 — Apple Support, sidebar (tvOS 26) — undated
- [A6] https://support.apple.com/en-us/guide/tv/start-watching-on-the-home-screen-atvbe160da08/26/tvos/26 — Apple Support, Home — undated
- [A7] https://support.apple.com/en-us/guide/tv/watch-apple-originals-atvb1cc70de5/26/tvos/26 — Apple Support, show page — undated
- [A8] https://support.apple.com/en-us/guide/tv/view-movies-and-tv-shows-in-your-library-atvba6a2c11c/26/tvos/26 — Apple Support, Library — undated
- [A9] https://support.apple.com/en-us/guide/tv/find-things-to-watch-atvb7d7bec9f/27/tvos/27 — Apple Support, tvOS 27 — undated
- [A10] https://support.apple.com/en-us/guide/tv/navigate-the-apple-tv-app-atvb59b423ba/27/tvos/27 — Apple Support, sidebar (tvOS 27) — undated
- [A11] https://support.apple.com/guide/tv/whats-new-in-tvos-27-atvb457e13ae/27/tvos/27 — Apple Support, "What's new in tvOS 27" — undated
- [A12] https://developer.apple.com/design/human-interface-guidelines/layout — HIG Layout — last changed 2026-09-09
- [A13] https://developer.apple.com/design/human-interface-guidelines/focus-and-selection — HIG Focus and selection — undated
- [A14] https://developer.apple.com/design/human-interface-guidelines/images — HIG Images (parallax) — undated
- [A15] https://developer.apple.com/design/human-interface-guidelines/materials — HIG Materials (Liquid Glass) — last changed 2025-09-09
- [A16] https://developer.apple.com/design/human-interface-guidelines/typography — HIG Typography — last changed 2025-12-16
- [A17] https://developer.apple.com/design/human-interface-guidelines/color — HIG Color — last changed 2025-12-16
- [A18] https://developer.apple.com/design/human-interface-guidelines/lockups — HIG Lockups — undated
- [A21] https://developer.apple.com/documentation/swiftui/tabviewstyle/sidebaradaptable — SwiftUI `sidebarAdaptable` — undated
- [A22] https://www.macrumors.com/2026/06/08/apple-announces-tvos-27/ — MacRumors — 2026-06-08
- [A23] https://9to5mac.com/2026/06/08/apple-announces-tvos-27-with-smart-downloads-new-podcasts-app-more/ — 9to5Mac — 2026-06-08
- [A24] https://9to5mac.com/2025/10/13/apple-tv-rebranded-as-just-apple-tv/ — 9to5Mac — 2025-10-13
- [A25] https://www.macrumors.com/2025/11/03/apple-tv-plus-rebrand-official/ — MacRumors — 2025-11-03
- [A26] https://9to5mac.com/2026/03/17/tvos-26-4-adds-powerful-new-genius-feature-for-apple-tv-4k/ — 9to5Mac, Genius Browse — 2026-03-17
- [A27] https://www.macrumors.com/2026/03/18/tvos-26-4-genius-browse-mode/ — MacRumors — 2026-03-18
- [A28] https://sixcolors.com/post/2026/07/stop-previews-from-autoplaying-on-apple-tv/ — Six Colors — 2026-07-03
- [A29] https://macrumors.com/2023/10/26/apple-tv-app-redesign-tvos-17-2 — MacRumors, tvOS 17.2 sidebar — 2023-10-26

**HBO Max**
- [H1] https://9to5mac.com/2025/04/01/max-rebrands-again-and-this-time-it-finally-succeeds/ — 9to5Mac — 2025-04-01
- [H2] https://9to5mac.com/2025/07/09/hbo-max-comes-full-circle-and-this-time-your-apps-will-auto-update/ — 9to5Mac — 2025-07-09
- [H4] https://press.wbd.com/us/media-release/new-max-navigation-menu-launches-today — WBD, new navigation, with images — 2025-01-28
- [H5] https://9to5google.com/2025/01/30/max-google-tv-redesign/ — 9to5Google — 2025-01-30
- [H6] https://popculture.com/streaming/news/hbo-makes-changes-to-max-streaming-platform/ — PopCulture — 2025-01-29
- [H7] https://press.wbd.com/us/media-release/max-updates-homepage-user-interface-enhanced-video-elements — WBD, homepage previews, with images — 2025-06-17
- [H8] https://www.tvtechnology.com/news/max-updates-homepage-user-interface — TV Technology — 2025-06-18
- [H9] https://thestreamable.com/max-user-interface-update-hbo-max-rebrand — The Streamable — 2025-06-17
- [H10] https://www.techradar.com/streaming/hbo-max/max-is-getting-its-own-ai-supported-homepage-update-but-dont-worry-it-wont-be-as-bad-as-netflixs-new-redesign — TechRadar, with a WBD GIF — 2025-06-17
- [H11] https://play.google.com/store/apps/details?id=com.wbd.stream — Google Play TV screenshots — read 2026-12-09, capture dates unknown
- [H12] https://apps.apple.com/us/app/hbo-max-stream-movies-tv/id1666653815 — App Store version history — read 2026-12-09
- [H13] https://help.hbomax.com/us-en/answer/detail/000002559 — HBO Max Help, "Getting around" — undated
- [H14] https://help.hbomax.com/us-en/answer/detail/000002558 — HBO Max Help, "What's playing" — undated
- [H15] https://press.wbd.com/us/media-release/hbo-max/hbo-max-celebrates-halloween-2026-horror-comes-home-collection — WBD, 2026 web screenshot — 2026-10-01
- [H16] https://en.wikipedia.org/wiki/Acquisition_of_Warner_Bros._Discovery_by_Paramount_Skydance — read 2026-12-09
- [H17] https://www.howtogeek.com/paramount-and-warner-bros-discovery-complete-their-merger-heres-what-it-means-for-you/ — How-To Geek — 2026-10-06
- [H18] https://www.thewrap.com/media-platforms/tv/hbo-max-paramount-bundle-launch-date-2027/ — TheWrap — 2026-11-09
- [H19] https://collider.com/hbo-max-latest-update-end-era-for-streamer-ai-mobile/ — Collider — 2026-07-31
- [H21] https://www.creativeboom.com/work/dixon-baxi-hbo-max/ — Creative Boom, 2023 Max identity — 2023 (exact date UNCONFIRMED)
- [H22] https://apps.microsoft.com/detail/hbo-max/9PJJ1K9DZMRS — Xbox listing with the old purple UI — last updated 2025-01-14

**Paramount+**
- [P1] https://thestreamable.com/paramount-plus-user-interface-review — The Streamable, UI review with a TV photo — 2025-08-22
- [P2] https://sixcolors.com/post/2026/07/stop-previews-from-autoplaying-on-apple-tv/ — Six Colors — 2026-07-03
- [P3] https://cordcuttersnews.com/pluto-tvs-new-app-is-rolling-out-now-as-paramount-overhauls-its-pluto-tv-paramount-apps/ — Cord Cutters News — 2026-08-16
- [P4] https://cordcuttersnews.com/pluto-tv-rolls-out-a-major-update-on-roku-tvs-roku-players/ — Cord Cutters News — 2026-09-02
- [P5] https://www.skydance.com/news/pluto-tvs-new-experience-brings-live-and-on-demand-entertainment-together — Paramount Skydance press — 2026-09-23
- [P6] https://www.techtimes.com/articles/320479/20260714/pluto-tv-tests-top-nav-redesign-backed-paramount-tech-stack-overhaul.htm — Tech Times — 2026-07-14
- [P7] https://news.designrush.com/paramount-plus-short-form-video-app-redesign-2026 — DesignRush — 2026-04-23
- [P8] https://www.thestar.com.my/tech/tech-news/2026/04/21/paramount-remakes-app-to-capitalize-on-popularity-of-short-videos — Reuters via The Star — 2026-04-21
- [P9] https://afb.org/aw/summer2026/paramount%2B-review — AFB AccessWorld — Summer 2026
- [P10] https://www.sec.gov/Archives/edgar/data/0002041610/000204161026000062/ex99_q326.htm — Paramount Skydance Q3 2026 results — 2026-11-09
- [P11] https://cordcuttersnews.com/paramount-pluto-tv-apps-continue-merging-together/ — Cord Cutters News — 2026-12-02
- [P12] https://boards.straightdope.com/t/question-about-the-paramount-tv-app/1034064 — forum thread, low authority — 2026-10-22
- [P13] https://blog.mercury.io/designing-great-streaming-tv-apps-pt-2-top-or-left-navigation/ — Mercury — undated (images 2022)
- [P15] https://www.goal.com/en-us/news/paramount-plus-review/blt044851cda0dcd3e6 — Goal, Paramount marketing images — 2026-05-06
- [P17] https://apps.apple.com/us/app/paramount/id530168168 — App Store version history — read 2026-12-09
