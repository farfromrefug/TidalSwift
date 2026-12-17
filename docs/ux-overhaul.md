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

## Left out, and why

- **Allow AI content**: the track model has no AI flag, so there is nothing to filter on.
- **Last.fm**: scrobbling needs a Last.fm API key and secret that the app does not ship.
- **Purchases** in the sidebar: no endpoint has been researched yet.

## Not verified at runtime

The user's installed copy shares this app's bundle id and defaults domain, so none of this was launched against a live
account while it was written. It builds, and a second reader went through the diff for runtime faults. The first things
to try by hand: close the window with the tray on and off, hide the Dock icon and reopen from the tray, run a queue to
its end with Autoplay on, and shrink the window below 780pt.
