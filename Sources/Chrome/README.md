# Chrome (lock-screen lyric style 8)

Pick it in Settings > Lyrics > Style > **Chrome**. It fills the lock screen like Lens, Mist and Web.

| File | Job |
|---|---|
| `LyricsTimelineEngine.swift` | Words with start/end/emphasis/trigger, the playhead (seek, pause, resume, jitter), and the "which word now" search. No drawing. |
| `LyricsLayoutEngine.swift` | The three places (before / being sung / next) and a word's size, height, opacity and dimness at any point between them. |
| `WordTransitionAnimator.swift` | One damped spring moves every word between the places (overshoot, echo trails), plus per-letter landing wobble, idle drift and shivers. |
| `ChromeReflectionAnimator.swift` | Moving light, sweeps (0.7 to 1.4 s) and rare four-point glints. Never moves a word. |
| `ChromeGlyphField.swift` | Per-word texture: signed distance, inflate radius, pillow, halo. Built once on a background queue. |
| `ChromeMaterialShader.swift` | The Metal shader: bevel normal, mirror reflection into a procedural studio, extrusion, bloom, glints. |
| `ChromeWordRenderer.swift` | Pipelines, texture cache (12 words, released under memory pressure), one quad per letter. |
| `ChromeLyricsView.swift` | SwiftUI view, the stage controller that calls everything once per frame, the Metal layer view, the dark backdrop. |

## Timing
Playback position comes from the player (`lockLivePos`), like every other style. If the lyric text carries word tags
(`<mm:ss.xx>word`) they are used as given. LRCLIB normally gives line times only; then each word gets a share of its line
weighted by syllables and trailing pauses (`ChromeWordSource`). That is an estimate: real word timing needs a source that
provides it.

## Tuning
- Look: `Tools/chrome_look_prototype.py` is a numpy copy of the shader. Run
  `python3 Tools/chrome_look_prototype.py Hypnotised out.png` (needs numpy, scipy, Pillow), change a number, compare,
  then make the same change in `ChromeMaterialShader.swift`.
- Feel: `WordTransitionAnimator` (`omega`, `zeta`, `popGain`, `leadTime`), `LyricsLayoutEngine` (sizes and heights),
  `ChromeReflectionAnimator` (`sweepMin`, `sweepMax`). Settings has Letter shake, Shine, Glints and Letterforms.
- Letterforms: SF Rounded Black by default, Cooper Black if installed and chosen, then Arial Rounded.
