# Changelog

All notable changes to own.audio Podcasts. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/); versions follow
[Semantic Versioning](https://semver.org/).

## [Unreleased]

### Added

- A rating request: Apple's own "Enjoying the app?" dialog, at most once per version, when the
  app comes to the screen at least a week after its first start and after three different days
  of listening; never on the first-run screen or under the UI tests. The first start, the days
  and the version last asked are kept only on the device and sent nowhere; whether the dialog
  really shows is up to iOS.
- Who can listen, for the family's admin on own.audio (ported from own.audio Books, itself
  from Music). On a show, the admin's **Share with the family** in Show Settings opens a sheet
  of the family's members with a switch each, plus Everyone and Nobody; **Who Can Listen…** in
  the show's menu opens it for any own.audio show (a shared one, anyone's, or the admin's own).
  Save shares the show first if it is the admin's and private, then, for each member whose
  answer changed, reads `GET /api/v1/family/members/{id}/access` afresh and writes
  `PUT /api/v1/family/members/{id}/grants` for `podcast`: a full replace, so the member's
  other exceptions are kept and only what differs from their default is stored. Admins,
  turned-off and invited members are not listed (the server never restricts admins).
  `/api/v1` on purpose: per-member grants stay off v2. Members who are not admins share with
  the whole family as before; the phone's own shows and other servers show none of it.
  Strings in all seven languages (the six machine-written ones marked for review), through
  `scripts/make-catalog.py`.

## [1.0.3] - 2026-12-09 (TestFlight)

### Added

- **Following on an own.audio server** with **Share with the family**: Add a Show, a show
  found in Discover and OPML import follow on the server (`POST /podcasts` with `visibility`),
  and Show Settings has the switch for a show you followed
  (`PUT /podcasts/{id}/visibility`, changed at once). **Unfollow** works there too
  (`DELETE /podcasts/{id}`), for whoever followed the show or a family admin; anyone else is
  told so. When the family has translations of the show's episodes, the confirmation says they
  are deleted with it (`/translation/feeds/{id}/count`, P10c).
- **Saving a show's episodes on an own.audio server**, in Show Settings: **Save new episodes**
  (`PATCH /podcasts/{id}` `auto_store`, the web console's words) and **Save Earlier
  Episodes…**, which counts what isn't stored yet with its rough size (`POST
  /podcasts/{id}/store`, `preview`), then saves all or the newest 10. Only for a feed the
  server fetches, on servers that report `auto_store`.
- **Voice models when translating** (P10b): where the server offers more than one
  (`/narration/voice-tiers`), the sheet lists them with the price per hour of audio for the
  language, **Preview** and Google's caveat, and **Listen** for the website's sample (one at a
  time; the episode playing is paused and not resumed). The model goes with the quote and the
  order (`voice_tier`, left out for the default); a model withdrawn meanwhile is read again and
  the default picked. The daily limit for paid work is named when the refusal carries it
  (`daily_cap_micro`). An episode's translations follow `translation` events on `/events`,
  with the 8-second poll kept for when the stream is down.
- **Podcast Index search with your own key** (P9): Settings → Search → Podcast Index takes
  an API key and secret, checks them with one search and keeps them in the Keychain. Discover's
  search then asks Apple and the Podcast Index together (signed `X-Auth-*` headers, dead feeds
  left out) and adds the index's shows Apple didn't find after Apple's; either one failing
  still answers. An own.audio catalogue stays on its own. PRIVACY.md and the About footer say
  so.
- **"What's new in own.podcast"** (P11): Siri reads out the three newest episodes in New
  Episodes with their shows, playing nothing; in Shortcuts too, phrases in all seven languages.
- **iPad split view** (P11): at regular width the Shows tab is a list of shows with the chosen
  show's page beside it (`ShowsSplitView`); a narrow window keeps the grid. UI test
  `IPadSplitViewTests`.
- **Translated episodes marked** in a show's list with their languages, from one
  `/translation/feeds/{id}` per show (P10a). Strings in all seven languages.

- **Translated episodes** (own.audio servers that translate, P10a–b): an episode with a
  transcript has a **Translations** section listing the family's translations with their
  language and length. A finished one plays as its own episode, marked **Machine translation ·
  AI voice** with the server's personal-use notice, its position kept on the server for the
  family (`/me/progress/translation/{id}`, written to the phone first like every position).
  One being made shows its stage and the page asks again every 8 s while open; a failed one is
  listed quietly with what it cost. **Translate this episode** picks a language and voice, shows
  the exact quote and its notice, and orders after a confirmation with the price; refusals
  (no credit, daily limit, a job already running, unconfirmed email, not allowed) are read
  from the server's problem `code`. `OwnAudioKit/Translation.swift`, `EpisodeKey.translation`,
  `Capabilities.translation` from discovery's `modules.translation`; strings in all seven
  languages.
- **OPML import and export** (P9), done in the app for every source, with no server work.
  **Import from Another App** on the first-run screen, in Add a Show and in Settings → Other
  Podcast Apps picks a file in Files; an `.opml` or `.xml` file opened from Files, Mail or a
  share sheet opens the app with it (`CFBundleDocumentTypes`, `org.opml.opml` declared).
  **Import Shows** lists the file's shows, ticked except those already followed (matched by
  feed address across http/https, `www.` and a trailing slash), with **Follow On** where there
  is more than one place; then follows them four at a time from the phone and two at a time on
  a server, one failure never stopping the rest, and ends with what was added, already there,
  and what couldn't be added and why. **Export Shows** in Settings shares each source's shows
  as OPML 2.0. The parser (FeedKit `OPML.swift`) reads OPML 1.0 and 2.0: folders in folders,
  outlines without `type`, Overcast's episodes inside shows left out, gPodder's `title` before
  `text`, a byte-order mark, UTF-16, HTML entities, bare ampersands, `feed:`/`podcast:`
  addresses, duplicates, a file cut off part way; tests on Apple-shortcut, Overcast, Pocket
  Casts, AntennaPod and hand-made shapes, the import (duplicates, partial failures, the limit
  on fetches at once) and an export round trip. New strings in Czech, and machine-written in
  the other six languages, marked for review (`UNREVIEWED` in `scripts/make-catalog.py`).

### Fixed

- Discover: tapping a category opened every category at once, and Back walked through all of
  them before reaching Discover. The tiles share one list row, and a row with several
  `NavigationLink`s fires them all; the tiles, More Like Your Shows and Similar Shows now push
  only themselves onto the tab's own navigation path (`AppNavigationStack`, `PushLink`).
- Similar Shows never appeared under a show: their `.task` sat on a section that was still
  empty, which in a List never runs. The page loads them now.
- A show found in Discover shows its description and latest episodes, read from its feed,
  before you follow it; tap an episode for its notes. The catalogue's category reads as a name
  ("Sports"), not its key.
- More Like Your Shows and Similar Shows list a show the catalogue knows under several feed
  addresses once, and leave out a followed show under its other address.
- Following a feed whose old address redirects (or says it moved) to a show already on this
  device returns that show instead of following it a second time.
- `&eacute;` and the rest of Latin-1's named letters in show notes and titles are decoded.

## [1.0.2] - 2026-12-05

### Added

- With no shows followed, New Episodes shows **Follow Your First Show**: Find a Show, Add a
  Feed by Address and, with an own.audio account, a link to the web app, where Podcasts → Follow
  does the same. A **+** (Add a Show) is in New Episodes' toolbar.

### Changed

- Slovak, Hungarian, German, French, Spanish and Italian use the same words as the other own.audio apps and the web: shared sentences read the same, French and Italian use the typographic apostrophe, and summary, sleep timer, two-factor code and Low Data Mode have one name per language (`scripts/translations/`, catalogs regenerated).

### Added

- Slovak, Hungarian, German, French, Spanish and Italian, in the app, the widget, the Siri
  phrases and the permission text. Written by machine, then reviewed string by string against
  the English, the Czech, the places the app shows them and own.audio Music's wording (202
  corrections), and marked translated; not yet read by a native speaker. They live in
  `scripts/translations/<language>.json`, which `scripts/make-catalog.py` reads.
- `scripts/app-store-upload.swift` sends the release notes in `AppStore/<language>/whats_new.txt`
  ("What's New"), once the app has a released version; App Store Connect refuses them on the
  first one. `--only <name>` uploads that one screenshot and leaves the others as they are, and
  a request App Store Connect answers with 401 or 500 is tried again (a POST only after a 401).
- Create Account and Sign In on the welcome screen open one sheet for own.audio's hosted
  service: **Continue with Apple** and **Continue with Google** at the top (either makes the
  account on first use), then email and password (and a name for a new account). A fixed
  **Server: own.audio** row shows where it goes (`https://api.own.audio`); the sheet has no
  address field, no test server and no demo. An account with two-factor sign-in is asked for
  its code.
- The welcome screen starts with a card for own.audio's hosted service: **Create an own.audio
  Account** (name, email and password, then signed in straight away), **Sign In**, and **Try the
  Demo Library**. The three ways in without an account follow under **Or listen without an
  account**, and the screen scrolls. Sign-up uses `POST /api/v2/auth/register` and falls back to
  `/api/v1/auth/register` on a server without it. New strings in Czech.
- The app behaves on an Apple-silicon Mac, where it runs as the iPad app
  (`Platform.isMac`, from `ProcessInfo.isiOSAppOnMac`):
  - New Episodes refresh every 15 minutes while the app is open, on every device, and stop when
    it goes to the background. Before, only coming to the front and the background task
    refreshed, and a Mac runs no background tasks for an iPad app. `RefreshPolicy` still
    decides whether each refresh runs.
  - Keyboard: Space plays or pauses, ⌘← and ⌘→ skip by the listener's intervals, Esc closes
    the full player (not while a sheet is over it). A field being edited keeps Space.
  - Rows whose only action was a swipe have it in a context menu too (right-click on a Mac,
    touch and hold on iOS): remove a download, sign out a device, withdraw an invitation,
    remove an address.
  - On a Mac, Settings hides **On Mobile Data** and **Download on Wi-Fi Only** (the logic stays,
    for a phone's hotspot), a show's download rules no longer mention Wi-Fi, and the
    downloaded-only error names a metered network instead of mobile data.
  - own.audio lists a Mac as kind `macos` named "Mac", and gPodder as device type `laptop`
    (`GPodderClient.registerDevice` takes a `type`, `mobile` by default). The shared log says
    macOS and its build.

### Changed

- Czech: **Try the Demo Library** on the welcome screen is "Vyzkoušet ukázkovou knihovnu", as in
  own.audio Music and Books (it showed in English).
- The Apple and Google buttons look alike everywhere they appear (welcome screen, sign-in
  sheet, Settings): **Continue with Apple**, drawn by the app in the same font and size as
  **Continue with Google** instead of by `SignInWithAppleButton`; the Google "G" at 17 pt like
  the Apple logo; white with a grey outline on a light screen and near-black with a lighter
  outline on a dark one, Google's two themes, on both buttons.
- The wordmark's rotating word: after audio, the app's own word and family, five words of
  this app's own (episode, show, feed, talk, morning), none shared with the other two apps.
- The own.audio mark matches the master mark on own.audio's website: two short arcs under the
  core instead of two near-full rings, the family's colors (#FABB05, #29ABE2, #FF3B30, #FFCC00,
  #34C759) on a #6E44FF core, and a 6-second spin. On the welcome screen it is larger (120 pt).
- Wording follows the family's glossary, in American English: **Accent Color**, **App Color**,
  **Favorite**, "catalog" (Discover's footer, the guide). The admin's listening list shows **Not
  Shared** / *Nesdíleno* for a member who keeps their time to themselves, not "Private" (as in
  Music and Books). Czech: *Odhlásit se všude*, *Odebrat stažení* / *Odebrat všechna stažení*,
  and *Odeberte server* in the signed-out message.
- The privacy policy and the Settings footer name everything the app talks to: the feeds you
  follow, Apple's podcast directory (its charts load as Discover opens, not only when you
  search) and your servers. The policy no longer mentions a Podcast Index key, which the app
  doesn't have.
- Text that named the iPhone says "this device" instead, which is right on iPad and Mac too:
  the local source is **This Device** (its stored id stays `phone`), **Keep this device's
  position**, and the settings, server, download and error texts. "Swipe a device to sign it
  out" now mentions the menu as well. The device's own symbol (iPhone, iPad or laptop) marks
  it in lists. CarPlay's text keeps the iPhone, where it is right.

### Fixed

- On a Mac, the full player is handed the app's state: without it, the player's keyboard
  shortcuts ended the app as it opened.

### Removed

- The **own.audio canary (testing)** button in Add a Server (shown only in TestFlight and
  development builds). A test server is added by typing its address.
- **Try the Public Demo** in Add a Server: the demo is on the welcome screen
  (**Try the Demo Library**). The demo and misuse UI tests start from there.

## [1.0.0] - 2026-11-05

The first App Store release, alongside own.audio Music 1.0.0.

### Release

- Version 1.0.0. The build number comes from `CURRENT_PROJECT_VERSION` again, so
  `scripts/testflight.sh` uploads the commit count instead of a fixed `1`.
- App Store screenshots made the way own.audio Music's are, so the three apps read as one
  family: light mode, English and Czech, iPhone 6.9" and iPad 13", taken from the same local
  demo-only server and family, and framed with a caption each (`AppStore/*/captions.json`,
  `scripts/marketing-screenshots.swift`). The screenshot script takes the newest simulator of a
  name and allows half an hour per run, as Music's does.
- `AppStoreScreenshots` signs in to the server from the launch arguments and shows eight
  screens: New Episodes, player, a show, Up Next, Discover, Downloads, family, and the welcome
  screen. Debug builds take `-debugServerName` for the server added from the launch arguments,
  and `-screenshotWordmark` to hold the welcome screen's rotating word still.
- Store texts brought up to what ships: Up Next, browsing by category, downloads and per-show download rules; the privacy line names Apple's podcast directory (as `PRIVACY.md` already did) and Apple or Google sign-in; review notes in Music's shape.

### Fixed

- Accent Colour: the ring followed the first colour picked and then stayed on it while the
  colour itself changed on (iOS 27). The picker now keeps its own choice and saves each change.

### Fixed

- own.audio and Audiobookshelf no longer sign the phone out after a network change or a
  restart. Every network change rebuilt the servers' clients with new token sessions made from
  the tokens loaded at launch, so after the first refresh the next one presented a refresh
  token already rotated, which own.audio treats as theft and ends the device's sign-in; saving
  a server (a new name or address) also wrote those old tokens back. Each server now keeps one
  token session while the app runs, and `ServerStore.update` keeps the stored tokens unless
  the save is a new sign-in.

### Added

- Account, listening and colour, ported by hand from own.audio Music (`own-audio/music-ios`,
  "delete the own.audio account in the app, listening statistics with the family overview, and
  an accent colour"), file and type names kept:
  - Delete Account on an own.audio server's page (Settings → the server → Account): asks once,
    then deletes the account and everything it added on the server (`DELETE /api/v1/users/me`)
    and the server from this iPhone. The server's last admin is told to hand over first; the
    public demo's shared account is refused by the server and the app says so. App Store
    guideline 5.1.1(v): an app that can create an account (own.audio's Apple and Google sign-in
    can) must let it be deleted in the app.
  - Listening, next to Family and Devices: time listened in a week, month, year or ever, days
    in a row, minutes per day as a chart, by kind and the most played, from every own.audio app
    on the account (`/api/v1/stats/me`). The family's admin also sees each member's total, or
    "Private" for those who don't share it (`/api/v1/stats/family`); everyone else gets a
    switch to share theirs with the admin, on servers that say whether it is shared
    (1.0.0-beta.49 and later). `OwnAudioKit/Account.swift`; `getV1` takes a query.
  - Accent Colour in Settings: the app's blue or one of ten others, for buttons, links and
    what's playing; alerts and menus follow. The icon and the widgets keep the blue. What drew
    in `Theme.Colors.accent` now draws in the tint, apart from the logo and the storage bar's
    per-app colours.
  - The family's credit is only shown, without telling who tops it up, and a summary or answer
    refused for want of credit no longer points to the web app: an app that may not sell
    anything shouldn't point to where it is sold.
  - `AccountTests` in OwnAudioKit; UI test `DemoTests.testSettingsOnTheDemo`: the welcome
    screen's demo, the colours, Listening, and the delete dialog (cancelled).
- An own.audio episode plays on a network that blocks cloud storage (a company firewall,
  say). Ported by hand from own.audio Books (`own-audio/book-ios`, "an own.audio book plays on
  a network that blocks cloud storage"), file names kept: `StorageRoute` and `ProxyMemory` in
  `PlayerCore`, and their use in `StreamWindow`, `SpokenEngine`, `TrackFileCache` and the
  download manager. own.audio's stream link redirects to the file in storage; when that host
  does not resolve, refuses or resets the connection, fails TLS, or a proxy in between answers
  403, 407 or 451, the same link is tried once more with `route=proxy`, which the server
  (1.0.0-beta.43 and later) redirects to its media proxy on its own domain; older servers
  ignore it. That the proxy worked is remembered per server and network for a week, so later
  streams, the listening cache and downloads go straight to it; if the proxy fails there and
  storage works again, it is forgotten. A 403 from the server itself is still an expired link,
  and no network at all is still a gap in the signal. Only own.audio stream links are ever
  changed; feeds, Audiobookshelf and gPodder are untouched. Beyond Books: the window, which
  remembers where an episode's redirects ended, goes back to the link when that address can't
  be reached any more (storage blocked after a change of network), and the link finds the
  proxy. `StorageRouteTests`, and `StreamWindowTests` with storage blocked from the start (a
  failing name, a proxy's 403/451) and part-way through an episode.
- The player engine from own.audio Books' offline work (`own-audio/book-ios`, "a file on the
  phone plays from the phone", "the next minutes are kept on the phone", "a gap in the signal
  waits"), ported by hand with the file names kept: `StreamWindow`, `PartCacheFile`,
  `ByteRanges`, `SignalWait`, and their changes to `SpokenEngine`, `BookTimeline` and
  `SpokenBook`. Podcasts' own engine changes stay: the content-type override for addresses with
  no extension, the length taken from the file when the feed gives none or a wrong one, and the
  open-failure log. A streamed episode can play through the look-ahead window (the next minutes
  on disk, fetched with HTTP Range), a copy that arrives while it plays is used at the next
  pause or seek, and a gap in the signal waits ("No signal — waiting") and plays on by itself
  when the network returns. The app turns it on in the next change.
- For podcast hosts, the window remembers where an enclosure's redirects end (the chain of
  measurement prefixes to a CDN) and fetches the following chunks there directly, so the
  prefixes are not asked again for every chunk (which is slow and counts each chunk as a
  download); when that address refuses (401/403/404/410, a signed CDN link that ran out) the
  next chunk goes through the enclosure's link again. Range survives cross-host redirects, and
  a host that ignores Range, answers with no length (`Content-Range: bytes 0-1/*`) or a type
  the player can't be told streams directly, as before. Tests: `StreamWindowTests` (as in
  Books, plus a redirect to another host, an expired CDN address, a `*` length and an episode
  with no known length), `SignalWaitTests`, `LocalCopyTests`.
- The next minutes of a streamed episode are kept on the phone, so a tunnel or a car with no
  signal goes unheard, as in own.audio Books. Settings → Streaming → Keep Ahead: 5, 10 or 15
  minutes, 10 by default; 5 with Low Data Mode. It works on any network, also with Wi-Fi-only
  downloads (a few megabytes). Only the file itself is kept ahead — a feed's enclosure, an
  Audiobookshelf or own.audio server's original file; an HLS stream or a server's transcode
  plays as before. The player shows how much is saved ahead ("8 min saved"); when the signal
  runs out past that, the player and the mini player say "No signal — waiting" instead of
  failing, and it plays on by itself when the network is back (told at once when it goes, after
  the 3 s settling when it returns), unless you paused meanwhile. The window shares the
  listening cache's 1 GB cap: its stretches go first, the episode playing keeps its own.
- One locator decides where an episode plays from — the download, then the listening cache,
  then the stream — for play and for the player's own asking (`PartLocator`, from own.audio
  Books). A download or a listening-cache copy that finishes while the episode streams is
  switched to at the next pause or seek, never mid-sentence.
- The player asks the app for a fresh link when its link fails or a server refuses it (an
  own.audio link that ran out, an Audiobookshelf token); there was none before, so such a
  failure ended playback. Offline Mode gives the message; no network makes it wait.
  Tests: `PartLocatorTests`, `NetworkMonitorTests`; the live own.audio and Audiobookshelf tests
  check that the original file answers a range with a length; the feed UI test checks the
  saved-ahead label on a real feed.

### Battery

- No full refresh each time the app comes back or the network changes. Pulling Control Center or
  a notification down, or Face ID, no longer counts as leaving the app (only the background
  does). The app's own refreshes (launch, coming back, a new network, the background task) wait
  15 minutes after the last one and don't run in the background while an episode plays; a pull
  to refresh always runs. Automatic refreshes let Audiobookshelf keep a feed it read in the last
  ten minutes instead of fetching every feed again. Positions waiting for a server are still sent
  when a refresh is skipped. Tests: `RefreshPolicyTests`, and the Audiobookshelf source's
  automatic and asked-for refresh.
- Fewer writes and requests while playing. The player reports every 10 s; that position now
  stays in memory and goes to disk as one small write (the last episode's file). The phone's
  library file and a server's queue and request get it once a minute while playing, and at once
  on pause, seek, stop, another episode, the end of an episode and going to the background, so
  the mobile radio can sleep in between. After a kill the newer position from the last
  episode's file is stored at the next launch, so nothing is lost. A chapter change counts as
  listening on. Tests: `PositionReporterTests` (cadence, what stores at once, the background,
  another episode, offline and a dead server).
- Network changes settle before the app acts on them: 3 s with no further change (a car
  handing over between cells, a flickering Wi-Fi), and the same interfaces listed in another
  order are no change at all. Each settled change used to race every server's addresses and
  refresh everything; on screen it now finds the addresses and refreshes if one is due, and in
  the background it only sends the positions waiting for a server. Tests: `NetworkMonitorTests`.
- The lock screen's picture and the widget's and CarPlay's small pictures come through the
  cached, scaled-down picture loader, instead of downloading the show's full picture (often
  several megabytes) for every episode and every launch.
- What a show's rules download by themselves goes through a discretionary background session,
  which iOS runs when it suits the battery and the network; a download you start yourself still
  starts at once, and asking for one a rule is already fetching moves it to the quick session.
  Both sessions are picked up again after a relaunch.
- Download progress reaches the screen at most twice a second per episode, instead of on every
  few kilobytes the session reports.
- A launch with no screen (CarPlay, a finished download, the background refresh) no longer opens
  own.audio's live-update streams; they open once the app is on screen.

### Fixed

- Signing in again to an own.audio server offers Apple and Google too, as adding it does (when
  the server takes them). It offered only a password, so an account added with Google had no
  way back in once its session ended. It must be the same account the server was added with;
  another one is refused with a message. As in the books and music apps.
- Offline, an episode that is whole in the listening cache showed greyed out although it plays
  from the phone; what plays offline now comes from the same place as play does.
- A file that could not be played at all (a broken enclosure, a missing file) made the player
  ask for a fresh link again and again, thousands of times a second; it asks once per load now
  and then shows the error. Found while porting; own.audio Books' engine has the same code.
- An episode in the listening cache (streamed before on Wi-Fi) played from the network again:
  playing now looks for the downloaded file first, then the listening cache, then the stream, so
  a cached episode needs no request and plays offline too. Tests: `EpisodeFileTests`,
  `DownloadProgressGateTests`.

### Removed

- The Live Activity. The lock screen showed two players while an episode played: iOS's own Now
  Playing controls and the Live Activity under them. Now Playing stays, with its controls, in
  the Dynamic Island and on CarPlay; the Up Next widget, the `ownpodcast://play/` links and Siri
  are unchanged. This also ends the activity's updates every 15 s while playing and its picture
  fetches. An activity left from an older build ends when iOS sees the extension no longer has it.

### Tests

- CarPlay unit tests (`UnitTests/CarPlayContentTests`, a new unit-test target hosted by the app):
  the start list, New Episodes (playable only, at most 100), Downloads (finished, newest first),
  a show's episodes, a row's progress bar, the rate button's steps and how a list is built. What
  CarPlay shows moved out of the scene delegate into `CarPlayContent` so it can be tested without
  a car; a row of an episode not started no longer shows an empty bar.

### Fixed

- The speed shows as the listener reads it, everywhere (player, speed sheet, Settings, show settings):
  "1.75×" instead of "1.8×" (`%.2g` kept two digits), "1.5×" instead of "1.50×", and with the
  phone's decimal sign ("0,75×" in Czech).

### Fixed on iOS 27

- The Discover tab had no search field on iOS 27: iOS no longer put the field into the tab by
  itself, so there was nothing to type into. Selecting the tab now opens the field, with the
  keyboard (`tabViewSearchActivation(.searchTabSelection)`), on iOS 26 as well.

- UI test fix: the rename alert's Save could be missed right after typing on iOS 27; the test
  waits for it.

### Settings the same in all three apps

- Settings matches the books and music apps: On Mobile Data under Streaming; About with
  Version, Source Code and Licence, Privacy and Logs (in the links' colour) and the same footer;
  a large title.
- Czech: "Odebrat" for Remove, "Odebrat ‹name›?" for removing a server, "Přihlásit se znovu"
  for Sign In Again, as in the other apps.

### Added

- Discover (the Search tab, renamed): following by address, "More Like Your Shows", and categories
  to browse. With an own.audio server that has the podcast catalogue (a self-hosted Podcast Index
  mirror behind its metadata service), the categories carry how many shows still publish in each,
  a category lists its shows a page at a time, search asks the server, and suggestions come from
  shows like the ones you follow — each saying which one brought it up, from what you follow and
  never from what you play; nothing typed leaves the server, and what the household follows is left
  out. Without such a server (none at all, or one without the metadata service), the categories are
  Apple's podcast genres, each opening Apple's top shows in your country, and search is Apple's;
  there are no suggestions, since Apple doesn't publish which shows are alike.
- Similar Shows under a show's page and a found show's page, where the catalogue knows them.
- Category tiles carry no list chevron; Add a Show points to Discover for finding a show by name.
- `ShowCatalogue` in PodcastLibrary with two catalogues, `OwnAudioShowCatalogue`
  (`/api/v1/podcasts/discover/*`, `/podcasts/search` in OwnAudioKit) and `AppleShowCatalogue`
  (genre charts, one lookup per page for the feed addresses), with tests; a live test against a
  server with the catalogue (`CATALOGUE_*`).
- UI tests (`DiscoveryTests`): Apple's genres, a chart and a show to follow with no server; counted
  categories, suggestions, a category's shows and the server's search with the catalogue.

- Settings → Logs: what the app logged since it started (failed requests, playback trouble,
  sync), to read and to share as a text file with a bug report. Read on the phone from the
  system's log store; nothing is sent anywhere unless shared. UI test.
- Background refresh: iOS may wake the app about once an hour to ask feeds and servers for new
  episodes, so New Episodes is current when it opens and a show's download rule can fetch the
  newest on Wi-Fi. iOS decides whether it runs; it can't be started from a test.

### Fixed

- The player's tools share the row's width: with chapters there are five, and at fixed gaps they
  were wider than an iPhone.

- The app no longer registers the `pcast://` scheme, which App Store Connect refuses as reserved;
  `feed://` and `podcast://` links still open Add a Feed.

- Show pictures from an own.audio server were missing in the Shows grid. Pictures now load through
  `ArtworkLoader` (memory and disk, at the size drawn, keyed without own.audio's weekly-changing
  signature) instead of SwiftUI's `AsyncImage`, which inside a resizing grid could cancel its own
  load and never try again, and kept nothing for offline. Pictures seen once show offline too.
- The Shows grid lines up at the top of each row: a one-line title no longer pushes its tile down.

- The README lists the queue, CarPlay, the widget, the Live Activity and Siri, which now ship.
- The Audiobookshelf and own.audio clients logged under the books app's name
  (`audio.own.bookplayer`, from the copy); they log as this app now.

- Up Next (P8): one queue across every source, kept on the phone with each episode and its show,
  so it lists and plays offline (`UpNext`, with tests). Play Next and Play Later from an episode's
  menu and its page; a mark on queued rows; the Up Next sheet from the player to play one now,
  reorder, swipe away or clear. When an episode ends the next in Up Next plays, then the newest new
  episode (Settings → Play New Episodes After Up Next, on by default). A show can add its new
  episodes to Up Next as they arrive (Show Settings); the back catalogue never floods in.
- Search finds your own shows and episodes too — New Episodes, downloads and Up Next — before
  Apple's directory, and with no network.
- The Shows tab sorts by title, new episodes first, or recently followed (remembered); a show's
  episodes filter to all, unplayed or downloaded.
- On iPad the tabs are a sidebar that can be shown or hidden; the iPhone keeps its tab bar.
- UI tests (`LibraryFlowTests`, `IPadTests`): Up Next on a local fixture feed of three 12-second
  episodes (served with byte ranges by `UITests/Fixtures/serve.py` from `scripts/test-servers.sh`,
  so playing to the end takes seconds and asks no publisher); own shows found offline; sort and
  filter; the iPad sidebar with the mini player.

### Fixed

- UI tests launch through `launchChecked()`, which makes sure the app got its arguments: iOS can
  hand a test a prewarmed copy of the app, started without them — in the device's language and
  without `-uiTestReset`. Playback, download and Up Next settings are reset on `-uiTestReset` too,
  so one test's Offline Mode no longer leaks into the next.

- The Up Next widget (small: one episode; medium: three): the episode in the player, then the
  ones under way, then the newest new episodes, with pictures and time left. It reads a snapshot
  the app writes into the App Group `group.audio.own.podcastplayer`; a tap plays the episode.
  Copied from the books app's Continue Listening widget.
- The Live Activity on the lock screen and in the Dynamic Island while an episode plays: picture,
  title, chapter, progress, time left, and back / play-pause / forward buttons that work without
  opening the app. Unlike the books app's, the skip icons follow the chosen intervals.
- Siri and Shortcuts: "Continue listening in own.podcast" (the episode in the player, else the last
  one, else one under way, else the newest) and "Play ‹show› in own.podcast", in English and Czech.
- Links into the app: `ownpodcast://play/<episode>` from the widget and the Live Activity;
  `feed://`, `podcast://` and `pcast://` from web pages and other apps open Add a Feed with the
  address filled in.
- CarPlay: New Episodes, Downloads and Shows, with pictures and progress; the system's Now Playing
  with a speed button and the chapters behind Up Next. Copied from the books app. The CarPlay
  entitlement is set for simulator builds only until Apple grants it for this app; device and
  TestFlight builds sign without it.
- UI tests (`PlatformTests`): a `feed://` link opens Add a Feed filled in and follows; a play link
  reaches the app. The widget, the Live Activity, Siri and CarPlay need a device to try.

- Family and Devices on an own.audio server's page, copied from the books app: the household's
  members (you first), its storage by kind and its prepaid credit; admins invite with a code, a QR
  code or the share sheet and can withdraw an invitation; Join Another Family with a code. Devices
  lists every device signed in to the account, this iPhone first; swipe to sign one out, or Sign
  Out Everywhere. `HouseholdSource` in PodcastLibrary, with live tests.
- Live updates from own.audio: while the app is on screen and online, each own.audio server's
  `/events` stream is followed and a change reads the lists again, so a position or a show changed
  on another device shows here without pulling to refresh. Reopened with a growing wait when the
  connection ends; stopped in the background, in Offline Mode and in Low Data Mode. Live test: a
  change on the server comes through the stream within seconds.
- UI test: the server page leads to Family (you among the members) and Devices (this device marked).

- The last episode comes back after a relaunch: in the mini player, paused where it was, also when
  iOS ended the app in the background. Stop and the end of an episode clear it; offline, an episode
  that isn't downloaded is left out quietly. UI test: played, paused, killed, started again.
- An AirPlay button among the player's tools (`AirPlayRouteButton`, copied from the music app,
  coloured for a player that follows light and dark).
- Chapters read from the audio file itself (an MP3's ID3 chapter frames, an M4A's chapter track)
  when the feed has none, as the books app does — from a download at once, from a stream within
  six seconds or not at all.

- Positions meant for a server wait on disk until the server has them (`PendingProgress`, copied
  from the books app, with tests): listening offline, a dead server or a killed app no longer loses
  where you got to. They are sent oldest first on every refresh — at launch, when the network comes
  back, when Offline Mode is turned off. Marking a server's episode played or unplayed goes the same
  way, so it works offline too instead of showing an error. UI test: an own.audio episode played
  offline from its download is resumed at that position on a fresh install.

- Downloads (P7), on the books app's `DownloadManager`: an episode downloads from its page (the
  arrow beside Play: a ring while it comes, a check when it is here) or from a row's menu, on a
  background `URLSession` that goes on when the app is in the background or killed. Files live in
  Application Support, out of iCloud backup, with an extension read from their bytes.
- The Downloads tab lists every downloaded episode, newest first, grouped by source when there is
  more than one, each row saying where it came from ("Removed server" once the server is gone);
  play, open or swipe to remove; Retry N Failed; Remove All with the total size.
- Rules per show (Show Settings → Downloads): Download New Episodes (the newest 1, 3, 5 or 10,
  unplayed only — never the back catalogue), Delete When Played, Keep at Most N. They run after
  every refresh, after a show's settings change and when an episode is played; new downloads count
  against the limit, and the episode playing is never removed (`DownloadRules`, with tests).
- Settings → Downloads (with the total size), Offline Mode, Download on Wi-Fi Only (on by default)
  and Keep at Most (no limit, 1, 2, 5, 10 GB): over the limit, played episodes go first, then the
  ones not played for longest, never the one playing (`EvictionPolicy`, copied from the books app).
- On Mobile Data: Stream or Downloaded Only. The books app's third choice, Saver, needs a server that
  makes a smaller stream; a feed has one file per episode.
- Offline, episodes that aren't on the phone are greyed out and say so when played; downloaded
  ones play from the phone, from any source.
- The listening cache: an episode streamed on Wi-Fi is fetched into a 1 GB cache 45 seconds after
  it starts, so seeking back and listening again read the disk. Not on mobile data or in Low Data
  Mode, and never a transcode.
- Unfollowing a show or removing a server removes its downloads.
- UI tests (`DownloadFlowTests`): download, list with its source, play in Offline Mode and remove;
  a show's rule downloads only its newest episode; a download finishes after the app is killed;
  the downloads settings are there, Wi-Fi Only on by default.

- The "own.audio canary (testing)" button in Add a Server, under the address, in TestFlight and
  development builds only (`TestServers.swift`, copied from the books app).

### Changed

- Speed presets are those of the books app: 0.75, 1, 1.25, 1.5, 1.75, 2, 2.5, 3 in the player, and
  0.75–2× in Settings and Show Settings.
- Unfollow is offered only for this iPhone's shows. own.audio has no unfollow for players yet,
  and on Audiobookshelf it would delete the show for everyone, so the menu no longer shows an
  action that ends in an error.
- The README lists what the app does today; downloads, the queue, OPML, CarPlay, the widget and
  the family library are listed as coming.
- UI tests: the player offers the books app's presets; Add a Server shows the canary button in a
  development build; a server's show has no Unfollow while this iPhone's has.

- Your questions about an episode and their answers are kept on the own.audio server, for you alone,
  and come back when you open the episode again; Clear Questions deletes them.
- Summaries in three lengths (short, medium, long), and the price under each summary and answer.
  Questions can be asked before any summary is made.
- Summarize this episode, and ask questions about it, on an own.audio server that offers summaries
  (`features.summaries`, `/api/v2/summaries`). Shown on an episode with a transcript; paid from the
  family's credit, and a summary once made is kept for the whole family.
- A refused Apple or Google sign-in says the server didn't accept it, not that a password is wrong.
- An own.audio console address (`app-canary.own.audio`) typed into Add a Server reaches its server
  (`api-canary.own.audio`), so sign-in and the Apple and Google buttons work with it.
- Sign in with Apple and Google to an own.audio server, copied from the books app: the buttons show
  under the address when the server takes them (`/api/v1/server` → `features.auth`), the provider's
  token goes to the server, a second factor asks for the code as with a password, and the account's
  email is read back for the server list. Google through the system's web sign-in sheet with PKCE
  and this app's own iOS client; no Google SDK. UI test: canary shows both, a non-own.audio address
  neither.
- The App Store listing in English and Czech (`AppStore/`), review notes, and `scripts/app-store-upload.swift`
  to send it, ported from the books app; the review-notes update is skipped, not fatal, until the review
  contact is filled in. First TestFlight build (22) under `audio.own.podcastplayer`.

- The repository: licence, the plan (`IMPLEMENTATION_PLAN.md`), the agent contract (`CLAUDE.md`).
- The skeleton (P0): the app (`audio.own.podcastplayer`, "own.podcast") launching to a first
  screen in English and Czech; the podcast blue as the accent; the icon (the own.audio family
  ring with a microphone); the player engine, the own.audio and Audiobookshelf clients and the
  answer cache copied from own.audio Books, with their tests; the catalog, icon, test and
  TestFlight scripts; `PRIVACY.md`.
- FeedKit (P1): RSS 2.0, RSS 1.0 and Atom feeds with the iTunes and Podcasting 2.0 namespaces —
  show and episodes, enclosures, durations and dates in the forms found in the wild, HTML notes
  as text, inline (Podlove) and linked (JSON) chapters, transcripts, people, funding; mis-decoded
  text repaired, bare ampersands tolerated; conditional fetching with ETag and Last-Modified.
- PodcastLibrary (P2): shows, episodes, positions and the source protocol; the phone's own feed
  library — follow by URL, refresh four feeds at a time and conditionally, New Episodes, a queue
  with play next / play later that falls back to the inbox, auto-queue per show, positions where
  the newer wins and the end counts as heard — all kept on disk as it changes.
- Audiobookshelf podcast libraries (P3): shows, their episodes on the server plus the feed's
  others, New Episodes from the server's recent episodes, the server's files with a token,
  positions where the newer of phone and server wins, search through the server, and
  subscribing for accounts that may upload.
- own.audio servers (P4): the household's podcasts and episodes through `/api/v2`, New
  Episodes, positions that follow you between devices (the newer wins on the server too), and
  the server's signed streams.
- The plan's "Lessons from the other apps": what the music and books apps learned, checked in
  every phase.
- gPodder sync (P5): a client for the gPodder API as podfetch, gpodder.net and own.audio
  serve it, and a sync that keeps the phone's feeds and the account's subscriptions in step both
  ways and exchanges positions and played marks as episode actions, the newer one winning.
- The app (P6, first part): New Episodes, Shows, Downloads and Search tabs; onboarding with
  show search (Apple's podcast directory), a feed address, or a server; show and episode pages;
  the player with speed, sleep timer and chapters; Settings; own.audio, Audiobookshelf and
  gPodder accounts; Czech throughout. The player takes an episode's length from the file when
  the feed has none.
- own.audio episodes play: the server streams them from an address with no extension as
  `application/octet-stream`, so the player now tells AVPlayer the episode's type.
- The misuse suite and the large-text pass; at accessibility text sizes episode rows stack
  their words under the picture and the player's picture shrinks so the controls stay on screen.
- gPodder sync tested against the open-source own.audio server's new gPodder API: a show
  unfollowed on the phone stays unfollowed when a server repeats its earlier "add", and live tests
  cover subscriptions and positions both ways and the app's own sync end to end.
- Adding a server finds out what it is: own.audio, Audiobookshelf, or a gPodder sync server
  such as podfetch, from the address alone (*Automatic*, the new default; the kind can still be
  chosen). podfetch's refusal of its admin account says what to do.
- gPodder sync works with podfetch: the account's subscriptions from every device arrive (podfetch
  keeps lists per device), a wrong password is refused even after a right one (no session cookie
  is kept), a position another app wrote into a row this phone created is taken, and a
  read-only account still syncs down.
- Titles from Audiobookshelf and own.audio show HTML entities decoded ("I'm", not "I&#39;m").
- A source switch on New Episodes, as the books and music apps switch servers on Home: all
  sources together, this iPhone's shows, or one server's; Shows follows it, and new shows go to
  the source on the switch when it takes them.
- A page for each server in Settings, as in the music app: whether it answers and accepts the
  sign-in (Check Now), signing in again, its kind, version and name, Sync Now for a gPodder
  account, and its addresses — the one it was added with, those an own.audio server names, and
  any added by hand — used automatically (the fastest that answers on each network) or fixed.
- Server logos, as in the music app: the source switch on New Episodes lists each source with its
  logo and name, and Settings and each server's page show them too. own.audio's mark (the violet
  core with the family) ships with the app; every other server shows the icon it serves itself,
  loaded from the listener's own server and kept for offline use, so the app carries no other
  project's artwork (Audiobookshelf's and gPodder's are GPL, podfetch's Apache).
- own.audio servers come first, in the switch, in Settings and in Shows.
- Audiobookshelf episodes in a format the phone can't play (WebM/Opus from YouTube downloads,
  Ogg) play through the server's transcoder (an HLS play session) instead of failing with
  "Cannot Open"; a failed open logs what the server answered.
- gPodder accounts (podfetch) are in the source switch too: choosing one shows this iPhone's shows
  that are on the account.
- Audiobookshelf libraries: with more than one podcast library, each is in the source switch on its
  own after the server; the server page lists them with a switch each, and one turned off leaves
  New Episodes, Shows and the switch; a show added to the server goes into the library chosen.
- Transcoded Audiobookshelf streams wait until the server has written the playlist and its first
  segment, instead of failing on the 404 the server answers at first.
