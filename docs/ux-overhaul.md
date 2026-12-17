# UX overhaul, December 2026

What changed, where it lives, and what was left out on purpose.

## Where things are

| Change | Code |
|---|---|
| Music opens on "For you", refresh reloads the tab on screen | `ViewState.musicTab`, `ViewState.reloadCurrentView()`; toolbar button and View ▸ Refresh (⇧⌘R). ⌘R stays Repeat |
| Playlist page no longer blank without a cover | `PlaylistView` draws the cover mosaic when the feed gives no artwork; Play, Shuffle and download actions added |
| Hover play button on cards | `Partial Views/HoverPlayButton.swift`, used by the album, playlist, mix, artist and track cards |
| Menu bar item, keep running, hide Dock icon | `MenuBarExtra` and `Window("TidalSwift", id: "main")` in `TidalSwiftApp.swift`; `AppPreferences` keys |
| Lyrics overlay | `Extra Views/LyricsOverlay.swift`, toggled from the tray, View ▸ Lyrics Overlay (⌥⌘L) and Settings |
| Autoplay | `Player.continueWithSimilarTracks`, which appends `trackSimilar` results when the queue ends |
| Download all / only missing | `Partial Views/DownloadActions.swift`: `BulkDownloadMenu` on the Collection screens, `ItemDownloadMenu` on album and playlist pages |
| Adaptive window | `Helpers/LayoutMode.swift`; the window measures its width once and screens read `\.layoutMode` |

## Settings that were disabled and now work

Normalize volume (ReplayGain, attenuation only), Sound output (`AVPlayer.audioOutputDeviceUniqueID`), Autoplay,
Allow explicit content, Blocked (a local list of artists and tracks, managed from their context menus), Startup
(`SMAppService`), Audio metadata, Alphanumeric keys, Player background (Color or Blur), AirPlay (the system route picker).
The Language row opens System Settings, since the app is not localised.

## ListenBrainz scrobbling

`Helpers/Scrobbler.swift` follows playback (the player's 1 s time observer calls `tick`), `TidalSwiftLib/ListenBrainz.swift` is
the client and `TidalSwiftLib/PlayTracker.swift` the rule.

- **Why not Last.fm.** Every Last.fm auth call, the browser approval page included, needs an API key and a secret, and new keys
  require a Last.fm Pro subscription from 1 December 2026. ListenBrainz needs only the user's own token.
- **Connecting.** Settings ▸ General ▸ Connect takes the token from listenbrainz.org/settings and an optional server address
  (default `https://api.listenbrainz.org`, any server speaking the ListenBrainz API works). The token is checked with
  `GET /1/validate-token` and kept in the Keychain (`KeychainStore`); server and user name are in `UserDefaults`.
- **When a play counts** (`PlayTracker`): the track is longer than 30 s and has been listened to for half its length or
  4 minutes, whichever is less. Listening is accumulated from position ticks of at most 3 s, so pause, buffering and seeks add
  nothing. A counted track that restarts at 0 (repeat one, a replay) is a new play. `listened_at` is when the play began.
- **What is sent.** Artist names (all credited ones, joined for `artist_name` and listed in `artist_names`), plain title, album,
  duration, ISRC and the TIDAL URL, with `music_service: tidal.com` and `submission_client: TidalSwift`. The ISRC lets the
  server match the recording in MusicBrainz.
- **Delivery.** Counted plays go into a queue kept in `UserDefaults` (capped at 1000) and are sent as `single` or `import`. A
  network failure, 429 or 5xx leaves them queued for the next listen or launch; any other refusal drops the batch so it cannot
  block later plays; a 401 disconnects and keeps the queue.

## Left out, and why

- **Allow AI content**: the track model has no AI flag, so there is nothing to filter on.
- **Purchases** in the sidebar: no endpoint has been researched yet.

## Not verified at runtime

The user's installed copy shares this app's bundle id and defaults domain, so none of this was launched against a live
account while it was written. It builds, and a second reader went through the diff for runtime faults. The first things
to try by hand: close the window with the tray on and off, hide the Dock icon and reopen from the tray, run a queue to
its end with Autoplay on, and shrink the window below 780pt.

## One library: location, folder template, format

`Settings ▸ Library` sets where downloads live, how their folders are named and which format they are kept in.

- **Two layers, one source of truth.** The offline store (`<library folder>/TidalSwift Offline Library/<trackId>.<tier>.m4a`) is
  unchanged: one file per TIDAL track id, which the sync and playback key on. `LibraryProjection` builds the readable tree
  from it (`<library folder>/<template>.<ext>`), with hard links for the original format and converted copies otherwise.
- **"Downloaded" is decided by the store, by track id.** An album, a playlist, a radio and the Tracks screen therefore agree
  whatever template is set. The template may only use track fields (`{artist} {albumArtist} {album} {year} {disc} {track}
  {title} {id}`), never the list a song came from, so one song has one path and is saved once. Two tracks that render the same
  path get ` [id]` appended; a file the tree does not own is never overwritten.
- **Template or format change** moves converted files instead of converting again, and removes the emptied folders.
- **Formats:** original, FLAC, ALAC, AAC 256 with macOS encoders (or ffmpeg when present), MP3 (320 or V0) and Opus through
  ffmpeg, found in the usual Homebrew locations or at a path the user picks. Atmos keeps its original file. TIDAL serves no MP3.
- **Moving the library** (`Offline.relocateLibrary`) moves the store and the tree, and the first launch moves the old
  `~/Music/TidalSwift Offline Library` into `~/Music/TidalSwift/`.
- The context-menu "Download" is now the offline download for every kind of item; the old "save files to the Downloads folder"
  export (`Download.swift`) is no longer reachable from the UI.
