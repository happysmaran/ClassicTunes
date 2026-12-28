import SwiftUI
import AVKit

// Playback controls, now-playing display and view toggles.
struct TopToolbarView: View {
    // MARK: - Navigation & View Binding Mappings
    @Binding var isAlbumView: Bool
    @Binding var selectedSong: Song?
    @Binding var isPlaying: Bool
    
    var playPrevious: () -> Void
    var playNext: () -> Void
    
    // MARK: - Audio Properties
    @Binding var volume: Double
    // Observed here (not by the parent) so the per-second position ticks only redraw this bar.
    @ObservedObject var clock: PlaybackClock
    @Binding var playbackDuration: Double
    // A live radio stream has no length, so there is nothing to scrub or count down.
    var isLiveStream = false
    
    var onSeek: (Double) -> Void
    @Binding var isSeeking: Bool
    
    // MARK: - Queue Modification Flags
    @Binding var isShuffleEnabled: Bool
    @Binding var isRepeatEnabled: Bool
    @Binding var isRepeatOne: Bool
    @Binding var isStopped: Bool
    var onStop: () -> Void
    @Binding var isCoverFlowActive: Bool
    
    var onMiniPlayerToggle: (() -> Void)? = nil
    
    // MARK: - Input Utilities
    @Binding var searchText: String
    var searchFieldFocus: FocusState<Bool>.Binding

    var viewModeEnabled = true
    // Cover Flow needs album art, which video does not have.
    var coverFlowEnabled = true

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 12) {
            playbackControlsGroup
            volumeControl
            nowPlayingView
            viewToggleButtons
            searchField
        }
        .padding(.top, 24)
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
        .background(toolbarBackground)
        .shadow(color: .black.opacity(0.2), radius: 1, x: 0, y: 1)
        .foregroundColor(.primary)
    }

    // MARK: - Transport Control Subviews
    private var playbackControlsGroup: some View {
        HStack(spacing: 8) {
            playbackButton(icon: "backward.fill", label: String(localized: "a11y.previous", defaultValue: "Previous"), action: playPrevious)
            playbackButton(icon: isPlaying ? "pause.fill" : "play.fill", label: isPlaying ? String(localized: "a11y.pause", defaultValue: "Pause") : String(localized: "a11y.play", defaultValue: "Play")) {
                isPlaying.toggle()
            }
            playbackButton(icon: "stop.fill", label: String(localized: "a11y.stop", defaultValue: "Stop")) {
                onStop()
                isStopped = true
            }
            playbackButton(icon: "forward.fill", label: String(localized: "a11y.next", defaultValue: "Next"), action: playNext)
        }
    }

    private var volumeControl: some View {
        // Speaker glyphs flanking a groove with a round glossy knob.
        HStack(spacing: 5) {
            Image(systemName: "speaker.fill")
                .font(.system(size: 9))
                .foregroundColor(.secondary)
            ClassicVolumeSlider(value: $volume)
                .frame(width: 80)
            Image(systemName: "speaker.wave.3.fill")
                .font(.system(size: 10))
                .foregroundColor(.secondary)
        }
            .onChange(of: volume) {
                // Sentinel: -1 asks the player pipeline to recalibrate.
                onSeek(-1)
            }
    }

    // MARK: - Center LCD Display Frame
    private var nowPlayingView: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(LinearGradient(
                    gradient: Gradient(colors: [
                        Color(red: 0.88, green: 0.94, blue: 0.88),
                        Color(red: 0.76, green: 0.85, blue: 0.76)
                    ]),
                    startPoint: .top,
                    endPoint: .bottom
                ))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(0.15), radius: 1, x: 0, y: 1)
                .frame(height: 56)

            if let song = selectedSong {
                songInfoView(song)
            } else {
                Image("Icon")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 28, height: 28)
                    .saturation(0)
                    .opacity(0.9)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal)
        .padding(.vertical, 4)
        .contextMenu {
            Button("miniPlayer.openIn") {
                onMiniPlayerToggle?()
            }
        }
    }

    private func songInfoView(_ song: Song) -> some View {
        VStack(spacing: 2) {
            MarqueeText(text: song.title, maxWidth: 340)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(Color.black.opacity(0.9))
                .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.4 : 0.1), radius: 0.5, x: 0, y: 1)

            AnimatedLabel(texts: [song.artist, song.album])
                .font(.system(size: 10))
                .foregroundColor(Color.black.opacity(0.9))
                .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.4 : 0.1), radius: 0.5, x: 0, y: 1)
                .lineLimit(1)
                .truncationMode(.tail)

            if !isLiveStream {
            HStack(spacing: 6) {
                Text(formatPlaybackTime(clock.position * playbackDuration))
                ThemedScrubBar(
                    position: $clock.position,
                    isEnabled: playbackDuration > 0,
                    isSeeking: $isSeeking,
                    onSeek: onSeek
                )
                Text("-" + formatPlaybackTime(playbackDuration - clock.position * playbackDuration))
            }
            .font(.system(size: 9).monospacedDigit())
            .foregroundColor(Color.black.opacity(0.7))
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.4 : 0.1), radius: 0.5, x: 0, y: 1)
            .frame(width: 280)
            .padding(.top, 2)
            }
        }
        .padding(.horizontal)
    }

    // MARK: - View Mode & Utility Subviews
    private var viewToggleButtons: some View {
        HStack(spacing: 6) {
            toggleButton(icon: "list.bullet", label: String(localized: "a11y.view.list", defaultValue: "List view"), isActive: viewModeEnabled && !isAlbumView && !isCoverFlowActive) {
                isAlbumView = false
                isCoverFlowActive = false
            }
            .disabled(!viewModeEnabled)
            toggleButton(icon: "square.grid.2x2", label: String(localized: "a11y.view.grid", defaultValue: "Album grid"), isActive: viewModeEnabled && isAlbumView) {
                isAlbumView = true
                isCoverFlowActive = false
            }
            .disabled(!viewModeEnabled)
            toggleButton(icon: "square.stack.3d.down.forward", label: String(localized: "a11y.view.coverflow", defaultValue: "Cover Flow"), isActive: viewModeEnabled && coverFlowEnabled && isCoverFlowActive) {
                isCoverFlowActive = true
                isAlbumView = false
            }
            .disabled(!viewModeEnabled || !coverFlowEnabled)
            toggleButton(icon: "shuffle", label: String(localized: "a11y.shuffle", defaultValue: "Shuffle"), isActive: isShuffleEnabled) { isShuffleEnabled.toggle() }
            RepeatButton(isRepeatAll: $isRepeatEnabled, isRepeatOne: $isRepeatOne)
        }
    }

    private var searchField: some View {
        TextField("toolbar.search", text: $searchText)
            .textFieldStyle(.roundedBorder)
            .frame(width: 160)
            .focused(searchFieldFocus)
    }

    // MARK: - Styling & Button Builders
    private var toolbarBackground: some View {
        let isDark = colorScheme == .dark
        let gradientColors: [Color] = isDark
            ? [Color(white: 0.34), Color(white: 0.24), Color(white: 0.18)]
            : [Color(white: 0.93), Color(white: 0.80), Color(white: 0.70)]

        return ZStack {
            LinearGradient(colors: gradientColors, startPoint: .top, endPoint: .bottom)
            LinearGradient(
                colors: [Color.white.opacity(isDark ? 0.08 : 0.35), Color.white.opacity(0)],
                startPoint: .top,
                endPoint: .center
            )
        }
        .overlay(alignment: .top) {
            Rectangle().fill(Color.white.opacity(isDark ? 0.25 : 0.7)).frame(height: 1)
        }
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.black.opacity(isDark ? 0.6 : 0.4)).frame(height: 1)
        }
    }

    private func playbackButton(icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .padding(8)
                .background(
                    Circle()
                        .fill(buttonBackground)
                        .overlay(
                            Circle()
                                .stroke(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: 0.8)
                        )
                        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.3 : 0.25), radius: 1.5, x: 0, y: 1)
                        .shadow(color: Color.white.opacity(colorScheme == .dark ? 0.15 : 0.3), radius: 0.5, x: 0, y: -0.5)
                )
                .foregroundColor(.primary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var buttonBackground: AnyShapeStyle {
        if colorScheme == .dark {
            return AnyShapeStyle(Color(nsColor: .controlBackgroundColor))
        } else {
            return AnyShapeStyle(LinearGradient(
                gradient: Gradient(colors: [
                    Color(nsColor: .controlBackgroundColor).opacity(0.95),
                    Color(nsColor: .separatorColor).opacity(0.25)
                ]),
                startPoint: .top,
                endPoint: .bottom
            ))
        }
    }

    private func toggleButton(icon: String, label: String, isActive: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .foregroundStyle(isActive ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.gray))
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

// MARK: - Companion Controls

// Volume slider modelled on iTunes 8: a thin recessed groove with a round, glossy silver knob.
struct ClassicVolumeSlider: View {
    @Binding var value: Double
    // Spoken by VoiceOver; the slider is also used for settings other than volume.
    var accessibilityName = "Volume"
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { geo in
            let knob: CGFloat = 14
            let grooveHeight: CGFloat = 5
            let usableWidth = max(geo.size.width - knob, 1)
            let clamped = min(max(value, 0), 1)
            let knobX = knob / 2 + usableWidth * CGFloat(clamped)
            let isDark = colorScheme == .dark

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(LinearGradient(
                        colors: [Color.black.opacity(isDark ? 0.8 : 0.55), Color.black.opacity(isDark ? 0.5 : 0.25)],
                        startPoint: .top,
                        endPoint: .bottom
                    ))
                    .overlay(Capsule().stroke(Color.black.opacity(0.45), lineWidth: 0.5))
                    .overlay(alignment: .bottom) {
                        Capsule().fill(Color.white.opacity(isDark ? 0.15 : 0.6)).frame(height: 0.5).padding(.horizontal, 2).offset(y: 1)
                    }
                    .frame(height: grooveHeight)

                // Filled portion up to the knob, in the user's chosen theme color (the environment tint)
                Capsule()
                    .fill(.tint)
                    .overlay(Capsule().stroke(Color.black.opacity(0.25), lineWidth: 0.5))
                    .frame(width: knobX, height: grooveHeight)

                Circle()
                    .fill(LinearGradient(
                        colors: [Color(white: 1.0), Color(white: 0.78), Color(white: 0.62)],
                        startPoint: .top,
                        endPoint: .bottom
                    ))
                    .overlay(Circle().stroke(Color.black.opacity(0.55), lineWidth: 0.75))
                    .overlay(
                        Ellipse()
                            .fill(LinearGradient(
                                colors: [Color.white.opacity(0.9), Color.white.opacity(0.1)],
                                startPoint: .top,
                                endPoint: .bottom
                            ))
                            .frame(width: knob * 0.65, height: knob * 0.4)
                            .offset(y: -knob * 0.2)
                    )
                    .shadow(color: .black.opacity(0.45), radius: 1.5, x: 0, y: 1)
                    .frame(width: knob, height: knob)
                    .position(x: knobX, y: geo.size.height / 2)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        let offset = drag.location.x - knob / 2
                        value = Double(min(max(offset / usableWidth, 0), 1))
                    }
            )
        }
        .frame(height: 18)
        .accessibilityElement()
        .accessibilityLabel(accessibilityName)
        .accessibilityValue(Text("a11y.percent \(Int(value * 100))"))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: value = min(1, value + 0.1)
            case .decrement: value = max(0, value - 0.1)
            @unknown default: break
            }
        }
    }
}

struct RepeatButton: View {
    @Binding var isRepeatAll: Bool
    @Binding var isRepeatOne: Bool

    var body: some View {
        Button(action: cycleRepeatMode) {
            Group {
                if isRepeatOne {
                    ZStack(alignment: .bottomTrailing) {
                        Image(systemName: "repeat")
                            .foregroundStyle(.tint)
                        Text("1")
                            .font(.caption2)
                            .foregroundStyle(.tint)
                            .offset(x: 2, y: 2)
                    }
                } else if isRepeatAll {
                    Image(systemName: "repeat")
                        .foregroundStyle(.tint)
                } else {
                    Image(systemName: "repeat")
                        .foregroundColor(.gray)
                }
            }
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(String(localized: "a11y.repeat", defaultValue: "Repeat"))
        .accessibilityValue(isRepeatOne ? String(localized: "a11y.repeat.one", defaultValue: "One") : (isRepeatAll ? String(localized: "a11y.repeat.all", defaultValue: "All") : String(localized: "a11y.repeat.off", defaultValue: "Off")))
    }

    private func cycleRepeatMode() {
        if !isRepeatAll && !isRepeatOne {
            isRepeatAll = true
            isRepeatOne = false
        } else if isRepeatAll && !isRepeatOne {
            isRepeatAll = false
            isRepeatOne = true
        } else {
            isRepeatAll = false
            isRepeatOne = false
        }
    }
}
