// MusicExperienceCoordinator.swift — Glass card experience
// One coordinator drives the artwork, glass card, clock and lyrics together. It owns the state machine, the
// bright-blur bloom, and the album palette (shared with the constellation lyrics).
import SwiftUI
import Combine

@MainActor
final class MusicExperienceCoordinator: ObservableObject {
    @Published private(set) var state: MusicExperienceState = .overview
    @Published private(set) var layout = MusicCardTransitionAnimator.Layout.of(.overview)
    @Published private(set) var bloom: CGFloat = 0

    let now: MusicNowPlaying
    let colors = ConstellationColorEngine()          // one palette for glass glow AND the constellation
    private var task: Task<Void, Never>?
    private var bag = Set<AnyCancellable>()

    init(now: MusicNowPlaying) {
        self.now = now
        // Palette follows the playing track: new artwork → new palette, blended over ~1.6 s.
        now.$trackID.combineLatest(now.$artwork)
            .removeDuplicates { $0.0 == $1.0 && ($0.1 === $1.1) }
            .sink { [weak self] id, art in self?.colors.updateArtwork(art, key: id.isEmpty ? "none" : id) }
            .store(in: &bag)
    }

    func send(_ event: MusicExperienceEvent) {
        guard let (target, useBloom) = MusicExperienceReducer.next(from: state, on: event) else { return }
        go(to: target, bloom: useBloom)
    }

    private func go(to target: MusicExperienceState, bloom useBloom: Bool) {
        task?.cancel()
        state = target                                // events always act on the newest target (rapid taps)
        if useBloom {
            task = Task { [weak self] in
                guard let self else { return }
                withAnimation(MusicCardTransitionAnimator.bloomIn) { self.bloom = 1 }
                try? await Task.sleep(nanoseconds: MusicCardTransitionAnimator.bloomPeakDelay)
                guard !Task.isCancelled else { return }
                // the next state emerges from the blur
                withAnimation(MusicCardTransitionAnimator.animation(to: target)) { self.layout = .of(target) }
                withAnimation(MusicCardTransitionAnimator.bloomOut) { self.bloom = 0 }
            }
        } else {
            withAnimation(MusicCardTransitionAnimator.animation(to: target)) { layout = .of(target) }
            if bloom > 0 { withAnimation(MusicCardTransitionAnimator.bloomOut) { bloom = 0 } }
        }
    }
}
