import SwiftUI
import AppKit

/// First-run onboarding. Four short pages, then a flag so it does not open again.
struct WelcomeView: View {
    var finish: () -> Void
    @State private var step = 0

    private let pages: [(icon: String, title: String, body: String)] = [
        ("capsule.portrait", "Your notch, alive",
         "Spotify and Apple Music turn your notch into a spinning record or liquid-glass player, with a live equalizer."),
        ("lock.fill", "The lock screen, in your music",
         "Play, pause and skip under seven clock faces, with the cover, its colours and Beat Glow around the screen."),
        ("text.quote", "Every word, on time",
         "Seventeen lyric styles — Stars, Mist, Lens, Bloom, Water, Chrome, Tunnel and more — on the lock screen and desktop."),
        ("sparkles", "Make it yours",
         "Live album wallpapers, desktop turntables, keyboard sounds, Face Unlock and every colour in Settings.")
    ]

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: pages[step].icon)
                .font(.system(size: 44))
                .foregroundStyle(.tint)
                .frame(height: 52)
            Text(pages[step].title).font(.title2.bold())
            Text(pages[step].body)
                .font(.body).multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(height: 64)

            HStack(spacing: 6) {
                ForEach(0..<pages.count, id: \.self) { i in
                    Circle()
                        .fill(i == step ? Color.accentColor : Color.secondary.opacity(0.3))
                        .frame(width: 6, height: 6)
                }
            }

            HStack {
                Button("Skip") { finish() }
                Spacer()
                if step > 0 { Button("Back") { withAnimation { step -= 1 } } }
                if step < pages.count - 1 {
                    Button("Next") { withAnimation { step += 1 } }.keyboardShortcut(.defaultAction)
                } else {
                    Button("Get started") { finish() }.keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(28)
        .frame(width: 520, height: 360)
    }
}

enum WelcomeController {
    private static var win: NSWindow?

    static func show() {
        if win == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: WelcomeView(finish: {
                UserDefaults.standard.set(true, forKey: "spindle.welcomeSeen")
                win?.close()
            })))
            w.title = "Welcome to Spindle"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            win = w
        }
        NSApp.activate(ignoringOtherApps: true)
        win?.makeKeyAndOrderFront(nil)
    }
}
