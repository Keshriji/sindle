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
    @Published var eqColorMode: Int     { didSet { put("eqColorMode", eqColorMode) } }       // 0 white, 1 rainbow
    @Published var eqSensitivity: Double { didSet { put("eqSensitivity", eqSensitivity) } }
    @Published var glassMaterial: Int   { didSet { put("glassMaterial", glassMaterial) } }
    @Published var glassTint: Double    { didSet { put("glassTint", glassTint) } }
    @Published var keepOpen: Bool       { didSet { put("keepOpen", keepOpen) } }
    @Published var hapticsOn: Bool      { didSet { put("hapticsOn", hapticsOn) } }
    @Published var lockStage: Int       { didSet { put("lockStage", lockStage) } }           // 0 record, 1 cover, 2 lyrics
    @Published var lockDim: Double      { didSet { put("lockDim", lockDim) } }
    @Published var lockRecordSize: Double { didSet { put("lockRecordSize", lockRecordSize) } }
    @Published var lockTitleOn: Bool    { didSet { put("lockTitleOn", lockTitleOn) } }
    @Published var lockNextLineOn: Bool { didSet { put("lockNextLineOn", lockNextLineOn) } }
    @Published var constellationBehind: Bool { didSet { put("constellationBehind", constellationBehind) } }
    @Published var lockControlsOn: Bool { didSet { put("lockControlsOn", lockControlsOn) } }
    @Published var lockSoundsOn: Bool   { didSet { put("lockSoundsOn", lockSoundsOn) } }
    @Published var lockKeepAwake: Bool  { didSet { put("lockKeepAwake", lockKeepAwake) } } // hold the display awake while locked
    @Published var lockCardOnMist: Bool { didSet { put("lockCardOnMist", lockCardOnMist) } }   // card over the Mist style
    @Published var mistFog: Double      { didSet { put("mistFog", mistFog) } }                // how much fog the Mist style shows
    @Published var mistCamera: Double   { didSet { put("mistCamera", mistCamera) } }              // how strongly the Mist camera follows the words
    @Published var mistWeight: Double   { didSet { put("mistWeight", mistWeight) } }              // Mist word weight, AppKit scale (0.56 heavy, 0.62 black)
    @Published var lockCardOnLens: Bool { didSet { put("lockCardOnLens", lockCardOnLens) } }      // card over the Lens style
    @Published var lensFog: Double      { didSet { put("lensFog", lensFog) } }                    // how much fog the Lens style shows
    @Published var lensWeight: Double   { didSet { put("lensWeight", lensWeight) } }              // Lens word weight, AppKit scale
    @Published var lensShake: Double    { didSet { put("lensShake", lensShake) } }                // Lens text shake: how hard a new word wobbles as it lands (1 = measured)
    @Published var lockGlass: Int       { didSet { put("lockGlass", lockGlass) } }           // 0 liquid, 1 clear, 2 off
    @Published var lensBend: Double     { didSet { put("lensBend", lensBend) } }             // how much the lens bends the lines beside it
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
    @Published var glowStyle: Int       { didSet { put("glowStyle", glowStyle) } }           // 0 rim, 1 edges, 2 corners, 3 sides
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

    // Lock screen clock (seven faces, matching Settings > Lock Screen > Clock)
    @Published var lockClockOn: Bool      { didSet { put("lockClockOn", lockClockOn) } }
    @Published var lockClockOnLock: Bool  { didSet { put("lockClockOnLock", lockClockOnLock) } } // also draw over macOS's own lock clock
    @Published var lockClockStyle: Int    { didSet { put("lockClockStyle", lockClockStyle) } }   // 0 Rounded, 1 Classic, 2 Light, 3 Serif, 4 Mono, 5 Tall, 6 Weekday
    @Published var lockClockGlass: Bool   { didSet { put("lockClockGlass", lockClockGlass) } }
    @Published var lockClockSize: Double  { didSet { put("lockClockSize", lockClockSize) } }
    @Published var lockClock24h: Bool     { didSet { put("lockClock24h", lockClock24h) } }
    @Published var lockClockDate: Bool    { didSet { put("lockClockDate", lockClockDate) } }
    @Published var lockClockSeconds: Bool { didSet { put("lockClockSeconds", lockClockSeconds) } }

    // Lock screen player card & album background
    @Published var lockCardOpacity: Double  { didSet { put("lockCardOpacity", lockCardOpacity) } } // 0 = no card, 1 = full card
    @Published var lockPlayerScale: Double  { didSet { put("lockPlayerScale", lockPlayerScale) } }
    @Published var lockPauseFade: Bool      { didSet { put("lockPauseFade", lockPauseFade) } }
    @Published var lockBackground: Int      { didSet { put("lockBackground", lockBackground) } }   // 0 System, 1 Album blur, 2 Sharp cover, 3 Aura, 4 Solid
    @Published var lockBgBlur: Double       { didSet { put("lockBgBlur", lockBgBlur) } }
    @Published var lockBgSaturation: Double { didSet { put("lockBgSaturation", lockBgSaturation) } }
    @Published var lockBgBeat: Bool         { didSet { put("lockBgBeat", lockBgBeat) } }

    // Water & Wave lyric styles
    @Published var waterRipple: Double      { didSet { put("waterRipple", waterRipple) } }
    @Published var waterFlow: Double        { didSet { put("waterFlow", waterFlow) } }
    @Published var waveAmount: Double       { didSet { put("waveAmount", waveAmount) } }
    @Published var lockCardOnFull: Bool     { didSet { put("lockCardOnFull", lockCardOnFull) } }
    @Published var lockHideCardOnFull: Bool { didSet { put("lockHideCardOnFull", lockHideCardOnFull) } }

    // Desktop widget & live wallpapers
    @Published var widgetScale: Double      { didSet { put("widgetScale", widgetScale) } }
    @Published var widgetShowTitle: Bool    { didSet { put("widgetShowTitle", widgetShowTitle) } }
    @Published var widgetX: Double          { didSet { put("widgetX", widgetX) } }
    @Published var widgetY: Double          { didSet { put("widgetY", widgetY) } }
    @Published var widgetHasPos: Bool       { didSet { put("widgetHasPos", widgetHasPos) } }
    @Published var desktopDisplay: Int      { didSet { put("desktopDisplay", desktopDisplay) } }
    @Published var desktopLyricsFull: Bool  { didSet { put("desktopLyricsFull", desktopLyricsFull) } }
    @Published var liveWallpaperOn: Bool    { didSet { put("liveWallpaperOn", liveWallpaperOn) } }
    @Published var liveWallpaperStyle: Int  { didSet { put("liveWallpaperStyle", liveWallpaperStyle) } }
    @Published var liveReaction: Double     { didSet { put("liveReaction", liveReaction) } }
    @Published var liveSpeed: Double        { didSet { put("liveSpeed", liveSpeed) } }

    // Island placement & player buttons
    @Published var islandDisplay: Int       { didSet { put("islandDisplay", islandDisplay) } }
    @Published var floatingHeight: Double   { didSet { put("floatingHeight", floatingHeight) } }
    @Published var islandOnTop: Bool        { didSet { put("islandOnTop", islandOnTop) } }
    @Published var leftButton: Int          { didSet { put("leftButton", leftButton) } } // 0 Heart, 1 Expand, 2 Mirror, 3 None
    @Published var glowAroundIsland: Bool   { didSet { put("glowAroundIsland", glowAroundIsland) } }
    @Published var glowAllDisplays: Bool    { didSet { put("glowAllDisplays", glowAllDisplays) } }
    @Published var autoUpdateCheck: Bool    { didSet { put("autoUpdateCheck", autoUpdateCheck) } }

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
        eqOn = Self.flag("eqOn", true); eqBars = Self.int("eqBars", 5); eqColorMode = Self.int("eqColorMode", 0)
        eqSensitivity = Self.num("eqSensitivity", 1); glassMaterial = Self.int("glassMaterial", 0)
        glassTint = Self.num("glassTint", 0.3); keepOpen = Self.flag("keepOpen", false); hapticsOn = Self.flag("hapticsOn", true)
        lockStage = Self.int("lockStage", 2); lockDim = Self.num("lockDim", 0.6); lockRecordSize = Self.num("lockRecordSize", 160)
        lockTitleOn = Self.flag("lockTitleOn", true); lockNextLineOn = Self.flag("lockNextLineOn", true); constellationBehind = Self.flag("constellationBehind", false)
        lockControlsOn = Self.flag("lockControlsOn", true); lockSoundsOn = Self.flag("lockSoundsOn", true)
        lockKeepAwake = Self.flag("lockKeepAwake", true)
        lockCardOnMist = Self.flag("lockCardOnMist", false); mistFog = Self.num("mistFog", 0.5)
        mistCamera = Self.num("mistCamera", 1.0); mistWeight = Self.num("mistWeight", 0.59)
        lockCardOnLens = Self.flag("lockCardOnLens", false); lensFog = Self.num("lensFog", 0.7); lensWeight = Self.num("lensWeight", 0.6); lensShake = Self.num("lensShake", 1.0)
        lockGlass = Self.int("lockGlass", 0); lensBend = Self.num("lensBend", 0.5)
        lyricBackground = Self.int("lyricBackground", 1)
        lyricOffset = Self.num("lyricOffset", 0.35); lyricScatter = Self.num("lyricScatter", 0.3)
        lyricColorMode = Self.int("lyricColorMode", 1)
        backdropBlur = Self.num("backdropBlur", 0.55)
        backdropMotion = Self.num("backdropMotion", 0.6)
        backdropRipple = Self.num("backdropRipple", 0.7)
        lyricR = Self.num("lyricR", 1); lyricG = Self.num("lyricG", 1); lyricB = Self.num("lyricB", 1)
        faceLockOn = Self.flag("faceLockOn", false); fahrenheit = Self.flag("fahrenheit", false)
        showMenuIcon = Self.flag("showMenuIcon", true); browsersOn = Self.flag("browsersOn", true)
        toastHeadphones = Self.flag("toastHeadphones", true); toastCharging = Self.flag("toastCharging", true)
        toastFocus = Self.flag("toastFocus", true); toastVolume = Self.flag("toastVolume", true)

        lockClockOn = Self.flag("lockClockOn", true); lockClockOnLock = Self.flag("lockClockOnLock", false)
        lockClockStyle = Self.int("lockClockStyle", 0); lockClockGlass = Self.flag("lockClockGlass", false)
        lockClockSize = Self.num("lockClockSize", 1.0); lockClock24h = Self.flag("lockClock24h", false)
        lockClockDate = Self.flag("lockClockDate", true); lockClockSeconds = Self.flag("lockClockSeconds", false)
        lockCardOpacity = Self.num("lockCardOpacity", 1.0); lockPlayerScale = Self.num("lockPlayerScale", 1.0)
        lockPauseFade = Self.flag("lockPauseFade", true); lockBackground = Self.int("lockBackground", 1)
        lockBgBlur = Self.num("lockBgBlur", 0.55); lockBgSaturation = Self.num("lockBgSaturation", 1.25)
        lockBgBeat = Self.flag("lockBgBeat", true)
        waterRipple = Self.num("waterRipple", 1.0); waterFlow = Self.num("waterFlow", 1.0)
        waveAmount = Self.num("waveAmount", 0.5); lockCardOnFull = Self.flag("lockCardOnFull", false)
        lockHideCardOnFull = Self.flag("lockHideCardOnFull", false)
        widgetScale = Self.num("widgetScale", 1.0); widgetShowTitle = Self.flag("widgetShowTitle", false)
        widgetX = Self.num("widgetX", 0); widgetY = Self.num("widgetY", 0); widgetHasPos = Self.flag("widgetHasPos", false)
        desktopDisplay = Self.int("desktopDisplay", 1); desktopLyricsFull = Self.flag("desktopLyricsFull", false)
        liveWallpaperOn = Self.flag("liveWallpaperOn", false); liveWallpaperStyle = Self.int("liveWallpaperStyle", 0)
        liveReaction = Self.num("liveReaction", 0.7); liveSpeed = Self.num("liveSpeed", 1.0)
        islandDisplay = Self.int("islandDisplay", 0); floatingHeight = Self.num("floatingHeight", 10)
        islandOnTop = Self.flag("islandOnTop", true); leftButton = Self.int("leftButton", 0)
        glowAroundIsland = Self.flag("glowAroundIsland", true); glowAllDisplays = Self.flag("glowAllDisplays", true)
        autoUpdateCheck = Self.flag("autoUpdateCheck", true)

        railHidden = UserDefaults.standard.stringArray(forKey: "s.railHidden") ?? []
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    /// Extra lyric styles layered on top of 0...5 (SwiftUI looks) and 6...13 (`WordEffect` Metal shaders).
    enum ExtraLyricStyle: Int {
        case bloom = 14, water = 15, wave = 16, lens = 17
    }

    /// Styles that take over the whole lock screen (rather than sitting beside a large cover) on the lyrics stage.
    /// Style 2 (Focus) stays inline beside the cover; style 17 (Lens) is the full-screen glass-streak stage.
    var isFullScreenLyricStyle: Bool {
        switch lyricStyle {
        case 0, 1, 4, 5, ExtraLyricStyle.bloom.rawValue, ExtraLyricStyle.water.rawValue,
             ExtraLyricStyle.wave.rawValue, ExtraLyricStyle.lens.rawValue:
            return true
        default:
            return WordEffect.fromLyricStyle(lyricStyle) != nil
        }
    }

    /// True while a full-screen stage is up and the player card is deliberately hidden so only the art and words show.
    var fullStageClear: Bool {
        lockStage == LockMode.lyrics.rawValue && isFullScreenLyricStyle
            && lyricStyle != 5 && lyricStyle != ExtraLyricStyle.lens.rawValue
            && lockHideCardOnFull && !lockCardOnFull
    }

    /// Any stage where the player card is currently hidden.
    var stageClear: Bool { mistClear || fullStageClear }

    func resetLock() {
        lockClockOn = true; lockClockStyle = 0; lockClockGlass = false; lockClockSize = 1.0
        lockCardOpacity = 1.0; lockPlayerScale = 1.0; lockGlass = 0; lockDim = 0.6; lockRecordSize = 160
        lockBackground = 1; lockBgBlur = 0.55; lockBgSaturation = 1.25; lockBgBeat = true; lockPauseFade = true
    }

    func resetWidgetPosition() { widgetHasPos = false }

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
