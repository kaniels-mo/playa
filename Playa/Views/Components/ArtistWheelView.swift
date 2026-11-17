import SwiftUI

/// The scattered, tilted photo-card wheel from the reference screenshot,
/// made scrollable: drag horizontally and the whole fan of cards rotates
/// through the artist list, snapping to whichever card lands closest to
/// center. Each card also carries a small fixed "jitter" (per-artist,
/// deterministic) so the fan looks hand-scattered rather than a perfectly
/// even carousel — matching the reference image's loose, overlapping layout.
struct ArtistWheelView: View {
    let artists: [Artist]
    var onFocusChange: (Artist) -> Void = { _ in }
    /// Tapping the already-focused card asks the parent to play a mix by
    /// that artist. Tapping a side card just focuses it first.
    var onPlayArtist: (Artist) -> Void = { _ in }

    @State private var settledIndex: Int = 0
    @GestureState private var dragTranslation: CGFloat = 0
    // Pair of timer pauses while the user is interacting; auto-advance only
    // resumes after a stable idle period, otherwise the wheel would jump
    // away from the card the user just swiped to.
    @State private var isAutoAdvancing: Bool = true
    @State private var idleResetTask: Task<Void, Never>?

    private let itemSpacing: CGFloat = 108
    private let visibleRange = 3

    var body: some View {
        VStack(spacing: 12) {
            GeometryReader { geo in
                ZStack {
                    ForEach(visibleIndices(), id: \.self) { i in
                        let artist = artists[i]
                        // Inverted drag: cards travel opposite the finger —
                        // swipe right and the fan moves left (and vice versa).
                        let position = CGFloat(i - settledIndex) + dragTranslation / itemSpacing
                        ArtistWheelCard(artist: artist, isFocused: abs(position) < 0.4)
                            .modifier(WheelCardTransform(position: position, seed: seed(for: artist.id)))
                            .zIndex(1000 - abs(Double(position)))
                            .onTapGesture {
                                if i == settledIndex { onPlayArtist(artist) } else { select(i) }
                            }
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture()
                        .updating($dragTranslation) { value, state, _ in state = value.translation.width }
                        .onEnded { value in settle(afterDrag: value.predictedEndTranslation.width) }
                )
            }
            .frame(height: 228)

            if artists.indices.contains(settledIndex) {
                Text(artists[settledIndex].name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .id(artists[settledIndex].id)
                    .transition(.opacity)
            }
        }
        .onAppear { if artists.indices.contains(settledIndex) { onFocusChange(artists[settledIndex]) } }
        // Preserve the focused artist across data changes instead of
        // snapping back to index 0 (which is "most recent"/currently playing).
        .onChange(of: artists) { old, new in
            guard !new.isEmpty else {
                settledIndex = 0
                return
            }
            // Keep the card the user is looking at.
            let previousID: String? = old.indices.contains(settledIndex) ? old[settledIndex].id : nil
            if let prevID = previousID, let idx = new.firstIndex(where: { $0.id == prevID }) {
                // Clamp in case the list shrank
                settledIndex = min(max(idx, 0), new.count - 1)
            } else {
                // First load / placeholders -> real artists: start at most recent
                settledIndex = 0
            }
            if new.indices.contains(settledIndex) {
                onFocusChange(new[settledIndex])
            }
        }
        // Slideshow: advance only when the user has been idle for a while.
        // Manual drag pauses it so the wheel doesn't immediately drift away
        // from the card the user chose.
        .onReceive(Timer.publish(every: 3.5, on: .main, in: .common).autoconnect()) { _ in
            guard isAutoAdvancing, artists.count > 1, dragTranslation == 0 else { return }
            let next = (settledIndex + 1) % artists.count
            withAnimation(.spring(response: 0.45, dampingFraction: 0.82)) {
                settledIndex = next
            }
            onFocusChange(artists[next])
        }
    }

    private func visibleIndices() -> [Int] {
        guard !artists.isEmpty else { return [] }
        let lower = max(0, settledIndex - visibleRange)
        let upper = min(artists.count - 1, settledIndex + visibleRange)
        return Array(lower...upper)
    }

    private func settle(afterDrag predictedTranslation: CGFloat) {
        guard !artists.isEmpty else { return }
        // Sign matches the inverted drag direction above.
        let indexDelta = Int((predictedTranslation / itemSpacing).rounded())
        let newIndex = min(max(settledIndex + indexDelta, 0), artists.count - 1)
        pauseAutoAdvance()
        withAnimation(.spring(response: 0.45, dampingFraction: 0.82)) {
            settledIndex = newIndex
        }
        onFocusChange(artists[newIndex])
    }

    private func select(_ index: Int) {
        pauseAutoAdvance()
        withAnimation(.spring(response: 0.4, dampingFraction: 0.82)) { settledIndex = index }
        onFocusChange(artists[index])
    }

    private func pauseAutoAdvance() {
        isAutoAdvancing = false
        idleResetTask?.cancel()
        idleResetTask = Task {
            try? await Task.sleep(nanoseconds: 8_000_000_000) // 8s idle before auto-advance resumes
            guard !Task.isCancelled else { return }
            await MainActor.run { isAutoAdvancing = true }
        }
    }

    /// Deterministic 0...1 pseudo-random value per artist ID, used to jitter
    /// each card's position/rotation slightly without it changing on scroll.
    private func seed(for id: String) -> Double {
        Double(abs(id.hashValue % 1000)) / 1000.0
    }
}

/// Positions a card along the wheel: `position` is continuous (0 = centered
/// under the finger/focus point, negative = to the left, positive = right).
private struct WheelCardTransform: ViewModifier {
    let position: CGFloat
    let seed: Double

    func body(content: Content) -> some View {
        let clamped = min(max(position, -3.4), 3.4)
        let jitterX = CGFloat(seed - 0.5) * 16
        let jitterY = CGFloat(seed - 0.5) * 30
        let jitterRotation = CGFloat(seed - 0.5) * 9

        let x = clamped * 108 + jitterX
        let y = abs(clamped) * 24 + jitterY
        let rotation = clamped * -11 + jitterRotation
        let scale = max(0.6, 1.08 - abs(clamped) * 0.16)
        let opacity = max(0.22, 1 - abs(clamped) * 0.3)

        content
            .rotationEffect(.degrees(rotation))
            .scaleEffect(scale)
            .offset(x: x, y: y)
            .opacity(opacity)
    }
}

private struct ArtistWheelCard: View {
    let artist: Artist
    let isFocused: Bool

    var body: some View {
        AsyncImage(url: artist.thumbnailURL) { phase in
            switch phase {
            case .success(let image):
                image.resizable().scaledToFill()
            case .failure:
                placeholder
            default:
                placeholder.overlay(ProgressView().tint(.white))
            }
        }
        // Slightly larger than the previous 108x140 to give the "For you"
        // cards more presence.
        .frame(width: 128, height: 168)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(alignment: .bottom) {
            Text(artist.name)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.horizontal, 6)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity)
                .background(.black.opacity(0.35))
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(.white.opacity(isFocused ? 0.35 : 0.12), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.5), radius: isFocused ? 14 : 6, y: 8)
    }

    private var placeholder: some View {
        RoundedRectangle(cornerRadius: 20, style: .continuous)
            .fill(Color(.sRGB, red: 0.16, green: 0.16, blue: 0.19, opacity: 1))
    }
}

#Preview {
    ZStack {
        Color.black.ignoresSafeArea()
        ArtistWheelView(artists: (0..<8).map {
            Artist(id: "\($0)", name: "Artist \($0)", thumbnailURL: nil, trackCount: 12)
        })
    }
}
