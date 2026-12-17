# Spiral (lock-screen lyric style 9)

Pick it in Settings > Lyrics > Style > **Spiral**. It fills the lock screen. Words travel on a 3D ring: the word being
sung is huge at the bottom, bent along the ring with a little thickness; the words still to come curl away round a smaller
ring, smaller and fainter, each turned to follow the circle; the word just sung flies past you with a motion blur.

| File | Job |
|---|---|
| `SpiralOrbitEngine.swift` | Geometry only: outer and inner ring, a word's side (even left, odd right), angle (45 degrees per rank), radius. |
| `DynamicTextScaler.swift` | Size by angle (about 1.0 / 0.6 / 0.45 / 0.26), brightness by rank, depth blur, thickness, long-word cap. |
| `WordPerspectiveEngine.swift` | One word's complete pose, and the motion smear between two poses. Stateless. |
| `OrbitalMotionAnimator.swift` | One damped spring carries the whole orbit (elastic settle); its speed drives the motion blur. Seeks snap. |
| `LyricsTimelineEngine.swift` (in `Sources/Chrome/`) | Shared with Chrome: words, playhead (seek, pause, resume, track change), "which word now". |
| `DepthBlurShader.swift` | Metal: bends each word round the ring, directional motion blur, mip depth blur, thickness, glow, rings. |
| `OrbitalWordRenderer.swift` | Rounded-heavy word textures (cached), pipelines, drawing. |
| `LyricsDisplayFrame.swift` | The thin glowing display outline with corner highlights. |
| `SpiralLyricsView.swift` | The stage controller (60 Hz timer, pauses when hidden) and the SwiftUI view. The background is the app's own (Settings > Lyrics > Background; Classic is the same smoky backdrop as the other styles). |

Settings: motion blur strength, display frame on/off.

## Timing
Same source as Chrome: the player's own position (`lockLivePos`). Word tags (`<mm:ss.xx>word`) are used when present;
LRCLIB normally gives line times only, so words get an estimated share of their line. Lyrics are never hardcoded.

## Status
Written without a Swift or Metal compiler available, so it has not been built or run. If the shader fails to compile,
the console prints "Spindle Spiral: the shader did not compile" with the reason.
