import SwiftUI
import AppKit
import ServiceManagement
import AVFoundation

/// Every option, saved on this Mac.
final class SettingsStore: ObservableObject {
    static let shared = SettingsStore()
    private static func flag(_ k: String, _ d: Bool) -> Bool { UserDefaults.standard.object(forKey: "s." + k) as? Bool ?? d }
    private static func num(_ k: String, _ d: Double) -> Double { UserDefaults.standard.object(forKey: "s." + k) as? Double ?? d }
    private static func int(_ k: String, _ d: Int) -> Int { UserDefaults.standard.object(forKey: "s." + k) as? Int ?? d }
    private func put(_ k: String, _ v: Any) { UserDefaults.standard.set(v, forKey: "s." + k) }

    // Show / hide
    @Published var islandOn: Bool       { didSet { put("islandOn", islandOn) } }
    @Published var toastsOn: Bool       { didSet { put("toastsOn", toastsOn) } }
    @Published var edgeSlidersOn: Bool  { didSet { put("edgeSlidersOn", edgeSlidersOn) } }
    @Published var widgetOn: Bool       { didSet { put("widgetOn", widgetOn) } }
    @Published var desktopLyricsOn: Bool { didSet { put("desktopLyricsOn", desktopLyricsOn) } }
    @Published var glowOn: Bool         { didSet { put("glowOn", glowOn) } }
    @Published var lockLyricsOn: Bool   { didSet { put("lockLyricsOn", lockLyricsOn) } }
    // Island
    @Published var floatingIsland: Bool { didSet { put("floatingIsland", floatingIsland) } }
    @Published var openOnClick: Bool    { didSet { put("openOnClickV2", openOnClick) } }
    @Published var hideWhenIdle: Bool   { didSet { put("hideWhenIdle", hideWhenIdle) } }
    @Published var glassStyle: Bool     { didSet { put("glassStyle", glassStyle) } }
    @Published var islandScale: Double  { didSet { put("islandScale", islandScale) } }
    @Published var animSpeed: Double    { didSet { put("animSpeed", animSpeed) } }
    // Lyrics / lock / desktop
    @Published var lyricStyle: Int      { didSet { put("lyricStyle", lyricStyle) } }
    @Published var starsOn: Bool        { didSet { put("starsOn", starsOn) } }
    @Published var lockRecordOn: Bool   { didSet { put("lockRecordOn", lockRecordOn) } }
    @Published var widgetStyle: Int     { didSet { put("widgetStyle", widgetStyle) } }
    // Needle-parity extras
    @Published var bigIsland: Bool      { didSet { put("bigIsland", bigIsland) } }
    @Published var turntable: Bool      { didSet { put("turntable", turntable) } }
    @Published var clockFont: Int       { didSet { put("clockFont", clockFont) } }
    @Published var screenKeeper: Bool   { didSet { put("screenKeeper", screenKeeper) } }
    // Key sounds
    @Published var keySoundsOn: Bool    { didSet { put("keySoundsOn", keySoundsOn) } }
    @Published var keySoundSet: Int     { didSet { put("keySoundSet", keySoundSet) } }
    @Published var keySoundVolume: Double { didSet { put("keySoundVolume", keySoundVolume) } }
    // Equalizer, glass, lock screen, lyrics look
    @Published var eqOn: Bool           { didSet { put("eqOn", eqOn) } }
    @Published var eqBars: Int          { didSet { put("eqBars", eqBars) } }
    @Published var eqStyle: Int         { didSet { put("eqStyle", eqStyle) } }              // 0 smooth bars, 1 pixel bars
    @Published var petChoice: Int       { didSet { put("petChoice", petChoice) } }          // 0 cat, 1 brown bear, 2 panda, 3 polar bear, 4 all three
    @Published var gokuWarmup: Bool     { didSet { put("gokuWarmup", gokuWarmup) } }        // Goku warms up while no music plays
    @Published var catOn: Bool          { didSet { put("catOn", catOn) } }                  // pixel cat when nothing is playing
    @Published var eqColorMode: Int     { didSet { put("eqColorMode", eqColorMode) } }       // 0 white, 1 rainbow
    @Published var eqSensitivity: Double { didSet { put("eqSensitivity", eqSensitivity) } }
    @Published var glassMaterial: Int   { didSet { put("glassMaterial", glassMaterial) } }
    @Published var glassTint: Double    { didSet { put("glassTint", glassTint) } }
    @Published var glassLiquid: Bool    { didSet { put("glassLiquid", glassLiquid) } }        // island glass: the Metal wallpaper refraction (Sources/IslandGlass.swift)
    @Published var glassFade: Bool      { didSet { put("glassFade", glassFade) } }            // island glass: black at the notch, clearing downwards
    @Published var keepOpen: Bool       { didSet { put("keepOpen", keepOpen) } }
    @Published var hapticsOn: Bool      { didSet { put("hapticsOn", hapticsOn) } }
    @Published var lockStage: Int       { didSet { put("lockStage", lockStage) } }           // 0 record, 1 cover, 2 lyrics
    @Published var lockDim: Double      { didSet { put("lockDim", lockDim) } }
    @Published var lockRecordSize: Double { didSet { put("lockRecordSize", lockRecordSize) } }
    @Published var lockTitleOn: Bool    { didSet { put("lockTitleOn", lockTitleOn) } }
    @Published var lockNextLineOn: Bool { didSet { put("lockNextLineOn", lockNextLineOn) } }
    @Published var constellationBehind: Bool { didSet { put("constellationBehind", constellationBehind) } }
    @Published var lockClockOn: Bool    { didSet { put("lockClockOn", lockClockOn) } }          // the liquid-glass clock widget beside the lyrics
    @Published var lockControlsOn: Bool { didSet { put("lockControlsOn", lockControlsOn) } }
    @Published var lockSoundsOn: Bool   { didSet { put("lockSoundsOn", lockSoundsOn) } }
    @Published var lockCardOnMist: Bool { didSet { put("lockCardOnMist", lockCardOnMist) } }   // card over the Mist style
    @Published var mistFog: Double      { didSet { put("mistFog", mistFog) } }                // how much fog the Mist style shows
    @Published var mistCamera: Double   { didSet { put("mistCameraV2", mistCamera) } }              // how strongly the Mist camera follows the words
    @Published var mistWeight: Double   { didSet { put("mistWeight", mistWeight) } }              // Mist word weight, AppKit scale (0.56 heavy, 0.62 black)
    @Published var lockCardOnLens: Bool { didSet { put("lockCardOnLens", lockCardOnLens) } }      // card over the Lens style
    @Published var lensFog: Double      { didSet { put("lensFog", lensFog) } }                    // how much fog the Lens style shows
    @Published var lensWeight: Double   { didSet { put("lensWeight", lensWeight) } }              // Lens word weight, AppKit scale
    @Published var lensShake: Double    { didSet { put("lensShake", lensShake) } }                // Lens text shake: how hard a new word wobbles as it lands (1 = measured)
    @Published var lockCardOnWeb: Bool  { didSet { put("lockCardOnWeb", lockCardOnWeb) } }       // card over the Web style
    @Published var webFlow: Double      { didSet { put("webFlow", webFlow) } }                    // how fast the Web backdrop's colour drifts (1 = slow, as in the preview)
    @Published var lockGlass: Int       { didSet { put("lockGlass", lockGlass) } }           // 0 liquid, 1 clear, 2 off
    @Published var lensBend: Double     { didSet { put("lensBend", lensBend) } }             // how much the lens bends the lines beside it
    @Published var chromeShake: Double   { didSet { put("chromeShake", chromeShake) } }         // Chrome: letter shake as words land (1 = the reference)
    @Published var chromeShine: Double   { didSet { put("chromeShine", chromeShine) } }         // Chrome: strength of the highlights
    @Published var chromeSparkles: Double { didSet { put("chromeSparkles", chromeSparkles) } }  // Chrome: how often glints appear (0 = never)
    @Published var chromeFace: Int       { didSet { put("chromeFace", chromeFace) } }           // Chrome: 0 rounded heavy, 1 Cooper Black if installed
    // Fly Through 2
    @Published var flyBlur: Double       { didSet { put("flyBlur", flyBlur) } }                 // Fly Through 2: motion blur strength
    @Published var flyGlow: Double       { didSet { put("flyGlow", flyGlow) } }                 // Fly Through 2: glow strength
    @Published var flyWeight: Double     { didSet { put("flyWeight", flyWeight) } }             // Fly Through 2: word weight, AppKit scale
    @Published var flyCamera: Double     { didSet { put("flyCamera", flyCamera) } }             // Fly Through 2: how far the camera pushes into the front word
    @Published var flyParticles: Bool    { didSet { put("flyParticles", flyParticles) } }      // Fly Through 2: dust and star streaks
    @Published var flyTint: Bool         { didSet { put("flyTint", flyTint) } }                 // Fly Through 2: tint words with the cover colour
    @Published var flyFrame: Bool        { didSet { put("flyFrame", flyFrame) } }               // Fly Through 2: thin lit frame round the screen
    @Published var flyClock: Bool        { didSet { put("flyClock", flyClock) } }               // Fly Through 2: date, clock and track at the top
    @Published var spiralFrame: Bool     { didSet { put("spiralFrame", spiralFrame) } }         // Spiral: the display outline with the notch
    @Published var spiralBlur: Double    { didSet { put("spiralBlur", spiralBlur) } }           // Spiral: motion blur on moving words (0 = none)
    // Plunge
    @Published var wellBlur: Double      { didSet { put("wellBlur", wellBlur) } }               // Plunge: motion and zoom blur (0 = none)
    @Published var wellCamera: Double    { didSet { put("wellCamera", wellCamera) } }           // Plunge: camera punch-in, pull-back and drift (0 = none)
    @Published var wellFace: Int         { didSet { put("wellFace", wellFace) } }               // Plunge: 0 system bold, 1 rounded heavy
    // Globe
    @Published var globeSize: Double     { didSet { put("globeSize", globeSize) } }             // Globe: sphere radius as a share of the screen height
    @Published var globeOutline: Bool    { didSet { put("globeOutline", globeOutline) } }       // Globe: the thin lit glass edge
    @Published var globeAlbumColour: Bool { didSet { put("globeAlbumColour", globeAlbumColour) } } // Globe: colours from the album cover
    @Published var lyricBgStyle: Int    { didSet { put("lyricBgStyle", lyricBgStyle) } }       // 0 classic (each style's own backdrop), 1 fluid, 2 direct (the cover, untouched)
    @Published var fluidBlur: Double    { didSet { put("fluidBlur", fluidBlur) } }             // fluid background: how soft the cover's own colour is, 0 sharp to 1 fully blurred
    @Published var lyricBackground: Int { didSet { put("lyricBackground", lyricBackground) } } // 0 dark, 1 album blur
    @Published var lyricScatter: Double { didSet { put("lyricScatter", lyricScatter) } }
    @Published var lyricOffset: Double  { didSet { put("lyricOffset", lyricOffset) } }       // seconds the lyrics run early
    @Published var lyricColorMode: Int  { didSet { put("lyricColorMode", lyricColorMode) } }   // 0 white, 1 album, 2 custom
    // The word styles' backdrop: the cover behind Chrome, Flythrough, Tunnel, Spiral, Globe, Waveform and Collage
    @Published var backdropBlur: Double   { didSet { put("backdropBlur", backdropBlur) } }     // how far the cover blurs
    @Published var backdropMotion: Double { didSet { put("backdropMotion", backdropMotion) } } // how far its slow drift smears
    @Published var backdropRipple: Double { didSet { put("backdropRipple", backdropRipple) } } // how strong the slow ripples are
    @Published var lyricR: Double       { didSet { put("lyricR", lyricR) } }
    @Published var lyricG: Double       { didSet { put("lyricG", lyricG) } }
    @Published var lyricB: Double       { didSet { put("lyricB", lyricB) } }
    // Beat Glow
    @Published var glowOnlyWhilePlaying: Bool { didSet { put("glowOnlyWhilePlaying", glowOnlyWhilePlaying) } }
    @Published var glowColorMode: Int   { didSet { put("glowColorMode", glowColorMode) } }   // 0 album, 1 custom, 2 rainbow
    @Published var glowR: Double        { didSet { put("glowR", glowR) } }
    @Published var glowG: Double        { didSet { put("glowG", glowG) } }
    @Published var glowB: Double        { didSet { put("glowB", glowB) } }
    @Published var glowStyle: Int       { didSet { put("glowStyle", glowStyle) } }           // 0 rim, 1 edges, 2 corners, 3 sides, 4 sweep
    @Published var glowMotion: Int      { didSet { put("glowMotion", glowMotion) } }         // 0 to the beat, 1 steady
    @Published var glowOnLock: Bool     { didSet { put("glowOnLock", glowOnLock) } }
    @Published var glowIntensity: Double { didSet { put("glowIntensity", glowIntensity) } }
    @Published var glowThickness: Double { didSet { put("glowThickness", glowThickness) } }
    @Published var glowBlur: Double     { didSet { put("glowBlur", glowBlur) } }
    @Published var glowBPM: Double      { didSet { put("glowBPM", glowBPM) } }
    // Other
    @Published var faceLockOn: Bool     { didSet { put("faceLockOn", faceLockOn) } }
    @Published var fahrenheit: Bool     { didSet { put("fahrenheit", fahrenheit) } }
    @Published var showMenuIcon: Bool   { didSet { put("showMenuIcon", showMenuIcon) } }
    @Published var browsersOn: Bool     { didSet { put("browsersOn", browsersOn) } }
    @Published var toastHeadphones: Bool { didSet { put("toastHeadphones", toastHeadphones) } }
    @Published var toastCharging: Bool  { didSet { put("toastCharging", toastCharging) } }
    @Published var toastFocus: Bool     { didSet { put("toastFocus", toastFocus) } }
    @Published var toastVolume: Bool    { didSet { put("toastVolume", toastVolume) } }
    /// Lock and unlock clicks, each on its own (they used to be one switch).
    @Published var lockSoundLock: Bool   { didSet { put("lockSoundLock", lockSoundLock) } }
    @Published var lockSoundUnlock: Bool { didSet { put("lockSoundUnlock", lockSoundUnlock) } }
    /// The heart under the island's player ("Left button": Heart or Disabled).
    @Published var islandHeartOn: Bool   { didSet { put("islandHeartOn", islandHeartOn) } }
    /// Which earbuds the island shows: 0 AirPods Pro, 1 AirPods.
    @Published var headphoneIcon: Int    { didSet { put("headphoneIcon", headphoneIcon) } }
    /// The "2 DAYS TRIAL LEFT" note in the notch, and how long it stays (seconds).
    @Published var trialNoticeOn: Bool  { didSet { put("trialNoticeOn", trialNoticeOn) } }
    @Published var trialNoticeSeconds: Double { didSet { put("trialNoticeSeconds", trialNoticeSeconds) } }
    /// Dashboard icons the user has switched off (by name).
    @Published var railHidden: [String] { didSet { UserDefaults.standard.set(railHidden, forKey: "s.railHidden") } }
    @Published var launchAtLogin: Bool  {
        didSet { if launchAtLogin { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() } }
    }

    private init() {
        islandOn = Self.flag("islandOn", true); toastsOn = Self.flag("toastsOn", true)
        edgeSlidersOn = Self.flag("edgeSlidersOn", true); widgetOn = Self.flag("widgetOn", true)
        desktopLyricsOn = Self.flag("desktopLyricsOn", false); glowOn = Self.flag("glowOn", true)
        lockLyricsOn = Self.flag("lockLyricsOn", true)
        floatingIsland = Self.flag("floatingIsland", false); openOnClick = Self.flag("openOnClickV2", false)
        hideWhenIdle = Self.flag("hideWhenIdle", false); glassStyle = Self.flag("glassStyle", true)
        islandScale = Self.num("islandScale", 1); animSpeed = Self.num("animSpeed", 1)
        lyricStyle = Self.int("lyricStyle", 0)
        starsOn = Self.flag("starsOn", true); lockRecordOn = Self.flag("lockRecordOn", true)
        widgetStyle = Self.int("widgetStyle", 0)
        bigIsland = Self.flag("bigIsland", false); turntable = Self.flag("turntable", true)
        clockFont = Self.int("clockFont", 0); screenKeeper = Self.flag("screenKeeper", false)
        keySoundsOn = Self.flag("keySoundsOn", false); keySoundSet = Self.int("keySoundSet", 0)
        keySoundVolume = Self.num("keySoundVolume", 0.5)
        glowOnlyWhilePlaying = Self.flag("glowOnlyWhilePlaying", true); glowColorMode = Self.int("glowColorMode", 0)
        glowR = Self.num("glowR", 1); glowG = Self.num("glowG", 0.4); glowB = Self.num("glowB", 0.3)
        glowStyle = Self.int("glowStyle", 0); glowMotion = Self.int("glowMotion", 0); glowOnLock = Self.flag("glowOnLock", true); glowIntensity = Self.num("glowIntensity", 1)
        glowThickness = Self.num("glowThickness", 6); glowBlur = Self.num("glowBlur", 12)
        
        glowBPM = Self.num("glowBPM", 100)
        eqOn = Self.flag("eqOn", true); eqBars = Self.int("eqBars", 5); eqStyle = Self.int("eqStyle", 0); catOn = Self.flag("catOn", true); gokuWarmup = Self.flag("gokuWarmup", true); petChoice = Self.int("petChoice", 0); eqColorMode = Self.int("eqColorMode", 0)
        eqSensitivity = Self.num("eqSensitivity", 1); glassMaterial = Self.int("glassMaterial", 0)
        glassTint = Self.num("glassTint", 0.3); glassLiquid = Self.flag("glassLiquid", true); glassFade = Self.flag("glassFade", true)
        keepOpen = Self.flag("keepOpen", false); hapticsOn = Self.flag("hapticsOn", true)
        lockStage = Self.int("lockStage", 2); lockDim = Self.num("lockDim", 0.6); lockRecordSize = Self.num("lockRecordSize", 160)
        lockTitleOn = Self.flag("lockTitleOn", true); lockNextLineOn = Self.flag("lockNextLineOn", true); constellationBehind = Self.flag("constellationBehind", false)
        lockControlsOn = Self.flag("lockControlsOn", true); lockClockOn = Self.flag("lockClockOn", true); lockSoundsOn = Self.flag("lockSoundsOn", true)
        lockCardOnMist = Self.flag("lockCardOnMist", false); mistFog = Self.num("mistFog", 0.5)
        mistCamera = Self.num("mistCameraV2", 0.5); mistWeight = Self.num("mistWeight", 0.59)
        lockCardOnLens = Self.flag("lockCardOnLens", false); lensFog = Self.num("lensFog", 0.7); lensWeight = Self.num("lensWeight", 0.6); lensShake = Self.num("lensShake", 1.0)
        lockCardOnWeb = Self.flag("lockCardOnWeb", false); webFlow = Self.num("webFlow", 1.0)
        lockGlass = Self.int("lockGlass", 0); lensBend = Self.num("lensBend", 0.5)
        chromeShake = Self.num("chromeShake", 1.0); chromeShine = Self.num("chromeShine", 1.0)
        chromeSparkles = Self.num("chromeSparkles", 1.0); chromeFace = Self.int("chromeFace", 0)
        flyBlur = Self.num("flyBlur", 1.0); flyGlow = Self.num("flyGlow", 1.0); flyWeight = Self.num("flyWeight", 0.58)
        flyCamera = Self.num("flyCamera", 1.0)
        flyParticles = Self.flag("flyParticles", false); flyTint = Self.flag("flyTint", false)
        flyFrame = Self.flag("flyFrame", true); flyClock = Self.flag("flyClock", true)
        spiralFrame = Self.flag("spiralFrame", true); spiralBlur = Self.num("spiralBlur", 1.0)
        wellBlur = Self.num("wellBlur", 1.0); wellCamera = Self.num("wellCamera", 1.0); wellFace = Self.int("wellFace", 0)
        globeSize = Self.num("globeSize", 0.44); globeOutline = Self.flag("globeOutline", true); globeAlbumColour = Self.flag("globeAlbumColour", true)
        lyricBackground = Self.int("lyricBackground", 1)
        lyricBgStyle = Self.int("lyricBgStyle", 1); fluidBlur = Self.num("fluidBlur", 0.2)
        lyricOffset = Self.num("lyricOffset", 0.35); lyricScatter = Self.num("lyricScatter", 0.3)
        lyricColorMode = Self.int("lyricColorMode", 1)
        backdropBlur = Self.num("backdropBlur", 0.55)
        backdropMotion = Self.num("backdropMotion", 0.6)
        backdropRipple = Self.num("backdropRipple", 0.7)
        lyricR = Self.num("lyricR", 1); lyricG = Self.num("lyricG", 1); lyricB = Self.num("lyricB", 1)
        faceLockOn = Self.flag("faceLockOn", false); fahrenheit = Self.flag("fahrenheit", false)
        showMenuIcon = Self.flag("showMenuIcon", true); browsersOn = Self.flag("browsersOn", true)
        lockSoundLock = Self.flag("lockSoundLock", Self.flag("lockSoundsOn", true)); lockSoundUnlock = Self.flag("lockSoundUnlock", Self.flag("lockSoundsOn", true))
        islandHeartOn = Self.flag("islandHeartOn", true); headphoneIcon = Int(Self.num("headphoneIcon", 0))
        trialNoticeOn = Self.flag("trialNoticeOn", true); trialNoticeSeconds = Self.num("trialNoticeSeconds", 5)
        toastHeadphones = Self.flag("toastHeadphones", true); toastCharging = Self.flag("toastCharging", true)
        toastFocus = Self.flag("toastFocus", true); toastVolume = Self.flag("toastVolume", true)
        railHidden = UserDefaults.standard.stringArray(forKey: "s.railHidden") ?? []
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    func railOn(_ key: String) -> Bool { !railHidden.contains(key) }
    func setRail(_ key: String, _ on: Bool) {
        if on { railHidden.removeAll { $0 == key } } else if !railHidden.contains(key) { railHidden.append(key) }
    }

    func temp(_ c: Int) -> Int { fahrenheit ? Int((Double(c) * 9 / 5 + 32).rounded()) : c }

    func resetGlow() {
        glowOnlyWhilePlaying = true; glowColorMode = 0; glowR = 1; glowG = 0.4; glowB = 0.3; glowStyle = 0; glowMotion = 0
        glowIntensity = 1; glowThickness = 6; glowBlur = 12; glowBPM = 100
    }
}
