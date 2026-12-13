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
        margins(defaults)
        print("NIU display smoke passed: legacy width-only, size persistence, four Android presets/mode, validation, source canvas and margins")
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

    private static func margins(_ defaults: UserDefaults) {
        defaults.removePersistentDomain(forName: "CarWithin.NiuDisplaySmoke")
        // Android official presets default to full screen and never inherit the legacy 48 px top margin.
        for variant in ["800x336", "800x480", "480x192", "1024x600"] {
            precondition(DisplayViewArea.load(output: 63, variant: variant, defaults: defaults) == .full,
                         "\(variant) must default to full screen")
        }
        // First legacy NX load applies the verified 48 px top margin once.
        precondition(DisplayViewArea.load(output: 63, defaults: defaults) == DisplayViewArea(top: 48))
        precondition(DisplayViewArea.load(output: 63, defaults: defaults) == DisplayViewArea(top: 48))

        // Non-legacy NIU sizes are stored separately and default to full screen.
        let variant = "480x272"
        precondition(DisplayViewArea.load(output: 63, variant: variant, defaults: defaults) == .full)
        DisplayViewArea(top: 8, bottom: 4).save(output: 63, variant: variant, defaults: defaults)
        precondition(DisplayViewArea.load(output: 63, variant: variant, defaults: defaults) == DisplayViewArea(top: 8, bottom: 4))
        // The legacy NX margins are untouched by a size-specific save.
        precondition(DisplayViewArea.load(output: 63, defaults: defaults) == DisplayViewArea(top: 48))

        // Restoring the size-specific area to full removes its key and reloads as full.
        DisplayViewArea.full.save(output: 63, variant: variant, defaults: defaults)
        precondition(DisplayViewArea.load(output: 63, variant: variant, defaults: defaults) == .full)

        // Unrelated outputs keep their own defaults and none gains NIU's top margin.
        precondition(DisplayViewArea.load(output: 46, defaults: defaults) == DisplayViewArea(bottom: 30))
        precondition(DisplayViewArea.load(output: 46, variant: "x", defaults: defaults) == .full)
        precondition(DisplayViewArea.load(output: 1, defaults: defaults) == .full)
    }
}
