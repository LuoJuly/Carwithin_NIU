import Foundation

/// Part of the output frame where CarPlay draws its interface, given as margins in output pixels.
/// The rest of the frame stays black. Useful when an instrument shows only part of the stream,
/// e.g. a custom dashboard layout that crops the middle of a wider frame.
struct DisplayViewArea: Equatable {
    var left = 0
    var right = 0
    var top = 0
    var bottom = 0

    static let full = DisplayViewArea()
    /// CarPlay needs at least 320 points on each side (see the Tailing output); keep that much.
    static let minimumSide = 320

    var isFull: Bool { self == .full }

    struct Rect: Equatable {
        let x: Int, y: Int, width: Int, height: Int
    }

    /// The drawable area inside a `width`×`height` frame. Margins are clamped so the area keeps
    /// at least `minimumSide` (or the whole frame when it is smaller) and even dimensions.
    func rect(width: Int, height: Int) -> Rect {
        if isFull { return Rect(x: 0, y: 0, width: width, height: height) }
        func fit(_ start: Int, _ end: Int, _ total: Int) -> (Int, Int) {
            let room = max(0, total - min(Self.minimumSide, total))
            let start = min(max(0, start), room) & ~1
            let end = min(max(0, end), room - start)
            return (start, (total - start - end) & ~1)
        }
        let (x, w) = fit(left, right, width)
        let (y, h) = fit(top, bottom, height)
        return Rect(x: x, y: y, width: w, height: h)
    }

    // Persisted output ID for the 800X Hard instrument, whose own bar covers the bottom 30 pixels.
    private static let kove800XHardOutputID = 46
    // 春风 800NK Advanced 的仪表顶部栏约盖住 22 px。
    private static let cfmoto800NKAdvancedOutputID = 67
    // 小牛 Wi-Fi 投屏（63）。旧版曾按输出保存默认 48 px 边距，迁移时按尺寸复制。
    private static let niuOutputID = 63

    /// `instrument` 区分同一输出的不同仪表/画面尺寸，留空表示沿用按输出保存的边距。
    private static func key(_ output: Int, instrument: String?) -> String {
        "carPlayViewArea.\(output)" + (instrument.map { "." + $0 } ?? "")
    }

    /// 出厂默认显示区域；用户保存过的值优先。NIU 各尺寸默认全屏。
    private static func defaultArea(output: Int, instrument: String? = nil) -> DisplayViewArea {
        switch output {
        case kove800XHardOutputID: return DisplayViewArea(bottom: 30)
        case cfmoto800NKAdvancedOutputID: return DisplayViewArea(top: 22)
        default: return .full
        }
    }

    static func load(output: Int, instrument: String? = nil, defaults: UserDefaults = .standard) -> DisplayViewArea {
        guard let values = defaults.array(forKey: key(output, instrument: instrument)) as? [Int], values.count == 4 else {
            return defaultArea(output: output, instrument: instrument)
        }
        return DisplayViewArea(left: values[0], right: values[1], top: values[2], bottom: values[3])
    }

    func save(output: Int, instrument: String? = nil, defaults: UserDefaults = .standard) {
        if self == Self.defaultArea(output: output, instrument: instrument) {
            defaults.removeObject(forKey: Self.key(output, instrument: instrument))
        } else {
            defaults.set([left, right, top, bottom], forKey: Self.key(output, instrument: instrument))
        }
    }

    /// 旧 NX 存档只有按输出保存的边距（默认上 48 px），迁移到自定义尺寸时复制到尺寸键；
    /// 旧键保持不动，已存在的尺寸键优先。
    static func migrateLegacyNIUMargins(to resolution: NiuResolution, defaults: UserDefaults = .standard) {
        let legacyKey = key(niuOutputID, instrument: nil)
        let targetKey = key(niuOutputID, instrument: "\(resolution.width)x\(resolution.height)")
        guard defaults.object(forKey: targetKey) == nil else { return }
        if let values = defaults.array(forKey: legacyKey) as? [Int], values.count == 4 {
            defaults.set(values, forKey: targetKey)
        } else {
            defaults.set([0, 0, 48, 0], forKey: targetKey)
        }
    }

    /// 旧 2025 实验档使用独立边距键；迁移为自定义 800×480 时复制到尺寸键。
    /// 旧键保持不动，已存在的尺寸键优先。
    static func migrateTimestampExperimentalMargins(to resolution: NiuResolution, defaults: UserDefaults = .standard) {
        let sourceKey = key(niuOutputID, instrument: "experimental.nx2025.\(resolution.width)x\(resolution.height)")
        let targetKey = key(niuOutputID, instrument: "\(resolution.width)x\(resolution.height)")
        guard defaults.object(forKey: targetKey) == nil,
              let values = defaults.array(forKey: sourceKey) as? [Int], values.count == 4 else { return }
        defaults.set(values, forKey: targetKey)
    }
}

/// 小牛 Wi-Fi 投屏（TCP 11119）的画面尺寸。
///
/// 800×260 是小牛 NXT Hyper 2024 5 寸的 iOS 车型预设；800×336 / 800×480 / 480×192 /
/// 1024×600 来自 Android 5.20.8 的官方 Wi-Fi 投屏选择逻辑，本 App 的四个 Android 标准预设
/// 默认 60 FPS / 固定 6 Mbps；800×336 和 480×192 也分别作为 NXT 大师 2025 / U3 2026
/// 试配车型的建议尺寸（可改），只有 800×480 有实车记录，其他尺寸和机型都未实车验证。
struct NiuResolution: Equatable, Sendable {
    let width: Int
    let height: Int

    /// 小牛 NXT Hyper 2024 5 寸：iOS 车型预设的默认发送尺寸。
    static let w260 = NiuResolution(width: 800, height: 260)
    /// 旧版 NXT Hyper 5 寸备选尺寸，已保存的选择继续有效。
    static let w336 = NiuResolution(width: 800, height: 336)
    static let w800 = NiuResolution(width: 800, height: 480)
    static let w720 = NiuResolution(width: 720, height: 432)
    static let w640 = NiuResolution(width: 640, height: 384)
    static let w1024 = NiuResolution(width: 1024, height: 600)
    static let w480 = NiuResolution(width: 480, height: 272)
    static let w192 = NiuResolution(width: 480, height: 192)
    static let w360 = NiuResolution(width: 360, height: 360)
    static let w320 = NiuResolution(width: 320, height: 240)

    /// 800×480 是唯一有项目实车记录的尺寸。
    static let verified = w800
    /// 四个标准 Wi-Fi 投屏尺寸，设置里按此顺序一键套用本 App 的 60 FPS / 6 Mbps。
    static let androidPresets: [NiuResolution] = [w336, w800, w192, w1024]
    /// 早期只保存宽度时存在的三个尺寸；仅用于旧存档迁移和旧宽度解析。
    static let legacy: [NiuResolution] = [w800, w720, w640]
    static let presets: [NiuResolution] = androidPresets

    var title: String { "\(width)×\(height)" }
    /// 早期旧 NX 的三个尺寸；仅用于旧存档迁移。
    var isLegacyNXPreset: Bool { Self.legacy.contains(self) }

    static let minimumSide = 240
    static let maximumSide = 1920
    static let maximumArea = 1920 * 1080

    /// 返回 nil 表示可用；否则是设置弹窗里的简短中文原因。
    static func validationMessage(width: Int, height: Int) -> String? {
        guard width % 2 == 0, height % 2 == 0 else { return CWL("宽度和高度需为偶数。") }
        // 480×192 是 Android 官方档：短边低于 240，但 CarPlay 源画布会放大到 960×384。
        if width == 480, height == 192 { return nil }
        guard (minimumSide...maximumSide).contains(width), (minimumSide...maximumSide).contains(height) else {
            return CWL("宽度和高度需在 240–1920 之间（480×192 除外）。")
        }
        guard width * height <= maximumArea else { return CWL("画面面积不能超过 1920×1080。") }
        return nil
    }

    static func valid(width: Int, height: Int) -> Bool {
        validationMessage(width: width, height: height) == nil
    }

    /// CarPlay 要求每边至少 320 像素；小屏仪表取能达标的最小整数倍作为源画布，
    /// NiuOutput 再缩放到 `width`×`height` 后编码。
    var sourceCanvas: (width: Int, height: Int) {
        guard width > 0, height > 0 else { return (width, height) }
        let shortest = min(width, height)
        let factor = max(1, (DisplayViewArea.minimumSide + shortest - 1) / shortest)
        return (width * factor, height * factor)
    }

    // 旧版本只保存宽度（按 5:3 推算高度）。保留同一个键，让已保存的选择在升级后仍然生效。
    private static let widthKey = "niuVideo.width"
    private static let heightKey = "niuVideo.height"

    static func load(defaults: UserDefaults = .standard) -> NiuResolution {
        guard defaults.object(forKey: widthKey) != nil else { return .w800 }
        let width = defaults.integer(forKey: widthKey)
        guard defaults.object(forKey: heightKey) != nil else {
            // 旧版只写宽度：只接受当时存在的三个 NX 档，其余当作损坏数据回落到默认值。
            return legacy.first { $0.width == width } ?? .w800
        }
        let height = defaults.integer(forKey: heightKey)
        return valid(width: width, height: height) ? NiuResolution(width: width, height: height) : .w800
    }

    func save(defaults: UserDefaults = .standard) {
        defaults.set(width, forKey: Self.widthKey)
        defaults.set(height, forKey: Self.heightKey)
    }
}

/// NIU 发送模式。Android 标准尺寸、iOS 车型预设与自定义分开保存。
enum NiuPreset: String, CaseIterable, Sendable {
    case nxtHyper336 = "android.800x336"
    case niuOS800x480 = "android.800x480"
    case niuOS480x192 = "android.480x192"
    case niuOS1024x600 = "android.1024x600"
    /// 小牛 iOS 车型预设的稳定原始值；不是 Android 官方尺寸，旧存档不受影响。
    case nxtHyper260 = "ios.800x260"
    /// 试配车型：尺寸只是建议值，可在自定义尺寸里改，未实车验证。
    case nxtMaster2025 = "ios.nxt-master-2025"
    case u3All2026 = "ios.u3-2026"
    case custom = "custom"

    static let androidCases: [NiuPreset] = [.nxtHyper336, .niuOS800x480, .niuOS480x192, .niuOS1024x600]
    /// 车型预设页直接列出的四个小牛车型；尺寸与四个 Android 官方尺寸分开保存。
    static let niuModelCases: [NiuPreset] = [.nxtHyper260, .niuOS800x480, .nxtMaster2025, .u3All2026]

    var isAndroidOfficial: Bool { Self.androidCases.contains(self) }

    /// 2025/2026 试配车型：使用时间戳＋倒计数、严格导航启动确认和周期心跳。
    var isExperimentalModel: Bool { self == .nxtMaster2025 || self == .u3All2026 }

    /// 车型预设页显示的机型名；纯尺寸档返回 nil。
    var modelName: String? {
        switch self {
        case .nxtHyper260, .nxtHyper336: return CWL("小牛 NXT Hyper 2024 5 寸")
        case .niuOS800x480: return CWL("小牛 NX 风速 Pro 2026 5 寸")
        case .nxtMaster2025: return CWL("小牛 NXT 大师 2025 5 寸")
        case .u3All2026: return CWL("小牛 U3 全系 2026 4.3 寸")
        default: return nil
        }
    }

    var resolution: NiuResolution? {
        switch self {
        case .nxtHyper260: return .w260
        case .nxtHyper336, .nxtMaster2025: return .w336
        case .niuOS800x480: return .w800
        case .niuOS480x192, .u3All2026: return .w192
        case .niuOS1024x600: return .w1024
        case .custom: return nil
        }
    }

    var title: String {
        switch self {
        case .nxtHyper260: return CWL("800×260 · 小牛 NXT Hyper 2024 5 寸（默认）")
        case .nxtHyper336: return CWL("800×336 · 常规仪表")
        case .niuOS800x480: return CWL("800×480 · 小牛 NX 风速 Pro 2026 5 寸（NIU OS 兼容）")
        case .niuOS480x192: return CWL("480×192 · 480×272 仪表")
        case .niuOS1024x600: return CWL("1024×600 · 大屏仪表")
        case .nxtMaster2025: return CWL("800×336 · 小牛 NXT 大师 2025 5 寸（试配）")
        case .u3All2026: return CWL("480×192 · 小牛 U3 全系 2026 4.3 寸（试配）")
        case .custom: return CWL("自定义尺寸…")
        }
    }

    var detail: String {
        switch self {
        case .nxtHyper260: return CWL("小牛 iOS 默认尺寸 · 默认 60 FPS / 6 Mbps（已选动态时保留） · 未实车验证")
        case .nxtHyper336: return CWL("官方 Wi-Fi 默认尺寸 · 默认 60 FPS / 6 Mbps（已选动态时保留） · 未实车验证")
        case .niuOS800x480: return CWL("NIU OS 兼容尺寸 · 默认 60 FPS / 6 Mbps（已选动态时保留） · 未实车验证")
        case .niuOS480x192: return CWL("480×272 仪表的视频尺寸 · CarPlay 源 960×384 · 默认 60 FPS / 6 Mbps（已选动态时保留） · 未实车验证")
        case .niuOS1024x600: return CWL("大屏仪表 · 默认 60 FPS / 6 Mbps（已选动态时保留） · 未实车验证")
        case .nxtMaster2025: return CWL("建议 800×336（可改） · U3 参考：15 FPS / 源 30 / 1 Mbps / 时间戳＋倒计数 / 严格启动 / 心跳 3 秒 / 超时 10 秒 · 未实车验证")
        case .u3All2026: return CWL("建议 480×192（可改） · 15 FPS / 源 30 / 1 Mbps / 时间戳＋倒计数 / 严格启动 / 心跳 3 秒 / 超时 10 秒 · 未实车验证")
        case .custom: return CWL("自定义尺寸；边距、关键帧、SPS 等级、分片格式和校验可单独调整")
        }
    }

    /// 按画面尺寸分别保存边距。
    func viewAreaVariant(resolution: NiuResolution) -> String? {
        "\(resolution.width)x\(resolution.height)"
    }
}

/// 标准分片的线上格式；与分辨率、预设和校验设置相互独立。
enum NiuFragmentFormat: Int, CaseIterable, Sendable {
    case countdown = 0
    case timestampOffset = 1
    /// 2026 U3 参考格式：时间戳＋倒计数，固定 CRC16。
    case timestampCountdown = 2

    var title: String {
        switch self {
        case .countdown: return CWL("倒计数（标准）")
        case .timestampOffset: return CWL("时间戳＋字节偏移")
        case .timestampCountdown: return CWL("时间戳＋倒计数")
        }
    }

    /// 时间戳＋字节偏移没有校验字段；时间戳＋倒计数固定 CRC16；倒计数可选。
    var supportsChecksumOption: Bool { self == .countdown }
    var usesFixedChecksum: Bool { self == .timestampCountdown }
    var isTimestampFormat: Bool { self != .countdown }

    /// 设置页/摘要里的校验文案；`checksum` 只对可选格式有意义。
    func checksumSummary(_ checksum: NiuFragmentChecksum) -> String {
        switch self {
        case .countdown: return checksum.title
        case .timestampOffset: return CWL("不适用")
        case .timestampCountdown: return CWL("CRC16（固定）")
        }
    }
}

/// 分片格式的独立存档键；默认倒计数。
enum NiuFragmentFormatStore {
    static let key = "niuVideo.fragmentFormat"

    static func load(defaults: UserDefaults = .standard) -> NiuFragmentFormat {
        NiuFragmentFormat(rawValue: defaults.integer(forKey: key)) ?? .countdown
    }

    static func save(_ format: NiuFragmentFormat, defaults: UserDefaults = .standard) {
        defaults.set(format.rawValue, forKey: key)
    }
}

/// 官方 NIU Android 5.20.8 通过精确服务 UUID 推断协议版本。
struct NiuBluetoothServiceMatch: Equatable, Sendable {
    let serviceUUID: String
    let protocolVersion: Int
    let characteristicUUIDs: [String]
}

enum NiuBluetoothCharacteristicPairStatus: Equatable, Sendable {
    case notChecked
    case complete
    case missing
}

/// 只做本地 UUID 识别；不连接、不读写特征、不推断车辆授权或投屏能力。
enum NiuBluetoothServiceIdentifier {
    static let serviceUUIDs: [(uuid: String, protocolVersion: Int)] = [
        ("8ec94e30-f315-4f60-9fb8-838830daea50", 10),
        ("8ec94e30-f315-4f60-9fb8-838830daea51", 20),
        ("8ec94e30-f315-4f60-9fb8-838830daea52", 21)
    ]

    /// 精确、大小写不敏感；按 10 → 20 → 21 的优先级返回第一个匹配服务。
    static func match(serviceUUIDs: [String]) -> NiuBluetoothServiceMatch? {
        let found = Set(serviceUUIDs.map { $0.lowercased() })
        guard let service = NiuBluetoothServiceIdentifier.serviceUUIDs.first(where: {
            found.contains($0.uuid.lowercased())
        }) else { return nil }
        let suffix = String(service.uuid.suffix(4))
        return NiuBluetoothServiceMatch(
            serviceUUID: service.uuid,
            protocolVersion: service.protocolVersion,
            characteristicUUIDs: [
                "8ec94e31-f315-4f60-9fb8-838830da\(suffix)",
                "8ec94e32-f315-4f60-9fb8-838830da\(suffix)"
            ]
        )
    }

    /// `nil` 表示尚未检查；两者都存在才算 complete。
    static func pairStatus(for match: NiuBluetoothServiceMatch,
                          characteristicUUIDs: [String]?) -> NiuBluetoothCharacteristicPairStatus {
        guard let characteristicUUIDs else { return .notChecked }
        let found = Set(characteristicUUIDs.map { $0.lowercased() })
        return match.characteristicUUIDs.allSatisfy { found.contains($0.lowercased()) } ? .complete : .missing
    }
}

/// 预设对应的发送参数原始值。用 Int 而不是 `NiuFrameRate` / `NiuBitrate`，
/// 这样纯设置测试不必编译 VideoToolbox 相关文件。
struct NiuPresetVideoDefaults: Equatable, Sendable {
    let frameRate: Int
    let bitrateMbps: Int
}

extension NiuPreset {
    /// 四个 Android 标准尺寸和新 iOS 默认车型预设在全新安装或显式点选时默认套用 60 FPS / 固定 6 Mbps；
    /// 已选「动态（10–60 FPS）」时保留动态。自定义与两个 2025/2026 试配车型返回 nil，
    /// 不覆盖已保存的帧率/码率（试配车型走 `modelTransportDefaults`）。
    var standardVideoDefaults: NiuPresetVideoDefaults? {
        switch self {
        case .nxtHyper260, .nxtHyper336, .niuOS800x480, .niuOS480x192, .niuOS1024x600:
            return NiuPresetVideoDefaults(frameRate: 60, bitrateMbps: 6)
        case .nxtMaster2025, .u3All2026, .custom:
            return nil
        }
    }
}

/// 试配车型显式点选时套用的发送参数。全部是原始 Int，方便纯设置测试不编译编码器。
/// 尺寸只是建议值：点选后仍可在「自定义尺寸」里改成偶数范围内的其他大小。
struct NiuModelTransportDefaults: Equatable, Sendable {
    let frameRate: Int
    let sourceFrameRate: Int
    let bitrateMbps: Int
    let keyframeIntervalSeconds: Int
    let format: NiuFragmentFormat
    let strictStart: Bool
    let periodicHeartbeat: Bool
    let heartbeatIntervalSeconds: Int
    let heartbeatTimeoutSeconds: Int
    let responseLogging: Bool
}

extension NiuPreset {
    /// 2025/2026 试配车型按 U3 参考：15 FPS、源 30、固定 1 Mbps、1 秒 GOP、时间戳＋倒计数、
    /// 严格导航启动确认、心跳 3 秒、超时 10 秒、回包日志关闭。用户可逐项覆盖。
    var modelTransportDefaults: NiuModelTransportDefaults? {
        guard isExperimentalModel else { return nil }
        return NiuModelTransportDefaults(frameRate: 15, sourceFrameRate: 30, bitrateMbps: 1,
                                         keyframeIntervalSeconds: 1, format: .timestampCountdown,
                                         strictStart: true, periodicHeartbeat: true,
                                         heartbeatIntervalSeconds: 3, heartbeatTimeoutSeconds: 10,
                                         responseLogging: false)
    }

    /// 旧车型、官方尺寸和自定义尺寸的保守互通默认：保留旧握手，不启用心跳/超时/回包日志。
    /// 从试配车型切回时用它复位，避免旧仪表在严格模式下一直等不到 ACK。
    static let legacyTransportDefaults = NiuModelTransportDefaults(
        frameRate: 60, sourceFrameRate: 60, bitrateMbps: 6, keyframeIntervalSeconds: 1,
        format: .countdown, strictStart: false, periodicHeartbeat: false,
        heartbeatIntervalSeconds: 3, heartbeatTimeoutSeconds: 0, responseLogging: false)
}

/// 关键帧（IDR）与静止画面补帧间隔。所有预设默认 1 秒。
enum NiuKeyframeInterval: Int, CaseIterable, Sendable {
    case second1 = 1
    case second2 = 2

    var title: String {
        switch self {
        case .second1: return CWL("1 秒（默认）")
        case .second2: return CWL("2 秒（更省码率）")
        }
    }
}

/// 手写 SPS 的 level_idc；`auto` 保留 VideoToolbox 原始 SPS。
enum NiuSPSLevel: Int, CaseIterable, Sendable {
    case auto = 0
    case level22 = 22
    case level30 = 30
    case level31 = 31
    case level32 = 32
    case level40 = 40
    case level42 = 42

    var title: String {
        switch self {
        case .auto: return CWL("自动（0，保留原始 SPS）")
        case .level22: return "2.2（22）"
        case .level30: return "3.0（30）"
        case .level31: return "3.1（31）"
        case .level32: return "3.2（32）"
        case .level40: return "4.0（40）"
        case .level42: return "4.2（42）"
        }
    }

    var levelIDC: UInt8? { self == .auto ? nil : UInt8(rawValue) }

    /// 旧 NX 存档迁移时按原规则推算初始声明：≤27 FPS 用 2.2，更高用 3.0。
    /// 只用于早期 800×480 / 720×432 / 640×384 占位尺寸。
    static func legacyInitialLevel(width: Int, height: Int, frameRate: Int) -> NiuSPSLevel {
        let macroblocks = ((width + 15) / 16) * ((height + 15) / 16)
        guard macroblocks > 0 else { return .auto }
        let maxFPSForLevel22 = 40_500 / macroblocks
        return frameRate <= maxFPSForLevel22 ? .level22 : .level30
    }
}

/// 标准分片尾部的 2 字节校验。时间戳＋字节偏移格式没有校验字段，始终不适用。
enum NiuFragmentChecksum: Int, CaseIterable, Sendable {
    case crc16 = 1
    case zero = 0

    var title: String {
        switch self {
        case .crc16: return CWL("CRC16（默认）")
        case .zero: return CWL("00 00（兼容旧写法）")
        }
    }
}

/// 自动刷新计时。`NiuAutoRefresh` 保存的是毫秒，而发送循环用 systemUptime 秒计时，
/// 必须先把毫秒换算成秒再比较，否则 3 秒档会变成约 50 分钟一次。
enum NiuAutoRefreshSchedule {
    /// `rawMilliseconds <= 0`（关闭）永不触发。
    static func isDue(rawMilliseconds: Int, elapsed: TimeInterval) -> Bool {
        guard rawMilliseconds > 0 else { return false }
        return elapsed >= Double(rawMilliseconds) / 1000
    }
}

/// 动态（10–60 FPS）的发送节奏。纯逻辑：只根据“画面是否变化”和调用方给的单调时间
/// 决定目标 FPS，不读系统时间、不持有画面。NiuOutput 在编码队列上用现有指纹
/// （`hash != lastSentHash`）喂入，因此不需要额外采样、定时器或像素拷贝。
/// 它与「自动刷新画面」「大变化后刷新画面」完全独立，不会触发刷新。
struct NiuAutoFrameRateSchedule: Equatable, Sendable {
    /// 静止时仍以较低频率抽样检测变化，避免 0 FPS 和除零。
    static let idleFPS = 10
    /// 刚检测到变化、尚未持续时的目标。
    static let changedFPS = 30
    /// 连续变化（如拖动地图）时的目标；实际发送还会受源帧率上限约束。
    static let sustainedFPS = 60
    /// 持续变化停止后保持 60 FPS 的时间，之后先回落到 30 FPS。
    static let highHold: TimeInterval = 0.2
    /// 最后一次变化后的宽限时间；超过后回落到静止帧率。
    static let quietHysteresis: TimeInterval = 0.6
    /// 两次变化间隔不超过该值才算同一段连续变化。
    static let changeGap: TimeInterval = 0.12
    /// 连续变化样本数达到该值才升到 60 FPS；孤立变化最高 30 FPS。
    static let sustainedChanges = 4
    /// 动态档允许的最高目标帧率。
    static let maximumFPS = 60

    private(set) var lastChangeAt: TimeInterval?
    private(set) var changes = 0

    init() {}

    /// 记录一帧是否与上一张已编码画面不同，并返回此刻的目标帧率。
    /// 未变化时也必须调用，目标会随时间自然回落；返回值始终为正。
    mutating func record(changed: Bool, at now: TimeInterval) -> Int {
        if changed {
            let continuesBurst = lastChangeAt.map { now - $0 <= Self.changeGap } ?? false
            if !continuesBurst { changes = 0 }
            changes += 1
            lastChangeAt = now
        }
        return target(at: now)
    }

    /// 纯查询，不改变状态；发送循环用它决定下一次发送间隔。
    /// 只有连续、重复的变化才升到 60；变化停止后先回落到 30，再回落到 10。
    func target(at now: TimeInterval) -> Int {
        guard let last = lastChangeAt else { return Self.idleFPS }
        let quiet = now - last
        guard quiet < Self.quietHysteresis else { return Self.idleFPS }
        if quiet < Self.highHold, changes >= Self.sustainedChanges {
            return Self.sustainedFPS
        }
        return Self.changedFPS
    }

    /// 动态档的硬上限：最高 60 FPS，且不超过解析后的 CarPlay 源帧率；始终为正数。
    static func capped(_ fps: Int, sourceFrameRate: Int) -> Int {
        let source = max(1, min(maximumFPS, sourceFrameRate))
        return max(1, min(fps, source))
    }
}

/// CarPlay 源帧率自动档的纯解析：启动 CarPlay 时按当时的输出帧率选择 30 或 60。
/// 手动 30 / 60 优先；未知存档值按自动处理，返回值始终为正。
enum NiuSourceFrameRateResolver {
    static func resolvedSourceFPS(sourceRaw: Int, outputRaw: Int) -> Int {
        switch sourceRaw {
        case 30: return 30
        case 60: return 60
        default: return outputRaw > 0 && outputRaw <= 30 ? 30 : 60
        }
    }
}

/// 只改写输出码流 SPS 的 level_idc（兼容性声明），不改变编码器或仪表硬件能力。
/// `level == nil` 时原样返回，保留 VideoToolbox 的原始 SPS。
enum NiuSPSLevelEditor {
    static func patchingLevel(_ accessUnit: Data, level: UInt8?) -> Data {
        guard let level else { return accessUnit }
        var bytes = [UInt8](accessUnit)
        var starts: [(offset: Int, length: Int)] = []
        var index = 0
        while index + 2 < bytes.count {
            if bytes[index] == 0, bytes[index + 1] == 0 {
                if bytes[index + 2] == 1 {
                    starts.append((index, 3)); index += 3; continue
                }
                if index + 3 < bytes.count, bytes[index + 2] == 0, bytes[index + 3] == 1 {
                    starts.append((index, 4)); index += 4; continue
                }
            }
            index += 1
        }
        guard let first = starts.first, bytes.prefix(first.offset).allSatisfy({ $0 == 0 }) else {
            return accessUnit
        }
        var changed = false
        for (unitIndex, start) in starts.enumerated() {
            let begin = start.offset + start.length
            let end = unitIndex + 1 < starts.count ? starts[unitIndex + 1].offset : bytes.count
            guard end > begin else { return accessUnit }
            guard end - begin >= 4, bytes[begin] & 0x1f == 7 else { continue }
            let levelIndex = begin + 3
            if bytes[levelIndex] != level {
                bytes[levelIndex] = level
                changed = true
            }
        }
        return changed ? Data(bytes) : accessUnit
    }
}

enum NiuPacketBuilder {
    static let maximumFragment = 4096
    /// 时间戳＋倒计数格式的单个 H.264 访问单元上限（2 MiB）。
    static let maximumAccessUnit = 2 * 1024 * 1024
    /// 时间戳＋倒计时的分片序号按 255 循环（零基）。
    static let chunkIndexModulus = 255

    /// 标准分片：`5A A5 | u16BE(13+fragment+3) | 03 05 | 6B 保留 |
    /// u24BE(整帧长度) | u16BE(倒计数分片号) | chunk | u16BE 校验 | 96`。
    /// `checksum` 为 true 时写 CRC16，否则写兼容的 `00 00`。
    static func standardPackets(for accessUnit: Data, checksum: Bool) -> [Data] {
        guard !accessUnit.isEmpty, accessUnit.count <= 0xFF_FFFF else { return [] }
        let count = (accessUnit.count + maximumFragment - 1) / maximumFragment
        let base = accessUnit.startIndex
        var result: [Data] = []
        result.reserveCapacity(count)
        for index in 0..<count {
            let start = base + index * maximumFragment
            let end = min(start + maximumFragment, accessUnit.endIndex)
            let fragmentLength = end - start
            let wireLength = 13 + fragmentLength + 3
            var packet = Data(capacity: 4 + wireLength)
            packet.append(contentsOf: [0x5a, 0xa5])
            appendUInt16(wireLength, to: &packet)
            packet.append(contentsOf: [0x03, 0x05])
            packet.append(contentsOf: [0, 0, 0, 0, 0, 0])
            appendUInt24(accessUnit.count, to: &packet)
            appendUInt16(count - 1 - index, to: &packet)
            packet.append(accessUnit[start..<end])
            let sum = checksum ? crc16(packet) : 0
            appendUInt16(Int(sum), to: &packet)
            packet.append(0x96)
            result.append(packet)
        }
        return result
    }

    /// 时间戳＋字节偏移分片：`5A A5 | u16BE(chunk+16) | 03 05 | u32BE(毫秒时间戳) |
    /// 4C | u32BE(整帧长度) | u32BE(偏移) | chunk | 96`，无 CRC、无倒计数。
    static func timestampOffsetPackets(for accessUnit: Data, timestampMilliseconds: UInt64) -> [Data] {
        guard !accessUnit.isEmpty, accessUnit.count <= Int(UInt32.max) else { return [] }
        let count = (accessUnit.count + maximumFragment - 1) / maximumFragment
        let base = accessUnit.startIndex
        let timestamp = UInt32(truncatingIfNeeded: timestampMilliseconds)
        let fullLength = UInt32(truncatingIfNeeded: accessUnit.count)
        var result: [Data] = []
        result.reserveCapacity(count)
        for index in 0..<count {
            let offset = index * maximumFragment
            let start = base + offset
            let end = min(start + maximumFragment, accessUnit.endIndex)
            let chunkLength = end - start
            let wireLength = 16 + chunkLength
            var packet = Data(capacity: 4 + wireLength)
            packet.append(contentsOf: [0x5a, 0xa5])
            appendUInt16(wireLength, to: &packet)
            packet.append(contentsOf: [0x03, 0x05])
            appendUInt32(timestamp, to: &packet)
            packet.append(0x4c)
            appendUInt32(fullLength, to: &packet)
            appendUInt32(UInt32(truncatingIfNeeded: offset), to: &packet)
            packet.append(accessUnit[start..<end])
            packet.append(0x96)
            result.append(packet)
        }
        return result
    }

    /// 时间戳＋倒计数分片（2026 U3 参考格式）：
    /// `5A A5 | u16BE(chunk+16) | 03 05 | u8(分片号 % 255) | u32BE(Unix 秒) |
    /// u32BE(整帧长度) | u16BE(剩余分片数) | chunk | u16BE(CRC16) | 96`。
    /// 同一访问单元的所有分片共用同一个 32 位 Unix 秒时间戳；CRC16 始终存在。
    static func timestampCountdownPackets(for accessUnit: Data, timestampSeconds: UInt64) -> [Data] {
        guard !accessUnit.isEmpty, accessUnit.count <= maximumAccessUnit else { return [] }
        let count = (accessUnit.count + maximumFragment - 1) / maximumFragment
        let base = accessUnit.startIndex
        let timestamp = UInt32(truncatingIfNeeded: timestampSeconds)
        let fullLength = UInt32(accessUnit.count)
        var result: [Data] = []
        result.reserveCapacity(count)
        for index in 0..<count {
            let start = base + index * maximumFragment
            let end = min(start + maximumFragment, accessUnit.endIndex)
            let chunkLength = end - start
            let wireLength = 16 + chunkLength
            var packet = Data(capacity: 4 + wireLength)
            packet.append(contentsOf: [0x5a, 0xa5])
            appendUInt16(wireLength, to: &packet)
            packet.append(contentsOf: [0x03, 0x05])
            packet.append(UInt8(index % chunkIndexModulus))
            appendUInt32(timestamp, to: &packet)
            appendUInt32(fullLength, to: &packet)
            appendUInt16(count - 1 - index, to: &packet)
            packet.append(accessUnit[start..<end])
            appendUInt16(Int(crc16(packet)), to: &packet)
            packet.append(0x96)
            result.append(packet)
        }
        return result
    }

    /// Android 5.20.8 Li3/h.b 使用的 CRC16：初值 0xFFFF，低位优先，多项式 0xE32A，无最终异或。
    static func crc16(_ data: Data) -> UInt16 {
        var crc: UInt16 = 0xFFFF
        for byte in data {
            crc ^= UInt16(byte)
            for _ in 0..<8 {
                crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xE32A : crc >> 1
            }
        }
        return crc
    }

    private static func appendUInt16(_ value: Int, to data: inout Data) {
        data.append(UInt8((value >> 8) & 0xff))
        data.append(UInt8(value & 0xff))
    }

    private static func appendUInt24(_ value: Int, to data: inout Data) {
        data.append(UInt8((value >> 16) & 0xff))
        data.append(UInt8((value >> 8) & 0xff))
        data.append(UInt8(value & 0xff))
    }

    private static func appendUInt32(_ value: UInt32, to data: inout Data) {
        data.append(UInt8((value >> 24) & 0xff))
        data.append(UInt8((value >> 16) & 0xff))
        data.append(UInt8((value >> 8) & 0xff))
        data.append(UInt8(value & 0xff))
    }
}

/// 周期心跳发送间隔（秒）。iOS 默认关闭心跳，但保存的间隔默认 3 秒。
enum NiuHeartbeatInterval: Int, CaseIterable, Sendable {
    case second1 = 1
    case second2 = 2
    case second3 = 3
    case second5 = 5

    var title: String {
        self == .second3 ? CWL("3 秒（默认）") : "\(rawValue) 秒"
    }
    var seconds: TimeInterval { TimeInterval(rawValue) }
}

/// 心跳超时检测；关闭时不做超时断开。10 秒是 2026 U3 试配默认。
enum NiuHeartbeatTimeout: Int, CaseIterable, Sendable {
    case off = 0
    case second10 = 10
    case second15 = 15
    case second30 = 30

    var title: String {
        self == .off ? CWL("关闭（默认）") : "\(rawValue) 秒"
    }
    var seconds: TimeInterval { TimeInterval(rawValue) }
}

/// 仪表互通的五个独立存档项。与分辨率、帧率、分片格式等互不影响；
/// 旧用户默认全部关闭（心跳间隔仍保存默认 3 秒）。
struct NiuTransportSettings: Equatable, Sendable {
    var strictStart = false
    var periodicHeartbeat = false
    var heartbeatInterval: NiuHeartbeatInterval = .second3
    var heartbeatTimeout: NiuHeartbeatTimeout = .off
    var responseLogging = false

    static let strictStartKey = "niuVideo.strictStart"
    static let periodicHeartbeatKey = "niuVideo.periodicHeartbeat"
    static let heartbeatIntervalKey = "niuVideo.heartbeatInterval"
    static let heartbeatTimeoutKey = "niuVideo.heartbeatTimeout"
    static let responseLoggingKey = "niuVideo.responseLogging"
    static let keys = [strictStartKey, periodicHeartbeatKey, heartbeatIntervalKey,
                       heartbeatTimeoutKey, responseLoggingKey]

    static func load(defaults: UserDefaults = .standard) -> NiuTransportSettings {
        var settings = NiuTransportSettings()
        if defaults.object(forKey: strictStartKey) != nil {
            settings.strictStart = defaults.bool(forKey: strictStartKey)
        }
        if defaults.object(forKey: periodicHeartbeatKey) != nil {
            settings.periodicHeartbeat = defaults.bool(forKey: periodicHeartbeatKey)
        }
        if defaults.object(forKey: heartbeatIntervalKey) != nil,
           let interval = NiuHeartbeatInterval(rawValue: defaults.integer(forKey: heartbeatIntervalKey)) {
            settings.heartbeatInterval = interval
        }
        if defaults.object(forKey: heartbeatTimeoutKey) != nil,
           let timeout = NiuHeartbeatTimeout(rawValue: defaults.integer(forKey: heartbeatTimeoutKey)) {
            settings.heartbeatTimeout = timeout
        }
        if defaults.object(forKey: responseLoggingKey) != nil {
            settings.responseLogging = defaults.bool(forKey: responseLoggingKey)
        }
        return settings
    }

    func save(defaults: UserDefaults = .standard) {
        defaults.set(strictStart, forKey: Self.strictStartKey)
        defaults.set(periodicHeartbeat, forKey: Self.periodicHeartbeatKey)
        defaults.set(heartbeatInterval.rawValue, forKey: Self.heartbeatIntervalKey)
        defaults.set(heartbeatTimeout.rawValue, forKey: Self.heartbeatTimeoutKey)
        defaults.set(responseLogging, forKey: Self.responseLoggingKey)
    }
}

/// 仪表回包的纯解码结果。只描述帧本身；不读写 socket、不读系统时间。
enum NiuResponseFrameKind: Equatable, Sendable {
    /// 06 07、序号 0、有效 CRC、payload 恰好 1 字节且为 0：导航启动成功。
    case startAcknowledged
    /// 06 07、序号 0、payload 恰好 1 字节但状态非 0：仪表拒绝。
    case refusal(status: UInt8)
    /// 06 09 心跳；只接受总长 14 字节、序号 0 的简化回包（校验可能沿用请求值）。
    case heartbeat
    /// 05 09、序号 0、payload 00 00 00 01：仪表回显握手（只用于存活性，不是 ACK）。
    case handshakeEcho
    case ignored(type: UInt8, subtype: UInt8)
    case malformedShape
    case invalidChecksum(type: UInt8, subtype: UInt8)

    var isStartAcknowledged: Bool { self == .startAcknowledged }
    var isRefusal: Bool { if case .refusal = self { return true }; return false }
    var isHeartbeat: Bool { self == .heartbeat }
    /// 有效心跳、成功 ACK，以及 05/09 握手回显都说明仪表仍在线；回显只用于存活性，
    /// 绝不作为导航启动 ACK。
    var isLiveResponse: Bool { isStartAcknowledged || isHeartbeat || self == .handshakeEcho }
}

/// 回包日志用元数据：只有类型/序号/长度/CRC/状态，绝不包含 payload 内容或凭据。
struct NiuResponseFrameMetadata: Equatable, Sendable {
    let type: UInt8
    let subtype: UInt8
    let sequence: UInt8
    let payloadLength: Int
    let totalLength: Int
    let checksumValid: Bool
    let status: UInt8?

    /// 例如 `回包 06/07 seq 0 · 7 B · CRC 有效 · 状态 0`。
    var summary: String {
        var parts = [String(format: "回包 %02X/%02X seq %02X", Int(type), Int(subtype), Int(sequence)),
                     CWL("{1} B", [String(totalLength)]),
                     checksumValid ? CWL("CRC 有效") : CWL("CRC 无效")]
        if let status { parts.append(CWL("状态 {1}", [String(status)])) }
        return parts.joined(separator: " · ")
    }
}

/// 仪表回包解码。完整帧（含 `5A A5` 与长度字段）作为输入，先校验形状和尾部，
/// 再校验 CRC；唯一例外是 14 字节的 06/09 序号 0 厂商心跳（校验可能是请求值）。
enum NiuResponseFrameDecoder {
    static let vendorHeartbeatTotalLength = 14
    /// 06/07 导航启动 ACK 的等待上限（单调时钟秒）。
    static let acknowledgementDeadline: TimeInterval = 10

    static func decode(_ frame: Data) -> NiuResponseFrameKind {
        let bytes = [UInt8](frame)
        guard bytes.count >= 10, bytes[0] == 0x5a, bytes[1] == 0xa5 else { return .malformedShape }
        let declared = Int(bytes[2]) << 8 | Int(bytes[3])
        guard declared == bytes.count - 4, declared >= 6 else { return .malformedShape }
        guard bytes[bytes.count - 1] == 0x96 else { return .malformedShape }
        let type = bytes[4], subtype = bytes[5], sequence = bytes[6]
        let payloadEnd = bytes.count - 3
        let checksumOffset = payloadEnd
        let checksum = UInt16(bytes[checksumOffset]) << 8 | UInt16(bytes[checksumOffset + 1])
        let computed = NiuPacketBuilder.crc16(frame.prefix(checksumOffset))
        let checksumValid = checksum == computed
        // 厂商心跳只允许这一种窄形状例外：总长 14、06/09、序号 0。
        if bytes.count == vendorHeartbeatTotalLength, type == 0x06, subtype == 0x09, sequence == 0 {
            return .heartbeat
        }
        guard checksumValid else { return .invalidChecksum(type: type, subtype: subtype) }
        switch (type, subtype) {
        case (0x06, 0x07) where sequence == 0:
            guard payloadEnd - 7 == 1 else { return .malformedShape }
            let status = bytes[7]
            return status == 0 ? .startAcknowledged : .refusal(status: status)
        case (0x06, 0x09):
            // 14 字节、序号 0 的心跳已在上面处理；其他形状即使 CRC 有效也不算心跳。
            return .ignored(type: type, subtype: subtype)
        case (0x05, 0x09) where sequence == 0:
            let payload = bytes[7..<payloadEnd]
            guard payload.count == 4, payload.elementsEqual([0x00, 0x00, 0x00, 0x01]) else {
                return .ignored(type: type, subtype: subtype)
            }
            return .handshakeEcho
        default:
            return .ignored(type: type, subtype: subtype)
        }
    }

    static func metadata(_ frame: Data) -> NiuResponseFrameMetadata? {
        let bytes = [UInt8](frame)
        guard bytes.count >= 10, bytes[0] == 0x5a, bytes[1] == 0xa5 else { return nil }
        let declared = Int(bytes[2]) << 8 | Int(bytes[3])
        guard declared == bytes.count - 4, declared >= 6 else { return nil }
        let checksumOffset = bytes.count - 3
        let checksum = UInt16(bytes[checksumOffset]) << 8 | UInt16(bytes[checksumOffset + 1])
        let status: UInt8? = bytes[4] == 0x06 && bytes[5] == 0x07 && bytes.count - 3 - 7 == 1 ? bytes[7] : nil
        return NiuResponseFrameMetadata(type: bytes[4], subtype: bytes[5], sequence: bytes[6],
                                        payloadLength: bytes.count - 3 - 7,
                                        totalLength: bytes.count,
                                        checksumValid: checksum == NiuPacketBuilder.crc16(frame.prefix(checksumOffset)),
                                        status: status)
    }
}

/// 严格导航启动确认的纯状态机。调用方注入单调时间，测试完全确定。
struct NiuStartAcknowledgementGate: Equatable, Sendable {
    enum Outcome: Equatable, Sendable {
        case inactive
        case waiting
        case acknowledged
        case refused(UInt8)
        case timedOut
        case cancelled
    }

    private(set) var isEnabled = false
    private(set) var begunAt: TimeInterval?
    private(set) var acknowledged = false
    private(set) var refusedStatus: UInt8?
    private(set) var cancelled = false

    init(isEnabled: Bool = false) { self.isEnabled = isEnabled }

    /// 每个新 TCP 连接调用一次；strict 关闭时立即视为可发送。
    mutating func begin(at now: TimeInterval, enabled: Bool) {
        isEnabled = enabled
        begunAt = now
        acknowledged = false
        refusedStatus = nil
        cancelled = false
    }

    /// 只接受严格的 06/07 结果；必须在确认窗口内收到，且第一次成功/拒绝后不再改变。
    /// 其他回包、CRC 错误、迟到的 ACK 和未知负载都不改变状态。
    mutating func record(_ response: NiuResponseFrameKind, at now: TimeInterval) {
        guard isEnabled, !cancelled, !acknowledged, refusedStatus == nil else { return }
        guard let begunAt, now >= begunAt,
              now - begunAt < NiuResponseFrameDecoder.acknowledgementDeadline else { return }
        switch response {
        case .startAcknowledged: acknowledged = true
        case .refusal(let status): refusedStatus = status
        default: break
        }
    }

    /// 停止/深度刷新时调用；之后旧回包不能再改变状态。
    mutating func cancel() {
        cancelled = true
        acknowledged = false
        refusedStatus = nil
    }

    func outcome(at now: TimeInterval,
                 deadline: TimeInterval = NiuResponseFrameDecoder.acknowledgementDeadline) -> Outcome {
        guard isEnabled else { return .inactive }
        if cancelled { return .cancelled }
        if let status = refusedStatus { return .refused(status) }
        if acknowledged { return .acknowledged }
        guard let begunAt else { return .waiting }
        return now - begunAt >= deadline ? .timedOut : .waiting
    }

    /// 严格模式只有成功 ACK 后才允许发送视频；strict 关闭保持旧行为。
    func allowsVideo(at now: TimeInterval,
                     deadline: TimeInterval = NiuResponseFrameDecoder.acknowledgementDeadline) -> Bool {
        switch outcome(at: now, deadline: deadline) {
        case .inactive, .acknowledged: return true
        case .waiting, .refused, .timedOut, .cancelled: return false
        }
    }
}

/// 周期心跳与超时检测的纯状态；每个连接重置。时间由调用方注入。
struct NiuHeartbeatState: Equatable, Sendable {
    var isEnabled: Bool
    var interval: TimeInterval
    var timeout: TimeInterval

    private(set) var startedAt: TimeInterval?
    /// 只记录有效心跳或成功的 06/07 ACK。
    private(set) var lastValidResponseAt: TimeInterval?
    private(set) var nextBeatAt: TimeInterval?

    init(isEnabled: Bool = false, interval: TimeInterval = 3, timeout: TimeInterval = 0) {
        self.isEnabled = isEnabled
        self.interval = max(0, interval)
        self.timeout = max(0, timeout)
    }

    mutating func restart(at now: TimeInterval) {
        startedAt = now
        lastValidResponseAt = nil
        nextBeatAt = isEnabled && interval > 0 ? now + interval : nil
    }

    mutating func recordValidResponse(at now: TimeInterval) {
        lastValidResponseAt = now
    }

    /// 到点后推进下一次发送时间；返回 true 表示调用方应发一帧 05/09。
    mutating func takeBeatIfDue(at now: TimeInterval) -> Bool {
        guard isEnabled, interval > 0, let due = nextBeatAt, now >= due else { return false }
        nextBeatAt = now + interval
        return true
    }

    /// 超时从最近一次有效回包或连接建立时开始计；没有回包也会超时。
    func isTimedOut(at now: TimeInterval) -> Bool {
        guard timeout > 0, let startedAt else { return false }
        let base = lastValidResponseAt ?? startedAt
        return now - base >= timeout
    }

    /// 时间被回拨或尚未启动时不会误判超时。
    var hasStarted: Bool { startedAt != nil }
}

enum NiuPresetStore {
    static let key = "niuVideo.preset"
    /// 旧版 `legacy.nx` 原始值；只用于迁移识别，不再作为可选模式。
    static let legacyValue = "legacy.nx"
    /// 旧版 2025 实验档原始值；只用于迁移为自定义 800×480 + 时间戳格式。
    static let timestampExperimentalValue = "experimental.nx2025pro5"

    struct LoadResult: Equatable, Sendable {
        let preset: NiuPreset
        let migratedFromLegacyNX: Bool
        let migratedFromTimestampExperimental: Bool
    }

    /// 旧模式迁移为自定义：保留已存尺寸、帧率、码率，其余初始值由调用方补。
    static func loadResult(defaults: UserDefaults = .standard, resolution: NiuResolution) -> LoadResult {
        if let raw = defaults.string(forKey: key) {
            if raw == legacyValue {
                defaults.set(NiuPreset.custom.rawValue, forKey: key)
                return LoadResult(preset: .custom, migratedFromLegacyNX: true,
                                  migratedFromTimestampExperimental: false)
            }
            if raw == timestampExperimentalValue {
                defaults.set(NiuPreset.custom.rawValue, forKey: key)
                return LoadResult(preset: .custom, migratedFromLegacyNX: false,
                                  migratedFromTimestampExperimental: true)
            }
            if let preset = NiuPreset(rawValue: raw) {
                return LoadResult(preset: preset, migratedFromLegacyNX: false,
                                  migratedFromTimestampExperimental: false)
            }
        }
        // 无模式键：早期 800×480 / 720×432 / 640×384 视为旧 NX 存档，其余按自定义迁移。
        let migrated = resolution.isLegacyNXPreset
        defaults.set(NiuPreset.custom.rawValue, forKey: key)
        return LoadResult(preset: .custom, migratedFromLegacyNX: migrated,
                          migratedFromTimestampExperimental: false)
    }

    static func load(defaults: UserDefaults = .standard, resolution: NiuResolution) -> NiuPreset {
        loadResult(defaults: defaults, resolution: resolution).preset
    }

    static func save(_ preset: NiuPreset, defaults: UserDefaults = .standard) {
        defaults.set(preset.rawValue, forKey: key)
    }
}

#if canImport(UIKit)
import UIKit

/// Pixel margin with a value label and a stepper, sized for a settings row accessory.
final class MarginStepper: UIControl {
    private let stepper = UIStepper()
    private let label = UILabel()

    var value: Int {
        get { Int(stepper.value) }
        set { stepper.value = Double(newValue); label.text = "\(Int(stepper.value)) px" }
    }

    init(maximum: Int, step: Int = 8) {
        super.init(frame: .zero)
        stepper.minimumValue = 0
        stepper.maximumValue = Double(max(0, maximum))
        stepper.stepValue = Double(step)
        stepper.autorepeat = true
        label.font = .monospacedDigitSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .body).pointSize, weight: .regular)
        label.textColor = .secondaryLabel
        label.textAlignment = .right
        let stack = UIStackView(arrangedSubviews: [label, stepper])
        stack.spacing = 10
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            label.widthAnchor.constraint(equalToConstant: 72),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor), stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor), stack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        stepper.addAction(UIAction { [unowned self] _ in
            label.text = "\(value) px"
            sendActions(for: .valueChanged)
        }, for: .valueChanged)
        value = 0
        // As a table accessory view the frame is not managed by Auto Layout.
        frame.size = systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isEnabled: Bool { didSet { stepper.isEnabled = isEnabled } }
}

/// Output frame (black) with the CarPlay area (green), drawn to scale.
final class ViewAreaPreview: UIView {
    private var frameSize = (width: 16, height: 9)
    private var area = DisplayViewArea.Rect(x: 0, y: 0, width: 16, height: 9)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isAccessibilityElement = true
        heightAnchor.constraint(equalToConstant: 150).isActive = true
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func update(width: Int, height: Int, area: DisplayViewArea.Rect) {
        frameSize = (max(1, width), max(1, height))
        self.area = area
        accessibilityLabel = CWL("CarPlay 区域 {1}×{2}，输出画面 {3}×{4}",
                                 [String(area.width), String(area.height), String(width), String(height)])
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        let bounds = self.bounds.insetBy(dx: 16, dy: 10)
        let scale = min(bounds.width / CGFloat(frameSize.width), bounds.height / CGFloat(frameSize.height))
        let outer = CGRect(x: bounds.midX - CGFloat(frameSize.width) * scale / 2,
                           y: bounds.midY - CGFloat(frameSize.height) * scale / 2,
                           width: CGFloat(frameSize.width) * scale, height: CGFloat(frameSize.height) * scale)
        UIColor.black.setFill()
        UIBezierPath(roundedRect: outer, cornerRadius: 4).fill()
        let inner = CGRect(x: outer.minX + CGFloat(area.x) * scale, y: outer.minY + CGFloat(area.y) * scale,
                           width: CGFloat(area.width) * scale, height: CGFloat(area.height) * scale)
        UIColor.systemGreen.withAlphaComponent(0.35).setFill()
        let path = UIBezierPath(rect: inner)
        path.fill()
        UIColor.systemGreen.setStroke()
        path.lineWidth = 1.5
        path.stroke()
        UIColor.separator.setStroke()
        let border = UIBezierPath(roundedRect: outer, cornerRadius: 4)
        border.lineWidth = 1
        border.stroke()
    }
}
#endif
