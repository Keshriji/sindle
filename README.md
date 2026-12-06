# Spindle: a music island for the Mac notch

Original SwiftUI app. Shows what's playing in Spotify or Apple Music in a pill at the top of the screen;
hover to expand, with artwork, progress and play/pause/skip controls.

## Run it (needs a Mac, macOS 14+, Xcode 15+)
This is a Swift Package. Every Swift file lives in `Sources/` and `swift build` compiles all of them;
`Info.plist` is copied into the bundle by `scripts/package.sh` (App Sandbox is off, Apple Events allowed).

1. `git clone https://github.com/Keshriji/sindle && cd sindle`
2. `./scripts/package.sh` builds `build/Spindle.app` and `build/Spindle.dmg` (ad-hoc signed, not notarized).
3. Open the DMG and drag Spindle into Applications. First launch: right-click > Open, or
   `xattr -cr /Applications/Spindle.app`.
4. Play a song in Spotify or Music, then hover the top-centre pill. Approve the Automation prompt.

To develop in Xcode: `xed .` on the package, or open it with File > Open > Package.swift.

## Features so far
- Island: hover to expand, spring animation. Menu bar: Island shape (Classic / Floating) and
  Island finish (Black Glass / Mirror), both remembered between launches.
- Pages (tab buttons or swipe left/right): Player, synced Lyrics (LRCLIB), Weather (MET Norway)

- Edge sliders: volume (left edge) and brightness (right edge). Hover to widen, drag to change.
  Volume goes through CoreAudio, so it is exact and immediate and needs no Automation permission:
  it uses the device's main volume where there is one and otherwise sets every output channel, so
  AirPods, HDMI and external displays all work, and it tracks mute (a muted device reads as 0 and
  raising the slider unmutes).
  Brightness uses a private Apple framework; if that framework is missing on your macOS the
  brightness slider is hidden instead of doing nothing.

- Status page (4th tab): headphone battery (L / R / Case), Mac battery and charging, Focus mode.
  A short toast appears in the island when headphones connect, charging starts or stops, or Focus turns on.
  Focus detection reads a system file, so give Spindle Full Disk Access (System Settings > Privacy & Security).

- Tool tabs: Tray, Notes, Tasks, Alarm + Counter. The pin button keeps the island open while you type.
  - Tray: drop files on the notch (it opens by itself), or copy files in Finder and they appear. Drag them back out, or right-click to remove.
  - Notes and tasks are saved automatically on your Mac.
  - Alarm rings once at the time you set; the counter is a simple tally.
- Desktop widget: turntable or colour aura. Click to switch, drag to move, menu bar > Show or hide.

- Tab row is now grouped: Player, Lyrics, Weather, Status, plus a grid button that opens the tools row
  (Tray, Notes, Tasks, Alarm, Wallpapers). The arrow on the left of that row goes back.
- Wallpapers: 12 original wallpapers painted in code (no downloads). Tap one to set it on every display.
  To add more, add a palette to `Walls.all` in Wallpapers.swift.

- Typing speed ("Keycap", tools row): live words-per-minute on a keycap that presses with each change, optional key sounds.
  Needs Accessibility permission. It counts keystrokes only and never records what you type.
- Listening diary: a 7-day bar chart, weekly total and most-played track. Stored only on this Mac.
- Beat Glow: a light around the screen edge that pulses while music plays, tinted by the album cover.
  It pulses at a steady tempo; true audio reaction needs ScreenCaptureKit (a future step). Toggle from the menu bar icon.
- Desktop widget now has three styles: turntable, record sleeve (record slides out), and aura.

- Lock screen "Mist" lyric style (Settings > Lyrics): sharp cover under a Metal-shader mist; a wipe of fog that comes and goes by itself on the schedule measured in the reference (it does not follow the music); huge words that wait high up and far away, fly straight down to full size on a measured curve, creep closer while held, and drop out of the bottom as the next word arrives, with a gentle camera following the word in front. Settings: Mist effect on/off, Fog, Camera, Font weight, Show the card. Settings > Lock screen: "Keep the display on while locked". Code in `Sources/LockMist.swift`; the numbers match the test page `mist-test.html`. Big Words is unchanged.

## Lock screen implementation notes
- The lock overlay, record/cover/lyrics transitions, album-art backdrop and click-through player controls are implemented in `Sources/LockLyrics.swift` and `Sources/LockScreen.swift`. The overlay uses private SkyLight APIs to join the lock-screen space; Apple can change these APIs at any time, so this is experimental and is not a supported macOS integration. Test on the target Mac before relying on it.
- The Settings window has dedicated Lock Screen, Desktop and Lyrics panes. The lock screen includes stage selection, record size, card appearance, title/next-line visibility, controls, dimming, and the keep-awake option. Lyrics offers 14 selectable looks: Constellation, Big Words, Lens, Terminal, Aura, Mist, plus eight shader-driven word looks (Chrome, Flythrough, Tunnel, Spiral, Globe, Zoom, Waveform and Collage). The video-referenced looks now use playhead-driven Flythrough stacks, a curved Tunnel word ring, a rotating Globe mapping, Constellation chord links, and an animated album-art backdrop with motion, blur and ripple controls.
- Spindle is an independent SwiftUI implementation with similar user-facing concepts; it does not contain Needle's source code or proprietary assets.

## Next steps
- Set your real email in the weather User-Agent (Weather.swift).
- Click-through: make the panel ignore mouse events outside the pill.
- Distribute outside the Mac App Store (Developer ID + notarization).

## Build a .dmg without Xcode (needs a Mac, or GitHub's free macOS runner)
- On a Mac with Xcode command line tools: `./scripts/package.sh` creates `build/Spindle.dmg`.
- On GitHub: every push to `main` runs Actions > "Build Spindle dmg". Download the `Spindle-dmg`
  artifact on success. On failure the compiler errors appear as annotations on the run and the full
  log is uploaded as `Spindle-build-log`.
- The app is ad-hoc signed, not notarized. After downloading, right-click > Open, or run `xattr -cr /Applications/Spindle.app`.

## Browser extension (Safari, Chrome, Brave, Edge, Firefox)
The island reads Spotify and Music directly. For anything playing in a browser tab (YouTube, Spotify Web,
SoundCloud, JioSaavn, any site with a player) install the extension in `Extension/`. It reports the title, artist,
cover and position once a second to Spindle on `127.0.0.1:38917` (this Mac only) and the island's play, pause,
next and previous buttons click inside the tab. The Settings > Now Playing page shows whether it is connected.

- **Chrome, Brave, Edge:** open `chrome://extensions`, turn on Developer mode, Load unpacked, choose the `Extension` folder
  (Settings > Now Playing > Show in Finder opens the copy inside the app).
- **Ready-made downloads:** the "Build browser extensions" workflow publishes `Spindle-Chrome-Extension.zip` and
  `Spindle-Safari-Extension.zip` to the latest-build release.
- **Safari:** Safari only loads extensions that sit inside an app. Open the app from `Spindle-Safari-Extension.zip` once (or build it yourself with `./scripts/safari-extension.sh` on a Mac with Xcode).
  Then, in Safari: Settings > Advanced > Show features for web developers; Develop > Allow Unsigned Extensions;
  Settings > Extensions > tick Spindle Bridge and choose Always Allow on Every Website. Unsigned extensions
  have to be allowed again each time Safari restarts, unless you sign the extension with your own developer ID.
