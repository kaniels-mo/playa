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

    private let itemSpacing: CGFloat = 92
    private let visibleRange = 3

    var body: some View {
        VStack(spacing: 10) {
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
            .frame(height: 190)

            if artists.indices.contains(settledIndex) {
                Text(artists[settledIndex].name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .id(artists[settledIndex].id)
                    .transition(.opacity)
            }
        }
        .onAppear { if artists.indices.contains(settledIndex) { onFocusChange(artists[settledIndex]) } }
        // When the artist set changes (e.g. placeholders -> your real recent
        // artists after the first play), restart from the most recent artist.
        .onChange(of: artists) { _, _ in settledIndex = 0 }
        // Slideshow: advance every few seconds while the user isn't dragging.
        .onReceive(Timer.publish(every: 3.5, on: .main, in: .common).autoconnect()) { _ in
            guard artists.count > 1, dragTranslation == 0 else { return }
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
        withAnimation(.spring(response: 0.45, dampingFraction: 0.82)) {
            settledIndex = newIndex
        }
        onFocusChange(artists[newIndex])
    }

    private func select(_ index: Int) {
        withAnimation(.spring(response: 0.4, dampingFraction: 0.82)) { settledIndex = index }
        onFocusChange(artists[index])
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

        let x = clamped * 92 + jitterX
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
        .frame(width: 108, height: 140)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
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
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.white.opacity(isFocused ? 0.35 : 0.12), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.5), radius: isFocused ? 14 : 6, y: 8)
    }

    private var placeholder: some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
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
