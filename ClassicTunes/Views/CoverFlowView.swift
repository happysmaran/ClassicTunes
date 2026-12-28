import SwiftUI
import ImageIO

// Cover Flow: a scrubbable 3D carousel of album covers with reflections, above a song list that shows
// all songs or only the centered album's.
struct CoverFlowView: View {
    let albums: [AlbumInfo]
    @Binding var selectedAlbum: String?
    @Binding var isCoverFlowActive: Bool
    var onAlbumSelect: (String) -> Void
    var songs: [Song] = []

    @Binding var selectedSong: Song?
    @Binding var currentPlaybackSongs: [Song]
    @Binding var shuffleQueue: [Song]
    @Binding var isShuffleEnabled: Bool
    @Binding var isRepeatOne: Bool
    @Binding var isRepeatEnabled: Bool

    // Album centered in the carousel; updates live while dragging the slider.
    @State private var currentIndex: Int = 0
    @State private var committedIndex: Int = 0  // settles once interaction ends
    @State private var sliderValue: Double = 0.0
    @State private var showAllSongs = true
    @State private var isInteracting = false  // defers playback and the committed index until interaction ends
    @StateObject private var playlistManager = PlaylistManager()

    @State private var containerSize: CGSize = .zero

    // Whole-view height, to detect tight vertical space.
    @State private var viewHeight: CGFloat = 0

    // 280pt unless the window is too short to leave `CoverFlowMetrics.minSongListHeight` for the song list;
    // then the stage shrinks and the caption/slider block slides up over its bottom, hiding the reflections.
    private var baseStageHeight: CGFloat {
        guard viewHeight > 0 else { return CoverFlowMetrics.fullStageHeight }
        let budget = viewHeight - CoverFlowMetrics.reservedBelowStage
        return min(CoverFlowMetrics.fullStageHeight, max(CoverFlowMetrics.minStageHeight, budget))
    }

    // Measured height of the black box behind the carousel, and the smallest height its content needs.
    @State private var boxHeight: CGFloat = 0
    private var naturalBoxHeight: CGFloat {
        baseStageHeight + CoverFlowMetrics.captionAndSliderHeight + CoverFlowMetrics.bottomMargin
    }

    private var stageRegionHeight: CGFloat {
        let box = max(boxHeight, naturalBoxHeight)
        return box - CoverFlowMetrics.captionAndSliderHeight - CoverFlowMetrics.bottomMargin
    }

    // Caption and slider are pinned to the box bottom. Spare height goes to the stage (covers grow up to
    // `maxStageHeight`); beyond that it is backdrop above the stage.
    private var stageHeight: CGFloat {
        min(CoverFlowMetrics.maxStageHeight, max(baseStageHeight, stageRegionHeight))
    }

    // 0 with room, ramping to 1 over the first 40pt of lost height so the change is gradual.
    private var stageSqueeze: CGFloat {
        min(1, max(0, (CoverFlowMetrics.fullStageHeight - baseStageHeight) / 40))
    }

    // How strongly the caption/slider block is backed with black to hide the reflections behind it: when
    // vertical space is tight or the window is compact.
    private var dropAmount: CGFloat {
        max(stageSqueeze, CoverFlowMetrics.compactness(forWidth: containerSize.width))
    }

    private var coverSize: CGFloat {
        let heightBased = containerSize.height * 0.7
        let widthCap = containerSize.width * 0.25
        let baseSize = min(heightBased, widthCap)

        // Tilted side covers' outer edges draw taller than the cover and poke out of the stage on small windows.
        // Shrink covers so the magnified edges fit under the top gap, fading in as the window narrows so larger
        // windows are unchanged.
        let fitSize = CoverFlowMetrics.compactFitGap / ((CoverFlowMetrics.edgeMagnification - 1) / 2)
        let compactness = CoverFlowMetrics.compactness(forWidth: containerSize.width)
        let compactSize = baseSize + (min(baseSize, fitSize) - baseSize) * compactness

        // Hard limit: the magnified outer edges must fit inside the stage height at any width.
        let backdropAboveStage = max(0, stageRegionHeight - stageHeight)
        let stageLimit = max(0, (containerSize.height - 4 - CoverFlowMetrics.topMargin + backdropAboveStage)
            / CoverFlowMetrics.edgeMagnification)
        return min(compactSize, stageLimit)
    }

    // Only `visibleRange` covers on each side of the current index are built: as many as it takes to fan
    // out to the window edge at the current cover size.
    private var visibleRange: Int {
        let size = coverSize
        guard size > 0, containerSize.width > 0 else { return CoverFlowMetrics.minVisibleRange }
        let available = max(0, containerSize.width / 2 - size / 2)
        var count = 1
        while count < CoverFlowMetrics.maxVisibleRange,
              CoverFlowMetrics.innerEdgeOffset(forDistance: count, coverSize: size) < available {
            count += 1
        }
        // One extra so the last cover bleeds off the edge instead of stopping short.
        return min(CoverFlowMetrics.maxVisibleRange, max(CoverFlowMetrics.minVisibleRange, count + 1))
    }
    private var visibleAlbums: [(globalIndex: Int, album: AlbumInfo)] {
        guard !sortedAlbums.isEmpty else { return [] }
        let start = max(0, currentIndex - visibleRange)
        let end = min(sortedAlbums.count - 1, currentIndex + visibleRange)
        return (start...end).map { ($0, sortedAlbums[$0]) }
    }

    // `albums` arrives already sorted by `AlbumListCache`.
    private var sortedAlbums: [AlbumInfo] { albums }

    // Uses `committedIndex`, not `currentIndex`, so the list doesn't reload while scrubbing.
    private var albumSongs: [Song] {
        guard committedIndex < sortedAlbums.count else { return [] }
        return sortedAlbums[committedIndex].songs
    }

    private var displayedSongs: [Song] {
        showAllSongs ? songs : albumSongs
    }

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 0) {
            // Greedy black box whose minimum is the natural height of stage + caption + slider. The content is an
            // overlay so it never feeds back into the box size, which lets us measure the box.
            Color.black
                .frame(maxWidth: .infinity, minHeight: naturalBoxHeight)
                .background(
                    GeometryReader { proxy in
                        Color.clear
                            .onAppear { boxHeight = proxy.size.height }
                            .onChange(of: proxy.size.height) { _, newHeight in
                                boxHeight = newHeight
                            }
                    }
                )
                .overlay(alignment: .top) {
                    // Dark gradient fading to solid black behind the text and slider.
                    backgroundColor
                        .frame(maxWidth: .infinity)
                        .frame(height: stageRegionHeight)
                }
                .overlay(alignment: .bottom) {
                    VStack(spacing: 0) {
                        // The actual 3D carousel content, sized from the available geometry.
                        GeometryReader { geometry in
                            coverFlowContent(geometry: geometry)
                                .onAppear { containerSize = geometry.size }
                                .onChange(of: geometry.size) { _, newSize in
                                    containerSize = newSize
                                }
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: stageHeight)

                        VStack(spacing: 0) {
                            albumInfoSection
                            sliderSection
                        }
                        // Black backing, fading in at its top edge, hides the reflections behind this block when covers are dropped.
                        .background(
                            LinearGradient(
                                stops: [
                                    .init(color: .black.opacity(0), location: 0),
                                    .init(color: .black.opacity(dropAmount), location: 0.25),
                                    .init(color: .black.opacity(dropAmount), location: 1)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    }
                    .padding(.bottom, CoverFlowMetrics.bottomMargin)
                }
                .overlay(alignment: .top) {
                    edgeFade
                        .frame(height: stageRegionHeight)
                        .allowsHitTesting(false)
                }
            .contentShape(Rectangle())

            controlsSection

            SongListView(
                isAlbumView: false,
                songs: songs,
                onSongSelect: { song in
                    onAlbumSelect(song.album)
                    selectedSong = song
                },
                selectedSong: $selectedSong,
                onAlbumSelect: { albumName in
                    let albumSongs = songs.filter { $0.album == albumName }
                    if let _ = albumSongs.first {
                        currentPlaybackSongs = albumSongs
                        onAlbumSelect(albumName)
                    }
                },
                playlistSongs: displayedSongs,
                onAddToPlaylist: { song in
                    print("Adding \(song.title) to playlist")
                }
            )
            .environmentObject(playlistManager)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .layoutPriority(1)
            .padding(.top, 0)

            Spacer()
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .background(
            GeometryReader { proxy in
                Color.clear
                    .onAppear { viewHeight = proxy.size.height }
                    .onChange(of: proxy.size.height) { _, newHeight in
                        viewHeight = newHeight
                    }
            }
        )
        .clipShape(Rectangle())
        .onChange(of: committedIndex) { _, newValue in
            if newValue < sortedAlbums.count {
                selectedAlbum = sortedAlbums[newValue].name
            }
        }
        .onAppear {
            if let selected = selectedAlbum,
               let index = sortedAlbums.firstIndex(where: { $0.name == selected }) {
                currentIndex = index
                committedIndex = index
                sliderValue = Double(index)
            } else if !sortedAlbums.isEmpty {
                currentIndex = 0
                committedIndex = 0
                sliderValue = 0.0
            }

            updateCoverFlowIndexIfNeeded()
        }
        .onChange(of: selectedSong) {
            // A song selected elsewhere moves the carousel to its album.
            updateCoverFlowIndexIfNeeded()
        }
        .focusable(false)
        .buttonStyle(PlainButtonStyle())
    }

    // Re-draws the stage backdrop through a mask that is opaque at the edges, so covers fade out seamlessly.
    // Two gradients; nothing is rendered offscreen per cover.
    private var edgeFade: some View {
        let width = max(CoverFlowMetrics.edgeFadeMinWidth,
                        min(CoverFlowMetrics.edgeFadeMaxWidth,
                            containerSize.width * CoverFlowMetrics.edgeFadeFraction))
        return backgroundColor
            .mask(
                HStack(spacing: 0) {
                    LinearGradient(
                        stops: [
                            .init(color: .black, location: 0),
                            .init(color: .black.opacity(0.6), location: 0.35),
                            .init(color: .clear, location: 1)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: width)

                    Spacer(minLength: 0)

                    LinearGradient(
                        stops: [
                            .init(color: .black, location: 0),
                            .init(color: .black.opacity(0.6), location: 0.35),
                            .init(color: .clear, location: 1)
                        ],
                        startPoint: .trailing,
                        endPoint: .leading
                    )
                    .frame(width: width)
                }
            )
    }

    // Vertical gradient behind the stage with a soft spotlight above it.
    private var backgroundColor: some View {
        ZStack {
            LinearGradient(
                gradient: Gradient(stops: [
                    .init(color: Color(white: 0.18), location: 0.0),
                    .init(color: Color(white: 0.05), location: 0.55),
                    .init(color: Color.black, location: 1.0)
                ]),
                startPoint: .top,
                endPoint: .bottom
            )
            RadialGradient(
                gradient: Gradient(colors: [
                    Color.white.opacity(0.08),
                    Color.white.opacity(0.0)
                ]),
                center: .init(x: 0.5, y: 0.1),
                startRadius: 0,
                endRadius: 300
            )
        }
    }

    private var albumInfoSection: some View {
        Group {
            if !sortedAlbums.isEmpty && currentIndex < sortedAlbums.count {
                VStack(alignment: .center, spacing: 4) {
                    Text(sortedAlbums[currentIndex].name)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(.white)
                    Text(sortedAlbums[currentIndex].artist)
                        .font(.system(size: 17))
                        .foregroundColor(Color(white: 0.7))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
        }
    }

    private var sliderSection: some View {
        Group {
            if sortedAlbums.count > 1 {
                HStack {
                    Text("1")
                        .font(.caption)
                        .foregroundColor(Color(white: 0.5))
                        .frame(width: 24, alignment: .leading)

                    ClassicCoverFlowSlider(
                        value: Binding(
                            get: { sliderValue },
                            set: { newValue in
                                sliderValue = newValue
                                let intValue = Int(round(newValue))
                                if currentIndex != intValue {
                                    currentIndex = intValue
                                }
                            }
                        ),
                        range: 0...Double(sortedAlbums.count - 1),
                        onEditingChanged: { isEditing in
                            isInteracting = isEditing
                            if !isEditing {
                                // Commits the index on release and starts playback after the settle animation.
                                committedIndex = currentIndex
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                    playCurrentAlbum()
                                }
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                    isInteracting = false
                                }
                            }
                        }
                    )
                    .padding(.horizontal, 4)

                    Text("\(sortedAlbums.count)")
                        .font(.caption)
                        .foregroundColor(Color(white: 0.5))
                        .frame(width: 24, alignment: .trailing)
                }
                .padding(.horizontal, 40)
                .padding(.vertical, 8)
            }
        }
    }

    private var controlsSection: some View {
        HStack {
            Spacer()

            Button(action: {
                showAllSongs.toggle()
            }) {
                HStack {
                    Image(systemName: showAllSongs ? "music.note.list" : "square.on.square")
                    Text(showAllSongs ? LocalizedStringKey("coverFlow.allSongs") : LocalizedStringKey("coverFlow.albumSongs"))
                }
                .font(.caption)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    Capsule()
                        .fill(.tint.opacity(0.15))
                )
                .foregroundStyle(.tint)
            }
            .buttonStyle(PlainButtonStyle())
            .padding(.trailing, 12)
            .padding(.top, 4)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func coverFlowContent(geometry: GeometryProxy) -> some View {
        let size = geometry.size
        let coverWidth = coverSize
        let frameHeight = coverWidth * 2.0  // cover + equal-height reflection area
        let centerX = size.width / 2
        // The gap above the cover scales with stage height so cover and reflection stay inside the stage.
        // Tilted side covers' top corners draw higher by up to `edgeMagnification`; the highest must stay
        // `topMargin` below the box top, counting any backdrop above a capped stage.
        let backdropAboveStage = max(0, stageRegionHeight - stageHeight)
        let topGap = max(0, coverWidth * (CoverFlowMetrics.edgeMagnification - 1) / 2
            + CoverFlowMetrics.topMargin - backdropAboveStage)
        // Only the top margin positions covers vertically, so it is the same at every size.
        let itemCenterY = topGap + frameHeight / 2

        return ZStack {
            Ellipse()
                .fill(
                    RadialGradient(
                        gradient: Gradient(colors: [
                            Color.white.opacity(0.10),
                            Color.white.opacity(0.0)
                        ]),
                        center: .center,
                        startRadius: 0,
                        endRadius: coverWidth * 0.9
                    )
                )
                .frame(width: coverWidth * 1.8, height: coverWidth * 0.6)
                .position(x: centerX, y: itemCenterY)
                .blendMode(.plusLighter)
                .allowsHitTesting(false)

            ForEach(visibleAlbums, id: \.globalIndex) { item in
                let index = item.globalIndex
                let album = item.album

                let xPosition = calculateXPosition(
                    for: index,
                    currentIndex: currentIndex,
                    centerX: centerX,
                    coverWidth: coverWidth
                )

                CoverFlowItemView(
                    album: album,
                    index: index,
                    currentIndex: currentIndex,
                    geometry: geometry,
                    isInteracting: isInteracting,
                    coverWidth: coverWidth
                )
                .frame(width: coverWidth, height: frameHeight)
                .position(x: xPosition, y: itemCenterY)
                .zIndex(Double(sortedAlbums.count) - abs(Double(index - currentIndex)))
                .accessibilityLabel(album.name)
                .accessibilityAddTraits(.isButton)
                .onTapGesture {
                    // Animates to center, then commits and plays once settled.
                    isInteracting = true
                    withAnimation(.easeInOut(duration: 0.3)) {
                        currentIndex = index
                        sliderValue = Double(index)
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                        committedIndex = index
                        selectAndPlay(album: album)
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        isInteracting = false
                    }
                }
                .focusable(false)
                .buttonStyle(PlainButtonStyle())
            }
        }
    }

    // Side covers pivot on their inner edge, so each is placed by where that edge falls: a small gap from
    // the centered cover, then steps that shrink to a minimum (`CoverFlowMetrics.innerEdgeOffset`). Spacing
    // scales with cover size to keep the fan tight.
    private func calculateXPosition(
        for index: Int,
        currentIndex: Int,
        centerX: CGFloat,
        coverWidth: CGFloat
    ) -> CGFloat {
        if index == currentIndex {
            return centerX
        }

        let distance = abs(index - currentIndex)
        let offset = CoverFlowMetrics.innerEdgeOffset(forDistance: distance, coverSize: coverWidth)
        if index < currentIndex {
            // Left side: the cell's trailing edge is the inner (pivot) edge.
            let innerEdge = centerX - coverWidth / 2 - offset
            return innerEdge - coverWidth / 2
        } else {
            // Right side: the cell's leading edge is the inner (pivot) edge.
            let innerEdge = centerX + coverWidth / 2 + offset
            return innerEdge + coverWidth / 2
        }
    }

    private func selectAndPlay(album: AlbumInfo) {
        selectedAlbum = album.name
        onAlbumSelect(album.name)
    }

    // slider settles on a new position).
    private func playCurrentAlbum() {
        guard committedIndex < sortedAlbums.count else { return }
        let album = sortedAlbums[committedIndex]
        selectAndPlay(album: album)
    }

    private func updateCoverFlowIndexIfNeeded() {
        guard let song = selectedSong,
              let albumIndex = sortedAlbums.firstIndex(where: { $0.name == song.album }) else {
            return
        }

        if albumIndex != currentIndex {
            withAnimation(.easeInOut(duration: 0.3)) {
                currentIndex = albumIndex
                sliderValue = Double(albumIndex)
                committedIndex = albumIndex
            }
        }
    }
}

// Shared geometry constants for the carousel, so layout code can account for
// how the 3D tilt changes the size of side covers.
enum CoverFlowMetrics {
    static let perspective: CGFloat = 0.25
    static let baseRotation: Double = 65
    static let maxExtraRotation: Double = 8

    // Normally a 280pt stage; below it are the caption (~63pt), slider (~40pt) and controls (~28pt), measured
    // by eye. The song list keeps at least `minSongListHeight` before the stage may shrink.
    static let fullStageHeight: CGFloat = 280
    static let minStageHeight: CGFloat = 170
    // Roomy windows may grow the stage to this height; the caption/slider block stays `bottomMargin` from the bottom.
    static let maxStageHeight: CGFloat = 520
    static let bottomMargin: CGFloat = 16
    static let edgeFadeFraction: CGFloat = 0.09
    static let edgeFadeMinWidth: CGFloat = 48
    static let edgeFadeMaxWidth: CGFloat = 160
    // Minimum space between the highest corner of any tilted cover and the top
    // border of the carousel box.
    static let topMargin: CGFloat = 20
    // Used only to decide how much to shrink covers on compact windows; positioning uses `topMargin`.
    static let compactFitGap: CGFloat = 24
    static let minSongListHeight: CGFloat = 160
    static let captionAndSliderHeight: CGFloat = 63 + 40
    static let reservedBelowStage: CGFloat = captionAndSliderHeight + 28 + minSongListHeight

    // With a rotation about a cover's inner edge, SwiftUI places the eye at
    // (cover size / perspective) from the view, so the outer edge, which swings
    // toward the camera by size * sin(angle), is magnified by
    // 1 / (1 - perspective * sin(angle)). This is the worst case (steepest tilt)
    // and is independent of the cover's size.
    static var edgeMagnification: CGFloat {
        let angle = (baseRotation + maxExtraRotation) * .pi / 180
        return 1 / (1 - perspective * CGFloat(sin(angle)))
    }

    // Fan spacing, in multiples of the cover size. Distances are measured from
    // the centered cover's edge to a side cover's inner (pivot) edge.
    static let firstGap: CGFloat = 0.18       // centered cover → first neighbor
    static let nearStep: CGFloat = 0.30       // spacing of the 2nd cover; later steps shrink…
    static let farStep: CGFloat = 0.15        // …toward this minimum
    static let stepDecay: CGFloat = 0.78      // how quickly steps shrink
    static let minVisibleRange = 6
    static let maxVisibleRange = 15           // caps rendering cost on wide windows

    static func innerEdgeOffset(forDistance distance: Int, coverSize: CGFloat) -> CGFloat {
        guard distance >= 1 else { return 0 }
        var offset = firstGap
        if distance >= 2 {
            for k in 2...distance {
                offset += farStep + (nearStep - farStep) * pow(stepDecay, CGFloat(k - 2))
            }
        }
        return offset * coverSize
    }

    // 0 for roomy windows, ramping to 1 for compact ones (≈13-inch displays
    // and smaller windows). Width in points.
    static func compactness(forWidth width: CGFloat) -> CGFloat {
        let roomy: CGFloat = 1400
        let compact: CGFloat = 1000
        return min(1, max(0, (roomy - width) / (roomy - compact)))
    }
}

// One album in the carousel. Holds only an `ArtworkStore` key; bytes are read and decoded lazily off the
// main thread by `AlbumArtworkLoader`, only for covers on screen.
struct AlbumInfo: Identifiable {
    // Album names are unique in the carousel, so the name is a stable identity across rebuilds.
    var id: String { name }
    let name: String
    let artist: String
    let artworkStoreKey: String?
    let songs: [Song]
    // Changes whenever the artwork does; keys the decoded-image cache.
    let artworkKey: String

    init(name: String, artist: String, artworkStoreKey: String?, songs: [Song] = []) {
        self.name = name
        self.artist = artist
        self.artworkStoreKey = artworkStoreKey
        self.songs = songs
        self.artworkKey = "\(name)|\(artworkStoreKey ?? "none")"
    }

    var artworkData: Data? {
        artworkStoreKey.flatMap { ArtworkStore.shared.data(for: $0) }
    }
}

// Memoizes the sorted album list so it is recomputed only when the library or song set changes.
final class AlbumListCache {
    private var signature: Int?
    private var albums: [AlbumInfo] = []

    func albums(for songs: [Song]) -> [AlbumInfo] {
        // Fingerprint of everything the carousel depends on; artwork is represented by its store key.
        var hasher = Hasher()
        hasher.combine(songs.count)
        for song in songs {
            hasher.combine(song.id)
            hasher.combine(song.title)
            hasher.combine(song.album)
            hasher.combine(song.artist)
            hasher.combine(song.trackNumber)
            hasher.combine(song.discNumber)
            hasher.combine(song.playCount)
            hasher.combine(song.artworkKey)
        }
        let newSignature = hasher.finalize()
        if newSignature == signature { return albums }

        var songsByAlbum: [String: [Song]] = [:]
        for song in songs {
            songsByAlbum[song.album, default: []].append(song)
        }

        var entries: [(key: String, name: String, songs: [Song])] = []
        entries.reserveCapacity(songsByAlbum.count)
        for (name, albumSongs) in songsByAlbum {
            entries.append((key: normalizedSortKey(name), name: name, songs: albumSongs))
        }
        entries.sort { lhs, rhs in
            if lhs.key != rhs.key { return lhs.key < rhs.key }
            return lhs.name < rhs.name
        }
        albums = entries.compactMap { entry in
            guard let first = entry.songs.first else { return nil }
            return AlbumInfo(name: entry.name, artist: first.artist, artworkStoreKey: first.artworkKey, songs: entry.songs)
        }
        signature = newSignature
        return albums
    }
}

// Decodes artwork off the main thread and bakes each cover (rounded corners, glass sheen, hairline border)
// into one flat image, so the carousel draws a single image per cover instead of compositing a mask and two
// overlays every frame. Distance-dependent effects stay live in the view. Caches are bounded.
enum AlbumArtworkLoader {
    // Decoded thumbnails (cost-limited by pixel bytes); needed only to re-bake
    // when the cover's on-screen size changes.
    private static let thumbnailCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.totalCostLimit = 32 * 1024 * 1024
        return cache
    }()

    private static let coverCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.totalCostLimit = 96 * 1024 * 1024
        return cache
    }()

    // Covers render at most ~200pt tall, so 512px is sharp on Retina displays.
    private nonisolated static let maxPixelSize = 512

    // Cover sizes are bucketed so the baked corner radius/border stay
    // proportionally correct without re-baking on every resize tick.
    private static let sizeBucket: CGFloat = 8

    static func bucketedWidth(_ width: CGFloat) -> CGFloat {
        guard width > 0 else { return 0 }
        return max(sizeBucket, (width / sizeBucket).rounded() * sizeBucket)
    }

    private static func coverKey(for album: AlbumInfo, displayWidth: CGFloat) -> NSString {
        "\(album.artworkKey)|\(Int(displayWidth))" as NSString
    }

    static func cachedCover(for album: AlbumInfo, displayWidth: CGFloat) -> NSImage? {
        guard displayWidth > 0 else { return nil }
        return coverCache.object(forKey: coverKey(for: album, displayWidth: displayWidth))
    }

    // The baked cover at `displayWidth` points (long side), or nil when the album has no decodable artwork.
    static func cover(for album: AlbumInfo, displayWidth: CGFloat) async -> NSImage? {
        guard displayWidth > 0, let data = album.artworkData else { return nil }
        let key = coverKey(for: album, displayWidth: displayWidth)
        if let cached = coverCache.object(forKey: key) { return cached }

        let thumbnailKey = album.artworkKey as NSString
        let cachedThumbnail = thumbnailCache.object(forKey: thumbnailKey)?
            .cgImage(forProposedRect: nil, context: nil, hints: nil)

        let result = await Task.detached(priority: .userInitiated) { () -> (thumbnail: CGImage, baked: CGImage)? in
            let thumbnail = cachedThumbnail ?? downsample(data: data, maxPixelSize: maxPixelSize)
            guard let thumbnail, let baked = bake(thumbnail, displayWidth: displayWidth) else { return nil }
            return (thumbnail, baked)
        }.value
        guard let result else { return nil }
        let baked = result.baked

        let image = NSImage(cgImage: baked, size: NSSize(width: baked.width, height: baked.height))
        coverCache.setObject(image, forKey: key, cost: baked.width * baked.height * 4)
        if cachedThumbnail == nil {
            let thumbnail = result.thumbnail
            let thumbImage = NSImage(cgImage: thumbnail, size: NSSize(width: thumbnail.width, height: thumbnail.height))
            thumbnailCache.setObject(thumbImage, forKey: thumbnailKey, cost: thumbnail.width * thumbnail.height * 4)
        }
        return image
    }

    // ImageIO decodes straight to the target size, far cheaper than decoding full size and resizing.
    private nonisolated static func downsample(data: Data, maxPixelSize: Int) -> CGImage? {
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else { return nil }
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary)
    }

    // Artwork clipped to a 3pt rounded rect, a top-down additive glass sheen, and a 1pt inside hairline.
    // Point metrics scale by pixels-per-point to match the live-composited look.
    private nonisolated static func bake(_ image: CGImage, displayWidth: CGFloat) -> CGImage? {
        let width = image.width
        let height = image.height
        let pixelsPerPoint = CGFloat(max(width, height)) / displayWidth
        let radius = 3 * pixelsPerPoint
        let lineWidth = 1 * pixelsPerPoint
        let rect = CGRect(x: 0, y: 0, width: width, height: height)

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }

        context.interpolationQuality = .high

        context.saveGState()
        context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.clip()
        context.draw(image, in: rect)
        context.restoreGState()

        // Glass sheen: white 0.28 → 0.06 (18%) → 0 (40%), top to bottom, plusLighter.
        let sheenColors: [CGFloat] = [
            1, 1, 1, 0.28,
            1, 1, 1, 0.06,
            1, 1, 1, 0.0
        ]
        let sheenLocations: [CGFloat] = [0.0, 0.18, 0.4]
        if let gradient = CGGradient(
            colorSpace: colorSpace,
            colorComponents: sheenColors,
            locations: sheenLocations,
            count: 3
        ) {
            context.saveGState()
            context.setBlendMode(.plusLighter)
            // CoreGraphics' origin is bottom-left, so "top" is y = height.
            context.drawLinearGradient(
                gradient,
                start: CGPoint(x: 0, y: CGFloat(height)),
                end: CGPoint(x: 0, y: 0),
                options: []
            )
            context.restoreGState()
        }

        let inset = lineWidth / 2
        let borderRect = rect.insetBy(dx: inset, dy: inset)
        let borderRadius = max(0, radius - inset)
        context.setStrokeColor(CGColor(colorSpace: colorSpace, components: [1, 1, 1, 0.08])!)
        context.setLineWidth(lineWidth)
        context.addPath(CGPath(roundedRect: borderRect, cornerWidth: borderRadius, cornerHeight: borderRadius, transform: nil))
        context.strokePath()

        return context.makeImage()
    }
}

// One cover with its reflection, rotated, desaturated and shadowed by distance from the centered index.
struct CoverFlowItemView: View {
    let album: AlbumInfo
    let index: Int
    let currentIndex: Int
    let geometry: GeometryProxy
    let isInteracting: Bool
    let coverWidth: CGFloat

    // Baked cover; nil until loaded or when the album has no artwork.
    @State private var artwork: NSImage?

    init(album: AlbumInfo, index: Int, currentIndex: Int, geometry: GeometryProxy, isInteracting: Bool, coverWidth: CGFloat) {
        self.album = album
        self.index = index
        self.currentIndex = currentIndex
        self.geometry = geometry
        self.isInteracting = isInteracting
        self.coverWidth = coverWidth
        let displayWidth = AlbumArtworkLoader.bucketedWidth(coverWidth)
        _artwork = State(initialValue: AlbumArtworkLoader.cachedCover(for: album, displayWidth: displayWidth))
    }

    private var bakeID: String {
        "\(album.artworkKey)|\(Int(AlbumArtworkLoader.bucketedWidth(coverWidth)))"
    }

    private var isCenterItem: Bool {
        index == currentIndex
    }

    private var distanceFromCenter: Int {
        abs(index - currentIndex)
    }

    private var itemSaturation: Double {
        return isCenterItem ? 1.0 : max(0.5, 1.0 - (Double(distanceFromCenter) * 0.2))
    }

    private var itemBrightness: Double {
        return isCenterItem ? 0.0 : max(-0.35, -Double(distanceFromCenter) * 0.1)
    }

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 0) {
            coverImage
                .rotation3DEffect(
                    .degrees(rotationAngle),
                    axis: (x: 0, y: 1, z: 0),
                    anchor: rotationAnchor,
                    perspective: CoverFlowMetrics.perspective
                )

            // Reflection: the cover flipped and faded steeply (mostly gone by ~40% of its height), brighter and taller
            // for closer items. Flip and fade happen before the 3D rotation, which uses the cover's angle with its
            // pivot at the cover's vertical center, so the reflection foreshortens like the cover and shares its
            // bottom edge instead of tilting about its own center.
            coverImage
                .scaleEffect(x: 1, y: -1) // flip vertically
                .mask(
                    LinearGradient(
                        gradient: Gradient(stops: [
                            .init(color: Color.black.opacity(isCenterItem ? 0.5 : 0.22), location: 0.0),
                            .init(color: Color.black.opacity(isCenterItem ? 0.14 : 0.05), location: 0.35),
                            .init(color: Color.black.opacity(0.0), location: 0.7)
                        ]),
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .rotation3DEffect(
                    .degrees(rotationAngle),
                    axis: (x: 0, y: 1, z: 0),
                    anchor: reflectionRotationAnchor,
                    perspective: CoverFlowMetrics.perspective
                )
        }
        .saturation(itemSaturation)
        .brightness(itemBrightness)
        .compositingGroup()
        .animation(.easeInOut(duration: 0.3), value: currentIndex)
        .task(id: bakeID) {
            let displayWidth = AlbumArtworkLoader.bucketedWidth(coverWidth)
            guard displayWidth > 0 else { return }
            if let cached = AlbumArtworkLoader.cachedCover(for: album, displayWidth: displayWidth) {
                artwork = cached
            } else {
                artwork = await AlbumArtworkLoader.cover(for: album, displayWidth: displayWidth)
            }
        }
        .focusable(false)
        .buttonStyle(PlainButtonStyle())
    }

    // The artwork, or a gradient placeholder with a music note and the album name.
    @ViewBuilder
    private var coverImage: some View {
        if let image = artwork {
            Image(nsImage: image)
                .resizable()
                .scaledToFit()
                .modifier(coverShadow)
        } else {
            RoundedRectangle(cornerRadius: 3)
                .fill(LinearGradient(
                    gradient: Gradient(colors: [
                        Color(white: 0.35),
                        Color(white: 0.18)
                    ]),
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ))
                .overlay(
                    VStack(spacing: 4) {
                        Image(systemName: "music.note")
                            .font(.system(size: 24))
                            .foregroundColor(Color(white: 0.6))
                        Text(album.name)
                            .font(.caption2)
                            .foregroundColor(Color(white: 0.7))
                            .multilineTextAlignment(.center)
                    }
                    .padding(6)
                )
                .clipShape(RoundedRectangle(cornerRadius: 3))
                .overlay(glossOverlay)
                .overlay(
                    RoundedRectangle(cornerRadius: 3)
                        .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                )
                .modifier(coverShadow)
        }
    }

    private var coverShadow: CoverShadow {
        CoverShadow(isCenter: isCenterItem)
    }

    private var glossOverlay: some View {
        LinearGradient(
            gradient: Gradient(stops: [
                .init(color: Color.white.opacity(0.28), location: 0.0),
                .init(color: Color.white.opacity(0.06), location: 0.18),
                .init(color: Color.white.opacity(0.0), location: 0.4)
            ]),
            startPoint: .top,
            endPoint: .bottom
        )
        .blendMode(.plusLighter)
        .allowsHitTesting(false)
    }

    // TODO: computed but not applied anywhere in body.
    private var scaleEffect: CGFloat {
        guard !isCenterItem else { return 1.0 }
        return max(0.65, 1.0 - CGFloat(distanceFromCenter) * 0.1)
    }

    // 0° when centered; otherwise ~65° plus up to 8° growing with distance, signed by side.
    private var rotationAngle: Double {
        guard !isCenterItem else { return 0 }
        let baseRotation = CoverFlowMetrics.baseRotation
        let extra = min(Double(distanceFromCenter - 1) * 3.0, CoverFlowMetrics.maxExtraRotation)
        let rotation = baseRotation + extra
        return index < currentIndex ? rotation : -rotation
    }

    // Centered covers pivot on their center; side covers on their inner edge so they fan out.
    private var rotationAnchor: UnitPoint {
        guard !isCenterItem else { return .center }
        let diff = index - currentIndex
        return diff < 0 ? .trailing : .leading
    }

    // Same horizontal pivot, vertically at the cover's center, half a cell above the reflection.
    private var reflectionRotationAnchor: UnitPoint {
        UnitPoint(x: rotationAnchor.x, y: -0.5)
    }
}

private struct CoverShadow: ViewModifier {
    let isCenter: Bool

    func body(content: Content) -> some View {
        content.shadow(
            color: .black.opacity(isCenter ? 0.7 : 0.4),
            radius: isCenter ? 14 : 4,
            x: 0,
            y: isCenter ? 6 : 2
        )
    }
}

// Scrub bar in the classic iTunes style (dark capsule track, oval thumb). A raw DragGesture rather than
// the system Slider so it can be fully styled.
struct ClassicCoverFlowSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var onEditingChanged: (Bool) -> Void

    var body: some View {
        track
            .accessibilityElement()
            .accessibilityLabel(Text("a11y.albumPosition"))
            .accessibilityValue(Text("a11y.positionOf \(Int(value.rounded()) + 1) \(Int(range.upperBound) + 1)"))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: value = min(range.upperBound, value.rounded() + 1)
                case .decrement: value = max(range.lowerBound, value.rounded() - 1)
                @unknown default: return
                }
            }
    }

    private var track: some View {
        GeometryReader { geo in
            let trackHeight: CGFloat = 10
            let thumbWidth: CGFloat = 36
            let thumbHeight: CGFloat = 16

            let usableWidth = geo.size.width - thumbWidth
            let percentage = (usableWidth > 0) ? (value - range.lowerBound) / (range.upperBound - range.lowerBound) : 0

            let thumbX = (thumbWidth / 2) + (usableWidth * CGFloat(percentage))
            let centerY = geo.size.height / 2

            ZStack {
                Capsule()
                    .fill(Color(white: 0.15))
                    .overlay(
                        Capsule().stroke(Color(white: 0.3), lineWidth: 1)
                    )
                    .frame(height: trackHeight)
                    .position(x: geo.size.width / 2, y: centerY)

                Capsule()
                    .fill(
                        LinearGradient(
                            gradient: Gradient(colors: [Color(white: 0.45), Color(white: 0.15)]),
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .overlay(
                        Capsule().stroke(Color.black, lineWidth: 1.5)
                    )
                    .overlay(
                        Capsule().stroke(Color(white: 0.6), lineWidth: 0.5).padding(1)
                    )
                    .frame(width: thumbWidth, height: thumbHeight)
                    .position(x: thumbX, y: centerY)
                    .shadow(color: .black.opacity(0.6), radius: 2, x: 0, y: 2)
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { drag in
                                onEditingChanged(true)
                                let newOffset = drag.location.x - (thumbWidth / 2)
                                let clampedOffset = max(0, min(newOffset, usableWidth))
                                let newPercentage = clampedOffset / usableWidth
                                value = range.lowerBound + Double(newPercentage) * (range.upperBound - range.lowerBound)
                            }
                            .onEnded { _ in
                                onEditingChanged(false)
                            }
                    )
            }
        }
        .frame(height: 24) // Comfortable hit target height
    }
}
