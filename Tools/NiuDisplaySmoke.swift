import Foundation

/// Pure settings checks for NIU Wi-Fi sizing and saved display margins.
///
/// macOS run command (no app target, no third-party dependencies):
///   swiftc -swift-version 5 Sources/TDSCarKitCore/Localization.swift \
///     App/DisplayViewArea.swift Tools/NiuDisplaySmoke.swift -o /tmp/niu-display-smoke
///   /tmp/niu-display-smoke
@main
struct NiuDisplaySmoke {
    static func main() {
        let suite = "CarWithin.NiuDisplaySmoke"
        guard let defaults = UserDefaults(suiteName: suite) else { preconditionFailure("无法创建测试 UserDefaults") }
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        resolutionPersistence(defaults)
        validationBounds()
        sourceCanvas()
        presets(defaults)
        packetVectors()
        margins(defaults)
        print("NIU display smoke passed: legacy width-only, presets/mode, packet lengths/CRC/NX2025, source canvas and margins")
    }

    /// Old versions wrote only `niuVideo.width`; the three NX presets must survive, anything else falls back.
    private static func resolutionPersistence(_ defaults: UserDefaults) {
        defaults.removePersistentDomain(forName: "CarWithin.NiuDisplaySmoke")
        defaults.set(800, forKey: "niuVideo.width")
        precondition(NiuResolution.load(defaults: defaults) == .w800)
        defaults.removeObject(forKey: "niuVideo.height")
        defaults.set(720, forKey: "niuVideo.width")
        precondition(NiuResolution.load(defaults: defaults) == .w720)
        defaults.set(640, forKey: "niuVideo.width")
        precondition(NiuResolution.load(defaults: defaults) == .w640)
        for malformed in [1234, 801, 100, 0, 5000] {
            defaults.set(malformed, forKey: "niuVideo.width")
            defaults.removeObject(forKey: "niuVideo.height")
            precondition(NiuResolution.load(defaults: defaults) == .w800, "legacy width \(malformed) must fall back")
        }

        let custom = NiuResolution(width: 1024, height: 600)
        custom.save(defaults: defaults)
        precondition(NiuResolution.load(defaults: defaults) == custom)
        NiuResolution.w480.save(defaults: defaults)
        precondition(NiuResolution.load(defaults: defaults) == .w480)
        NiuResolution.w192.save(defaults: defaults)
        precondition(NiuResolution.load(defaults: defaults) == .w192, "480×192 must persist")
        NiuResolution.w336.save(defaults: defaults)
        precondition(NiuResolution.load(defaults: defaults) == .w336, "800×336 must persist")

        // Height without a width is malformed and must not resurrect a half-written selection.
        defaults.removeObject(forKey: "niuVideo.width")
        defaults.set(600, forKey: "niuVideo.height")
        precondition(NiuResolution.load(defaults: defaults) == .w800)

        // A valid width plus an invalid stored height also falls back.
        defaults.set(1024, forKey: "niuVideo.width")
        defaults.set(601, forKey: "niuVideo.height")
        precondition(NiuResolution.load(defaults: defaults) == .w800)
        defaults.set(3000, forKey: "niuVideo.width")
        defaults.set(2000, forKey: "niuVideo.height")
        precondition(NiuResolution.load(defaults: defaults) == .w800)
        defaults.set(240, forKey: "niuVideo.width")
        defaults.set(724, forKey: "niuVideo.height")
        precondition(NiuResolution.load(defaults: defaults) == .w800)
    }

    private static func validationBounds() {
        for (width, height) in [(240, 240), (240, 720), (640, 1920), (1920, 1080), (800, 480), (800, 336), (1024, 600), (480, 272), (480, 192), (360, 360), (320, 240)] {
            precondition(NiuResolution.valid(width: width, height: height), "\(width)×\(height) should be valid")
            precondition(NiuResolution.validationMessage(width: width, height: height) == nil)
        }
        let invalid = [
            (238, 240), (240, 238), (1922, 240), (240, 1922), (800, 481), (801, 480),
            (240, 721), (721, 240), (1920, 1082), (1082, 1920), (2000, 1000),
            (480, 190), (482, 192), (478, 192), (240, 0), (0, 240), (-240, 240), (240, -240)
        ]
        for (width, height) in invalid {
            precondition(!NiuResolution.valid(width: width, height: height), "\(width)×\(height) should be rejected")
            precondition(NiuResolution.validationMessage(width: width, height: height) != nil)
        }
        // Exactly 3:1 is allowed; 3:1 plus one even pixel on the long side is not.
        precondition(NiuResolution.valid(width: 240, height: 720))
        precondition(!NiuResolution.valid(width: 240, height: 722))
        // Area boundary: 1920×1080 passes, one more row does not.
        precondition(NiuResolution.valid(width: 1920, height: 1080))
        precondition(!NiuResolution.valid(width: 1920, height: 1082))
    }

    private static func sourceCanvas() {
        for resolution in [NiuResolution.w336, .w800, .w720, .w640, .w1024] {
            let canvas = resolution.sourceCanvas
            precondition(canvas.width == resolution.width && canvas.height == resolution.height, "\(resolution.title) needs no upscale")
        }
        let scaled: [(NiuResolution, Int, Int)] = [
            (.w192, 960, 384),
            (.w480, 960, 544),
            (.w360, 360, 360),
            (.w320, 640, 480),
            (NiuResolution(width: 240, height: 240), 480, 480)
        ]
        for (resolution, width, height) in scaled {
            let canvas = resolution.sourceCanvas
            precondition(canvas.width == width && canvas.height == height, "\(resolution.title) source must be \(width)×\(height)")
            precondition(canvas.width >= DisplayViewArea.minimumSide)
            precondition(canvas.height >= DisplayViewArea.minimumSide)
            precondition(canvas.width % 2 == 0 && canvas.height % 2 == 0)
        }
        precondition(NiuResolution(width: 0, height: 0).sourceCanvas == (0, 0))
    }

    /// Four Android official presets must stay in the documented order, map to their sending size,
    /// keep a 960×384 CarPlay source for 480×192, and persist the selected mode.
    private static func presets(_ defaults: UserDefaults) {
        defaults.removePersistentDomain(forName: "CarWithin.NiuDisplaySmoke")
        precondition(NiuPreset.androidCases == [.nxtHyper336, .niuOS800x480, .niuOS480x192, .niuOS1024x600])
        precondition(NiuResolution.androidPresets == NiuPreset.androidCases.compactMap(\.resolution))
        let expected: [(NiuPreset, NiuResolution, Int, Int)] = [
            (.nxtHyper336, .w336, 800, 336),
            (.niuOS800x480, .w800, 800, 480),
            (.niuOS480x192, .w192, 960, 384),
            (.niuOS1024x600, .w1024, 1024, 600)
        ]
        for (preset, resolution, width, height) in expected {
            precondition(preset.isAndroidOfficial)
            precondition(preset.resolution == resolution, "\(preset) resolution mismatch")
            let canvas = resolution.sourceCanvas
            precondition(canvas.width == width && canvas.height == height, "\(preset) source canvas must be \(width)×\(height)")
            NiuPresetStore.save(preset, defaults: defaults)
            precondition(NiuPresetStore.load(defaults: defaults, resolution: .w800) == preset,
                         "\(preset) must survive reload")
            precondition(NiuPresetStore.load(defaults: defaults, resolution: .w192) == preset,
                         "\(preset) must not depend on the stored size after reload")
        }
        precondition(NiuPreset.legacyNX.resolution == nil)
        precondition(NiuPreset.custom.resolution == nil)
        precondition(NiuPreset.experimentalCases == [.nx2025Experimental])
        precondition(!NiuPreset.nx2025Experimental.isAndroidOfficial)
        precondition(NiuPreset.nx2025Experimental.usesNX2025Framing)
        precondition(NiuPreset.nx2025Experimental.usesTwoSecondKeyframes)
        precondition(NiuPreset.nx2025Experimental.resolution == .w800)
        precondition(NiuPreset.nx2025Experimental.viewAreaVariant(resolution: .w800)
                     != NiuPreset.niuOS800x480.viewAreaVariant(resolution: .w800))
        NiuPresetStore.save(.nx2025Experimental, defaults: defaults)
        precondition(NiuPresetStore.load(defaults: defaults, resolution: .w800) == .nx2025Experimental)

        // Old installs without a mode key infer legacy NX for 800×480/720×432/640×384, custom otherwise.
        defaults.removeObject(forKey: NiuPresetStore.key)
        precondition(NiuPresetStore.load(defaults: defaults, resolution: .w800) == .legacyNX)
        defaults.removeObject(forKey: NiuPresetStore.key)
        precondition(NiuPresetStore.load(defaults: defaults, resolution: .w720) == .legacyNX)
        defaults.removeObject(forKey: NiuPresetStore.key)
        precondition(NiuPresetStore.load(defaults: defaults, resolution: .w1024) == .custom)
        defaults.removeObject(forKey: NiuPresetStore.key)
        precondition(NiuPresetStore.load(defaults: defaults, resolution: .w192) == .custom)
    }

    private static func packetVectors() {
        let accessUnit = hexBytes("0000000165")
        let standard = NiuPacketBuilder.standardPackets(for: accessUnit, checksum: true)
        precondition(standard.count == 1)
        precondition(standard[0] == hexBytes("5aa50015030500000000000000000500000000000165c65196"),
                     "standard CRC packet vector mismatch")
        precondition(uint16(standard[0], at: 2) == 21)
        precondition(standard[0].count == 4 + 21)

        let legacy = NiuPacketBuilder.standardPackets(for: accessUnit, checksum: false)
        precondition(legacy[0] == hexBytes("5aa50015030500000000000000000500000000000165000096"),
                     "legacy trailer must stay 00 00 96")

        var slicedBase = Data([0xee])
        slicedBase.append(contentsOf: accessUnit)
        let sliced = slicedBase[1...]
        precondition(NiuPacketBuilder.standardPackets(for: sliced, checksum: true)[0] == standard[0],
                     "packet builder must honor a non-zero startIndex")

        for (hex, expected) in [("5aa50006050700", UInt16(0x3468)),
                                ("5aa50006050800", UInt16(0x60b2)),
                                ("5aa5000a05090000000001", UInt16(0x1cd3)),
                                ("5aa50015030500000000000000000500000000000165", UInt16(0xc651))] {
            precondition(NiuPacketBuilder.crc16(hexBytes(hex)) == expected, "CRC vector \(hex) mismatch")
        }

        let standard4096 = NiuPacketBuilder.standardPackets(for: Data(repeating: 0x5a, count: 4096), checksum: false)
        precondition(standard4096.count == 1)
        precondition(uint16(standard4096[0], at: 2) == 4112)
        precondition(standard4096[0].count == 4 + 4112)

        let standard4097 = NiuPacketBuilder.standardPackets(for: Data(repeating: 0x5a, count: 4097), checksum: false)
        precondition(standard4097.count == 2)
        precondition(uint16(standard4097[0], at: 2) == 4112)
        precondition(uint16(standard4097[1], at: 2) == 17)
        precondition(standard4097.allSatisfy { $0.count == 4 + Int(uint16($0, at: 2)) })

        let nx = NiuPacketBuilder.nx2025Packets(for: accessUnit, timestampMilliseconds: 0x1234_5678)
        precondition(nx.count == 1)
        precondition(nx[0] == hexBytes("5aa500150305123456784c0000000500000000000000016596"),
                     "2025 NX packet vector mismatch")
        precondition(uint16(nx[0], at: 2) == 21)
        precondition(nx[0].count == 4 + 21)

        let truncated = NiuPacketBuilder.nx2025Packets(for: accessUnit, timestampMilliseconds: 0x1_0000_0001)
        precondition(uint32(truncated[0], at: 6) == 1, "timestamp must truncate to low 32 bits")

        let nx4096 = NiuPacketBuilder.nx2025Packets(for: Data(repeating: 0x5a, count: 4096),
                                                    timestampMilliseconds: 0x1_0000_0001)
        precondition(nx4096.count == 1)
        precondition(uint32(nx4096[0], at: 6) == 1)
        precondition(uint16(nx4096[0], at: 2) == 4112)
        precondition(nx4096[0].count == 4 + 4112)

        let nx4097 = NiuPacketBuilder.nx2025Packets(for: Data(repeating: 0x5a, count: 4097),
                                                    timestampMilliseconds: 0x1_2345_6789)
        precondition(nx4097.count == 2)
        precondition(uint32(nx4097[0], at: 6) == 0x2345_6789)
        precondition(uint32(nx4097[0], at: 11) == 4097)
        precondition(uint32(nx4097[1], at: 6) == 0x2345_6789)
        precondition(uint32(nx4097[1], at: 11) == 4097)
        precondition(uint32(nx4097[0], at: 15) == 0)
        precondition(uint32(nx4097[1], at: 15) == 4096)
        precondition(uint16(nx4097[0], at: 2) == 4112)
        precondition(uint16(nx4097[1], at: 2) == 17)
        precondition(nx4097.allSatisfy { $0.count == 4 + Int(uint16($0, at: 2)) })
        precondition(nx4097[1][19] == 0x5a && nx4097[1].last == 0x96)
    }

    private static func uint16(_ data: Data, at offset: Int) -> UInt16 {
        let base = data.startIndex + offset
        return UInt16(data[base]) << 8 | UInt16(data[base + 1])
    }

    private static func uint32(_ data: Data, at offset: Int) -> UInt32 {
        let base = data.startIndex + offset
        return UInt32(data[base]) << 24 | UInt32(data[base + 1]) << 16
            | UInt32(data[base + 2]) << 8 | UInt32(data[base + 3])
    }

    private static func hexBytes(_ text: String) -> Data {
        var result = Data()
        var index = text.startIndex
        while index < text.endIndex {
            let end = text.index(index, offsetBy: 2, limitedBy: text.endIndex) ?? text.endIndex
            guard let byte = UInt8(text[index..<end], radix: 16) else {
                preconditionFailure("invalid hex \(text)")
            }
            result.append(byte)
            index = end
        }
        return result
    }

    private static func margins(_ defaults: UserDefaults) {
        defaults.removePersistentDomain(forName: "CarWithin.NiuDisplaySmoke")
        // Android official presets default to full screen and never inherit the legacy 48 px top margin.
        for instrument in ["800x336", "800x480", "480x192", "1024x600"] {
            precondition(DisplayViewArea.load(output: 63, instrument: instrument, defaults: defaults) == .full,
                         "\(instrument) must default to full screen")
        }
        // First legacy NX load applies the verified 48 px top margin once.
        precondition(DisplayViewArea.load(output: 63, defaults: defaults) == DisplayViewArea(top: 48))
        precondition(DisplayViewArea.load(output: 63, defaults: defaults) == DisplayViewArea(top: 48))

        // Non-legacy NIU sizes are stored separately and default to full screen.
        let instrument = "480x272"
        precondition(DisplayViewArea.load(output: 63, instrument: instrument, defaults: defaults) == .full)
        DisplayViewArea(top: 8, bottom: 4).save(output: 63, instrument: instrument, defaults: defaults)
        precondition(DisplayViewArea.load(output: 63, instrument: instrument, defaults: defaults) == DisplayViewArea(top: 8, bottom: 4))
        // The legacy NX margins are untouched by a size-specific save.
        precondition(DisplayViewArea.load(output: 63, defaults: defaults) == DisplayViewArea(top: 48))

        // Restoring the size-specific area to full removes its key and reloads as full.
        DisplayViewArea.full.save(output: 63, instrument: instrument, defaults: defaults)
        precondition(DisplayViewArea.load(output: 63, instrument: instrument, defaults: defaults) == .full)

        // Unrelated outputs keep their own defaults and none gains NIU's top margin.
        precondition(DisplayViewArea.load(output: 46, defaults: defaults) == DisplayViewArea(bottom: 30))
        precondition(DisplayViewArea.load(output: 46, instrument: "x", defaults: defaults) == DisplayViewArea(bottom: 30))
        precondition(DisplayViewArea.load(output: 1, defaults: defaults) == .full)

        // Upstream 800NK Advanced default and per-instrument override stay intact.
        precondition(DisplayViewArea.load(output: 67, defaults: defaults) == DisplayViewArea(top: 22))
        DisplayViewArea(top: 30).save(output: 67, instrument: "nwt150", defaults: defaults)
        precondition(DisplayViewArea.load(output: 67, instrument: "nwt150", defaults: defaults) == DisplayViewArea(top: 30))
        precondition(DisplayViewArea.load(output: 67, defaults: defaults) == DisplayViewArea(top: 22))
    }
}
