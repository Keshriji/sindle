// OrbitGlowSettings.swift — Orbit glow
// The two glow effects and their settings (persisted in UserDefaults).
import SwiftUI

enum OrbitGlowMode: String, CaseIterable, Identifiable {
    case off, albumHalo, beatlight
    var id: String { rawValue }
    var title: String {
        switch self { case .off: return "Off"; case .albumHalo: return "Album Halo"; case .beatlight: return "Beatlight" }
    }
    var summary: String {
        switch self {
        case .off: return "Plain white glow on the word being sung."
        case .albumHalo: return "The word being sung is lit in the colours of the album artwork. Changes smoothly with every song."
        case .beatlight: return "Album Halo that breathes with the music: each beat swells the bloom and warms the room."
        }
    }
}

final class OrbitGlowSettings: ObservableObject {
    private let d = UserDefaults.standard
    @Published var mode: OrbitGlowMode { didSet { d.set(mode.rawValue, forKey: "orbitGlow.mode") } }
    @Published var intensity: Double { didSet { d.set(intensity, forKey: "orbitGlow.intensity") } }
    @Published var ambientWash: Bool { didSet { d.set(ambientWash, forKey: "orbitGlow.ambient") } }

    init() {
        mode = OrbitGlowMode(rawValue: d.string(forKey: "orbitGlow.mode") ?? "") ?? .albumHalo   // automatic by default
        let i = d.object(forKey: "orbitGlow.intensity") as? Double
        intensity = i ?? 0.85
        ambientWash = d.object(forKey: "orbitGlow.ambient") as? Bool ?? true
    }
}

/// Drop this into your Settings screen.
struct OrbitGlowSettingsView: View {
    @ObservedObject var settings: OrbitGlowSettings
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Lyric glow", selection: $settings.mode) {
                ForEach(OrbitGlowMode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            Text(settings.mode.summary).font(.caption).foregroundColor(.secondary)
            if settings.mode != .off {
                HStack { Text("Intensity"); Slider(value: $settings.intensity, in: 0.3...1.0)
                    .onChange(of: settings.intensity) { _, _ in
                        if SettingsStore.shared.hapticsOn { Haptics.slider() }
                    } }
                Toggle("Ambient colour wash behind the lyrics", isOn: $settings.ambientWash)
            }
        }
    }
}
