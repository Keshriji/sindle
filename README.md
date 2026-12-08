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

- Lock screen "Mist" lyric style (Settings > Lyrics): sharp cover under a Metal-shader mist that drifts and breathes, a wipe of fog on loud build-ups, huge words in a 3D scene that fly in from any side while a camera follows the word in front and the old word passes under it. Settings: Mist effect on/off, Fog, Camera, Font weight, Show the card. Code in `Sources/LockMist.swift`; the numbers match the test page `mist-test.html`. Big Words is unchanged.

## Not built
- Lock screen record and lyrics: needs private window-server APIs and breaks between macOS releases.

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

- Lens lock screen lyric style (Settings > Lyrics > Lens effect): the cover dim behind a soft round lens of fog, three words at a time (one before small above, the one being sung huge, the next small below). Each change smears into a vertical glass streak with a warm fringe; the last word of a line cracks and shatters. Settings: Lens effect on/off, Fog, Font weight, Show the card. Code in `Sources/LockLens.swift`; the numbers match `lens-preview.html`. The old "Lens" tile is now called "Focus".

- Constellation lock screen style now follows the Needle reference video: every word joins the one before it with a single line (warm while it grows), and most also get one spoke back to one of the first five words, so each 16-word network reads as a hub with spokes. The first network uses the layout traced from the video; later ones scatter points the same way. Stars twinkle with the word just under them; the ring glides to each new word with a long thin flare and a big glowing label. Code in `ConstellationGraph` in `Sources/LockEffects.swift`; the numbers match `constellation-preview.html`.

- Lens and Constellation were compared frame by frame against the reference videos and tightened: Lens has a clean muted round disc, a light wash and wavy line at the bottom, a barrel-shaped streak (the middle of a word stretches most), bigger brighter shatter pieces that stay near the word, and a measured text shake as each word lands (Settings > Lyrics > Lens effect > Text shake). Constellation has a flatter graph, fewer local spokes, bigger labels, the current word's label centred under the ring, and the previous label shrinking into its small one.

- Brand: the Spindle logo mark and wordmark from the brand sheet. `Sources/Brand.swift` holds the mark as a vector outline (`SpindleBrand`, `SpindleMark`, `SpindleWordmark`, `SpindleLockup`). The menu bar uses it as a template image (macOS tints it for light and dark menu bars). The app icon is `Resources/Spindle.icns` (1024 px master in `Resources/AppIcon-1024.png`), copied into the bundle by `scripts/package.sh` and named in `Info.plist` (`CFBundleIconFile`). The browser extension icons in `Extension/icons/` use the same icon. `Resources/SpindleMark-1024.png` is the full-colour mark on a transparent background for the website or release notes.

- Lens backdrop is now a Metal shader (`LensRenderer` in `Sources/LockLens.swift`, the same maths as `lens-preview.html`): a glass lens over the cover. Outside it the cover is sharp; inside it is refracted, smeared by a very wide frosted blur, tinted with the cover's own hue and shaded like thick glass, with a bright crescent along the upper rim. Words change in about 0.1 s with a tall, bright, barrel-shaped streak and land with a small tilt.

- Lens no longer draws the blurred circle: the backdrop is the cover, sharp, with a gentle vignette (the Fog setting is gone).
- Island glass (Settings > Island > Look > Glass) has a new "Fade from the notch" option, on by default: the pane is near-black where it joins the notch and clears downwards into frosted, slightly desaturated glass, with a bright rim along the bottom and right edges, as in the reference screenshot. `LiquidGlassBackground` takes `notchFade`; it is off for the floating island, which has no notch to blend into.

- Island liquid glass is now a Metal shader (`Sources/IslandGlass.swift`, tuned against the reference screenshot): near-black where the island joins the notch, clearing downwards into cool frosted glass; the wallpaper bends at the rim; a bright rim along the lower and right edges with a soft glow inside it and a slow shimmer. It looks through to the desktop wallpaper (read from the file, no screen-recording permission); windows under the island are not seen through it. Settings > Island > Look > Glass > "Liquid refraction" turns it off (the layered `LiquidGlassBackground` is used instead, and for the Solid frost).

- Island: the open card is compact (a little wider than the notch, 130 pt tall) so it covers little of the menu bar; its top corners flare out into the notch (`NotchShape`); it has a like heart (browser: YouTube / YouTube Music / Spotify web via the extension, which needs reloading as version 1.1; Music app: loved).
- Island glass is genuinely see-through at the bottom (crystal clear): black from the notch fading to clear glass with a bright rim, an inner second edge and a drifting highlight. Frost: Light = crystal clear, Medium = pale frost + light blur, Heavy = stronger; Darkness = how much black is left at the bottom. Falls back to the layered glass if Metal is unavailable.
