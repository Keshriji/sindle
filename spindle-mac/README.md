# Spindle for macOS

Stage 1 source for a native, independently implemented SwiftUI/AppKit player inspired by Needle. Requires macOS 14+ and the Xcode command-line tools. The source has not been compiled or tested on a Mac yet.

```sh
./build-app.sh
open release/Spindle.app
```

Start a track in Apple Music or Spotify, then allow the Automation prompt. Hover over the top-center island to expand it. Use the record icon in the menu bar to open the turntable window or toggle the island. If macOS denies access, check System Settings → Privacy & Security → Automation. The current build displays Spotify album art; Apple Music uses placeholder art.

## Stages

1. Native island, system placement, now-playing metadata, transport controls, menu bar, and turntable window (source included).
2. Apple Music artwork, playback progress, synced lyrics with a licensed or user-supplied source, and desktop layouts.
3. Preferences, native events instead of polling where possible, accessibility, multi-display testing, and packaging/signing. Evaluate supported lock-screen surfaces separately; no private API or system authentication bypass is planned.

This is not a pixel-identical production build. No Needle application binaries or proprietary source are included.

## Stage 2 verification

Notch transitions now animate and respect Reduce Motion. **Open Synced Lyrics…** imports a local LRC file for the currently playing track. It uses player position to show the current and next lines and stops showing those lyrics when the track changes. This is line-by-line timing, not word-by-word. Actual lock-screen integration is not included.

Run the parser checks on a machine with Swift installed:

```sh
swiftc Sources/Spindle/LRC.swift Tests/main.swift -o /tmp/spindle-lrc-test
/tmp/spindle-lrc-test
```

On a Mac, run `./build-app.sh`, open the app, and test against Needle on the same display:

1. Hover in and out slowly and rapidly. Check that the panel stays centered, doesn't flicker, and collapses when you leave. Repeat with Reduce Motion and an external display.
2. Play a track in Music and then Spotify. Check play/pause and track skips, including with Automation denied and then enabled.
3. Start any test track, seek to the beginning, and import `Fixtures/demo.lrc`. Check the line changes at 3, 8, 14, and 20 seconds; seek backward, pause, and switch tracks. The fixture is for timing only and doesn't match real song lyrics.
4. Lock and unlock the Mac. Record what Needle shows on the actual lock screen; Spindle is expected not to appear there yet.
