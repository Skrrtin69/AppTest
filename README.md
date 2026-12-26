# MediaDeck

A config-driven media browser for jailbroken / TrollStore iPhones. It browses images, GIFs and short videos from "sites" described entirely in a JSON file (`adapters.json`). It knows nothing about any particular site. On first launch it works fully offline against a small demo server built into the app.

- iOS 15+ (tested on iOS 16.2, iPhone 13, roothide jailbreak with TrollStore-style install)
- SwiftUI app with UIKit where needed (video, zoom, document picker)
- Built in the cloud on GitHub Actions (no Mac needed) as an **unsigned, fakesigned IPA**

---

## Install

1. Open the repository on GitHub → **Actions** → latest green **Build unsigned IPA** run.
2. Download the **MediaDeck-ipa** artifact (a zip containing `MediaDeck.ipa`).
3. Install `MediaDeck.ipa` with TrollStore (or any installer that accepts IPAs on a jailbroken device).
   - Fallback: the **MediaDeck-deb** artifact contains a rootless `.deb`; install it with your package manager.

## Build it yourself

Every push to `main` builds automatically. To build by hand on a Mac:

```sh
brew install xcodegen ldid
xcodegen generate          # creates MediaDeck.xcodeproj from project.yml
bash scripts/build_ipa.sh  # → build/MediaDeck.ipa (unsigned, fakesigned with Support/MediaDeck.entitlements)
bash scripts/build_deb.sh  # optional → build/mediadeck_<version>_iphoneos-arm64.deb
```

`scripts/make_media.sh` regenerates the demo video clips (needs ffmpeg). The clips are already committed.

---

## Features

**Browsing**
- Multiple sites from `adapters.json`; enable/disable and drag-to-reorder them in Settings.
- Site switcher (globe button).
- Tag search: space-separated tags; `-tag` excludes a tag.
- Search history (persistent, tap to re-run) and saved searches (bookmark button).
- Several searches open at once as tabs, each keeping its own scroll position and pages.
- Infinite scroll with a loading footer; stops at the last page.
- Sort and rating menus (choices come from the adapter).
- Pull to refresh.

**Viewing**
- Grid with 2–5 columns; square or original-shape thumbnails; GIFs animate in the grid.
- Full-screen viewer: pinch or double-tap to zoom, drag to pan, swipe between posts. The two posts on each side are preloaded.
- Videos loop; tap to play/pause; scrubber. See *Video formats* below.
- Slideshow with a 2–30 second interval.
- Info panel: dimensions, tappable tags (each opens a new search tab), source link (copy/open), extra info from the adapter.

**Downloads and library**
- One-tap download in the viewer.
- Multi-select batch download: long-press a thumbnail → **Select**, then tap more.
- Download queue with per-item progress, pause/resume, retry and cancel.
- Original or preview quality.
- File name and folder templates: `{site}` `{id}` `{index}` `{type}` `{date}`.
- Library grid with a site filter and search (file name, tags, site), plus bulk delete.
- Export to Photos or to the Files app.
- Downloads survive an app restart and resume automatically.

**Accounts and security**
- One account per adapter (username, password, API key), stored in the iOS Keychain.
- Login status for each adapter, and automatic re-login.
- App passcode (4–6 digits) with optional Face ID / Touch ID; locks when you leave the app, with an adjustable grace period. A privacy cover hides content in the app switcher.

**Organizing**
- Local favorites and named collections, independent of any server.
- Tag blacklist: hidden everywhere (grids, favorites, collections).

**Settings**
- Themes: System, Light, Dark, AMOLED black.
- Haptics on/off.
- Cache size, cache limit and Clear Cache.
- Sliders for simultaneous thumbnail loads and simultaneous downloads.
- Per-adapter proxy, User-Agent, extra headers and request rate (requests per second).
- Clear search history, delete downloads, reset settings.
- Import/export settings and adapters through the Files app.
- Version number and "Check for Updates".

**Adapters screen** (Settings → Sites & Adapters)
- An Add/Edit form with every field, a plain-English explanation and an example under each, and live checking of web addresses.
- **Field Mapper:** paste a JSON answer (or have the app fetch one), tap **Analyze**, and see every path with its value. Each row has **Copy** and **Use as…**, which fills the right field for you.
- **Test adapter:** runs a real search and shows the first 5 results with thumbnails. **Check rate limit** shows the request rate working.
- Import/export `adapters.json` with instructions, plus a Field Guide that explains every field.

---

## Video formats: which player plays what

The app checks each video at the moment it is opened:

| Format | Player | How |
|---|---|---|
| MP4 / MOV / M4V (H.264, HEVC) | **Native player (AVPlayer)** | AVFoundation says the file is playable, so it plays in a custom `AVPlayerLayer` view with loop, tap-to-pause and a scrubber. |
| WebM (VP8 or VP9) | **Web player (WKWebView) · ogv.js (WebAssembly)** | AVFoundation refuses WebM, so the app opens a small player page served by its own local server. The page first tries WebKit's `<video>`. iOS 16.2's WebKit can't play WebM, so it then uses the bundled **ogv.js** decoder, which decodes VP8/VP9 in WebAssembly. |
| Anything else AVPlayer refuses | Web player | Same route. If neither WebKit nor ogv.js can play it, you get a clear message instead of a black screen. |

A small label in the viewer always says which player is in use.

Notes and limits:
- WebM decoding in WebAssembly uses the CPU. It's fine for short clips but heavier than native playback for long, high-resolution videos.
- Videos from your own sites are fetched through the app's local `/proxy`, so the decoder can read them even if the site sends no CORS headers.
- Photos can't store WebM. Exporting a WebM to Photos is skipped (with a message); export it to Files instead.

## Known limitations

- **Background downloads** use a background `URLSession` where the device allows it. On this test device (roothide/TrollStore) the system's download service saves finished files somewhere the app isn't allowed to read. The app notices the first time, switches to regular downloads automatically, and restarts anything in progress. Regular downloads stop if iOS suspends the app, but resume when you reopen it.
- **The demo server is deliberately slow for video downloads** (about 20 KB/s, only for the app's own downloader, never for playback), so you can see pause/resume/cancel working. Real sites aren't affected.
- The demo server only runs while the app is open. Its address is `127.0.0.1:8765`, or the next free port if 8765 is taken.
- Haptics are implemented and switchable, but automated testing can't feel vibration, so they were only checked in code.

---

## Adding a real site — step by step, no code

You never need to edit code. Everything about a site lives in one text file, `adapters.json`.

**Before you start:** you need the site's API address for searching (from the site's own API documentation or help pages), and, if it requires one, your login or API key.

1. **Export the file.** In MediaDeck: Settings → Sites & Adapters → **Export adapters.json to Files**. Save it somewhere you can find it, e.g. *On My iPhone*.
   (The app's own copy is always in Files → On My iPhone → **MediaDeck** → `adapters.json`. If you edit that one directly, the app reloads it automatically.)
2. **Open it in any text editor** (e.g. a free "text editor" app from the App Store, or Runestone). The file is a list of blocks between `{` and `}`, one per site.
3. **Copy a block.** Copy the whole `{ … }` block of *Demo Site A* and paste it after it. Put a comma between the two blocks: `},` then `{`.
4. **Fill in the basics** in your new block:
   - `"id"`: a short name without spaces, e.g. `"my-site"`.
   - `"displayName"`: the name you want to see.
   - `"baseURL"`: the start of the site's API address.
   - `"searchPath"`: the rest of the search address. Put `{tags}` where your search words go and `{page}` where the page number goes.
5. **Find the paths with the Field Mapper.** In MediaDeck, open Settings → Sites & Adapters → **Field Mapper**. Paste an answer from the site's search address (open the address in a browser, select all, copy), then tap **Analyze**. Every piece of information is listed with its *path*. Find:
   - the list of results → put its path in `"searchResultsPath"` (e.g. `"posts"`);
   - inside the first result, the ID, thumbnail address, full media address, file type and tags → put those paths in `"postIDPath"`, `"thumbnailURLPath"`, `"mediaURLPath"`, `"mediaTypePath"`, `"tagsPath"`. Leave out the beginning that points at the first result: if the mapper shows `posts[0].file_url`, write `file_url`.

   Tap **Copy** next to any path to paste it into your file.
   Even easier: tap **Add Adapter** in the app instead of editing the file, fill in the basics, open the Field Mapper from inside the form, and use **Use as…** on each row. The app fills in the fields and removes the `posts[0].` part for you.
6. **Pages:** if the site uses page numbers, keep `"paginationStyle": "pageNumber"`. If each answer contains a "next page" token, use `"cursor"` and set `"cursorPath"` to where that token is.
7. **Login (only if needed):** set `"requiresAuth": true` and `"authStyle"` to `"basic"` (username + password), `"apiKeyQuery"` or `"apiKeyHeader"` (with `"authParamName"`). Your actual password or key goes in the app, not the file: open the adapter → **Account**.
8. **Import the file back:** Sites & Adapters → **Import adapters.json from Files**. If something is wrong, the app tells you in plain words which adapter and which field.
9. **Test it:** tap **Edit** on your adapter → type a tag → **Test adapter**. You should see "Works!" and five thumbnails.

### Example: a complete adapter (uses only the built-in demo server)

This is the login-protected demo area. It is also available in the app under Add Adapter → *Fill in from an example… → Demo Secure*. To use it, add the account `demo` / `demo` under **Account**.

```json
{
  "id": "demo-secure",
  "displayName": "Demo Secure",
  "baseURL": "http://127.0.0.1:8765/a/secure",
  "searchPath": "posts.json?tags={tags}&page={page}&sort={sort}",
  "postPath": "post/{id}.json",
  "mediaBaseURL": "http://127.0.0.1:8765/",
  "requiresAuth": true,
  "rateLimitPerSecond": 4,
  "searchResultsPath": "posts",
  "postIDPath": "id",
  "thumbnailURLPath": "preview_url",
  "mediaURLPath": "file_url",
  "mediaTypePath": "file_ext",
  "tagsPath": "tags",
  "tagsNameKey": null,
  "sourceURLPath": "source",
  "videoExtensions": ["mp4", "webm", "mov", "m4v"],
  "gifExtensions": ["gif"],
  "authStyle": "basic",
  "authParamName": null,
  "paginationStyle": "pageNumber",
  "hasNextPagePath": "has_more",
  "cursorPath": null,
  "sampleURLPath": null,
  "postResultPath": null,
  "metadataPaths": {},
  "authCheckPath": "auth/check",
  "tagSeparator": "+",
  "firstPageIndex": 1,
  "sortOptions": ["newest", "oldest", "random"],
  "ratingOptions": [],
  "userAgent": null,
  "proxyHost": null,
  "proxyPort": null,
  "timeoutSeconds": 20,
  "headers": {}
}
```

`Resources/adapters.json` has two more complete examples. *Demo Site B* shows nested paths (`data.items`, `post.media.full`), tags stored as objects (`"tagsNameKey": "name"`), cursor pages and relative media addresses.

---

## Adding a reverse search engine

Settings › Tools › Reverse Search › Add Engine (or **Edit all as JSON**). The demo engine looks like this:

```json
{
  "id": "demo-reverse",
  "name": "Demo Reverse Search",
  "enabled": true,
  "mode": "upload",
  "requestURL": "http://127.0.0.1:8765/rs/search?api_key={api_key}",
  "uploadField": "file",
  "resultsPath": "results",
  "similarityPath": "header.similarity",
  "thumbnailPath": "header.thumbnail",
  "sourceURLPath": "data.urls[0]",
  "titlePath": "data.title",
  "minSimilarity": 0
}
```

- `mode`: `"url"` sends the picture's address in place of `{url}`; `"upload"` posts the file in the form field `uploadField`. Pictures that are only on this phone are always uploaded.
- `{api_key}` is filled from the key you type in the engine's form. Keys are stored in the Keychain, never in the JSON file.
- The paths work like adapter paths. `resultsPath` is the list of matches; the other paths are read inside each match.
- Use the engine's own JSON API. MediaDeck doesn't read web pages meant for browsers.
- When a picture is uploaded, any `url={url}` part of the address is left out automatically, so one address works in both modes. Videos are searched by their first frame, and animations (GIF, WebP, APNG, ZIP) by their first frame; the raw video or archive is never sent.
- If the engine reports an error (for example a negative `header.status`), its message is shown as plain text.

## Project layout

```
App/          entry point, boot sequence, overlay window (toasts + lock screen)
Core/         models & protocol, networking (client, rate limiter), cache, Core Data, Keychain, settings
Adapters/     AdapterConfig, GenericAdapter, dotted-path evaluator
Features/     Browse, Viewer, Media (players), Downloads, Library, Settings, Adapters, Auth
MockServer/   built-in demo server (NWListener), demo data, media generator, player routes
Resources/    adapters.json, demo clips, ogv.js player files, app icon
Support/      entitlements (Info.plist is generated)
scripts/      build_ipa.sh, build_deb.sh, make_media.sh
```

Third-party code: **ogv.js** 1.9.0 (MIT; includes libvpx, nestegg, libopus and libvorbis under their BSD-style licenses). The license files are in `Resources/Player/ogv/`. **MobileVLCKit** 3.7.4 (LGPL 2.1), VideoLAN's official binary: CI downloads it, checks its SHA-256 and keeps the arm64 slice (`scripts/fetch_vlckit.sh`). It isn't stored in the repo.

See `DECISIONS.md` for design choices and `BLOCKERS.md` for open issues.

---

## Auto-Configure (replaces most manual Field Mapper steps)

Settings → Sites & Adapters → **Auto-configure from URL** (or the **Auto-configure from URL** button inside the adapter form, which fills that form in place).

**Just the site's address works too, even without `https://`.**
- **Adding the scheme:** type `example.org` and Auto-Configure adds `https://` for you. Local addresses (`127.0.0.1…`, `192.168.…`, `10.…`, `localhost`) get `http://`.
- **Finding the API:** with only a site's address, it tries seven common API shapes in order:
  - `/index.php?page=dapi&s=post&q=index&json=1&tags={tags}&pid={page}`
  - the same without `json=1`
  - `/posts.json?tags={tags}&page={page}`
  - `/api/v1/posts?tags={tags}&page={page}`
  - `/post.json?…`
  - `/post/index.json?…`
  - `/api/posts?…`

  It uses the first that answers with JSON (an XML answer is skipped, since adapters read JSON).
- **Fast probes:** each probe gets 5 seconds and no retries. When `https://` was only assumed and can't connect, the same path is tried over `http://` before moving on.
- **Login messages count as found:** some older APIs answer without JSON, as text or a short HTML page saying "Missing authentication" (or "API key required", "Unauthorized", "Login required"…), often with 200 OK. That address is treated as the right one: the resolver stops, fills it in and shows **Requires Authentication**. JSON answers that say the same are treated the same way.
- **Folder addresses:** an address with a folder but no file name (`example.org/board`) is tried as-is first, then as the base for the shapes above.
- **If nothing answers:** the field is filled with `…/posts.json?tags={tags}&page={page}`, and you see "Couldn't auto-resolve. Please check this default address."


**Logging in: Test Connection.** There is no login style to choose. Open **Login (optional)**, paste your API key (and a user ID if the site gave you one), and tap **Test Connection**. It also runs when you tap Analyze with a key filled in. MediaDeck quietly tries, in order:
1. `api_key=` in the address
2. `Authorization: Bearer <key>`
3. an `X-Api-Key` header
4. `api_key=` plus `user_id=` in the address

The first one the site accepts is kept: the adapter is saved, the wizard closes, and a message says how it connected. If the page reader saw different parameter names (for example `login=`), those are used instead. If every way is refused, you see: "Key rejected. Check if it requires a User ID alongside it, or if the key has expired." For sites with a username and password, switch on **The site uses a username and password**.

**If Find Key on Page finds nothing:** the web page closes and the key fields open with "We couldn't find your key automatically. You can find it in your Account Settings or Profile page under 'API' or 'Integrations'." **Take me to the settings page** reopens the site where you left it, so you can highlight the key and use Copy Selection.

**Sites that need a login: let the app find your key.** When Analyze gets an authorization error, the address is kept and a **Requires Authentication** banner appears. The API key fields open below it (key in the address, named `api_key` until the site shows otherwise).
1. Tap **Log in to find my key**. The site opens in a page styled like the app, and you log in there yourself.
2. Go to the page that shows your key (usually Account, Profile or Settings) and tap **Find Key on Page** in the bottom toolbar.
3. The app reads the page by context, not by guessing random long strings:
   - text right after a label such as "API Key", "API Token", "Secret" or "Credentials", including a value on the line below the label;
   - `api_key=…` / `user_id=…` anywhere: in example addresses, or inside a text box (even `&api_key=…&user_id=…` combined in one box, which fills both fields). This also gives the parameter names;
   - a text box labeled as the key.
   A user ID is found the same way.
   If you highlight text before tapping Find Key on Page, that text is read first.
4. With one key, the form is filled in, the page closes with a confirmation, and Test Connection runs on its own. With several, a picker shows each one with where it was found (for example "Found next to 'API Key'"). If none is found, you're told which page to open.

Try it with **Try a demo address › Demo Vault (log in to find the key)**: log in with demo / demo. The account page has a single key. Its **Developer settings** page has two, so you can try the picker.

1. Paste the site's search address with `{tags}` and `{page}` (or `{cursor}`) placeholders, and type a sample tag that has results. **Try a demo address** fills in demo examples.
2. Tap **Analyze**. MediaDeck downloads page 1, finds the list of results, looks at the first three, and proposes every field.
3. Each field shows a dot (green = sure, yellow = likely, red = check this) and one sentence saying exactly why it was chosen.
4. The preview shows the first 5 results built from the proposal; a broken result shows the failing field in red.
5. **Test** runs a real search, **Edit fields** opens the normal form, and **Save adapter** adds the site and opens it in Browse. Sites with red-dot fields get a red badge on their Browse tab that opens the form at those fields.
6. If the site needs a login, Analyze says so and asks you to choose the login style (it never guesses), then run Analyze again.

Failures are explained in plain English with one next step: bad address, unreachable server, HTTP error (with the server's text), a web page instead of an API, or no list found (with a button to the Field Mapper).

---

## Viewer gestures, sound and web video

- **Volume and brightness swipes:**
  - Drag up or down along the right edge (volume) or left edge (brightness). The change is relative to where the drag started: the full screen height is 100%, so a drag of a tenth of the screen changes about 10%.
  - The app lets go of the volume when the drag ends, so the side buttons work normally again right away.
  - Turn the swipes off in Settings › Reading & Viewer › **Enable Volume/Brightness Swipes** (on by default).
- **Start videos muted:** a switch in Settings › Reading & Viewer. It applies to every player: the built-in one, Picture in Picture, and the web player used for WebM.
- **Web player:**
  - **"Loading video..."** shows until the video can play. If it hasn't started in time, or the player reports an error, a card offers **Retry** and **Open in Safari**.
  - **How long it waits** depends on a 1 MB speed test run at launch (Settings › About › tap Version 5 times › Debug Console shows the result): over 15 Mbps 15 s, 5–15 Mbps 30 s, under 5 Mbps (or a failed test) 60 s.
  - The web player's process, ogv.js and every WebM decoder module are loaded off screen at launch, and the page waits for them before it starts the stream.
  - **Proxy:** range requests (206) are passed on as the data arrives. An open-ended range is cut into pieces (512 KB first, then 2 MB). If a site ignores ranges, the file is fetched once, kept in memory, and the pieces are cut from it.
  - **Decoder speed:** the player page is cross-origin isolated, so ogv.js decodes with one thread per CPU core. WebAssembly SIMD is used on iOS 16.4 and later; iOS 16.2 doesn't have it.
- **What's inside a .webm:** the first 64 KB are read before choosing a player. An MP4 that is only *named* .webm plays in AVPlayer (through the local server under a .mp4 name). H.264/HEVC inside Matroska can't be decoded by ogv.js; that needs VLCKit.
- **Tapping a video** shows or hides the controls (in the built-in player and in VLCKit); it never pauses. Pause with the Pause button on the control bar. The bar sits above the viewer's bottom toolbar and the home indicator. (The web player, used only when VLCKit is off, still pauses on tap: its WebAssembly decoder has no control bar.)
- **Leaving the app mid-video (VLCKit):** the stream is closed when the app goes to the background, because iOS closes the local server's connections anyway. On return it reopens at the same time and plays on if it was playing. If it was paused, it shows the paused frame.
- **Video gestures (built-in player and VLCKit):**
  - **Double-tap the left or right third** to go back or forward 10 s. Double taps in a row add up (the bubble shows 10 s, 20 s…). A double tap in the middle third shows or hides the controls, like a single tap.
  - **Touch and hold** to play at 2× while your finger is down. Letting go returns to the chosen speed (and pauses again if the video was paused).
  - A single tap now waits about a quarter of a second to make sure it isn't a double tap.
- **Resume where you left off:** videos of a minute or more remember where you stopped (the last 300 videos). Reopening one continues there, with a **Start Over** button in the message. The spot is forgotten when a video plays to the end, or within 5 s of either end.
- **Silent retry:** when a web or VLC video fails, it's retried once without showing anything. The Retry / Open in Safari card only appears if the retry fails too.
- **Loading progress:** under "Loading video..." the web player and VLCKit show how much has come in, e.g. **4.2 MB of 47 MB**.
- **On mobile data with "Full-size media only on Wi-Fi":** the play button shows the file size (**Play on Mobile Data · 47 MB**). If the site has a smaller video version, **Play Lighter Version · 8 MB** plays that instead.
- **Picture in Picture** works in the built-in player (MP4 and other formats AVPlayer plays). The floating window's "back to the app" button returns to the viewer. VLCKit and the web player (WebM) have no Picture in Picture.
- **Paging between videos (VLCKit):** the viewer's pager reuses and rebuilds video views while you swipe. Each VLC player follows the view it draws into, plays only on the current post and pauses on the others, so going back to a video no longer leaves "Loading video...", an error card, or sound over a black screen.
- **Use VLCKit for Video (Faster, Larger App):** Settings › Reading & Viewer, on by default (turn it off to use the web player). WebM and MKV then play in VLCKit (native ARM code, several threads) instead of the web player. VLCKit is in every copy of the app (about 39 MB), so the switch only picks the player. VLC decodes in software: iOS doesn't let apps use a hardware VP9 decoder.

## Cloudflare and other ways sites ask for keys

- **Cloudflare checks:** only a real check counts: a `cf-mitigated: challenge` header, or Cloudflare's own check page. Sites behind Cloudflare send its headers on every answer, so a plain 403 such as "Use new API…" is treated as an ordinary error and the next API shape is tried. Every probe is written to the Debug Console as a `[Probe]` line (status, type, Cloudflare headers, start of the body). When a site answers with a Cloudflare check page instead of its data, Auto-Configure no longer shows "Requires Authentication". It shows **This site is protected by Cloudflare. Tap to verify.** The check opens the site's home page (`https://site/`), never the API address, because an API address isn't a web page and would show the site's 404. Error pages don't close it, so you can tap the site's own "Return to homepage" link. It closes by itself once the site hands out a *new* pass (cf_clearance cookie). **Done** closes it straight away when the site had already let you in. The app then keeps the site's clearance cookie and the browser's User-Agent (added to the adapter's headers, since the clearance only works with the same browser identity), and tries again on its own.
- **`Authorization: Key <key>`:** this is now one of the ways Test Connection tries to send a key. For sites with no login page, paste the key and tap Test Connection.
- **More addresses tried:**
  - Older suggestion addresses: `index.php?page=autocomplete2&q=` and `autocomplete.php?q=`.
  - A gallery-style search, `/api/galleries/search?query={tags}&page={page}`; single galleries are then expected at `/api/gallery/{id}`.
  - Suggestion addresses using `search[name_matches]` get a `*` added to the typed text automatically.

## Reverse Search Image (photos from your library)

Settings › Tools › **Reverse Search Image**:
1. **Choose Photo** opens the system photo picker. No Photos permission is needed: only the picture you pick is shared with the app.
2. **Sites to Check** lists your enabled sites. A match counts as on a site if **any** of its links is (engines often list several), and it then opens with that link. **Check All** shows every match. Otherwise only matches that link to the sites you switch on are kept; from Check All, switching one site off keeps the others.
3. The picture is sent as a JPEG (at most 2000 px, transparency on white) to the engine chosen at the top. It is always uploaded, never sent as an address, since a photo on the phone has none.
4. Matches appear in a grid, each with its similarity and the site it's on. Tapping a match on one of your sites opens that post in the app; other matches show their preview. Hold a match for Open Source Page, Copy Link and Save.

## Tag post counts

- **While typing:** search suggestions show how many posts use each tag, for example `blue (8)`. A tag with 0 posts is dimmed.
- **On a post:** in the viewer's Info panel, hold a tag and choose **Tag Info**. It looks the exact tag up through the site's suggestions and shows *Tag · Posts · Category*, with a Search button. The category is the one the post gives the tag. If the post has none, the category comes from the suggestion; numbered categories are shown as names (0 general, 1 artist, 3 copyright, 4 character, 5 meta).
- **Adapter fields:** `tagCountPath` (where a suggestion's post count is) and `tagNamePath` (where its name is; overrides `autocompleteNameKey`). Both are optional. Without `tagCountPath`, the app looks for `post_count`, `count`, `posts`, `postCount`, `total` and `use_count`, then a count written in the label ("blush (3922720)"). Legacy boards are detected at `index.php?page=autocomplete2&term=…` and `public/autocomplete.php?q=…`. Auto-Configure fills in `tagCountPath` when the suggestions include a count.
- **Requirement:** both features need a working suggestions address (`autocompletePath`). Auto-Configure now accepts a suggestions address only if its answers actually match what was typed. Some addresses ignore the query and always return the newest tags, and those are now rejected.

## What's new (Phases 1–38)

**Playback and errors**
- Videos that come in both MP4 and WebM play as MP4 (native, with sound). WebM-only videos play with sound in the web player; tap the speaker to mute/unmute.
- Errors show the site's own words ("You can search for at most 6 tags…", "Too many requests…"), or just "HTTP 429" when the site says nothing.
- Media requests carry the adapter's headers plus a Referer, so sites that block hotlinking work. Public `http://` media is upgraded to https (with a fallback), and a web page where a picture was expected says "Site blocked request or requires login."

**Searching**
- "Quoted words" are one tag; spaces inside become the adapter's `tagSpaceReplacement` (e.g. `_`).
- Tag suggestions while typing (adapter `autocompletePath`).
- Tag pills with ✕, a dice for random results, numbers-only searches open that post ID, Go to page…, tap the active tab to scroll up, and sort/rating remembered per site.
- **All Sites (merged)** searches every enabled site at once. Each thumbnail gets a small site badge, and one site failing doesn't stop the others.
- Optional blur-until-tapped and dimming of posts you've opened.

**Viewer**
- Fit / Fill / 1:1, double-tap zooms where you tap, 1× / 1.5× / 2× video speed, a vertical (comic) reading mode, and a black / white / checkerboard background.
- Swipe down to close; slide on the left edge for brightness and the right edge for volume. A tap hides all controls (and the home indicator).
- Long-press a thumbnail for a big preview; Copy Image, Copy ID, Copy MD5.
- Info panel: hold a tag to blacklist it. When the adapter has the addresses, it also shows related tags, tag descriptions and aliases, a vote button, and tag colors by category.

**Downloads and data**
- Download All Results, Select All / Invert, Retry All, and Download Anyway for files over your size limit.
- Asks before big downloads on mobile data, skips files that are already downloaded, exports a ZIP, and clears the cache for one site.
- Deleting from the Library or unfavoriting can be undone from the message that appears.

**Accounts**
- After logging in, MediaDeck offers to import the account's hidden tags and default sort/rating, as a checklist you review first.
- Sites can link their sign-up and API-key pages. They open inside the app, styled to match your theme. Log in yourself, highlight your key, tap **Copy Selection**, and paste it into the form.
- If a site wants a user ID next to the key, Auto-Configure notices from the site's own error and shows a User ID field.
- Favorites can also save to your account (adapter `favoritePath`). A cloud icon means saved to the account, a phone icon means only on this phone. After logging in, the app offers to upload phone-only favorites.

**Look**
- Custom themes: Settings › Theme › New Theme, with the iOS color picker for background, surface, text and accent. They apply to the whole app and to the site pages it opens.
- Landscape adds two grid columns, plus a grid spacing slider (0–12 pt).
- Messages appear near the bottom of the screen and can be dismissed with ✕ or a swipe down.

**Continuous playback (Phase 9)**
- The viewer's repeat button switches **Loop** (each post repeats) and **Auto-advance**. With auto-advance on, videos move on when they end, GIFs after one cycle, and still pictures after the slideshow interval. After the last post it goes back to the first.

**Galleries and long strips (Phase 10)**
- Posts with several pages (albums, comics) show a stack badge with the page count in the grid. They open as a scrolling reader with a **3 / 24** counter, plus buttons that jump to the first or last page.
- Very tall pictures are decoded at screen width, not shrunk by their height, so they stay sharp without using too much memory.
- Vertical reading mode shows every page of every gallery one after another.
- Auto-Configure notices a list of page addresses in each result and fills in `galleryPath` / `galleryURLKey`.

**Reading comfort (Phase 11)**
- **Right-to-left** page order for manga: swipe right for the next post.
- **Tap the edges to turn pages:** the outer third of a picture goes back or forward (mirrored in right-to-left mode), and the middle shows or hides the controls.
- **Viewer toolbar:** Settings › Reading › Viewer toolbar picks which buttons sit in the bar. The others are in the bar's ⋯ (sliders) menu, so nothing is lost.
- **Battery Saver** (Settings › Battery): Off, With Low Power Mode (default), or Always on. It stops GIF animation in grids, doesn't start videos by itself, shows the lighter file when the site has one, and doesn't preload neighbouring posts.
- **Cache expiry:** Settings › Cache can delete cached files you haven't opened in 7, 14 or 30 days (default: never).
- **Switch sites by swiping** the site name at the top of Browse (the small arrows show it's swipeable).
- **Rotation lock** for the viewer, in Settings › Reading and in the viewer's ⋯ menu.

**Workflow (Phase 12)**
- **Reverse search:** viewer ⋯ › Reverse Search finds where a picture comes from. Engines are described in JSON, just like adapters (Settings › Tools › Reverse Search, or `reverse_search.json` in Files). See "Adding a reverse search engine" below. A match on one of your sites opens right in MediaDeck.
- **Copied links:** copy a link to a post or search on one of your sites, come back to MediaDeck, and tap **Open** on the message.
- **Picture-color background:** the viewer's background button now also cycles to a dark version of each picture's main color.
- **Data Saver** (Settings › Battery and data): pictures open in their smaller version first, with a **Load Full Resolution** button. Choose Off, On mobile data, or Always.
- **Hide posts like this** (⋯ › Hide Posts Like This, or swipe up if you choose that gesture in Settings › Reading) hides every post with one of its tags, or mutes its uploader. Each one can be undone from the message. Swipe up now opens Info by default.
- **Download on Wi-Fi** (⋯ in the viewer, or as the swipe-up gesture): on mobile data the post waits in Library › Downloads › *Waiting for Wi-Fi* and starts by itself the next time MediaDeck is open on Wi-Fi. On Wi-Fi it downloads right away.
- **Mute uploaders:** the Info panel shows the uploader with a Mute button when the adapter maps one. Add `"uploader": "<path>"` to `metadataPaths`; Auto-Configure does this when it sees a field like `uploader` or `author`. Muted uploaders appear in the Tag Blacklist as `uploader:name`.

**Privacy and management (Phase 13)**
- **Decoy passcode** (Settings › Security, once a passcode is on): entering it opens MediaDeck looking unused. There are no favorites, collections, history, saved searches or downloads, and only the built-in demo sites. Nothing is deleted, nothing new is saved, and Security shows only Lock Now. Your real passcode brings everything back.
- **Storage** (Settings › Data › Storage): a chart of what takes space (cache per site, downloads per site, the library database, web pages).
- **Hold a tag** in the Info panel for Search, Add to Current Search, Exclude from Search, Copy Tag, About This Tag, and Blacklist / Remove from Blacklist. A plain tap still searches.
- **Full-size media only on Wi-Fi** (Settings › Battery and data): on mobile data, only thumbnails load until you tap **Load on Mobile Data** or **Play on Mobile Data**.
- **Back Up Everything / Restore from Backup** (Settings › Data): one JSON file with settings, adapters, favorites, collections, history, saved searches, themes and reverse search engines. Passwords, API keys and the passcode are never included. Restoring only adds what's missing.
- **iPad:** works in Split View and Slide Over; the grid adds columns only when the window is wide.

**iOS integration (Phase 14)**
- **Share to MediaDeck:** in any app's share sheet, tap More › MediaDeck once to add it to the row. A shared link to one of your sites opens that post or search. A shared picture opens with **Find Where It Comes From** (reverse search).
- **Picture in Picture:** the PiP button in the video controls, or just go to the Home Screen while a video plays. The floating video keeps playing after you close the viewer.
- **Random Favorite widget:** long-press the Home Screen › + › MediaDeck. It shows one of your favorites and changes every hour; tapping it opens Favorites.
- **Play alongside other audio** (Settings › Appearance): video sound mixes with music or podcasts instead of stopping them.
- **Photo details (EXIF):** the Info panel shows camera, lens, shutter, aperture, ISO, date, software and color profile when the file has them, and warns if it contains the place where it was taken.
- **Back to top:** a floating ↑ button appears after scrolling a long way down a grid.

**Layouts and workflows (Phase 15)**
- **Masonry grid:** Settings › Appearance › Thumbnail shape › Masonry (staggered). Thumbnails keep their shape in staggered columns.
- **Read Later:** long-press a thumbnail (or ⋯ in the viewer) › Read Later. Find them in Favorites › Later; **Clear Viewed** removes the ones you've opened.
- **Build a Search** (Browse › ⋯ menu): add tags as "Must have" or "Leave out" with suggestions from the site, pick sort and rating, and see the exact search text it will use.
- **Downloads:** swipe a row right for Pause / Resume / Retry, or left to Cancel.
- **Tag translations:** hold a tag › Translate Tag…, or Settings › Browsing › Tag Translations. Your name is shown on the tag, and typing it in a search sends the site's tag. They're stored in `tag_translations.json` as `{"site tag": "your name"}`.
- No iCloud sync, as requested: use Settings › Data › Back Up Everything (backups also include Read Later and tag translations).

**Smarter and more personal (Phase 16)**
- **Smart square thumbnails** (Settings › Appearance, on by default): square thumbnails are cropped around the most eye-catching part of the picture instead of always the middle. The analysis runs on the phone in the background, and each result is remembered.
- **Smart collections** (Favorites › Collections › New Smart Collection): rules such as has all / any / none of some tags, from certain sites, of a type, by an uploader, or added recently. Matching favorites appear by themselves.
- **Suggestions everywhere:** while typing, suggestions come from the site (every site in an All Sites tab) plus tags already on your phone: favorites, Read Later, open results, history and your translations.
- **Gestures** (Settings › Reading): choose what a double tap (Zoom, Favorite, Info, Next post, Read Later, Nothing), a swipe up (Info — the default — Hide posts like this, Favorite, Download, Download on Wi-Fi, Read Later, Nothing) and a swipe down (Close / Nothing) do.
- **Edit Picture** (viewer ⋯): rotate, flip, crop to 1:1 / 4:5 / 16:9, plus brightness, contrast and saturation. Share the result, or save it to Photos or Files. The original is never changed.

**On-device intelligence and background work (Phase 17)**
- **Find Text in Picture** (Info panel): reads the text in a picture on the phone; select or copy it.
- **Look-alike favorites** (Favorites › the two-squares button): finds favorites that look alike, with Loose / Normal / Strict matching, and lets you unfavorite extras.
- **Two pages side by side** when the phone is sideways (Settings › Reading). It follows right-to-left mode, and edge taps turn a whole spread.
- **Watch saved searches:** swipe a saved search right (or hold it) › Watch. MediaDeck checks for new posts when iOS gives it background time and whenever you open the app (at most every 15 minutes). The saved search then shows **N new**, and you get a notification if the app was in the background.
- **Grab a video frame:** the camera button in the video controls saves the current frame (Share, Photos, Files, or Edit).
- **Debug console:** Settings › About › tap Version 5 times. It shows a live log, including every request with status, time and size; keys, tokens and passwords in addresses appear as •••. It can also run the saved-search check now.
- The demo search **rotating** (Demo Site A) changes its results every minute, for trying Watch.

**Links and upscaling (Phase 18)**
- **Links that open MediaDeck:** `mediadeck://search?tag=blue&site=demo-a` runs a search, and `mediadeck://post?id=12&site=demo-a` opens a post. `site` is an adapter id or display name; leave it out to use the open site.
- **Upscale:** Edit Picture › Size when saved › 2× or 3× larger, using high-quality (Lanczos) enlarging with light sharpening. It shows the saved size, and the long side is capped at 8192 px.

**Awkward formats (Phase 19)**
- **ZIP animations:** addresses ending in `.zip` (adapter `zipExtensions`) are unzipped on the phone and played like a GIF. Frame timings come from the site's JSON (`zipFramesPath`, a list like `[{"file": "000.jpg", "delay": 80}]`), else from an `animation.json` inside the ZIP, else 100 ms per frame.
- **Animated WebP and APNG** play with their own frame timings.
- **HLS streams** (`.m3u8`) play in the native player (added to the default video types). They can't be downloaded, and saying so is the only thing Download does for them.
- **File endings ignore capitals:** `.JPG`, `.MP4` and `.ZIP` work like `.jpg`, `.mp4` and `.zip`.
- **Clear errors:** an empty file says "File not found on server", and a web page where a picture or file was expected says "Site blocked request or requires login" (viewer, grid and downloads).
- Auto-Configure › Try a demo address › **Demo Formats** shows one post per case.

**Library power tools (Phase 20)**
- **Save as CBZ:** in a gallery, use the box button next to the page counter (or ⋯ › Save as CBZ). Pages are downloaded, keep their own type, are named 001.jpg, 002.png… and packed into a `.cbz` you save to Files.
- **Generate External Archive:** with `externalArchiveURL` set (for example `https://…/g/{id}?format=cbz`), ⋯ in a gallery opens that page in the themed browser with `{id}` filled in.
- **Pools tab:** browse and search a site's pools (series, comics) and read one in order. Adapter fields: `poolsPath` (with `{page}`, `{query}`), `poolsResultsPath`, `poolIDPath`, `poolNamePath`, `poolCountPath`, and either `poolPostIDsPath` (IDs in reading order) or `poolSearchTemplate` (e.g. `pool:{id}`). The demo Site A has pools.
- **The download queue now opens from the Library** (the arrow button, with a count badge on the Library tab), because iOS shows only five tabs before hiding the rest under "More".
- **Reverse Search Selected:** select posts in Browse › magnifying-glass button. They're searched one by one with your reverse search engine, and the report lists sources, posts with no source, groups that share a source (likely duplicates), and matches already on one of your sites. Copy the report with the button at the top. To use the SauceNAO JSON API, add it as an engine in Settings › Tools › Reverse Search with your own key; MediaDeck doesn't ship any service.
- **Fallback site** (Settings › Reading): when a search fails because the site is down or busy (timeout, 429, 5xx), MediaDeck asks "<site> is offline. Switch to <fallback> for this search?" and only switches if you tap Switch.

**Watching and picking up again (Phase 21)**
- **Video cache:** WebM/MKV bytes that stream through the local proxy (VLCKit and the web player) are kept on disk, up to 600 MB, with the oldest-used videos dropped first. Watching a video again, swiping back to it, looping it or seeking backwards uses no data. Settings › Clear Cache empties it, and Storage shows it as *Watched videos*.
- **Instant downloads of watched videos:** downloading a video that has been watched all the way through copies it from the video cache instead of fetching it again.
- **Recently viewed:** Favorites › **Recent** lists the last 400 posts you opened in the viewer, newest first, so a post you swiped past or closed by accident is easy to find. **Clear** empties it; "Forget which posts I've opened" (Settings › Appearance) clears it too. Decoy mode neither records nor shows it.
- **Reopen last session's tabs** (Settings › Browsing, on by default): the search tabs open when you left (site, search, sort, rating) come back at the next launch. Only the selected tab searches right away; the others search when you first switch to them.
- **Watched bar:** partly watched videos (a minute or longer) show a thin red bar along the bottom of their thumbnail, showing how far you got.
- **The viewer keeps going:** swiping toward the end of the loaded results (from Browse) loads the search's next page, so the viewer no longer stops at the last post the grid had loaded. (Not in right-to-left or two-page mode.)
- **The grid follows the viewer:** close the viewer on a different post than you opened and the grid scrolls to that post.
- **Download selected on Wi-Fi:** in Browse's selection bar, touch and hold the download button for *Download on Wi-Fi*. A tap still downloads now.
- **Faster:** searching no longer reloads every favorite from the database or rebuilds the widget. The widget's thumbnails are refreshed only when favorites change (or every 6 hours), with the JPEG work off the main thread. Posts marked as viewed while you swipe are added when the viewer closes, so the grids behind it don't redraw on every swipe. The speed test and the followed-tags check wait a few seconds after launch so the first search goes first. Library videos are read in pieces instead of whole for every request.

**Sorting and tidying (Phase 22)**
- **Pinch the grid:** pinch out on any thumbnail grid for bigger thumbnails (fewer columns) or in for smaller ones (more columns), from 2 to 5. It's the same setting as Browse ⋯ › Columns.
- **Sort favorites:** the ↑↓ button in the Favorites search field picks Newest First, Oldest First or Shuffled. Picking Shuffled again gives a new order.
- **Sort the Library:** the site-filter menu (top left) now has Newest First, Oldest First and Largest First, which is handy for freeing space.
- **Hide Opened Posts** (Browse ⋯): search results leave out posts you've already opened in the viewer. If everything loaded so far is hidden, the grid offers **Load More**. Download All and Select All follow what's shown.
- **Faster:** the image cache writes files without holding up reads, and only scans its folder when it may be over the limit (it scanned it twice every 25 pictures). At launch, the download list no longer looks up and saves every past download one by one, only the ones that were cut off. The Library's filter runs once per redraw instead of three times.

**Sound, speed and what you have (Phase 23)**
- **Mute button** in the built-in player's and VLCKit's controls. The choice carries over to every video for the rest of the session (it starts from Settings › Start videos muted). Before, the only way to silence a video was the phone's volume.
- **More speeds:** tap the speed button for 1× → 1.5× → 2×, or touch and hold it for 0.5×, 0.75×, 1×, 1.25×, 1.5× and 2×. VLCKit's controls now have the speed button too.
- **Downloaded badge:** thumbnails of posts already in your Library show a small ↓ next to the favorite heart, in every grid.
- **Faster:** cached thumbnails are read from disk without holding up the ones already in memory. Queuing many downloads checks for duplicates with a lookup instead of scanning every past download per post, and deleting many Library items no longer compares each one against the whole list.

**Getting around (Phase 24)**
- **Jump from the counter:** tap **5 / 67** at the top of the viewer for *Back to Where I Started*, *First Post* or *Last Loaded Post*.
- **Video previews on long-press:** holding a video thumbnail shows its thumbnail (before, a site's video "sample" was loaded as a picture and could fail), and an MP4 plays a muted loop on top while you're on Wi-Fi and Battery Saver is off.
- **Copy All Tags** under the tags in the Info panel copies them separated by spaces.
- **Faster:** tag suggestions from your own favorites, Read Later and history are counted once and reused until those change, instead of on every pause in typing. Shuffled favorites hash each post once instead of on every comparison.

**Tabs and sound (Phase 25)**
- **Undo closing a tab:** closing a search tab shows **Undo**, which brings it back with its results and scroll position.
- **Hold a tab** for *Duplicate Tab* (same site, search, sort and rating), *Close Other Tabs* (also undoable) and *Close Tab*.
- **Headphones out, video paused:** VLCKit now pauses when wired headphones are unplugged or Bluetooth headphones disconnect, like the built-in player, instead of carrying on through the speaker.
- **Sharper, lighter thumbnails:** grid thumbnails are decoded at the size of their cell (they were always 420 px). With 2–3 columns they're sharper; with 4–5 columns they use less memory.

**Little numbers (Phase 26)**
- **Download speed and time left:** a running download reads e.g. *Downloading 42% of 47 MB · 2.1 MB/s · 20 s left*.
- **Video length on thumbnails:** when the adapter maps a `duration` (in seconds) in `metadataPaths`, video thumbnails show **▶ 0:32** instead of a plain play icon. Auto-Configure now looks for a `duration` field (numbers on videos, null on pictures) and maps it for you.
- **Video cache safety fixes:** big byte ranges are streamed from the site instead of being read whole into memory; an entry dropped while a stream is still writing to it can no longer be marked as cached with missing bytes; error pages (text, HTML, JSON) are never cached as video or copied into the Library; a cached original is only used for a download of the same kind of file; leftover files from a crash are cleaned up at launch; and only video downloads look in the cache.
- **Viewed marks are saved when you leave the app** with the viewer open, not only when it closes.

**Hiding and picking (Phase 27)**
- **Hide This Post** (viewer ⋯): hides just that one post everywhere, with Undo. It's listed in the Tag Blacklist as `post:<site>:<id>`, where it can be removed later. (*Hide Posts Like This…* still hides by tag or uploader.)
- **Select All / Invert in Favorites:** the selection bar in Favorites has the same two buttons as Browse.
- **Smoother Edit Picture:** the preview is rendered off the main thread from a copy shrunk once to preview size, and only the newest slider position is shown. Saving (including 2× / 3× enlarging and JPEG encoding) also runs in the background instead of freezing the screen.

**Links out (Phase 28)**
- **Open Post Page / Copy Post Link** (viewer ⋯): for sites whose post address is the JSON twin of the page (`posts/{id}.json` → `posts/{id}`, as on Danbooru-style sites), the post's web page opens in MediaDeck's own themed browser (comments, notes), so it never lands in Safari's history. The link can also be copied.
- **Copy MediaDeck Link** (viewer ⋯): copies `mediadeck://post?id=…&site=…`, which opens that post in MediaDeck from Notes, Shortcuts or anywhere else.
- **Faster scrolling back:** thumbnails already in the disk cache no longer wait out the 150 ms fast-scroll delay meant for network loads.

**Filtering (Phase 29)**
- **Show only pictures, GIFs or videos** (Browse ⋯ › Show): narrows every search tab on any site, even ones whose search has no type filter. When nothing loaded so far matches, the grid offers **Load More**. Download All and Select All follow what's shown.
- **Shuffled Library:** the Library's sort menu has *Shuffled* too; picking it again gives a new order.
- **Fixes from a second review:** video lengths are now found even when the sampled results mix pictures (null) and videos; post page links keep the site's base path and are only offered when the ID is in the page address; Edit Picture renders one preview at a time (the newest slider position next) instead of queueing a render per slider tick; long cached byte ranges (the web player asking for the rest of a video) are streamed from the cache file 1 MB at a time instead of being downloaded again; and an absurd video length from a site can no longer crash the grid.

**Picking up where things stopped (Phase 30)**
- **Downloads survive a lost connection:** when Wi-Fi or mobile data drops, cut-off downloads show *Connection lost. It continues when you're back online.* (one message for the whole queue, not one error each) and carry on from where they stopped as soon as the connection returns. A download gets up to three automatic tries; after that it fails as before, with Retry.
- **Unfinished videos:** Favorites › Recent has an *Unfinished Videos* filter when any recent video was stopped partway; they continue where you left off.
- **Lighter Library:** the Library screen redraws only when its items or the queue's size change, not on every percent of every running download.

**Searches in tabs (Phase 31)**
- **Open in New Tab** from the Searches sheet (clock button): hold a saved search or a recent search. The tab you're in stays as it is.
- **Save a recent search** by holding it › *Save Search* (shown when it isn't saved yet), or *Delete* it.
- **Fewer thumbnail redraws:** thumbnails now watch only the four settings they use (blur, dim, smart crop, GIF animation) and the list of favorites. Changing playback speed or another unrelated setting, or every search being added to history, used to redraw every visible thumbnail in every open tab.

**Shuffle (Phase 32)**
- **Shuffled slideshow:** the slideshow interval menu has *Shuffle*. Posts then come in random order without repeats until every post has been shown once. The choice is remembered.
- **Fewer grid redraws:** the grid itself now watches only its layout settings (columns, spacing, thumbnail shape), not every setting or every opened post.
- **Fixes from a third review:**
  - With *Show* or *Hide Opened Posts*, a new page that adds nothing visible no longer leaves the grid stuck: the footer keeps loading while it's on screen and has a **Load More** button.
  - Downloads cut off by a lost connection now also resume after the app is reopened. Retry keeps their progress, and the three-try limit counts only failures in a row (it resets once bytes flow again).
  - Recent › Unfinished Videos updates when a video's saved spot appears or goes.
  - The connection type is now updated on the main thread, where it's read.

**Out of the way (Phase 33)**
- **Controls hide while a video plays:** in the viewer, the top bar, toolbar and video controls fade out 3 s after a video (built-in player or VLCKit) starts playing, never while you drag the scrubber. It happens once per post: after a tap brings them back they stay until you hide them, so a menu you open isn't closed under your finger. Turn it off in Settings › Reading & Viewer › *Hide controls while a video plays*.

**Backups (Phase 34)**
- **Last backup date:** Settings › Data › *Back Up Everything…* shows *Last backup: 3 days ago* (or *Never backed up*). It turns orange after 30 days, or if you've never backed up, once there are at least 10 favorites or Read Later posts. Nothing syncs to iCloud, so this is the only reminder; there are no pop-ups. Only a backup you actually saved counts (cancelling the Files sheet doesn't), and *Backup saved* confirms it.
- **Fixes from a fourth review:**
  - With *Show* or *Hide Opened Posts*, the grid no longer pages through the whole search on its own. It loads another page by itself only when the last one added nothing visible, up to 5 in a row; after that, **Load More**.
  - Controls no longer hide on a paused video after a playing one: each player now reports only for itself, and a page leaving clears its own state.
  - Posts waiting for Wi-Fi no longer start at launch before the connection type is known (on mobile data they used to start).
  - A download that keeps getting cut off at the same point (or restarts from zero) now stops after three tries instead of retrying forever.
  - Controls don't hide while the Info panel is open, and pinch-to-resize animates again.

**Private tabs (Phase 35)**
- **New Private Tab** (Browse ⋯): a search tab marked with 👁‍🗨 whose searches aren't added to search history; posts opened from it aren't dimmed as opened or added to Favorites › Recent; and it isn't reopened at the next launch. Duplicating a private tab gives another private tab. (Pictures and videos still go through the caches, which Settings › Clear Cache empties, and a video's resume spot is still remembered.)
- **Fixes from a fifth review:** the filtered grid's "load another page when the last one added nothing visible" now really fires (it watched a view that disappears in exactly that case), and each Load More tap allows 5 more automatic pages. The *Last backup* line updates as soon as a backup is saved. Download retry counts are cleared when a download finishes or is removed.

**Playback audit (Phase 36)**
A full review of video playback while paging (the original paging fix is intact) found and fixed:
- **Looping VLCKit videos restarted at the resume or reopen point** instead of 0:00; they now loop from the start.
- **A paused VLCKit video started playing again by itself** when you changed speed, switched loop/auto-advance, or half-swiped and let go. Now only becoming the current post starts it, and a stream moved to a new surface comes back playing only if it was playing.
- **VLCKit ignored "Autoplay videos in viewer" and Battery Saver**; with autoplay off it now shows the first frame, paused.
- **A reopened stream that failed fast stayed black** with no message: the error is checked again shortly after, and "Loading video..." shows again while a stream is being reopened.
- **The pager handing a page's view to another post** now gives that post its own player (VLCKit, web player and the built-in player), so the old video can't keep playing under the new post; Picture in Picture follows the right layer.
- **The built-in player no longer pauses on the pager's false "disappear"** while you swipe, a repeated "appear" no longer undoes your pause, and when iOS pauses it (headphones out, a call) the play button shows it.
- A neighbouring page no longer shows "didn't start within N seconds" when you swipe to it; holding for 2× is released if the stream closes mid-hold.
- **Follow-up review of these fixes:** a VLCKit video arriving with autoplay on now plays even when its surface is rebuilt a moment later; a stream still opening when you swipe away is paused as soon as it starts (no sound from a page you left); a first-frame preview cut short by a swipe no longer leaves the page stuck on "Loading video..."; after headphones are unplugged a surface rebuild doesn't start the video again through the speaker; the loading watchdog restarts after each reopen, so a reopen that hangs ends in the Retry card; and closing the viewer pauses every player (except one in Picture in Picture) as a safety net.

**Smarter Auto-Configure (Phase 38)**
- **Sites that use a subfolder API (like `example.org/api/v2`) now resolve automatically.** Auto-Configure used to append its known API shapes only to the entered URL, so pasting `example.org/api/v2` doubled the path (`/api/v2/api/v2/search…`) and missed the endpoint. It now also tries the templates against the bare host.
- When the entered URL returns valid JSON that isn't a list of results (an API info page, a version endpoint), the resolver keeps trying other paths instead of stopping.
- `"result"` (singular) is now a recognized list name, matching APIs that use it instead of `"results"`.
- More API shapes: `/api/v1/search`, `/api/v3/search`, `/api/search`, `/api/v2/galleries/search`.
- **Media subdomain probing:** when thumbnail URLs are relative and don't load from the API host or site root, Auto-Configure tries common media subdomains (`t.`, `i.`, `cdn.`, `media.`, `static.`, `img.`) and picks the first that serves the image. This fixes sites like nhentai whose thumbnails live on a CDN subdomain.
- **Opening a site with nothing typed works on sites whose search needs words.** New optional adapter field `browsePath`: the address used when the search box is empty (same placeholders as `searchPath` except `{tags}`). After analyzing, Auto-Configure runs an empty search; if the site refuses it (nhentai answers 400 "Validation error"), it tries addresses next to the search one — the search without its `{tags}` parameter, `search` swapped for `galleries`, `posts`, `all`, `list`, `browse`, `latest`, `recent` or `items`, and the folder above — and keeps the first whose results map to posts with the same fields (for nhentai: `v2/galleries?page={page}`). Editable under Web addresses › Browse path.
- **A blank sample tag no longer breaks those sites.** When the search refuses an empty query (HTTP 400/422) and no sample tag was typed, Auto-Configure retries once with the word "a", so typing just `nhentai.net` resolves to its v2 search.

**Gallery sites (Phase 39)**
- **Galleries open with all their pages on sites whose search only lists covers** (nhentai and similar). The pages are loaded from the gallery's own answer when you open it (and the next one's, so swiping on is quick), then the existing reader takes over: page counter, resume, split spreads, vertical reading, Save as CBZ. Tags and artists that only the gallery's own answer has show up in the Info panel too.
- The grid shows the page count before a gallery is opened.
- **Download saves every page of a gallery**, each as its own file in a folder per gallery (`site/123/123_001.jpg`, `123_002.jpg`…), so they sort in reading order everywhere. Your own folder and file name templates still apply (`{id}` is `123` in the folder and `123_001` in the name). The Library keeps a gallery's pages together, first page first. It used to save one picture. More than 300 pages at once asks first. Followed artists' automatic downloads still save only the cover or first picture.
- **The reader's First page, Last page and Continue Reading buttons work.** They looked for a page ID that never matched, and taps on the small icons went through to the page (hiding the controls). The icons also have a larger touch area. The reader's bar (page counter, jumps, Save as CBZ), Continue Reading and Split Spread now hide and show with the viewer's other controls instead of always staying on screen. The Info panel shows how many pages a gallery has.
- New adapter fields: `galleryInPost` (pages are in the `postPath` answer), `galleryBaseURL` (pages are on another server than the thumbnails), `pageCountPath`.
- Auto-Configure fills them in: when results have a page count but no pages, it finds the single-gallery address, the page list, the server the pages load from, and the tags.

**Device fixes (Phase 37)**
- **An MP4 kept playing its sound after you swiped to the next post.** The pager doesn't update a page once it's off screen, so the player never heard it had left. The viewer now tells every player which post is on screen, and they pause or start from that directly.
- **"Loading video..." could come back over a video that was already playing** and stay there even after the download finished. A player that was replaced (a silent retry, a rebuilt page) reported "closed" a moment later, and that was applied to the new player. Ready, error and timeout now belong to one player each, and reports from a replaced one are ignored.
- **When the built-in player can't play an MP4, it now falls back to VLCKit** (when it's on) instead of the web player, and the reason is written to the Debug Console.
- The mute and speed buttons on the video controls are now matching pills.
- **One player per post.** The log showed the same MP4 being opened 3–4 times a second. The pager rebuilds the pages next to the current one several times per swipe, and each rebuild made a new player for the same post. The old ones carried on unseen (the leftover sound) or paused the one on screen. Players now come from a pool that keeps one per post for the last six posts and shuts the rest down, and all of them when the viewer closes.
- **One video plays at a time.** Any player that starts tells the others to pause (except one in Picture in Picture), and a player that starts for a post that isn't on screen pauses itself, whichever site or player it is.
- **Picture in Picture is set up only for the video on screen.** Each setup talks to iOS's PiP service on the main thread, and every nearby page used to make its own. This was a suspect for a freeze while swiping.
- **Freezes and crashes leave a trace.** The Debug Console's log is also written to a file as it happens, and Copy log includes the end of the previous run. A watchdog notes when the main thread stops responding. VLCKit's stop and reopen, and Picture in Picture setup, are logged just before they run.

**Shortcuts:** "Search in MediaDeck" asks for tags and opens the app on that search (iOS 16+).

### New adapters.json fields (all optional)
`alternateMediaURLPaths`, `tagSpaceReplacement`, `autocompletePath`, `autocompleteResultsPath`, `autocompleteNameKey`, `randomTag`, `relatedTagsPath`, `wikiPath`, `tagAliasesPath`, `votePath`, `accountSettingsPath`, `registerURL`, `authUserParamName`, `apiKeyPageURL`, `favoritePath`, `tagCategoryKey`, `galleryPath`, `galleryURLKey`, `zipExtensions`, `zipFramesPath`, `externalArchiveURL`, `poolsPath`, `poolsResultsPath`, `poolIDPath`, `poolNamePath`, `poolCountPath`, `poolPostIDsPath`, `poolSearchTemplate`, and the `bearer` login style. `m3u8` is now in the default `videoExtensions`. `metadataPaths` can also hold an `uploader` entry.

Each is explained in Settings › Sites & Adapters › Field Guide. Features whose field is empty don't appear in the app.
