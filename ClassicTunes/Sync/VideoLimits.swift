import Foundation

// What an iPod's video decoder accepts. These are the Apple-documented H.264 Baseline limits per
// model family; syncing anything above them produces a file the iPod lists but cannot play.
nonisolated struct VideoLimits: Equatable {
    let maxWidth: Int
    let maxHeight: Int
    let maxVideoKbps: Int
    // H.264 level_idc (13 = level 1.3, 30 = level 3.0).
    let maxLevelIDC: Int
    let maxFPS: Double

    static let qvga = VideoLimits(maxWidth: 320, maxHeight: 240, maxVideoKbps: 768, maxLevelIDC: 13, maxFPS: 30)
    static let vga = VideoLimits(maxWidth: 640, maxHeight: 480, maxVideoKbps: 2500, maxLevelIDC: 30, maxFPS: 30)

    static let audioKbps = 96

    // Models are told apart by the family and generation text in SysInfo, because the USB product ID
    // does not separate every video-capable model from those without video.
    // nil means the model cannot play video (or is not recognised, in which case refusing is safer
    // than writing a video the firmware cannot decode).
    static func forModel(family: String, generation: String) -> VideoLimits? {
        let family = family.lowercased()
        let generation = generation.lowercased()
        let number = Int(generation.prefix { $0.isNumber })
        if family.contains("classic") { return .vga }
        if family.contains("nano") {
            // The 1st and 2nd generation have no video; the 6th and 7th have no video playback either.
            switch number {
            case 3, 4: return .qvga
            case 5: return .vga
            default: return nil
            }
        }
        if family.contains("video") { return .qvga }
        // The 5th and 5.5th generation iPods report their family as plain "iPod".
        if family == "ipod", let number, number == 5 { return .qvga }
        return nil
    }

    static func read(base: URL) -> VideoLimits? {
        let url = base.appendingPathComponent("iPod_Control/Device/SysInfo")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return parse(sysInfo: text)
    }

    static func resolve(base: URL, modelName: String?) -> VideoLimits? {
        read(base: base) ?? modelName.flatMap(forUSBModelName)
    }

    // Names are the ones iPodUSBIdentity gives, such as "iPod nano (3rd generation)" or "iPod Classic".
    static func forUSBModelName(_ name: String) -> VideoLimits? {
        guard let open = name.firstIndex(of: "("), let close = name.lastIndex(of: ")"), open < close else {
            return forModel(family: name, generation: "")
        }
        let family = name[..<open].trimmingCharacters(in: .whitespaces)
        let generation = String(name[name.index(after: open)..<close])
        return forModel(family: family, generation: generation)
    }

    static func parse(sysInfo text: String) -> VideoLimits? {
        var values: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            guard let colon = line.firstIndex(of: ":") else { continue }
            values[String(line[..<colon]).trimmingCharacters(in: .whitespaces)] =
                String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
        }
        guard let family = values["ModelFamily"], let generation = values["Generation"] else { return nil }
        return forModel(family: family, generation: generation)
    }

    // The largest even-sized frame inside the limits that keeps the source's shape.
    func fit(width: Int, height: Int) -> (width: Int, height: Int) {
        guard width > 0, height > 0 else { return (maxWidth, maxHeight) }
        let scale = min(1, Double(maxWidth) / Double(width), Double(maxHeight) / Double(height))
        return (max(2, Int(Double(width) * scale) / 2 * 2), max(2, Int(Double(height) * scale) / 2 * 2))
    }
}
