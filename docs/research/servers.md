# Media server APIs: Jellyfin, Emby, Plex

Researched 2026-12-07 for Zen Media (see `PROJECT_BRIEF.md`). It covers what a Swift client needs for sign-in, library sync, home rows, artwork, direct play, progress reporting, trickplay and skip segments.

How the facts were checked:

- **[src]**: read in the Jellyfin server source at tag `v12.4`.
- **[spec]**: read in the Jellyfin OpenAPI stable spec, which reports version `12.4.0`.
- **[live]**: run with curl against the public demo server `https://demo.jellyfin.org/stable` (version 12.4.0) on 2026-12-07.
- **UNCONFIRMED**: not verified. Check it before relying on it.

Key sources:

- OpenAPI spec: https://api.jellyfin.org/openapi/jellyfin-openapi-stable.json (browsable at https://api.jellyfin.org/)
- Server source: https://github.com/jellyfin/jellyfin/tree/v12.4
- Releases: https://github.com/jellyfin/jellyfin/releases

---

## Part A: Jellyfin

### A0. Version and what changed

- **The current stable release is 12.4**, published 2026-10-26. The 12.x line began with 12.0 on 2026-09-08. The last 10.11 release was 10.11.11, on 2026-06-06. There is no 11.x. Sources: the [releases page](https://github.com/jellyfin/jellyfin/releases) and [v12.4](https://github.com/jellyfin/jellyfin/releases/tag/v12.4).
- The 12.0 changes that matter to us are below. Source: the [12.0 release notes](https://github.com/jellyfin/jellyfin/releases/tag/v12.0).
  - **Legacy authorization is off by default**, and a migration turns it off on upgraded servers too. Details are in A2.
  - The `/emby/*` and `/mediabrowser/*` route prefixes were removed.
  - `GET /QuickConnect/Initiate` was removed. Use `POST`.
  - Sorting by name now uses `SortName` and `CleanName`.
  - Image endpoints no longer upscale past the source resolution.
- The brief says the owner runs Jellyfin but does not give the version. Read `Version` from `/System/Info/Public` at sign-in. Target 12.x, and treat 10.11 as best effort. The endpoints below exist in 10.10 and later. UNCONFIRMED: that every field below exists on 10.11.

### A1. LAN discovery and public info

**UDP discovery** [src: `src/Jellyfin.Networking/AutoDiscoveryHost.cs`, `MediaBrowser.Model/ApiClient/ServerDiscoveryInfo.cs`]

- Send the UTF-8 text `who is JellyfinServer?` as a UDP broadcast to port **7359**, for example to `255.255.255.255:7359` or the subnet broadcast address.
  - The server matches the text case-insensitively with `Contains`.
  - The server listens on `IPAddress.Any`.
- The server replies by unicast to the sender's address and port. The reply is UTF-8 JSON in PascalCase:
  ```json
  {"Address":"http://192.168.1.10:8096","Id":"<serverId hex32>","Name":"<friendly name>","EndpointAddress":null}
  ```
- The server answers only when `NetworkConfiguration.AutoDiscovery` is true. It defaults to true. [src: `MediaBrowser.Common/Net/NetworkConfiguration.cs:108`]
- Collect replies for about 2 seconds, then dedupe them by `Id`.
- tvOS needs the multicast networking entitlement (`com.apple.developer.networking.multicast`) to send a broadcast. UNCONFIRMED: whether a free account can get it. If it cannot, fall back to typing the address by hand.

**`GET /System/Info/Public`** needs no auth. [spec] [live]

```json
{"LocalAddress":"http://172.17.0.2:8096/stable","ServerName":"Stable Demo","Version":"12.4.0",
 "ProductName":"Jellyfin Server","OperatingSystem":"","Id":"f0b3381645f04afb9a0e392e74b6a1b0",
 "StartupWizardCompleted":true}
```

- Use it to check the address the user typed and to read `Version`.
- `Id` is the server id. Key the per-server storage by it.

### A2. Authorization header

Source: [src: `Jellyfin.Server.Implementations/Security/AuthorizationContext.cs`]

```
Authorization: MediaBrowser Client="Zen Media", Device="Apple TV", DeviceId="<stable uuid>", Version="1.0.0", Token="<accessToken>"
```

- The scheme name must be `MediaBrowser`, matched case-insensitively. The scheme `Emby` is accepted only when legacy auth is on.
- The parameters are comma-separated `Key="value"` pairs. The server URL-decodes each value, so percent-encode any value that contains `"` or `,`.
- Leave out `Token=` before sign-in. Quick Connect `Initiate` still needs `DeviceId` (see A3).
- The server records a token against a `DeviceId`.
  - Signing in again with the same `DeviceId` logs out that user's earlier session on the device and deletes its token. [src: `SessionManager.cs` `GetAuthorizationToken`]
  - Generate `DeviceId` once and keep it in the small guaranteed store.
- **Legacy auth on 12.x.** `EnableLegacyAuthorization` defaults to false, and the 12.0 migration `20260531160000_DisableLegacyAuthorization` turns it off on upgraded servers. With it off, the server ignores:
  - the `X-Emby-Authorization` header
  - the `X-Emby-Token` and `X-MediaBrowser-Token` headers
  - the `api_key` query parameter

  Measured on the 12.4 demo [live]:

  | How the token was sent | Status |
  |---|---|
  | `Authorization: MediaBrowser ...` | 200 |
  | `?ApiKey=<token>` | 200 |
  | `X-Emby-Token` header | 401 |
  | `?api_key=<token>` | 401 |

- **For URLs handed to mpv** (stream, subtitle, trickplay), append `ApiKey=<token>`. Query names in ASP.NET match case-insensitively. Some of these endpoints answer without auth (see A8), but send the key anyway. The server's own subtitle and trickplay URLs already use `ApiKey=`. [live: tiles.m3u8]

### A3. Sign-in: Quick Connect, then username and password

All of these work without a token. Send the header from A2 without `Token=`.

**Quick Connect** [spec] [live] [src: `Emby.Server.Implementations/QuickConnect/QuickConnectManager.cs`, `Jellyfin.Api/Controllers/QuickConnectController.cs`]

| Step | Request | Response |
|---|---|---|
| 1. Is it on? | `GET /QuickConnect/Enabled` | JSON `true` or `false` |
| 2. Start | `POST /QuickConnect/Initiate`, no body | `QuickConnectResult`, or 401 "Quick connect is disabled" |
| 3. Poll | `GET /QuickConnect/Connect?secret=<Secret>` | `QuickConnectResult`, or 404 for an unknown or expired secret |
| 4. Exchange | `POST /Users/AuthenticateWithQuickConnect` with body `{"Secret":"<Secret>"}` | `AuthenticationResult` |

- A `QuickConnectResult` looks like this [live]:
  ```json
  {"Authenticated":false,"Secret":"4D1C0111...8EE8","Code":"358114","DeviceId":"...",
   "DeviceName":"curl","AppName":"Research","AppVersion":"0.1","DateAdded":"2026-12-07T22:38:22Z"}
  ```
- Show `Code` on screen. It is 6 digits. The user approves it in another signed-in client, which calls `POST /QuickConnect/Authorize?code=`.
- Poll every 2 to 5 seconds until `Authenticated` is true. Requests expire after **10 minutes** (`Timeout = 10`). On a 404, start a new request.
- `Initiate` throws if `DeviceId` is empty, so the header must carry `DeviceId`, `Device`, `Client` and `Version`.

**Username and password**

- `POST /Users/AuthenticateByName` with body `{"Username":"...","Pw":"..."}`. [spec] [live]
- A blank password is the empty string.

**`AuthenticationResult`** [spec] [live]

- Fields: `AccessToken`, `ServerId`, `SessionInfo`, `User.Id` (32-digit hex without dashes), `User.Name`, and `User.Policy` and `User.Configuration` (these include audio and subtitle language preferences).
- Save `AccessToken` and `User.Id`.
- Most user endpoints take an optional `userId` query parameter. It defaults to the token's user. [live: `/UserViews` worked without `userId`]

### A4. Libraries and item queries

**Libraries.** `GET /UserViews` [spec] [live]

- Returns `BaseItemDtoQueryResult`.
- Keep the items whose `CollectionType` is `movies` or `tvshows`. Each library's `Id` is the `parentId` for item queries.
- Other values seen: `music`, `playlists`, and `boxsets` (UNCONFIRMED).

**Item list.** `GET /Items` [spec]

The parameters we use:

| Parameter | Value |
|---|---|
| `parentId` | the library id |
| `recursive` | `true` |
| `includeItemTypes` | `Movie`, `Series`, `Season`, `Episode`, comma-separated |
| `fields` | comma-separated `ItemFields` (see below) |
| `enableUserData` | `true` |
| `enableImages` | `true` |
| `imageTypeLimit` | `1` |
| `enableImageTypes` | `Primary,Backdrop,Thumb,Logo` |
| `sortBy` | `SortName`, `DateCreated`, `PremiereDate`, `CommunityRating`, `ProductionYear`, `DatePlayed`, `Random`, `ParentIndexNumber`, `IndexNumber`, ... |
| `sortOrder` | `Ascending` or `Descending` |
| `startIndex` | paging offset |
| `limit` | page size |
| `enableTotalRecordCount` | `false` on pages after the first, which saves a COUNT |

Filters: `ids` (comma-separated), `isPlayed`, `filters=IsResumable|IsFavorite|IsPlayed|IsUnplayed`, `minDateLastSaved` (see A6), `searchTerm`, `genres` (pipe-separated), and `years`.

**Response.** `{"Items":[BaseItemDto],"TotalRecordCount":n,"StartIndex":n}`.

**Request these `fields`:**

```
Overview,Genres,ProviderIds,DateCreated,OriginalTitle,Taglines,Studios,People,Etag,
MediaSources,MediaStreams,Chapters,Trickplay
```

The last four are heavy. A6 says which calls should include them.

The full `ItemFields` enum [spec]: AirTime, CanDelete, CanDownload, ChannelInfo, Chapters, Trickplay, ChildCount, CumulativeRunTimeTicks, CustomRating, DateCreated, DateLastMediaAdded, DisplayPreferencesId, Etag, ExternalUrls, Genres, ItemCounts, MediaSourceCount, MediaSources, OriginalTitle, Overview, ParentId, Path, People, PlayAccess, ProductionLocations, ProviderIds, PrimaryImageAspectRatio, RecursiveItemCount, Settings, SeriesStudio, SortName, SpecialEpisodeNumbers, Studios, Taglines, Tags, RemoteTrailers, MediaStreams, SeasonUserData, DateLastRefreshed, DateLastSaved, RefreshState, ChannelImage, EnableMediaSourceDisplay, Width, Height, ExtraIds, LocalTrailerCount, IsHD, SpecialFeatureCount.

**`BaseItemDto` fields to map** [spec] [live]

These fields always come back:

- `Id`, `Name`, `Type` (`Movie`, `Series`, `Season`, `Episode`), `ServerId`, `IsFolder`, `ProductionYear`, `PremiereDate`, `UserData` (described below).
- `RunTimeTicks`. 1 tick is 100 ns, so 10,000,000 ticks make 1 second.
- `OfficialRating` (for example `PG`), `CommunityRating` (float), `CriticRating` (float or null).
- `ImageTags`: a map from image type to tag, for example `{"Primary":"a131...","Logo":"66c2...","Thumb":"e5c0..."}`. `BackdropImageTags`: an array. `ImageBlurHashes`: `{type:{tag:blurhash}}`, useful as placeholders.
- Episodes also return `SeriesId`, `SeriesName`, `SeasonId`, `SeasonName`, `IndexNumber` (episode number), `ParentIndexNumber` (season number), `SeriesPrimaryImageTag`, `ParentBackdropItemId`, `ParentBackdropImageTags`, `ParentLogoItemId`, `ParentLogoImageTag`, `ParentThumbItemId` and `ParentThumbImageTag`.
- Series also return `Status`, `ChildCount` and `UserData.UnplayedItemCount`.

These come back only when named in `fields`:

- `Overview`, `Genres`
- `ProviderIds`, for example `{"Imdb":"tt0074236","Tmdb":"9878"}` (series may also carry `Tvdb`)
- `DateCreated`, `Etag`, `Chapters`, `Trickplay`, `MediaSources`

`UserData` (`UserItemDataDto`) [spec] [live]:

```json
{"PlayedPercentage":47.14,"PlaybackPositionTicks":8939839898,"PlayCount":51,"IsFavorite":false,
 "LastPlayedDate":"2026-12-07T22:32:58Z","Played":true,"Key":"...","ItemId":"f717d85d..."}
```

Folders also carry `UnplayedItemCount`.

`Chapters[]` contains `StartPositionTicks`, `Name`, `ImageTag` and `ImageDateModified`. A chapter image is at `/Items/{id}/Images/Chapter/{chapterIndex}?tag=`.

**Shortcuts for series pages** [spec]

- `GET /Shows/{seriesId}/Seasons?fields=...&enableUserData=true`
- `GET /Shows/{seriesId}/Episodes?seasonId=<id>&fields=...&enableUserData=true`. It also takes `season=<n>`, `startItemId` and `adjacentTo`.
- `GET /Items/{itemId}` returns one full `BaseItemDto` with every field. Use it for the details page and before playback.

### A5. Home rows

**Continue Watching.** `GET /UserItems/Resume` [spec] [live]

```
?limit=20&mediaTypes=Video&fields=Overview,PrimaryImageAspectRatio&enableUserData=true
&enableImageTypes=Primary,Backdrop,Thumb,Logo&imageTypeLimit=1
```

- Returns `BaseItemDtoQueryResult`, ordered by last played.
- The old `/Users/{userId}/Items/Resume` path is not in the 12.4 spec.

**Next Up.** `GET /Shows/NextUp` [spec] [live]

```
?limit=20&fields=Overview&enableUserData=true&enableResumable=false&enableRewatching=false
&nextUpDateCutoff=<ISO date, optional>
```

- Returns `BaseItemDtoQueryResult` of episodes.
- Use `enableResumable=false` so Next Up does not repeat Continue Watching.
- `seriesId=` gives the next episode for one show. The details page needs it for its Play button.

**Recently Added.** `GET /Items/Latest?parentId=<libraryId>&limit=20&fields=...&groupItems=true` [spec] [live]

- Returns a **plain JSON array**, not a query result.
- With `groupItems=true`, new episodes are grouped under their series.
- [live] The demo returned 1 of 11 movies for `limit=5`. It appears to hide items that are already played, which matches the `isPlayed` filter parameter. UNCONFIRMED: the exact default.
- Alternative: the app can build Recently Added from the local cache by sorting on `DateCreated` descending. That works offline.

### A6. Library sync: one full sync, then changes on each launch

What the server offers:

1. **`minDateLastSaved` filter on `/Items`** [src: `BaseItemRepository.TranslateQuery.cs:357`] [live]
   - It returns items whose `DateLastSaved >= value`.
   - Scans and metadata refreshes set `DateLastSaved` to the current UTC time. [src: `LibraryManager.cs:2667`, `ProviderManager.cs:833`]
   - `DateLastSaved` is **not** in `BaseItemDto`. [spec] [live: `fields=DateLastSaved` returned no value]
   - So use the response's HTTP `Date` header as the cursor. The server sends it [live], and it avoids clock skew. Subtract a safety margin of about 5 minutes.
2. **`minDateLastSavedForUser` does nothing different.** It applies exactly the same `DateLastSaved` predicate. It does **not** track user-data changes. [src: lines 362-364]
3. **User-data changes do not touch `DateLastSaved`.** [live]
   - I marked an item played. A `minDateLastSaved=<just before>` query then returned 0 items.
   - The `UserData` table has no modified timestamp. Its columns are `PlaybackPositionTicks`, `PlayCount`, `IsFavorite`, `LastPlayedDate`, `Played`, the stream indexes and `RetentionDate`. [src: `src/Jellyfin.Database/.../Entities/UserData.cs`]
   - `LastPlayedDate` changes on play and progress. Mark-unplayed sets it to **null**. [src: `BaseItem.cs` `ResetPlayedState`]
   - So sorting by `DatePlayed` cannot find items that were marked unplayed.
4. **`Etag` field.** It is `MD5(DateLastSaved.Ticks)` for a basic item. [src: `BaseItem.cs:2928`]
   - It is a cheap per-item "metadata changed" fingerprint.
   - Folders may override `GetEtagValues`. UNCONFIRMED for Series and Season.
5. **There is no tombstone or delete-log endpoint**, and Jellyfin has no sync endpoint. The `/Library/Movies/Updated`, `/Library/Series/Updated` and similar routes are POST notifications *to* the server, not queries. [spec]
6. **`GET /Items/Counts`** returns `MovieCount`, `SeriesCount`, `EpisodeCount` and more [live]. It is a cheap check that something changed.
7. **WebSocket** (while the app is open) [src: `SessionMessageType.cs`, `LibraryUpdateInfo.cs`, `UserDataChangeInfo.cs`]
   - Connect to `ws://host:8096/socket?ApiKey=<token>&deviceId=<id>`.
     - The middleware accepts a WebSocket upgrade on any path. `/socket` is the convention the web client uses. UNCONFIRMED: the demo returned 503 through its proxy.
   - Messages look like `{"MessageType":"...","Data":...}`.
   - `LibraryChanged.Data` carries the arrays `ItemsAdded`, `ItemsUpdated`, `ItemsRemoved`, `FoldersAddedTo` and `FoldersRemovedFrom`.
   - `UserDataChanged.Data` is `{"UserId":..., "UserDataList":[UserItemDataDto]}`.
   - The server sends `ForceKeepAlive` and expects a `KeepAlive` reply.
8. **The KodiSyncQueue plugin** offers an added, updated and removed log. It is a plugin and not installed by default. UNCONFIRMED: that it works on 12.x. Do not depend on it.

**Measured payloads** [live, 19 items on the demo]

| Request | Raw | gzip |
|---|---|---|
| Light: `enableImages=false&enableUserData=true`, no `fields` | 785 B per item (14,926 B total) | 2,509 B total |
| Full: Overview, Genres, ProviderIds, MediaSources, Chapters, Trickplay, People, Studios and more | about 5.9 KB per item (111,304 B total) | 23,470 B total |

- Response compression is on. [src: `Startup.cs:66` `AddResponseCompression`]
- With ASP.NET defaults it compresses plain HTTP, which is the LAN case. The demo's HTTPS proxy did not compress.

The owner's library is about 425 movies, 299 series, about 1,000 seasons (a guess) and 10,900 episodes, so roughly **12,600 items**. Inferred sizes:

- Light sweep: about 10 MB raw, about 1.7 MB gzip.
- Full sync with MediaSources: about 75 MB raw.
- Real remuxes have more streams per file than the demo's files, so expect more.

**Recommended strategy**

1. **First sync.**
   - Page `GET /Items?recursive=true&includeItemTypes=Movie,Series,Season,Episode&parentId=<lib>` with:
     ```
     fields=Overview,Genres,ProviderIds,DateCreated,OriginalTitle,Taglines,Studios,Etag
     &enableUserData=true&enableImageTypes=Primary,Backdrop,Thumb,Logo&imageTypeLimit=1
     &sortBy=SortName&limit=500&startIndex=N
     ```
   - Leave out `MediaSources`, `Chapters`, `Trickplay` and `People` here.
   - Record the first response's `Date` header as `cursor`.
2. **Details or play.** Call `GET /Items/{id}` for the heavy fields. Cache the result with the item's `Etag`. Refetch it when the `Etag` changes.
3. **On each launch or return to foreground**, show the cache immediately, then in the background:
   - Fetch the three home rows (A5) live. They are small.
   - Fetch **metadata changes**: the same query as step 1 plus `minDateLastSaved=<cursor - 5 min>`. Upsert the results, then set `cursor` from this response's `Date`.
   - Run a **light sweep**: page `GET /Items?recursive=true&includeItemTypes=Movie,Series,Season,Episode&enableImages=false&enableUserData=true&fields=Etag&limit=2000`. It returns every live `Id` with its `UserData` and `Etag`.
     - Delete local rows whose `Id` is missing. That is the deletion detection.
     - Overwrite local `UserData`. That gives played state, positions and favourites.
     - Any `Etag` mismatch the delta missed goes to a refetch with `ids=`.
   - This costs about 2 MB over gzip on the LAN. That is acceptable in the background. Measure JSON decode time on the real Apple TV.
4. **While the app is open**, apply WebSocket `LibraryChanged` and `UserDataChanged` messages as they arrive, refetching changed ids in batches with `ids=`. This keeps rows fresh between sweeps.
5. **If the light sweep proves slow on device**, run it only when `/Items/Counts` differs from local counts, or once every N hours. In between, refresh `UserData` from `/UserItems/Resume` plus `GET /Items?...&sortBy=DatePlayed&sortOrder=Descending&limit=200`.
   - The weakness: unplayed resets are missed until the next sweep.
   - Since this app is the main client, the app updates its own cache whenever it marks an item played or unplayed.

### A7. Images

Source: [spec] [live]

```
GET /Items/{itemId}/Images/{imageType}?tag=<tag>&fillWidth=<px>&fillHeight=<px>&quality=90
GET /Items/{itemId}/Images/Backdrop/{index}?tag=<BackdropImageTags[index]>&maxWidth=1920&quality=80
```

- **Image types:** `Primary` (poster), `Backdrop`, `Thumb` (16:9 landscape), `Logo` (transparent PNG), `Banner`, `Art`, `Chapter`, and others.
- **Size parameters:** `maxWidth`, `maxHeight`, `width`, `height`, `fillWidth` and `fillHeight`. `fill*` scales to cover the box; [live] `fillWidth=400` returned 400x574. Since 12.0 the server never upscales.
- **Other parameters:** `quality` (0 to 100, default 90), `format` (`Jpg`, `Png`, `Webp`, ...), and `blur`.
- **The image endpoints need no auth.** [spec: security None] [live]
- **Format negotiation:** without `format`, the server picks from the `Accept` header. [live] `Accept: image/webp` returned WebP at 23 KB; the default was JPEG.
- **Caching:** with `tag` present, the response carries `Cache-Control: public, max-age=31536000, immutable` and `ETag: "<tag>"` [live]. A new tag means a new image, so cache on disk keyed by `itemId/type/index/tag/size`.
- **Episode artwork:** still = the episode's own `Primary`; poster = `SeriesId` with `SeriesPrimaryImageTag`; backdrop = `ParentBackdropItemId` with `ParentBackdropImageTags[0]`; logo = `ParentLogoItemId` with `ParentLogoImageTag`.
- A path-form alternative exists: `/Items/{id}/Images/{type}/{index}/{tag}/{format}/{maxWidth}/{maxHeight}/{percentPlayed}/{unplayedCount}`.

### A8. PlaybackInfo with forced direct play, then the stream URL

**Request.** `POST /Items/{itemId}/PlaybackInfo` [spec] [live]

- Query parameters (all optional): `userId`, `mediaSourceId`, `audioStreamIndex`, `subtitleStreamIndex` and `startTimeTicks`.
- Body: `PlaybackInfoDto`.

```json
{"MaxStreamingBitrate":1000000000,"EnableDirectPlay":true,"EnableDirectStream":false,
 "EnableTranscoding":false,"AutoOpenLiveStream":true,"MediaSourceId":"<optional>",
 "DeviceProfile":{"Name":"Zen Media","MaxStreamingBitrate":1000000000,"MaxStaticBitrate":1000000000,
  "DirectPlayProfiles":[{"Type":"Video"}],
  "TranscodingProfiles":[],"ContainerProfiles":[],"CodecProfiles":[],
  "SubtitleProfiles":[
   {"Format":"srt","Method":"External"},{"Format":"subrip","Method":"External"},
   {"Format":"ass","Method":"External"},{"Format":"ssa","Method":"External"},
   {"Format":"vtt","Method":"External"},{"Format":"pgssub","Method":"External"},
   {"Format":"subrip","Method":"Embed"},{"Format":"ass","Method":"Embed"},{"Format":"ssa","Method":"Embed"},
   {"Format":"pgssub","Method":"Embed"},{"Format":"dvdsub","Method":"Embed"},{"Format":"dvbsub","Method":"Embed"}]}}
```

- A `DirectPlayProfile` whose `Container`, `VideoCodec` and `AudioCodec` are all empty **matches everything**. The source says "Empty profiles always support all containers/codecs". [src: `MediaBrowser.Model/Extensions/ContainerHelper.cs`]
- With transcoding disabled, the server can only return direct play.

**Response.** `PlaybackInfoResponse` = `{"MediaSources":[MediaSourceInfo],"PlaySessionId":"...","ErrorCode":null}` [live]

`MediaSourceInfo` fields we need:

- `Id`: the media source id. For a single-version file it equals the item id.
- `Name`: the version name.
- `Path`, `Protocol` (`File` or `Http`), `Container` (for example `mkv` or `mov`), `Size`, `Bitrate`, `RunTimeTicks`, `ETag`
- `SupportsDirectPlay` (true), `TranscodingUrl` (null)
- `DefaultAudioStreamIndex`, `DefaultSubtitleStreamIndex`. A subtitle index of -1 means none.
- `HasSegments`: whether media segments exist.
- `MediaStreams[]`, `MediaAttachments[]` (fonts, at `DeliveryUrl` `/Videos/{id}/{msid}/Attachments/{index}`)

`MediaStream` fields [spec]:

- **General:** `Index` (the ffprobe stream index, which is what to pass as `audioStreamIndex` and `subtitleStreamIndex`), `Type` (`Video`, `Audio`, `Subtitle`, `EmbeddedImage`), `Codec`, `Language` (ISO 639-2), `Title`, `DisplayTitle` (for example "AAC - Stereo - Default"), `IsDefault`, `IsForced`, `IsHearingImpaired` and `IsExternal`.
- **Audio:** `Channels`, `ChannelLayout`, `SampleRate`, `BitRate`, `Profile` (for example "MA" or "Dolby TrueHD + Dolby Atmos") and `AudioSpatialFormat`.
- **Video (for HDR and frame-rate matching):** `Width`, `Height`, `AverageFrameRate`, `RealFrameRate`, `ReferenceFrameRate`, `VideoRange` (`SDR` or `HDR`), `VideoRangeType` (`Unknown`, `SDR`, `HDR10`, `HLG`, `DOVI`, `DOVIWithHDR10`, `DOVIWithHLG`, `DOVIWithSDR`, `DOVIWithEL`, `DOVIWithHDR10Plus`, `DOVIWithELHDR10Plus`, `DOVIInvalid`, `HDR10Plus`), `DvProfile`, `DvLevel`, `DvBlSignalCompatibilityId`, `ColorTransfer`, `ColorPrimaries`, `BitDepth` and `Hdr10PlusPresentFlag`.
- **Subtitles:** `IsTextSubtitleStream`, `SupportsExternalStream`, `DeliveryMethod` (`Encode`, `Embed`, `External`, `Hls`, `Drop`), `DeliveryUrl` and `IsExternalUrl`.

**External subtitles** [src: `MediaBrowser.Model/Dlna/StreamInfo.cs:1254`, `Jellyfin.Api/Helpers/MediaInfoHelper.cs:500`]

- For a subtitle stream whose profile method is `External`, the server fills `DeliveryUrl`:
  ```
  /Videos/{itemId}/{mediaSourceId}/Subtitles/{index}/0/Stream.{format}?ApiKey=<token>
  ```
  This route takes the start position in ticks before `Stream`. The `/Videos/{itemId}/{mediaSourceId}/Subtitles/{index}/Stream.{format}` form also exists. [spec]
- Prefix the server base URL and give it to mpv with `sub-add`.
- Embedded subtitles (`IsExternal=false`) are read by mpv from the file itself, so their `DeliveryUrl` can be ignored.
- [live] Not seen on the demo, which has no subtitled items.

**Direct-play URL** [spec] [live]

```
GET /Videos/{itemId}/stream?static=true&mediaSourceId=<MediaSource.Id>&playSessionId=<id>&ApiKey=<token>
```

- `static=true` streams the original file with byte ranges.
- [live] `Range: bytes=0-1023` returned **206**, `Accept-Ranges: bytes` and `Content-Range: bytes 0-1023/180998964`.
- The extension form `/Videos/{id}/stream.mkv?static=true&...` also works.
- [live] The demo served the static stream even without auth. Send `ApiKey` anyway.
- There is no need to call PlaybackInfo before pressing Play if the cached item has `MediaSources`. Calling it anyway is cheap and returns the `PlaySessionId` used in reports.

### A9. Playback reporting and played state

Source: [spec] [live: all three returned 204]

| Event | Request | Body |
|---|---|---|
| Start | `POST /Sessions/Playing` | `PlaybackStartInfo` |
| Every 10 s, and on pause, resume, seek and track change | `POST /Sessions/Playing/Progress` | `PlaybackProgressInfo` (same fields as Start) |
| Stop, end, or app backgrounded | `POST /Sessions/Playing/Stopped` | `PlaybackStopInfo` |

Body for Start and Progress:

```json
{"ItemId":"<id>","MediaSourceId":"<msid>","PlaySessionId":"<from PlaybackInfo>",
 "PositionTicks":123450000,"PlayMethod":"DirectPlay","CanSeek":true,"IsPaused":false,
 "IsMuted":false,"AudioStreamIndex":1,"SubtitleStreamIndex":-1,"RepeatMode":"RepeatNone",
 "PlaybackStartTimeTicks":<optional>}
```

Body for Stop:

```json
{"ItemId":"<id>","MediaSourceId":"<msid>","PlaySessionId":"...","PositionTicks":123450000,"Failed":false}
```

- **The server decides played-to-completion** from position and runtime. [src: `ServerConfiguration.cs:133`]
  - At or above `MaxResumePct` (90 by default), the item is marked Played and the position is cleared.
  - Below `MinResumePct` (5 by default), no resume point is saved.
  - Items shorter than `MinResumeDurationSeconds` (300 by default) do not resume.
- Progress reports update `PlaybackPositionTicks` and `LastPlayedDate`. [src: `SessionManager.cs:975`]
- The server stores the audio and subtitle stream indexes in `UserData` (`AudioStreamIndex`, `SubtitleStreamIndex`). [src: `UpdatePlaybackSettings`, `UserData.cs`]
- **Mark played:** `POST /UserPlayedItems/{itemId}?datePlayed=<ISO, optional>`.
- **Mark unplayed:** `DELETE /UserPlayedItems/{itemId}`.
- Both return `UserItemDataDto`. Marking a series or season played applies to its children. [spec]
- **Read one item's user data:** `GET /UserItems/{itemId}/UserData`.
- **Set fields directly:** `POST /UserItems/{itemId}/UserData`.

### A10. Trickplay (scrubbing thumbnails)

Source: [spec] [live]

- **Availability.** Request `fields=Trickplay` on the item.
  - The field is keyed by media source id, then by thumbnail width:
    ```json
    "Trickplay":{"f717d85d...":{"320":{"Width":320,"Height":180,"TileWidth":10,"TileHeight":10,
                 "ThumbnailCount":190,"Interval":10000,"Bandwidth":7193}}}
    ```
  - It is null or empty when no trickplay exists. Generation is a per-library server option, and it runs as a scheduled task.
  - `TrickplayInfoDto`: `Width`, `Height` (one thumbnail), `TileWidth`, `TileHeight` (thumbnails per row and per column), `ThumbnailCount` (non-black thumbnails), `Interval` (ms between thumbnails), `Bandwidth` (bits per second).
- **Tile image.** `GET /Videos/{itemId}/Trickplay/{width}/{index}.jpg?mediaSourceId=<msid>&ApiKey=<token>`. [live] Tile 0 was a 3200x1800 JPEG (10x10 grid of 320x180), 856 KB.
- **To find thumbnail `n`** for position `t` ms: `n = t / Interval`, `perTile = TileWidth * TileHeight`, `tile = n / perTile`, `k = n % perTile`, `col = k % TileWidth`, `row = k / TileWidth`, then crop `(col*Width, row*Height, Width, Height)` from tile `tile`.
- **Playlist form.** `GET /Videos/{itemId}/Trickplay/{width}/tiles.m3u8?mediaSourceId=` returns an HLS image playlist with `#EXT-X-TILES:RESOLUTION=320x180,LAYOUT=10x10,DURATION=10` and tile URLs that already carry `ApiKey`. [live]
- Prefetch every tile when playback starts. A 2-hour film at 10 s intervals is about 720 thumbnails, which is 8 tiles.

### A11. Media segments (skip intro and credits)

- **Endpoint:** `GET /MediaSegments/{itemId}?includeSegmentTypes=Intro,Outro` [spec] [live]
- **Response:** `{"Items":[{"Id":"<uuid>","ItemId":"<id>","Type":"Intro","StartTicks":...,"EndTicks":...}],"TotalRecordCount":n,"StartIndex":0}`
  - The ticks are 100 ns units, the same as `RunTimeTicks`.
- **Types** (`MediaSegmentType`): `Unknown`, `Commercial`, `Preview`, `Recap`, `Outro` (credits) and `Intro`. [spec]
- `MediaSourceInfo.HasSegments` says whether any segments exist, which saves a request.
- **The server generates no segments itself.** The 12.4 source contains only the `IMediaSegmentProvider` interface and no implementation. [src]
  - Segments come from plugins: the official "Chapter Segments Provider", "Intro Skipper", and others. [docs: https://jellyfin.org/docs/general/server/metadata/media-segments]
  - [live] The demo returns empty lists for all 17 videos.
  - **Action for the owner:** install a segment plugin, or skip buttons will never appear.
- Fallback for credits: if there is no `Outro`, offer "Next episode" at 90% or at the last chapter. UNCONFIRMED: that this heuristic suits this library.

### A12. Other details

- **Ids:** responses use 32-digit lowercase hex without dashes (`Guid` "N" format), and requests accept either form. Store them as strings.
- **Dates:** ISO 8601 UTC, with up to 7 fractional digits. Swift's `ISO8601DateFormatter` needs `.withFractionalSeconds`. Seven digits may need a custom parser.
- **Errors:** a 401 means the token is invalid or revoked, so return to sign-in.
- **Sign-out:** `POST /Sessions/Logout` returns 204 and deletes the device record that holds the current token. [spec] [src: `SessionManager.Logout`]

---

## Part B: Emby (differences from Jellyfin)

Jellyfin forked from Emby 3.5 in 2018. The shapes (`BaseItemDto`, `UserData`, `MediaSources`, ticks, image URLs) are nearly the same. The differences that matter:

| Topic | Emby | Source |
|---|---|---|
| Discovery | UDP 7359, message `who is EmbyServer?`. The reply JSON has `Address`, `Id` and `Name`. | https://dev.emby.media/doc/restapi/Locating-the-Server.html |
| Auth header | `Authorization: Emby UserId="...", Client="...", Device="...", DeviceId="...", Version="..."` on every request. Clients also widely send it as `X-Emby-Authorization`. | https://dev.emby.media/doc/restapi/User-Authentication.html |
| Token | `X-Emby-Token: <token>` header, or the `api_key` query parameter. Jellyfin 12 rejects both. | same page, plus https://dev.emby.media/doc/restapi/API-Key-Authentication.html |
| Sign-in | `POST /Users/AuthenticateByName` with `Username` and `Pw`, returning `AccessToken`. Same as Jellyfin. | https://dev.emby.media/reference/RestAPI/UserService/postUsersAuthenticatebyname.html |
| Quick Connect | **None.** The nearest is the Emby Connect PIN sign-in, which needs an emby.media account linked to a server user. | https://dev.emby.media/doc/restapi/Emby-Connect.html |
| Route prefix | Routes work with or without `/emby`. Many items paths are user-scoped. | (see the next rows) |
| Item paths | `/Users/{UserId}/Items`, `/Users/{UserId}/Items/Resume`, `/Users/{UserId}/Items/Latest`, `/Users/{UserId}/Views`, `/Shows/NextUp?UserId=`. Jellyfin uses `/Items?userId=`, `/UserItems/Resume` and `/UserViews`. | https://dev.emby.media/reference/RestAPI/ItemsService/getUsersByUseridItems.html, https://dev.emby.media/reference/RestAPI/UserViewsService/getUsersByUseridViews.html |
| Delta | `/Users/{id}/Items` also has `MinDateLastSaved` and `MinDateLastSavedForUser`. UNCONFIRMED: whether Emby's ForUser variant tracks user-data changes. | getUsersByUseridItems page above |
| Played | `POST` and `DELETE /Users/{UserId}/PlayedItems/{Id}` | https://dev.emby.media/reference/RestAPI/PlaystateService/postUsersByUseridPlayeditemsById.html |
| Reporting | `POST /Sessions/Playing`, `/Sessions/Playing/Progress` and `/Sessions/Playing/Stopped`, with the same bodies | https://dev.emby.media/reference/RestAPI/PlaystateService/postSessionsPlaying.html |
| PlaybackInfo and stream | `POST /Items/{Id}/PlaybackInfo` and `/Videos/{Id}/stream?static=true&MediaSourceId=` | https://dev.emby.media/reference/RestAPI/MediaInfoService/postItemsByIdPlaybackinfo.html, https://dev.emby.media/reference/RestAPI/VideoService/getVideosByIdStream.html |
| Trickplay | **No Jellyfin-style tiles.** Emby uses Roku BIF: `GET /Videos/{Id}/index.bif`, plus `GET /Items/{Id}/ThumbnailSet`, which returns `PositionTicks` and `ImageTag` per thumbnail. | https://dev.emby.media/reference/RestAPI/BifService/getItemsByIdThumbnailset.html |
| Segments | **No MediaSegments API.** Intro and credits are chapter markers: each `Chapters[]` entry has `MarkerType`, one of `Chapter`, `IntroStart`, `IntroEnd` or `CreditsStart`. Request them with `Fields=Chapters`. | https://dev.emby.media/reference/pluginapi/MediaBrowser.Model.Entities.MarkerType.html |
| Licence | Some client features need Emby Premiere. UNCONFIRMED: whether that applies to third-party API clients. | — |

Design consequence: put `ServerClient` behind a protocol. Emby needs its own auth header builder, user-scoped paths, a BIF parser in place of tile cropping, and a chapter-marker-to-segment mapper.

**Verified against Emby 4.10.3.0** (`emby/embyserver:latest`, local test server, 2026-12-07) [live]. EmbyKit and JellyfinKit share one client in `MediaBrowserKit`; its `Dialect` holds the differences.

- Emby accepts Jellyfin's `Authorization: MediaBrowser ..., Token="..."` header, so no separate header builder is needed. In URLs Emby takes `api_key` and answers `ApiKey` with 401.
- `/System/Info/Public` has no `ProductName` and no `StartupWizardCompleted`. A missing product name is how sign-in tells Emby from Jellyfin.
- Item ids are small integers as strings (`"12"`), and media source ids are `mediasource_<id>`.
- `/Items` returns `UserData` only with `userId`. `ProductionYear`, `PremiereDate` and the ratings come back only when named in `fields`.
- `Etag` is the same for every item right after a scan and changes when that item's metadata is saved, so per-item comparison still finds changes.
- The default `/Shows/NextUp` returned nothing, even after a reported full playback. `LegacyNextUp=true`, which Emby's own web app sends, returns the next episodes.
- `POST /Sessions/Playing` without `PlaySessionId` fails with 400.
- `/Users/{id}/PlayedItems/{id}` DELETE resets the resume position, as Jellyfin's does.
- No device-code or Quick Connect sign-in for local users. The only PIN flow is Emby Connect, which needs an emby.media account.
- Dynamic range is `ExtendedVideoType` (`None`, `Hdr10`, `Hdr10Plus`, `HyperLogGamma`, `DolbyVision`) with the Dolby Vision profile and fallback in `ExtendedVideoSubType` (`DoviProfile81`).
- Intro and credits markers come from Emby's intro detection, which needs episodes that share an intro. Nothing in the API writes them, so the live server has none and the marker mapping is checked by fixture only.

---

## Part C: Plex

Main source: Plex's official API documentation, https://developer.plex.tv/pms/. It is one large page, and I extracted the sections cited below from it.

**Headers.** Send these on every request, both to plex.tv and to the server:

- `X-Plex-Client-Identifier` (a stable per-device id, required), `X-Plex-Product` ("Zen Media"), `X-Plex-Version`, `X-Plex-Platform` ("tvOS"), `X-Plex-Device`, `X-Plex-Device-Name`, and `X-Plex-Token` (the auth token).
- `Accept: application/json`. The default is XML.

Any `X-Plex-*` header can also be sent as a query parameter. Paging uses the `X-Plex-Container-Start` and `X-Plex-Container-Size` headers or parameters. While a server is starting it can answer 503 with `Retry-After`. [developer.plex.tv/pms]

**Sign-in: PIN flow**

There are two sign-in flows.

Legacy flow [https://forums.plex.tv/t/authenticating-with-plex/609370 and developer.plex.tv/pms]:

1. `POST https://plex.tv/api/v2/pins?strong=true` with the headers above. Keep `id` and `code` from the response.
2. The user signs in through one of two pages:
   - **TV case:** with a short 4-character PIN (`strong=false`), show `code` and send the user to `https://plex.tv/link`. The docs say "For 4-digit pins, you need to use the link page: `https://plex.tv/link/?pin=<code>`".
   - **Otherwise:** open `https://app.plex.tv/auth#?clientID=<id>&code=<code>&context%5Bdevice%5D%5Bproduct%5D=Zen%20Media`.
3. Poll `GET https://plex.tv/api/v2/pins/{id}` about once a second. Once it is claimed, `authToken` holds the token.
4. Check a stored token with `GET https://plex.tv/api/v2/user`. 200 means valid and 401 means invalid.

Newer JWT flow [developer.plex.tv/pms]:

- Register an Ed25519 JWK in `POST https://clients.plex.tv/api/v2/pins` (body `{"jwk":{...},"strong":true}`).
- After the user links, exchange the PIN with `GET https://clients.plex.tv/api/v2/pins/{id}?deviceJWT=<signed>`.
- JWTs **expire after 7 days**. Refresh them through `GET /api/v2/auth/nonce` and `POST /api/v2/auth/token`.
- Legacy tokens still work. Start with the legacy flow and add JWT later.

**Server discovery**

- `GET https://clients.plex.tv/api/v2/resources?includeHttps=1&includeRelay=1&includeIPv6=1` with `X-Plex-Token`. [developer.plex.tv/pms]
- Keep the resources whose `provides` includes `server`.
- Each server carries:
  - `accessToken`: the **server-specific** token to use against that server
  - `connections[]` with `uri`, `local` and `relay`
- Prefer `local=true` connections and try them in parallel.
- UNCONFIRMED: exact JSON field names beyond those. Check against a live response.

**Library**

- `GET /library/sections` returns the sections. Keep those of `type` `movie` or `show`; their `key` is the section id.
- `GET /library/sections/{id}/all?type=1` returns movies. `type=2` returns shows and `type=4` returns episodes. It takes media-query filters such as `sort=titleSort` and `addedAt>>=-7d`. [developer.plex.tv/pms "Get the items in a section"]
- Date operators include `>>=` (after) and `<<=` (before), with relative values like `-3y`. [developer.plex.tv/pms "Operators"]
- UNCONFIRMED: whether `updatedAt>>=<epoch>` works as a delta filter.
- `GET /library/sections/{id}/allLeaves` lists every episode in a section.
- `GET /library/metadata/{ratingKey}` returns one item with full `Media`, `Part` and `Stream` data.
- `/library/metadata/{ratingKey}/children` returns seasons or episodes.
- `GET /hubs/continueWatching` is the Continue Watching row. UNCONFIRMED: the On Deck and Recently Added endpoints, commonly `/library/onDeck` and `/library/recentlyAdded`.

**Direct play** [developer.plex.tv/pms "Get a media part"]

```
GET /library/parts/{partId}/{changestamp}/{filename}?X-Plex-Token=<token>
```

- Use `Media[].Part[].key` as given, for example `/library/parts/802/1531779263/file.mkv`.
- The documented responses include 503 or 509 when "no decision could be made". UNCONFIRMED: whether a plain direct-play client must first call the server's decision endpoint.
- External subtitle: `/library/streams/{streamId}.{ext}`.

**Progress and played state** [developer.plex.tv/pms]

- **Timeline:** `POST /:/timeline` with these query parameters:
  - `ratingKey`, `key` (`/library/metadata/{ratingKey}`)
  - `state`: `playing`, `paused`, `buffering` or `stopped`
  - `time` and `duration`, both in **ms**
  - optionally `continuing`, `timeToFirstFrame`, `bandwidth`
  - headers `X-Plex-Client-Identifier` and `X-Plex-Session-Identifier`
  - Send it on every state change and about every 10 s.
- **Mark played:** `PUT /:/scrobble?identifier=com.plexapp.plugins.library&key=<ratingKey>`.
- **Mark unplayed:** `PUT /:/unscrobble` with the same parameters.

**Mapping to our model**

| Ours | Plex |
|---|---|
| id | `ratingKey` (string) |
| type | `type`: `movie`, `show`, `season`, `episode` |
| title, overview | `title`, `summary` |
| season and episode number | `parentIndex`, `index` |
| series and season ids | `grandparentRatingKey`, `parentRatingKey` |
| runtime | `duration` in ms. Jellyfin uses ticks; divide by 10,000 to convert. |
| official rating | `contentRating` |
| community and critic rating | `audienceRating`, `rating`. UNCONFIRMED: which source each comes from. |
| genres | `Genre[].tag` |
| provider ids | `Guid[].id` (`imdb://tt...`, `tmdb://...`, `tvdb://...`) |
| date added | `addedAt` (epoch seconds) |
| changed | `updatedAt` (epoch seconds) |
| played, position | `viewCount > 0`, `viewOffset` (ms), `lastViewedAt` |
| images | `thumb`, `art` and `clearLogo` paths. Resize with `/photo/:/transcode?url=<path>&width=&height=&X-Plex-Token=`. UNCONFIRMED: the exact parameters. |
| media sources and streams | `Media[]` → `Part[]` (`id`, `key`, `file`, `size`) → `Stream[]` (`streamType` 1 = video, 2 = audio, 3 = subtitle) |
| trickplay | BIF index at `/library/parts/{partId}/indexes/sd`. A BIF parser is shared with Emby. |
| skip segments | `Marker` entries (`type` intro or credits, `startTimeOffset` and `endTimeOffset` in ms), via `/library/metadata/{id}?includeMarkers=1`. UNCONFIRMED: the parameter name. |

---

## Summary for implementers

- Jellyfin 12.4 is current. Send `Authorization: MediaBrowser ...` on every request, and use `ApiKey=` in URLs. `X-Emby-Token` and `api_key` return 401 on 12.x by default.
- Discovery: broadcast `who is JellyfinServer?` to UDP 7359. The reply is JSON with `Address`, `Id`, `Name` and `EndpointAddress`.
- Quick Connect: `POST /QuickConnect/Initiate`, then poll `GET /QuickConnect/Connect?secret=` until `Authenticated` is true, then call `POST /Users/AuthenticateWithQuickConnect` with `{"Secret"}`. The code is 6 digits and expires after 10 minutes.
- Sync: one paged full sync, then on each launch a `minDateLastSaved` delta (with the HTTP `Date` header as the cursor) plus a light sweep with Id, UserData and Etag for deletions and played state, plus the WebSocket while the app is open.
- Direct play: `/Videos/{id}/stream?static=true&mediaSourceId=&ApiKey=`, with byte ranges. Use PlaybackInfo with an empty DirectPlayProfile and transcoding off to get the `PlaySessionId` and subtitle `DeliveryUrl`s.
- Trickplay comes from `fields=Trickplay` and tile JPEGs. Segments come from `/MediaSegments/{id}`, but they need a server plugin.
