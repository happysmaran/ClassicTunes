import SwiftUI

// First-launch walkthrough so a new user gets a library, sound, and look they like before facing an empty window.
// Shown as an overlay (not a sheet) because choosing the music folder presents a file importer from ContentView,
// and macOS won't stack that importer on top of a sheet.
struct OnboardingOverlay: View {
    @AppStorage("hasCompletedOnboarding") private var hasCompleted = false
    @AppStorage("musicFolderBookmark") private var musicBookmark = Data()

    var body: some View {
        Group {
            if !hasCompleted {
                ZStack {
                    Color.black.opacity(0.35)
                        .contentShape(Rectangle())
                        .onTapGesture {}
                    OnboardingCard(finish: { hasCompleted = true })
                }
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: hasCompleted)
        .onAppear {
            // People who set up before this walkthrough existed already have a library; don't greet them like strangers.
            if !hasCompleted, !musicBookmark.isEmpty { hasCompleted = true }
        }
    }
}

private struct OnboardingCard: View {
    let finish: () -> Void

    private enum Step: Int, CaseIterable { case welcome, folders, sound, appearance, done }

    @EnvironmentObject private var appearanceManager: AppearanceManager
    @AppStorage("musicFolderBookmark") private var musicBookmark = Data()
    @AppStorage("videoFolderBookmark") private var videoBookmark = Data()
    @AppStorage("bookFolderBookmark") private var bookBookmark = Data()
    @AppStorage("isStableVolumeEnabled") private var isStableVolumeEnabled = false
    @AppStorage("isCrossfadeEnabled") private var isCrossfadeEnabled = false
    @State private var step: Step = .welcome

    private var isLast: Bool { step == .done }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 14) {
                switch step {
                case .welcome: welcome
                case .folders: folders
                case .sound: sound
                case .appearance: appearance
                case .done: done
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(28)

            Divider()
            HStack {
                if !isLast {
                    Button("onboarding.skip") { finish() }
                        .buttonStyle(.link)
                }
                Spacer()
                HStack(spacing: 6) {
                    ForEach(Step.allCases, id: \.rawValue) { dot in
                        Circle()
                            .fill(dot == step ? Color.accentColor : Color.secondary.opacity(0.3))
                            .frame(width: 6, height: 6)
                    }
                }
                .accessibilityHidden(true)
                Spacer()
                if step != .welcome {
                    Button("onboarding.back") { move(-1) }
                }
                Button(isLast ? "onboarding.finish" : "onboarding.next") {
                    if isLast { finish() } else { move(1) }
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .frame(width: 520, height: 430)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color(nsColor: .separatorColor), lineWidth: 0.5))
        .shadow(radius: 24)
        .tint(appearanceManager.themeColor)
    }

    private func move(_ delta: Int) {
        guard let next = Step(rawValue: step.rawValue + delta) else { return }
        withAnimation(.easeInOut(duration: 0.15)) { step = next }
    }

    // MARK: - Steps

    private func header(_ symbol: String, _ title: LocalizedStringKey, _ body: LocalizedStringKey) -> some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 38))
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            Text(title).font(.title2.weight(.semibold))
            Text(body)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var welcome: some View {
        VStack {
            Spacer()
            header("music.note.house", "onboarding.welcome.title", "onboarding.welcome.body")
            Spacer()
        }
    }

    private var folders: some View {
        VStack(spacing: 18) {
            header("folder", "onboarding.folders.title", "onboarding.folders.body")
            VStack(spacing: 10) {
                folderRow("onboarding.folders.music", bookmark: musicBookmark, notification: .ChooseMusicFolderRequested)
                folderRow("onboarding.folders.videos", bookmark: videoBookmark, notification: .ChooseVideoFolderRequested)
                folderRow("onboarding.folders.books", bookmark: bookBookmark, notification: .ChooseBookFolderRequested)
            }
        }
    }

    private func folderRow(_ title: LocalizedStringKey, bookmark: Data, notification: Notification.Name) -> some View {
        HStack {
            Text(title).frame(width: 70, alignment: .leading)
            Group {
                if let name = Self.folderName(for: bookmark) {
                    Text(name)
                } else {
                    Text("onboarding.folders.notSet")
                }
            }
            .lineLimit(1)
            .truncationMode(.middle)
            .foregroundStyle(.secondary)
            Spacer()
            Button("onboarding.folders.choose") {
                NotificationCenter.default.post(name: notification, object: nil)
            }
            .controlSize(.small)
        }
    }

    private static func folderName(for bookmark: Data) -> String? {
        guard !bookmark.isEmpty else { return nil }
        var stale = false
        let url = try? URL(resolvingBookmarkData: bookmark, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale)
        return url?.lastPathComponent
    }

    private var sound: some View {
        VStack(spacing: 18) {
            header("speaker.wave.2", "onboarding.sound.title", "onboarding.sound.body")
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Toggle("settings.playback.stableVolume", isOn: $isStableVolumeEnabled)
                        .onChange(of: isStableVolumeEnabled) { StableVolumeIndex.shared.resync() }
                    Text("onboarding.sound.stableVolume.help").font(.footnote).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Toggle("settings.playback.crossfade", isOn: $isCrossfadeEnabled)
                    Text("onboarding.sound.crossfade.help").font(.footnote).foregroundStyle(.secondary)
                }
                Text("onboarding.sound.equalizer.help").font(.footnote).foregroundStyle(.secondary)
            }
            .frame(maxWidth: 380, alignment: .leading)
        }
    }

    private var appearance: some View {
        VStack(spacing: 18) {
            header("paintpalette", "onboarding.appearance.title", "onboarding.appearance.body")
            VStack(spacing: 16) {
                Picker("settings.appAppearance", selection: $appearanceManager.appAppearance) {
                    Text("settings.system").tag("system")
                    Text("settings.light").tag("light")
                    Text("settings.dark").tag("dark")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .onChange(of: appearanceManager.appAppearance) { appearanceManager.applyAppearance() }

                HStack(spacing: 10) {
                    ForEach(ThemeColorOption.allCases) { option in
                        ThemeColorSwatch(option: option, isSelected: appearanceManager.themeColorName == option.rawValue) {
                            appearanceManager.themeColorName = option.rawValue
                        }
                    }
                }
            }
            .frame(maxWidth: 380)
        }
    }

    private var done: some View {
        VStack {
            Spacer()
            header("checkmark.circle", "onboarding.done.title", "onboarding.done.body")
            Spacer()
        }
    }
}
