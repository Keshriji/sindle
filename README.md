# Spindle: a music island for the Mac notch

Spindle puts Spotify and Apple Music into the Mac's notch, onto your lock screen, and across your desktop:
a spinning record under seven clock faces, album-art and aura backgrounds, eighteen synced lyric styles,
twelve live wallpapers that move to the beat, and a glass settings app with search.

It is an original SwiftUI + AppKit + Metal implementation written for this repository. It recreates the
user-facing ideas of Needle (needlemac.com) — lock-screen stages, album backgrounds, desktop players and
settings — **without copying Needle's proprietary source code or assets**.

## Run it (needs a Mac, macOS 14+, Xcode 15+)
This is a Swift Package. Every Swift file lives in `Sources/` and `swift build` compiles all of them;
`Info.plist` and `AppIcon.icns` (generated from `Resources/AppIcon.png`) are bundled by `scripts/package.sh`.

1. `git clone https://github.com/Keshriji/sindle && cd sindle`
2. `./scripts/package.sh` builds `build/Spindle.app` and `build/Spindle.dmg`.
3. Open the DMG and drag Spindle into Applications. First launch: right-click > Open, or
   `xattr -cr /Applications/Spindle.app`.
4. Play a song in Spotify or Music. Approve the Automation prompt when macOS asks, and allow Audio Capture
   (Screen & System Audio Recording) so the equalizer, Beat Glow and live wallpapers can hear the beat.

To develop in Xcode: `xed .` on the package, or open it with File > Open > Package.swift.

## Features

### Lock Screen (`Settings > Lock Screen`)
- **Three click-through stages:** spinning **Record** → lifted **Cover** → **Lyrics**. Click the record to
  lift the cover, click the cover for lyrics, and click the card (or empty background on full-screen styles)
  to cycle back. Play, pause, skip and scrub work right on the locked display.
- **Seven clock faces:** Rounded, Classic, Light, Serif, Mono, Tall and Weekday — with glass figures
  ("see-through figures with lit edges"), size slider, date, 24-hour time and seconds, plus an option to draw
  over macOS's own lock clock.
- **Player card:** Liquid / Frosted / Dark material, **Opacity** slider from **No Card** (0% — just the song,
  bar and buttons floating on the art) to **Full Card** (100%), **Size** slider, optional record and record size,
  title/artist, and paused cover shrink-and-fade.
- **Album backgrounds:** System wallpaper, Album Blur, Sharp Cover, Aura (cover colours with film grain) and
  Black — with blur, saturation, screen darkening and beat-breathing controls.
- **Live preview:** the Preview toggle in Settings shows the lock stage immediately and keeps Settings above it
  so sliders update live. Press **Esc** to close. Optional keep-awake and lock/unlock click sounds.

### Lyrics (`Settings > Lyrics`)
- **18 selectable styles** from LRCLIB line/word timings:
  - Constellation, Big Words, Focus (sharp line beside cover), Terminal, Aura, Mist
  - Eight Metal shader word stages: Chrome, Flythrough, Tunnel, Spiral, Globe, Zoom, Waveform, Collage
  - Bloom (words over living artwork), Water (rippling reflection), Wave (current line bigger on the wave) and Lens (full-screen fog lens with glass-streak changes)
- **Per-style controls:** only the sliders for the active style appear (Mist fog / camera / weight / card;
  Focus blur; Lens fog / weight / text shake / card; Water ripple / flow; Wave amount; shader backdrop motion / blur / ripples).
- **Five backgrounds:** Black, Cover (each style's signature stage), White, Aura, or your Live Wallpaper scene.
- White, album-tinted, custom or per-word rainbow text, timing offset and desktop scatter.

### Desktop (`Settings > Desktop`)
- **Album widget:** Turntable, Record Sleeve or Aura, scalable, with optional caption, saved drag position and
  target display. Left-click plays/pauses; right-click switches style, opens Lock Preview or Settings.
- **Live Wallpaper:** 12 original animated scenes behind desktop icons on every Space — Kaleidoscope (cover
  mandala), Ink Bloom, Black Hole, Eclipse, Moon Sea, Rain, Vinyl, Snow Night, Koi Pond, Aurora, Waveform and
  Starfield — tinted by the cover, driven by system audio, with Reaction and Speed sliders.
- **Desktop Lyrics:** a draggable card or a full-screen click-through stage behind your windows.

### Island & Beat Glow
- **Island:** Classic (around the notch) or Floating (adjustable drop height), per-display picker, On Top mode,
  hover or click to open, Black or frosted Glass, big cover or record, haptics, and a configurable left button
  (Heart, Expand, Mirror or None).
- **Loved songs:** the Heart marks the current song Loved in Apple Music *and* saves it to Spindle's local
  listening diary (Spotify and browser tracks are kept in the diary).
- **Dashboard pages & moments:** Weather (MET Norway), Status (AirPods L/R/Case battery, Mac battery, Focus),
  Tray, Notes, Tasks, Alarm/Counter, Keycap WPM, Mini apps and Diary; volume/brightness/charging/Focus pop-ups.
- **Beat Glow:** Rim (with optional halo hugging the island/notch), Edges, Corners or Sides — reacting to real
  system audio at 30 fps, on the main display or every connected monitor, continuing over the lock screen.
- **Sound & Keys:** live island equalizer (3–8 bars), CoreAudio volume and private-DisplayServices brightness
  edge sliders, Office/Retro/Soft key click sounds, Face Unlock for private dashboard tabs, static wallpapers,
  launch at login, and automatic update checks against GitHub Releases.

## Platform notes & caveats
- **Lock-screen overlay:** implemented in `Sources/LockLyrics.swift` and `Sources/LockScreen.swift`. Drawing
  over macOS's locked display relies on private SkyLight (`SLS`/`CGS`) space behavior. Apple can change private
  windowing behavior in any macOS release, so treat locked-display drawing as experimental; the in-app Preview
  shows the exact same renderer without locking your Mac.
- **Brightness slider & automation:** brightness uses a private DisplayServices framework (hidden automatically
  if unavailable). Spotify/Music control and Apple Music "Loved" use AppleScript Automation.
- **Permissions:** Audio Capture uses macOS's system-audio permission for beat detection only; nothing is
  recorded or sent anywhere. Keycap and key sounds use Accessibility / Input Monitoring and count keys only.
- **Notarization:** unless Developer ID + notary credentials are provided in CI secrets, builds are signed with
  a stable self-signed identity (so permissions persist across builds) and need right-click > Open once.

## Build a .dmg (on a Mac, or GitHub's macOS runner)
- On a Mac with Xcode command line tools: `./scripts/package.sh` creates `build/Spindle.dmg`.
- On GitHub: every push runs Actions > "Build Spindle dmg". Branch runs upload the `Spindle-dmg` artifact;
  `main` also publishes `Spindle.dmg` to the `latest-build` release. On failure, compiler errors appear as
  annotations on the run and the full log is uploaded as `Spindle-build-log`.
- To regenerate the app icon after editing `scripts/make_icon.py`:
  `python3 -m pip install pillow && python3 scripts/make_icon.py`.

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

- Lens lock screen lyric style (Settings > Lyrics > Lens effect): the cover dim behind a soft round lens of fog, three words at a time (one before small above, the one being sung huge, the next small below). Each change smears into a vertical glass streak with a warm fringe; the last word of a line cracks and shatters. Settings: Lens effect on/off, Fog, Font weight, Show the card. Code in `Sources/LockLens.swift`; the numbers match `lens-preview.html`. The old "Lens" tile is now called "Focus".

- Constellation lock screen style now follows the Needle reference video: every word joins the one before it with a single line (warm while it grows), and most also get one spoke back to one of the first five words, so each 16-word network reads as a hub with spokes. The first network uses the layout traced from the video; later ones scatter points the same way. Stars twinkle with the word just under them; the ring glides to each new word with a long thin flare and a big glowing label. Code in `ConstellationGraph` in `Sources/LockEffects.swift`; the numbers match `constellation-preview.html`.

- Lens and Constellation were compared frame by frame against the reference videos and tightened: Lens has a clean muted round disc, a light wash and wavy line at the bottom, a barrel-shaped streak (the middle of a word stretches most), bigger brighter shatter pieces that stay near the word, and a measured text shake as each word lands (Settings > Lyrics > Lens effect > Text shake). Constellation has a flatter graph, fewer local spokes, bigger labels, the current word's label centred under the ring, and the previous label shrinking into its small one.
