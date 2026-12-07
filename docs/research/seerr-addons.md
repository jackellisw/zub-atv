# Seerr and Stremio addons: API reference for Swift clients

Researched 2026-12-07 from source code at pinned versions. Every fact links to the file it came from. "Inferred" marks a conclusion drawn from code but not run. UNCONFIRMED marks what no source settled.

Short names used below:

- `SEERR` = `https://github.com/seerr-team/seerr/blob/v3.5.2`
- `SDK` = `https://github.com/Stremio/stremio-addon-sdk/blob/master` (commit 796ca01, 2026-11-01)
- `CORE` = `https://github.com/Stremio/stremio-core/blob/development`

---

## Part A. Seerr

### A1. Name, version, API base

- The project is **Seerr**, repo `seerr-team/seerr`. It replaced Overseerr and Jellyseerr at v3.0.0 (2026-02-14). `sct/overseerr` is archived and `Fallenbagel/jellyseerr` redirects to `seerr-team/seerr`. [v3.0.0 notes](https://github.com/seerr-team/seerr/releases/tag/v3.0.0), [announcement](https://docs.seerr.dev/blog/seerr-release)
- Latest release: **v3.5.2**, 2026-11-12. [release](https://github.com/seerr-team/seerr/releases/tag/v3.5.2)
- API base is `{server}/api/v1`, the same as Overseerr. Live OpenAPI docs are served at `{server}/api-docs`. [`SEERR/seerr-api.yml`](https://github.com/seerr-team/seerr/blob/v3.5.2/seerr-api.yml), [`SEERR/server/index.ts`](https://github.com/seerr-team/seerr/blob/v3.5.2/server/index.ts)
- Every route below except `/auth/*` needs an authenticated user (session cookie or API key). [`SEERR/server/routes/index.ts`](https://github.com/seerr-team/seerr/blob/v3.5.2/server/routes/index.ts)
- An OpenAPI request validator runs on every `/api` request, so extra or malformed query params can get a 400. [`SEERR/server/index.ts`](https://github.com/seerr-team/seerr/blob/v3.5.2/server/index.ts)

### A2. Authentication

**Session cookie.** express-session with no `name` option, so the cookie is the default **`connect.sid`**. `maxAge` is 30 days, store TTL 30 days, `httpOnly`, `secure: 'auto'`, `rolling` not set. [`SEERR/server/index.ts` L218-235](https://github.com/seerr-team/seerr/blob/v3.5.2/server/index.ts#L218-L235)
- Inferred: the cookie expires 30 days after sign-in and is not extended by use, because `rolling` is off. Plan to re-authenticate on a 403 from any route, and proactively after about 29 days.
- `URLSession` with the default `HTTPCookieStorage` keeps `connect.sid` across launches because it has an expiry date.

**Password sign-in.** `POST /api/v1/auth/jellyfin` [`SEERR/server/routes/auth.ts` L255](https://github.com/seerr-team/seerr/blob/v3.5.2/server/routes/auth.ts#L255)
```json
{ "username": "alice", "password": "secret" }
```
- OpenAPI marks `username` and `password` required. `hostname`, `port`, `urlBase`, `useSsl`, `email`, `serverType` are only for first-time Seerr setup. Sending `hostname` to a configured Seerr returns 500 "Jellyfin hostname already configured". Do not send it.
- 200 returns the user object (`id`, `displayName`, `permissions`, `avatar`, `jellyfinUserId`, ...) and sets `connect.sid`.
- The password is needed only once per session (30 days). Seerr stores the Jellyfin access token it got, not the password.
- Fails with 403/500 when the admin disabled media-server login (`mediaServerLogin`, default true) or when the user is not imported and "Enable New Jellyfin Sign-In" (`newPlexLogin`, default true) is off. [`SEERR/server/lib/settings/index.ts` L424-425](https://github.com/seerr-team/seerr/blob/v3.5.2/server/lib/settings/index.ts#L424-L425)

**Quick Connect sign-in (Seerr v3.4.0+).** Seerr has its own Quick Connect flow, added in v3.4.0 (2026-07-28, PR #2212). Jellyfin only, not Emby. [v3.4.0 notes](https://github.com/seerr-team/seerr/releases/tag/v3.4.0), [`SEERR/server/routes/auth.ts` L649-850](https://github.com/seerr-team/seerr/blob/v3.5.2/server/routes/auth.ts#L649-L850)

1. `POST /api/v1/auth/jellyfin/quickconnect/initiate` (no body) returns `{ "code": "123456", "secret": "<hex>" }`. Seerr calls Jellyfin's `/QuickConnect/Initiate` itself.
2. `GET /api/v1/auth/jellyfin/quickconnect/check?secret=<hex>` returns `{ "authenticated": false|true }`. The secret must match `^[A-Fa-f0-9]{8,128}$`.
3. `POST /api/v1/auth/jellyfin/quickconnect/authenticate` body `{ "secret": "<hex>" }` returns the user and sets `connect.sid`. 403 during Seerr's initial setup, for Emby, or for an unimported user when new sign-in is off.

**Can our app's own Jellyfin Quick Connect session be reused for Seerr?** Not directly. Seerr never accepts a Jellyfin access token from a client. Every sign-in path goes through Seerr's server talking to Jellyfin. [`SEERR/server/middleware/auth.ts`](https://github.com/seerr-team/seerr/blob/v3.5.2/server/middleware/auth.ts)

**But the app can approve Seerr's code silently.** Jellyfin exposes `POST /QuickConnect/Authorize?code={code}` for an already signed-in user (`[Authorize]`, query `code` required, optional `userId`). [Jellyfin QuickConnectController.cs L104-108](https://github.com/jellyfin/jellyfin/blob/master/Jellyfin.Api/Controllers/QuickConnectController.cs#L104-L108) Recommended flow, no typing (inferred, not run end to end):
1. Seerr `initiate` returns `code`, `secret`.
2. Jellyfin `POST /QuickConnect/Authorize?code={code}` with the app's existing Jellyfin token in the `Authorization: MediaBrowser ... Token="..."` header.
3. Seerr `authenticate` with `secret`. Store nothing but the cookie.

Requirements: Seerr >= 3.4.0, Quick Connect enabled on Jellyfin, Seerr pointed at the same Jellyfin server. Fall back to password sign-in otherwise.

**API key alternative.** Header `X-API-Key: <key>` authenticates as user 1 (the admin). Adding `X-API-User: <seerrUserId>` acts as that user. [`SEERR/server/middleware/auth.ts` L13-21](https://github.com/seerr-team/seerr/blob/v3.5.2/server/middleware/auth.ts#L13-L21) The key is the admin key from Settings > General, so anyone holding it has full admin rights. Use it only as an owner-only fallback.

**CSRF.** Off by default (`csrfProtection: false`). When an admin turns it on, POSTs need the `_csrf` cookie plus an `X-XSRF-TOKEN` header equal to the `XSRF-TOKEN` cookie, and cookies become `secure` (HTTPS only). [`SEERR/server/index.ts` L195-214](https://github.com/seerr-team/seerr/blob/v3.5.2/server/index.ts#L195-L214), [settings default L619](https://github.com/seerr-team/seerr/blob/v3.5.2/server/lib/settings/index.ts#L619)

`GET /api/v1/auth/me` returns the current user (403 when the session expired). `POST /api/v1/auth/logout` ends it.

### A3. Discover endpoints

All are `GET`. `page` is 1-based. `language` (e.g. `en`) is optional and defaults to the user's locale. [`SEERR/server/routes/discover.ts`](https://github.com/seerr-team/seerr/blob/v3.5.2/server/routes/discover.ts)

| Row | Path | Notes |
|---|---|---|
| Trending | `/api/v1/discover/trending?page=1&mediaType=all&timeWindow=day` | `mediaType` = `all`/`movie`/`tv`; `timeWindow` = `day`/`week`. TMDB `/trending/{type}/{window}`. With `all`, results also contain `person` and `collection` items: filter them out. |
| Popular movies | `/api/v1/discover/movies?page=1` | TMDB `/discover/movie`, default `sortBy=popularity.desc`, filtered by Seerr's region and original-language settings. Close to TMDB `/movie/popular`, not identical. |
| Popular TV | `/api/v1/discover/tv?page=1` | TMDB `/discover/tv`, default `popularity.desc`. |
| Upcoming movies | `/api/v1/discover/movies/upcoming?page=1` | `primary_release_date >= today`. |
| Upcoming TV | `/api/v1/discover/tv/upcoming?page=1` | `first_air_date >= today`. |

Also available: `/discover/movies/genre/{id}`, `/discover/tv/network/{id}`, `/discover/movies/studio/{id}`, `/movie/{id}/recommendations`, `/movie/{id}/similar`, same for `/tv/{id}/...`.

**Paged envelope** (all discover and search routes):
```json
{ "page": 1, "totalPages": 500, "totalResults": 10000, "results": [ ... ] }
```

**Result item** ([`SEERR/server/models/Search.ts`](https://github.com/seerr-team/seerr/blob/v3.5.2/server/models/Search.ts)):

| Field | Movie | TV |
|---|---|---|
| `mediaType` | `"movie"` | `"tv"` (also `"person"`, `"collection"` in trending/search) |
| `id` | TMDB id (Int) | TMDB id (Int) |
| title | `title`, `originalTitle` | `name`, `originalName` |
| date | `releaseDate` ("YYYY-MM-DD", may be empty) | `firstAirDate` |
| images | `posterPath`, `backdropPath` (e.g. `/abc.jpg`, may be null) | same |
| other | `overview`, `voteAverage`, `voteCount`, `popularity`, `genreIds`, `originalLanguage`, `adult` | `originCountry` |
| `mediaInfo` | Seerr Media object, **absent** when Seerr has never seen the title | same |

There is **no IMDb id** in list results. See A5 and A8.

**`mediaInfo` object** ([`SEERR/server/entity/Media.ts`](https://github.com/seerr-team/seerr/blob/v3.5.2/server/entity/Media.ts)): `id` (Seerr id), `mediaType`, `tmdbId`, `tvdbId?`, `imdbId?`, `status`, `status4k`, `seasons` (`[{ seasonNumber, status, status4k }]`, eager-loaded), `requests` (`[{ id, status, is4k, seasons: [{ seasonNumber, status }] ... }]`), `jellyfinMediaId?`, `jellyfinMediaId4k?`, `mediaUrl?` (Jellyfin web link), `mediaAddedAt`, `createdAt`, `updatedAt`. Discover lists attach requests via `getRelatedMedia(..., { includeActiveRequest: true })`.

**TMDB images.** Paths are TMDB paths. Build `https://image.tmdb.org/t/p/{size}{posterPath}`. No TMDB key is needed for the image CDN. Seerr's own UI uses `w300_and_h450_face` and `w600_and_h900_bestv2` for posters, `w1920_and_h800_multi_faces` and `w1280_filter` for backdrops, `original` for full size. Standard sizes `w342`, `w500`, `w780`, `w1280`, `original` also work. [Seerr UI usage in `SEERR/src`](https://github.com/seerr-team/seerr/tree/v3.5.2/src), [TMDB image basics](https://developer.themoviedb.org/docs/image-basics) Seerr also has `{server}/imageproxy/tmdb/t/p/{size}{path}`, but it returns 404 unless the admin enabled image caching (`cacheImages`, default false). [`SEERR/server/routes/imageproxy.ts`](https://github.com/seerr-team/seerr/blob/v3.5.2/server/routes/imageproxy.ts)

### A4. Search

`GET /api/v1/search?query={q}&page=1&language=en`. Same envelope and item shapes as A3. Backed by TMDB `/search/multi`, so results mix `movie`, `tv`, `person`, `collection`. [`SEERR/server/routes/search.ts`](https://github.com/seerr-team/seerr/blob/v3.5.2/server/routes/search.ts)
- Prefixed queries short-circuit to an id lookup: `tmdb:603`, `imdb:tt0133093`, `tvdb:81189`, `year:1999`. [`SEERR/server/lib/search.ts`](https://github.com/seerr-team/seerr/blob/v3.5.2/server/lib/search.ts)
- Encoding: Seerr's web client runs `encodeURIComponent` and then also encodes `( ) ! *` as `%28 %29 %21 %2A`. [`SEERR/src/hooks/useDiscover.ts` L38-53](https://github.com/seerr-team/seerr/blob/v3.5.2/src/hooks/useDiscover.ts#L38-L53) In Swift, `URLQueryItem` leaves `+ ( ) ! * '` unencoded. Percent-encode the query yourself with only RFC 3986 unreserved characters (`A-Z a-z 0-9 - . _ ~`) allowed, and set `percentEncodedQueryItems`. Spaces become `%20`.

### A5. Movie and TV details

`GET /api/v1/movie/{tmdbId}` ([route](https://github.com/seerr-team/seerr/blob/v3.5.2/server/routes/movie.ts), [model](https://github.com/seerr-team/seerr/blob/v3.5.2/server/models/Movie.ts)):
- `id`, `imdbId` (top level, e.g. `"tt0133093"`), `externalIds { imdbId, tvdbId, ... }`, `title`, `overview`, `tagline`, `releaseDate`, `runtime` (minutes), `genres [{id,name}]`, `posterPath`, `backdropPath`, `voteAverage`, `credits { cast, crew }`, `relatedVideos`, `collection?`, `mediaInfo?`, `mediaUrl?`, `onUserWatchlist`.

`GET /api/v1/tv/{tmdbId}` ([route](https://github.com/seerr-team/seerr/blob/v3.5.2/server/routes/tv.ts), [model](https://github.com/seerr-team/seerr/blob/v3.5.2/server/models/Tv.ts)):
- `id`, `name`, `externalIds { imdbId, tvdbId, ... }` (no top-level `imdbId`), `numberOfSeasons`, `numberOfEpisodes`, `firstAirDate`, `lastAirDate`, `status`, `inProduction`, `posterPath`, `backdropPath`, `mediaInfo?`, `seasons: [{ id, seasonNumber, name, episodeCount, airDate, overview, posterPath }]`. Season 0 is "Specials".
- `GET /api/v1/tv/{tmdbId}/season/{n}` returns `{ seasonNumber, name, episodes: [{ episodeNumber, seasonNumber, name, airDate, overview, stillPath, ... }], externalIds }`. Use it to build Stremio episode ids.

**Per-season status** is in `mediaInfo.seasons[].status`. A season missing from that array is UNKNOWN (never requested, not on the server).

**"Is it on the media server?"** Seerr sets `mediaInfo.status = 5` (AVAILABLE) or `4` (PARTIALLY_AVAILABLE) and fills `mediaInfo.jellyfinMediaId` (the Jellyfin item id) when its Jellyfin scan finds the title. `mediaInfo.mediaUrl` is the Jellyfin web URL built from it. [`SEERR/server/entity/Media.ts` L215-219, L301-306](https://github.com/seerr-team/seerr/blob/v3.5.2/server/entity/Media.ts#L215-L219) Seerr only learns this on its scheduled scans, so it lags. For "show only the server copy" use Jellyfin itself (look up by TMDB/IMDb provider id) as the truth, and use Seerr's status only for the request badge.

### A6. Requests

`POST /api/v1/request` (JSON). Body type `MediaRequestBody`: [`SEERR/server/interfaces/api/requestInterfaces.ts` L16-30](https://github.com/seerr-team/seerr/blob/v3.5.2/server/interfaces/api/requestInterfaces.ts#L16-L30)

Movie:
```json
{ "mediaType": "movie", "mediaId": 603 }
```
TV, chosen seasons:
```json
{ "mediaType": "tv", "mediaId": 1399, "seasons": [1, 2] }
```
- `mediaId` is the TMDB id. `seasons` is `number[]` or the string `"all"` (all seasons with episodes, specials excluded unless enabled).
- `tvdbId` is optional. Seerr reads it from TMDB when absent. [`SEERR/server/entity/MediaRequest.ts` L185, L383-394](https://github.com/seerr-team/seerr/blob/v3.5.2/server/entity/MediaRequest.ts#L383-L394)
- Omit `is4k`, `serverId`, `profileId`, `rootFolder`, `tags`, `userId`: Seerr uses its defaults, which matches "no quality-profile choices".
- Already-requested or available seasons are silently dropped from a TV request.

Responses ([`SEERR/server/routes/request.ts` L313-346](https://github.com/seerr-team/seerr/blob/v3.5.2/server/routes/request.ts#L313-L346)): `201` MediaRequest created; `202` no seasons left to request; `403` no permission, quota hit, or blocklisted; `409` duplicate request; `500` other. Default new-user permission is `REQUEST` (32), so a normal user can request. Whether it auto-approves depends on `AUTO_APPROVE` (128) permissions. [`SEERR/server/lib/permissions.ts`](https://github.com/seerr-team/seerr/blob/v3.5.2/server/lib/permissions.ts)

### A7. Enums

From [`SEERR/server/constants/media.ts`](https://github.com/seerr-team/seerr/blob/v3.5.2/server/constants/media.ts):

`MediaStatus` (`mediaInfo.status`, `mediaInfo.seasons[].status`):

| Value | Name | Badge for our UI |
|---|---|---|
| 1 | UNKNOWN | none, Request enabled |
| 2 | PENDING | Requested (awaiting approval) |
| 3 | PROCESSING | Requested (approved, downloading) |
| 4 | PARTIALLY_AVAILABLE | Available (some seasons) |
| 5 | AVAILABLE | Available |
| 6 | BLOCKLISTED | Request disabled |
| 7 | DELETED | none, Request enabled |

- Jellyseerr called 6 `BLACKLISTED`. Seerr renamed it `BLOCKLISTED`; the number is unchanged, and the route is `/api/v1/blocklist`.
- DELETED is requestable again: a new request moves UNKNOWN or DELETED to PENDING. [`SEERR/server/entity/MediaRequest.ts` L201-214](https://github.com/seerr-team/seerr/blob/v3.5.2/server/entity/MediaRequest.ts#L201-L214)

`MediaRequestStatus` (`request.status`, `request.seasons[].status`): 1 PENDING, 2 APPROVED, 3 DECLINED, 4 FAILED, 5 COMPLETED.

Decode both as raw `Int` with an `unknown(Int)` fallback so a future value does not break decoding.

### A8. Can Seerr replace a direct TMDB key?

Yes for everything the brief needs. Seerr calls TMDB server-side with its own built-in API key, so the user never supplies one. [`SEERR/server/api/themoviedb/index.ts` L188](https://github.com/seerr-team/seerr/blob/v3.5.2/server/api/themoviedb/index.ts#L188)

| Need | Seerr source | Gap |
|---|---|---|
| Trending | `/discover/trending` | none |
| Popular movies / TV | `/discover/movies`, `/discover/tv` | discover-sorted-by-popularity, not TMDB's `/popular` list |
| Upcoming | `/discover/movies/upcoming`, `/discover/tv/upcoming` | none |
| "Not in your library" search | `/search` | must filter out `person`/`collection` |
| Posters | TMDB paths, public image CDN | none |
| IMDb id for addon streams | `/movie/{id}` (`imdbId`), `/tv/{id}` (`externalIds.imdbId`) | **not in list results**: one detail call per title before asking addons for streams |
| Episode list for `tt:season:episode` | `/tv/{id}/season/{n}` | none |
| Request status badge | `mediaInfo` on every result | none |

Consequences: Discover and the "Not in your library" section need Seerr configured and signed in. Without Seerr there is no TMDB data at all. Resolve the IMDb id lazily on the detail page or on Play, and cache `tmdbId -> imdbId`.

---

## Part B. Stremio addon protocol

### B1. Installing from a manifest URL

- An HTTP addon is identified by its **transport URL**, which must end in `/manifest.json`. [`SDK/docs/protocol.md` "Transports, URLs"](https://github.com/Stremio/stremio-addon-sdk/blob/master/docs/protocol.md)
- Stremio's own client builds resource URLs by string-replacing `/manifest.json` in the transport URL with `/{resource}/{type}/{id}.json`. Anything before it, including config path segments, is kept, and so is a query string after it. [`CORE/src/addon_transport/http_transport/http_transport.rs`](https://github.com/Stremio/stremio-core/blob/development/src/addon_transport/http_transport/http_transport.rs) Nuvio does the same: strip a trailing `/manifest.json`, keep the query. [NuvioTV `AddonRepositoryImpl.kt` L93-106](https://github.com/NuvioMedia/NuvioTV/blob/main/app/src/main/java/com/nuvio/tv/data/repository/AddonRepositoryImpl.kt)
- **Config lives in the path.** User data (API keys, debrid tokens, options) is put in a path segment before `manifest.json`, e.g. `https://host/{config}/manifest.json`. The SDK router mounts every route under an optional `/:config?` prefix and JSON-parses it. [`SDK/docs/advanced.md` "Using User Data in Addons"](https://github.com/Stremio/stremio-addon-sdk/blob/master/docs/advanced.md#using-user-data-in-addons), [`SDK/src/getRouter.js` L36-62](https://github.com/Stremio/stremio-addon-sdk/blob/master/src/getRouter.js) Each addon picks its own format: Torrentio uses `key=value|key=value` ([config.rs](https://github.com/TheBeastLT/torrentio-scraper/blob/master/addon/crates/addon/src/domain/config.rs)), Comet uses base64 JSON ([stream.py L379](https://github.com/g0ldyy/comet/blob/main/comet/api/endpoints/stream.py)), MediaFusion an encrypted `secret_str`. Treat the segment as opaque.
- The manifest URL contains the debrid key. Store it in the Keychain and never log it.
- **`stremio://` links.** A deep link is the manifest URL with `https://` replaced by `stremio://`, e.g. `stremio://watchhub-us.strem.io/manifest.json`. [`SDK/docs/deep-links.md`](https://github.com/Stremio/stremio-addon-sdk/blob/master/docs/deep-links.md) On paste, map `stremio://` back to `https://`. Accept `http://` too (LAN addons). Our app does not need to register the `stremio` URL scheme.
- Install = `GET` the manifest, validate it (B2), store transport URL plus manifest. Re-fetch manifests periodically; Nuvio uses a 6-hour TTL. [NuvioTV `AddonRepositoryImpl.kt` L86](https://github.com/NuvioMedia/NuvioTV/blob/main/app/src/main/java/com/nuvio/tv/data/repository/AddonRepositoryImpl.kt)

### B2. manifest.json

[`SDK/docs/api/responses/manifest.md`](https://github.com/Stremio/stremio-addon-sdk/blob/master/docs/api/responses/manifest.md)

| Field | Type | Use for us |
|---|---|---|
| `id` | string, required, dotted (`com.stremio.torrentio.addon`) | dedupe key |
| `version` | semver string, required | display |
| `name`, `description` | string, required | display |
| `logo`, `background` | URL, optional | display |
| `resources` | required; array of strings (`"stream"`) or objects `{ "name": "stream", "types": ["movie","series"], "idPrefixes": ["tt"] }` | must include `stream` |
| `types` | required string array (`movie`, `series`, `channel`, `tv`, ...) | fallback for string resources |
| `idPrefixes` | optional string array | fallback for string resources |
| `catalogs` | required array (may be `[]`) of `{ type, id, name, extra? }` | ignore: brief says addons add no rows |
| `behaviorHints.configurable` | bool | addon has a `/configure` page |
| `behaviorHints.configurationRequired` | bool | addon does nothing until configured; warn if the pasted URL has no config segment |
| `behaviorHints.p2p`, `.adult` | bool | warning only |
| `config` | SDK auto-config form fields | ignore |

**Which addons to ask for a title.** For each `stream` resource: a string entry inherits the manifest's `types` and `idPrefixes`; an object entry uses its own. Ask the addon when `type` is in `types` and the id starts with one of `idPrefixes`, or when `idPrefixes` is absent (matches every id). [`SDK/docs/api/responses/manifest.md` "Advanced"](https://github.com/Stremio/stremio-addon-sdk/blob/master/docs/api/responses/manifest.md#advanced) Example: Torrentio declares `{ "name": "stream", "types": ["movie","series","anime"], "idPrefixes": ["tt","kitsu"] }`. [Torrentio manifest.rs L75](https://github.com/TheBeastLT/torrentio-scraper/blob/master/addon/crates/addon/src/http/manifest.rs)

### B3. Stream request

`GET {base}/stream/{type}/{id}.json` [`SDK/docs/protocol.md`](https://github.com/Stremio/stremio-addon-sdk/blob/master/docs/protocol.md), [`SDK/docs/api/requests/defineStreamHandler.md`](https://github.com/Stremio/stremio-addon-sdk/blob/master/docs/api/requests/defineStreamHandler.md)

- `type`: `movie` or **`series`** (Seerr's `tv` maps to Stremio `series`).
- Movie `id`: IMDb id, `tt0133093`.
- Episode `id`: `{imdbId}:{season}:{episode}`, e.g. `tt0898266:9:17`. Season and episode are plain integers (no zero padding).
- **Encoding.** stremio-core percent-encodes each of `resource`, `type`, `id` with an `encodeURIComponent`-style set (everything except `A-Z a-z 0-9 - _ . ! ~ * ' ( )`), so the colon goes out as `%3A`: `/stream/series/tt0898266%3A9%3A17.json`. [`CORE/src/constants.rs` L84-93](https://github.com/Stremio/stremio-core/blob/development/src/constants.rs) Nuvio does the same (`URLEncoder` plus `+` -> `%20`). [NuvioTV `StreamRepositoryImpl.kt` L756-758, L914-916](https://github.com/NuvioMedia/NuvioTV/blob/main/app/src/main/java/com/nuvio/tv/data/repository/StreamRepositoryImpl.kt) Match it: addons are tested against those clients. Express-based addons decode params, so raw colons usually work too (inferred).
- **Extra args** form a 4th path segment: `/{resource}/{type}/{id}/{k=v&k2=v2}.json`, keys and values encoded the same way. Stream requests normally have none. [`SDK/docs/protocol.md`](https://github.com/Stremio/stremio-addon-sdk/blob/master/docs/protocol.md)
- Response: `{ "streams": [Stream, ...] }`, ordered best first by the addon. Optional `cacheMaxAge`, `staleRevalidate`, `staleError` (seconds) mirror into `Cache-Control`. Addons must send CORS `*` (irrelevant for a native app).
- Debrid addons can take several seconds (they query the debrid cache). Use a per-addon timeout (about 15 s, inferred) and query addons in parallel.

### B4. Stream object

[`SDK/docs/api/responses/stream.md`](https://github.com/Stremio/stremio-addon-sdk/blob/master/docs/api/responses/stream.md)

Exactly one source field is set:

| Field | Meaning | Our player |
|---|---|---|
| `url` | direct http(s)/ftp(s)/rtmp link | **play** (http/https only) |
| `ytId` | YouTube id | skip |
| `infoHash` (+ `fileIdx`, `sources`) | torrent | **skip** (no torrent engine) |
| `nzbUrl` (+ `servers`, `fileMustInclude`) | Usenet | skip |
| `rarUrls`, `zipUrls`, `7zipUrls`, `tgzUrls`, `tarUrls` | archive sources | skip |
| `externalUrl` | open in a browser | skip |

Display and behaviour fields:
- `name`: short label, usually provider plus quality, may contain `\n`.
- `description`: long text (size, seeders, file name). `title` is the deprecated older name for it. Read `description ?? title`.
- `subtitles`: `[{ id, url, lang }]`. Brief says subtitles from file and server only, so ignore.
- `behaviorHints`:
  - `notWebReady` (bool): the URL is not an https MP4 a browser can play. Stremio then routes it through its local streaming server. mpv plays it directly, so treat it as a hint only.
  - `bingeGroup` (string): pick the stream with the same group for the next episode. Use for auto next-episode.
  - `proxyHeaders`: `{ "request": { "User-Agent": "..." }, "response": {...} }`. Only with `url`, always with `notWebReady: true`. **Send `proxyHeaders.request` as HTTP headers when opening the URL**; ignore `response`.
  - `videoSize` (bytes), `filename`, `videoHash` (OpenSubtitles hash): metadata, useful for the Sources list.
  - `countryWhitelist`: lowercase ISO 3166-1 alpha-3 codes. Ignore.

**Keep rule for our app:** a stream is playable iff `url` is present and its scheme is `http` or `https`. Drop everything else, including infoHash-only torrent streams. Decode unknown keys leniently (addons add their own, e.g. Comet's `_chilllink`, `cometKodiMetaV1`, Nuvio's `clientResolve`).

### B5. Nuvio compared with Stremio

Nuvio (org `NuvioMedia`: NuvioTV for Android TV, NuvioMobile, NuvioDesktop, NuvioTVSmart; plus the community tvOS client `bobsupra/NuvioTVOS`) speaks the Stremio addon protocol unchanged for addons, with the same URL derivation and encoding as above. [NuvioTV `AddonApi.kt`](https://github.com/NuvioMedia/NuvioTV/blob/main/app/src/main/java/com/nuvio/tv/data/remote/api/AddonApi.kt), [`StreamResponseDto.kt`](https://github.com/NuvioMedia/NuvioTV/blob/main/app/src/main/java/com/nuvio/tv/data/remote/dto/StreamResponseDto.kt)

It adds three things that are **not** Stremio addons:
1. **Plugins / local scrapers** (`NUVIO_JS`). A plugin repository is a `manifest.json` with a `scrapers: [{ id, name, version, filename, supportedTypes, ... }]` list. Each scraper is a JS file run on-device in QuickJS, called as `getStreams(tmdbId, mediaType, season, episode)`. Keyed by TMDB id, not IMDb. [NuvioTV `Plugin.kt`](https://github.com/NuvioMedia/NuvioTV/blob/main/app/src/main/java/com/nuvio/tv/domain/model/Plugin.kt), [`PluginRuntime.kt`](https://github.com/NuvioMedia/NuvioTV/blob/main/app/src/full/java/com/nuvio/tv/core/plugin/PluginRuntime.kt)
2. **CloudStream extensions** (`EXTERNAL_DEX`), "full" Android build only; NuvioTVOS runs them through an on-device JVM ("CS3Bridge"). [NuvioTVOS README](https://github.com/bobsupra/NuvioTVOS/blob/main/README.md)
3. A `clientResolve` stream field that hands the client an infoHash plus debrid service details to resolve itself. It needs a direct debrid integration. Which addons emit it is UNCONFIRMED.

**Recommendation:** the Stremio protocol alone is enough. Plugins need an embedded JS engine running third-party scraper code, CloudStream needs a JVM, and `clientResolve` needs a TorBox client. All three conflict with the brief ("no direct TorBox integration", "play direct web links only") and add a large attack surface. Nuvio "addons" in the brief's sense are Stremio addons.

### B6. What debrid addons actually return

All three below return `url` streams that point back at **the addon's own server**, which then answers with an HTTP **302** to the debrid CDN. AVPlayer and mpv (libavformat) follow redirects, so the player just opens the URL.

**Torrentio** (Rust rewrite, `torrentio.strem.fun`), config e.g. `torbox={KEY}|debridoptions=nodownloadlinks`:
- Cached on TorBox: `name` = `"[TB+] Torrentio\n4k"`, `url` = `{host}/resolve/torbox/{apiKey}/{infoHash}/{entry}/{fileIdx}/{filename}`. The resolve route returns `302 Location: <TorBox CDN URL>`. [providers/mod.rs L27-47](https://github.com/TheBeastLT/torrentio-scraper/blob/master/addon/crates/addon/src/providers/mod.rs), [server.rs L70-71, L429-443](https://github.com/TheBeastLT/torrentio-scraper/blob/master/addon/crates/addon/src/http/server.rs)
- Not cached: `name` = `"[TB download] ..."`, same URL shape. Playing it starts a debrid download and 302s to a placeholder MP4 (`videos/downloading_v3.mp4`). Errors (bad key, expired subscription) are also streams whose URL plays an explanatory MP4 (`failed_access_v3.mp4`, ...). [static_videos.rs](https://github.com/TheBeastLT/torrentio-scraper/blob/master/addon/crates/addon/src/providers/static_videos.rs)
- With a debrid key configured, streams without a `url` are dropped, so no infoHash-only streams come back. [providers/mod.rs `process_results`](https://github.com/TheBeastLT/torrentio-scraper/blob/master/addon/crates/addon/src/providers/mod.rs)
- Tell users to add `debridoptions=nodownloadlinks` so "Play first stream" never lands on a download placeholder. [options.rs](https://github.com/TheBeastLT/torrentio-scraper/blob/master/addon/crates/addon/src/providers/options.rs)
- With a debrid key the manifest also adds a debrid `catalog` and a `meta` resource for `other` types. Ignore them.

**Comet** (`g0ldyy/comet`), base64 JSON config:
- Debrid stream: `name` contains `⚡` (cached) or `⬇️` (uncached), `url` = `{base}/{b64config}/playback/{infoHash}/{entry}/{fileIdx|n}/{season}/{episode}?torrent_name=...&name=...&media_id=...&media_type=...`, `behaviorHints { bingeGroup, filename, videoSize }`. [comet/api/endpoints/stream.py L476-503](https://github.com/g0ldyy/comet/blob/main/comet/api/endpoints/stream.py)
- Playback answers `302` to the debrid link, or streams the bytes itself when the instance has its MediaFlow proxy on. [playback.py L386-395](https://github.com/g0ldyy/comet/blob/main/comet/api/endpoints/playback.py)
- If "torrent" results are enabled it also emits `infoHash` streams with `sources: ["dht:...", "tracker:..."]`. Our keep rule drops them.

**MediaFusion** (Rust backend, `secret_str` config):
- `url` = `{host}/streaming_provider/{secret}/playback/{provider}/{infoHash}[/{season}/{episode}][/{filename}]`. [backend/src/routes/stream.rs `build_playback_url`](https://github.com/mhdzumair/MediaFusion/blob/main/backend/src/routes/stream.rs)
- Playback returns `302 Found` with `Cache-Control: no-store`, and supports `HEAD` with the same resolution. Errors become `{host}/static/exceptions/{file}.mp4` streams with `notWebReady: true`. [backend/src/routes/playback.rs `playback_redirect`](https://github.com/mhdzumair/MediaFusion/blob/main/backend/src/routes/playback.rs)
- It may also send `proxyHeaders`; honour B4's rule.

**TorBox's own addon** (`stremio.torbox.app`) is retired. ElfHosted (updated 1 Dec 2026): "TorBox no longer has a Stremio addon of its own"; use AIOStreams, Comet or MediaFusion with a TorBox key. [ElfHosted TorBox guide](https://docs.elfhosted.com/guides/media/torbox-stremio-addon/) The shutdown date, 20 May 2026, comes from one third-party guide and is UNCONFIRMED. [firesticktvstream guide](https://www.firesticktvstream.com/torbox-stremio-addon-guide/)

**What the player receives, summarised:**
- An `https` URL on the addon host, which 302s to a time-limited TorBox CDN URL, often with the real file name. Do not cache the final CDN URL across sessions; re-request the addon URL. TorBox link lifetime is UNCONFIRMED.
- Range requests on the TorBox CDN, needed for seeking, are UNCONFIRMED (expected, since Stremio seeks in these files).
- Some "streams" are placeholder or error MP4s served by the addon. Name heuristics (`download`, `⬇️`, `error`) are addon-specific; prefer telling users to configure cached-only results.
- MKV is common (`notWebReady` irrelevant for mpv).

---

## Open items for implementers

- Run the silent Quick Connect hand-off (A2) against the owner's Jellyfin and Seerr versions. Fall back to password sign-in if Seerr is older than 3.4.0.
- Confirm the owner's Seerr has `csrfProtection` off; otherwise implement the `X-XSRF-TOKEN` header.
- Measure first-stream latency for Torrentio and Comet with a TorBox key, to set the addon timeout.
