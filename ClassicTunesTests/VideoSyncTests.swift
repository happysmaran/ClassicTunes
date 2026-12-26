import Foundation
import Testing
@testable import ClassicTunes

struct VideoLimitsTests {

    @Test func modelsMapToTheirDocumentedLimits() {
        #expect(VideoLimits.forModel(family: "iPod Nano", generation: "3rd Gen") == .qvga)
        #expect(VideoLimits.forModel(family: "iPod Nano", generation: "4th Gen") == .qvga)
        #expect(VideoLimits.forModel(family: "iPod Nano", generation: "5th Gen") == .vga)
        #expect(VideoLimits.forModel(family: "iPod Classic", generation: "6th Gen") == .vga)
        #expect(VideoLimits.forModel(family: "iPod", generation: "5th Gen") == .qvga)
    }

    @Test func usbModelNamesResolveWhenSysInfoIsMissing() {
        #expect(VideoLimits.forUSBModelName("iPod nano (3rd generation)") == .qvga)
        #expect(VideoLimits.forUSBModelName("iPod nano (5th generation)") == .vga)
        #expect(VideoLimits.forUSBModelName("iPod Classic") == .vga)
        #expect(VideoLimits.forUSBModelName("iPod Video (5th/5.5th generation)") == .qvga)
        #expect(VideoLimits.forUSBModelName("iPod nano (2nd generation)") == nil)
        #expect(VideoLimits.forUSBModelName("iPod shuffle (2nd generation)") == nil)
    }

    @Test func modelsWithoutVideoAreRefused() {
        #expect(VideoLimits.forModel(family: "iPod Nano", generation: "2nd Gen") == nil)
        #expect(VideoLimits.forModel(family: "iPod Nano", generation: "6th Gen") == nil)
        #expect(VideoLimits.forModel(family: "iPod Mini", generation: "2nd Gen") == nil)
        #expect(VideoLimits.forModel(family: "iPod Shuffle", generation: "3rd Gen") == nil)
    }

    @Test func sysInfoIsParsed() {
        let text = "pszSerialNumber: 7J816V2UY0P\nModelFamily: iPod Nano\nGeneration: 3rd Gen\nCapacity: 4GB\n"
        #expect(VideoLimits.parse(sysInfo: text) == .qvga)
        #expect(VideoLimits.parse(sysInfo: "Capacity: 4GB") == nil)
    }

    @Test func fitKeepsAspectAndUsesEvenSizes() {
        let limits = VideoLimits.qvga
        let wide = limits.fit(width: 1920, height: 1080)
        #expect(wide.width <= 320 && wide.height <= 240)
        #expect(wide.width % 2 == 0 && wide.height % 2 == 0)
        #expect(abs(Double(wide.width) / Double(wide.height) - 16.0 / 9.0) < 0.05)
        // Smaller sources are not enlarged.
        let small = limits.fit(width: 160, height: 120)
        #expect(small.width == 160 && small.height == 120)
    }
}

struct VideoPreparerTests {

    private func compatible() -> VideoPreparer.Facts {
        VideoPreparer.Facts(isH264Baseline: true, levelIDC: 13, width: 320, height: 240, fps: 30,
                            videoKbps: 700, audioIsPlayable: true, containerIsMP4: true)
    }

    @Test func aFileInsideTheLimitsIsCopiedAsItIs() {
        #expect(VideoPreparer.isCompatible(compatible(), limits: .qvga))
    }

    @Test func eachLimitIsEnforced() {
        var facts = compatible()
        facts.isH264Baseline = false
        #expect(!VideoPreparer.isCompatible(facts, limits: .qvga))
        facts = compatible(); facts.levelIDC = 30
        #expect(!VideoPreparer.isCompatible(facts, limits: .qvga))
        facts = compatible(); facts.width = 640
        #expect(!VideoPreparer.isCompatible(facts, limits: .qvga))
        facts = compatible(); facts.fps = 60
        #expect(!VideoPreparer.isCompatible(facts, limits: .qvga))
        facts = compatible(); facts.videoKbps = 2000
        #expect(!VideoPreparer.isCompatible(facts, limits: .qvga))
        facts = compatible(); facts.audioIsPlayable = false
        #expect(!VideoPreparer.isCompatible(facts, limits: .qvga))
        facts = compatible(); facts.containerIsMP4 = false
        #expect(!VideoPreparer.isCompatible(facts, limits: .qvga))
    }

    // Regression: a 320×180 file passed through and showed a black screen on a Nano 3G.
    @Test func sizesThatAreNotWholeMacroblocksAreConverted() {
        var facts = compatible()
        facts.height = 180
        #expect(!VideoPreparer.isCompatible(facts, limits: .qvga))
    }

    @Test func largerModelsAcceptWhatSmallerOnesRefuse() {
        var facts = compatible()
        facts.levelIDC = 30; facts.width = 640; facts.height = 480; facts.videoKbps = 2000
        #expect(!VideoPreparer.isCompatible(facts, limits: .qvga))
        #expect(VideoPreparer.isCompatible(facts, limits: .vga))
    }

    // Regression: filling the model's bitrate limit turned a 70 MB video into 220 MB.
    @Test func conversionDoesNotInflateALowBitrateSource() {
        let low = VideoPreparer.targetVideoBitsPerSecond(limits: .qvga, sourceBitsPerSecond: 175_000)
        #expect(low == 175_000)
        let high = VideoPreparer.targetVideoBitsPerSecond(limits: .qvga, sourceBitsPerSecond: 8_000_000)
        #expect(high < VideoLimits.qvga.maxVideoKbps * 1000)
        #expect(high > low)
    }

    @Test func estimatedSizeGrowsWithDuration() {
        let short = VideoPreparer.estimatedBytes(durationSeconds: 60, limits: .qvga)
        let long = VideoPreparer.estimatedBytes(durationSeconds: 600, limits: .qvga)
        #expect(long == short * 10)
        #expect(short > 0)
    }
}

struct VideoDatabaseTests {

    private func videoInput(_ title: String, kind: ClassicMediaKind = .movie) -> ClassicTrackInput {
        var input = ClassicTrackInput(title: title, location: ":iPod_Control:Music:F11:\(title.prefix(4).uppercased()).m4v")
        input.mediaKind = kind
        input.durationMS = 5_400_000
        input.sizeBytes = 120_000_000
        input.bitrateKbps = 259
        return input
    }

    private func audioInput(_ title: String) -> ClassicTrackInput {
        ClassicTrackInput(title: title, artist: "Artist", album: "Album", genre: "Rock", durationMS: 180_000,
                          sizeBytes: 4_000_000, bitrateKbps: 192,
                          location: ":iPod_Control:Music:F00:\(title.prefix(4).uppercased()).mp3")
    }

    @Test func videoRecordsCarryTheMediaTypeAndFlags() throws {
        let document = try ITunesDBTemplate.emptyDatabase(version: 0x13)
        let id = try document.addTrack(videoInput("Movie One"))
        try document.finalizeForWrite()

        let reparsed = try ITunesDBDocument(data: document.serialized())
        let track = try #require(reparsed.tracks().first { $0.id == id })
        #expect(track.isVideo)
        #expect(track.mediaType == 0x02)
        let record = try #require(reparsed.dataset(1)?.children.first)
        #expect(record.header.readLE(UInt8.self, at: 0xB1) == 1)
        #expect(record.header.readLE(UInt8.self, at: 0x194) == 1)
        #expect(record.header.readLE(UInt8.self, at: 0xA5) == 1)
        #expect(record.header.readLE(UInt8.self, at: 0xA6) == 1)
        #expect(record.header.readLE(UInt32.self, at: 0x18) == 0x4D34_5620)   // "M4V "
    }

    @Test func tvEpisodesRecordShowSeasonAndEpisode() throws {
        let document = try ITunesDBTemplate.emptyDatabase(version: 0x13)
        var input = videoInput("Pilot", kind: .tvShow)
        input.show = "Some Show"
        input.season = 2
        input.episodeNumber = 5
        input.episodeID = "205"
        _ = try document.addTrack(input)
        try document.finalizeForWrite()

        let record = try #require(try ITunesDBDocument(data: document.serialized()).dataset(1)?.children.first)
        #expect(record.header.readLE(UInt32.self, at: 0xD0) == 0x40)
        #expect(record.header.readLE(UInt32.self, at: 0xD4) == 2)
        #expect(record.header.readLE(UInt32.self, at: 0xD8) == 5)
    }

    // Regression: a video on the iPod made every later write fail.
    @Test func audioAndVideoShareADatabaseWithoutError() throws {
        let document = try ITunesDBTemplate.emptyDatabase(version: 0x13)
        _ = try document.addTrack(audioInput("Song"))
        _ = try document.addTrack(videoInput("Movie"))
        _ = try document.addTrack(audioInput("Another"))
        try document.finalizeForWrite()

        let reparsed = try ITunesDBDocument(data: document.serialized())
        try reparsed.validate()
        #expect(reparsed.tracks().count == 3)
        #expect(reparsed.tracks().filter(\.isVideo).count == 1)
        #expect(reparsed.sortTypes().allSatisfy { $0.count == 3 })
    }

    @Test func removingAVideoLeavesTheRestIntact() throws {
        let document = try ITunesDBTemplate.emptyDatabase(version: 0x13)
        _ = try document.addTrack(audioInput("Song"))
        let video = try document.addTrack(videoInput("Movie"))
        let removed = try document.removeTrack(id: video)
        #expect(removed?.isVideo == true)
        try document.finalizeForWrite()
        #expect(try ITunesDBDocument(data: document.serialized()).tracks().count == 1)
    }

    @Test func podcastsAreStillRefusedUntilTheirIndexesAreKnown() throws {
        let document = try ITunesDBTemplate.emptyDatabase(version: 0x13)
        _ = try document.addTrack(audioInput("Song"))
        let list = try #require(document.dataset(1))
        list.children[0].header.writeLE(UInt32(4), at: 0xD0)
        #expect(throws: ITunesDBError.self) { try document.finalizeForWrite() }
    }
}
