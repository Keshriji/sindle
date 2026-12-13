# Well (lock-screen lyric style 10)

Pick it in Settings > Lyrics > Style > **Well**. It fills the lock screen. One big bold white word at a time in the exact
centre. It draws only the words, on a transparent layer, so the background is whatever you chose in Settings > Lyrics >
Background (no frame, notch, date or clock).

What the reference does, measured frame by frame (about 24 fps in the video):
- **Coming in:** the new word is tiny (about 0.14x) in the middle of the old one, holds for an instant, then grows to full
  size with a fast ease-out in about 0.4 s, with a small overshoot and a short faint ghost behind it.
- **Held:** a slow push-in, about +10 percent in the first second.
- **Going out:** the camera flies through the old word: 1x to about 3x in 0.24 s, accelerating, with heavy zoom and
  horizontal blur, fading in the second half.
- **Other changes:** a sideways slide under directional blur ("still" smears into bars), a clean fade, a ghosted
  double image, and a dramatic reveal after a pause. A word that follows a very narrow one ("I") starts above it as a
  small secondary word.
- **Font:** the reference letters have flat terminals, so the default is the system bold (SF Pro). Rounded heavy is a
  setting.

| File | Job |
|---|---|
| `LyricsWordModel.swift` | One word's timing and how it comes in and goes out. Data only. |
| `LyricsTransitionCoordinator.swift` | Picks the transition for each change (from the lyrics only, so a seek gets the same one). |
| `WordScaleAnimator.swift` | Size over a word's life: entry, push-in, exit. Fitted to the reference. |
| `WordPositionAnimator.swift` | Sideways slide, the lift of a word that follows a narrow one, the tiny rotation. |
| `TypographyCameraController.swift` | Punch-in, pull-back, slow push, micro drift of the whole composition. |
| `GhostWordTransition.swift` | The short-lived duplicates. They fade in a third of a second and are never kept. |
| `SecondaryWordRenderer.swift` | The small second word (explicit secondary text from a lyric item). |
| `DirectionalMotionBlur.swift` | Blur measured from how the word actually moved over a short exposure. |
| `ZoomBlurEffect.swift` | The zoom blur, and the Metal shader (16 samples along the word's real path). |
| `TypographyTransformEngine.swift` | Turns "time and current word" into layers. No state: pause freezes it, a seek lands at once. |
| `KineticWordRenderer.swift` | Core Text word textures (cached), pipeline, drawing to a transparent layer. |
| `KineticSingleWordLyricsView.swift` | The stage controller (60 Hz timer, pauses when hidden) and the SwiftUI view. |
| `LyricsTimelineEngine.swift` (in `Sources/Chrome/`) | Shared: words, playhead, "which word now". |

Settings: Motion blur, Camera, Letterforms.

## Timing
Playback position comes from the player (`lockLivePos`). Word tags (`<mm:ss.xx>word`) are used as given; LRCLIB
normally gives line times only, so words get an estimated share of their line.

## Status
Written without a Swift or Metal compiler available, so it has not been built or run. `Tools/well_look_prototype.py` is a
numpy mirror of the same formulas that was used to check the timing against the video and draw preview frames.
