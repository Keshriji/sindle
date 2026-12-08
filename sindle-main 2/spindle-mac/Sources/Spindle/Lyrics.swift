import Foundation
import SwiftUI

struct LyricsView: View {
    @ObservedObject var model: Playback
    let lines: [LyricLine]
    let title: String
    let artist: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var syncedAt = Date()
    var body: some View {
        TimelineView(.animation(minimumInterval: 0.1, paused: !model.track.playing)) { context in
            let same = model.track.title == title && model.track.artist == artist
            let position = model.track.position + (model.track.playing ? max(0, context.date.timeIntervalSince(syncedAt)) : 0)
            let index = same ? lines.lastIndex(where: { $0.time <= position }) : nil
            VStack(alignment: .leading, spacing: 15) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                Text(same ? (index.map { lines[$0].text } ?? "Waiting for lyrics…") : "Choose lyrics for the new track")
                    .font(.system(size: 42, weight: .bold)).id(index).transition(.opacity)
                if let index, index + 1 < lines.count { Text(lines[index + 1].text).font(.title2).foregroundStyle(.secondary) }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.28), value: index)
            .padding(38).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(LinearGradient(colors: [Color(red: 0.19, green: 0.26, blue: 0.41), .black], startPoint: .topLeading, endPoint: .bottomTrailing))
        }.preferredColorScheme(.dark).onChange(of: model.track) { _, _ in syncedAt = Date() }
    }
}
