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
    // 小牛 Wi-Fi 投屏（63）：仅旧 NX 模式沿用 NX 风速 Pro 5 寸顶部状态栏 48 px 默认边距。
    private static let niuOutputID = 63
    private static let niuDefaultAppliedKey = "carPlayViewArea.niuTop48.1_5_31"
    private static func key(_ output: Int, variant: String? = nil) -> String {
        variant.map { "carPlayViewArea.\(output).\($0)" } ?? "carPlayViewArea.\(output)"
    }

    /// 出厂默认显示区域；用户保存过的值优先。非默认尺寸默认全屏，仅旧 NX 预设带顶部边距。
    private static func defaultArea(output: Int, variant: String? = nil) -> DisplayViewArea {
        guard variant == nil else { return .full }
        switch output {
        case kove800XHardOutputID: DisplayViewArea(bottom: 30)
        case niuOutputID: DisplayViewArea(top: 48)
        default: .full
        }
    }

    /// `variant` 区分同一输出的不同画面尺寸，留空表示沿用原有（按输出保存）的边距。
    static func load(output: Int, variant: String? = nil, defaults: UserDefaults = .standard) -> DisplayViewArea {
        // 1.5.31 首次启动把小牛默认上边距设为 48 px；只执行一次，之后尊重用户调整。
        if variant == nil, output == niuOutputID, !defaults.bool(forKey: niuDefaultAppliedKey) {
            let area = DisplayViewArea(top: 48)
            area.save(output: output, defaults: defaults)
            defaults.set(true, forKey: niuDefaultAppliedKey)
            return area
        }
        guard let values = defaults.array(forKey: key(output, variant: variant)) as? [Int], values.count == 4 else {
            return defaultArea(output: output, variant: variant)
        }
        return DisplayViewArea(left: values[0], right: values[1], top: values[2], bottom: values[3])
    }

    func save(output: Int, variant: String? = nil, defaults: UserDefaults = .standard) {
        if isFull && Self.defaultArea(output: output, variant: variant).isFull {
            defaults.removeObject(forKey: Self.key(output, variant: variant))
        } else {
            defaults.set([left, right, top, bottom], forKey: Self.key(output, variant: variant))
        }
    }
}

/// 小牛 Wi-Fi 投屏（TCP 11119）的画面尺寸。
///
/// 800×336 / 800×480 / 480×192 / 1024×600 来自 Android 5.20.8 的官方 Wi-Fi 投屏
/// 选择逻辑；只有旧 NX 风速 Pro 5 寸的 800×480 有实车记录，其他尺寸和机型都未实车验证。
struct NiuResolution: Equatable, Sendable {
    let width: Int
    let height: Int

    static let w336 = NiuResolution(width: 800, height: 336)
    static let w800 = NiuResolution(width: 800, height: 480)
    static let w720 = NiuResolution(width: 720, height: 432)
    static let w640 = NiuResolution(width: 640, height: 384)
    static let w1024 = NiuResolution(width: 1024, height: 600)
    static let w480 = NiuResolution(width: 480, height: 272)
    static let w192 = NiuResolution(width: 480, height: 192)
    static let w360 = NiuResolution(width: 360, height: 360)
    static let w320 = NiuResolution(width: 320, height: 240)

    /// 旧 NX 风速 Pro 5 寸的 800×480；仅此尺寸有项目实车记录。
    static let verified = w800
    /// 四个 Android 官方 Wi-Fi 投屏尺寸，设置里按此顺序一键套用官方编码参数。
    static let androidPresets: [NiuResolution] = [w336, w800, w192, w1024]
    /// 旧 NX 档：继续使用 SPS 等级改写和共享的顶部 48 px 边距。
    static let legacy: [NiuResolution] = [w800, w720, w640]
    /// 仅作为实验档提供，不标注机型的尺寸。
    static let experimental: [NiuResolution] = [w480, w360, w320]
    static let presets: [NiuResolution] = androidPresets + experimental + [w720, w640]

    var title: String { "\(width)×\(height)" }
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
        guard max(width, height) <= min(width, height) * 3 else { return CWL("长宽比不能超过 3:1。") }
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

/// NIU 发送模式。四个 Android 官方尺寸与旧 NX / 自定义分开保存，避免 800×480
/// 同时被“官方预设”和“旧 NX”勾中。
enum NiuPreset: String, CaseIterable, Sendable {
    case nxtHyper336 = "android.800x336"
    case niuOS800x480 = "android.800x480"
    case niuOS480x192 = "android.480x192"
    case niuOS1024x600 = "android.1024x600"
    case legacyNX = "legacy.nx"
    case custom = "custom"

    static let androidCases: [NiuPreset] = [.nxtHyper336, .niuOS800x480, .niuOS480x192, .niuOS1024x600]

    var isAndroidOfficial: Bool { Self.androidCases.contains(self) }

    var resolution: NiuResolution? {
        switch self {
        case .nxtHyper336: return .w336
        case .niuOS800x480: return .w800
        case .niuOS480x192: return .w192
        case .niuOS1024x600: return .w1024
        case .legacyNX, .custom: return nil
        }
    }

    var title: String {
        switch self {
        case .nxtHyper336: return CWL("800×336 · 2024 NXT Hyper 5 寸（优先试用）")
        case .niuOS800x480: return CWL("800×480 · NIU OS / Hyper 备选")
        case .niuOS480x192: return CWL("480×192 · 480×272 仪表")
        case .niuOS1024x600: return CWL("1024×600 · 大屏仪表")
        case .legacyNX: return CWL("旧 NX 模式")
        case .custom: return CWL("自定义尺寸…")
        }
    }

    var detail: String {
        switch self {
        case .nxtHyper336: return CWL("Android 预设 · 15 FPS / 1 Mbps · High 3.1 · 2 秒关键帧 · 未实车验证")
        case .niuOS800x480: return CWL("NIU OS 或 NXT Hyper 备选 · 同样套用 Android 预设 · 未实车验证")
        case .niuOS480x192: return CWL("480×272 仪表的视频尺寸 · CarPlay 源 960×384 · 未实车验证")
        case .niuOS1024x600: return CWL("大屏仪表 · 同样套用 Android 预设 · 未实车验证")
        case .legacyNX: return CWL("800×480 / 720×432 / 640×384 · 默认上 48 px · SPS 2.2/3.0 改写")
        case .custom: return CWL("手动填写宽度和高度；保留实验尺寸")
        }
    }

    /// 旧 NX 模式沿用按输出保存的边距；其他模式按画面尺寸分别保存。
    func viewAreaVariant(resolution: NiuResolution) -> String? {
        self == .legacyNX ? nil : "\(resolution.width)x\(resolution.height)"
    }
}

enum NiuPresetStore {
    static let key = "niuVideo.preset"

    /// 读到旧版本没有模式键时，按已保存尺寸推断：旧 NX 三档为 legacyNX，其余为 custom。
    static func load(defaults: UserDefaults = .standard, resolution: NiuResolution) -> NiuPreset {
        if let raw = defaults.string(forKey: key), let preset = NiuPreset(rawValue: raw) {
            return preset
        }
        let inferred: NiuPreset = resolution.isLegacyNXPreset ? .legacyNX : .custom
        defaults.set(inferred.rawValue, forKey: key)
        return inferred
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
