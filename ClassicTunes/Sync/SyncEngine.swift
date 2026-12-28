import Foundation
import AppKit

extension iPodSyncEngine {

    static func defaultMode(for generation: iPodGeneration) -> SyncMode {
        generation == .classic ? .additive : .mirror
    }

    func openLibrary(for device: iPodDevice, base: URL) throws -> DeviceLibrary {
        switch device.generation {
        case .classic: return try ClassicLibrary(base: base, fallbackArtworkFormats: iPodUSBIdentity.artworkFormats(bsdName: device.bsdName), usbSerial: iPodUSBIdentity.serialNumber(bsdName: device.bsdName))
        case .shuffle3: return try ShuffleLELibrary(base: base)
        case .shuffle1, .shuffle2: return try ShuffleLibrary(base: base)
        // Writing the wrong database format can leave an iPod unreadable, so a device whose model
        // could not be determined is obviously not written to.
        case .unknown: throw SyncFailure("ClassicTunes couldn't tell which iPod model this is, so it won't write to it. Restore it in Finder first, then reconnect.")
        }
    }

    // Asks for access to the volume only when none was granted before; the grant is remembered
    // so later syncs don't interrupt the user.
    @MainActor
    func resolveAccess(for device: iPodDevice) -> URL? {
        if let url = grantedVolumeURL { return url }
        if let saved = loadPersistedAccess(for: device.bsdName) {
            grantedVolumeURL = saved
            return saved
        }
        let panel = NSOpenPanel()
        panel.message = NSLocalizedString("sync.access.messageSync", comment: "")
        panel.prompt = NSLocalizedString("sync.access.prompt", comment: "")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = device.volumeURL
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        persistAccess(for: url, bsdName: device.bsdName)
        grantedVolumeURL = url
        return url
    }

    // Drops a saved permission that no longer works so the next sync asks again.
    func forgetAccess(for device: iPodDevice) {
        UserDefaults.standard.removeObject(forKey: "iPodBookmark_\(device.bsdName)")
        grantedVolumeURL = nil
    }

    // Both sync and rollback backups are filed under the same device key.
    private func backupKey(for device: iPodDevice) -> String {
        device.bsdName.isEmpty ? device.volumeName : device.bsdName
    }

    private func identity(of song: Song) async -> String {
        SyncIdentity.make(title: song.title, artist: song.artist, album: song.album, durationMS: await ClassicBackend.durationMS(of: song))
    }

    private func setPhase(_ phase: SyncProgress.Phase) async { await MainActor.run { progress.phase = phase } }


    // Reads the device, works out what differs from `songs`, then applies only that difference
    // and writes the database once at the end.
    // `replaceExisting` re-copies songs already on the iPod, used when the conversion bitrate changed
    // because the copies on the device were made at the old setting.
    // `maxBitrateKbps`: songs encoded above it are converted to AAC at that rate before copying.
    func sync(songs: [Song], playlists: [Playlist] = [], to device: iPodDevice, mode: SyncMode? = nil, maxBitrateKbps: Int? = nil, replaceExisting: Bool = false) async {
        guard let base = resolveAccess(for: device) else {
            await setPhase(.failed(NSLocalizedString("sync.access.denied", comment: "")))
            return
        }
        await MainActor.run { progress = SyncProgress(phase: .reading, totalTracks: 0) }
        let mode = mode ?? Self.defaultMode(for: device.generation)
        SyncLog.beginSession("sync \(device.volumeName) [\(device.generation.rawValue)] mode=\(mode) songs=\(songs.count) playlists=\(playlists.count)")
        SyncLog.record("volume access: \(base.path)")
        let fm = FileManager.default
        var copied: [URL] = []
        var pipeline: ConversionPipeline?

        do {
            // Mirroring an empty selection would erase the device, which is never what an empty
            // list means.
            if mode == .mirror && songs.isEmpty { throw SyncFailure("Nothing is selected to sync.") }

            do {
                try DeviceFiles.preflight(base: base)
            } catch {
                forgetAccess(for: device)
                throw error
            }
            let library = try openLibrary(for: device, base: base)
            try library.prepareForWrite()
            SyncLog.record("device holds \(library.entries.count) tracks")

            var identities: [String] = []
            for song in songs { identities.append(await identity(of: song)) }
            var plan = SyncPlanner.plan(desired: identities, device: library.entries, mode: mode)

            var skipped: [(title: String, reason: String)] = []
            var addable: [Int] = []
            for index in plan.addIndices {
                // FLAC is converted during the copy, so the device's own format check doesn't apply to it.
                if !ConversionPipeline.mustConvert(songs[index].url), let reason = await library.rejectionReason(for: songs[index]) {
                    skipped.append((songs[index].title, reason))
                } else {
                    addable.append(index)
                }
            }
            plan.addIndices = addable
            // Songs already on the device are replaced, once, when they lack their cover or were copied at a different bitrate setting.
            let addSet = Set(addable)
            var seenRefresh = Set<String>()
            for (index, identity) in identities.enumerated() where !addSet.contains(index) && seenRefresh.insert(identity).inserted {
                if let entry = library.entries.first(where: { $0.identity == identity }),
                   replaceExisting || library.needsRefresh(entry, for: songs[index]),
                   !plan.remove.contains(entry) {
                    plan.remove.append(entry)
                    plan.addIndices.append(index)
                    plan.alreadyPresent -= 1
                }
            }
            SyncLog.record("plan: add \(plan.addIndices.count), remove \(plan.remove.count), already present \(plan.alreadyPresent), skipped \(skipped.count)")
            for item in skipped { print("iPodSync: skipped \(item.title): \(item.reason)") }

            // Checked before copying so a full device fails cleanly instead of half-way.
            var needed: Int64 = 0
            for index in plan.addIndices {
                needed += ConversionPipeline.estimatedSize(url: songs[index].url, durationMS: await ClassicBackend.durationMS(of: songs[index]), limitKbps: maxBitrateKbps)
            }
            let freed = plan.remove.reduce(Int64(0)) { $0 + DeviceFiles.fileSize(DeviceFiles.url(base: base, devicePath: $1.path)) }
            let freeSpace = DeviceFiles.availableBytes(at: base)
            if let free = freeSpace, needed > free + freed {
                let fmt = ByteCountFormatter()
                throw SyncFailure("Not enough space on the iPod: \(fmt.string(fromByteCount: needed)) needed, \(fmt.string(fromByteCount: free + freed)) available.")
            }

            if device.generation != .classic {
                setHidden(at: base.appendingPathComponent("iPod_Control", isDirectory: true))
            }
            try DatabaseBackups.save(library.databaseFiles, key: backupKey(for: device))

            await MainActor.run {
                progress.phase = .copying
                progress.totalTracks = plan.addIndices.count
            }

            // Removals come out of the database first; their files are deleted only after the
            // new database is safely written.
            for entry in plan.remove { try library.remove(entry) }
            // Old files are normally kept until the new database is written so a failure changes
            // nothing. When the old and new copies cannot coexist (replacing songs on a nearly
            // full iPod), the old ones are dropped first; an interrupted sync then leaves a
            // partial library that the next sync completes.
            if let free = freeSpace, needed > free, !plan.remove.isEmpty {
                SyncLog.record("not enough room for old and new copies together; removing old copies first")
                try library.commit()
                for entry in plan.remove { try? fm.removeItem(at: DeviceFiles.url(base: base, devicePath: entry.path)) }
                plan.remove = []
            }

            let conversions = ConversionPipeline(
                items: plan.addIndices.map { .init(index: $0, url: songs[$0].url, title: songs[$0].title) },
                limitKbps: maxBitrateKbps
            )
            pipeline = conversions
            for (position, index) in plan.addIndices.enumerated() {
                let song = songs[index]
                await MainActor.run {
                    progress.currentTrack = song.title
                    progress.completedTracks = position
                }
                var converted: URL?
                switch await conversions.outcome(at: position) {
                case .original: converted = nil
                case .converted(let url): converted = url
                case .unusable(let reason):
                    skipped.append((song.title, reason))
                    SyncLog.record("skipped \(song.title): \(reason)")
                    continue
                }
                defer { if let converted { try? fm.removeItem(at: converted) } }
                let placed = try DeviceFiles.place(song, base: base, source: converted)
                copied.append(placed.url)
                SyncLog.record("copied \(song.title) -> \(placed.devicePath) (\(placed.sizeBytes) bytes)")
                _ = try await library.add(song, identity: identities[index], placed: placed)
                await MainActor.run { progress.bytesWritten += Int64(placed.sizeBytes) }
            }

            if library.supportsPlaylists {
                var requests: [PlaylistRequest] = []
                for playlist in playlists where !playlist.isSystem && !playlist.songs.isEmpty {
                    var ids: [String] = []
                    for song in playlist.songs { ids.append(await identity(of: song)) }
                    requests.append(PlaylistRequest(name: playlist.name, identities: ids))
                }
                _ = try library.writePlaylists(requests)
            }

            await setPhase(.writing)
            try library.commit()
            SyncLog.record("database written and verified (\(library.entries.count) tracks)")
            await pipeline?.discardPending()
            copied.removeAll()
            for entry in plan.remove { try? fm.removeItem(at: DeviceFiles.url(base: base, devicePath: entry.path)) }
            let orphans = removeOrphanedFiles(base: base, keeping: library.entries, alsoKeeping: library.unmanagedPaths)
            if orphans > 0 { SyncLog.record("removed \(orphans) unreferenced music files") }

            if plan.addIndices.isEmpty, plan.alreadyPresent == 0, plan.remove.isEmpty, let first = skipped.first {
                await setPhase(.failed("No tracks could be synced. \(first.title): \(first.reason)"))
                return
            }
            await setPhase(.ejecting)
            syncFilesystem(at: device.volumeURL)
            SyncLog.record("done")
            SyncLog.flush(deviceBase: base)
            await MainActor.run {
                progress.completedTracks = progress.totalTracks
                progress.phase = .done
            }
        } catch {
            // Written last: on failure the device still holds the old database and only the files copied in this run are removed.
            for url in copied { try? fm.removeItem(at: url) }
            await pipeline?.discardPending()
            SyncLog.record("FAILED: \(error.localizedDescription) [\(error)]")
            SyncLog.flush(deviceBase: grantedVolumeURL)
            await setPhase(.failed(error.localizedDescription))
        }
    }


    func addTrack(_ song: Song, to device: iPodDevice) async throws {
        await sync(songs: [song], to: device, mode: .additive)
        if case let .failed(message) = progress.phase { throw SyncFailure(message) }
    }

    // Music files the database doesn't list. A sync that was interrupted, or a delete that
    // failed, leaves copies like this, and they take space without ever being playable. Only run
    // after the new database is written and never against an empty one, so a database that failed
    // to load can't be mistaken for "nothing is referenced".
    private func removeOrphanedFiles(base: URL, keeping entries: [DeviceEntry], alsoKeeping extra: [String] = []) -> Int {
        guard !entries.isEmpty else { return 0 }
        let fm = FileManager.default
        let kept = Set((entries.map(\.path) + extra).map { $0.lowercased() })
        let music = base.appendingPathComponent("iPod_Control/Music", isDirectory: true)
        var removed = 0
        for folder in (try? fm.contentsOfDirectory(atPath: music.path)) ?? [] where folder.hasPrefix("F") {
            let folderURL = music.appendingPathComponent(folder, isDirectory: true)
            for name in (try? fm.contentsOfDirectory(atPath: folderURL.path)) ?? [] where !name.hasPrefix(".") {
                guard !kept.contains("/iPod_Control/Music/\(folder)/\(name)".lowercased()) else { continue }
                if (try? fm.removeItem(at: folderURL.appendingPathComponent(name))) != nil { removed += 1 }
            }
        }
        return removed
    }

    // The Mac library is untouched; a database backup is saved first.
    func clearDevice(_ device: iPodDevice) async {
        guard let base = resolveAccess(for: device) else {
            await setPhase(.failed(NSLocalizedString("sync.access.denied", comment: "")))
            return
        }
        await MainActor.run { progress = SyncProgress(phase: .reading, totalTracks: 0) }
        SyncLog.beginSession("clear \(device.volumeName) [\(device.generation.rawValue)]")
        let fm = FileManager.default
        do {
            try DeviceFiles.preflight(base: base)
            let library = try openLibrary(for: device, base: base)
            try library.prepareForWrite()
            let entries = library.entries
            SyncLog.record("device holds \(entries.count) tracks")
            try DatabaseBackups.save(library.databaseFiles, key: backupKey(for: device))
            for entry in entries { try library.remove(entry) }
            await setPhase(.writing)
            try library.commit()
            SyncLog.record("database written and verified (0 tracks)")

            // Files go only after the empty database is safely written, so a failure leaves
            // songs that still play rather than records pointing at nothing.
            // Videos are not cleared, so their files and posters must stay.
            let keep = Set(library.unmanagedPaths.map { $0.lowercased() })
            let music = base.appendingPathComponent("iPod_Control/Music", isDirectory: true)
            for folder in (try? fm.contentsOfDirectory(atPath: music.path)) ?? [] where folder.hasPrefix("F") {
                let folderURL = music.appendingPathComponent(folder, isDirectory: true)
                for name in (try? fm.contentsOfDirectory(atPath: folderURL.path)) ?? []
                where !keep.contains("/iPod_Control/Music/\(folder)/\(name)".lowercased()) {
                    try? fm.removeItem(at: folderURL.appendingPathComponent(name))
                }
            }
            // The next sync builds a fresh ArtworkDB; keeping the old one would hold covers
            // for songs that no longer exist.
            let artwork = base.appendingPathComponent("iPod_Control/Artwork", isDirectory: true)
            for name in (try? fm.contentsOfDirectory(atPath: artwork.path)) ?? []
            where keep.isEmpty && (name == "ArtworkDB" || name.hasSuffix(".ithmb")) {
                try? fm.removeItem(at: artwork.appendingPathComponent(name))
            }

            await setPhase(.ejecting)
            syncFilesystem(at: device.volumeURL)
            SyncLog.record("done")
            SyncLog.flush(deviceBase: base)
            await setPhase(.done)
        } catch {
            SyncLog.record("FAILED: \(error.localizedDescription) [\(error)]")
            SyncLog.flush(deviceBase: grantedVolumeURL)
            await setPhase(.failed(error.localizedDescription))
        }
    }

    // `trackIndex` is the position in the list the UI shows, which is the library's entry order.
    func removeTrack(at trackIndex: Int, from device: iPodDevice) async throws {
        let base = grantedVolumeURL ?? device.volumeURL
        let library = try openLibrary(for: device, base: base)
        let entries = library.entries
        guard entries.indices.contains(trackIndex) else { return }
        try library.prepareForWrite()
        try DatabaseBackups.save(library.databaseFiles, key: backupKey(for: device))
        try library.remove(entries[trackIndex])
        try library.commit()
        // After the commit, so a failure leaves an orphaned file rather than a dangling record.
        try? FileManager.default.removeItem(at: DeviceFiles.url(base: base, devicePath: entries[trackIndex].path))
    }
}

// MARK: - Podcasts

// A downloaded episode ready to be copied, with the show it belongs to.
struct PodcastSyncItem {
    let episode: PodcastEpisode
    let show: PodcastShow
    let file: URL
}

extension iPodSyncEngine {
    // Speech needs far less than music, so an episode that has to be converted gets a low ceiling.
    private static let podcastConversionKbps = 96

    // Episodes are added by hand from the downloaded ones and never mirrored, so this only ever adds.
    func syncPodcasts(_ items: [PodcastSyncItem], to device: iPodDevice) async {
        guard let base = resolveAccess(for: device) else {
            await setPhase(.failed(NSLocalizedString("sync.access.denied", comment: "")))
            return
        }
        await MainActor.run { progress = SyncProgress(phase: .reading, totalTracks: 0) }
        SyncLog.beginSession("podcast sync \(device.volumeName) [\(device.generation.rawValue)] episodes=\(items.count)")
        let fm = FileManager.default
        var copied: [URL] = []
        var pipeline: ConversionPipeline?
        do {
            try DeviceFiles.preflight(base: base)
            guard device.generation == .classic, let library = try openLibrary(for: device, base: base) as? ClassicLibrary else {
                throw SyncFailure("Podcasts can't be added to this iPod.")
            }
            try library.prepareForWrite()

            let onDevice = Set(library.podcasts.map(\.podcastGUID))
            var seen = Set<String>()
            var pending: [PodcastSyncItem] = []
            var skipped: [(title: String, reason: String)] = []
            for item in items where !onDevice.contains(item.episode.id) && seen.insert(item.episode.id).inserted {
                let stand = Song(url: item.file, title: item.episode.title, artist: item.show.author, album: item.show.title, genre: "Podcast")
                if !ConversionPipeline.mustConvert(item.file), let reason = await library.rejectionReason(for: stand) {
                    skipped.append((item.episode.title, reason))
                } else {
                    pending.append(item)
                }
            }
            SyncLog.record("plan: add \(pending.count) episodes, already present \(items.count - pending.count - skipped.count), skipped \(skipped.count)")

            // Checked before copying so a full iPod fails at once.
            var needed: Int64 = 0
            for item in pending {
                let milliseconds = UInt32(clamping: Int((item.episode.duration ?? 0) * 1000))
                needed += await ConversionPipeline.estimatedSize(url: item.file, durationMS: milliseconds, limitKbps: Self.podcastConversionKbps)
            }
            if let free = DeviceFiles.availableBytes(at: base), needed > free {
                let fmt = ByteCountFormatter()
                throw SyncFailure("Not enough space on the iPod: \(fmt.string(fromByteCount: needed)) needed, \(fmt.string(fromByteCount: free)) available.")
            }

            try DatabaseBackups.save(library.databaseFiles, key: backupKey(for: device))
            await MainActor.run {
                progress.phase = .copying
                progress.totalTracks = pending.count
            }

            // One cover per show, fetched once; a show without a reachable cover simply has none.
            var covers: [UUID: Data] = [:]
            for item in pending where covers[item.show.id] == nil {
                guard let url = item.show.artworkURL.flatMap(URL.init(string:)),
                      let (data, _) = try? await URLSession.shared.data(from: url) else { continue }
                covers[item.show.id] = data
            }

            let conversions = ConversionPipeline(
                items: pending.enumerated().map { .init(index: $0.offset, url: $0.element.file, title: $0.element.episode.title) },
                limitKbps: Self.podcastConversionKbps
            )
            pipeline = conversions
            var added = 0
            for (position, item) in pending.enumerated() {
                await MainActor.run {
                    progress.currentTrack = item.episode.title
                    progress.completedTracks = position
                }
                var converted: URL?
                switch await conversions.outcome(at: position) {
                case .original: converted = nil
                case .converted(let url): converted = url
                case .unusable(let reason):
                    skipped.append((item.episode.title, reason))
                    SyncLog.record("skipped \(item.episode.title): \(reason)")
                    continue
                }
                defer { if let converted { try? fm.removeItem(at: converted) } }
                let stand = Song(url: item.file, title: item.episode.title, artist: item.show.author, album: item.show.title, genre: "Podcast")
                let placed = try DeviceFiles.place(stand, base: base, source: converted)
                copied.append(placed.url)
                SyncLog.record("copied \(item.episode.title) -> \(placed.devicePath) (\(placed.sizeBytes) bytes)")
                try await library.addPodcast(item.episode, show: item.show, placed: placed, cover: covers[item.show.id])
                added += 1
                await MainActor.run { progress.bytesWritten += Int64(placed.sizeBytes) }
            }

            if added == 0, let first = skipped.first {
                throw SyncFailure("No episodes could be added. \(first.title): \(first.reason)")
            }
            await setPhase(.writing)
            try library.commit()
            SyncLog.record("database written and verified")
            await pipeline?.discardPending()
            copied.removeAll()
            await setPhase(.ejecting)
            syncFilesystem(at: device.volumeURL)
            SyncLog.record("done")
            SyncLog.flush(deviceBase: base)
            await MainActor.run {
                progress.completedTracks = progress.totalTracks
                progress.phase = .done
            }
        } catch {
            for url in copied { try? fm.removeItem(at: url) }
            await pipeline?.discardPending()
            SyncLog.record("FAILED: \(error.localizedDescription) [\(error)]")
            SyncLog.flush(deviceBase: grantedVolumeURL)
            await setPhase(.failed(error.localizedDescription))
        }
    }

    func removePodcast(id: UInt32, from device: iPodDevice) async throws {
        let base = grantedVolumeURL ?? device.volumeURL
        guard let library = try openLibrary(for: device, base: base) as? ClassicLibrary else { return }
        try library.prepareForWrite()
        try DatabaseBackups.save(library.databaseFiles, key: backupKey(for: device))
        guard let path = try library.removePodcast(id: id) else { return }
        try library.commit()
        // After the commit, so a failure leaves an orphaned file rather than a dangling record.
        try? FileManager.default.removeItem(at: DeviceFiles.url(base: base, devicePath: path))
    }
}

// MARK: - Video

extension iPodSyncEngine {
    // Videos are added by hand from the Mac's video library and never mirrored, so this only ever adds.
    func syncVideos(_ items: [VideoItem], to device: iPodDevice) async {
        guard let base = resolveAccess(for: device) else {
            await setPhase(.failed(NSLocalizedString("sync.access.denied", comment: "")))
            return
        }
        await MainActor.run { progress = SyncProgress(phase: .reading, totalTracks: 0) }
        SyncLog.beginSession("video sync \(device.volumeName) [\(device.generation.rawValue)] videos=\(items.count)")
        let fm = FileManager.default
        var copied: [URL] = []
        do {
            guard device.generation == .classic, let limits = VideoLimits.resolve(base: base, modelName: device.modelName) else {
                throw SyncFailure(NSLocalizedString("video.sync.unsupported", comment: ""))
            }
            try DeviceFiles.preflight(base: base)
            guard let library = try openLibrary(for: device, base: base) as? ClassicLibrary else {
                throw SyncFailure(NSLocalizedString("video.sync.unsupported", comment: ""))
            }
            try library.prepareForWrite()

            let onDevice = Set(library.videos.map { ClassicLibrary.videoIdentity(title: $0.title, durationMS: $0.durationMS) })
            var seen = Set<String>()
            let pending = items.filter {
                let identity = ClassicLibrary.videoIdentity(title: $0.title, durationMS: UInt32(clamping: Int($0.duration * 1000)))
                return !onDevice.contains(identity) && seen.insert(identity).inserted
            }
            SyncLog.record("plan: add \(pending.count) videos, already present \(items.count - pending.count)")

            // Checked before the slow re-encode so a full iPod fails at once.
            let needed = pending.reduce(Int64(0)) { total, item in
                let source = DeviceFiles.fileSize(item.url)
                return total + min(source, VideoPreparer.estimatedBytes(durationSeconds: item.duration, limits: limits))
            }
            if let free = DeviceFiles.availableBytes(at: base), needed > free {
                let fmt = ByteCountFormatter()
                throw SyncFailure("Not enough space on the iPod: \(fmt.string(fromByteCount: needed)) needed, \(fmt.string(fromByteCount: free)) available.")
            }

            try DatabaseBackups.save(library.databaseFiles, key: backupKey(for: device))
            await MainActor.run {
                progress.phase = .copying
                progress.totalTracks = pending.count
            }

            let engine = self
            for (position, item) in pending.enumerated() {
                await MainActor.run {
                    progress.currentTrack = item.title
                    progress.completedTracks = position
                    progress.itemFraction = 0
                }
                let prepared = try await VideoPreparer.prepare(item.url, limits: limits) { fraction in
                    Task { @MainActor in engine.progress.itemFraction = fraction }
                }
                defer { if prepared.isTemporary { try? fm.removeItem(at: prepared.url) } }

                let stand = Song(url: item.url, title: item.title, artist: "", album: "", genre: "")
                let placed = try DeviceFiles.place(stand, base: base, source: prepared.url, fileExtension: "m4v")
                copied.append(placed.url)
                SyncLog.record("copied \(item.title) -> \(placed.devicePath) (\(placed.sizeBytes) bytes, re-encoded: \(prepared.isTemporary))")

                let durationMS = UInt32(clamping: Int(item.duration * 1000))
                let kbps = item.duration > 0 ? UInt32(clamping: Int(Double(placed.sizeBytes) * 8 / 1000 / item.duration)) : 0
                let poster = await Self.posterJPEG(for: item)
                try library.addVideo(item, placed: placed, durationMS: durationMS, bitrateKbps: kbps, poster: poster)
                await MainActor.run { progress.bytesWritten += Int64(placed.sizeBytes) }
            }

            await setPhase(.writing)
            try library.commit()
            SyncLog.record("database written and verified")
            copied.removeAll()
            await setPhase(.ejecting)
            syncFilesystem(at: device.volumeURL)
            SyncLog.record("done")
            SyncLog.flush(deviceBase: base)
            await MainActor.run {
                progress.itemFraction = 0
                progress.completedTracks = progress.totalTracks
                progress.phase = .done
            }
        } catch {
            for url in copied { try? fm.removeItem(at: url) }
            SyncLog.record("FAILED: \(error.localizedDescription) [\(error)]")
            SyncLog.flush(deviceBase: grantedVolumeURL)
            await setPhase(.failed(error.localizedDescription))
        }
    }

    func removeVideo(id: UInt32, from device: iPodDevice) async throws {
        let base = grantedVolumeURL ?? device.volumeURL
        guard let library = try openLibrary(for: device, base: base) as? ClassicLibrary else { return }
        try library.prepareForWrite()
        try DatabaseBackups.save(library.databaseFiles, key: backupKey(for: device))
        guard let path = try library.removeVideo(id: id) else { return }
        try library.commit()
        // After the commit, so a failure leaves an orphaned file rather than a dangling record.
        try? FileManager.default.removeItem(at: DeviceFiles.url(base: base, devicePath: path))
    }

    func removePlaylists(ids: [UInt64], from device: iPodDevice) async throws {
        let base = grantedVolumeURL ?? device.volumeURL
        guard let library = try openLibrary(for: device, base: base) as? ClassicLibrary else { return }
        try library.prepareForWrite()
        try DatabaseBackups.save(library.databaseFiles, key: backupKey(for: device))
        guard try library.removePlaylists(ids: ids) > 0 else { return }
        try library.commit()
    }

    @MainActor
    private static func posterJPEG(for item: VideoItem) async -> Data? {
        guard let image = await VideoThumbnails.shared.image(for: item),
              let tiff = image.tiffRepresentation else { return nil }
        return NSBitmapImageRep(data: tiff)?.representation(using: .jpeg, properties: [.compressionFactor: 0.85])
    }
}
