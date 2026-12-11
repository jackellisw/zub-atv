# Infuse 8 (tvOS / Apple TV) — Settings & Video Player Reference

Factual design reference compiled from Firecore support docs, Infuse 8.x release notes (through 8.5.x), and Firecore community threads. Unconfirmed details are marked **unverified**.

---

## (A) Settings

### Top-Level Structure & Order
Source: https://support.firecore.com/hc/en-us/articles/217534437-Settings-Overview | https://firecore.com/releases

- Accessed via the **Gear icon** on the Apple TV Home Screen.
- Vertical menu listing top-level sections. Documented tvOS order:
  1. **Shares** (network shares, media servers, cloud drives)
  2. **Library** (library indexing and folder/favorite inclusion)
  3. **General** (UI layout, filenames, Up Next, spoilers, appearance)
  4. **Playback** (video, skip behavior, caching, subtitles, audio boost, stats)
  5. **Parental Controls** (PIN and rating restrictions)
- Additional sections documented in Firecore's *Settings Overview* (either top-level or nested depending on tvOS build): **Sync**, **Metadata & Artwork**, **Collections & Groups**, **Audio**, **Language**.
- Infuse **8.3.2** reorganized the Apple TV Settings screen into cleaner categories; exact post-8.3.2 top-level ordering on tvOS is **unverified**.

### Settings Pages & Rows
Sources: https://support.firecore.com/hc/en-us/articles/217534437-Settings-Overview | https://support.firecore.com/hc/en-us/articles/215091477-Setting-Up-Your-Library | https://support.firecore.com/hc/en-us/articles/217535877-Audio-Options-Capabilities | https://firecore.com/releases

- **Shares** *(submenu)*
  - Add/edit/remove SMB, NFS, SFTP, UPnP/DLNA shares, cloud drives (Google Drive, OneDrive, Dropbox, iCloud Drive), and media servers (Plex, Emby, Jellyfin).
  - Transcoding options for Plex, Emby, and Jellyfin *(picker/submenu, added in 8.5; exact row names unverified)*.
- **Library** *(submenu)*
  - Library Mode *(toggle — aggregates sources into Movies, TV Shows, Genres; unavailable for UPnP/DLNA)*.
  - Per-share / per-favorite inclusion list *(checkable toggles to include or exclude each Favorite/folder from Library indexing)*.
  - Manual library scan trigger *(action row; exact label unverified)*.
- **General**
  - **Show Filenames** *(toggle)* — raw filenames vs. scraped titles.
  - **File Management** *(toggle)* — permit deleting remote files.
  - **List View** *(toggle, Apple TV only)* — switch browsing between Grid View and List View.
  - **Details View** *(picker: New / Modern / Classic)* — media details layout (in *New*, specs & description sit beside action buttons).
  - **Sort Order** *(picker)* — default file/library sort order.
  - **Show Poster Titles** *(toggle)* — show/hide titles below posters in grid view.
  - **Appearance** *(system-managed)* — Light/Dark theme follows `tvOS Settings > General > Appearance`.
  - **App Icon** *(picker: Light / Dark)*.
  - **Up Next List** *(picker: includes Watching Only vs. Watching + Recently Added / Off; exact third label unverified)*.
  - **Watched Indicators** *(toggle)* — show/hide watched overlays in grid view.
  - **Picks of the Day** *(toggle)*.
  - **Hide Spoilers** *(toggle)* — blurs descriptions and thumbnails for unwatched TV episodes.
  - **Auto-Select Next** *(toggle)* — auto-highlights next episode after finishing one.
  - **Share Crash Data** *(toggle)*.
- **Sync**
  - **Trakt** *(submenu)* — sign in, automatic scrobbling, watched-state and rating sync.
  - **iCloud Sync** *(toggle)* — syncs library details, favorites, and watch history across Apple devices.
- **Metadata & Artwork**
  - **Metadata Fetching** *(toggle)* — fetch metadata/art from TMDB.
  - **Prefer Embedded Artwork** *(toggle)* — read artwork embedded in video files.
  - **Prefer Local Artwork** *(toggle)* — prefer local poster/backdrop image files.
  - **Prefer Local Metadata** *(toggle)* — prefer local NFO/XML files.
  - **Show Logos** *(toggle)* — clear-art title logos for movies/TV shows.
  - **Show External Ratings** *(toggle)* — external ratings (e.g., TMDB/Metacritic).
- **Collections & Groups**
  - **Group Movies Into Collections** *(toggle)*; **Group TV Shows Into Collections** *(toggle)*.
  - **TMDB Collections** *(toggle)*; **Custom Collections** *(toggle)*.
  - **Details View** *(toggle)* — selecting a collection opens its details page.
  - **Smart Groups** *(toggle)* — groups multiple cuts/resolutions/copies of the same movie.
- **Playback**
  - **Zoom Mode** *(picker)* — default video scaling/aspect ratio.
  - **Show Subtitles** *(toggle)* — auto-enable subtitles when matching track exists.
  - **Continuous Playback** *(toggle)* — auto-play next episode/file in sequence.
  - **Resume Playback** *(picker; exact options unverified)*.
  - **Skip Mode** *(picker: Time / Chapters / Videos)* — maps remote edge-clicks.
  - **Forward / Backward Skip** *(picker: seconds; exact increments unverified)*.
  - **Chapter Controls** *(toggle, Apple TV)* — edge-clicks skip chapters when On, 10s when Off.
  - **Skip Intros & Credits** *(picker: On / Auto (Delay) / Auto (Instant) / Off)*.
  - **Streaming Cache** *(picker: Auto / Limited / Memory Only / Legacy)*.
  - **Playback Speed** *(picker; exact steps unverified)*.
  - **Deinterlacing** *(picker/toggle; exact values unverified)*.
  - **AI Upscaling** *(picker: Auto / Enabled / Disabled)*.
  - **Dolby Vision (Profile 8)** *(toggle)* — disables DV to fall back to HDR10.
  - **HDR Subtitles Brightness** *(picker/slider; exact control type unverified)*.
  - **Ambient Mode** *(toggle, 8.3.3+)* — scene-matched color glow in SDR letterbox/pillarbox bars.
  - **Playback Stats (HUD)** *(toggle, 8.3.3+)* — real-time technical stats overlay.
  - **Volume Boost / Center Channel Boost** *(picker/toggle; exact Settings vs. in-player split unverified)*.
- **Audio**
  - Output format is system-managed via `tvOS Settings > Video and Audio > Audio Format` (**Auto** [uncompressed LPCM up to 7.1, 24-bit/48kHz], **Dolby Digital 5.1**, **Stereo**).
  - Supports Dolby Atmos (E-AC3 / Dolby MAT), Spatial Audio, DTS-HD MA, TrueHD, FLAC.
  - Exact standalone **Audio** submenu rows inside tvOS Settings (vs. Playback) are **unverified**.
- **Language**
  - **Audio** *(picker)*; **Subtitles** *(picker)*; **Metadata** *(picker)*; **Artwork** *(picker; separate metadata & artwork language pickers added/expanded in 8.4)*.
- **Parental Controls**
  - **Restrictions** *(toggle)*; **Change Passcode** *(submenu)*; **Search Lock** *(toggle)*; **Allowed Movie/TV Show Ratings** *(submenu/picker)*; **Require PIN** *(picker: e.g., Every Play / Every Session)*. *(Face/Touch ID, App Lock, Disable Files App are iOS/macOS/visionOS-only.)*

### Per-Section Show/Hide Options
Source: https://support.firecore.com/hc/en-us/articles/217528377-Managing-Favorites-Lists | https://support.firecore.com/hc/en-us/articles/215091477-Setting-Up-Your-Library

- **Library sources:** `Settings > Library` exposes checkboxes to show/hide each Share/Favorite in the unified Library.
- **Up Next row:** `Settings > General > Up Next List` filters between full list, **Watching Only**, or off.
- **Home Screen Favorites & Lists:** Managed directly on the Home/Library screens rather than Settings — long-press **Select** on any folder or Library category on Apple TV to pin as a **Favorite** (icon) or **List** (horizontal row), or to hide/remove it (expanded in Infuse 8.4).
- Dedicated per-category (Movies / TV Shows / Genres) show/hide toggles inside Settings: **unverified**.

### Row Value Display, Preview Pane, Navigation & Visual Style
Source: https://support.firecore.com/hc/en-us/articles/217534437-Settings-Overview | https://firecore.com/blog/14299

- **Siri Remote navigation:** Directional swipe/click moves focus vertically; **Select** toggles booleans, cycles/opens pickers, or pushes submenus; **Back / Menu** pops back one level (from 8.3.2+, tapping Menu on the Home Screen scrolls to top).
- **Native tvOS alignment:** Follows first-party tvOS light/dark system appearance and UI conventions.
- **Row value display** (right-aligned current value text, disclosure chevrons, inline On/Off vs. checkmark pickers): **unverified**.
- **Description / preview pane** (whether tvOS Settings uses Apple's 2-column split layout with left icon/description pane vs. single-column list): **unverified**.
- **Visual details** (exact section heading style, font weights/sizes, focus scale/elevation/highlight color): **unverified**.

---

## (B) Video Player

### Architecture & At-Rest State
Source: https://support.firecore.com/hc/en-us/articles/215564857-Playback-Controls | https://firecore.com/releases

- Uses Firecore's **custom built-in video player** (not native `AVPlayerViewController`) to decode MKV, ISO, BDMV, Dolby Vision Profile 8, HDR10+, VVC/H.266 (8.4+), and lossless audio without transcoding.
- Because it is custom, it does **not** inherit system tvOS Accessibility subtitle styles.
- **At rest:** Full-bleed video with all controls hidden. Only active subtitles render on screen, plus optional **Ambient Mode** (8.3.3+, glowing SDR letterbox bars) and optional **Playback Stats HUD** (8.3.3+) if toggled on.

### Siri Remote Click & Hold Interactions
Source: https://support.firecore.com/hc/en-us/articles/215564857-Playback-Controls | https://firecore.com/releases

- **Single-click Select or Play/Pause:** Toggles Play/Pause and displays the timeline/scrubber overlay *(exact buttons/chrome shown while paused are unverified)*.
- **Click & hold Select (added 8.3.2):** Temporarily plays at **2x speed** while held.
- **Click left / right edge of touch surface:**
  - **10s Skip** (or custom Forward/Backward Skip duration) when `Chapter Controls` is Off / `Skip Mode` = `Time`.
  - **Chapter Skip** when `Chapter Controls` is On / `Skip Mode` = `Chapters`.
  - **Next / Previous Video** when `Skip Mode` = `Videos` (quick skip also added in 8.5).
- **Click & hold left / right:** Fast-Forward / Rewind; clicking again increases speed.

### Swipe Down (Playback Options Panel)
Source: https://support.firecore.com/hc/en-us/articles/215564857-Playback-Controls | https://support.firecore.com/hc/en-us/articles/215654577-Using-Subtitles | https://firecore.com/blog/14299

- **Swipe down** during playback opens the tabbed playback options overlay (redesigned in Infuse 8 closer to native tvOS controls).
- Documented tabs *(exact left-to-right tab order in Infuse 8 is unverified)*:
  - **Info:** Title metadata, plot synopsis, cast, and stream resolution/codec summary *(exact field layout unverified)*.
  - **Subtitles:** Track selector (embedded + local sidecar), **Get More...** (OpenSubtitles search/download; swipe across downloaded item to delete), **Time Offset**, and subtitle styling controls.
  - **Audio:** Audio track selector (language, codec, channel layout; external audio tracks added in 8.4), **Volume Boost** (up to 300%), **Center Channel Boost**, and **Audio Delay** (ms lip-sync offset).
  - **Video:** **Zoom Mode** (aspect ratio/scaling), **Playback Speed**, **Deinterlacing**, **AI Upscaling**, **Ambient Mode** (8.3.3+), **Playback Stats (HUD)** toggle (8.3.3+), and server transcoding stream selector for Plex/Emby/Jellyfin (8.5+).
  - **Chapters:** Text list of embedded chapter titles and timestamps to jump directly to a scene.

### Swipe Up Behaviour
Source: https://support.firecore.com/hc/en-us/articles/215564857-Playback-Controls

- Firecore's official Apple TV *Playback Controls* guide documents **swipe down** (not swipe up) as the gesture to open playback options.
- Community threads discuss requests for swipe-up bottom controls and minor sub-version tweaks; exact swipe-up behavior in current Infuse 8.x is **unverified**.

### Scrubbing, Thumbnails & Time Labels
Source: https://support.firecore.com/hc/en-us/articles/215564857-Playback-Controls | https://firecore.com/releases

- **Jog-wheel scrubbing:** Pause video, rest finger on outer ring until the jog-wheel icon appears, then rotate circularly to scrub forward/backward.
- **Linear scrubbing:** Pause video and swipe left/right on the touch surface.
- **Scrubbing thumbnails:** Infuse displays basic preview hints during scrubbing; server-side Jellyfin **Trickplay** thumbnails are not confirmed (active community request). Thumbnail frame size/aspect ratio is **unverified**.
- **Time labels:** Shows elapsed and remaining playback time (character spacing refined in 8.3.5; RTL playback bar fixed in 8.3.3). Community reports note remaining time historically hides near the end of long videos.
- **"Ends at" local finish time:** Not confirmed in Infuse 8 on tvOS (active community feature request).

### Playback Info / Stats Overlay (HUD)
Source: https://firecore.com/releases | https://firecore.com/blog/14578

- Introduced in **Infuse 8.3.3**; toggled on/off from the in-player **Video** tab.
- Displays real-time stream diagnostics: video codec (e.g., HEVC, AVC), resolution, framerate, bit depth, video range / HDR format (Dolby Vision, HDR10), and bitrate.
- Exact HUD screen position (corner/anchor), card styling, and whether audio/network buffer stats appear are **unverified**.

### Track Pickers & Subtitle Styling Options
Source: https://support.firecore.com/hc/en-us/articles/215654577-Using-Subtitles | https://firecore.com/releases

- **Track pickers:** Inline lists inside the **Audio** and **Subtitles** tabs. Supports embedded tracks, sidecar files matching filename (`Movie-2010-en.srt`, excluding UPnP/DLNA), OpenSubtitles downloads via **Get More...**, and track switching during Plex/Emby/Jellyfin transcoding (8.5.4+).
- **Subtitle formats:** SRT (color tags added in 8.3.3), SSA/ASS, VTT, PGS/SUP, VOBSUB.
- **Subtitle styling (text-based tracks like SRT):** Managed inside the in-player **Subtitles** tab:
  - Confirmed controls: **Size**, **Weight**, **Color**, **Outline / Border**, **Drop Shadow**, **Background**, **Vertical Position**, **Time Offset**, **HDR Subtitles Brightness**, plus automatic encoding detection.
  - Exact font family choices, numeric steps, and exact row order are **unverified**.
  - **Limitations:** Image-based subtitles (PGS, VOBSUB) and heavily styled embedded tracks (ASS/SSA) have restricted or locked styling.

### Skip Intro / Credits, Next-Episode Prompt & Chapters
Source: https://support.firecore.com/hc/en-us/articles/217534437-Settings-Overview | https://firecore.com/releases

- **Skip Intro / Credits / Recaps:** Powered by server markers and community databases (IntroDB; community-powered intros/credits/recaps expanded in 8.4). Modes in `Settings > Playback > Skip Intros & Credits`:
  - **On:** Displays manual on-screen skip button *(exact button placement/style unverified)*.
  - **Auto (Delay):** Auto-skips after a **3-second delay**.
  - **Auto (Instant):** Skips immediately with no delay.
  - **Off:** Disabled.
- **Next-Episode Prompt:** Controlled by **Continuous Playback** (auto-plays next episode upon completion) and **Auto-Select Next** (highlights next episode in UI). No confirmed Netflix/Plex-style corner countdown prompt card (remains a community request). Includes an **"Are you still watching?"** ("Wake me up") pause prompt during long continuous sessions.
- **Chapter navigation:** Jump via Siri Remote left/right edge-clicks (`Chapter Controls` enabled / `Skip Mode` = `Chapters`) or via the text-only **Chapters** tab in the swipe-down menu. **Chapter image thumbnails** are not supported (community wishlist item). Whether chapter tick marks appear on the scrubber bar is **unverified**.

### Player Visual Design
Source: https://firecore.com/blog/14299 | https://firecore.com/blog/14498 | https://firecore.com/releases

- **Infuse 8 redesign:** Streamlined, minimalist player controls aligned closer to native tvOS styling.
- **Liquid Glass & blur:** Translucent "Liquid Glass" buttons and dynamic scrubber blur introduced in **8.2.5** and refined in **8.2.7** (toned down glassy seek bar and button effects to preserve subtitle readability and reduce distraction).
- **Ambient Mode (8.3.3+):** Optional scene-matched ambient glow filling black letterbox/pillarbox bars on SDR content.
- **Typography & layout positions:** Tabular/spaced time labels refined in 8.3.5; RTL playback bar layout supported (fixed in 8.3.3). Exact font families/sizes, corner radii, padding, and exact top/bottom anchor coordinates of title, scrubber, and tab panel are **unverified**.
