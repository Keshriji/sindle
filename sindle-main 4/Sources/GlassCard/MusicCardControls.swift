// MusicCardControls.swift — Glass card experience
// Shuffle · previous · play/pause · next · repeat, plus the system AirPlay picker. Every control calls the
// real player through MusicPlaybackActions, and shuffle / repeat show the real state.
import SwiftUI
import AVKit

struct GlassControlButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.86 : 1)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.62), value: configuration.isPressed)
    }
}

struct AirPlayRoutePicker: NSViewRepresentable {
    func makeNSView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.isRoutePickerButtonBordered = false
        v.appearance = NSAppearance(named: .vibrantDark)
        return v
    }
    func updateNSView(_ nsView: AVRoutePickerView, context: Context) {}
}

struct MusicCardControls: View {
    @ObservedObject var now: MusicNowPlaying
    var unit: CGFloat
    var accent: Color                         // album-derived, used only to mark an active toggle

    private func icon(_ name: String, size: CGFloat, on: Bool = false) -> some View {
        Image(systemName: name)
            .font(.system(size: unit * size, weight: .semibold))
            .foregroundColor(on ? accent : Color.white.opacity(0.92))
            .frame(width: unit * 0.045, height: unit * 0.04)
            .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
    }

    var body: some View {
        HStack(spacing: 0) {
            if now.supportsShuffle {
                Button { now.actions.toggleShuffle() } label: { icon("shuffle", size: 0.019, on: now.shuffleOn) }
                    .buttonStyle(GlassControlButtonStyle())
            } else { Spacer().frame(width: unit * 0.045) }
            Spacer(minLength: 0)
            Button { now.actions.previous() } label: { icon("backward.fill", size: 0.024) }.buttonStyle(GlassControlButtonStyle())
            Spacer(minLength: 0)
            Button { now.actions.togglePlayPause() } label: {
                icon(now.isPlaying ? "pause.fill" : "play.fill", size: 0.032)
            }.buttonStyle(GlassControlButtonStyle())
            Spacer(minLength: 0)
            Button { now.actions.next() } label: { icon("forward.fill", size: 0.024) }.buttonStyle(GlassControlButtonStyle())
            Spacer(minLength: 0)
            if now.supportsRepeat {
                Button { now.actions.cycleRepeat() } label: {
                    icon(now.repeatMode == .one ? "repeat.1" : "repeat", size: 0.019, on: now.repeatMode != .off)
                }.buttonStyle(GlassControlButtonStyle())
            } else { Spacer().frame(width: unit * 0.045) }
            AirPlayRoutePicker().frame(width: unit * 0.036, height: unit * 0.036)
        }
    }
}
