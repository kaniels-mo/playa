import SwiftUI

/// Scattered, tilted photo-card wheel from the reference screenshot,
/// made scrollable: drag horizontally and the whole fan rotates
/// through the artist list, snapping to the nearest centered card.
struct ArtistWheelView: View {
    let artists: [Artist]
    var onFocusChange: (Artist) -> Void = { _ in }
    var onPlayArtist: (Artist) -> Void = { _ in }

    @State private var settledIndex: Int = 0
    @GestureState private var dragTranslation: CGFloat = 0

    private let itemSpacing: CGFloat = 108
    private let visibleRange = 3

    var body: some View {
        VStack(spacing: 12) {
            GeometryReader { geo in
                ZStack {
                    ForEach(visibleIndices(), id: \.self) { i in
                        let artist = artists[i]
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
                // High priority so the inner wheel wins over the parent
                // vertical ScrollView when the drag is horizontal.
                .highPriorityGesture(
                    DragGesture(minimumDistance: 6, coordinateSpace: .local)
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
        // Only clamp — never yank the wheel back to 0 when data re-orders.
        // Preserve the swiped identity by index if possible, otherwise clamp.
        .onChange(of: artists.map(\.id)) { oldIDs, newIDs in
            guard !newIDs.isEmpty else { settledIndex = 0; return }
            // If settledIndex is still valid for the new count, keep the
            // same index so the wheel does not jump to 0 / most-recent.
            settledIndex = min(max(settledIndex, 0), newIDs.count - 1)
            // Note: we do NOT try to chase the renamed id to a new index —
            // chasing re-sorts while playing which is what caused the snap.
        }
        // No auto-advance timer: it was the primary cause of the wheel
        // drifting back to the most-recent / currently playing card after
        // a manual swipe. Manual swipe now stays until the next swipe/tap.
    }

    private func visibleIndices() -> [Int] {
        guard !artists.isEmpty else { return [] }
        let lower = max(0, settledIndex - visibleRange)
        let upper = min(artists.count - 1, settledIndex + visibleRange)
        return Array(lower...upper)
    }

    private func settle(afterDrag predictedTranslation: CGFloat) {
        guard !artists.isEmpty else { return }
        // Swipe left (negative) => next card (increase index)
        let indexDelta = Int((-predictedTranslation / itemSpacing).rounded())
        let newIndex = min(max(settledIndex + indexDelta, 0), artists.count - 1)
        withAnimation(.spring(response: 0.42, dampingFraction: 0.84)) {
            settledIndex = newIndex
        }
        onFocusChange(artists[newIndex])
    }

    private func select(_ index: Int) {
        withAnimation(.spring(response: 0.4, dampingFraction: 0.82)) { settledIndex = index }
        onFocusChange(artists[index])
    }

    private func seed(for id: String) -> Double {
        Double(abs(id.hashValue % 1000)) / 1000.0
    }
}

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
