import Foundation

/// Pure settings checks for NIU Wi-Fi sizing, saved display margins, preset video defaults,
/// fragment formats, the auto-refresh millisecond-to-second schedule, dynamic (10–60 FPS)
/// pacing and automatic CarPlay source-frame-rate resolution.
///
/// macOS run command (no app target, no third-party dependencies):
///   swiftc -parse-as-library -swift-version 5 Sources/TDSCarKitCore/Localization.swift \
///     App/DisplayViewArea.swift Tools/NiuDisplaySmoke.swift -o "$RUNNER_TEMP/niu-display-smoke"
///   "$RUNNER_TEMP/niu-display-smoke"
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
        presetDefaults()
        independentSettings(defaults)
        bluetoothServiceIdentification()
        bluetoothCharacteristicRoles()
        navigationBindingValidator()
        bluetoothSettings()
        localDashboardProfile()
        spsEditing()
        autoRefreshSchedule()
        autoFrameRateSchedule()
        sourceFrameRateResolver()
        packetVectors()
        margins(defaults)
        print("NIU display smoke passed: standard presets/migrations, 800×260 iOS preset + 1600×520 canvas, 60/6 defaults, independent keyframe/format/checksum/SPS settings, NIU BLE service mapping, notify/TX roles, navigation binding, 16 BLE settings/local dashboard, auto-refresh seconds, dynamic frame-rate pacing (10–60: idle/change/burst/decay/source cap), automatic source-frame-rate resolution, both wire formats and margins")
    }

    /// Old versions wrote only `niuVideo.width`; the three old widths must survive, anything else falls back.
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
        NiuResolution.w260.save(defaults: defaults)
        precondition(NiuResolution.load(defaults: defaults) == .w260, "800×260 must persist")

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
        precondition(NiuResolution.load(defaults: defaults) == NiuResolution(width: 240, height: 724))
        // Wide and tall custom sizes must both survive a reload.
        let wide = NiuResolution(width: 724, height: 240)
        wide.save(defaults: defaults)
        precondition(NiuResolution.load(defaults: defaults) == wide)
    }

    private static func validationBounds() {
        for (width, height) in [(240, 240), (240, 720), (640, 1920), (1920, 1080), (800, 260), (800, 480), (800, 336), (1024, 600), (480, 272), (480, 192), (360, 360), (320, 240)] {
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
        // Wide and tall dashboards are allowed; pixel, even-size and area bounds still apply.
        precondition(NiuResolution.valid(width: 240, height: 720))
        precondition(NiuResolution.valid(width: 240, height: 722))
        precondition(NiuResolution.valid(width: 722, height: 240))
        precondition(NiuResolution.valid(width: 1920, height: 240))
        precondition(NiuResolution.valid(width: 240, height: 1920))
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
            (.w260, 1600, 520),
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

    /// Four standard presets must stay in the documented order, map to their sending size,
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
        precondition(NiuPreset.custom.resolution == nil)
        precondition(NiuPreset.custom.viewAreaVariant(resolution: .w800) == Optional("800x480"))

        // 小牛 iOS 车型预设：800×260 是全新安装默认值但不是 Android 官方尺寸；
        // 800×336 仍保留为旧备选，已保存的尺寸/预设不能被新默认值覆盖。
        precondition(NiuPreset.niuModelCases == [.nxtHyper260, .niuOS800x480])
        precondition(!NiuPreset.nxtHyper260.isAndroidOfficial)
        precondition(NiuPreset.nxtHyper260.resolution == .w260)
        precondition(NiuPreset.nxtHyper260.rawValue == "ios.800x260")
        let niuCanvas = NiuResolution.w260.sourceCanvas
        precondition(niuCanvas == (1600, 520), "800×260 must use a 1600×520 CarPlay canvas")
        NiuPresetStore.save(.nxtHyper260, defaults: defaults)
        precondition(NiuPresetStore.load(defaults: defaults, resolution: .w336) == .nxtHyper260,
                     "iOS NXT Hyper preset must survive reload")
        precondition(defaults.string(forKey: NiuPresetStore.key) == NiuPreset.nxtHyper260.rawValue)
        NiuResolution.w336.save(defaults: defaults)
        NiuPresetStore.save(.nxtHyper336, defaults: defaults)
        precondition(NiuResolution.load(defaults: defaults) == .w336,
                     "existing 800×336 preference must survive")
        precondition(NiuPresetStore.load(defaults: defaults, resolution: .w336) == .nxtHyper336,
                     "existing 800×336 preset must survive")

        // Old 2025 experiment key migrates to custom 800×480 with timestamp format.
        defaults.set(NiuPresetStore.timestampExperimentalValue, forKey: NiuPresetStore.key)
        let experimental = NiuPresetStore.loadResult(defaults: defaults, resolution: .w800)
        precondition(experimental.preset == .custom && experimental.migratedFromTimestampExperimental)
        precondition(!experimental.migratedFromLegacyNX)
        precondition(defaults.string(forKey: NiuPresetStore.key) == NiuPreset.custom.rawValue)

        // Old `legacy.nx` and old sizeless mode keys migrate to custom without changing the size.
        defaults.set(NiuPresetStore.legacyValue, forKey: NiuPresetStore.key)
        let legacyValue = NiuPresetStore.loadResult(defaults: defaults, resolution: .w800)
        precondition(legacyValue.preset == .custom && legacyValue.migratedFromLegacyNX)
        precondition(!legacyValue.migratedFromTimestampExperimental)
        precondition(defaults.string(forKey: NiuPresetStore.key) == NiuPreset.custom.rawValue)

        // Old installs without a mode key: 800×480/720×432/640×384 were NX; other sizes were custom.
        defaults.removeObject(forKey: NiuPresetStore.key)
        let inferredLegacy = NiuPresetStore.loadResult(defaults: defaults, resolution: .w800)
        precondition(inferredLegacy.preset == .custom && inferredLegacy.migratedFromLegacyNX)
        defaults.removeObject(forKey: NiuPresetStore.key)
        let inferredOther = NiuPresetStore.loadResult(defaults: defaults, resolution: .w1024)
        precondition(inferredOther.preset == .custom && !inferredOther.migratedFromLegacyNX)
        defaults.removeObject(forKey: NiuPresetStore.key)
        precondition(NiuPresetStore.load(defaults: defaults, resolution: .w720) == .custom)
    }

    /// Fresh installs and explicit taps on the four Android sizes plus the iOS NXT Hyper preset
    /// apply 60 FPS / fixed 6 Mbps. Custom sizes keep the saved choices.
    private static func presetDefaults() {
        precondition(NiuPreset.androidCases.count == 4)
        for preset in NiuPreset.androidCases + [.nxtHyper260] {
            precondition(preset.standardVideoDefaults == NiuPresetVideoDefaults(frameRate: 60, bitrateMbps: 6),
                         "\(preset) must default to 60 FPS / 6 Mbps")
        }
        precondition(NiuPreset.custom.standardVideoDefaults == nil)
    }

    /// Keyframe, fragment format, checksum and SPS declaration are independent settings with defaults.
    private static func independentSettings(_ defaults: UserDefaults) {
        precondition(NiuKeyframeInterval.allCases.map(\.rawValue) == [1, 2])
        precondition(NiuKeyframeInterval.second1.rawValue == 1, "all presets default to a 1 s keyframe")
        precondition(NiuFragmentFormat.allCases.map(\.rawValue) == [0, 1])
        precondition(NiuFragmentFormat.countdown.rawValue == 0, "countdown is the default format")
        precondition(NiuFragmentFormat.timestampOffset.rawValue == 1)
        precondition(NiuFragmentFormat.countdown != .timestampOffset)
        defaults.removeObject(forKey: NiuFragmentFormatStore.key)
        precondition(NiuFragmentFormatStore.load(defaults: defaults) == .countdown)
        NiuFragmentFormatStore.save(.timestampOffset, defaults: defaults)
        precondition(NiuFragmentFormatStore.load(defaults: defaults) == .timestampOffset)
        NiuFragmentFormatStore.save(.countdown, defaults: defaults)
        precondition(NiuFragmentFormatStore.load(defaults: defaults) == .countdown)
        precondition(NiuFragmentChecksum.allCases.map(\.rawValue) == [1, 0])
        precondition(NiuFragmentChecksum.crc16.rawValue == 1, "CRC16 is the default checksum")
        precondition(NiuSPSLevel.allCases.map(\.rawValue) == [0, 22, 30, 31, 32, 40, 42])
        precondition(NiuSPSLevel.auto.levelIDC == nil)
        precondition(NiuSPSLevel.level22.levelIDC == 22)
        precondition(NiuSPSLevel.level31.levelIDC == 31)
        precondition(NiuSPSLevel.level42.levelIDC == 42)
        // Legacy NX migration variants: ≤27 FPS declared 2.2, faster declared 3.0.
        precondition(NiuSPSLevel.legacyInitialLevel(width: 800, height: 480, frameRate: 20) == .level22)
        precondition(NiuSPSLevel.legacyInitialLevel(width: 800, height: 480, frameRate: 60) == .level30)
        precondition(NiuSPSLevel.legacyInitialLevel(width: 640, height: 384, frameRate: 30) == .level22)
        precondition(NiuSPSLevel.legacyInitialLevel(width: 0, height: 0, frameRate: 60) == .auto)
    }

    /// Exact NIU service UUIDs map to protocol versions; HID/name/wrong suffix must not match.
    private static func bluetoothServiceIdentification() {
        let prefix = "8ec94e30-f315-4f60-9fb8-838830da"
        let v10 = NiuBluetoothServiceIdentifier.match(serviceUUIDs: ["\(prefix)ea50"])
        precondition(v10?.protocolVersion == 10)
        precondition(v10?.serviceUUID == "\(prefix)ea50")
        let expectedV10Characteristics: [String] = [
            "8ec94e31-f315-4f60-9fb8-838830daea50",
            "8ec94e32-f315-4f60-9fb8-838830daea50"
        ]
        precondition((v10?.characteristicUUIDs ?? []) == expectedV10Characteristics)
        precondition(NiuBluetoothServiceIdentifier.match(serviceUUIDs: ["\(prefix)ea51"])?.protocolVersion == 20)
        precondition(NiuBluetoothServiceIdentifier.match(serviceUUIDs: ["\(prefix)ea52"])?.protocolVersion == 21)
        let expectedV21Characteristics: [String] = [
            "8ec94e31-f315-4f60-9fb8-838830daea52",
            "8ec94e32-f315-4f60-9fb8-838830daea52"
        ]
        precondition((NiuBluetoothServiceIdentifier.match(serviceUUIDs: ["\(prefix)ea52"])?.characteristicUUIDs ?? [])
                     == expectedV21Characteristics)
        precondition(NiuBluetoothServiceIdentifier.match(serviceUUIDs: [
            "\(prefix)ea52", "\(prefix)ea51", "\(prefix)ea50"
        ])?.protocolVersion == 10, "service priority must be 10 → 20 → 21")
        precondition(NiuBluetoothServiceIdentifier.match(serviceUUIDs: ["\(prefix)EA50".uppercased()])?.protocolVersion == 10)
        precondition(NiuBluetoothServiceIdentifier.match(serviceUUIDs: ["00001812-0000-1000-8000-00805f9b34fb"]) == nil,
                     "HID alone must not identify NIU")
        precondition(NiuBluetoothServiceIdentifier.match(serviceUUIDs: ["\(prefix)ea53"]) == nil,
                     "wrong service suffix must not match")

        guard let match = v10 else { preconditionFailure("missing v10 match") }
        precondition(NiuBluetoothServiceIdentifier.pairStatus(for: match, characteristicUUIDs: nil) == .notChecked)
        precondition(NiuBluetoothServiceIdentifier.pairStatus(
            for: match, characteristicUUIDs: match.characteristicUUIDs
        ) == .complete)
        precondition(NiuBluetoothServiceIdentifier.pairStatus(
            for: match, characteristicUUIDs: match.characteristicUUIDs.map { $0.uppercased() }
        ) == .complete)
        precondition(NiuBluetoothServiceIdentifier.pairStatus(
            for: match, characteristicUUIDs: [match.characteristicUUIDs[0]]
        ) == .missing)
        precondition(NiuBluetoothServiceIdentifier.pairStatus(
            for: match, characteristicUUIDs: [
                match.characteristicUUIDs[0],
                "8ec94e32-f315-4f60-9fb8-838830daea51"
            ]
        ) == .missing, "wrong characteristic suffix must be missing")
    }

    /// Exact notify/TX role resolution: unique service and UUIDs, required properties,
    /// duplicate/unrelated rejection and separate no-response capability.
    private static func bluetoothCharacteristicRoles() {
        let prefix = "8ec94e30-f315-4f60-9fb8-838830da"
        let suffix = "ea52"
        guard let match = NiuBluetoothServiceIdentifier.match(serviceUUIDs: ["\(prefix)\(suffix)"]) else {
            preconditionFailure("role match")
        }
        let notifyUUID = match.characteristicUUIDs[0]
        let transmitUUID = match.characteristicUUIDs[1]
        let wrongNotifyUUID = "8ec94e31-f315-4f60-9fb8-838830daea51"
        let unrelatedUUID = "8ec94e33-f315-4f60-9fb8-838830da\(suffix)"

        func descriptor(_ uuid: String,
                        _ properties: NiuBLECharacteristicProperties) -> NiuBLECharacteristicDescriptor {
            NiuBLECharacteristicDescriptor(uuid: uuid, properties: properties)
        }

        let resolved = NiuBLECharacteristicRoleResolver.resolve(
            match: match,
            exactServiceCount: 1,
            characteristics: [
                descriptor(notifyUUID.uppercased(), .notify),
                descriptor(transmitUUID, .write.union(.writeWithoutResponse)),
                descriptor(unrelatedUUID, .notify)
            ]
        )
        precondition(resolved.roles?.notifyUUID == notifyUUID)
        precondition(resolved.roles?.transmitUUID == transmitUUID)
        precondition(resolved.roles?.isSubscribable == true)
        precondition(resolved.roles?.isAcknowledgedWriteAvailable == true)
        precondition(resolved.roles?.isTransmitAvailable == true)

        let withoutResponse = NiuBLECharacteristicRoleResolver.resolve(
            match: match,
            exactServiceCount: 1,
            characteristics: [
                descriptor(notifyUUID, .notify),
                descriptor(transmitUUID, .writeWithoutResponse)
            ]
        )
        precondition(withoutResponse.roles?.transmitSupportsWrite == false)
        precondition(withoutResponse.roles?.transmitSupportsWriteWithoutResponse == true)
        precondition(withoutResponse.roles?.isTransmitAvailable == true)
        precondition(withoutResponse.roles?.isAcknowledgedWriteAvailable == false)

        precondition(NiuBLECharacteristicRoleResolver.resolve(
            match: match, exactServiceCount: 1,
            characteristics: [descriptor(transmitUUID, .write)]
        ) == .unavailable(.missingNotify))
        precondition(NiuBLECharacteristicRoleResolver.resolve(
            match: match, exactServiceCount: 1,
            characteristics: [
                descriptor(notifyUUID, .notify),
                descriptor(notifyUUID, .notify),
                descriptor(transmitUUID, .write)
            ]
        ) == .unavailable(.ambiguousNotify(2)))
        precondition(NiuBLECharacteristicRoleResolver.resolve(
            match: match, exactServiceCount: 1,
            characteristics: [
                descriptor(notifyUUID, .read),
                descriptor(transmitUUID, .write)
            ]
        ) == .unavailable(.notifyPropertyMissing))
        precondition(NiuBLECharacteristicRoleResolver.resolve(
            match: match, exactServiceCount: 1,
            characteristics: [descriptor(notifyUUID, .notify)]
        ) == .unavailable(.missingTransmit))
        precondition(NiuBLECharacteristicRoleResolver.resolve(
            match: match, exactServiceCount: 1,
            characteristics: [
                descriptor(notifyUUID, .notify),
                descriptor(transmitUUID, .write),
                descriptor(transmitUUID, .write)
            ]
        ) == .unavailable(.ambiguousTransmit(2)))
        precondition(NiuBLECharacteristicRoleResolver.resolve(
            match: match, exactServiceCount: 1,
            characteristics: [
                descriptor(notifyUUID, .notify),
                descriptor(transmitUUID, .read)
            ]
        ) == .unavailable(.transmitPropertyMissing))
        precondition(NiuBLECharacteristicRoleResolver.resolve(
            match: match, exactServiceCount: 1,
            characteristics: [
                descriptor(wrongNotifyUUID, .notify),
                descriptor(transmitUUID, .write)
            ]
        ) == .unavailable(.missingNotify))
        precondition(NiuBLECharacteristicRoleResolver.resolve(
            match: match, exactServiceCount: 2,
            characteristics: [
                descriptor(notifyUUID, .notify),
                descriptor(transmitUUID, .write)
            ]
        ) == .unavailable(.ambiguousService(2)))
        precondition(NiuBLECharacteristicRoleResolver.resolve(
            match: match, exactServiceCount: 0,
            characteristics: []
        ) == .unavailable(.serviceMissing))
        precondition(NiuBLECharacteristicRoleResolver.resolve(
            match: nil, exactServiceCount: 1,
            characteristics: []
        ) == .unavailable(.serviceMissing))
    }

    /// Explicit provider binding: readiness, peer, live epoch, protocol and MTU
    /// must all match; a writable observed limit must exist.
    private static func navigationBindingValidator() {
        guard let peer = UUID(uuidString: "00000000-0000-0000-0000-000000000001"),
              let otherPeer = UUID(uuidString: "00000000-0000-0000-0000-000000000002") else {
            preconditionFailure("binding UUIDs")
        }

        func ready(providerPeer: UUID,
                   providerReady: Bool = true,
                   providerEpoch: Int = 3,
                   providerProtocolVersion: Int = 21,
                   providerMTU: Int = 100,
                   maximumWriteLength: Int = 1) -> Bool {
            NiuBLENavigationBindingValidator.isReady(
                providerReady: providerReady,
                providerPeer: providerPeer,
                providerEpoch: providerEpoch,
                providerProtocolVersion: providerProtocolVersion,
                providerMTU: providerMTU,
                expectedPeer: peer,
                expectedEpoch: 3,
                expectedProtocolVersion: 21,
                maximumWriteLength: maximumWriteLength
            )
        }

        precondition(ready(providerPeer: peer))
        precondition(!ready(providerPeer: peer, providerReady: false))
        precondition(!ready(providerPeer: otherPeer))
        precondition(!ready(providerPeer: peer, providerEpoch: 2))
        precondition(!ready(providerPeer: peer, providerProtocolVersion: 20))
        precondition(!ready(providerPeer: peer, providerProtocolVersion: 99))
        precondition(!ready(providerPeer: peer, providerMTU: 22))
        precondition(!ready(providerPeer: peer, providerMTU: 518))
        precondition(ready(providerPeer: peer, providerMTU: 23))
        precondition(ready(providerPeer: peer, providerMTU: 517))
        precondition(!ready(providerPeer: peer, maximumWriteLength: 0))
    }

    /// Persistent BLE settings: defaults, ranges, independent fields and preview estimates.
    private static func bluetoothSettings() {
        let base = NiuBluetoothSettings()
        precondition(base.scanDurationSeconds == 12)
        precondition(base.connectTimeoutSeconds == 12)
        precondition(base.discoveryTimeoutSeconds == 8)
        precondition(base.maximumDevices == 40)
        precondition(base.jpegWidth == 345)
        precondition(base.jpegHeight == 255)
        precondition(base.firstJPEGQuality == 50)
        precondition(base.subsequentJPEGQuality == 70)
        precondition(base.minimumImageLength == 2048)
        precondition(base.slowRefreshMilliseconds == 2000)
        precondition(base.fastRefreshMilliseconds == 3000)
        precondition(base.busyTimeoutMilliseconds == 4000)
        precondition(base.protocolVersion == .auto)
        precondition(base.mtu == 100)
        precondition(base.payloadLimit == 0)
        precondition(base.ackGroupSize == 30)
        precondition(base.validate().isValid)
        precondition(base.protocolMTUBudget(protocolVersion: 21) == 82)
        precondition(base.effectivePayloadLimit(detectedVersion: nil) == 82)
        precondition(base.resolvedProtocolVersion(detectedVersion: 20) == 20)
        precondition(base.protocolVersionDescription(detectedVersion: nil) == "自动（示例 21）")

        var manual = base
        manual.protocolVersion = .v10
        precondition(manual.resolvedProtocolVersion(detectedVersion: 21) == 10)
        precondition(manual.protocolVersionDescription(detectedVersion: 21) == "手动 10")

        var smallMTU = manual
        smallMTU.mtu = 23
        smallMTU.protocolVersion = .v21
        precondition(smallMTU.protocolMTUBudget(protocolVersion: 21) == 8)
        precondition(smallMTU.effectivePayloadLimit(detectedVersion: nil) == 8)
        smallMTU.payloadLimit = 100
        precondition(smallMTU.effectivePayloadLimit(detectedVersion: nil) == 8,
                     "manual payload must be capped by protocol/MTU budget")
        precondition(smallMTU.payloadLimit == 100, "manual payload must not be overwritten")
        manual.protocolVersion = .v21
        manual.mtu = 517
        manual.payloadLimit = 506
        precondition(manual.protocolMTUBudget(protocolVersion: 21) == 499)
        precondition(manual.effectivePayloadLimit(detectedVersion: nil) == 499)
        manual.payloadLimit = 20
        precondition(manual.effectivePayloadLimit(detectedVersion: nil) == 20)

        let estimate = base.previewEstimate(byteCount: 30 * 82, detectedVersion: nil)
        precondition(estimate.chunkCount == 30 && estimate.ackGroupCount == 1)
        precondition(base.previewEstimate(byteCount: 30 * 82 + 1, detectedVersion: nil).ackGroupCount == 2)
        precondition(base.previewEstimate(byteCount: 61 * 82, detectedVersion: nil).ackGroupCount == 3)
        precondition(estimate.metadataByteCount == 12)
        precondition(estimate.slowRefreshMilliseconds == 2000)
        precondition(estimate.fastRefreshMilliseconds == 3000)
        precondition(estimate.busyTimeoutMilliseconds == 4000)
        precondition(base.previewEstimate(byteCount: 2047, detectedVersion: nil).isSkipped)
        precondition(!base.previewEstimate(byteCount: 2048, detectedVersion: nil).isSkipped)

        // Every numeric field is independent.
        for field in NiuBluetoothSettings.numericFields {
            var changed = base
            let newValue = field == .payloadLimit ? 100 : (field.range?.lowerBound ?? 0)
            changed.setValue(newValue, for: field)
            precondition(changed.value(for: field) == newValue)
            for other in NiuBluetoothSettings.numericFields where other != field {
                precondition(changed.value(for: other) == base.value(for: other))
            }
        }
        var protocolChanged = base
        protocolChanged.protocolVersion = .v20
        for field in NiuBluetoothSettings.numericFields {
            precondition(protocolChanged.value(for: field) == base.value(for: field))
        }

        var invalid = base
        invalid.scanDurationSeconds = 2
        invalid.jpegWidth = 63
        invalid.firstJPEGQuality = 0
        invalid.mtu = 22
        invalid.payloadLimit = 507
        invalid.ackGroupSize = 0
        let validation = invalid.validate()
        precondition(!validation.isValid)
        precondition(validation.error(for: .scanDuration) != nil)
        precondition(validation.error(for: .jpegWidth) != nil)
        precondition(validation.error(for: .payloadLimit) != nil)
        precondition(validation.error(for: .ackGroupSize) != nil)

        var customized = base
        customized.scanDurationSeconds = 30
        customized.connectTimeoutSeconds = 20
        customized.discoveryTimeoutSeconds = 15
        customized.maximumDevices = 80
        customized.jpegWidth = 640
        customized.jpegHeight = 480
        customized.firstJPEGQuality = 40
        customized.subsequentJPEGQuality = 85
        customized.minimumImageLength = 4096
        customized.slowRefreshMilliseconds = 1500
        customized.fastRefreshMilliseconds = 2500
        customized.busyTimeoutMilliseconds = 5000
        customized.protocolVersion = .v20
        customized.mtu = 185
        customized.payloadLimit = 150
        customized.ackGroupSize = 21
        let suite = "CarWithin.NiuBluetoothSettingsSmoke"
        guard let defaults = UserDefaults(suiteName: suite) else { preconditionFailure("settings defaults") }
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        customized.save(defaults: defaults)
        precondition(NiuBluetoothSettings.load(defaults: defaults) == customized)
        defaults.set("bad", forKey: NiuBluetoothSettings.key(for: .scanDuration))
        defaults.set(1000, forKey: NiuBluetoothSettings.key(for: .connectTimeout))
        defaults.set(507, forKey: NiuBluetoothSettings.key(for: .payloadLimit))
        defaults.set(999, forKey: NiuBluetoothSettings.key(for: .protocolVersion))
        let restored = NiuBluetoothSettings.load(defaults: defaults)
        precondition(restored.scanDurationSeconds == 12)
        precondition(restored.connectTimeoutSeconds == 12)
        precondition(restored.payloadLimit == 0)
        precondition(restored.protocolVersion == .auto)
    }

    /// One local dashboard: hashed exact identity, persistence, replace/forget and version fallback.
    private static func localDashboardProfile() {
        let suite = "CarWithin.NiuLocalDashboardSmoke"
        guard let defaults = UserDefaults(suiteName: suite) else { preconditionFailure("local dashboard defaults") }
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        guard let first = NiuLocalDashboardProfile.make(identifier: "device-A",
                                                        protocolVersion: 20,
                                                        capability: .wifi) else {
            preconditionFailure("profile A")
        }
        precondition(first.matches(identifier: "DEVICE-a"), "identifier match must be case-insensitive")
        precondition(!first.matches(identifier: "device-B"), "different device must not match")
        precondition(first.deviceHash.count == 64)
        precondition(!first.deviceHash.contains("device"))
        precondition(!first.maskedDigest.contains("device"))
        precondition(first.maskedDigest.hasSuffix("…"))
        precondition(first.canEditCapability(connectedDeviceHash: nil))
        precondition(first.canEditCapability(connectedDeviceHash: first.deviceHash))
        precondition(!first.canEditCapability(connectedDeviceHash: NiuLocalDashboardProfile.hashIdentifier("device-B")),
                     "another connected device must disable capability editing")

        first.save(defaults: defaults)
        precondition(NiuLocalDashboardProfile.load(defaults: defaults) == first)
        var recapped = first
        recapped.capability = .bleImage
        recapped.save(defaults: defaults)
        precondition(NiuLocalDashboardProfile.load(defaults: defaults)?.capability == .bleImage)

        guard let second = NiuLocalDashboardProfile.make(identifier: "device-B",
                                                         protocolVersion: 21,
                                                         capability: .bleDirection) else {
            preconditionFailure("profile B")
        }
        second.save(defaults: defaults)
        precondition(NiuLocalDashboardProfile.load(defaults: defaults) == second,
                     "explicit replacement must persist")
        precondition(!second.matches(identifier: "device-A"))

        defaults.set("bad", forKey: NiuLocalDashboardProfile.hashKey)
        defaults.set(20, forKey: NiuLocalDashboardProfile.protocolKey)
        defaults.set(NiuLocalCapability.wifi.rawValue, forKey: NiuLocalDashboardProfile.capabilityKey)
        precondition(NiuLocalDashboardProfile.load(defaults: defaults) == nil,
                     "malformed record must fall back to nil")
        precondition(defaults.object(forKey: NiuLocalDashboardProfile.hashKey) == nil,
                     "malformed record must be cleared")
        defaults.set(first.deviceHash, forKey: NiuLocalDashboardProfile.hashKey)
        defaults.set(99, forKey: NiuLocalDashboardProfile.protocolKey)
        defaults.set(NiuLocalCapability.wifi.rawValue, forKey: NiuLocalDashboardProfile.capabilityKey)
        precondition(NiuLocalDashboardProfile.load(defaults: defaults) == nil,
                     "invalid protocol must fall back to nil")

        second.save(defaults: defaults)
        NiuLocalDashboardProfile.clear(defaults: defaults)
        precondition(NiuLocalDashboardProfile.load(defaults: defaults) == nil,
                     "forget clears profile and capability")

        let defaultSettings = NiuBluetoothSettings()
        let live = defaultSettings.resolveProtocolVersion(detectedVersion: 21,
                                                          connectedDeviceHash: first.deviceHash,
                                                          localProfile: second)
        precondition(live.version == 21 && live.source == .live, "live detection wins")
        let cached = defaultSettings.resolveProtocolVersion(detectedVersion: nil,
                                                            connectedDeviceHash: nil,
                                                            localProfile: first)
        precondition(cached.version == 20 && cached.source == .localProfile)
        precondition(cached.label.contains("本地档案"))
        let sameDevice = defaultSettings.resolveProtocolVersion(detectedVersion: nil,
                                                                connectedDeviceHash: first.deviceHash,
                                                                localProfile: first)
        precondition(sameDevice.version == 21 && sameDevice.source == .example,
                     "connected device without live result must not use cached version")
        let eligible = defaultSettings.resolveProtocolVersion(detectedVersion: nil,
                                                              eligibleLocalProfile: first)
        precondition(eligible.version == 20 && eligible.source == .localProfile,
                     "settings editor uses eligible offline profile")
        let cachedEstimate = defaultSettings.previewEstimate(byteCount: 12345,
                                                             protocolVersion: cached.version)
        precondition(cachedEstimate.payloadBudget == 89,
                     "offline v20 MTU 100 uses payload 89, not 82")
        let unrelated = defaultSettings.resolveProtocolVersion(detectedVersion: nil,
                                                               connectedDeviceHash: second.deviceHash,
                                                               localProfile: first)
        precondition(unrelated.version == 21 && unrelated.source == .example,
                     "cached version must not leak to another connected device")
        var manual = defaultSettings
        manual.protocolVersion = .v10
        let manualResult = manual.resolveProtocolVersion(detectedVersion: 21,
                                                         connectedDeviceHash: nil,
                                                         localProfile: first)
        precondition(manualResult.version == 10 && manualResult.source == .manual)
    }

    /// Manual SPS declaration changes only level_idc; auto and already-matching levels return the input.
    private static func spsEditing() {
        let accessUnit = hexBytes("000000016764002a0000000165aabb")
        precondition(NiuSPSLevelEditor.patchingLevel(accessUnit, level: 31)
                     == hexBytes("000000016764001f0000000165aabb"),
                     "SPS level_idc must be the only edited byte")
        precondition(NiuSPSLevelEditor.patchingLevel(accessUnit, level: nil) == accessUnit,
                     "auto must keep the original SPS")
        precondition(NiuSPSLevelEditor.patchingLevel(accessUnit, level: 42) == accessUnit,
                     "matching level must keep the original access unit")
        precondition(NiuSPSLevelEditor.patchingLevel(hexBytes("0000016742001f00000165aa"), level: 30)
                     == hexBytes("0000016742001e00000165aa"),
                     "3-byte start codes must be preserved while patching level_idc")
        precondition(NiuSPSLevelEditor.patchingLevel(hexBytes("000000016764002a0000000165aabb00ff"), level: 31)
                     == hexBytes("000000016764001f0000000165aabb00ff"),
                     "trailing data must be preserved byte-for-byte")
        let idrOnly = hexBytes("00000001658888")
        precondition(NiuSPSLevelEditor.patchingLevel(idrOnly, level: 31) == idrOnly,
                     "non-SPS access units must stay unchanged")
    }

    /// `NiuAutoRefresh` stores milliseconds while the pump compares systemUptime seconds.
    private static func autoRefreshSchedule() {
        precondition(!NiuAutoRefreshSchedule.isDue(rawMilliseconds: 3000, elapsed: 2.999),
                     "3 s refresh must not fire just before 3 s")
        precondition(NiuAutoRefreshSchedule.isDue(rawMilliseconds: 3000, elapsed: 3),
                     "3 s refresh must fire at 3 s")
        precondition(!NiuAutoRefreshSchedule.isDue(rawMilliseconds: 200, elapsed: 0.199),
                     "200 ms refresh must not fire at 199 ms")
        precondition(NiuAutoRefreshSchedule.isDue(rawMilliseconds: 200, elapsed: 0.2),
                     "200 ms refresh must fire at 200 ms")
        precondition(NiuAutoRefreshSchedule.isDue(rawMilliseconds: 200, elapsed: 5))
        precondition(!NiuAutoRefreshSchedule.isDue(rawMilliseconds: 0, elapsed: 3600),
                     "disabled refresh must never fire")
    }

    /// Dynamic pacing: 10 idle, 30 on a recent change, 60 only after repeat changes, then
    /// decay 60 → 30 → 10. All inputs are deterministic monotonic times; no timers.
    private static func autoFrameRateSchedule() {
        var schedule = NiuAutoFrameRateSchedule()
        precondition(NiuAutoFrameRateSchedule.idleFPS == 10)
        precondition(schedule.target(at: 0) == 10, "a fresh schedule idles at 10 FPS")
        precondition(schedule.record(changed: false, at: 0.1) == 10,
                     "unchanged frames must not raise the target")

        // A single changed frame after idle reacts at 30 FPS and must not rise while quiet.
        precondition(schedule.record(changed: true, at: 1) == 30)
        precondition(schedule.target(at: 1.52) == 30, "isolated change at +0.52 s must not rise")
        precondition(schedule.record(changed: false, at: 1.55) == 30,
                     "unchanged samples must not promote a lone change")
        precondition(schedule.target(at: 1.59) == 30)
        precondition(schedule.target(at: 1.62) == 10, "quiet decays to idle")

        // Repeated changes within a short gap reach 60, then decay to 30 and finally 10.
        var burst = NiuAutoFrameRateSchedule()
        precondition(burst.record(changed: true, at: 10) == 30)
        precondition(burst.record(changed: true, at: 10.05) == 30)
        precondition(burst.record(changed: true, at: 10.10) == 30)
        precondition(burst.record(changed: true, at: 10.15) == 60, "repeat changes reach 60")
        precondition(burst.target(at: 10.34) == 60, "high target holds briefly")
        precondition(burst.target(at: 10.36) == 30, "first decay step is 30")
        precondition(burst.target(at: 10.74) == 30)
        precondition(burst.target(at: 10.76) == 10, "second decay step is idle")

        // Intermittent changes with a gap longer than 0.12 s stay at 30.
        var intermittent = NiuAutoFrameRateSchedule()
        for at in [20.0, 20.2, 20.4, 20.6] {
            precondition(intermittent.record(changed: true, at: at) == 30,
                         "intermittent changes must stay at 30 FPS")
        }

        // Source cap: never above min(60, source), never 0 or negative.
        precondition(NiuAutoFrameRateSchedule.capped(60, sourceFrameRate: 60) == 60)
        precondition(NiuAutoFrameRateSchedule.capped(60, sourceFrameRate: 30) == 30,
                     "30 FPS source caps the 60 FPS target")
        precondition(NiuAutoFrameRateSchedule.capped(60, sourceFrameRate: 120) == 60)
        precondition(NiuAutoFrameRateSchedule.capped(30, sourceFrameRate: 30) == 30)
        precondition(NiuAutoFrameRateSchedule.capped(10, sourceFrameRate: 60) == 10)
        precondition(NiuAutoFrameRateSchedule.capped(60, sourceFrameRate: 0) == 1)
        precondition(NiuAutoFrameRateSchedule.capped(60, sourceFrameRate: -30) == 1)
        precondition(NiuAutoFrameRateSchedule.capped(0, sourceFrameRate: 60) == 1)
        for at in [0.0, 0.01, 0.29, 0.6, 10, 3600] {
            precondition(schedule.target(at: at) > 0, "target must always be positive")
        }
    }

    /// Automatic source selection: fixed output ≤30 requests 30, 40/50/60 or dynamic requests
    /// 60; manual 30/60 wins and unknown stored values resolve like automatic, never 0.
    private static func sourceFrameRateResolver() {
        for output in [10, 13, 15, 20, 30] {
            precondition(NiuSourceFrameRateResolver.resolvedSourceFPS(sourceRaw: 0, outputRaw: output) == 30,
                         "output \(output) must request a 30 FPS source")
        }
        for output in [0, 40, 50, 60] {
            precondition(NiuSourceFrameRateResolver.resolvedSourceFPS(sourceRaw: 0, outputRaw: output) == 60,
                         "output \(output) must request a 60 FPS source")
        }
        precondition(NiuSourceFrameRateResolver.resolvedSourceFPS(sourceRaw: 30, outputRaw: 60) == 30,
                     "manual 30 FPS must win")
        precondition(NiuSourceFrameRateResolver.resolvedSourceFPS(sourceRaw: 60, outputRaw: 10) == 60,
                     "manual 60 FPS must win")
        precondition(NiuSourceFrameRateResolver.resolvedSourceFPS(sourceRaw: 45, outputRaw: 15) == 30,
                     "unknown stored source resolves like automatic")
        precondition(NiuSourceFrameRateResolver.resolvedSourceFPS(sourceRaw: 45, outputRaw: 60) == 60)
        for source in [0, 30, 45, 60] {
            for output in [0, 10, 13, 15, 20, 30, 40, 50, 60] {
                precondition(NiuSourceFrameRateResolver.resolvedSourceFPS(sourceRaw: source,
                                                                          outputRaw: output) > 0,
                             "resolved source must always be positive")
            }
        }
    }

    private static func packetVectors() {
        let accessUnit = hexBytes("0000000165")
        let standard = NiuPacketBuilder.standardPackets(for: accessUnit, checksum: true)
        precondition(standard.count == 1)
        precondition(standard[0] == hexBytes("5aa50015030500000000000000000500000000000165c65196"),
                     "standard CRC packet vector mismatch")
        precondition(uint16(standard[0], at: 2) == 21)
        precondition(standard[0].count == 4 + 21)

        let zeroChecksum = NiuPacketBuilder.standardPackets(for: accessUnit, checksum: false)
        precondition(zeroChecksum[0] == hexBytes("5aa50015030500000000000000000500000000000165000096"),
                     "00 00 trailer must stay 00 00 96")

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

        let nx = NiuPacketBuilder.timestampOffsetPackets(for: accessUnit, timestampMilliseconds: 0x1234_5678)
        precondition(nx.count == 1)
        precondition(nx[0] == hexBytes("5aa500150305123456784c0000000500000000000000016596"),
                     "timestamp＋offset packet vector mismatch")
        precondition(uint16(nx[0], at: 2) == 21)
        precondition(nx[0].count == 4 + 21)

        let truncated = NiuPacketBuilder.timestampOffsetPackets(for: accessUnit, timestampMilliseconds: 0x1_0000_0001)
        precondition(uint32(truncated[0], at: 6) == 1, "timestamp must truncate to low 32 bits")

        let nx4096 = NiuPacketBuilder.timestampOffsetPackets(for: Data(repeating: 0x5a, count: 4096),
                                                    timestampMilliseconds: 0x1_0000_0001)
        precondition(nx4096.count == 1)
        precondition(uint32(nx4096[0], at: 6) == 1)
        precondition(uint16(nx4096[0], at: 2) == 4112)
        precondition(nx4096[0].count == 4 + 4112)

        let nx4097 = NiuPacketBuilder.timestampOffsetPackets(for: Data(repeating: 0x5a, count: 4097),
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
        // Standard presets default to full screen and never inherit the legacy 48 px top margin.
        for instrument in ["800x336", "800x480", "480x192", "1024x600", "720x432", "640x384"] {
            precondition(DisplayViewArea.load(output: 63, instrument: instrument, defaults: defaults) == .full,
                         "\(instrument) must default to full screen")
        }
        // NIU no longer has an output-wide margin; remaining nil-instrument loads are full.
        precondition(DisplayViewArea.load(output: 63, defaults: defaults) == .full)

        // Legacy NX migration copies the old output-wide margins (or the old 48 px default) to the size key.
        defaults.set([0, 0, 48, 0], forKey: "carPlayViewArea.63")
        DisplayViewArea.migrateLegacyNIUMargins(to: .w800, defaults: defaults)
        precondition(DisplayViewArea.load(output: 63, instrument: "800x480", defaults: defaults) == DisplayViewArea(top: 48))
        DisplayViewArea(top: 10).save(output: 63, instrument: "800x480", defaults: defaults)
        DisplayViewArea.migrateLegacyNIUMargins(to: .w800, defaults: defaults)
        precondition(DisplayViewArea.load(output: 63, instrument: "800x480", defaults: defaults) == DisplayViewArea(top: 10),
                     "an existing size-specific margin must win over migration")
        defaults.removeObject(forKey: "carPlayViewArea.63")
        defaults.removeObject(forKey: "carPlayViewArea.63.720x432")
        DisplayViewArea.migrateLegacyNIUMargins(to: .w720, defaults: defaults)
        precondition(DisplayViewArea.load(output: 63, instrument: "720x432", defaults: defaults) == DisplayViewArea(top: 48),
                     "missing old margins must migrate the former 48 px default")

        // Old timestamp-format experimental margins migrate to the 800×480 size key; existing size wins.
        defaults.set([0, 0, 20, 0], forKey: "carPlayViewArea.63.experimental.nx2025.800x480")
        defaults.removeObject(forKey: "carPlayViewArea.63.800x480")
        DisplayViewArea.migrateTimestampExperimentalMargins(to: .w800, defaults: defaults)
        precondition(DisplayViewArea.load(output: 63, instrument: "800x480", defaults: defaults) == DisplayViewArea(top: 20))
        DisplayViewArea(top: 12).save(output: 63, instrument: "800x480", defaults: defaults)
        DisplayViewArea.migrateTimestampExperimentalMargins(to: .w800, defaults: defaults)
        precondition(DisplayViewArea.load(output: 63, instrument: "800x480", defaults: defaults) == DisplayViewArea(top: 12),
                     "an existing 800×480 margin must win over experimental migration")

        // NIU sizes are stored separately and default to full screen.
        let instrument = "480x272"
        precondition(DisplayViewArea.load(output: 63, instrument: instrument, defaults: defaults) == .full)
        DisplayViewArea(top: 8, bottom: 4).save(output: 63, instrument: instrument, defaults: defaults)
        precondition(DisplayViewArea.load(output: 63, instrument: instrument, defaults: defaults) == DisplayViewArea(top: 8, bottom: 4))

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
