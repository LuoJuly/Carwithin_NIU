import AVFoundation
import CoreImage
import CoreLocation
import MapKit
import ImageIO
import PhotosUI
import UniformTypeIdentifiers
import Security
import UIKit

// MARK: - 骑行仪表选项（UI 侧契约；本地持久化，实时生效）

/// Integration contract: UI team owns this top-level options model. `mask` is the
/// effective visible bitmask: 1 SOC, 2 range, 4 energy, 8 current, 16 resistance,
/// 32 voltage delta; 0 means the battery/BMS master switch is off. Individual
/// choices are preserved separately in `NiuDashPreferences` while master is off.
struct NiuDashOptions: Equatable, Sendable {
    static let allVisibleMask = 63

    var mode: Int = 0        // 0 auto follow system, 1 day, 2 night
    var scene: Int = 0       // 0 snowy mountains, 1 sunset, 2 pure black, 3–5 local photos
    var cloudSoc: Bool = true
    var cloudRange: Bool = true
    var mask: Int = 63
    var wheelPressure: Bool = false
    var wheelTemperature: Bool = false
    var photoOverlayDayPercent: Int = NiuDashPhotoOverlay.defaultPercent
    var photoOverlayNightPercent: Int = NiuDashPhotoOverlay.defaultPercent

    init(mode: Int = 0, scene: Int = 0, cloudSoc: Bool = true, cloudRange: Bool = true, mask: Int = 63,
         wheelPressure: Bool = false, wheelTemperature: Bool = false,
         photoOverlayDayPercent: Int = NiuDashPhotoOverlay.defaultPercent,
         photoOverlayNightPercent: Int = NiuDashPhotoOverlay.defaultPercent) {
        self.mode = max(0, min(2, mode))
        self.scene = NiuDashAppearance.clampedScene(scene)
        self.cloudSoc = cloudSoc
        self.cloudRange = cloudRange
        self.mask = max(0, min(Self.allVisibleMask, mask))
        self.wheelPressure = wheelPressure
        self.wheelTemperature = wheelTemperature
        self.photoOverlayDayPercent = NiuDashPhotoOverlay.clamped(photoOverlayDayPercent)
        self.photoOverlayNightPercent = NiuDashPhotoOverlay.clamped(photoOverlayNightPercent)
    }

    var isMasterOn: Bool { mask != 0 }

    /// Effective display/data mask: cloud battery uses only SOC + selected range (bits 3)
    /// while the original `mask` stays untouched for persistence and restoring BMS choices.
    var effectiveMask: Int {
        NiuDashSourceMask.effective(storedMask: mask, cloudSoc: cloudSoc)
    }

    func shows(_ bit: Int) -> Bool { mask & (1 << bit) != 0 }

    static func load(defaults: UserDefaults = .standard) -> NiuDashOptions {
        let state = NiuDashPreferences.loadState(defaults: defaults)
        return state.options
    }
}

enum NiuDashPreferences {
    static let modeKey = "niu.dash.mode.v1"
    static let sceneKey = "niu.dash.scene.v1"
    static let cloudSocKey = "niu.dash.cloudSoc.v1"
    static let cloudRangeKey = "niu.dash.cloudRange.v1"
    static let bitsKey = "niu.dash.bits.v1"
    static let masterKey = "niu.dash.master.v1"
    static let wheelPressureKey = NiuDashWheelPreferences.pressureKey
    static let wheelTemperatureKey = NiuDashWheelPreferences.temperatureKey
    static let photoOverlayDayKey = NiuDashPhotoOverlayPreferences.dayKey
    static let photoOverlayNightKey = NiuDashPhotoOverlayPreferences.nightKey

    struct State: Equatable {
        var options: NiuDashOptions
        var storedBits: Int
    }

    static func loadState(defaults: UserDefaults = .standard) -> State {
        let mode = defaults.object(forKey: modeKey) as? Int ?? 0
        let scene = NiuDashAppearance.availableScene(defaults.object(forKey: sceneKey) as? Int ?? 0) {
            NiuDashPhotos.shared.photo($0) != nil
        }
        let cloudSoc = NiuDashAppearance.cloudSource(defaults.object(forKey: cloudSocKey) as? Bool)
        let cloudRange = NiuDashAppearance.cloudSource(defaults.object(forKey: cloudRangeKey) as? Bool)
        let storedBits = max(0, min(63, defaults.object(forKey: bitsKey) as? Int ?? 63))
        let masterOn = defaults.object(forKey: masterKey) as? Bool ?? true
        let wheels = NiuDashWheelPreferences.load(defaults: defaults)
        let overlays = NiuDashPhotoOverlayPreferences.load(defaults: defaults)
        let options = NiuDashOptions(mode: mode, scene: scene, cloudSoc: cloudSoc,
                                     cloudRange: cloudRange, mask: masterOn ? storedBits : 0,
                                     wheelPressure: wheels.pressure,
                                     wheelTemperature: wheels.temperature,
                                     photoOverlayDayPercent: overlays.day,
                                     photoOverlayNightPercent: overlays.night)
        return State(options: options, storedBits: storedBits)
    }

    static func save(_ options: NiuDashOptions, storedBits: Int, defaults: UserDefaults = .standard) {
        let bits = max(0, min(63, storedBits))
        let masterOn = options.mask != 0 && bits != 0
        defaults.set(options.mode, forKey: modeKey)
        defaults.set(options.scene, forKey: sceneKey)
        defaults.set(options.cloudSoc, forKey: cloudSocKey)
        defaults.set(options.cloudRange, forKey: cloudRangeKey)
        defaults.set(bits, forKey: bitsKey)
        defaults.set(masterOn, forKey: masterKey)
        NiuDashPhotoOverlayPreferences.save(day: options.photoOverlayDayPercent,
                                            night: options.photoOverlayNightPercent, defaults: defaults)
        NiuDashWheelPreferences.save(pressure: options.wheelPressure,
                                     temperature: options.wheelTemperature, defaults: defaults)
    }
}

/// Device-local Keychain storage for the user's own AMap Web service key.
/// Generic password, after-first-unlock, this-device-only, never synchronized.
enum NiuAmapKeyStore {
    static let service = "com.luojuly.carwithin.amap.webService"
    static let account = "amapWebServiceKey"

    static func normalized(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static let plateAccount = "amapMotorPlate"

    private static func baseQuery(_ slot: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: slot,
         kSecAttrSynchronizable as String: kCFBooleanFalse]
    }

    static func load(slot: String = account) -> String? {
        var query = baseQuery(slot)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data,
              let text = String(data: data, encoding: .utf8) else { return nil }
        let trimmed = normalized(text)
        return trimmed.isEmpty ? nil : trimmed
    }

    @discardableResult
    static func save(_ raw: String, slot: String = account) -> Bool {
        let trimmed = normalized(raw)
        guard !trimmed.isEmpty else { return delete(slot: slot) }
        let value = [kSecValueData as String: Data(trimmed.utf8)]
        let query = baseQuery(slot)
        let updateStatus = SecItemUpdate(query as CFDictionary, value as CFDictionary)
        if updateStatus == errSecSuccess { return true }
        guard updateStatus == errSecItemNotFound else { return false }
        var add = query
        add[kSecValueData as String] = Data(trimmed.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        add[kSecAttrSynchronizable as String] = kCFBooleanFalse
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    @discardableResult
    static func delete(slot: String = account) -> Bool {
        let status = SecItemDelete(baseQuery(slot) as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}

// MARK: - 帧缓冲工具

enum NiuPixelBufferRenderer {
    static func render(width: Int, height: Int, draw: (CGContext) -> Void) -> CVPixelBuffer? {
        guard width > 0, height > 0 else { return nil }
        var buffer: CVPixelBuffer?
        let attributes: [CFString: Any] = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary]
        let status = CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA,
                                         attributes as CFDictionary, &buffer)
        guard status == kCVReturnSuccess, let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer),
              let context = CGContext(data: base,
                                      width: width,
                                      height: height,
                                      bitsPerComponent: 8,
                                      bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else {
            return nil
        }
        context.setFillColor(UIColor.black.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        draw(context)
        return buffer
    }

    static func render(image: CGImage, width: Int, height: Int, aspectFit: Bool = true) -> CVPixelBuffer? {
        render(width: width, height: height) { context in
            let target = CGRect(x: 0, y: 0, width: width, height: height)
            let sourceWidth = CGFloat(image.width), sourceHeight = CGFloat(image.height)
            guard sourceWidth > 0, sourceHeight > 0 else { return }
            let scale = aspectFit ? min(target.width / sourceWidth, target.height / sourceHeight)
                : max(target.width / sourceWidth, target.height / sourceHeight)
            let drawWidth = sourceWidth * scale, drawHeight = sourceHeight * scale
            let rect = CGRect(x: (target.width - drawWidth) / 2, y: (target.height - drawHeight) / 2,
                              width: drawWidth, height: drawHeight)
            context.interpolationQuality = .high
            context.draw(image, in: rect)
        }
    }
}

// MARK: - 骑行仪表原生渲染器（UIKit / CoreGraphics，无 WebView）

func niuDashColor(_ hex: String, alpha: CGFloat = 1) -> UIColor {
    var text = hex.trimmingCharacters(in: .whitespacesAndNewlines)
    if text.hasPrefix("#") { text.removeFirst() }
    var value: UInt64 = 0
    guard Scanner(string: text).scanHexInt64(&value) else { return UIColor.black.withAlphaComponent(alpha) }
    return UIColor(red: CGFloat((value >> 16) & 0xFF) / 255,
                   green: CGFloat((value >> 8) & 0xFF) / 255,
                   blue: CGFloat(value & 0xFF) / 255,
                   alpha: alpha)
}

/// 仪表天气符号：仅仪表在夜间把晴天太阳换成月亮，导航 HUD 规则保持不变。
private func niuDashboardWeatherSymbolName(for condition: String, night: Bool) -> String {
    let symbol = niuWeatherSymbolName(for: condition)
    if night, symbol == "sun.max.fill" { return "moon.stars.fill" }
    return symbol
}

private struct NiuDashRNG {
    private var seed: Int64 = 397

    mutating func next() -> CGFloat {
        seed = (seed * 16807) % 2147483647
        return CGFloat(seed) / 2147483647.0
    }
}

private let niuDashPhotoMaxSide: CGFloat = 1600
private let niuDashCropFallbackAspect: CGFloat = 3
private let niuDashCropMaxZoom: CGFloat = 5
private let niuDashBackgroundThumbnailHeightRatio: CGFloat = 3.0 / 5.0

private struct NiuDashCropState: Equatable {
    var centerX: CGFloat = 0.5
    var centerY: CGFloat = 0.5
    var zoom: CGFloat = 1
}

private struct NiuDashCropGeometry {
    let viewWidth: CGFloat
    let viewHeight: CGFloat
    let displayWidth: CGFloat
    let displayHeight: CGFloat
    let offsetX: CGFloat
    let offsetY: CGFloat
    let sourceLeft: CGFloat
    let sourceTop: CGFloat
    let sourceWidth: CGFloat
    let sourceHeight: CGFloat
    let centerX: CGFloat
    let centerY: CGFloat
    let zoom: CGFloat
}

private struct NiuDashCropFrame {
    let left: CGFloat
    let top: CGFloat
    let width: CGFloat
    let height: CGFloat
    var rect: CGRect { CGRect(x: left, y: top, width: width, height: height) }
}

private func niuDashPhotoTargetAspect(width: CGFloat, height: CGFloat) -> CGFloat {
    guard width.isFinite, height.isFinite, width > 0, height > 0 else { return niuDashCropFallbackAspect }
    return width / height
}

private func niuDashImagePixelSize(_ image: UIImage) -> (width: Int, height: Int) {
    if let cgImage = image.cgImage {
        return (width: max(1, cgImage.width), height: max(1, cgImage.height))
    }
    return (
        width: max(1, Int((image.size.width * image.scale).rounded())),
        height: max(1, Int((image.size.height * image.scale).rounded()))
    )
}

private func niuDashCropFrame(maxWidth: CGFloat, maxHeight: CGFloat, aspect: CGFloat) -> NiuDashCropFrame {
    let safeAspect = aspect.isFinite && aspect > 0 ? aspect : niuDashCropFallbackAspect
    let w = maxWidth.isFinite && maxWidth > 0 ? maxWidth : 1
    let h = maxHeight.isFinite && maxHeight > 0 ? maxHeight : 1
    let frameWidth = min(w, h * safeAspect)
    let frameHeight = frameWidth / safeAspect
    return NiuDashCropFrame(left: (w - frameWidth) / 2, top: (h - frameHeight) / 2,
                            width: frameWidth, height: frameHeight)
}

private func niuDashCropGeometry(srcWidth: Int, srcHeight: Int, viewWidth: CGFloat, viewHeight: CGFloat,
                                 state: NiuDashCropState, maxZoom: CGFloat = niuDashCropMaxZoom) -> NiuDashCropGeometry {
    let sw = CGFloat(max(1, srcWidth))
    let sh = CGFloat(max(1, srcHeight))
    let vw = viewWidth.isFinite && viewWidth > 0 ? viewWidth : 1
    let vh = viewHeight.isFinite && viewHeight > 0 ? viewHeight : 1
    let safeMaxZoom = maxZoom.isFinite && maxZoom >= 1 ? maxZoom : niuDashCropMaxZoom
    let requestedZoom = state.zoom.isFinite ? state.zoom : 1
    let zoom = max(1, min(safeMaxZoom, requestedZoom))
    let scale = max(vw / sw, vh / sh) * zoom
    let displayWidth = sw * scale
    let displayHeight = sh * scale
    let halfWidth = vw / (2 * displayWidth)
    let halfHeight = vh / (2 * displayHeight)
    let requestedX = state.centerX.isFinite ? state.centerX : 0.5
    let requestedY = state.centerY.isFinite ? state.centerY : 0.5
    let centerX = halfWidth >= 0.5 ? 0.5 : max(halfWidth, min(1 - halfWidth, requestedX))
    let centerY = halfHeight >= 0.5 ? 0.5 : max(halfHeight, min(1 - halfHeight, requestedY))
    let offsetX = vw / 2 - centerX * displayWidth
    let offsetY = vh / 2 - centerY * displayHeight
    let sourceWidth = vw / scale
    let sourceHeight = vh / scale
    let sourceLeft = max(0, min(max(0, sw - sourceWidth), centerX * sw - sourceWidth / 2))
    let sourceTop = max(0, min(max(0, sh - sourceHeight), centerY * sh - sourceHeight / 2))
    return NiuDashCropGeometry(viewWidth: vw, viewHeight: vh, displayWidth: displayWidth,
                               displayHeight: displayHeight, offsetX: offsetX, offsetY: offsetY,
                               sourceLeft: sourceLeft, sourceTop: sourceTop, sourceWidth: sourceWidth,
                               sourceHeight: sourceHeight, centerX: centerX, centerY: centerY, zoom: zoom)
}

private func niuDashCropApplyGesture(geometry: NiuDashCropGeometry, panX: CGFloat, panY: CGFloat,
                                     zoomFactor: CGFloat, focusX: CGFloat, focusY: CGFloat,
                                     maxZoom: CGFloat = niuDashCropMaxZoom) -> NiuDashCropState {
    let factor = zoomFactor.isFinite && zoomFactor > 0 ? zoomFactor : 1
    let safeMaxZoom = maxZoom.isFinite && maxZoom >= 1 ? maxZoom : niuDashCropMaxZoom
    let newZoom = max(1, min(safeMaxZoom, geometry.zoom * factor))
    let ratio = newZoom / geometry.zoom
    let displayWidth = geometry.displayWidth * ratio
    let displayHeight = geometry.displayHeight * ratio
    let panXSafe = panX.isFinite ? panX : 0
    let panYSafe = panY.isFinite ? panY : 0
    let focusXSafe = focusX.isFinite ? focusX : geometry.viewWidth / 2
    let focusYSafe = focusY.isFinite ? focusY : geometry.viewHeight / 2
    let offsetX = focusXSafe - (focusXSafe - geometry.offsetX) * ratio + panXSafe
    let offsetY = focusYSafe - (focusYSafe - geometry.offsetY) * ratio + panYSafe
    let halfWidth = geometry.viewWidth / (2 * displayWidth)
    let halfHeight = geometry.viewHeight / (2 * displayHeight)
    let rawX = (geometry.viewWidth / 2 - offsetX) / displayWidth
    let rawY = (geometry.viewHeight / 2 - offsetY) / displayHeight
    let centerX = halfWidth >= 0.5 ? 0.5 : max(halfWidth, min(1 - halfWidth, rawX))
    let centerY = halfHeight >= 0.5 ? 0.5 : max(halfHeight, min(1 - halfHeight, rawY))
    return NiuDashCropState(centerX: centerX, centerY: centerY, zoom: newZoom)
}

private func niuDashCropOutputSize(sourceWidth: CGFloat, sourceHeight: CGFloat,
                                   maxSide: CGFloat = niuDashPhotoMaxSide) -> CGSize {
    let w = sourceWidth.isFinite && sourceWidth > 0 ? sourceWidth : 1
    let h = sourceHeight.isFinite && sourceHeight > 0 ? sourceHeight : 1
    let limit = max(1, maxSide)
    let scale = min(1, limit / max(w, h))
    return CGSize(width: max(1, (w * scale).rounded()), height: max(1, (h * scale).rounded()))
}

/// Only the three normalized local JPEGs and their source copies are retained. Renderers never reopen the picker URL.
private final class NiuDashPhotos {
    static let shared = NiuDashPhotos()
    private let lock = NSLock()
    private var images: [Int: UIImage] = [:]
    private let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("DashboardPhotos", isDirectory: true)

    private func file(_ slot: Int) -> URL { folder.appendingPathComponent("\(slot).jpg") }
    private func originalFile(_ slot: Int) -> URL { folder.appendingPathComponent("\(slot)-original.jpg") }
    private func cropKey(_ slot: Int, _ component: String) -> String {
        "niu.dash.photo.crop.v1.\(slot).\(component)"
    }

    private init() {
        for slot in NiuDashAppearance.customScenes {
            if let photo = UIImage(contentsOfFile: file(slot).path) { images[slot] = photo }
        }
    }

    func photo(_ slot: Int) -> UIImage? {
        lock.lock()
        defer { lock.unlock() }
        return images[slot]
    }

    static func jpeg(_ url: URL) -> Data? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1600,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: image).jpegData(compressionQuality: 0.90)
    }

    static func normalizedData(_ image: UIImage) -> Data? {
        let pixelWidth = image.size.width * image.scale
        let pixelHeight = image.size.height * image.scale
        guard pixelWidth.isFinite, pixelHeight.isFinite, pixelWidth > 0, pixelHeight > 0 else { return nil }
        let scale = max(pixelWidth, pixelHeight) > niuDashPhotoMaxSide
            ? niuDashPhotoMaxSide / max(pixelWidth, pixelHeight) : 1
        let targetSize = CGSize(width: max(1, (pixelWidth * scale).rounded()),
                                height: max(1, (pixelHeight * scale).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let normalized = UIGraphicsImageRenderer(size: targetSize, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
        return normalized.jpegData(compressionQuality: 0.90)
    }

    func original(_ slot: Int) -> UIImage? {
        lock.lock()
        defer { lock.unlock() }
        if FileManager.default.fileExists(atPath: originalFile(slot).path),
           let copy = UIImage(contentsOfFile: originalFile(slot).path) {
            return copy
        }
        return images[slot]
    }

    func cropState(_ slot: Int) -> NiuDashCropState {
        let defaults = UserDefaults.standard
        let x = defaults.object(forKey: cropKey(slot, "x")) as? Double ?? 0.5
        let y = defaults.object(forKey: cropKey(slot, "y")) as? Double ?? 0.5
        let zoom = defaults.object(forKey: cropKey(slot, "zoom")) as? Double ?? 1
        return NiuDashCropState(centerX: CGFloat(x), centerY: CGFloat(y), zoom: CGFloat(zoom))
    }

    private func saveCropState(_ slot: Int, _ state: NiuDashCropState) {
        let defaults = UserDefaults.standard
        defaults.set(Double(state.centerX), forKey: cropKey(slot, "x"))
        defaults.set(Double(state.centerY), forKey: cropKey(slot, "y"))
        defaults.set(Double(state.zoom), forKey: cropKey(slot, "zoom"))
    }

    private func clearCropState(_ slot: Int) {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: cropKey(slot, "x"))
        defaults.removeObject(forKey: cropKey(slot, "y"))
        defaults.removeObject(forKey: cropKey(slot, "zoom"))
    }

    private func hasUsableOriginal(_ slot: Int) -> Bool {
        let url = originalFile(slot)
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        return UIImage(contentsOfFile: url.path) != nil
    }

    /** Replaces the files together; when a later write fails, earlier files are restored or removed. */
    private func writeFilesTogether(_ entries: [(url: URL, data: Data)]) throws {
        var backups: [(url: URL, old: Data?)] = []
        for entry in entries {
            if FileManager.default.fileExists(atPath: entry.url.path) {
                let old = try Data(contentsOf: entry.url)
                backups.append((url: entry.url, old: old))
            } else {
                backups.append((url: entry.url, old: nil))
            }
        }
        var written = 0
        do {
            for entry in entries {
                try entry.data.write(to: entry.url, options: .atomic)
                written += 1
            }
        } catch {
            for index in 0..<written {
                let backup = backups[index]
                if let old = backup.old {
                    try? old.write(to: backup.url, options: .atomic)
                } else {
                    try? FileManager.default.removeItem(at: backup.url)
                }
            }
            throw error
        }
    }

    func save(slot: Int?, source: UIImage, originalData suppliedOriginalData: Data?,
              state: NiuDashCropState, aspect: CGFloat) throws -> Int {
        guard source.cgImage != nil else { throw CocoaError(.fileReadCorruptFile) }
        let pixelSize = niuDashImagePixelSize(source)
        let safeAspect = aspect.isFinite && aspect > 0 ? aspect : niuDashCropFallbackAspect
        let geometry = niuDashCropGeometry(srcWidth: pixelSize.width, srcHeight: pixelSize.height,
                                           viewWidth: safeAspect, viewHeight: 1, state: state)
        let outputSize = niuDashCropOutputSize(sourceWidth: geometry.sourceWidth, sourceHeight: geometry.sourceHeight)
        let cropWidth = max(1, Int(outputSize.width.rounded()))
        let cropHeight = max(1, Int(outputSize.height.rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let cropped = UIGraphicsImageRenderer(size: CGSize(width: cropWidth, height: cropHeight), format: format)
            .image { _ in
                let scaleX = CGFloat(cropWidth) / max(1, geometry.sourceWidth)
                let scaleY = CGFloat(cropHeight) / max(1, geometry.sourceHeight)
                let drawRect = CGRect(x: -geometry.sourceLeft * scaleX,
                                      y: -geometry.sourceTop * scaleY,
                                      width: CGFloat(pixelSize.width) * scaleX,
                                      height: CGFloat(pixelSize.height) * scaleY)
                source.draw(in: drawRect)
            }
        guard let croppedData = cropped.jpegData(compressionQuality: 0.90) else {
            throw CocoaError(.fileWriteUnknown)
        }

        lock.lock()
        defer { lock.unlock() }
        let targetSlot: Int
        if let slot {
            guard NiuDashAppearance.customScenes.contains(slot) else {
                throw CocoaError(.fileWriteFileExists)
            }
            targetSlot = slot
        } else {
            guard let next = NiuDashAppearance.customScenes.first(where: { images[$0] == nil }) else {
                throw CocoaError(.fileWriteFileExists)
            }
            targetSlot = next
        }
        let needsOriginal = slot == nil || suppliedOriginalData != nil || !hasUsableOriginal(targetSlot)
        var entries: [(url: URL, data: Data)] = []
        if needsOriginal {
            guard let original = suppliedOriginalData ?? Self.normalizedData(source) else {
                throw CocoaError(.fileWriteUnknown)
            }
            entries.append((url: originalFile(targetSlot), data: original))
        }
        entries.append((url: file(targetSlot), data: croppedData))
        var directory = folder
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var resourceValues = URLResourceValues()
        resourceValues.isExcludedFromBackup = true
        try directory.setResourceValues(resourceValues)
        try writeFilesTogether(entries)
        images[targetSlot] = cropped
        saveCropState(targetSlot, NiuDashCropState(centerX: geometry.centerX, centerY: geometry.centerY,
                                                   zoom: geometry.zoom))
        return targetSlot
    }

    func remove(_ slot: Int) throws {
        guard NiuDashAppearance.customScenes.contains(slot) else { return }
        lock.lock()
        defer { lock.unlock() }
        for url in [file(slot), originalFile(slot)] {
            if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
        }
        images[slot] = nil
        clearCropState(slot)
    }
}

/// Interactive crop surface: cover-fits the source, supports drag/pinch, and draws grid + corner marks.
private final class NiuDashCropView: UIView, UIGestureRecognizerDelegate {
    var image: UIImage? { didSet { setNeedsDisplay() } }
    var aspect: CGFloat = niuDashCropFallbackAspect { didSet { setNeedsDisplay() } }
    var cropState = NiuDashCropState() {
        didSet {
            if oldValue != cropState { setNeedsDisplay() }
        }
    }
    var onStateChange: ((NiuDashCropState) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        clipsToBounds = true
        isMultipleTouchEnabled = true
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.delegate = self
        pan.maximumNumberOfTouches = 1
        addGestureRecognizer(pan)
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        pinch.delegate = self
        addGestureRecognizer(pinch)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        true
    }

    private func currentFrame() -> NiuDashCropFrame {
        niuDashCropFrame(maxWidth: bounds.width, maxHeight: bounds.height, aspect: aspect)
    }

    private func currentGeometry() -> NiuDashCropGeometry {
        let size: (width: Int, height: Int)
        if let image {
            size = niuDashImagePixelSize(image)
        } else {
            size = (width: 1, height: 1)
        }
        let frame = currentFrame()
        return niuDashCropGeometry(srcWidth: size.width, srcHeight: size.height,
                                   viewWidth: frame.width, viewHeight: frame.height, state: cropState)
    }

    private func publish(_ next: NiuDashCropState) {
        guard next != cropState else { return }
        cropState = next
        onStateChange?(next)
    }

    @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
        guard image != nil else { return }
        let translation = recognizer.translation(in: self)
        recognizer.setTranslation(.zero, in: self)
        guard translation.x != 0 || translation.y != 0 else { return }
        let frame = currentFrame()
        let focus = recognizer.location(in: self)
        let next = niuDashCropApplyGesture(geometry: currentGeometry(),
                                           panX: translation.x, panY: translation.y,
                                           zoomFactor: 1,
                                           focusX: focus.x - frame.left, focusY: focus.y - frame.top)
        publish(next)
    }

    @objc private func handlePinch(_ recognizer: UIPinchGestureRecognizer) {
        guard image != nil else { return }
        let factor = recognizer.scale
        recognizer.scale = 1
        guard factor.isFinite, factor > 0, factor != 1 else { return }
        let frame = currentFrame()
        let focus = recognizer.location(in: self)
        let next = niuDashCropApplyGesture(geometry: currentGeometry(),
                                           panX: 0, panY: 0, zoomFactor: factor,
                                           focusX: focus.x - frame.left, focusY: focus.y - frame.top)
        publish(next)
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        let frame = currentFrame()
        let frameRect = frame.rect
        if let image {
            let geometry = currentGeometry()
            image.draw(in: CGRect(x: frame.left + geometry.offsetX, y: frame.top + geometry.offsetY,
                                  width: geometry.displayWidth, height: geometry.displayHeight))
        }
        context.setFillColor(UIColor.black.withAlphaComponent(0.55).cgColor)
        context.fill(CGRect(x: 0, y: 0, width: bounds.width, height: frameRect.minY))
        context.fill(CGRect(x: 0, y: frameRect.maxY, width: bounds.width, height: bounds.height - frameRect.maxY))
        context.fill(CGRect(x: 0, y: frameRect.minY, width: frameRect.minX, height: frameRect.height))
        context.fill(CGRect(x: frameRect.maxX, y: frameRect.minY,
                            width: bounds.width - frameRect.maxX, height: frameRect.height))
        context.setStrokeColor(UIColor.white.cgColor)
        context.setLineWidth(2)
        context.stroke(frameRect)
        context.setStrokeColor(UIColor.white.withAlphaComponent(0.55).cgColor)
        context.setLineWidth(1)
        for index in 1...2 {
            let x = frameRect.minX + frameRect.width * CGFloat(index) / 3
            let y = frameRect.minY + frameRect.height * CGFloat(index) / 3
            context.move(to: CGPoint(x: x, y: frameRect.minY))
            context.addLine(to: CGPoint(x: x, y: frameRect.maxY))
            context.move(to: CGPoint(x: frameRect.minX, y: y))
            context.addLine(to: CGPoint(x: frameRect.maxX, y: y))
        }
        context.strokePath()
        let markLength = min(frameRect.width, frameRect.height) * 0.14
        context.setStrokeColor(UIColor.white.cgColor)
        context.setLineWidth(3)
        let corners: [(CGPoint, CGPoint, CGPoint)] = [
            (CGPoint(x: frameRect.minX, y: frameRect.minY),
             CGPoint(x: frameRect.minX + markLength, y: frameRect.minY),
             CGPoint(x: frameRect.minX, y: frameRect.minY + markLength)),
            (CGPoint(x: frameRect.maxX, y: frameRect.minY),
             CGPoint(x: frameRect.maxX - markLength, y: frameRect.minY),
             CGPoint(x: frameRect.maxX, y: frameRect.minY + markLength)),
            (CGPoint(x: frameRect.minX, y: frameRect.maxY),
             CGPoint(x: frameRect.minX + markLength, y: frameRect.maxY),
             CGPoint(x: frameRect.minX, y: frameRect.maxY - markLength)),
            (CGPoint(x: frameRect.maxX, y: frameRect.maxY),
             CGPoint(x: frameRect.maxX - markLength, y: frameRect.maxY),
             CGPoint(x: frameRect.maxX, y: frameRect.maxY - markLength))
        ]
        for (corner, horizontal, vertical) in corners {
            context.move(to: corner)
            context.addLine(to: horizontal)
            context.move(to: corner)
            context.addLine(to: vertical)
        }
        context.strokePath()
    }
}

/// Full-screen crop editor shown only after an image is picked, with re-upload, zoom reset, cancel and apply.
private final class NiuDashPhotoCropViewController: UIViewController, PHPickerViewControllerDelegate {
    var onApply: ((UIImage, NiuDashCropState, Data?, @escaping (Error?) -> Void) -> Void)?

    private let slot: Int?
    private let targetAspect: CGFloat
    private var originalData: Data?
    private let cropView = NiuDashCropView(frame: .zero)
    private let zoomSlider = UISlider()
    private let reuploadButton = UIButton(type: .system)
    private let resetButton = UIButton(type: .system)
    private let busyIndicator = UIActivityIndicatorView(style: .medium)
    private var applyItem: UIBarButtonItem?
    private var cancelItem: UIBarButtonItem?
    private var saving = false
    private var picking = false

    init(image: UIImage, slot: Int?, initialState: NiuDashCropState, originalData: Data?, targetAspect: CGFloat) {
        let safeAspect = targetAspect.isFinite && targetAspect > 0 ? targetAspect : niuDashCropFallbackAspect
        self.slot = slot
        self.targetAspect = safeAspect
        self.originalData = originalData
        super.init(nibName: nil, bundle: nil)
        let pixelSize = niuDashImagePixelSize(image)
        let geometry = niuDashCropGeometry(srcWidth: pixelSize.width, srcHeight: pixelSize.height,
                                           viewWidth: safeAspect, viewHeight: 1, state: initialState)
        cropView.image = image
        cropView.aspect = safeAspect
        cropView.cropState = NiuDashCropState(centerX: geometry.centerX, centerY: geometry.centerY,
                                              zoom: geometry.zoom)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = CWL("编辑图片")
        view.backgroundColor = .systemBackground
        let cancel = UIBarButtonItem(title: CWL("取消"), style: .plain, target: self, action: #selector(cancelTapped))
        let apply = UIBarButtonItem(title: CWL("应用"), style: .done, target: self, action: #selector(applyTapped))
        cancelItem = cancel
        applyItem = apply
        navigationItem.leftBarButtonItem = cancel
        navigationItem.rightBarButtonItem = apply

        cropView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(cropView)
        cropView.onStateChange = { [weak self] state in
            self?.zoomSlider.value = Float(state.zoom)
        }

        var reuploadConfig = UIButton.Configuration.bordered()
        reuploadConfig.title = CWL("更换照片")
        reuploadConfig.image = UIImage(systemName: "photo.on.rectangle.angled")
        reuploadConfig.imagePadding = 6
        reuploadConfig.cornerStyle = .medium
        reuploadButton.configuration = reuploadConfig
        reuploadButton.translatesAutoresizingMaskIntoConstraints = false
        reuploadButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        reuploadButton.addAction(UIAction { [weak self] _ in self?.reuploadTapped() }, for: .touchUpInside)
        view.addSubview(reuploadButton)

        let zoomLabel = UILabel()
        zoomLabel.text = CWL("缩放")
        zoomLabel.font = .preferredFont(forTextStyle: .footnote)
        zoomLabel.textColor = .secondaryLabel
        zoomLabel.setContentHuggingPriority(.required, for: .horizontal)
        zoomLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        zoomSlider.minimumValue = 1
        zoomSlider.maximumValue = Float(niuDashCropMaxZoom)
        zoomSlider.value = Float(cropView.cropState.zoom)
        zoomSlider.addAction(UIAction { [weak self] _ in self?.zoomChanged() }, for: .valueChanged)
        resetButton.configuration = .plain()
        resetButton.configuration?.title = CWL("重置")
        resetButton.setContentHuggingPriority(.required, for: .horizontal)
        resetButton.addAction(UIAction { [weak self] _ in self?.resetCrop() }, for: .touchUpInside)
        let zoomRow = UIStackView(arrangedSubviews: [zoomLabel, zoomSlider, resetButton])
        zoomRow.axis = .horizontal
        zoomRow.spacing = 8
        zoomRow.alignment = .center
        zoomRow.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(zoomRow)

        busyIndicator.hidesWhenStopped = true
        busyIndicator.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(busyIndicator)

        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            cropView.topAnchor.constraint(equalTo: guide.topAnchor, constant: 8),
            cropView.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 16),
            cropView.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -16),
            cropView.bottomAnchor.constraint(equalTo: reuploadButton.topAnchor, constant: -10),
            reuploadButton.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 16),
            reuploadButton.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -16),
            reuploadButton.bottomAnchor.constraint(equalTo: zoomRow.topAnchor, constant: -6),
            zoomRow.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 16),
            zoomRow.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -16),
            zoomRow.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -8),
            zoomRow.heightAnchor.constraint(greaterThanOrEqualToConstant: 40),
            busyIndicator.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            busyIndicator.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
    }

    private func zoomChanged() {
        guard !saving, !picking else { return }
        var state = cropView.cropState
        state.zoom = CGFloat(zoomSlider.value)
        cropView.cropState = state
    }

    private func resetCrop() {
        guard !saving, !picking else { return }
        cropView.cropState = NiuDashCropState()
        zoomSlider.value = 1
    }

    private func setBusy(_ busy: Bool) {
        navigationController?.isModalInPresentation = busy
        cancelItem?.isEnabled = !busy
        applyItem?.isEnabled = !busy
        applyItem?.title = busy ? CWL("保存中…") : CWL("应用")
        reuploadButton.isEnabled = !busy
        resetButton.isEnabled = !busy
        zoomSlider.isEnabled = !busy
        cropView.isUserInteractionEnabled = !busy
        if busy { busyIndicator.startAnimating() } else { busyIndicator.stopAnimating() }
    }

    @objc private func cancelTapped() {
        guard !saving, !picking else { return }
        if let navigation = navigationController {
            navigation.dismiss(animated: true)
        } else {
            dismiss(animated: true)
        }
    }

    @objc private func reuploadTapped() {
        guard !saving, !picking else { return }
        picking = true
        reuploadButton.isEnabled = false
        var configuration = PHPickerConfiguration()
        configuration.filter = .images
        configuration.selectionLimit = 1
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = self
        present(picker, animated: true)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        guard let provider = results.first?.itemProvider else {
            picker.dismiss(animated: true) { [weak self] in
                guard let self else { return }
                self.picking = false
                self.reuploadButton.isEnabled = !self.saving
            }
            return
        }
        let identifier = provider.registeredTypeIdentifiers.first { UTType($0)?.conforms(to: .image) == true }
            ?? UTType.image.identifier
        picker.dismiss(animated: true) { [weak self] in
            provider.loadFileRepresentation(forTypeIdentifier: identifier) { [weak self] url, _ in
                let data = url.flatMap(NiuDashPhotos.jpeg)
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.picking = false
                    self.reuploadButton.isEnabled = !self.saving
                    guard let data, let image = UIImage(data: data) else {
                        self.showMessage(title: CWL("无法读取图片"), message: CWL("请重试或选择其他图片。"))
                        return
                    }
                    let pixelSize = niuDashImagePixelSize(image)
                    let geometry = niuDashCropGeometry(srcWidth: pixelSize.width, srcHeight: pixelSize.height,
                                                       viewWidth: self.targetAspect, viewHeight: 1,
                                                       state: NiuDashCropState())
                    self.originalData = data
                    self.cropView.image = image
                    self.cropView.cropState = NiuDashCropState(centerX: geometry.centerX,
                                                               centerY: geometry.centerY,
                                                               zoom: geometry.zoom)
                    self.zoomSlider.value = Float(self.cropView.cropState.zoom)
                }
            }
        }
    }

    @objc private func applyTapped() {
        guard !saving, !picking, let applyHandler = onApply, let image = cropView.image else { return }
        saving = true
        setBusy(true)
        let state = cropView.cropState
        let suppliedOriginalData = originalData
        applyHandler(image, state, suppliedOriginalData) { [weak self] error in
            guard let self else { return }
            DispatchQueue.main.async {
                self.saving = false
                self.setBusy(false)
                if error != nil {
                    self.showMessage(title: CWL("无法保存自定义背景"), message: CWL("请重试或选择其他图片。"))
                }
            }
        }
    }

    private func showMessage(title: String, message: String) {
        guard presentedViewController == nil else { return }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: CWL("好"), style: .default))
        present(alert, animated: true)
    }
}

/// Light gray dashed tile with a blue outline photo-plus glyph above the caption.
private final class NiuDashUploadButton: UIButton {
    private static let uploadIcon: UIImage = {
        let size = CGSize(width: 22, height: 22)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            let cg = context.cgContext
            let scale = size.width / 24
            cg.scaleBy(x: scale, y: scale)
            UIColor.black.setStroke()
            let lineWidth: CGFloat = 1.8
            let frame = UIBezierPath(roundedRect: CGRect(x: 3, y: 4, width: 18, height: 15), cornerRadius: 2.5)
            frame.lineWidth = lineWidth
            frame.lineJoinStyle = .round
            frame.stroke()
            let mountain = UIBezierPath()
            mountain.move(to: CGPoint(x: 6.2, y: 15.7))
            mountain.addLine(to: CGPoint(x: 9.8, y: 11.4))
            mountain.addLine(to: CGPoint(x: 12.4, y: 14.1))
            mountain.addLine(to: CGPoint(x: 14.4, y: 12.1))
            mountain.addLine(to: CGPoint(x: 17.8, y: 15.7))
            mountain.lineWidth = lineWidth
            mountain.lineCapStyle = .round
            mountain.lineJoinStyle = .round
            mountain.stroke()
            cg.setBlendMode(.clear)
            cg.fillEllipse(in: CGRect(x: 15.7, y: 1.6, width: 7.6, height: 7.6))
            cg.setBlendMode(.normal)
            let plus = UIBezierPath()
            plus.move(to: CGPoint(x: 16.4, y: 5.4))
            plus.addLine(to: CGPoint(x: 21.8, y: 5.4))
            plus.move(to: CGPoint(x: 19.1, y: 2.7))
            plus.addLine(to: CGPoint(x: 19.1, y: 8.1))
            plus.lineWidth = lineWidth + 0.2
            plus.lineCapStyle = .round
            plus.stroke()
        }
        return image.withRenderingMode(.alwaysTemplate)
    }()

    private let borderLayer = CAShapeLayer()
    private let iconView = UIImageView()
    private let captionLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        borderLayer.fillColor = UIColor.clear.cgColor
        borderLayer.lineWidth = 1
        borderLayer.lineDashPattern = [NSNumber(value: 4), NSNumber(value: 3)]
        layer.addSublayer(borderLayer)
        iconView.image = Self.uploadIcon
        iconView.tintColor = .systemBlue
        iconView.contentMode = .scaleAspectFit
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.widthAnchor.constraint(equalToConstant: 22).isActive = true
        iconView.heightAnchor.constraint(equalToConstant: 22).isActive = true
        iconView.setContentHuggingPriority(.required, for: .horizontal)
        iconView.setContentCompressionResistancePriority(.required, for: .horizontal)
        captionLabel.text = CWL("添加照片")
        captionLabel.font = UIFontMetrics(forTextStyle: .caption1).scaledFont(
            for: UIFont.systemFont(ofSize: 12, weight: .medium), maximumPointSize: 13)
        captionLabel.adjustsFontForContentSizeCategory = true
        captionLabel.adjustsFontSizeToFitWidth = true
        captionLabel.minimumScaleFactor = 0.75
        captionLabel.numberOfLines = 1
        captionLabel.textColor = .systemBlue
        captionLabel.textAlignment = .center
        captionLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let stack = UIStackView(arrangedSubviews: [iconView, captionLabel])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 2
        stack.isUserInteractionEnabled = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 2),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -2),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 4),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4)
        ])
        accessibilityLabel = CWL("添加照片")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        borderLayer.frame = bounds
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        borderLayer.path = UIBezierPath(roundedRect: rect, cornerRadius: 9).cgPath
        borderLayer.strokeColor = UIColor.separator.resolvedColor(with: traitCollection).cgColor
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        setNeedsLayout()
    }
}

/// 场景与仪表的确定性矢量生成器。背景按 (scene, night, size) 缓存，避免逐帧重算山脊。
final class NiuDashRenderer {
    static let shared = NiuDashRenderer()

    private let cacheLock = NSLock()
    private var backgroundCache: [String: UIImage] = [:]
    private var thumbnailCache: [String: UIImage] = [:]

    private static let peaks: [CGPoint] = [
        CGPoint(x: 0, y: 107), CGPoint(x: 47, y: 127), CGPoint(x: 99, y: 95), CGPoint(x: 154, y: 128),
        CGPoint(x: 206, y: 82), CGPoint(x: 226, y: 98), CGPoint(x: 240, y: 93), CGPoint(x: 287, y: 138),
        CGPoint(x: 308, y: 131), CGPoint(x: 363, y: 167), CGPoint(x: 429, y: 170), CGPoint(x: 494, y: 133),
        CGPoint(x: 520, y: 138), CGPoint(x: 568, y: 95), CGPoint(x: 594, y: 111), CGPoint(x: 637, y: 75),
        CGPoint(x: 695, y: 121), CGPoint(x: 732, y: 106), CGPoint(x: 800, y: 134)
    ]
    private static let iceRidgePoints: [CGPoint] = [
        CGPoint(x: 0, y: 103), CGPoint(x: 89, y: 85), CGPoint(x: 143, y: 103), CGPoint(x: 175, y: 96),
        CGPoint(x: 229, y: 120), CGPoint(x: 274, y: 99), CGPoint(x: 355, y: 142), CGPoint(x: 421, y: 148),
        CGPoint(x: 507, y: 114), CGPoint(x: 530, y: 102), CGPoint(x: 619, y: 112), CGPoint(x: 687, y: 82),
        CGPoint(x: 800, y: 93)
    ]
    private static let midRidgePoints: [CGPoint] = [
        CGPoint(x: 0, y: 134), CGPoint(x: 110, y: 112), CGPoint(x: 195, y: 161), CGPoint(x: 250, y: 124),
        CGPoint(x: 315, y: 161), CGPoint(x: 375, y: 181), CGPoint(x: 452, y: 174), CGPoint(x: 555, y: 139),
        CGPoint(x: 590, y: 148), CGPoint(x: 677, y: 111), CGPoint(x: 800, y: 154)
    ]
    private static let nearRidgePoints: [CGPoint] = [
        CGPoint(x: 0, y: 127), CGPoint(x: 93, y: 157), CGPoint(x: 156, y: 145), CGPoint(x: 212, y: 169),
        CGPoint(x: 262, y: 162), CGPoint(x: 366, y: 188), CGPoint(x: 449, y: 186), CGPoint(x: 541, y: 160),
        CGPoint(x: 636, y: 148), CGPoint(x: 680, y: 156), CGPoint(x: 800, y: 115)
    ]

    private static func ridge(_ points: [CGPoint], rough: CGFloat, rng: inout NiuDashRNG) -> [CGPoint] {
        guard let first = points.first else { return [] }
        var output: [CGPoint] = [first]
        func segment(_ a: CGPoint, _ b: CGPoint, _ h: CGFloat) {
            if b.x - a.x < 3 {
                output.append(b)
                return
            }
            let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 + (rng.next() - 0.5) * h)
            segment(a, mid, h * 0.62)
            segment(mid, b, h * 0.62)
        }
        if points.count > 1 {
            for index in 1..<points.count {
                segment(points[index - 1], points[index], rough)
            }
        }
        return output
    }

    private static func drawSky(in ctx: CGContext, size: CGSize, scene: Int, night: Bool) {
        let palette = NiuDashAppearance.palette(night: night, scene: scene).map { niuDashColor($0) }
        guard palette.count >= 7 else { return }
        let a = palette[0], b = palette[1], c = palette[2], ice = palette[3]
        let far = palette[4], mid = palette[5], near = palette[6]
        if scene == 2 {
            ctx.setFillColor(UIColor.black.cgColor)
            ctx.fill(CGRect(origin: .zero, size: size))
            return
        }
        let fit = max(size.width / 800, size.height / 260)
        ctx.saveGState()
        ctx.translateBy(x: (size.width - 800 * fit) / 2, y: (size.height - 260 * fit) / 2)
        ctx.scaleBy(x: fit, y: fit)
        // 天空渐变
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                     colors: [a.cgColor, b.cgColor, c.cgColor, near.cgColor] as CFArray,
                                     locations: [0, 0.36, 0.65, 1]) {
            ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: 260), options: [])
        }
        var rng = NiuDashRNG()
        let crest = ridge(peaks, rough: 19, rng: &rng)
        var stars: [(CGPoint, CGFloat, CGFloat)] = []
        for _ in 0..<112 {
            let x = (rng.next() * 800).rounded()
            let y = (rng.next() * 103).rounded()
            let radius: CGFloat = rng.next() > 0.93 ? 1 : 0.55
            let opacity = 0.14 + rng.next() * 0.6
            stars.append((CGPoint(x: x, y: y), radius, opacity))
        }
        var snow: [(CGPoint, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)] = []
        for peak in peaks {
            let direction: CGFloat = peak.x < 400 ? 1 : -1
            for _ in 0..<14 {
                let length = 8 + rng.next() * 49
                let dx = direction * (rng.next() * 22 - 6)
                let opacity = rng.next() * 0.5
                let dx2 = (direction * rng.next() * 13).rounded()
                let dx3 = (-direction * rng.next() * 12).rounded()
                snow.append((peak, length, dx, opacity, dx2, dx3, direction))
            }
        }
        if night {
            for (point, radius, opacity) in stars {
                ctx.setFillColor(UIColor.white.withAlphaComponent(opacity).cgColor)
                ctx.fillEllipse(in: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2))
            }
        }
        if scene == 1 {
            ctx.setFillColor(niuDashColor("#ffe4a8").cgColor)
            ctx.fillEllipse(in: CGRect(x: 488, y: 102, width: 44, height: 44))
        }
        // 远冰脊
        let iceRidge = ridge(Self.iceRidgePoints, rough: 23, rng: &rng)
        ctx.beginPath()
        ctx.move(to: iceRidge[0])
        for point in iceRidge.dropFirst() { ctx.addLine(to: point) }
        ctx.addLine(to: CGPoint(x: 800, y: 260))
        ctx.addLine(to: CGPoint(x: 0, y: 260))
        ctx.closePath()
        ctx.setFillColor(ice.withAlphaComponent(0.45).cgColor)
        ctx.fillPath()
        // 主山脊 + 雪面
        func ridgePath(_ points: [CGPoint]) -> CGPath {
            let path = CGMutablePath()
            guard let first = points.first else { return path }
            path.move(to: first)
            for point in points.dropFirst() { path.addLine(to: point) }
            path.addLine(to: CGPoint(x: 800, y: 260))
            path.addLine(to: CGPoint(x: 0, y: 260))
            path.closeSubpath()
            return path
        }
        let crestPath = ridgePath(crest)
        ctx.addPath(crestPath)
        ctx.setFillColor(far.cgColor)
        ctx.fillPath()
        ctx.saveGState()
        ctx.addPath(crestPath)
        ctx.clip()
        for (peak, length, dx, opacity, dx2, dx3, _) in snow {
            let dy1 = (length * 0.53).rounded()
            let dy2 = (length * 0.4).rounded()
            ctx.beginPath()
            ctx.move(to: peak)
            ctx.addLine(to: CGPoint(x: peak.x + dx, y: peak.y + dy1))
            ctx.addLine(to: CGPoint(x: peak.x + dx + dx2, y: peak.y + dy1 + dy2))
            ctx.addLine(to: CGPoint(x: peak.x + dx + dx2 + dx3, y: peak.y + dy1 + dy2 - 6))
            ctx.closePath()
            ctx.setFillColor(ice.withAlphaComponent(opacity).cgColor)
            ctx.fillPath()
        }
        ctx.restoreGState()
        ctx.beginPath()
        ctx.move(to: crest[0])
        for point in crest.dropFirst() { ctx.addLine(to: point) }
        ctx.setStrokeColor(ice.withAlphaComponent(0.7).cgColor)
        ctx.setLineWidth(1.3)
        ctx.strokePath()
        let midRidge = ridge(Self.midRidgePoints, rough: 12, rng: &rng)
        ctx.addPath(ridgePath(midRidge))
        ctx.setFillColor(mid.cgColor)
        ctx.fillPath()
        let nearRidge = ridge(Self.nearRidgePoints, rough: 9, rng: &rng)
        ctx.addPath(ridgePath(nearRidge))
        ctx.setFillColor(near.cgColor)
        ctx.fillPath()
        // 大气薄雾叠层
        let mistStops: [CGFloat] = [0, 0.23, 0.36, 0.5, 0.64, 0.77, 1]
        let mistAlphas: [CGFloat] = [0.8, 0.66, 0.03, 0.62, 0.03, 0.69, 0.85]
        let mistColors = mistAlphas.map { a.withAlphaComponent($0).cgColor } as CFArray
        if let mist = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: mistColors, locations: mistStops) {
            ctx.drawLinearGradient(mist, start: .zero, end: CGPoint(x: 0, y: 260), options: [])
        }
        // 山腰雪线
        ctx.beginPath()
        ctx.move(to: CGPoint(x: 385, y: 184))
        ctx.addQuadCurve(to: CGPoint(x: 106, y: 228), control: CGPoint(x: 346, y: 191))
        ctx.addLine(to: CGPoint(x: 194, y: 219))
        ctx.closePath()
        ctx.move(to: CGPoint(x: 415, y: 184))
        ctx.addQuadCurve(to: CGPoint(x: 693, y: 228), control: CGPoint(x: 471, y: 198))
        ctx.addLine(to: CGPoint(x: 568, y: 213))
        ctx.closePath()
        ctx.setFillColor(ice.withAlphaComponent(0.36).cgColor)
        ctx.fillPath()
        ctx.beginPath()
        ctx.move(to: CGPoint(x: 388, y: 184))
        ctx.addLine(to: CGPoint(x: 211, y: 218))
        ctx.addLine(to: CGPoint(x: 239, y: 216))
        ctx.closePath()
        ctx.move(to: CGPoint(x: 412, y: 184))
        ctx.addLine(to: CGPoint(x: 589, y: 218))
        ctx.addLine(to: CGPoint(x: 561, y: 216))
        ctx.closePath()
        ctx.setFillColor(c.withAlphaComponent(0.65).cgColor)
        ctx.fillPath()
        // 底部地面压暗
        ctx.saveGState()
        ctx.clip(to: CGRect(x: 0, y: 160, width: 800, height: 100))
        if let ground = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                   colors: [near.withAlphaComponent(0).cgColor, a.cgColor] as CFArray,
                                   locations: [0, 1]) {
            ctx.drawLinearGradient(ground, start: CGPoint(x: 0, y: 160), end: CGPoint(x: 0, y: 260), options: [])
        }
        ctx.restoreGState()
        ctx.restoreGState()
    }

    func backgroundImage(scene: Int, night: Bool, size: CGSize) -> UIImage {
        let key = "\(scene)|\(night ? 1 : 0)|\(Int(size.width))x\(Int(size.height))"
        cacheLock.lock()
        if let cached = backgroundCache[key] {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { rendererContext in
            let ctx = rendererContext.cgContext
            UIColor.black.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            Self.drawSky(in: ctx, size: size, scene: scene, night: night)
        }
        cacheLock.lock()
        backgroundCache[key] = image
        cacheLock.unlock()
        return image
    }

    func sceneThumbnail(scene: Int, night: Bool, size: CGSize = CGSize(width: 150, height: 49)) -> UIImage {
        let key = "\(scene)|\(night ? 1 : 0)|\(Int(size.width))x\(Int(size.height))"
        cacheLock.lock()
        if let cached = thumbnailCache[key] {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { rendererContext in
            let ctx = rendererContext.cgContext
            UIColor.black.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            Self.drawSky(in: ctx, size: size, scene: scene, night: night)
        }
        cacheLock.lock()
        thumbnailCache[key] = image
        cacheLock.unlock()
        return image
    }

    func renderImage(snapshot: NiuRideSnapshot, values: NiuDashValues, options: NiuDashOptions,
                     weather: NiuWeatherDisplay?, systemDark: Bool, width: Int, height: Int,
                     now: Date = Date()) -> UIImage? {
        guard width > 0, height > 0, let layout = NiuDashLayout.make(width: width, height: height) else { return nil }
        let night = NiuDashAppearance.isNight(mode: options.mode, systemDark: systemDark)
        // Photos use the snow theme's foreground. Bypass the permanent scene cache on slot reuse.
        let custom = NiuDashAppearance.customScenes.contains(options.scene)
        let scene = custom ? 0 : NiuDashAppearance.clampedScene(options.scene)
        let size = CGSize(width: width, height: height)
        let photo = custom ? NiuDashPhotos.shared.photo(options.scene) : nil
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { rendererContext in
            let ctx = rendererContext.cgContext
            UIColor.black.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            let bounds = CGRect(origin: .zero, size: size)
            if let photo {
                let scale = max(size.width / photo.size.width, size.height / photo.size.height)
                let w = photo.size.width * scale, h = photo.size.height * scale
                photo.draw(in: CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h))
                let overlayPercent = NiuDashPhotoOverlay.percent(
                    day: options.photoOverlayDayPercent,
                    night: options.photoOverlayNightPercent,
                    isNight: night)
                ctx.setFillColor(UIColor(white: night ? 0 : 1,
                                         alpha: NiuDashPhotoOverlay.alpha(for: overlayPercent)).cgColor)
                ctx.fill(bounds)
            } else {
                self.backgroundImage(scene: scene, night: night, size: size).draw(in: bounds)
            }
            ctx.saveGState()
            ctx.scaleBy(x: layout.scale, y: layout.scale)
            let canvas = NiuDashCanvas(context: ctx, layout: layout, snapshot: snapshot, values: values,
                                       options: options, weather: weather, night: night, scene: scene,
                                       clockText: NiuDashClockCache.shared.text(at: now))
            canvas.draw()
            ctx.restoreGState()
        }
    }
}

private final class NiuDashCanvas {
    enum TextAnchor { case start, middle, end }

    let ctx: CGContext
    let layout: NiuDashLayout
    let snapshot: NiuRideSnapshot
    let values: NiuDashValues
    let options: NiuDashOptions
    let weather: NiuWeatherDisplay?
    let night: Bool
    let scene: Int
    let clockText: String

    let accent: UIColor
    let startColor: UIColor
    let ink: UIColor
    let dim: UIColor
    let green: UIColor
    let paper: UIColor
    let pale: Bool
    let speedColor: UIColor
    let dialTrack: UIColor
    let dialPlate: UIColor
    let greenBarBack: UIColor

    let mask: Int
    let speedText: String
    let progress: Double?
    let valueTexts: [String]
    let socText: String
    let rangeText: String

    init(context: CGContext, layout: NiuDashLayout, snapshot: NiuRideSnapshot, values: NiuDashValues,
         options: NiuDashOptions, weather: NiuWeatherDisplay?, night: Bool, scene: Int,
         clockText: String) {
        self.ctx = context
        self.layout = layout
        self.snapshot = snapshot
        self.values = values
        self.options = options
        self.weather = weather
        self.night = night
        self.scene = scene
        self.clockText = clockText
        let palette = NiuDashAppearance.palette(night: night, scene: scene).map { niuDashColor($0) }
        let isPale = !night && scene != 2
        let socValue = values.soc.map { values.socIsLastKnown ? "↺\($0)" : String($0) } ?? NiuDashFormatting.missing
        let rangeValue = values.rangeKm.map { String($0) } ?? NiuDashFormatting.missing
        accent = palette.count > 7 ? palette[7] : niuDashColor("#54d0ef")
        startColor = palette.count > 8 ? palette[8] : niuDashColor("#237caf")
        pale = isPale
        ink = niuDashColor(isPale ? "#071b32" : (night ? "#c5d6e7" : "#f8fcff"))
        dim = niuDashColor(isPale ? "#233c53" : (night ? "#a1b6c9" : "#c6d6e4"))
        green = niuDashColor(isPale ? "#006342" : (night ? "#58d7ab" : "#58efb7"))
        paper = niuDashColor(isPale ? (scene == 1 ? "#fff4e9" : "#f1faff") : "#020916")
        speedColor = niuDashColor(isPale ? "#061b33" : (night ? "#dde9f4" : "#ffffff"))
        dialTrack = niuDashColor(isPale ? "#385577" : "#b4dfff")
        dialPlate = niuDashColor(isPale ? (scene == 0 ? "#f5fbff" : "#fff8ef") : "#030711")
        greenBarBack = niuDashColor(isPale ? "#a4bbbe" : "#415261")
        mask = options.effectiveMask
        speedText = NiuDashFormatting.speedText(snapshot)
        progress = NiuDashFormatting.gaugeProgress(snapshot)
        socText = socValue
        rangeText = rangeValue
        valueTexts = [socValue, rangeValue,
                      NiuDashFormatting.decimal(values.whKm, digits: 1),
                      NiuDashFormatting.decimal(values.amps, digits: 1),
                      NiuDashFormatting.decimal(values.resistanceMOhm, digits: 1),
                      NiuDashFormatting.deltaMV(values.deltaMV)]
    }

    private func shows(_ bit: Int) -> Bool { mask & (1 << bit) != 0 }

    private func iconName(_ index: Int) -> String {
        switch index {
        case 0: return "battery.75"
        case 1: return "road.lanes"
        case 2: return "leaf.fill"
        case 3: return "bolt.fill"
        case 4: return "waveform"
        case 5: return "waveform.path.ecg"
        case 6: return "location.fill"
        default: return "clock.fill"
        }
    }

    private func font(size: CGFloat, weight: UIFont.Weight, italic: Bool = false) -> UIFont {
        let base = UIFont.monospacedDigitSystemFont(ofSize: max(2, size), weight: weight)
        guard italic, let descriptor = base.fontDescriptor.withSymbolicTraits(.traitItalic) else { return base }
        return UIFont(descriptor: descriptor, size: max(2, size))
    }

    private func measure(_ string: String, font: UIFont, kern: CGFloat = 0) -> CGSize {
        (string as NSString).size(withAttributes: [.font: font, .kern: kern])
    }

    private func fittedFont(_ string: String, size: CGFloat, weight: UIFont.Weight, italic: Bool = false,
                            maxWidth: CGFloat? = nil, maxHeight: CGFloat? = nil, kern: CGFloat = 0) -> UIFont {
        var pointSize = max(2, size)
        if let maxHeight {
            let probe = font(size: pointSize, weight: weight, italic: italic)
            if probe.lineHeight > maxHeight, probe.lineHeight > 0 {
                pointSize = max(2, pointSize * maxHeight / probe.lineHeight)
            }
        }
        var result = font(size: pointSize, weight: weight, italic: italic)
        if let maxWidth, maxWidth > 0 {
            let width = measure(string, font: result, kern: kern).width
            if width > maxWidth, width > 0 {
                pointSize = max(2, pointSize * maxWidth / width)
                result = font(size: pointSize, weight: weight, italic: italic)
                let second = measure(string, font: result, kern: kern).width
                if second > maxWidth, second > 0 {
                    pointSize = max(2, pointSize * maxWidth / second * 0.98)
                    result = font(size: pointSize, weight: weight, italic: italic)
                }
            }
        }
        return result
    }

    @discardableResult
    private func drawText(_ string: String, x: CGFloat, baseline: CGFloat, size: CGFloat,
                          weight: UIFont.Weight = .semibold, color: UIColor,
                          anchor: TextAnchor = .start, italic: Bool = false,
                          maxWidth: CGFloat? = nil, maxHeight: CGFloat? = nil,
                          kern: CGFloat = 0, centerY: CGFloat? = nil) -> CGSize {
        let f = fittedFont(string, size: size, weight: weight, italic: italic,
                           maxWidth: maxWidth, maxHeight: maxHeight, kern: kern)
        let attributes: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: color, .kern: kern]
        let textSize = (string as NSString).size(withAttributes: attributes)
        let originX: CGFloat
        switch anchor {
        case .start: originX = x
        case .middle: originX = x - textSize.width / 2
        case .end: originX = x - textSize.width
        }
        let rowBaseline = centerY.map { $0 + f.capHeight / 2 } ?? baseline
        (string as NSString).draw(at: CGPoint(x: originX, y: rowBaseline - f.ascender), withAttributes: attributes)
        return textSize
    }

    private func drawSymbol(_ name: String, in rect: CGRect, color: UIColor,
                            weight: UIImage.SymbolWeight = .semibold) {
        let side = min(rect.width, rect.height)
        guard side > 0 else { return }
        let configuration = UIImage.SymbolConfiguration(pointSize: side * 0.86, weight: weight)
        guard let image = UIImage(systemName: name, withConfiguration: configuration)?
            .withTintColor(color, renderingMode: .alwaysOriginal) else {
            // 极端旧系统缺少符号时退回方形占位，不虚构文字或数值。
            color.setFill()
            ctx.fillEllipse(in: CGRect(x: rect.midX - side * 0.25, y: rect.midY - side * 0.25,
                                       width: side * 0.5, height: side * 0.5))
            return
        }
        let natural = image.size
        guard natural.width > 0, natural.height > 0 else { return }
        let scale = min(rect.width / natural.width, rect.height / natural.height)
        let drawSize = CGSize(width: natural.width * scale, height: natural.height * scale)
        image.draw(in: CGRect(x: rect.midX - drawSize.width / 2, y: rect.midY - drawSize.height / 2,
                              width: drawSize.width, height: drawSize.height))
    }

    private func drawPercentCentered(value: String, centerX: CGFloat, baseline: CGFloat,
                                     valueSize: CGFloat, unitSize: CGFloat, color: UIColor,
                                     maxWidth: CGFloat? = nil) {
        var vs = valueSize, us = unitSize
        if let maxWidth {
            let vw = measure(value, font: font(size: vs, weight: .heavy)).width
            let uw = measure("%", font: font(size: us, weight: .bold)).width
            if vw + uw > maxWidth, vw + uw > 0 {
                let scale = maxWidth / (vw + uw)
                vs *= scale
                us *= scale
            }
        }
        let vf = font(size: vs, weight: .heavy)
        let uf = font(size: us, weight: .bold)
        let vw = measure(value, font: vf).width
        let uw = measure("%", font: uf).width
        let startX = centerX - (vw + uw) / 2
        drawText(value, x: startX, baseline: baseline, size: vs, weight: .heavy, color: color)
        drawText("%", x: startX + vw, baseline: baseline, size: us, weight: .bold, color: color)
    }

    private func drawValueUnitCentered(value: String, unit: String, centerX: CGFloat, baseline: CGFloat,
                                       valueSize: CGFloat, unitSize: CGFloat,
                                       valueColor: UIColor = .white, unitColor: UIColor,
                                       maxWidth: CGFloat, spacing: CGFloat = 3) {
        var vs = valueSize, us = unitSize
        let vw0 = measure(value, font: font(size: vs, weight: .bold)).width
        let uw0 = measure(unit, font: font(size: us, weight: .medium)).width
        let total = vw0 + spacing + uw0
        if total > maxWidth, total > 0 {
            let scale = maxWidth / total
            vs *= scale
            us *= scale
        }
        let vf = font(size: vs, weight: .bold)
        let uf = font(size: us, weight: .medium)
        let vw = measure(value, font: vf).width
        let uw = measure(unit, font: uf).width
        let startX = centerX - (vw + spacing + uw) / 2
        drawText(value, x: startX, baseline: baseline, size: vs, weight: .bold, color: valueColor)
        drawText(unit, x: startX + vw + spacing, baseline: baseline, size: us, weight: .medium, color: unitColor)
    }

    private func drawChargeBar(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) {
        let segments = 20
        let filled = NiuDashFormatting.chargingSegments(values.soc)
        let barWidth = width / CGFloat(segments)
        let radius = min(1.2, height / 2)
        for index in 0..<segments {
            let isOn = filled.map { index < $0 } ?? false
            let rect = CGRect(x: x + CGFloat(index) * barWidth, y: y,
                              width: max(0.5, barWidth - 1.65), height: height)
            let path = UIBezierPath(roundedRect: rect, cornerRadius: radius)
            ctx.addPath(path.cgPath)
            ctx.setFillColor((isOn ? green : greenBarBack).cgColor)
            ctx.fillPath()
        }
    }

    private func drawDial(cx: CGFloat, cy: CGFloat, radius: CGFloat) {
        guard radius > 0 else { return }
        ctx.saveGState()
        ctx.translateBy(x: cx, y: cy)
        let scale = radius / 126
        ctx.scaleBy(x: scale, y: scale)
        // 表盘底光
        let plateColors = [dialPlate.withAlphaComponent(0.30).cgColor,
                           dialPlate.withAlphaComponent(0.257).cgColor,
                           dialPlate.withAlphaComponent(0).cgColor] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: plateColors,
                                     locations: [0, 0.65, 1]) {
            ctx.saveGState()
            ctx.addEllipse(in: CGRect(x: -130, y: -137, width: 260, height: 210))
            ctx.clip()
            ctx.translateBy(x: 0, y: -32)
            ctx.scaleBy(x: 1, y: 105.0 / 130.0)
            ctx.drawRadialGradient(gradient, startCenter: .zero, startRadius: 0,
                                   endCenter: .zero, endRadius: 130, options: [])
            ctx.restoreGState()
        }
        let startAngle = -104 * CGFloat.pi / 180
        let endAngle = 104 * CGFloat.pi / 180
        func arcPath(from a0: CGFloat, to a1: CGFloat, arcRadius: CGFloat) -> CGPath {
            let path = CGMutablePath()
            let steps = max(2, Int(abs(a1 - a0) / CGFloat.pi * 180 / 2))
            for index in 0...steps {
                let angle = a0 + (a1 - a0) * CGFloat(index) / CGFloat(steps)
                let point = CGPoint(x: sin(angle) * arcRadius, y: -cos(angle) * arcRadius)
                if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            return path
        }
        // 轨道
        ctx.setStrokeColor(dialTrack.withAlphaComponent(0.21).cgColor)
        ctx.setLineWidth(5)
        ctx.setLineCap(.round)
        ctx.addPath(arcPath(from: startAngle, to: endAngle, arcRadius: 126))
        ctx.strokePath()
        // 随实际速度推进的蓝青色弧线与标记
        if let progress {
            let clamped = max(0, min(1, progress))
            let pAngle = startAngle + (endAngle - startAngle) * CGFloat(clamped)
            let highlight = arcPath(from: startAngle, to: max(startAngle + 0.001, pAngle), arcRadius: 126)
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                         colors: [startColor.cgColor, accent.cgColor] as CFArray,
                                         locations: [0, 0.8]) {
                ctx.saveGState()
                ctx.addPath(highlight)
                ctx.setLineWidth(6)
                ctx.setLineCap(.round)
                ctx.replacePathWithStrokedPath()
                ctx.clip()
                let p0 = CGPoint(x: sin(startAngle) * 126, y: -cos(startAngle) * 126)
                let p1 = CGPoint(x: sin(pAngle) * 126, y: -cos(pAngle) * 126)
                ctx.drawLinearGradient(gradient, start: p0, end: p1,
                                       options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                ctx.restoreGState()
            }
            ctx.setStrokeColor(accent.withAlphaComponent(0.09).cgColor)
            ctx.setLineWidth(14)
            ctx.setLineCap(.round)
            ctx.addPath(highlight)
            ctx.strokePath()
        }
        // 60 格刻度
        for index in 0...60 {
            let angle = startAngle + (endAngle - startAngle) * CGFloat(index) / 60
            let major = index % 5 == 0
            let length: CGFloat = major ? 11 : 5
            let active = progress.map { Double(index) / 60.0 <= $0 + 0.001 } ?? false
            let tickColor = active ? accent : dialTrack
            ctx.setStrokeColor(tickColor.withAlphaComponent(major ? 0.95 : 0.56).cgColor)
            ctx.setLineWidth(major ? 2.5 : 1.25)
            ctx.setLineCap(.butt)
            let direction = CGPoint(x: sin(angle), y: -cos(angle))
            ctx.move(to: CGPoint(x: direction.x * (117 - length), y: direction.y * (117 - length)))
            ctx.addLine(to: CGPoint(x: direction.x * 117, y: direction.y * 117))
            ctx.strokePath()
        }
        if let progress {
            let clamped = max(0, min(1, progress))
            let pAngle = startAngle + (endAngle - startAngle) * CGFloat(clamped)
            let marker = CGPoint(x: sin(pAngle) * 126, y: -cos(pAngle) * 126)
            ctx.setFillColor(accent.cgColor)
            ctx.fillEllipse(in: CGRect(x: marker.x - 8, y: marker.y - 8, width: 16, height: 16))
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.fillEllipse(in: CGRect(x: marker.x - 4.5, y: marker.y - 4.5, width: 9, height: 9))
        }
        // 巨大加粗斜体 GPS 速度
        drawText(speedText, x: 0, baseline: 20, size: 92, weight: .black, color: speedColor,
                 anchor: .middle, italic: true, maxWidth: 176, maxHeight: 94)
        drawText("km/h", x: 0, baseline: 55, size: 21, weight: .semibold, color: accent,
                 anchor: .middle, maxWidth: 120, kern: 1)
        ctx.restoreGState()
    }

    private func drawHeader(W: CGFloat, px: CGFloat, top: CGFloat, small: Bool, needBMS: Bool) {
        let iconSide: CGFloat = small ? 23 : 32
        let centerY = top - (small ? 6 : 8)
        let iconY = centerY - iconSide / 2
        let weatherRect = CGRect(x: px, y: iconY, width: iconSide, height: iconSide)
        if let weather {
            let symbol = niuDashboardWeatherSymbolName(for: weather.condition, night: night)
            let iconColor = pale ? niuDashColor("#35658a") : (night ? niuDashColor("#edc98c") : niuDashColor("#ffae15"))
            drawSymbol(symbol, in: weatherRect, color: iconColor)
        } else {
            drawSymbol("cloud.sun", in: weatherRect, color: dim.withAlphaComponent(0.5))
        }
        let tempText = NiuDashFormatting.temperatureText(weather?.temperature) ?? NiuDashFormatting.missing
        let tempSize: CGFloat = small ? 16 : 22
        let tempX = px + iconSide + (small ? 7 : 10)
        let tempDrawn = drawText(tempText, x: tempX, baseline: top, size: tempSize, weight: .bold,
                                 color: ink, maxWidth: small ? 46 : 78, centerY: centerY)
        let end = W - px
        let parts = clockText.split(separator: " ", maxSplits: 1).map(String.init)
        let weekText = parts.first ?? ""
        let timeText = parts.count > 1 ? parts[1] : clockText
        let timeSize: CGFloat = small ? 16 : 20
        let weekSize: CGFloat = small ? 10.5 : 12.5
        let timeFont = font(size: timeSize, weight: .bold)
        let weekFont = font(size: weekSize, weight: .medium)
        let timeWidth = measure(timeText, font: timeFont).width
        let weekWidth = measure(weekText, font: weekFont).width
        let clockGap: CGFloat = small ? 3 : 5
        let clockWidth = weekWidth + clockGap + timeWidth
        let clockLeft = end - clockWidth
        let dividerX = clockLeft - (small ? 7 : 10)
        ctx.setStrokeColor(dim.withAlphaComponent(0.32).cgColor)
        ctx.setLineWidth(1)
        ctx.move(to: CGPoint(x: dividerX, y: centerY - timeSize * 0.65))
        ctx.addLine(to: CGPoint(x: dividerX, y: centerY + timeSize * 0.65))
        ctx.strokePath()
        drawText(weekText, x: clockLeft, baseline: top, size: weekSize, weight: .medium,
                 color: dim, anchor: .start, centerY: centerY)
        drawText(timeText, x: end, baseline: top, size: timeSize, weight: .bold,
                 color: ink, anchor: .end, centerY: centerY)
        let bmsRight = dividerX - (small ? 7 : 10)
        let bmsSize: CGFloat = small ? 12 : 17
        let bmsWidth = needBMS ? measure("BMS", font: font(size: bmsSize, weight: .bold)).width : 0
        let bmsBlock = needBMS ? bmsWidth + (small ? 11 : 15) : 0
        let arrowSide: CGFloat = small ? 17 : 24
        let arrowRight = bmsRight - bmsBlock - (needBMS ? (small ? 4 : 6) : 0)
        let arrowRect = CGRect(x: arrowRight - arrowSide, y: centerY - arrowSide / 2,
                               width: arrowSide, height: arrowSide)
        let validFix = NiuDashFormatting.hasValidFix(snapshot)
        drawSymbol("location.north.fill", in: arrowRect,
                   color: validFix ? accent : dim.withAlphaComponent(0.4))
        if needBMS {
            let dotRadius: CGFloat = small ? 3.2 : 4.2
            let dotGap: CGFloat = small ? 5 : 7
            let dotCenter = CGPoint(x: bmsRight - bmsWidth - dotGap - dotRadius, y: centerY)
            ctx.setFillColor(green.cgColor)
            ctx.fillEllipse(in: CGRect(x: dotCenter.x - dotRadius, y: dotCenter.y - dotRadius,
                                       width: dotRadius * 2, height: dotRadius * 2))
            drawText("BMS", x: bmsRight, baseline: top, size: bmsSize, weight: .bold,
                     color: ink, anchor: .end, centerY: centerY)
        }
        let condition = niuLocalizedWeatherCondition(weather?.condition ?? "")
        if !condition.isEmpty {
            let condX = tempX + tempDrawn.width + (small ? 6 : 8)
            let rightLimit = arrowRight - arrowSide - 8
            let maxWidth = rightLimit - condX
            if maxWidth > 12 {
                drawText(condition, x: condX, baseline: top - 1, size: small ? 13 : 17,
                         weight: .medium, color: dim, maxWidth: maxWidth, centerY: centerY)
            }
        }
    }

    private func drawWideSideFooter(side: CGFloat, compact: Bool) {
        let offset: CGFloat = compact ? 0 : 29
        if !compact {
            drawSymbol(iconName(6), in: CGRect(x: side, y: 91, width: 21, height: 21), color: accent)
            drawSymbol(iconName(7), in: CGRect(x: side, y: 146, width: 21, height: 21), color: accent)
        }
        let x = side + offset
        let trip = NiuDashFormatting.tripKm(snapshot.distanceMeters)
        let elapsedText = NiuDashFormatting.elapsed(snapshot.elapsed)
        drawText(CWL("本次里程"), x: x, baseline: 108, size: 17, weight: .medium, color: dim)
        let tripDrawn = drawText(trip, x: x + 87, baseline: 109, size: 23, weight: .bold,
                                 color: ink, maxWidth: compact ? 46 : 60)
        drawText("km", x: x + 87 + tripDrawn.width + 4, baseline: 109, size: 17, weight: .medium, color: dim)
        drawText(CWL("骑行用时"), x: x, baseline: 163, size: 17, weight: .medium, color: dim)
        drawText(elapsedText, x: x + 81, baseline: 164, size: 22, weight: .semibold, color: ink,
                 maxWidth: compact ? 88 : 110)
    }

    private func drawWideHiddenFooter(W: CGFloat, px: CGFloat, compact: Bool) {
        let end = W - px
        let right = W - (compact ? 190 : 215)
        let trip = NiuDashFormatting.tripKm(snapshot.distanceMeters)
        let elapsedText = NiuDashFormatting.elapsed(snapshot.elapsed)
        drawSymbol(iconName(6), in: CGRect(x: px, y: 84, width: 21, height: 21), color: accent)
        drawText(CWL("本次里程"), x: px + 30, baseline: 101, size: 18, weight: .medium, color: dim)
        let tripDrawn = drawText(trip, x: px, baseline: 162, size: 49, weight: .bold, color: ink,
                                 maxWidth: max(30, right - px - 42))
        drawText("km", x: px + tripDrawn.width + 5, baseline: 161, size: 20, weight: .medium, color: dim)
        drawSymbol(iconName(7), in: CGRect(x: right, y: 84, width: 21, height: 21), color: accent)
        drawText(CWL("骑行用时"), x: right + 31, baseline: 101, size: 18, weight: .medium, color: dim)
        drawText(elapsedText, x: right, baseline: 160, size: compact ? 38 : 43, weight: .bold,
                 color: ink, maxWidth: max(30, end - right))
    }

    private func drawFooterAtBottom(W: CGFloat, H: CGFloat, px: CGFloat, small: Bool, standard: Bool,
                                    bottomInset: CGFloat = 0) {
        let bottom = H - bottomInset
        let y = bottom - (small ? 14 : (standard ? 24 : 15))
        let lineY = bottom - (small ? 39 : (standard ? 65 : 47))
        let centerY = (lineY + bottom) / 2
        ctx.setStrokeColor(ink.withAlphaComponent(0.22).cgColor)
        ctx.setLineWidth(1)
        ctx.move(to: CGPoint(x: px, y: lineY))
        ctx.addLine(to: CGPoint(x: W - px, y: lineY))
        ctx.strokePath()
        let end = W - px
        let iconSide: CGFloat = small ? 15 : 21
        let labelSize: CGFloat = small ? 12 : 17
        let valueSize: CGFloat = small ? 16 : 22
        let unitSize: CGFloat = small ? 12 : 16
        let elapsedText = NiuDashFormatting.elapsed(snapshot.elapsed)
        let trip = NiuDashFormatting.tripKm(snapshot.distanceMeters)
        let elapsedMax: CGFloat = small ? 86 : 118
        let elapsedFont = fittedFont(elapsedText, size: valueSize, weight: .semibold, maxWidth: elapsedMax)
        let elapsedWidth = measure(elapsedText, font: elapsedFont).width
        let elapsedValueX = end - elapsedWidth
        let elapsedLabel = drawText(CWL("骑行用时"), x: elapsedValueX - 6, baseline: y, size: labelSize,
                                    weight: .medium, color: dim, anchor: .end, centerY: centerY)
        let elapsedLabelX = elapsedValueX - 6 - elapsedLabel.width
        let elapsedIconX = elapsedLabelX - 6 - iconSide
        drawText(elapsedText, x: end, baseline: y, size: valueSize, weight: .semibold, color: ink,
                 anchor: .end, maxWidth: elapsedMax, centerY: centerY)
        drawSymbol(iconName(7), in: CGRect(x: elapsedIconX, y: centerY - iconSide / 2,
                                           width: iconSide, height: iconSide), color: accent)
        drawSymbol(iconName(6), in: CGRect(x: px, y: centerY - iconSide / 2,
                                           width: iconSide, height: iconSide), color: accent)
        let tripLabelX = px + iconSide + (small ? 6 : 9)
        let tripLabel = drawText(CWL("本次里程"), x: tripLabelX, baseline: y, size: labelSize,
                                 weight: .medium, color: dim, centerY: centerY)
        let tripValueX = tripLabelX + tripLabel.width + 6
        let kmText = "km"
        let kmFont = font(size: unitSize, weight: .medium)
        let kmWidth = measure(kmText, font: kmFont).width
        let available = max(18, elapsedIconX - 10 - tripValueX - kmWidth - 4)
        let tripDrawn = drawText(trip, x: tripValueX, baseline: y, size: valueSize, weight: .semibold,
                                 color: ink, maxWidth: available, centerY: centerY)
        drawText(kmText, x: tripValueX + tripDrawn.width + 4, baseline: y, size: unitSize,
                 weight: .medium, color: dim, centerY: centerY)
    }

    private func drawWheelStrip(_ strip: NiuDashWheelStripLayout) {
        let rect = strip.rect
        let radius = min(9, rect.height / 2)
        let path = UIBezierPath(roundedRect: rect, cornerRadius: radius)
        if scene != 2 {
            ctx.addPath(path.cgPath)
            ctx.setFillColor(paper.withAlphaComponent(0.63).cgColor)
            ctx.fillPath()
        }
        ctx.addPath(path.cgPath)
        ctx.setStrokeColor(ink.withAlphaComponent(0.18).cgColor)
        ctx.setLineWidth(1)
        ctx.strokePath()
        let dividerX = rect.midX
        ctx.setStrokeColor(ink.withAlphaComponent(0.18).cgColor)
        ctx.setLineWidth(1)
        ctx.move(to: CGPoint(x: dividerX, y: rect.minY + 6))
        ctx.addLine(to: CGPoint(x: dividerX, y: rect.maxY - 6))
        ctx.strokePath()
        let padding: CGFloat = rect.height < 30 ? 7 : 9
        let half = rect.width / 2
        for index in 0..<2 {
            let column = CGRect(x: rect.minX + CGFloat(index) * half, y: rect.minY,
                                width: half, height: rect.height)
            let pressure = index == 0 ? values.frontPressureBar : values.backPressureBar
            let temperature = index == 0 ? values.frontTemperatureC : values.backTemperatureC
            drawWheelStripColumn(column: column, front: index == 0, pressure: pressure, temperature: temperature,
                                 pressureOn: strip.pressureVisible, temperatureOn: strip.temperatureVisible,
                                 padding: padding)
        }
    }

    private func drawWheelStripColumn(column: CGRect, front: Bool, pressure: Double?, temperature: Double?,
                                      pressureOn: Bool, temperatureOn: Bool, padding: CGFloat) {
        let compact = column.height < 30
        let centerY = column.midY
        let size: CGFloat = compact ? 14 : 16
        let x0 = column.minX + padding
        drawWheelMarker(front: front, pressureOn: pressureOn, x: x0, centerY: centerY, size: size)
        let metricLeft = x0 + size + 5
        let metricRight = column.maxX - padding
        let available = max(16, metricRight - metricLeft)
        let count = (pressureOn ? 1 : 0) + (temperatureOn ? 1 : 0)
        guard count > 0 else { return }
        let gap: CGFloat = count > 1 ? 5 : 0
        let cellWidth = max(12, (available - gap * CGFloat(count - 1)) / CGFloat(count))
        let valueSize: CGFloat = compact ? 14 : 16
        let unitSize: CGFloat = compact ? 9.5 : 10.5
        let baseline = centerY + valueSize * 0.34
        var x = metricLeft
        if pressureOn {
            drawValueUnitCentered(value: NiuDashFormatting.pressureBar(pressure), unit: "bar",
                                  centerX: x + cellWidth / 2, baseline: baseline,
                                  valueSize: valueSize, unitSize: unitSize,
                                  valueColor: ink, unitColor: dim, maxWidth: cellWidth, spacing: 2)
            x += cellWidth + gap
        }
        if temperatureOn {
            drawValueUnitCentered(value: NiuDashFormatting.wheelTemperatureC(temperature), unit: "°C",
                                  centerX: x + cellWidth / 2, baseline: baseline,
                                  valueSize: valueSize, unitSize: unitSize,
                                  valueColor: ink, unitColor: dim, maxWidth: cellWidth, spacing: 2)
        }
    }

    private func drawWideWheelSideColumn(W: CGFloat, px: CGFloat, compact: Bool,
                                         pressure pressureOn: Bool, temperature temperatureOn: Bool) {
        guard pressureOn || temperatureOn else { return }
        let center = W * 0.84
        let dialHalf = min(127, W * 0.18)
        let minLeft = W / 2 + dialHalf + 8
        let maxRight = W - px
        let halfWidth = max(24, min(center - minLeft, maxRight - center))
        let maxWidth = halfWidth * 2
        let separatorY: CGFloat = (106 + 163) / 2
        ctx.setStrokeColor(ink.withAlphaComponent(0.18).cgColor)
        ctx.setLineWidth(1)
        ctx.move(to: CGPoint(x: center - halfWidth + 4, y: separatorY))
        ctx.addLine(to: CGPoint(x: center + halfWidth - 4, y: separatorY))
        ctx.strokePath()
        drawWideWheelRow(centerX: center, maxWidth: maxWidth, baseline: 106, compact: compact,
                         front: true, pressure: values.frontPressureBar,
                         temperature: values.frontTemperatureC,
                         pressureOn: pressureOn, temperatureOn: temperatureOn)
        drawWideWheelRow(centerX: center, maxWidth: maxWidth, baseline: 163, compact: compact,
                         front: false, pressure: values.backPressureBar,
                         temperature: values.backTemperatureC,
                         pressureOn: pressureOn, temperatureOn: temperatureOn)
    }

    private func drawWideWheelRow(centerX: CGFloat, maxWidth: CGFloat, baseline: CGFloat, compact: Bool,
                                  front: Bool, pressure: Double?, temperature: Double?,
                                  pressureOn: Bool, temperatureOn: Bool) {
        guard pressureOn || temperatureOn else { return }
        var valueSize: CGFloat = compact ? 20 : 23
        var unitSize: CGFloat = compact ? 11 : 13
        let iconSize: CGFloat = compact ? 18 : 20
        let pressureText = NiuDashFormatting.pressureBar(pressure)
        let temperatureText = NiuDashFormatting.wheelTemperatureC(temperature)
        func metricWidth(_ value: String, _ unit: String) -> CGFloat {
            measure(value, font: font(size: valueSize, weight: .bold)).width + 2 +
                measure(unit, font: font(size: unitSize, weight: .medium)).width
        }
        func totalWidth() -> CGFloat {
            let pWidth = pressureOn ? metricWidth(pressureText, "bar") : 0
            let tWidth = temperatureOn ? metricWidth(temperatureText, "°C") : 0
            let gap: CGFloat = pressureOn && temperatureOn ? 7 : 0
            return iconSize + 6 + pWidth + gap + tWidth
        }
        var total = totalWidth()
        if total > maxWidth, total > 0 {
            let factor = maxWidth / total
            valueSize = max(13, valueSize * factor)
            unitSize = max(8, unitSize * factor)
            total = totalWidth()
        }
        let startX = centerX - total / 2
        let centerY = baseline - valueSize * 0.32
        drawWheelMarker(front: front, pressureOn: pressureOn, x: startX, centerY: centerY, size: iconSize)
        var x = startX + iconSize + 6
        if pressureOn {
            x += drawWheelMetricInline(value: pressureText, unit: "bar", x: x, centerY: centerY,
                                       valueSize: valueSize, unitSize: unitSize)
            if temperatureOn { x += 7 }
        }
        if temperatureOn {
            _ = drawWheelMetricInline(value: temperatureText, unit: "°C", x: x, centerY: centerY,
                                      valueSize: valueSize, unitSize: unitSize)
        }
    }

    private func drawWheelMetricInline(value: String, unit: String, x: CGFloat, centerY: CGFloat,
                                       valueSize: CGFloat, unitSize: CGFloat) -> CGFloat {
        let valueWidth = drawText(value, x: x, baseline: 0, size: valueSize, weight: .bold,
                                  color: ink, centerY: centerY).width
        let unitX = x + valueWidth + 2
        let unitWidth = drawText(unit, x: unitX, baseline: 0, size: unitSize, weight: .medium,
                                 color: dim, centerY: centerY).width
        return valueWidth + 2 + unitWidth
    }

    private func drawWheelMarker(front: Bool, pressureOn: Bool, x: CGFloat, centerY: CGFloat, size: CGFloat) {
        if pressureOn {
            NiuTirePressureIcon.draw(in: ctx, center: CGPoint(x: x + size / 2, y: centerY),
                                     size: size, front: front, pale: pale)
        } else {
            drawText(front ? CWL("前") : CWL("后"), x: x, baseline: 0, size: size * 0.75, weight: .semibold,
                     color: dim, maxWidth: size, centerY: centerY)
        }
    }

    private func drawDimOverlay(W: CGFloat, H: CGFloat, wide: Bool) {
        guard scene != 2 else { return }
        let topAlpha: CGFloat = pale ? (wide ? 0.24 : 0.5) : (wide ? 0.14 : 0.37)
        let bottomAlpha: CGFloat = pale ? 0.4 : 0.18
        let colors = [paper.withAlphaComponent(0).cgColor,
                      paper.withAlphaComponent(topAlpha).cgColor,
                      paper.withAlphaComponent(bottomAlpha).cgColor] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors,
                                     locations: [0, 0.48, 1]) {
            ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: H), options: [])
        }
    }

    func draw() {
        let W = layout.virtualWidth
        let H = layout.virtualHeight
        let wide = layout.isWide
        let small = layout.isSmall
        let square = layout.isSquare
        let standard = layout.isStandard
        let compact = wide && (layout.height < 220 || W < 715)
        drawDimOverlay(W: W, H: H, wide: wide)
        let px: CGFloat = small ? 14 : (compact ? 18 : 30)
        let top: CGFloat = small ? 24 : 37
        let rows = [2, 3, 4, 5].filter { shows($0) }
        let hasLeft = (mask & 3) != 0
        let wheelPressure = options.wheelPressure
        let wheelTemperature = options.wheelTemperature
        let wheelActive = wheelPressure || wheelTemperature
        let specialWideTire = wide && wheelActive && (options.cloudSoc || rows.isEmpty)
        let wheelStrip = wheelActive && !specialWideTire
            ? NiuDashWheelStripLayout.make(layout: layout, pressure: wheelPressure,
                                            temperature: wheelTemperature, compact: compact)
            : nil
        let needBMS = shows(0) && !options.cloudSoc && values.bmsFresh
        drawHeader(W: W, px: px, top: top, small: small, needBMS: needBMS)

        // Wide cloud mode (or wide with no BMS diagnostic rows) uses the left column for
        // stacked SOC/range, the central dial, the right column for tire pressure/temperature
        // rows and the bottom footer for trip/elapsed time.
        if specialWideTire {
            drawDial(cx: W / 2, cy: 149, radius: min(127, W * 0.18))
            let left = px
            let barWidth: CGFloat = compact ? 161 : 184
            if shows(0) {
                let y: CGFloat = shows(1) ? 110 : 128
                drawSymbol(iconName(0), in: CGRect(x: left, y: y - 35, width: 38, height: 38), color: green)
                let socX = left + 49
                let valueMax = max(36, barWidth - 49 - 26)
                let socSize: CGFloat = 57
                let socFont = fittedFont(socText, size: socSize, weight: .heavy, maxWidth: valueMax)
                let socWidth = measure(socText, font: socFont).width
                drawText(socText, x: socX, baseline: y, size: socSize, weight: .heavy,
                         color: green, maxWidth: valueMax)
                drawText("%", x: socX + socWidth + 2, baseline: y - 1, size: 29, weight: .bold, color: green)
                drawChargeBar(x: left, y: y + 12, width: barWidth, height: 9)
            }
            if shows(1) {
                let y: CGFloat = shows(0) ? 188 : 147
                let valueX = left + (compact ? 133 : 152)
                let unitX = valueX + (compact ? 6 : 7)
                let valueSize: CGFloat = compact ? 32 : 37
                let valueMaxWidth = max(24, valueX - left - 5)
                let digitsWidth = min(valueMaxWidth, measure("999", font: font(size: valueSize, weight: .bold)).width)
                let labelMax = max(24, valueMaxWidth - digitsWidth - 6)
                let labelDrawn = drawText(CWL("预计续航"), x: left, baseline: y - 4, size: 18,
                                          weight: .medium, color: dim, maxWidth: labelMax)
                let maxWidth = max(digitsWidth, valueX - (left + labelDrawn.width + 5))
                drawText(rangeText, x: valueX, baseline: y, size: valueSize,
                         weight: .bold, color: ink, anchor: .end, maxWidth: maxWidth)
                drawText("km", x: unitX, baseline: y, size: 18,
                         weight: .semibold, color: dim, maxWidth: max(16, W / 2 - min(127, W * 0.18) - unitX - 8))
            }
            drawWideWheelSideColumn(W: W, px: px, compact: compact,
                                    pressure: wheelPressure, temperature: wheelTemperature)
            drawFooterAtBottom(W: W, H: H, px: px, small: false, standard: false)
            return
        }

        // On wide instruments the two cloud readings flank the dial. Keep trip
        // and elapsed time in the footer instead of filling the range column.
        if wide && options.cloudSoc {
            drawDial(cx: W / 2, cy: 149, radius: min(127, W * 0.18))
            let side = W * 0.16
            let span = min(176, side * 1.55)
            let valueSize: CGFloat = compact ? 50 : 57
            drawSymbol(iconName(0), in: CGRect(x: side - 36, y: 67, width: 25, height: 25), color: green)
            drawText(values.socIsLastKnown ? CWL("上次") : CWL("电量"), x: side - 6, baseline: 86, size: 18, weight: .medium, color: dim)
            drawPercentCentered(value: socText, centerX: side, baseline: 150,
                                valueSize: valueSize, unitSize: 25, color: green, maxWidth: span)
            drawChargeBar(x: side - span / 2, y: 166, width: span, height: 8)
            let right = W - side
            drawSymbol(iconName(1), in: CGRect(x: right - 51, y: 67, width: 25, height: 25), color: accent)
            drawText(CWL("预计续航"), x: right - 21, baseline: 86, size: 18, weight: .medium, color: dim)
            drawValueUnitCentered(value: rangeText, unit: "km", centerX: right, baseline: 150,
                                  valueSize: valueSize, unitSize: 22, valueColor: ink, unitColor: dim,
                                  maxWidth: span)
            drawFooterAtBottom(W: W, H: H, px: px, small: false, standard: false)
            return
        }

        if wide {
            let strip = wheelStrip
            let footerMoves = strip != nil && mask != 0 && !rows.isEmpty && hasLeft
            let dialRadius = footerMoves ? min(104, W * 0.16) : (mask != 0 ? min(127, W * 0.18) : min(145, W * 0.19))
            let dialCY: CGFloat = footerMoves ? 130 : (mask != 0 ? 149 : 162)
            drawDial(cx: W / 2, cy: dialCY, radius: dialRadius)
            let left = px
            let barWidth: CGFloat = compact ? 161 : 184
            let leftShift: CGFloat = footerMoves ? 14 : 0
            let leftRangeShift: CGFloat = footerMoves ? 24 : 0
            if shows(0) {
                let y: CGFloat = (shows(1) ? 110 : 128) - leftShift
                drawSymbol(iconName(0), in: CGRect(x: left, y: y - 35, width: 38, height: 38), color: green)
                let socX = left + 49
                let valueMax = max(36, barWidth - 49 - 26)
                let socSize: CGFloat = 57
                let socFont = fittedFont(socText, size: socSize, weight: .heavy, maxWidth: valueMax)
                let socWidth = measure(socText, font: socFont).width
                drawText(socText, x: socX, baseline: y, size: socSize, weight: .heavy,
                         color: green, maxWidth: valueMax)
                drawText("%", x: socX + socWidth + 2, baseline: y - 1, size: 29, weight: .bold, color: green)
                drawChargeBar(x: left, y: y + 12, width: barWidth, height: 9)
            }
            if shows(1) {
                let y: CGFloat = (shows(0) ? 188 : 147) - leftRangeShift
                let valueX = left + (compact ? 133 : 152)
                let unitX = valueX + (compact ? 6 : 7)
                let valueSize: CGFloat = compact ? 32 : 37
                let valueMaxWidth = max(24, valueX - left - 5)
                let digitsWidth = min(valueMaxWidth, measure("999", font: font(size: valueSize, weight: .bold)).width)
                let labelMax = max(24, valueMaxWidth - digitsWidth - 6)
                let labelDrawn = drawText(CWL("预计续航"), x: left, baseline: y - 4, size: 18,
                                          weight: .medium, color: dim, maxWidth: labelMax)
                let maxWidth = max(digitsWidth, valueX - (left + labelDrawn.width + 5))
                drawText(rangeText, x: valueX, baseline: y, size: valueSize,
                         weight: .bold, color: ink, anchor: .end, maxWidth: maxWidth)
                drawText("km", x: unitX, baseline: y, size: 18,
                         weight: .semibold, color: dim, maxWidth: max(16, W / 2 - dialRadius - unitX - 8))
            }
            if !rows.isEmpty {
                let count = rows.count
                let rowShift = strip?.rowShift ?? 0
                for (position, bit) in rows.enumerated() {
                    let y = 137 + (CGFloat(position) - CGFloat(count - 1) / 2) * (count == 4 ? 39 : 47) - rowShift
                    if !compact {
                        drawSymbol(iconName(bit), in: CGRect(x: W - 252, y: y - 17, width: 21, height: 21),
                                   color: accent)
                    }
                    let labelX = W - (compact ? 196 : 224)
                    let valueRightX = W - (compact ? 73 : 89)
                    let unitX = W - (compact ? 67 : 80)
                    let label = NiuDashFormatting.projectedMetricLabels[bit]
                    let labelSize: CGFloat = compact ? 16 : 17
                    let labelWidth = measure(label, font: font(size: labelSize, weight: .medium)).width
                    drawText(label, x: labelX, baseline: y, size: labelSize, weight: .medium, color: dim)
                    let valueMax = max(20, valueRightX - (labelX + labelWidth + 5))
                    drawText(valueTexts[bit], x: valueRightX, baseline: y, size: compact ? 24 : 27,
                             weight: .bold, color: ink, anchor: .end, maxWidth: valueMax)
                    drawText(NiuDashFormatting.metricUnits[bit], x: unitX, baseline: y, size: 16,
                             weight: .medium, color: dim, maxWidth: max(18, W - left - unitX))
                }
            }
            if mask != 0 && (rows.isEmpty || !hasLeft) {
                let side = hasLeft ? W - (compact ? 194 : 246) : left
                drawWideSideFooter(side: side, compact: compact)
            } else if mask == 0 {
                drawWideHiddenFooter(W: W, px: px, compact: compact)
            } else {
                drawFooterAtBottom(W: W, H: H, px: px, small: false, standard: false,
                                   bottomInset: footerMoves ? (strip?.footerInset ?? 0) : 0)
            }
            if let strip { drawWheelStrip(strip) }
            return
        }

        if standard || square {
            let strip = wheelStrip
            let count = rows.count
            let split = shows(0) && shows(1)
            let mid = W / 2
            var radius: CGFloat
            if square {
                radius = count > 0 ? (hasLeft ? 89 : 119) : (hasLeft ? 116 : 145)
            } else if options.cloudSoc {
                radius = min(172, W * 0.20)
            } else {
                radius = count > 0 ? (hasLeft ? W * 0.203 : 154) : (hasLeft ? W * 0.22 : 202)
            }
            var cy: CGFloat
            if square {
                cy = hasLeft ? (count > 0 ? 134 : 164) : (count > 0 ? 161 : 186)
            } else {
                cy = count > 0 ? 178 : 220
            }
            var squareSideY: CGFloat = (count > 0 ? 215 : 267) - (strip?.sideShift ?? 0)
            if let strip {
                let footerBottom = H - strip.footerInset
                if square {
                    let footerLineY = footerBottom - 39
                    if count > 0 {
                        let bandTop = H - 87 - 18 - strip.rowShift
                        squareSideY = bandTop - 17
                        let topLimit: CGFloat = 34
                        let plateLimit = bandTop - 4
                        let arcLimit = hasLeft ? squareSideY - 15 : plateLimit
                        let rPlate = (plateLimit - topLimit) / 1.579
                        let rArc = (arcLimit - topLimit) / 1.246
                        radius = max(34, min(radius, min(rPlate, rArc)))
                        cy = max(topLimit + radius,
                                 min(cy, min(plateLimit - 0.579 * radius,
                                             arcLimit - 0.246 * radius)))
                    } else {
                        squareSideY = min(squareSideY, footerLineY - 17)
                        let topLimit: CGFloat = 34
                        let plateLimit = footerLineY - 4
                        radius = max(34, min(radius, (plateLimit - topLimit) / 1.579))
                        cy = max(topLimit + radius,
                                 min(cy, plateLimit - 0.579 * radius))
                    }
                } else {
                    let footerLineY = footerBottom - 65
                    let bandTop = 288 - 25 - strip.rowShift
                    let plateLimit = count > 0 ? bandTop - 6 : footerLineY - 4
                    let topLimit: CGFloat = 34
                    radius = max(34, min(radius, (plateLimit - topLimit) / 1.579))
                    cy = max(topLimit + radius,
                             min(cy, plateLimit - 0.579 * radius))
                }
            }
            drawDial(cx: mid, cy: cy, radius: radius)
            if square {
                let y: CGFloat = squareSideY
                let compactRow = strip != nil && H < 320
                if shows(0) {
                    let x: CGFloat = split ? 20 : mid - 64
                    let iconSide: CGFloat = compactRow ? 22 : 27
                    drawSymbol(iconName(0), in: CGRect(x: x, y: y - iconSide + 3, width: iconSide, height: iconSide), color: green)
                    let socX = x + (compactRow ? 29 : 35)
                    let valueMax: CGFloat = split ? (compactRow ? 52 : 44) : 62
                    let socSize: CGFloat = compactRow ? 30 : 35
                    let socFont = fittedFont(socText, size: socSize, weight: .heavy, maxWidth: valueMax)
                    let socWidth = measure(socText, font: socFont).width
                    drawText(socText, x: socX, baseline: y, size: socSize, weight: .heavy,
                             color: green, maxWidth: valueMax)
                    drawText("%", x: socX + socWidth + 2, baseline: y, size: compactRow ? 18 : 20,
                             weight: .bold, color: green)
                    drawChargeBar(x: x, y: y + (compactRow ? 5 : 7), width: 125, height: compactRow ? 5 : 6)
                }
                if shows(1) {
                    let x: CGFloat = split ? 190 : mid - 69
                    let labelSize: CGFloat = compactRow ? 12 : 13
                    let valueSize: CGFloat = compactRow ? 24 : 28
                    let unitSize: CGFloat = compactRow ? 14 : 15
                    let valueRight = x + 112
                    let unitX = x + 117
                    let valueMaxWidth: CGFloat = max(20, valueRight - x - 4)
                    let digitsWidth = min(valueMaxWidth, measure("999", font: font(size: valueSize, weight: .bold)).width)
                    let labelMax = max(22, valueMaxWidth - digitsWidth - 4)
                    let labelDrawn = drawText(CWL("预计续航"), x: x, baseline: y, size: labelSize,
                                              weight: .medium, color: dim, maxWidth: labelMax)
                    let valueMax = max(digitsWidth, valueRight - (x + labelDrawn.width + 5))
                    drawText(rangeText, x: valueRight, baseline: y + 2, size: valueSize, weight: .bold,
                             color: ink, anchor: .end, maxWidth: valueMax)
                    drawText("km", x: unitX, baseline: y + 1, size: unitSize, weight: .medium, color: dim,
                             maxWidth: max(16, W - px - unitX))
                }
            } else {
                let side = W * 0.15
                let cySide: CGFloat = count > 0 ? 154 : 202
                if shows(0) {
                    drawSymbol(iconName(0), in: CGRect(x: side - 38, y: cySide - 71, width: 24, height: 24),
                               color: green)
                    drawText(values.socIsLastKnown ? CWL("上次") : CWL("电量"), x: side - 6, baseline: cySide - 52, size: 20, weight: .medium, color: dim)
                    drawPercentCentered(value: socText, centerX: side, baseline: cySide + 33,
                                        valueSize: 63, unitSize: 30, color: green, maxWidth: side * 1.42)
                    drawChargeBar(x: side - 72, y: cySide + 52, width: 144, height: 9)
                }
                if shows(1) {
                    let x = W - side
                    drawSymbol(iconName(1), in: CGRect(x: x - 53, y: cySide - 71, width: 25, height: 25),
                               color: accent)
                    drawText(CWL("预计续航"), x: x - 23, baseline: cySide - 52, size: 20,
                             weight: .medium, color: dim, maxWidth: max(20, (W - px) - (x - 23)))
                    drawText(rangeText, x: x, baseline: cySide + 33, size: 58, weight: .bold,
                             color: ink, anchor: .middle, maxWidth: max(40, side * 1.5))
                    drawText("km", x: x, baseline: cySide + 78, size: 21, weight: .semibold,
                             color: dim, anchor: .middle)
                }
            }
            if count > 0 {
                let padding: CGFloat = square ? 8 : 18
                let area = W - 2 * padding
                let extra: CGFloat = (count > 1 && rows[0] == 2) ? (square ? 15 : 23) : 0
                let step = (area - extra) / CGFloat(count)
                let y: CGFloat = (square ? H - 87 : 288) - (strip?.rowShift ?? 0)
                let bandTop = y - (square ? 18 : 25)
                let bandHeight: CGFloat = square ? 64 : 92
                if scene != 2 {
                    ctx.setFillColor(paper.withAlphaComponent(0.63).cgColor)
                    ctx.fill(CGRect(x: 0, y: bandTop, width: W, height: bandHeight))
                }
                for (position, bit) in rows.enumerated() {
                    let x = padding + CGFloat(position) * step + (position > 0 ? extra : 0)
                    let center = x + (step + (position == 0 ? extra : 0)) / 2
                    if position > 0 {
                        ctx.setStrokeColor(ink.withAlphaComponent(0.2).cgColor)
                        ctx.setLineWidth(1)
                        ctx.move(to: CGPoint(x: x, y: y - 10))
                        ctx.addLine(to: CGPoint(x: x, y: y - 10 + (square ? 40 : 62)))
                        ctx.strokePath()
                    }
                    let labelSize: CGFloat = square ? 13 : 18
                    drawText(NiuDashFormatting.projectedMetricLabels[bit], x: center, baseline: y,
                             size: labelSize, weight: .medium, color: dim, anchor: .middle,
                             maxWidth: max(20, step - 6))
                    drawValueUnitCentered(value: valueTexts[bit], unit: NiuDashFormatting.metricUnits[bit],
                                          centerX: center, baseline: y + (square ? 26 : 41),
                                          valueSize: square ? 19 : 32, unitSize: square ? 11.5 : 17,
                                          valueColor: ink, unitColor: dim, maxWidth: max(24, step - 8))
                }
            }
            drawFooterAtBottom(W: W, H: H, px: px, small: small, standard: standard,
                               bottomInset: strip?.footerInset ?? 0)
            if let strip { drawWheelStrip(strip) }
            return
        }

        // 小屏非方形（如蓝牙 345×255）：左侧速度表，右侧电量/续航，下方横向诊断
        let strip = wheelStrip
        let count = rows.count
        let tight = small && count > 0
        let dialCX: CGFloat = hasLeft ? 86 : 172.5
        var dialCY: CGFloat = tight ? 120 : 146
        var dialRadius: CGFloat = tight ? 76 : (hasLeft ? 81 : 103)
        let smallRowShift: CGFloat = (strip != nil && tight)
            ? max(strip?.rowShift ?? 0, 278 - H) : 0
        if let strip {
            let footerLineY = H - strip.footerInset - 39
            let topLimit: CGFloat = 34
            if tight {
                let contentBottom = (181 - smallRowShift) - 16
                dialRadius = max(34, min(dialRadius, (contentBottom - topLimit) / 1.579))
                dialCY = max(topLimit + dialRadius,
                             min(dialCY, contentBottom - 0.579 * dialRadius))
            } else {
                let plateLimit = footerLineY - 2
                dialRadius = max(34, min(dialRadius, (plateLimit - topLimit) / 1.579))
                dialCY = max(topLimit + dialRadius,
                             min(dialCY, plateLimit - 0.579 * dialRadius))
            }
        }
        drawDial(cx: dialCX, cy: dialCY, radius: dialRadius)
        let left: CGFloat = 180
        let barWidth: CGFloat = 147
        let tightTire = strip != nil && tight
        if shows(0) {
            let baseY: CGFloat = shows(1) ? (tight ? 82 : 102) : (tight ? 109 : 130)
            let y: CGFloat = tightTire
                ? ((181 - smallRowShift - 16) - (shows(1) ? 44 : 24))
                : baseY
            drawSymbol(iconName(0), in: CGRect(x: left, y: y - 27, width: 29, height: 29), color: green)
            let socX = left + 37
            let socSize: CGFloat = 40
            let valueMax: CGFloat = 42
            let socFont = fittedFont(socText, size: socSize, weight: .heavy, maxWidth: valueMax)
            let socWidth = measure(socText, font: socFont).width
            drawText(socText, x: socX, baseline: y, size: socSize, weight: .heavy,
                     color: green, maxWidth: valueMax)
            drawText("%", x: socX + socWidth + 2, baseline: y - 1, size: 21, weight: .bold, color: green)
            drawChargeBar(x: left, y: y + 9, width: barWidth, height: 7)
        }
        if shows(1) {
            let baseY: CGFloat = shows(0) ? (tight ? 146 : 176) : (tight ? 112 : 142)
            var y = baseY
            if let strip {
                if tight {
                    y = (181 - smallRowShift) - 16
                } else {
                    y = min(y, H - strip.footerInset - 39 - 4)
                }
            }
            let valueRight = left + 114
            let valueMaxWidth = max(20, valueRight - left - 4)
            let digitsWidth = min(valueMaxWidth, measure("999", font: font(size: 27, weight: .bold)).width)
            let labelMax = max(22, valueMaxWidth - digitsWidth - 4)
            let labelDrawn = drawText(CWL("预计续航"), x: left, baseline: y - 3, size: 13,
                                      weight: .medium, color: dim, maxWidth: labelMax)
            let valueMax = max(digitsWidth, valueRight - (left + labelDrawn.width + 4))
            drawText(rangeText, x: valueRight, baseline: y, size: 27, weight: .bold,
                     color: ink, anchor: .end, maxWidth: valueMax)
            drawText("km", x: left + 119, baseline: y, size: 14, weight: .semibold, color: dim,
                     maxWidth: max(16, W - px - (left + 119)))
        }
        if count > 0 {
            let rowShift = smallRowShift
            let spread: [CGFloat]? = count == 4 ? [54, 142, 220, 297] : nil
            var centers: [CGFloat] = []
            for index in 0..<count {
                centers.append(spread.map { $0[index] } ?? (9 + (CGFloat(index) + 0.5) * 327 / CGFloat(count)))
            }
            for (position, bit) in rows.enumerated() {
                let x = centers[position]
                drawText(NiuDashFormatting.projectedMetricLabels[bit], x: x, baseline: 181 - rowShift, size: 12,
                         weight: .medium, color: dim, anchor: .middle, maxWidth: 76)
                var cellWidth: CGFloat = 327 / CGFloat(count) - 6
                if spread != nil {
                    if position == 0 { cellWidth = 78 }
                    else if position == 1 { cellWidth = 68 }
                    else { cellWidth = 68 }
                }
                drawValueUnitCentered(value: valueTexts[bit], unit: NiuDashFormatting.metricUnits[bit],
                                      centerX: x, baseline: 205 - rowShift, valueSize: 19, unitSize: 11.5,
                                      valueColor: ink, unitColor: dim, maxWidth: cellWidth)
                if position > 0 {
                    let dividerX: CGFloat
                    if let spread {
                        dividerX = [0, 101, 180, 260][position]
                    } else {
                        dividerX = x - 163.5 / CGFloat(count)
                    }
                    ctx.setStrokeColor(ink.withAlphaComponent(0.22).cgColor)
                    ctx.setLineWidth(1)
                    ctx.move(to: CGPoint(x: dividerX, y: 174 - rowShift))
                    ctx.addLine(to: CGPoint(x: dividerX, y: 205 - rowShift))
                    ctx.strokePath()
                }
            }
        }
        drawFooterAtBottom(W: W, H: H, px: px, small: true, standard: false,
                           bottomInset: strip?.footerInset ?? 0)
        if let strip { drawWheelStrip(strip) }
    }
}

// MARK: - 独立来源协调器

final class NiuIndependentCoordinator: NSObject, CLLocationManagerDelegate {
    enum OutputChannel: Equatable {
        case wifi
        case ble
        case preview
    }

    let producer: NiuIndependentSourceProducer
    private(set) var activeMode: NiuProjectionSourceMode = .carPlay
    private(set) var channel: OutputChannel = .preview
    private var generation = UUID()
    var onFrame: ((CVPixelBuffer) -> Void)?
    var onStatus: ((String) -> Void)?
    var onPreview: ((UIImage?, String) -> Void)?
    private(set) var latestPreviewImage: UIImage?
    var clock: () -> TimeInterval = { Date().timeIntervalSince1970 }

    override init() {
        producer = NiuIndependentSourceProducer()
        super.init()
        producer.onFrame = { [weak self] buffer in self?.handleFrame(buffer) }
        producer.onPreviewImage = { [weak self] image, status in self?.handlePreview(image, status) }
        producer.onStatus = { [weak self] status in self?.handleStatus(status) }
    }

    var isRunningIndependent: Bool { activeMode.isIndependent && producer.isRunning }
    var isCastingIndependent: Bool {
        isRunningIndependent && (channel == .wifi || channel == .ble)
    }
    var isPreviewOnly: Bool { isRunningIndependent && channel == .preview }
    var currentStatus: String { producer.statusText }

    func latestFrame() -> CVPixelBuffer? { producer.latestFrame() }

    func currentBLENavigationPrompt() -> NiuBLENavigationPrompt? {
        guard channel == .ble else { return nil }
        return producer.currentBLENavigationPrompt()
    }

    /// Local-only preview for the visible map/dashboard detail page. It never
    /// arranges transport, vehicle setup, TCP output, background location or audio.
    @discardableResult
    func startPreview(mode: NiuProjectionSourceMode, targetSize: CGSize, forBluetooth: Bool) -> Bool {
        guard NiuPreviewPolicy.supportsLocalPreview(mode) else { return false }
        if isCastingIndependent { return activeMode == mode }
        let target: NiuMapDestination = forBluetooth && mode == .liveMap ? .bluetoothPreview : .standard
        if isPreviewOnly, activeMode == mode {
            producer.setMapDestination(target)
            if producer.isPreviewSuspended { producer.resumePreview() }
            return true
        }
        stop()
        activeMode = mode
        channel = .preview
        generation = UUID()
        producer.setMapDestination(target)
        producer.start(mode: mode, targetSize: targetSize)
        producer.setProjectionBackgroundEnabled(false)
        return true
    }

    func stopPreviewIfActive() {
        guard isPreviewOnly else { return }
        stop()
    }

    @discardableResult
    func suspendPreviewForBackground() -> Bool {
        guard isPreviewOnly else { return false }
        producer.suspendPreview()
        return true
    }

    @discardableResult
    func resumePreviewForForeground() -> Bool {
        guard isPreviewOnly, producer.isPreviewSuspended else { return false }
        producer.resumePreview()
        return true
    }

    /// Detach WiFi/BLE output on stop/failure/disconnect. While the detail page
    /// stays visible, the same producer keeps running as local preview with its
    /// route/weather/tracker/navigation intact.
    @discardableResult
    func detachOutput(keepPreview: Bool) -> Bool {
        guard activeMode == .liveMap || activeMode == .rideDashboard, producer.isRunning else {
            stop()
            return false
        }
        guard keepPreview else { stop(); return false }
        if channel == .wifi || channel == .ble {
            let keepBluetoothMap = channel == .ble && activeMode == .liveMap
            channel = .preview
            generation = UUID()
            producer.setProjectionBackgroundEnabled(false)
            onFrame = nil
            producer.setMapDestination(keepBluetoothMap ? .bluetoothPreview : .standard)
        }
        return isPreviewOnly
    }

    /// 只启动来源并推送真实帧；不会自行开启 CarPlay 或 BLE 授权。
    @discardableResult
    func start(mode: NiuProjectionSourceMode, channel: OutputChannel, targetSize: CGSize,
               dashboardFPS: Int = 5) -> Bool {
        guard mode.isIndependent else {
            stop()
            return false
        }
        let fps = min(60, max(5, dashboardFPS))
        if channel != .preview, isPreviewOnly, activeMode == mode, producer.isRunning {
            // Promote the same live preview producer without losing route,
            // weather, tracker or navigation state.
            self.channel = channel
            generation = UUID()
            producer.setMapDestination(channel == .ble && mode == .liveMap ? .bluetoothOutput : .standard)
            producer.setDashboardFrameRate(fps)
            if producer.isPreviewSuspended { producer.resumePreview() }
            producer.updateTargetSize(targetSize)
            producer.setProjectionBackgroundEnabled(false)
            return true
        }
        stop()
        activeMode = mode
        self.channel = channel
        producer.setMapDestination(channel == .ble && mode == .liveMap ? .bluetoothOutput : .standard)
        let token = UUID()
        generation = token
        producer.start(mode: mode, targetSize: targetSize, dashboardFPS: fps)
        return true
    }

    func stop(reason: String? = nil) {
        generation = UUID()
        let wasIndependent = activeMode.isIndependent
        activeMode = .carPlay
        channel = .preview
        producer.setProjectionBackgroundEnabled(false)
        producer.stop()
        if let reason, wasIndependent {
            handleStatus(reason)
            handlePreview(nil, reason)
        } else if wasIndependent {
            handleStatus(CWL("独立投屏已停止"))
            handlePreview(nil, CWL("独立投屏已停止"))
        }
    }

    /// BLE 画面请求由控制器按需调用；只在独立来源运行且帧仍新鲜时返回真实帧。
    func freshFrameForBLE(maxAge: TimeInterval = 3.0) -> CVPixelBuffer? {
        guard isRunningIndependent, producer.hasFreshFrame(now: clock(), maxAge: maxAge) else { return nil }
        return producer.latestFrame()
    }

    private func handleFrame(_ buffer: CVPixelBuffer) {
        let token = generation
        guard activeMode.isIndependent, producer.isRunning,
              channel == .wifi || channel == .ble else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.generation == token, self.activeMode.isIndependent else { return }
            self.onFrame?(buffer)
        }
    }

    private func handlePreview(_ image: UIImage?, _ status: String) {
        let token = generation
        latestPreviewImage = image
        DispatchQueue.main.async { [weak self] in
            // Old-session callbacks must not overwrite a stopped/new session's preview.
            guard let self, self.generation == token else { return }
            self.onPreview?(image, status)
        }
    }

    private func handleStatus(_ status: String) {
        let token = generation
        DispatchQueue.main.async { [weak self] in
            // Include stop()/stop(reason:) messages: they capture the new token.
            guard let self, self.generation == token else { return }
            self.onStatus?(status)
        }
    }
}

// MARK: - 来源帧生产者（定位、地图、仪表）

private struct NiuNavigationHUDModel: Equatable {
    let speedText: String
    let symbolName: String
    let distanceText: String?
    let instructionText: String
    let isWarning: Bool
    let progressFraction: Double
    let pillText: String
    let isDark: Bool
    let etaArrivalText: String?
    let etaMinutesText: String?
    let etaDistanceText: String?
    let weatherSymbolName: String?
    let weatherTemperature: String?
}

private struct NiuNavigationModelSignature: Equatable {
    let latitude: Double
    let longitude: Double
    let fixTimestamp: TimeInterval
    let displaySpeed: String
    let hasFix: Bool
    let signalLost: Bool
    let minute: Int
    let isDark: Bool
    let routeRevision: Int
    let replanMessage: String?
    let offRouteLimit: Double
    let weatherSymbolName: String?
    let weatherTemperature: String?
    let etaMinutes: Int?
    let etaDeadline: TimeInterval?
    let etaRemainingMeters: Double?
}

private func niuLocalizedWeatherCondition(_ condition: String) -> String {
    let trimmed = condition.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return "" }
    let localized = CWL(trimmed)
    return localized == trimmed ? trimmed : localized
}

private func niuWeatherSymbolName(for condition: String) -> String {
    let text = condition.lowercased()
    if text.contains("雷") || text.contains("thunder") || text.contains("storm") { return "cloud.bolt.rain.fill" }
    if text.contains("雨") || text.contains("rain") || text.contains("shower") || text.contains("drizzle") { return "cloud.rain.fill" }
    if text.contains("雪") || text.contains("snow") || text.contains("sleet") { return "cloud.snow.fill" }
    if text.contains("雾") || text.contains("霾") || text.contains("fog") || text.contains("haze") ||
        text.contains("沙") || text.contains("尘") || text.contains("dust") { return "cloud.fog.fill" }
    if text.contains("风") || text.contains("wind") { return "wind" }
    if text.contains("云") || text.contains("阴") || text.contains("cloud") || text.contains("overcast") {
        return "cloud.fill"
    }
    if text.contains("晴") || text.contains("sun") || text.contains("clear") { return "sun.max.fill" }
    return "thermometer"
}

private func niuWeatherTemperatureText(_ raw: String) -> String? {
    let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !value.isEmpty else { return nil }
    if value.contains("°") || value.contains("℃") || value.uppercased().hasSuffix("C") { return value }
    return "\(value)°C"
}

private struct NiuNavigationProgressKey: Equatable {
    let latitude: Double
    let longitude: Double
    let routeRevision: Int
}

private struct NiuAmapBasemap {
    let image: UIImage
    let zoom: Int
    let originWorldX: Double
    let originWorldY: Double
    let width: Double
    let height: Double
    let scaleX: Double
    let scaleY: Double
    let following: Bool
}

private struct NiuAmapBasemapRequestPlan {
    let following: Bool
    let zoom: Int
    let centerGcj02: NiuGeoPoint
    let requestWidth: Int
    let requestHeight: Int
    let originWorldX: Double
    let originWorldY: Double
    let scaleX: Double
    let scaleY: Double
}

struct NiuIndependentRouteSummary: Equatable {
    let destinationName: String?
    let remainingKm: String
    let remainingMinutes: String
    let arrivalTime: String
    let warning: String?
}

struct NiuRouteOptionCard: Equatable {
    let index: Int
    let title: String
    let durationText: String
    let distanceText: String
    let arrivalText: String
    let viaText: String
    let badgeText: String?
    let notes: String?
    let isSelected: Bool
}

private struct NiuWeatherRequestSlot {
    var report: NiuOpenMeteoWeather?
    var fetchedAt: TimeInterval = -.infinity
    var fetchedLatitude: Double = .nan
    var fetchedLongitude: Double = .nan
    var nextAttemptAt: TimeInterval = 0
    var failures = 0
    var inFlight = false
    var generation = 0
    var task: URLSessionDataTask?
    var status: String?
}

private struct NiuOpenMeteoClientError: Error {
    let message: String
}

@MainActor
final class UltraWeather {
    private let client = NiuOpenMeteoHTTPClient()
    private var task: URLSessionDataTask?
    private var last: (NiuWeatherFix, TimeInterval, NiuOpenMeteoWeather)?
    private var retry: TimeInterval = 0
    private var failures = 0
    private var generation = 0

    func stop() {
        generation &+= 1
        task?.cancel()
        task = nil
        last = nil
        failures = 0
        retry = 0
    }

    func read(_ fix: NiuWeatherFix?, enabled: Bool) -> NiuOpenMeteoWeather? {
        guard enabled, NiuDashWeatherSettings.isEnabled() else {
            if task != nil || last != nil { stop() }
            return nil
        }
        let now = ProcessInfo.processInfo.systemUptime
        guard let fix else {
            // No new weather requests in the background. Keep only a fresh report.
            guard let last, now - last.1 < NiuOpenMeteoWeather.refreshInterval else { return nil }
            return last.2
        }
        if let last, !NiuOpenMeteoWeather.shouldRefresh(haveReport: true, fetchedAt: last.1,
            fetchedLatitude: last.0.latitude, fetchedLongitude: last.0.longitude, fix: fix, now: now) {
            return last.2
        }
        guard task == nil, now >= retry,
              let url = NiuOpenMeteoWeather.url(latitude: fix.latitude, longitude: fix.longitude) else { return nil }
        let token = generation
        task = client.fetch(url) { [weak self] result in
            guard let self, token == self.generation else { return }
            self.task = nil
            let clock = ProcessInfo.processInfo.systemUptime
            if case .success(let data) = result, let report = try? NiuOpenMeteoWeather.parse(data: data) {
                self.last = (fix, clock, report)
                self.failures = 0
                self.retry = 0
            } else {
                self.failures += 1
                self.retry = clock + NiuOpenMeteoWeather.failureBackoff(consecutiveFailures: self.failures)
            }
        }
        return nil
    }
}

private final class NiuOpenMeteoHTTPClient: NSObject, URLSessionDataDelegate {
    func fetch(_ url: URL, timeout: TimeInterval = 8,
               maximumBytes: Int = NiuOpenMeteoWeather.maximumResponseBytes,
               completion: @escaping (Result<Data, NiuOpenMeteoClientError>) -> Void) -> URLSessionDataTask? {
        guard url.scheme?.lowercased() == "https",
              url.host?.lowercased() == NiuOpenMeteoWeather.host,
              (url.port == nil || url.port == 443) else {
            completion(.failure(NiuOpenMeteoClientError(message: CWL("Open-Meteo 地址无效"))))
            return nil
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout + 3
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: .main)
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let task = session.dataTask(with: request) { data, response, error in
            session.finishTasksAndInvalidate()
            DispatchQueue.main.async {
                if let error {
                    let message: String
                    if (error as NSError).code == NSURLErrorCancelled {
                        message = CWL("Open-Meteo 请求已取消")
                    } else if (error as NSError).code == NSURLErrorTimedOut {
                        message = CWL("Open-Meteo 请求超时，请检查网络后重试")
                    } else {
                        message = CWL("Open-Meteo 天气请求失败，请检查网络后重试")
                    }
                    completion(.failure(NiuOpenMeteoClientError(message: message)))
                    return
                }
                guard let http = response as? HTTPURLResponse else {
                    completion(.failure(NiuOpenMeteoClientError(message: CWL("Open-Meteo 未返回 HTTP 响应"))))
                    return
                }
                if (300..<400).contains(http.statusCode) {
                    completion(.failure(NiuOpenMeteoClientError(message: CWL("Open-Meteo 返回重定向，已拒绝"))))
                    return
                }
                guard (200..<300).contains(http.statusCode) else {
                    completion(.failure(NiuOpenMeteoClientError(message: CWL("Open-Meteo 天气服务暂不可用（HTTP {1}）", [String(describing: (http.statusCode))]))))
                    return
                }
                guard let data, !data.isEmpty, data.count <= maximumBytes else {
                    completion(.failure(NiuOpenMeteoClientError(message: CWL("Open-Meteo 天气响应无效"))))
                    return
                }
                completion(.success(data))
            }
        }
        task.resume()
        return task
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

private final class NiuAmapHTTPClient: NSObject, URLSessionDataDelegate {
    private var session: URLSession?

    override init() {
        super.init()
    }

    func fetch(_ url: URL, timeout: TimeInterval = 12,
               maximumBytes: Int = NiuAmapWeb.maximumResponseBytes,
               completion: @escaping (Result<Data, NiuAmapWebError>) -> Void) -> URLSessionDataTask {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout + 3
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        let activeSession = URLSession(configuration: configuration, delegate: self, delegateQueue: .main)
        session = activeSession
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = timeout
        let task = activeSession.dataTask(with: request) { data, response, error in
            activeSession.finishTasksAndInvalidate()
            DispatchQueue.main.async {
                _ = activeSession
                if let error, (error as NSError).code == NSURLErrorCancelled {
                    completion(.failure(.requestFailed))
                    return
                }
                guard error == nil,
                      let http = response as? HTTPURLResponse,
                      (200..<300).contains(http.statusCode),
                      let data, !data.isEmpty, data.count <= maximumBytes else {
                    completion(.failure(.requestFailed))
                    return
                }
                completion(.success(data))
            }
        }
        task.resume()
        return task
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// Cancellable handle for a queued/in-flight AMap routing request.
private final class NiuAmapRouteRequest {
    private var work: DispatchWorkItem?
    private var task: URLSessionDataTask?
    private var cancelled = false

    var isCancelled: Bool { cancelled }

    func attach(work: DispatchWorkItem) {
        self.work = work
        if cancelled {
            work.cancel()
            self.work = nil
        }
    }

    func attach(task: URLSessionDataTask) {
        self.task = task
        if cancelled {
            task.cancel()
            self.task = nil
        }
    }

    func cancel() {
        cancelled = true
        work?.cancel()
        work = nil
        task?.cancel()
        task = nil
    }
}

/// Serializes AMap v5 routing requests so the shared Web Service key never
/// exceeds its 1 request/second concurrency quota, and retries only an explicit
/// QPS rejection after a short backoff. Main-thread confined.
private final class NiuAmapRouteScheduler {
    private let client: NiuAmapHTTPClient
    private var limiter = NiuAmapRouteRateLimiter()

    init(client: NiuAmapHTTPClient) {
        self.client = client
    }

    func fetch(_ url: URL, timeout: TimeInterval = 12,
               maximumBytes: Int = NiuAmapWeb.maximumResponseBytes,
               retriesLeft: Int = NiuAmapWeb.routeQPSMaximumRetries,
               completion: @escaping (Result<Data, NiuAmapWebError>) -> Void) -> NiuAmapRouteRequest {
        let handle = NiuAmapRouteRequest()
        schedule(handle, url: url, timeout: timeout, maximumBytes: maximumBytes,
                 retriesLeft: retriesLeft, completion: completion)
        return handle
    }

    private func schedule(_ handle: NiuAmapRouteRequest, url: URL, timeout: TimeInterval,
                          maximumBytes: Int, retriesLeft: Int,
                          completion: @escaping (Result<Data, NiuAmapWebError>) -> Void) {
        let now = Date().timeIntervalSinceReferenceDate
        let delay = limiter.delayBeforeStart(now: now)
        let work = DispatchWorkItem { [weak self, weak handle] in
            guard let self, let handle, !handle.isCancelled else { return }
            let task = self.client.fetch(url, timeout: timeout, maximumBytes: maximumBytes) { [weak self, weak handle] result in
                guard let self, let handle else { return }
                if handle.isCancelled { return }
                if retriesLeft > 0, case .success(let data) = result,
                   NiuAmapWeb.isQpsRateLimitResponse(data) {
                    self.limiter.deferNextStart(until: Date().timeIntervalSinceReferenceDate + NiuAmapWeb.routeQPSRetryDelaySeconds)
                    self.schedule(handle, url: url, timeout: timeout, maximumBytes: maximumBytes,
                                  retriesLeft: retriesLeft - 1, completion: completion)
                    return
                }
                completion(result)
            }
            handle.attach(task: task)
        }
        handle.attach(work: work)
        if delay > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }
}

private struct NiuOSMDayNightTile {
    let day: CGImage
    var night: CGImage?
}

private struct NiuOSMTileFetchFailure: Error {
    enum Kind: Equatable {
        case cancelled
        case timeout
        case throttled
        case forbidden
        case notFound
        case http
        case invalidData
        case network
    }

    let kind: Kind
    let statusCode: Int?
    let retryAfterHeader: String?

    var diagnosticMessage: String {
        switch kind {
        case .cancelled: return CWL("底图请求已取消")
        case .timeout: return CWL("底图请求超时")
        case .throttled: return CWL("底图服务限流（HTTP 429）")
        case .forbidden: return CWL("底图服务拒绝请求（HTTP 403）")
        case .notFound: return CWL("底图版本已更新（HTTP 404）")
        case .http:
            if let statusCode { return CWL("底图服务返回异常（HTTP {1}）", [String(describing: statusCode)]) }
            return CWL("底图服务返回异常")
        case .invalidData: return CWL("底图响应或解码无效")
        case .network: return CWL("底图网络请求失败")
        }
    }
}

private enum NiuOSMTileFetchResult {
    case success(CGImage)
    case failure(NiuOSMTileFetchFailure)
}

/// Cancellable handle for one vector tile request. Cache-hit decodes carry no
/// network task; the cancellation flag and caller generation guard late callbacks.
private final class NiuOSMTileRequest {
    private let lock = NSLock()
    private var task: URLSessionDataTask?
    private var cancelled = false

    init(_ task: URLSessionDataTask? = nil) {
        self.task = task
    }

    func attach(_ task: URLSessionDataTask) {
        lock.lock()
        if cancelled {
            lock.unlock()
            task.cancel()
            return
        }
        self.task = task
        lock.unlock()
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let task = self.task
        self.task = nil
        lock.unlock()
        task?.cancel()
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }
}

/// OpenFreeMap vector tile HTTP client. A single dynamic TileJSON catalog is
/// fetched once and reused; only bounded parent PBF data is cached in memory and
/// all NiuOpenFreeMap.render work runs serially off the main thread. A private
/// protocol-aware URLCache keeps validators and expiry without logging URLs.
private final class NiuOSMTileHTTPClient: NSObject, URLSessionDataDelegate {
    private let decodeQueue = DispatchQueue(label: "CarWithin.niu.openfreemap.decode", qos: .utility)
    private let userAgent: String
    private let allowedHost: String?
    private let maximumCatalogBytes = 524_288
    private let maximumTileBytes = 4_000_000
    private let maximumParentTiles = NiuOSMTilePolicy.maximumCachedParentTiles
    private let maximumParentBytes = 8_000_000
    private var session: URLSession? = nil
    private var catalogTemplate: String?
    private var catalogNeedsReload = false
    private var parentTiles: [NiuOSMTileCoordinate: Data] = [:]
    private var parentOrder: [NiuOSMTileCoordinate] = []
    private var parentBytes = 0
    private var cacheGeneration = 0
    private var catalogGeneration = 0

    override init() {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        userAgent = NiuOSMTilePolicy.userAgent(version: version)
        allowedHost = NiuOpenFreeMap.catalogURL.host?.lowercased()
        super.init()
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = URLCache(memoryCapacity: 8 * 1024 * 1024,
                                          diskCapacity: 64 * 1024 * 1024,
                                          diskPath: "CarWithin-OpenFreeMap-Tiles")
        configuration.requestCachePolicy = .useProtocolCachePolicy
        configuration.timeoutIntervalForRequest = NiuOSMTilePolicy.requestTimeoutSeconds
        configuration.timeoutIntervalForResource = NiuOSMTilePolicy.requestTimeoutSeconds + 4
        configuration.httpMaximumConnectionsPerHost = NiuOSMTilePolicy.maximumConcurrentRequests
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }

    deinit {
        session?.invalidateAndCancel()
    }

    func invalidate() {
        session?.invalidateAndCancel()
        session = nil
        catalogGeneration += 1
        catalogTemplate = nil
        catalogNeedsReload = false
        clearTileCache()
    }

    func invalidateCatalog() {
        catalogGeneration += 1
        catalogTemplate = nil
        catalogNeedsReload = true
    }

    func clearTileCache() {
        cacheGeneration += 1
        parentTiles.removeAll()
        parentOrder.removeAll()
        parentBytes = 0
    }

    func loadCatalog(timeout: TimeInterval = NiuOSMTilePolicy.requestTimeoutSeconds,
                     completion: @escaping (Result<String, NiuOSMTileFetchFailure>) -> Void) -> NiuOSMTileRequest? {
        if let template = catalogTemplate {
            DispatchQueue.main.async { completion(.success(template)) }
            return NiuOSMTileRequest()
        }
        guard let session, let url = validatedURL(NiuOpenFreeMap.catalogURL) else {
            DispatchQueue.main.async {
                completion(.failure(NiuOSMTileFetchFailure(kind: .invalidData, statusCode: nil, retryAfterHeader: nil)))
            }
            return NiuOSMTileRequest()
        }
        let requestCatalogGeneration = catalogGeneration
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = timeout
        request.cachePolicy = catalogNeedsReload ? .reloadIgnoringLocalCacheData : .useProtocolCachePolicy
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let task = session.dataTask(with: request) { [weak self] data, response, error in
            guard let self else { return }
            let finish: (Result<String, NiuOSMTileFetchFailure>) -> Void = { result in
                DispatchQueue.main.async { completion(result) }
            }
            if let error {
                finish(.failure(Self.mapTransportError(error)))
                return
            }
            guard let http = response as? HTTPURLResponse else {
                finish(.failure(NiuOSMTileFetchFailure(kind: .invalidData, statusCode: nil, retryAfterHeader: nil)))
                return
            }
            let retryAfter = http.value(forHTTPHeaderField: "Retry-After")
            if http.statusCode == 429 {
                finish(.failure(NiuOSMTileFetchFailure(kind: .throttled, statusCode: 429, retryAfterHeader: retryAfter)))
                return
            }
            if http.statusCode == 403 {
                finish(.failure(NiuOSMTileFetchFailure(kind: .forbidden, statusCode: 403, retryAfterHeader: retryAfter)))
                return
            }
            guard (200..<300).contains(http.statusCode) else {
                finish(.failure(NiuOSMTileFetchFailure(kind: .http, statusCode: http.statusCode, retryAfterHeader: retryAfter)))
                return
            }
            guard let data, !data.isEmpty, data.count <= self.maximumCatalogBytes,
                  !Self.isImagePayload(data, response: http),
                  Self.looksLikeJSON(data) else {
                finish(.failure(NiuOSMTileFetchFailure(kind: .invalidData, statusCode: http.statusCode, retryAfterHeader: nil)))
                return
            }
            self.decodeQueue.async {
                guard let template = NiuOpenFreeMap.template(from: data) else {
                    finish(.failure(NiuOSMTileFetchFailure(kind: .invalidData, statusCode: http.statusCode, retryAfterHeader: nil)))
                    return
                }
                DispatchQueue.main.async {
                    guard self.catalogGeneration == requestCatalogGeneration else {
                        completion(.failure(NiuOSMTileFetchFailure(kind: .cancelled, statusCode: nil, retryAfterHeader: nil)))
                        return
                    }
                    self.catalogTemplate = template
                    self.catalogNeedsReload = false
                    completion(.success(template))
                }
            }
        }
        task.resume()
        return NiuOSMTileRequest(task)
    }

    func fetch(_ tile: NiuOSMTileCoordinate, template: String,
               timeout: TimeInterval = NiuOSMTilePolicy.requestTimeoutSeconds,
               completion: @escaping (NiuOSMTileFetchResult) -> Void) -> NiuOSMTileRequest? {
        guard let session, let url = NiuOpenFreeMap.tileURL(template: template, tile: tile),
              validatedURL(url) != nil else {
            DispatchQueue.main.async {
                completion(.failure(NiuOSMTileFetchFailure(kind: .invalidData, statusCode: nil, retryAfterHeader: nil)))
            }
            return NiuOSMTileRequest()
        }
        let requestHandle = NiuOSMTileRequest()
        let source = NiuOpenFreeMap.sourceTile(for: tile)
        let requestCacheGeneration = cacheGeneration
        if let data = cachedParentData(for: source) {
            decodeQueue.async {
                guard !requestHandle.isCancelled else {
                    DispatchQueue.main.async {
                        completion(.failure(NiuOSMTileFetchFailure(kind: .cancelled, statusCode: nil, retryAfterHeader: nil)))
                    }
                    return
                }
                guard let image = NiuOpenFreeMap.render(data, tile: tile),
                      image.width == Int(NiuOSMTilePolicy.tileSize),
                      image.height == Int(NiuOSMTilePolicy.tileSize) else {
                    DispatchQueue.main.async {
                        completion(.failure(NiuOSMTileFetchFailure(kind: .invalidData, statusCode: nil, retryAfterHeader: nil)))
                    }
                    return
                }
                DispatchQueue.main.async {
                    guard !requestHandle.isCancelled, self.cacheGeneration == requestCacheGeneration else {
                        completion(.failure(NiuOSMTileFetchFailure(kind: .cancelled, statusCode: nil, retryAfterHeader: nil)))
                        return
                    }
                    completion(.success(image))
                }
            }
            return requestHandle
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = timeout
        request.cachePolicy = .useProtocolCachePolicy
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/x-protobuf,application/octet-stream;q=0.9,*/*;q=0.5",
                         forHTTPHeaderField: "Accept")
        let task = session.dataTask(with: request) { [weak self, weak requestHandle] data, response, error in
            guard let self, let requestHandle else { return }
            let finish: (NiuOSMTileFetchResult) -> Void = { result in
                DispatchQueue.main.async { completion(result) }
            }
            if let error {
                finish(.failure(Self.mapTransportError(error)))
                return
            }
            guard let http = response as? HTTPURLResponse else {
                finish(.failure(NiuOSMTileFetchFailure(kind: .invalidData, statusCode: nil, retryAfterHeader: nil)))
                return
            }
            let retryAfter = http.value(forHTTPHeaderField: "Retry-After")
            if http.statusCode == 429 {
                finish(.failure(NiuOSMTileFetchFailure(kind: .throttled, statusCode: 429, retryAfterHeader: retryAfter)))
                return
            }
            if http.statusCode == 403 {
                finish(.failure(NiuOSMTileFetchFailure(kind: .forbidden, statusCode: 403, retryAfterHeader: retryAfter)))
                return
            }
            if http.statusCode == 404 {
                finish(.failure(NiuOSMTileFetchFailure(kind: .notFound, statusCode: 404, retryAfterHeader: retryAfter)))
                return
            }
            guard (200..<300).contains(http.statusCode) else {
                finish(.failure(NiuOSMTileFetchFailure(kind: .http, statusCode: http.statusCode, retryAfterHeader: retryAfter)))
                return
            }
            guard let data, !data.isEmpty, data.count <= self.maximumTileBytes,
                  !Self.isImagePayload(data, response: http),
                  !Self.looksLikeJSON(data) else {
                finish(.failure(NiuOSMTileFetchFailure(kind: .invalidData, statusCode: http.statusCode, retryAfterHeader: nil)))
                return
            }
            self.decodeQueue.async {
                guard !requestHandle.isCancelled else {
                    finish(.failure(NiuOSMTileFetchFailure(kind: .cancelled, statusCode: nil, retryAfterHeader: nil)))
                    return
                }
                guard let image = NiuOpenFreeMap.render(data, tile: tile),
                      image.width == Int(NiuOSMTilePolicy.tileSize),
                      image.height == Int(NiuOSMTilePolicy.tileSize) else {
                    finish(.failure(NiuOSMTileFetchFailure(kind: .invalidData, statusCode: http.statusCode, retryAfterHeader: nil)))
                    return
                }
                DispatchQueue.main.async {
                    guard !requestHandle.isCancelled, self.cacheGeneration == requestCacheGeneration else {
                        completion(.failure(NiuOSMTileFetchFailure(kind: .cancelled, statusCode: nil, retryAfterHeader: nil)))
                        return
                    }
                    self.storeParentTile(data, for: source, generation: requestCacheGeneration, request: requestHandle)
                    completion(.success(image))
                }
            }
        }
        requestHandle.attach(task)
        task.resume()
        return requestHandle
    }

    private func validatedURL(_ url: URL) -> URL? {
        guard let allowedHost,
              url.scheme?.lowercased() == "https",
              url.host?.lowercased() == allowedHost,
              url.port == nil || url.port == 443,
              url.user == nil, url.password == nil else { return nil }
        return url
    }

    private func cachedParentData(for source: NiuOSMTileCoordinate) -> Data? {
        guard let data = parentTiles[source] else { return nil }
        touchParentOrder(source)
        return data
    }

    /// Read-only check used for viewport-first lookahead prefetch deduplication.
    func hasCachedParent(for tile: NiuOSMTileCoordinate) -> Bool {
        parentTiles[NiuOpenFreeMap.sourceTile(for: tile)] != nil
    }

    private func touchParentOrder(_ source: NiuOSMTileCoordinate) {
        if let index = parentOrder.firstIndex(of: source) {
            parentOrder.remove(at: index)
        }
        parentOrder.append(source)
    }

    private func storeParentTile(_ data: Data, for source: NiuOSMTileCoordinate,
                                 generation: Int, request: NiuOSMTileRequest) {
        guard generation == cacheGeneration, !request.isCancelled,
              data.count <= maximumParentBytes else { return }
        if let existing = parentTiles[source] {
            parentBytes -= existing.count
        }
        parentTiles[source] = data
        parentBytes += data.count
        touchParentOrder(source)
        while parentOrder.count > maximumParentTiles || parentBytes > maximumParentBytes {
            guard let evicted = parentOrder.first else { break }
            parentOrder.removeFirst()
            if let removed = parentTiles.removeValue(forKey: evicted) {
                parentBytes -= removed.count
            }
        }
        parentBytes = max(0, parentBytes)
    }

    private static func mapTransportError(_ error: Error) -> NiuOSMTileFetchFailure {
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain, ns.code == NSURLErrorCancelled {
            return NiuOSMTileFetchFailure(kind: .cancelled, statusCode: nil, retryAfterHeader: nil)
        }
        if ns.domain == NSURLErrorDomain, ns.code == NSURLErrorTimedOut {
            return NiuOSMTileFetchFailure(kind: .timeout, statusCode: nil, retryAfterHeader: nil)
        }
        return NiuOSMTileFetchFailure(kind: .network, statusCode: nil, retryAfterHeader: nil)
    }

    private static func looksLikeJSON(_ data: Data) -> Bool {
        for byte in data.prefix(64) {
            if byte == 0x20 || byte == 0x0A || byte == 0x0D || byte == 0x09 { continue }
            return byte == 0x7B || byte == 0x5B
        }
        return false
    }

    private static func isPNG(_ data: Data) -> Bool {
        let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        return data.count >= signature.count && Array(data.prefix(signature.count)) == signature
    }

    private static func isImagePayload(_ data: Data, response: HTTPURLResponse) -> Bool {
        let contentType = (response.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        if contentType.hasPrefix("image/") { return true }
        if isPNG(data) { return true }
        let jpeg: [UInt8] = [0xFF, 0xD8, 0xFF]
        return data.count >= jpeg.count && Array(data.prefix(jpeg.count)) == jpeg
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        guard let url = request.url, validatedURL(url) != nil else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}

final class NiuIndependentSourceProducer: NSObject, CLLocationManagerDelegate {
    private let lock = NSLock()
    private let renderQueue = DispatchQueue(label: "CarWithin.niu.independent.render", qos: .userInitiated)
    private lazy var foregroundCIContext = CIContext(options: [.cacheIntermediates: false])
    private lazy var backgroundCIContext = CIContext(options: [.useSoftwareRenderer: true,
                                                             .cacheIntermediates: false])
    private var latestBuffer: CVPixelBuffer?
    private var latestBufferAt: TimeInterval = 0
    private var generation = UUID()
    private var mode: NiuProjectionSourceMode = .carPlay
    private var targetSize = CGSize(width: 345, height: 255)
    // Paint the full map, but keep navigation cards and the rider above the translucent Ultra strip.
    var ultraVisibleMapFraction: CGFloat = 1 {
        didSet {
            if oldValue != ultraVisibleMapFraction { pendingExplicitMapRefresh = true }
        }
    }
    private func mapHUDSize(_ size: CGSize, visibleFraction: CGFloat? = nil) -> CGSize {
        CGSize(width: size.width, height: size.height * (visibleFraction ?? ultraVisibleMapFraction))
    }
    private var mapAnchorHeight: Double {
        Double(alignWithInstrumentDot ? targetSize.height : mapHUDSize(targetSize).height)
    }
    private var dashboardFPS = 5
    private var running = false

    private let locationManager = CLLocationManager()
    private let rideTracker = NiuRideTracker()
    private var latestLocation: CLLocation?
    private var lastSpeedFixTimestamp: TimeInterval = 0
    // In-memory only. Do not feed a cached point into route planning, voice, ETA, or mileage.
    private var lastMapLocation: CLLocation?
    private var showingLastMapPosition = false
    private var mapDisplayLocation: CLLocation? {
        guard locationAuthorized else { return nil }
        if let latestLocation, NiuMapLocationPolicy.usable(
            age: clock() - latestLocation.timestamp.timeIntervalSince1970,
            accuracy: latestLocation.horizontalAccuracy, cached: true) { return latestLocation }
        guard let cached = lastMapLocation, NiuMapLocationPolicy.usable(
            age: clock() - cached.timestamp.timeIntervalSince1970,
            accuracy: cached.horizontalAccuracy, cached: true) else { return nil }
        return cached
    }

    private func prepareMapLocation() {
        locationManager.distanceFilter = (mode == .liveMap || mode == .rideDashboard) ? kCLDistanceFilterNone : 2
        guard mode == .liveMap, mapDisplayLocation == nil, let cached = locationManager.location,
              CLLocationCoordinate2DIsValid(cached.coordinate),
              NiuMapLocationPolicy.usable(age: clock() - cached.timestamp.timeIntervalSince1970,
                                          accuracy: cached.horizontalAccuracy, cached: true) else { return }
        lastMapLocation = cached
    }
    var mapLocationDenied: Bool {
        let status = locationManager.authorizationStatus
        return status == .denied || status == .restricted
    }
    private var locationAuthorized = false
    private var mapTimer: DispatchSourceTimer?
    private var dashboardTimer: DispatchSourceTimer?
    private var dashboardRefreshScheduled = false
    private var lastDashValues: NiuDashValues?
    private var lastSnapshotLocation: CLLocation?
    private var lastSnapshotWasRoute = false
    private var lastSnapshotBuffer: CVPixelBuffer?
    var onAmapMapDiagnostic: ((String) -> Void)?
    var onOsmMapDiagnostic: ((String) -> Void)?
    private var appInBackground = false
    private var pendingExplicitMapRefresh = false
    private var routeOptions: [NiuRouteOption] = []
    private var selectedRouteIndex = 0
    private var routeNavigationGeometry: NiuRouteGeometry?
    private var routeGeometryRevision = 0
    private var destinationCanonicalWGS84: NiuGeoPoint?
    private var destinationCanonicalAppleNative: NiuGeoPoint?
    private var destinationCanonicalIsAppleShifted: Bool?
    private var destinationPreservesLegacyRecentMarker = false
    private var routeServiceProvider = NiuRouteProviderSettings.provider()
    private var authorizedMotorPlate: String?
    var hasAuthorizedMotorPlate: Bool { authorizedMotorPlate != nil }

    func authorizeMotorPlate(_ raw: String?, consent: Bool) {
        let next = NiuAmapWeb.motorPlate(raw, mode: amapVehicleMode,
            consent: consent && routeServiceProvider == .amap && amapConsent)
        guard next != authorizedMotorPlate else { return }
        authorizedMotorPlate = next
        routingConfigGeneration += 1
        if destination != nil || routeInFlight {
            clearDestination()
            publishStatus(CWL("号牌授权已更改，请重新选择目的地。"))
        } else {
            _ = cancelDestinationRequests()
        }
    }

    private var amapVehicleMode = NiuRouteProviderSettings.amapVehicle()
    private var amapConsent = NiuRouteProviderSettings.amapConsent()
    private var mapWeatherEnabled = NiuRouteProviderSettings.mapWeatherEnabled()
    private var basemapCachePreloadEnabled = NiuMapBasemapCacheSettings.isEnabled()
    private var streetBasemap: NiuStreetBasemap = .openFreeMap
    private let osmTileClient = NiuOSMTileHTTPClient()
    private var osmRequestsGeneration = 0
    private var osmCatalogTemplate: String?
    private var osmCatalogTask: NiuOSMTileRequest?
    private var osmTileTasks: [NiuOSMTileCoordinate: NiuOSMTileRequest] = [:]
    private var osmTileFailures: [NiuOSMTileCoordinate: TimeInterval] = [:]
    private var osmLookaheadTiles: [NiuOSMTileCoordinate] = []
    private var osmPrefetchTask: NiuOSMTileRequest?
    private var osmPrefetchSource: NiuOSMTileCoordinate?
    private var osmPrefetchGeneration = 0
    private var osmPrefetchFailures: [NiuOSMTileCoordinate: TimeInterval] = [:]
    private var osmPrefetchConsecutiveFailures = 0
    private var osmPrefetchBackoff: TimeInterval = 0
    private var osmPrefetchBlockedUntil: TimeInterval = 0
    private var osmDecodedTiles: [NiuOSMTileCoordinate: NiuOSMDayNightTile] = [:]
    private var osmDecodedLRU: [NiuOSMTileCoordinate] = []
    private var osmCurrentPlan: NiuOSMViewportPlan?
    private var osmPlannedTiles: [NiuOSMTileCoordinate] = []
    private var osmDisplayPhase: NiuOSMBasemapDisplayPhase = .inactive
    private var osmLastPlannedTileCount = 0
    private var osmLastDisplayedTileCount = 0
    private var osmCacheHits = 0
    private var osmCacheMisses = 0
    private var osmFailures = 0
    private var osmConsecutiveFailures = 0
    private var osmBlockedUntil: TimeInterval = 0
    private var osmBackoff: TimeInterval = 0
    private var osmNextRequestAt: TimeInterval = 0
    private var osmLastDiagnosticPhase: NiuOSMBasemapDisplayPhase?
    private var osmNeedsRedraw = true
    private var lastOSMRenderLocation: CLLocation?
    private var lastOSMRenderHeading: Double?
    private var lastOSMRenderZoom: Int?
    private var lastOSMRenderRouteRevision: Int?
    private var lastOSMRenderFollowing: Bool?
    private var lastOSMRenderNight: Bool?
    private var dashboardWeatherEnabled = false
    private var mapAppearanceMode = NiuMapAppearanceSettings.mode()
    private var amapKey = ""
    private var routingConfigGeneration = 0
    private var etaEstimator = NiuRouteEtaEstimator()
    private var navigationEtaAnchor: NiuNavigationEtaAnchor?
    private var navigationProgress = NiuNavigationProgressState()
    private var projectionBackgroundRequested = false
    private var previewSuspended = false
    private var destinationArea: String?
    private var activeAmapSearchTask: URLSessionDataTask?
    private var activeAmapDirectionsTask: NiuAmapRouteRequest?
    private let amapClient = NiuAmapHTTPClient()
    private lazy var amapRouteScheduler = NiuAmapRouteScheduler(client: amapClient)
    private var rerouteInFlight = false
    private var rerouteGeneration = 0
    private var activeRerouteDirections: MKDirections?
    private var activeRerouteAmapTask: NiuAmapRouteRequest?
    private var offRouteReplanThreshold = NiuOffRouteReplanThreshold.load()
    private var offRouteReplanState = NiuOffRouteReplanState()
    private var replanStatusMessage: String?
    private let openMeteoClient = NiuOpenMeteoHTTPClient()
    private var mapWeatherSlot = NiuWeatherRequestSlot()
    private var dashboardWeatherSlot = NiuWeatherRequestSlot()
    private var weatherGPSFix: NiuWeatherFix?
    private var weatherNetworkFix: NiuWeatherFix?
    private var amapBasemap: NiuAmapBasemap?
    private var amapPreparedImage: (night: Bool, image: UIImage)?
    private var amapStandardUntil: TimeInterval = 0
    private var amapBasemapTask: URLSessionDataTask?
    private var amapBasemapInFlight = false
    private var amapBasemapGeneration = 0
    private var amapBasemapLastAttemptAt: TimeInterval = -.infinity
    private var amapBasemapRetryAfter: TimeInterval = 0
    private var amapBasemapBackoff: TimeInterval = 0
    private var amapBasemapFallbackActive = false
    private let amapBasemapMinimumInterval = NiuAmapBasemapPrefetchPolicy.minimumRequestIntervalSeconds
    private var lastAmapRenderHeading: Double?
    private var lastAmapRenderUsedBasemap = false
    private var lastAmapRenderPartialBasemap = false
    private var cachedNavigationProgressKey: NiuNavigationProgressKey?
    private var cachedNavigationProgress: NiuRouteProgress?
    private let speechSynthesizer = AVSpeechSynthesizer()
    private var lastVoiceAnnouncementToken: String?
    private(set) var isVoiceGuidanceEnabled = NiuVoiceGuidanceSettings.isEnabled()
    private(set) var recentsRevision = 0
    private(set) var isNavigationFollowing = false
    private var lastNavigationHeadingDegrees: Double?
    private var lastNavigationBaseImage: UIImage?
    private var lastInfoBoxBaseImage: UIImage?
    private var lastNavigationHUDModel: NiuNavigationHUDModel?
    private var lastNavigationModelSignature: NiuNavigationModelSignature?
    private var lastReuseStatusKey: String?
    private var mapInfoBoxTransparencyPercent = NiuMapInfoBoxSettings.transparencyPercent()
    private(set) var showMapSpeed = NiuMapInfoBoxSettings.showSpeed()
    private(set) var useBLEWhiteDot = NiuMapInfoBoxSettings.useBLEWhiteDot()
    private(set) var useBLENiuNavigationPrompt = NiuMapInfoBoxSettings.useBLENiuNavigationPrompt()
    private var mapDestination = NiuMapDestination.standard
    private var alignWithInstrumentDot: Bool { mapDestination == .bluetoothOutput && useBLEWhiteDot }
    private var hideNiuPromptCards: Bool {
        mapDestination.hidesNavigationCards(useNiuPrompts: useBLENiuNavigationPrompt)
    }
    private var alignLiveLocation: Bool { alignWithInstrumentDot && !hasSelectedRoute && destination == nil }

    func setMapDestination(_ destination: NiuMapDestination) {
        guard mapDestination != destination else { return }
        let wasAligned = alignWithInstrumentDot
        let wasHidden = hideNiuPromptCards
        mapDestination = destination
        if wasAligned != alignWithInstrumentDot {
            refreshBLEMarker()
        } else if wasHidden != hideNiuPromptCards {
            refreshPromptCards()
        }
    }

    func setUseBLEWhiteDot(_ enabled: Bool) {
        guard useBLEWhiteDot != enabled else { return }
        useBLEWhiteDot = enabled
        NiuMapInfoBoxSettings.setUseBLEWhiteDot(enabled)
        if mapDestination == .bluetoothOutput { refreshBLEMarker() }
    }

    func setUseBLENiuNavigationPrompt(_ enabled: Bool) {
        guard useBLENiuNavigationPrompt != enabled else { return }
        useBLENiuNavigationPrompt = enabled
        NiuMapInfoBoxSettings.setUseBLENiuNavigationPrompt(enabled)
        if mapDestination != .standard { refreshPromptCards() }
    }

    private func refreshPromptCards() {
        guard isRunning, !previewSuspended, mode == .liveMap, isNavigationFollowing else { return }
        // A card-only change must not wait for movement, another tile or a new ETA.
        lastSnapshotBuffer = nil
        lock.withLock { latestBuffer = nil; latestBufferAt = 0 }
        redrawCurrentMapInfoBoxes()
        if lastSnapshotBuffer == nil { requestImmediateMapRefresh() }
    }

    private func refreshBLEMarker() {
        guard isRunning, mode == .liveMap, isNavigationFollowing || (!hasSelectedRoute && destination == nil) else { return }
        invalidateMapAppearanceForExplicitRefresh()
        lock.withLock { latestBuffer = nil; latestBufferAt = 0 }
        requestImmediateMapRefresh()
    }

    func setShowMapSpeed(_ enabled: Bool) {
        guard showMapSpeed != enabled else { return }
        showMapSpeed = enabled
        NiuMapInfoBoxSettings.setShowSpeed(enabled)
        redrawCurrentMapInfoBoxes()
    }

    private(set) var mapZoomStep = 0
    private var mapZoomFactor: Double { pow(2.0, Double(mapZoomStep)) }

    func setMapZoom(_ step: Int) {
        let value = min(2, max(-2, step))
        guard mapZoomStep != value else { return }
        mapZoomStep = value
        guard isRunning, mode == .liveMap else { return }
        let lastAttempt = amapBasemapLastAttemptAt
        let retryAfter = amapBasemapRetryAfter
        let backoff = amapBasemapBackoff
        invalidateMapSnapshotForExplicitRefresh()
        amapBasemapLastAttemptAt = lastAttempt
        amapBasemapRetryAfter = retryAfter
        amapBasemapBackoff = backoff
        requestImmediateMapRefresh()
    }

    private var mapWeatherOffsetKey = "niu.map.weatherLeft.default"
    private(set) var weatherLeftPx = 0
    private(set) var weatherDownPx = 0
    static let maxWeatherLeftPx = 240

    func configureWeatherOffset(scope: String, initial: Int) {
        mapWeatherOffsetKey = "niu.map.weatherLeft." + scope
        let value = UserDefaults.standard.object(forKey: mapWeatherOffsetKey) as? Int ?? 0
        let down = UserDefaults.standard.object(forKey: mapWeatherOffsetKey + ".down") as? Int ?? initial
        weatherDownPx = min(240, max(-240, down))
        weatherLeftPx = min(Self.maxWeatherLeftPx, max(0, value))
    }

    func setWeatherDownPx(_ value: Int) {
        let px = min(240, max(-240, value))
        guard px != weatherDownPx else { return }
        weatherDownPx = px
        UserDefaults.standard.set(px, forKey: mapWeatherOffsetKey + ".down")
        redrawCurrentMapInfoBoxes()
    }

    func setWeatherLeftPx(_ value: Int) {
        let px = min(Self.maxWeatherLeftPx, max(0, value))
        guard px != weatherLeftPx else { return }
        weatherLeftPx = px
        UserDefaults.standard.set(px, forKey: mapWeatherOffsetKey)
        redrawCurrentMapInfoBoxes()
    }
    private var mapInterfaceStyle: UIUserInterfaceStyle = .light
    private var destination: MKMapItem?
    private(set) var destinationRequestGeneration = 0
    struct DestinationChoice {
        let title: String
        let detail: String
        let select: () -> Void
    }
    private var routeAttempted = false
    private var routeInFlight = false
    private var activeSearch: MKLocalSearch?
    private var activeDirections: MKDirections?
    private var lastRouteStatus: String?
    private var routeFailureMessage: String?
    private var latestAcceptedLocationTimestamp: TimeInterval = 0

    var onFrame: ((CVPixelBuffer) -> Void)?
    var onPreviewImage: ((UIImage?, String) -> Void)?
    var onStatus: ((String) -> Void)?
    private(set) var statusText = CWL("等待启动独立来源")
    var clock: () -> TimeInterval = { Date().timeIntervalSince1970 }

    override init() {
        super.init()
        amapKey = NiuAmapKeyStore.load() ?? ""
        mapWeatherEnabled = NiuRouteProviderSettings.mapWeatherEnabled()
        basemapCachePreloadEnabled = NiuMapBasemapCacheSettings.isEnabled()
        streetBasemap = NiuStreetBasemapSettings.load(for: routeServiceProvider)
        dashboardWeatherEnabled = NiuDashWeatherSettings.isEnabled()
        mapAppearanceMode = NiuMapAppearanceSettings.mode()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBest
        locationManager.distanceFilter = 2
        locationManager.activityType = .automotiveNavigation
        NotificationCenter.default.addObserver(self, selector: #selector(handleApplicationDidEnterBackground(_:)),
                                               name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleApplicationWillEnterForeground(_:)),
                                               name: UIApplication.willEnterForegroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleApplicationDidBecomeActive(_:)),
                                               name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        osmCatalogTask?.cancel()
        osmPrefetchTask?.cancel()
        osmTileTasks.values.forEach { $0.cancel() }
        osmTileClient.invalidate()
    }

    private var isBackgroundExecution: Bool {
        appInBackground
    }

    private func activeCIContext() -> CIContext {
        isBackgroundExecution ? backgroundCIContext : foregroundCIContext
    }

    private func clearOSMTileMemory() {
        osmDecodedTiles.removeAll()
        osmDecodedLRU.removeAll()
    }

    /// 取消在途 OpenFreeMap 前方预取；代次递增使迟到回调失效。
    /// 关闭预加载/切底图/路线替换/停止时清空预取冷却，但不影响当前可见瓦片。
    private func cancelOSMPrefetch(clearFailures: Bool) {
        osmPrefetchGeneration += 1
        osmPrefetchTask?.cancel()
        osmPrefetchTask = nil
        osmPrefetchSource = nil
        if clearFailures {
            osmLookaheadTiles = []
            osmPrefetchFailures.removeAll()
            osmPrefetchConsecutiveFailures = 0
            osmPrefetchBackoff = 0
            osmPrefetchBlockedUntil = 0
        }
    }

    /// Cancels in-flight OpenFreeMap catalog/tile requests and invalidates their callbacks.
    /// Decoded tiles and the dynamic catalog template are kept only for a local redraw.
    private func resetOSMViewportState(clearTileMemory: Bool) {
        osmRequestsGeneration += 1
        osmCatalogTask?.cancel()
        osmCatalogTask = nil
        osmTileTasks.values.forEach { $0.cancel() }
        osmTileTasks.removeAll()
        osmTileFailures.removeAll()
        cancelOSMPrefetch(clearFailures: true)
        osmCurrentPlan = nil
        osmPlannedTiles = []
        let active = streetBasemap == .openFreeMap && isRunning && !previewSuspended &&
            locationAuthorized && mode == .liveMap
        osmDisplayPhase = active ? .loading : .inactive
        osmLastPlannedTileCount = 0
        osmLastDisplayedTileCount = 0
        osmLastDiagnosticPhase = nil
        osmNeedsRedraw = true
        lastOSMRenderLocation = nil
        lastOSMRenderHeading = nil
        lastOSMRenderZoom = nil
        lastOSMRenderRouteRevision = nil
        lastOSMRenderFollowing = nil
        lastOSMRenderNight = nil
        if clearTileMemory {
            clearOSMTileMemory()
            osmCatalogTemplate = nil
            osmTileClient.invalidateCatalog()
            osmTileClient.clearTileCache()
            osmCacheHits = 0
            osmCacheMisses = 0
            osmFailures = 0
            osmConsecutiveFailures = 0
            osmBlockedUntil = 0
            osmBackoff = 0
            osmNextRequestAt = 0
        }
    }

    @objc private func handleApplicationDidEnterBackground(_ notification: Notification) {
        appInBackground = true
        // Keep bounded local caches/frame during transitions. Existing background ticks
        // continue viewport-first OpenFreeMap loading/prefetch and AMap behavior without
        // starting any additional background service.
        if isRunning, !previewSuspended, mode == .liveMap {
            switch streetBasemap {
            case .openFreeMap:
                onOsmMapDiagnostic?(CWL("进入后台：继续按当前视野与导航前方预取按需刷新 OpenFreeMap 底图"))
            case .amap:
                onAmapMapDiagnostic?("进入后台：高德底图继续按既有节流刷新")
            }
        }
    }

    @objc private func handleApplicationWillEnterForeground(_ notification: Notification) {
        appInBackground = false
        switch streetBasemap {
        case .openFreeMap:
            pendingExplicitMapRefresh = true
            osmNeedsRedraw = true
            if isRunning, !previewSuspended, mode == .liveMap {
                onOsmMapDiagnostic?(CWL("回到前台：继续按当前视野与导航前方预取按需刷新 OpenFreeMap 底图"))
            }
        case .amap:
            pendingExplicitMapRefresh = true
            if isRunning, !previewSuspended, mode == .liveMap {
                onAmapMapDiagnostic?("回到前台：继续按既有节流刷新高德底图")
            }
        }
        DispatchQueue.main.async { [weak self] in self?.requestImmediateMapRefresh() }
    }

    @objc private func handleApplicationDidBecomeActive(_ notification: Notification) {
        appInBackground = false
        restorePreviewOnForeground()
    }

    private func restorePreviewOnForeground() {
        guard isRunning, !previewSuspended, mode != .carPlay else { return }
        guard let image = latestImageFromBuffer() else { return }
        onPreviewImage?(image, statusText)
    }

    var mapDiagnosticSummary: String {
        let snapshot = currentSnapshot
        let fix: String
        if !snapshot.hasFix {
            fix = CWL("无")
        } else if snapshot.signalLost {
            fix = CWL("丢失")
        } else if let age = snapshot.lastFixAge, age.isFinite, age >= 0 {
            fix = String(format: "%.1fs", age)
        } else {
            fix = CWL("新鲜")
        }
        let basemapName: String
        let snapshotState: String
        let cacheState: Int
        switch streetBasemap {
        case .openFreeMap:
            basemapName = "openfreemap"
            let now = clock()
            let blocked = now < osmBlockedUntil ? 1 : 0
            let prefetchBlocked = now < osmPrefetchBlockedUntil ? 1 : 0
            let inFlight = osmTileTasks.count + (osmCatalogTask != nil ? 1 : 0)
            let prefetchState = osmPrefetchTask == nil ? "idle" : "inFlight"
            snapshotState = "openfreemap(\(osmDisplayPhase.rawValue)) tiles=\(osmLastDisplayedTileCount)/\(osmLastPlannedTileCount) hits=\(osmCacheHits) misses=\(osmCacheMisses) fail=\(osmFailures) inFlight=\(inFlight) blocked=\(blocked) catalog=\(osmCatalogTemplate == nil ? "pending" : "ready") prefetch=\(prefetchState) lookahead=\(osmLookaheadTiles.count) prefetchBlocked=\(prefetchBlocked)"
            cacheState = osmDecodedTiles.count
        case .amap:
            basemapName = "amap"
            if amapBasemapInFlight {
                snapshotState = "basemapInFlight"
            } else if amapBasemapFallbackActive {
                snapshotState = "fallback"
            } else if lastAmapRenderPartialBasemap {
                snapshotState = "partialBasemap"
            } else if amapBasemap != nil {
                snapshotState = "basemap"
            } else {
                snapshotState = "idle"
            }
            cacheState = amapBasemap != nil ? 1 : 0
        }
        let effectivePreload = basemapCachePreloadEnabled
        let drawAge = lastMapRenderAt > 0 ? String(format: "%.2f", max(0, clock() - lastMapRenderAt)) : "-"
        return "mapDraws=\(mapRenderCount) drawAgeSec=\(drawAge) drawMs=\(lastMapDrawMilliseconds) provider=\(routeServiceProvider.rawValue) basemap=\(basemapName) mode=\(mode.rawValue) follow=\(isNavigationFollowing ? 1 : 0) fix=\(fix) cachedPosition=\(showingLastMapPosition ? 1 : 0) snapshot=\(snapshotState) preload=\(effectivePreload ? 1 : 0) cache=\(cacheState) background=\(isBackgroundExecution ? 1 : 0)"
    }

    var isRunning: Bool { lock.withLock { running } }
    private var hasSelectedRoute: Bool {
        !routeOptions.isEmpty && routeNavigationGeometry != nil
            && routeOptions.indices.contains(selectedRouteIndex)
    }
    private var selectedRouteOption: NiuRouteOption? {
        NiuRouteOptionSelection.selected(in: routeOptions, index: selectedRouteIndex)
    }
    private var destinationNativePoint: NiuGeoPoint? {
        guard let destination else { return nil }
        return NiuGeoPoint(latitude: destination.placemark.coordinate.latitude,
                           longitude: destination.placemark.coordinate.longitude)
    }
    /// Display destination in the same coordinate frame as the selected route.
    /// Apple routing keeps the original search MKMapItem untouched.
    private var displayDestinationWGS: NiuGeoPoint? {
        let selected = selectedRouteOption
        let usesWGS84 = selected?.coordinateUsesWGS84 ?? (routeServiceProvider == .amap)
        if usesWGS84 {
            if let canonical = destinationCanonicalWGS84 { return canonical }
            if let selected, selected.provider == .apple, selected.coordinateNormalized,
               let endpoint = selected.geometry.points.last { return endpoint }
            return destinationNativePoint
        }
        return destinationNativePoint
    }
    private var offRouteDistanceLimit: Double {
        offRouteReplanThreshold.distanceMeters ?? 40.0
    }
    var hasReadyNavigationRoute: Bool {
        isRunning && mode == .liveMap && hasSelectedRoute
    }
    var hasPendingOrActiveDestination: Bool { destination != nil && (routeInFlight || !routeOptions.isEmpty) }
    var currentRouteProvider: NiuRouteProvider { routeServiceProvider }
    var currentAmapVehicleMode: NiuAmapVehicleMode { amapVehicleMode }
    var isAmapConsentEnabled: Bool { amapConsent }
    var currentAmapKey: String { amapKey }
    var currentMapAppearanceMode: NiuMapAppearanceMode { mapAppearanceMode }
    var currentMapInfoBoxTransparencyPercent: Double { mapInfoBoxTransparencyPercent }
    var isMapWeatherEnabled: Bool { mapWeatherEnabled }
    var currentMapWeather: NiuWeatherDisplay? { mapWeatherSlot.report?.display }
    var isBasemapCachePreloadEnabled: Bool { basemapCachePreloadEnabled }
    var currentStreetBasemap: NiuStreetBasemap { streetBasemap }
    var isOpenFreeMapBasemapSelected: Bool { streetBasemap == .openFreeMap }
    var isAmapBasemapSelected: Bool { streetBasemap == .amap }
    var isDashboardWeatherEnabled: Bool { dashboardWeatherEnabled }
    var isMapWeatherError: Bool { mapWeatherSlot.status?.isEmpty == false && !mapWeatherSlot.inFlight }
    var mapWeatherStatusText: String {
        if !mapWeatherEnabled {
            return CWL("已关闭；开启后仅将当前位置（WGS84 坐标）发送至 Open-Meteo 获取本地天气，不发送路线、目的地或搜索词。")
        }
        if let status = mapWeatherSlot.status, !status.isEmpty {
            return mapWeatherSlot.inFlight ? status : CWL("Open-Meteo 天气获取失败：{1}", [String(describing: (status))])
        }
        if let report = mapWeatherSlot.report {
            return CWL("当前天气（Open-Meteo）：{1} {2}°C（20 分钟或移动 3 km 后更新；仅发送当前位置）", [String(describing: (niuLocalizedWeatherCondition(report.condition))), String(describing: (report.temperatureC))])
        }
        return CWL("已开启：等待有效定位（GPS 10 分钟内 / 网络 30 分钟内）后获取 Open-Meteo 天气。")
    }
    var dashboardWeatherStatusText: String {
        if !dashboardWeatherEnabled {
            return CWL("已关闭；开启后仅将当前位置（WGS84 坐标）发送至 Open-Meteo 获取本地天气，不发送路线、目的地或搜索词。")
        }
        if let status = dashboardWeatherSlot.status, !status.isEmpty {
            return dashboardWeatherSlot.inFlight ? status : CWL("Open-Meteo 天气获取失败：{1}", [String(describing: (status))])
        }
        if let report = dashboardWeatherSlot.report {
            return CWL("当前天气（Open-Meteo）：{1} {2}°C（20 分钟或移动 3 km 后更新；仅发送当前位置）", [String(describing: (niuLocalizedWeatherCondition(report.condition))), String(describing: (report.temperatureC))])
        }
        return CWL("已开启：等待有效定位（GPS 10 分钟内 / 网络 30 分钟内）后获取 Open-Meteo 天气。")
    }
    var latestDashValues: NiuDashValues? { lastDashValues }
    var currentSystemIsDark: Bool { currentSystemInterfaceStyle() == .dark }
    var isProjectionBackgroundActive: Bool {
        projectionBackgroundRequested && locationManager.allowsBackgroundLocationUpdates
    }
    var isPreviewSuspended: Bool { previewSuspended }

    /// Receiver-owned: only actual liveMap/rideDashboard output may ask iOS for
    /// background location. Preview, stop and revocation keep false.
    func setProjectionBackgroundEnabled(_ enabled: Bool) {
        projectionBackgroundRequested = enabled
        applyProjectionBackgroundState()
    }

    private func applyProjectionBackgroundState() {
        let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String] ?? []
        let active = NiuPreviewPolicy.allowsBackgroundLocation(
            requested: projectionBackgroundRequested, running: isRunning, mode: mode,
            authorized: locationAuthorized, backgroundModeDeclared: modes.contains("location"))
        locationManager.allowsBackgroundLocationUpdates = active
        locationManager.showsBackgroundLocationIndicator = active
        locationManager.pausesLocationUpdatesAutomatically = !active
    }
    var currentOffRouteReplanThreshold: NiuOffRouteReplanThreshold { offRouteReplanThreshold }
    var targetResolutionText: String {
        "\(Int(targetSize.width))×\(Int(targetSize.height))"
    }

    func latestFrame() -> CVPixelBuffer? {
        lock.withLock { latestBuffer }
    }

    func hasFreshFrame(now: TimeInterval, maxAge: TimeInterval) -> Bool {
        lock.withLock { latestBuffer != nil && now - latestBufferAt <= maxAge }
    }

    func updateTargetSize(_ size: CGSize) {
        let clamped = CGSize(width: max(64, size.width.rounded()),
                             height: max(64, size.height.rounded()))
        guard clamped != targetSize else { return }
        targetSize = clamped
        guard isRunning, mode == .liveMap || mode == .rideDashboard else { return }
        lastNavigationBaseImage = nil
        lastInfoBoxBaseImage = nil
        lastNavigationHUDModel = nil
        lastNavigationModelSignature = nil
        lastReuseStatusKey = nil
        lastSnapshotBuffer = nil
        lastSnapshotLocation = nil
        lock.withLock { latestBuffer = nil; latestBufferAt = 0 }
        if mode == .liveMap {
            invalidateMapSnapshotForExplicitRefresh()
            requestImmediateMapRefresh()
        } else {
            scheduleDashboardTick(token: generation)
        }
    }

    /// Release local GPS, timers and network tasks while the preview-only detail
    /// page is backgrounded; route/weather/tracker state stays for foreground resume.
    func suspendPreview() {
        guard isRunning, mode == .liveMap || mode == .rideDashboard, !previewSuspended else { return }
        previewSuspended = true
        mapTimer?.cancel(); mapTimer = nil
        dashboardTimer?.cancel(); dashboardTimer = nil
        locationManager.stopUpdatingLocation()
        let routeWasInFlight = routeInFlight
        routeInFlight = false
        if routeWasInFlight { routeAttempted = false }
        destinationRequestGeneration += 1
        activeSearch?.cancel(); activeSearch = nil
        activeDirections?.cancel(); activeDirections = nil
        activeAmapSearchTask?.cancel(); activeAmapSearchTask = nil
        activeAmapDirectionsTask?.cancel(); activeAmapDirectionsTask = nil
        let rerouteWasInFlight = rerouteInFlight
        cancelAutomaticReroute()
        if rerouteWasInFlight {
            replanStatusMessage = nil
            NiuOffRouteReplanPolicy.finishRequest(success: false, state: &offRouteReplanState)
        }
        amapBasemapGeneration += 1
        amapBasemapTask?.cancel(); amapBasemapTask = nil
        amapBasemapInFlight = false
        resetOSMViewportState(clearTileMemory: false)
        invalidateWeather(clearData: false)
        stopVoiceGuidance(clearMarker: false)
        latestLocation = nil
        lastSnapshotLocation = nil
        lastSnapshotWasRoute = false
        lastSnapshotBuffer = nil
        lastNavigationBaseImage = nil
        lastInfoBoxBaseImage = nil
        lastNavigationHUDModel = nil
        lastNavigationModelSignature = nil
        lastReuseStatusKey = nil
        lastDashValues = nil
        lock.withLock { latestBuffer = nil; latestBufferAt = 0 }
        statusText = mode == .liveMap
            ? CWL("本机预览已暂停（后台不读取定位）；返回后继续。")
            : CWL("骑行仪表预览已暂停（后台不读取定位）；返回后继续。")
    }

    func resumePreview() {
        guard previewSuspended, isRunning, mode == .liveMap || mode == .rideDashboard else { return }
        previewSuspended = false
        statusText = mode == .liveMap ? CWL("正在恢复本机预览…") : CWL("正在恢复骑行仪表预览…")
        onStatus?(statusText)
        startLocationUpdates()
        if mode == .liveMap {
            startMapTimer(token: generation)
            pendingExplicitMapRefresh = true
            if streetBasemap == .openFreeMap {
                osmDisplayPhase = .loading
                osmNeedsRedraw = true
            }
            requestWeatherIfNeeded()
            requestImmediateMapRefresh()
        } else {
            startDashboardTimer(token: generation)
            requestWeatherIfNeeded()
            scheduleDashboardTick(token: generation)
        }
    }

    func start(mode: NiuProjectionSourceMode, targetSize: CGSize, dashboardFPS: Int = 5) {
        stopInternal(notify: false)
        guard mode.isIndependent else { return }
        let token = UUID()
        generation = token
        self.mode = mode
        self.dashboardFPS = min(60, max(5, dashboardFPS))
        self.lastSpeedFixTimestamp = 0
        self.targetSize = CGSize(width: max(64, targetSize.width.rounded()),
                                 height: max(64, targetSize.height.rounded()))
        lock.withLock {
            running = true
            latestBuffer = nil
            latestBufferAt = 0
        }
        switch mode {
        case .liveMap:
            mapInterfaceStyle = effectiveMapInterfaceStyle()
            if streetBasemap == .openFreeMap { osmDisplayPhase = .loading }
            rideTracker.start(at: clock())
            startLocationUpdates()
            startMapTimer(token: token)
            publishStatus(CWL("正在等待真实 GPS 定位与地图快照…"))
        case .rideDashboard:
            rideTracker.start(at: clock())
            startLocationUpdates()
            startDashboardTimer(token: token)
            publishStatus(CWL("正在等待真实 GPS 定位…"))
        case .carPlay:
            break
        }
    }

    func stop() {
        stopInternal(notify: true)
    }

    private func stopInternal(notify: Bool) {
        let wasRunning: Bool = lock.withLock {
            let was = running
            running = false
            latestBuffer = nil
            latestBufferAt = 0
            return was
        }
        generation = UUID()
        mapTimer?.cancel(); mapTimer = nil
        dashboardTimer?.cancel(); dashboardTimer = nil
        projectionBackgroundRequested = false
        locationManager.allowsBackgroundLocationUpdates = false
        locationManager.showsBackgroundLocationIndicator = false
        locationManager.pausesLocationUpdatesAutomatically = true
        previewSuspended = false
        locationManager.stopUpdatingLocation()
        etaEstimator.reset()
        navigationEtaAnchor = nil
        navigationProgress.reset()
        invalidateAmapBasemap()
        activeSearch?.cancel(); activeSearch = nil
        activeDirections?.cancel(); activeDirections = nil
        activeAmapSearchTask?.cancel(); activeAmapSearchTask = nil
        activeAmapDirectionsTask?.cancel(); activeAmapDirectionsTask = nil
        cancelAutomaticReroute()
        weatherGPSFix = nil
        weatherNetworkFix = nil
        invalidateWeather(clearData: true)
        destinationRequestGeneration += 1
        routeInFlight = false
        routeAttempted = false
        latestAcceptedLocationTimestamp = 0
        lastSpeedFixTimestamp = 0
        showingLastMapPosition = false
        routeOptions = []
        selectedRouteIndex = 0
        routeNavigationGeometry = nil
        routeGeometryRevision += 1
        destinationCanonicalWGS84 = nil
        destinationCanonicalAppleNative = nil
        destinationCanonicalIsAppleShifted = nil
        destinationPreservesLegacyRecentMarker = false
        isNavigationFollowing = false
        lastNavigationHeadingDegrees = nil
        resetOSMViewportState(clearTileMemory: true)
        lastNavigationBaseImage = nil
        lastInfoBoxBaseImage = nil
        lastNavigationHUDModel = nil
        lastNavigationModelSignature = nil
        lastReuseStatusKey = nil
        cachedNavigationProgressKey = nil
        cachedNavigationProgress = nil
        replanStatusMessage = nil
        NiuOffRouteReplanPolicy.reset(&offRouteReplanState)
        stopVoiceGuidance(clearMarker: true)
        destination = nil
        destinationArea = nil
        routeSummaryText = nil
        routeFailureMessage = nil
        pendingExplicitMapRefresh = false
        lastSnapshotLocation = nil
        lastSnapshotWasRoute = false
        lastSnapshotBuffer = nil
        lastMapRenderAt = 0
        mapRenderCount = 0
        lastMapDrawMilliseconds = 0
        lastMapSpeedText = nil
        lastRouteStatus = nil
        latestLocation = nil
        lastDashValues = nil
        dashboardRefreshScheduled = false
        rideTracker.reset()
        mode = .carPlay
        if notify && wasRunning {
            publishStatus(CWL("独立投屏已停止"))
            emitPreview(nil, CWL("独立投屏已停止"))
        }
    }

    // MARK: 状态与预览

    private func publishStatus(_ text: String) {
        statusText = text
        onStatus?(text)
        guard !isBackgroundExecution else { return }
        let image = latestImageFromBuffer()
        onPreviewImage?(image, text)
    }

    private func emitPreview(_ image: UIImage?, _ text: String) {
        if isBackgroundExecution, image != nil { return }
        onPreviewImage?(image, text)
    }

    private func latestImageFromBuffer() -> UIImage? {
        guard let buffer = latestFrame() else { return nil }
        let ciImage = CIImage(cvPixelBuffer: buffer)
        guard let cgImage = activeCIContext().createCGImage(ciImage, from: ciImage.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }

    private func deliver(_ buffer: CVPixelBuffer) {
        guard isRunning else { return }
        lock.withLock {
            latestBuffer = buffer
            latestBufferAt = clock()
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isRunning else { return }
            self.onFrame?(buffer)
            guard !self.isBackgroundExecution else { return }
            let image = self.latestImageFromBuffer()
            self.onPreviewImage?(image, self.statusText)
        }
    }

    // MARK: 定位

    private func startLocationUpdates() {
        guard !previewSuspended else { return }
        let status = locationManager.authorizationStatus
        switch status {
        case .authorizedWhenInUse, .authorizedAlways:
            locationAuthorized = true
            applyProjectionBackgroundState()
            prepareMapLocation()
            locationManager.startUpdatingLocation()
        case .notDetermined:
            locationAuthorized = false
            locationManager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            handleLocationPermissionRevoked()
            publishStatus(CWL("定位权限被拒绝：请在系统「设置 › CarWithin › 位置」中允许使用期间访问，无法在不获取定位时生成地图/仪表。"))
        @unknown default:
            handleLocationPermissionRevoked()
            publishStatus(CWL("当前定位授权不可用。"))
        }
    }

    private func handleLocationPermissionRevoked() {
        locationAuthorized = false
        latestLocation = nil
        lastMapLocation = nil
        showingLastMapPosition = false
        lastSnapshotLocation = nil
        lastSnapshotBuffer = nil
        if mode == .liveMap {
            lock.withLock { latestBuffer = nil; latestBufferAt = 0 }
            onPreviewImage?(nil, CWL("定位权限已关闭"))
        }
        projectionBackgroundRequested = false
        locationManager.allowsBackgroundLocationUpdates = false
        locationManager.showsBackgroundLocationIndicator = false
        locationManager.pausesLocationUpdatesAutomatically = true
        invalidateAmapBasemap()
        resetOSMViewportState(clearTileMemory: true)
        cancelAutomaticReroute()
        weatherGPSFix = nil
        weatherNetworkFix = nil
        invalidateWeather(clearData: true)
        NiuOffRouteReplanPolicy.reset(&offRouteReplanState)
        replanStatusMessage = nil
        pendingExplicitMapRefresh = false
        cachedNavigationProgressKey = nil
        cachedNavigationProgress = nil
        lastNavigationBaseImage = nil
        lastInfoBoxBaseImage = nil
        lastNavigationHUDModel = nil
        lastNavigationModelSignature = nil
        lastReuseStatusKey = nil
        stopVoiceGuidance(clearMarker: true)
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if manager.authorizationStatus == .denied || manager.authorizationStatus == .restricted {
            lastMapLocation = nil
        }
        guard isRunning, mode == .liveMap || mode == .rideDashboard else { return }
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            locationAuthorized = true
            applyProjectionBackgroundState()
            guard !previewSuspended else { return }
            prepareMapLocation()
            manager.startUpdatingLocation()
            publishStatus(CWL("已获得定位权限，等待真实 GPS 信号…"))
        case .denied, .restricted:
            manager.stopUpdatingLocation()
            handleLocationPermissionRevoked()
            guard !previewSuspended else { return }
            publishStatus(CWL("定位权限被拒绝：请在系统「设置 › CarWithin › 位置」中允许使用期间访问。"))
        case .notDetermined:
            break
        @unknown default:
            break
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard isRunning, !previewSuspended, locationAuthorized,
              mode == .liveMap || mode == .rideDashboard,
              let location = locations.last else { return }
        recordWeatherLocation(location)
        let accuracy = location.horizontalAccuracy
        guard CLLocationCoordinate2DIsValid(location.coordinate),
              accuracy >= 0, accuracy <= NiuRideTracker.maximumAccuracyMeters else {
            if mode == .rideDashboard {
                publishStatus(CWL("GPS 精度不足（{1} m），已忽略该样本。", [String(describing: (String(format: "%.0f", accuracy)))]))
            }
            return
        }
        let fix = NiuLocationFix(
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude,
            timestamp: location.timestamp.timeIntervalSince1970,
            speedMetersPerSecond: location.speed >= 0 ? location.speed : nil,
            horizontalAccuracy: accuracy
        )
        let fixTimestamp = location.timestamp.timeIntervalSince1970
        guard fixTimestamp > latestAcceptedLocationTimestamp else { return }
        // CoreLocation fused fixes without speed usually come from Wi-Fi/cell and can erase
        // the latest GPS speed. Keep them only as a fallback during the 5-second GPS window.
        let hasValidSpeed = location.speed.isFinite && location.speed >= 0
        if !hasValidSpeed, lastSpeedFixTimestamp > 0 {
            let age = fixTimestamp - lastSpeedFixTimestamp
            if age >= 0, age <= 5.0 { return }
        }
        if mode == .liveMap {
            guard NiuMapLocationPolicy.usable(age: clock() - fixTimestamp, accuracy: accuracy, cached: false) else { return }
            if let previous = latestLocation,
               !NiuMapLocationPolicy.plausibleMovement(distance: location.distance(from: previous),
                   elapsed: location.timestamp.timeIntervalSince(previous.timestamp),
                   accuracy: accuracy, previousAccuracy: previous.horizontalAccuracy) { return }
        }
        let before = rideTracker.snapshot(at: clock())
        let after = rideTracker.update(fix)
        guard after.hasFix, fixTimestamp >= latestAcceptedLocationTimestamp else { return }
        latestAcceptedLocationTimestamp = fixTimestamp
        if hasValidSpeed { lastSpeedFixTimestamp = fixTimestamp }
        if mode == .liveMap {
            if latestLocation == nil, let cached = lastMapLocation,
               location.distance(from: cached) > NiuAppleMapPolicy.maximumSnapshotMarkerDriftMeters {
                invalidateMapSnapshotForExplicitRefresh()
            }
            lastMapLocation = location
        }
        latestLocation = location
        if mode == .liveMap, isNavigationFollowing, !after.signalLost {
            etaEstimator.record(fix)
            if let geometry = routeNavigationGeometry,
               let progress = currentRouteProgress(for: location) {
                let onRoute = !progress.isDegenerate && progress.distanceFromRouteMeters <= offRouteDistanceLimit
                navigationProgress.accept(rawFraction: progress.fraction, onRoute: onRoute)
                if onRoute,
                   let anchor = NiuRouteEtaPresentation.navigationAnchor(
                    option: selectedRouteOption,
                    geometry: geometry,
                    remainingMeters: progress.remainingMeters,
                    speedKmh: etaEstimator.effectiveSpeedKmh,
                    now: clock()) {
                    navigationEtaAnchor = anchor
                }
            }
        }
        if mode == .rideDashboard {
            if after.hasFix {
                statusText = after.signalLost ? CWL("GPS 信号丢失（超过 8 秒未更新）") : CWL("骑行仪表实时显示")
            }
            requestWeatherIfNeeded()
            _ = before
        } else if mode == .liveMap {
            if after.signalLost {
                stopVoiceGuidance(clearMarker: false)
                publishStatus(CWL("GPS 信号丢失（超过 8 秒未更新），正在等待新的定位样本。"))
            } else {
                if destination != nil, !hasSelectedRoute, !routeAttempted, !routeInFlight {
                    calculateRoute()
                }
                if !before.hasFix {
                    publishStatus(CWL("已定位，正在生成实时地图…"))
                }
                if isNavigationFollowing {
                    let progress = currentRouteProgress(for: location)
                    let distance = progress?.distanceFromRouteMeters ?? .greatestFiniteMagnitude
                    let input = NiuOffRouteReplanInput(
                        now: clock(),
                        fixTimestamp: fixTimestamp,
                        horizontalAccuracy: accuracy,
                        distanceFromRouteMeters: distance,
                        thresholdMeters: offRouteReplanThreshold.distanceMeters ?? 0,
                        isFollowing: true,
                        isStale: after.signalLost
                    )
                    let shouldReroute = NiuOffRouteReplanPolicy.evaluate(input, state: &offRouteReplanState)
                    if let progress, !progress.isDegenerate,
                       progress.distanceFromRouteMeters <= offRouteDistanceLimit, !rerouteInFlight {
                        replanStatusMessage = nil
                    }
                    if shouldReroute {
                        startAutomaticReroute()
                    }
                    announceVoiceGuidanceIfNeeded(at: location)
                }
                requestWeatherIfNeeded()
                // Only a validated, current fix may advance the displayed map.
                // Leave route, voice, weather and tile requests on their existing schedules.
                let now = clock()
                let following = (isNavigationFollowing && hasSelectedRoute) || alignLiveLocation
                if NiuMapCadence.canDrawFix(following: following, age: now - fixTimestamp,
                                            sinceDraw: now - lastMapRenderAt) {
                    drawMap(token: generation, location: location, now: now, localOnly: true)
                }
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard isRunning, !previewSuspended, mode == .liveMap || mode == .rideDashboard else { return }
        let ns = error as NSError
        if ns.domain == kCLErrorDomain, ns.code == CLError.denied.rawValue {
            manager.stopUpdatingLocation()
            handleLocationPermissionRevoked()
            publishStatus(CWL("定位权限被拒绝：请在系统设置允许 CarWithin 访问位置。"))
        } else {
            publishStatus(CWL("定位暂时不可用：{1}。等待真实 GPS 信号。", [String(describing: (error.localizedDescription))]))
        }
    }

    private var currentSnapshot: NiuRideSnapshot { rideTracker.snapshot(at: clock()) }

    // MARK: 独立地图（真实定位 + 多路线 + 可选语音 + 可配置偏航重算，无车道级指引）

    private var lastMapRenderAt: TimeInterval = 0
    private var mapRenderCount = 0
    private var lastMapDrawMilliseconds = 0
    private var lastMapSpeedText: String?

    private func recordMapDraw(started: TimeInterval, snapshot: NiuRideSnapshot) {
        lastMapRenderAt = started
        mapRenderCount += 1
        lastMapDrawMilliseconds = Int(max(0, min(60, clock() - started)) * 1000)
        lastMapSpeedText = NiuDashFormatting.speedText(snapshot)
    }

    private func startMapTimer(token: UUID) {
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.main)
        timer.schedule(deadline: .now() + 0.15, repeating: .milliseconds(150), leeway: .milliseconds(30))
        timer.setEventHandler { [weak self] in
            autoreleasepool {
                if let self { self.mapTick(token: token) }
            }
        }
        timer.resume()
        mapTimer = timer
    }

    /// 新终点、路线成功或清除时统一失效：取消在途底图请求，丢弃缓存位置/画面与节流/退避状态，
    /// 并标记需要一次显式刷新。高德与 OpenFreeMap 请求代次会丢弃迟到回调。
    private func invalidateAmapBasemap() {
        amapBasemapGeneration += 1
        amapBasemapTask?.cancel()
        amapBasemapTask = nil
        amapBasemapInFlight = false
        amapBasemap = nil
        amapPreparedImage = nil
        amapBasemapLastAttemptAt = -.infinity
        amapBasemapRetryAfter = 0
        amapBasemapBackoff = 0
        amapBasemapFallbackActive = false
        lastAmapRenderHeading = nil
        lastAmapRenderUsedBasemap = false
        lastAmapRenderPartialBasemap = false
        // Drop the composed AMap frame/cache references immediately so an old
        // basemap can never be reused after Key clear or consent revocation.
        pendingExplicitMapRefresh = true
        lastSnapshotBuffer = nil
        lastSnapshotLocation = nil
        lastSnapshotWasRoute = false
        lastNavigationBaseImage = nil
        lastInfoBoxBaseImage = nil
        lastNavigationHUDModel = nil
        lastNavigationModelSignature = nil
        lastReuseStatusKey = nil
        lastMapRenderAt = 0
    }

    private func invalidateMapSnapshotForExplicitRefresh() {
        invalidateAmapBasemap()
        resetOSMViewportState(clearTileMemory: false)
        lastSnapshotLocation = nil
        lastSnapshotWasRoute = false
        lastSnapshotBuffer = nil
        lastMapRenderAt = 0
        pendingExplicitMapRefresh = true
        lastNavigationBaseImage = nil
        lastInfoBoxBaseImage = nil
        lastNavigationHUDModel = nil
        lastNavigationModelSignature = nil
        lastReuseStatusKey = nil
    }

    private func requestImmediateMapRefresh() {
        guard isRunning, !previewSuspended, mode == .liveMap else { return }
        let token = generation
        if Thread.isMainThread {
            autoreleasepool { mapTick(token: token) }
        } else {
            DispatchQueue.main.async { [weak self] in
                autoreleasepool {
                    if let self { self.mapTick(token: token) }
                }
            }
        }
    }

    func startNavigationFollowing() {
        guard isRunning, mode == .liveMap, hasSelectedRoute else { return }
        cancelAutomaticReroute()
        NiuOffRouteReplanPolicy.reset(&offRouteReplanState)
        replanStatusMessage = nil
        stopVoiceGuidance(clearMarker: true)
        etaEstimator.reset()
        navigationProgress.reset()
        isNavigationFollowing = true
        seedPlannedNavigationEtaAnchor()
        lastNavigationHeadingDegrees = nil
        invalidateMapSnapshotForExplicitRefresh()
        publishStatus(CWL("正在进入导航视角…"))
        requestImmediateMapRefresh()
    }

    func endNavigationFollowing() {
        guard isRunning, mode == .liveMap, hasSelectedRoute else { return }
        cancelAutomaticReroute()
        NiuOffRouteReplanPolicy.reset(&offRouteReplanState)
        replanStatusMessage = nil
        stopVoiceGuidance(clearMarker: true)
        etaEstimator.reset()
        navigationEtaAnchor = nil
        navigationProgress.reset()
        isNavigationFollowing = false
        lastNavigationHeadingDegrees = nil
        invalidateMapSnapshotForExplicitRefresh()
        publishStatus(CWL("正在返回路线全览…"))
        requestImmediateMapRefresh()
    }

    private func recordRouteGeometry(_ geometry: NiuRouteGeometry?) {
        routeNavigationGeometry = geometry
        routeGeometryRevision += 1
        navigationEtaAnchor = nil
        cachedNavigationProgressKey = nil
        cachedNavigationProgress = nil
        lastNavigationHeadingDegrees = nil
        // Route or geometry changes must never reuse a prefetched lookahead from another revision.
        cancelOSMPrefetch(clearFailures: true)
        lastNavigationBaseImage = nil
        lastInfoBoxBaseImage = nil
        lastNavigationHUDModel = nil
        lastNavigationModelSignature = nil
        lastReuseStatusKey = nil
    }

    /// Seed the fixed planned deadline only for an active navigation route; never called on redraws.
    private func seedPlannedNavigationEtaAnchor() {
        guard isNavigationFollowing, let geometry = routeNavigationGeometry else {
            navigationEtaAnchor = nil
            return
        }
        navigationEtaAnchor = NiuRouteEtaPresentation.plannedNavigationAnchor(
            option: selectedRouteOption, geometry: geometry, now: clock())
    }

    private struct AppleRouteIngestion {
        let options: [NiuRouteOption]
        let decision: NiuAppleRouteCoordinateDecision
        let evaluation: NiuAppleRouteCoordinateEvaluation
        let rawProofEndpoint: NiuGeoPoint?
        let normalizedProofEndpoint: NiuGeoPoint?
        let alignedProofEndpoint: NiuGeoPoint?
    }

    private func emitAppleRouteCoordinateDiagnostic(_ evaluation: NiuAppleRouteCoordinateEvaluation) {
        let message = evaluation.diagnosticText
        switch streetBasemap {
        case .amap:
            onAmapMapDiagnostic?(message)
        case .openFreeMap:
            onOsmMapDiagnostic?(message)
        }
    }

    private func emitAppleDestinationCoordinateDiagnostic(_ result: NiuAppleDestinationCoordinateResult) {
        let message = result.diagnosticText
        switch streetBasemap {
        case .amap:
            onAmapMapDiagnostic?(message)
        case .openFreeMap:
            onOsmMapDiagnostic?(message)
        }
    }

    private func appleResponseFix(at timestamp: TimeInterval) -> NiuAppleRouteCoordinateFix? {
        guard let location = latestLocation else { return nil }
        return NiuAppleRouteCoordinateFix(
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude,
            fixTimestamp: location.timestamp.timeIntervalSince1970,
            requestTimestamp: timestamp,
            horizontalAccuracy: location.horizontalAccuracy)
    }

    private func makeAppleRouteOptions(from routes: [MKRoute],
                                       requestFix: NiuAppleRouteCoordinateFix,
                                       responseFix: NiuAppleRouteCoordinateFix? = nil) -> AppleRouteIngestion {
        var routePoints: [(route: MKRoute, points: [NiuGeoPoint])] = []
        routePoints.reserveCapacity(routes.count)
        for route in routes {
            let count = route.polyline.pointCount
            guard count > 0 else { continue }
            var coords = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: count)
            route.polyline.getCoordinates(&coords, range: NSRange(location: 0, length: count))
            routePoints.append((route: route, points: coords.map {
                NiuGeoPoint(latitude: $0.latitude, longitude: $0.longitude)
            }))
        }
        let evaluation = NiuAppleRouteCoordinatePolicy.evaluate(routes: routePoints.map { $0.points },
                                                                 requestFix: requestFix,
                                                                 responseFix: responseFix)
        emitAppleRouteCoordinateDiagnostic(evaluation)
        var options: [NiuRouteOption] = []
        var retainedIndices: [Int] = []
        for (index, entry) in routePoints.enumerated() where evaluation.usableRouteIndices.contains(index) {
            let points = evaluation.routes.indices.contains(index) ? evaluation.routes[index] : entry.points
            let route = entry.route
            let steps = route.steps.map {
                NiuRouteStepInput(distanceMeters: $0.distance, instruction: $0.instructions)
            }
            guard let geometry = NiuRouteGeometry(points: points, steps: steps,
                                                  expectedTravelTime: route.expectedTravelTime) else { continue }
            let rawName: String? = route.name
            let name = rawName?.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedName = name?.isEmpty == false ? name : nil
            let duration = route.expectedTravelTime.isFinite && route.expectedTravelTime > 0
                ? route.expectedTravelTime : nil
            options.append(NiuRouteOption(geometry: geometry, name: trimmedName,
                                          durationSeconds: duration,
                                          notes: nil, provider: .apple,
                                          coordinateNormalized: evaluation.normalizedRouteIndices.contains(index),
                                          coordinateUsesWGS84: evaluation.wgs84RouteIndices.contains(index)))
            retainedIndices.append(index)
        }
        let proofIndex = evaluation.normalizedRouteIndices.first { retainedIndices.contains($0) }
        let rawProofEndpoint: NiuGeoPoint? = {
            guard let proofIndex, routePoints.indices.contains(proofIndex) else { return nil }
            return routePoints[proofIndex].points.last
        }()
        let normalizedProofEndpoint: NiuGeoPoint? = {
            guard let proofIndex, evaluation.routes.indices.contains(proofIndex) else { return nil }
            return evaluation.routes[proofIndex].last
        }()
        let alignedProofEndpoint: NiuGeoPoint? = {
            guard let alignedIndex = retainedIndices.first(where: {
                evaluation.wgs84RouteIndices.contains($0) &&
                    !evaluation.normalizedRouteIndices.contains($0)
            }), evaluation.routes.indices.contains(alignedIndex) else { return nil }
            return evaluation.routes[alignedIndex].last
        }()
        return AppleRouteIngestion(options: NiuRouteOption.distinct(options),
                                   decision: evaluation.decision,
                                   evaluation: evaluation,
                                   rawProofEndpoint: rawProofEndpoint,
                                   normalizedProofEndpoint: normalizedProofEndpoint,
                                   alignedProofEndpoint: alignedProofEndpoint)
    }

    @discardableResult
    private func updateDestinationCanonicalCoordinate(from ingestion: AppleRouteIngestion) -> Bool {
        guard destinationCanonicalWGS84 == nil, let destination else { return false }
        let raw = NiuGeoPoint(latitude: destination.placemark.coordinate.latitude,
                              longitude: destination.placemark.coordinate.longitude)
        let hasNormalizedProof = ingestion.rawProofEndpoint != nil && ingestion.normalizedProofEndpoint != nil
        if hasNormalizedProof {
            let result = NiuAppleDestinationCoordinatePolicy.evaluate(
                rawDestination: raw,
                rawRouteEndpoint: ingestion.rawProofEndpoint,
                normalizedRouteEndpoint: ingestion.normalizedProofEndpoint,
                routeWasNormalized: true)
            guard result.decision != .noProof else { return false }
            emitAppleDestinationCoordinateDiagnostic(result)
            var changed = false
            if let canonical = result.canonicalWGS84 {
                destinationCanonicalWGS84 = canonical
                changed = true
            }
            if result.decision == .converted {
                destinationCanonicalAppleNative = result.appleNative
                destinationCanonicalIsAppleShifted = true
                changed = true
            }
            return changed
        }
        if let alignedEndpoint = ingestion.alignedProofEndpoint {
            let result = NiuAppleDestinationCoordinatePolicy.evaluateAligned(
                rawDestination: raw, alignedRouteEndpoint: alignedEndpoint)
            guard result.decision != .noProof else { return false }
            emitAppleDestinationCoordinateDiagnostic(result)
            if let canonical = result.canonicalWGS84 {
                destinationCanonicalWGS84 = canonical
                return true
            }
        }
        return false
    }

    private func appleRoutePlanningFailureMessage(for evaluation: NiuAppleRouteCoordinateEvaluation) -> String {
        if evaluation.routeCount > 0,
           evaluation.usableRouteIndices.isEmpty,
           !evaluation.unsafeRouteIndices.isEmpty {
            return CWL("Apple 路线坐标暂不可靠，无法确认是否偏移，已取消本次规划。请等待定位更新后重试。")
        }
        return CWL("未找到可用的 Apple 骑行路线，请更换终点后重试。")
    }

    private func applyPlannedRouteOptions(_ options: [NiuRouteOption], recordRecent: Bool) {
        let unique = NiuRouteOption.distinct(options)
        guard let first = unique.first else { return }
        routeOptions = unique
        selectedRouteIndex = 0
        NiuOffRouteReplanPolicy.reset(&offRouteReplanState)
        replanStatusMessage = nil
        stopVoiceGuidance(clearMarker: true)
        navigationProgress.reset()
        recordRouteGeometry(first.geometry)
        routeFailureMessage = nil
        isNavigationFollowing = false
        if recordRecent, let destination {
            let recent = recentDestination(from: destination,
                                           canonicalWGS84: destinationCanonicalWGS84,
                                           appleNative: destinationCanonicalAppleNative,
                                           isAppleShifted: destinationCanonicalIsAppleShifted)
            if recent.latitude.isFinite, recent.longitude.isFinite,
               abs(recent.latitude) <= 90, abs(recent.longitude) <= 180 {
                _ = NiuRecentDestinationsStore.record(recent)
                recentsRevision += 1
            }
        }
        invalidateMapSnapshotForExplicitRefresh()
        publishStatus(CWL("正在绘制完整骑行路线…"))
        requestImmediateMapRefresh()
    }

    func selectRouteOption(_ index: Int) {
        guard !isNavigationFollowing, routeOptions.indices.contains(index), index != selectedRouteIndex else { return }
        cancelAutomaticReroute()
        NiuOffRouteReplanPolicy.reset(&offRouteReplanState)
        replanStatusMessage = nil
        stopVoiceGuidance(clearMarker: true)
        navigationProgress.reset()
        selectedRouteIndex = index
        recordRouteGeometry(routeOptions[index].geometry)
        invalidateMapSnapshotForExplicitRefresh()
        publishStatus(CWL("正在切换路线…"))
        requestImmediateMapRefresh()
    }

    func setOffRouteReplanThreshold(_ threshold: NiuOffRouteReplanThreshold) {
        guard threshold != offRouteReplanThreshold else { return }
        offRouteReplanThreshold = threshold
        NiuOffRouteReplanThreshold.save(threshold)
        cancelAutomaticReroute()
        NiuOffRouteReplanPolicy.reset(&offRouteReplanState)
        replanStatusMessage = nil
    }

    private enum WeatherChannel {
        case map
        case dashboard
    }

    private func weatherSlot(_ channel: WeatherChannel) -> NiuWeatherRequestSlot {
        channel == .map ? mapWeatherSlot : dashboardWeatherSlot
    }

    private func setWeatherSlot(_ channel: WeatherChannel, _ slot: NiuWeatherRequestSlot) {
        if channel == .map { mapWeatherSlot = slot } else { dashboardWeatherSlot = slot }
    }

    private func resetWeatherSlot(_ slot: inout NiuWeatherRequestSlot, clearData: Bool) {
        slot.generation += 1
        slot.task?.cancel()
        slot.task = nil
        slot.inFlight = false
        slot.nextAttemptAt = 0
        if clearData {
            slot.report = nil
            slot.fetchedAt = -.infinity
            slot.fetchedLatitude = .nan
            slot.fetchedLongitude = .nan
            slot.failures = 0
            slot.status = nil
        }
    }

    private func invalidateWeather(clearData: Bool) {
        resetWeatherSlot(&mapWeatherSlot, clearData: clearData)
        resetWeatherSlot(&dashboardWeatherSlot, clearData: clearData)
    }

    private func invalidateWeather(_ channel: WeatherChannel, clearData: Bool) {
        if channel == .map {
            resetWeatherSlot(&mapWeatherSlot, clearData: clearData)
        } else {
            resetWeatherSlot(&dashboardWeatherSlot, clearData: clearData)
        }
    }

    private func isCurrentWeatherRequest(token: Int, channel: WeatherChannel,
                                         sessionGeneration: UUID) -> Bool {
        let allowed: Bool
        switch channel {
        case .map:
            allowed = mapWeatherEnabled && mode == .liveMap && locationAuthorized
        case .dashboard:
            allowed = dashboardWeatherEnabled && mode == .rideDashboard && locationAuthorized
        }
        let slot = weatherSlot(channel)
        return token == slot.generation &&
            sessionGeneration == generation &&
            isRunning && !previewSuspended && allowed
    }

    private func recordWeatherLocation(_ location: CLLocation) {
        let accuracy = location.horizontalAccuracy
        let timestamp = location.timestamp.timeIntervalSince1970
        let latitude = location.coordinate.latitude
        let longitude = location.coordinate.longitude
        guard latitude.isFinite, longitude.isFinite, abs(latitude) <= 90, abs(longitude) <= 180,
              timestamp.isFinite, accuracy.isFinite, accuracy >= 0, accuracy <= 5_000 else { return }
        let source: NiuWeatherFixSource = accuracy <= NiuRideTracker.maximumAccuracyMeters ? .gps : .network
        let fix = NiuWeatherFix(latitude: latitude, longitude: longitude, timestamp: timestamp, source: source)
        switch source {
        case .gps:
            if weatherGPSFix == nil || timestamp >= (weatherGPSFix?.timestamp ?? -Double.infinity) {
                weatherGPSFix = fix
            }
        case .network:
            if weatherNetworkFix == nil || timestamp >= (weatherNetworkFix?.timestamp ?? -Double.infinity) {
                weatherNetworkFix = fix
            }
        }
    }

    private func requestWeatherIfNeeded(force: Bool = false) {
        guard isRunning, !previewSuspended, locationAuthorized else { return }
        let channel: WeatherChannel
        switch mode {
        case .liveMap:
            guard mapWeatherEnabled else { return }
            channel = .map
        case .rideDashboard:
            guard dashboardWeatherEnabled else { return }
            channel = .dashboard
        default:
            return
        }
        let now = clock()
        guard let fix = NiuOpenMeteoWeather.chooseFix(gps: weatherGPSFix, network: weatherNetworkFix, now: now) else {
            return
        }
        var slot = weatherSlot(channel)
        guard !slot.inFlight else { return }
        if !force {
            guard NiuOpenMeteoWeather.shouldRefresh(
                haveReport: slot.report != nil,
                fetchedAt: slot.fetchedAt,
                fetchedLatitude: slot.fetchedLatitude,
                fetchedLongitude: slot.fetchedLongitude,
                fix: fix,
                now: now
            ) else { return }
            guard now >= slot.nextAttemptAt else { return }
        }
        guard let url = NiuOpenMeteoWeather.url(latitude: fix.latitude, longitude: fix.longitude) else { return }
        slot.inFlight = true
        slot.generation += 1
        let token = slot.generation
        slot.task = nil
        slot.status = slot.report == nil ? CWL("正在获取 Open-Meteo 天气…") : CWL("正在刷新 Open-Meteo 天气…")
        setWeatherSlot(channel, slot)
        let sessionGeneration = generation
        let task = openMeteoClient.fetch(url, timeout: 8) { [weak self] result in
            guard let self else { return }
            let doneNow = self.clock()
            guard self.isCurrentWeatherRequest(token: token, channel: channel,
                                               sessionGeneration: sessionGeneration) else { return }
            var current = self.weatherSlot(channel)
            switch result {
            case .success(let data):
                do {
                    let report = try NiuOpenMeteoWeather.parse(data: data)
                    current.report = report
                    current.fetchedAt = doneNow
                    current.fetchedLatitude = fix.latitude
                    current.fetchedLongitude = fix.longitude
                    current.failures = 0
                    current.nextAttemptAt = 0
                    current.status = nil
                    current.inFlight = false
                    current.task = nil
                    self.setWeatherSlot(channel, current)
                    self.finishWeatherSuccess(channel)
                } catch let error as NiuOpenMeteoWeatherError {
                    self.finishWeatherFailure(channel, token: token, reason: error.message)
                } catch {
                    self.finishWeatherFailure(channel, token: token, reason: CWL("Open-Meteo 天气数据格式无效"))
                }
            case .failure(let error):
                self.finishWeatherFailure(channel, token: token, reason: error.message)
            }
        }
        var latest = weatherSlot(channel)
        if latest.generation == token && latest.inFlight {
            latest.task = task
            setWeatherSlot(channel, latest)
        } else {
            task?.cancel()
        }
    }

    private func finishWeatherSuccess(_ channel: WeatherChannel) {
        guard isRunning, !previewSuspended else { return }
        if channel == .map, mode == .liveMap {
            pendingExplicitMapRefresh = true
            lastReuseStatusKey = nil
            requestImmediateMapRefresh()
        } else if channel == .dashboard, mode == .rideDashboard {
            scheduleDashboardTick(token: generation)
        }
    }

    private func finishWeatherFailure(_ channel: WeatherChannel, token: Int, reason: String) {
        var slot = weatherSlot(channel)
        guard token == slot.generation else { return }
        slot.inFlight = false
        slot.task = nil
        slot.failures = min(slot.failures + 1, 10)
        slot.nextAttemptAt = clock() + NiuOpenMeteoWeather.failureBackoff(consecutiveFailures: slot.failures)
        slot.status = reason.isEmpty ? CWL("Open-Meteo 天气获取失败") : reason
        setWeatherSlot(channel, slot)
    }

    private func cancelAmapRequestsForRevocation() {
        activeAmapSearchTask?.cancel()
        activeAmapSearchTask = nil
        activeAmapDirectionsTask?.cancel()
        activeAmapDirectionsTask = nil
        if activeRerouteAmapTask != nil || (routeServiceProvider == .amap && rerouteInFlight) {
            activeRerouteAmapTask?.cancel()
            activeRerouteAmapTask = nil
            rerouteGeneration += 1
            rerouteInFlight = false
            NiuOffRouteReplanPolicy.finishRequest(success: false, state: &offRouteReplanState)
            replanStatusMessage = nil
        }
        if routeInFlight, routeServiceProvider == .amap {
            routeInFlight = false
            routeAttempted = false
        }
    }

    /// Key changes/clears stay local to AMap: never cancel an Apple route request
    /// when the current basemap is AMap or OpenFreeMap.
    func setAmapKey(_ key: String) {
        let trimmed = NiuAmapKeyStore.normalized(key)
        guard trimmed != amapKey else { return }
        let cleared = trimmed.isEmpty
        amapKey = trimmed
        // Only an AMap route depends on this Key. AMap basemap callbacks are
        // invalidated by invalidateAmapBasemap() below, so Apple route/search/
        // reroute callbacks keep their current routingConfigGeneration.
        let affectsCurrentRouteService = routeServiceProvider == .amap
        if affectsCurrentRouteService {
            routingConfigGeneration += 1
            // Settle in-flight AMap search/directions/reroute state and cancel
            // old-key tasks before any automatic retry can run with the new Key.
            cancelAmapRequestsForRevocation()
        } else if cleared {
            cancelAmapRequestsForRevocation()
        }
        if streetBasemap == .amap {
            invalidateAmapBasemap()
            guard isRunning, !previewSuspended else { return }
            if mode == .liveMap {
                publishStatus(cleared
                    ? CWL("已清空高德 Web 服务 Key：已取消高德底图请求并清除缓存；当前保留路线示意。")
                    : CWL("已更新高德 Web 服务 Key；高德底图将重新加载，现有路线保留。"))
                requestImmediateMapRefresh()
            } else if mode == .rideDashboard {
                scheduleDashboardTick(token: generation)
            }
            return
        }
        guard isRunning, !previewSuspended else { return }
        if mode == .rideDashboard {
            scheduleDashboardTick(token: generation)
        } else if mode == .liveMap {
            publishStatus(cleared
                ? CWL("已清空高德 Web 服务 Key（本机钥匙串已删除）；现有路线与当前底图保留。")
                : CWL("已更新高德 Web 服务 Key（保存在本机钥匙串）；现有路线与当前底图保留。"))
        }
    }

    /// 仪表天气显式开关（Open-Meteo，默认开启，可关闭并记住）：关闭/撤销时立即取消在途请求并清空该范围缓存。
    func setDashboardWeatherEnabled(_ enabled: Bool) {
        guard enabled != dashboardWeatherEnabled else { return }
        dashboardWeatherEnabled = enabled
        NiuDashWeatherSettings.setEnabled(enabled)
        if !enabled {
            invalidateWeather(.dashboard, clearData: true)
        } else {
            var slot = dashboardWeatherSlot
            slot.failures = 0
            slot.nextAttemptAt = 0
            slot.status = nil
            dashboardWeatherSlot = slot
        }
        guard isRunning, !previewSuspended, mode == .rideDashboard else { return }
        if enabled { requestWeatherIfNeeded(force: true) }
        scheduleDashboardTick(token: generation)
    }

    /// 手机端选项/外观变化后立即刷新预览或投屏帧（不启动额外数据请求）。
    func refreshDashboardNow() {
        guard isRunning, !previewSuspended, mode == .rideDashboard else { return }
        scheduleDashboardTick(token: generation)
    }

    /// 独立地图天气显式开关（Open-Meteo，默认开启，可关闭并记住）：与路线服务独立。
    func setMapWeatherEnabled(_ enabled: Bool) {
        guard enabled != mapWeatherEnabled else { return }
        mapWeatherEnabled = enabled
        NiuRouteProviderSettings.setMapWeatherEnabled(enabled)
        if !enabled {
            invalidateWeather(.map, clearData: true)
        } else {
            var slot = mapWeatherSlot
            slot.failures = 0
            slot.nextAttemptAt = 0
            slot.status = nil
            mapWeatherSlot = slot
        }
        guard isRunning, !previewSuspended, mode == .liveMap else { return }
        if enabled { requestWeatherIfNeeded(force: true) }
        invalidateMapSnapshotForExplicitRefresh()
        requestImmediateMapRefresh()
    }

    /// 独立地图底图缓存与预加载开关（默认开启并持久化）。
    /// OpenFreeMap：开启时先满足当前画面，再沿路线前方 2 公里预取底图；关闭立即取消预取，
    /// 但保留当前画面并继续正常加载。高德保持既有增强缓存/预加载行为。
    func setBasemapCachePreloadEnabled(_ enabled: Bool) {
        guard enabled != basemapCachePreloadEnabled else { return }
        basemapCachePreloadEnabled = enabled
        NiuMapBasemapCacheSettings.setEnabled(enabled)
        cancelOSMPrefetch(clearFailures: true)
        switch streetBasemap {
        case .openFreeMap:
            onOsmMapDiagnostic?(enabled
                ? CWL("OpenFreeMap 底图缓存与预加载已开启：导航时先显示当前画面，再沿路线预取前方 2 公里内底图（仅当前行程临时缓存，请求会披露大致区域，不保证离线可用）")
                : CWL("OpenFreeMap 底图缓存与预加载已关闭：仍正常加载当前画面，不再预取前方底图"))
        case .amap:
            onAmapMapDiagnostic?(enabled ? CWL("底图缓存与预加载已开启（仅当前行程临时复用）")
                                         : CWL("底图缓存与预加载已关闭（恢复普通联网刷新）"))
        }
        // 高德既有行为：切换时取消旧配置在途请求，避免迟到回调写回旧策略状态。
        amapBasemapGeneration += 1
        amapBasemapTask?.cancel()
        amapBasemapTask = nil
        amapBasemapInFlight = false
        amapBasemapLastAttemptAt = -.infinity
        amapBasemapRetryAfter = 0
        amapBasemapBackoff = 0
        lastAmapRenderHeading = nil
        lastAmapRenderPartialBasemap = false
        pendingExplicitMapRefresh = true
        if !enabled {
            // 高德仅保留当前单张静态底图作为普通在线画面；清理增强预处理状态。
            amapPreparedImage = nil
        }
        guard isRunning, !previewSuspended, mode == .liveMap else { return }
        requestImmediateMapRefresh()
    }

    /// Basemap selection (OpenFreeMap / AMap), persisted separately for Apple and AMap
    /// route services. Switching refreshes only the map layer: routes, navigation progress,
    /// voice, search, location, weather and projection continued; pending basemap requests
    /// from the old provider are invalidated.
    func setStreetBasemap(_ basemap: NiuStreetBasemap) {
        guard basemap != streetBasemap else { return }
        streetBasemap = basemap
        NiuStreetBasemapSettings.save(basemap, for: routeServiceProvider)
        resetOSMViewportState(clearTileMemory: true)
        invalidateMapSnapshotForExplicitRefresh()
        if basemap == .openFreeMap, isRunning, !previewSuspended, mode == .liveMap, locationAuthorized {
            osmDisplayPhase = .loading
        }
        let notice: String
        switch basemap {
        case .openFreeMap:
            onOsmMapDiagnostic?("已切换至 OpenFreeMap 矢量底图；路线服务与当前路线保持不变")
            notice = CWL("已切换至 OpenFreeMap 底图，正在按当前视野加载；现有路线与导航保留。")
        case .amap:
            onAmapMapDiagnostic?("已切换至高德底图；仅在高德 Key 与授权均可用时请求")
            if !amapConsent && amapKey.isEmpty {
                notice = CWL("已切换至高德底图：请先填写高德 Web 服务 Key 并勾选授权；当前保留路线示意，未发送高德请求，现有路线与导航保留。")
            } else if !amapConsent {
                notice = CWL("已切换至高德底图：请先勾选同意高德地图授权；当前保留路线示意，未发送高德请求，现有路线与导航保留。")
            } else if amapKey.isEmpty {
                notice = CWL("已切换至高德底图：请先填写高德 Web 服务 Key；当前保留路线示意，未发送高德请求，现有路线与导航保留。")
            } else {
                notice = CWL("已切换至高德底图，正在加载；现有路线与导航保留。")
            }
        }
        guard isRunning, !previewSuspended, mode == .liveMap else { return }
        publishStatus(notice)
        requestImmediateMapRefresh()
    }

    /// Info-box transparency only changes local drawing alpha (OpenFreeMap/AMap preview + navigation);
    /// it never invalidates basemap caches, cancels requests, restarts routes or sends requests.
    func setMapInfoBoxTransparencyPercent(_ percent: Double) {
        let normalized = NiuMapInfoBoxSettings.normalizedTransparencyPercent(percent)
        guard normalized != mapInfoBoxTransparencyPercent else { return }
        mapInfoBoxTransparencyPercent = normalized
        NiuMapInfoBoxSettings.setTransparencyPercent(normalized)
        redrawCurrentMapInfoBoxes()
    }

    func setMapConsent(_ enabled: Bool) {
        NiuRouteProviderSettings.markAmapPromptHandled()
        guard enabled != amapConsent else { return }
        if routeServiceProvider == .amap {
            configureRouteProvider(.amap, vehicle: amapVehicleMode, amapKey: amapKey, consent: enabled)
            return
        }
        // Only AMap basemap authorization changed: keep the Apple route, navigation,
        // Apple search/planning/reroute callbacks and OpenFreeMap tiles/prefetch untouched.
        // AMap basemap callbacks are invalidated by invalidateAmapBasemap().
        authorizedMotorPlate = nil
        amapConsent = enabled
        NiuRouteProviderSettings.setAmapConsent(enabled)
        if !enabled {
            cancelAmapRequestsForRevocation()
        }
        if streetBasemap == .amap {
            invalidateAmapBasemap()
            guard isRunning, !previewSuspended else { return }
            if mode == .liveMap {
                publishStatus(enabled
                    ? CWL("已授权高德地图：正在加载高德底图；当前路线保留。")
                    : CWL("已撤销高德地图授权：已取消高德请求并清除高德底图缓存；当前显示路线示意，路线保留。"))
                requestImmediateMapRefresh()
            } else if mode == .rideDashboard {
                scheduleDashboardTick(token: generation)
            }
            return
        }
        if isRunning, !previewSuspended, mode == .liveMap {
            publishStatus(enabled
                ? CWL("已更新高德地图授权；当前底图与路线保留。")
                : CWL("已撤销高德地图授权：已取消高德请求并清除缓存；当前路线保留。"))
        }
    }

    func configureRouteProvider(_ provider: NiuRouteProvider, vehicle: NiuAmapVehicleMode,
                                amapKey key: String, consent: Bool) {
        let trimmedKey = NiuAmapKeyStore.normalized(key)
        let providerChanged = provider != routeServiceProvider
        let vehicleChanged = vehicle != amapVehicleMode
        let consentChanged = consent != amapConsent
        let keyChanged = trimmedKey != amapKey
        guard providerChanged || vehicleChanged || consentChanged || keyChanged else { return }
        let previousKey = amapKey
        let previousConsent = amapConsent
        if vehicleChanged || consentChanged || providerChanged { authorizedMotorPlate = nil }

        // Settings-only changes preserve the current route. In particular:
        // - Apple routes are never cleared by AMap Key/vehicle/consent/basemap changes.
        // - AMap route Key-only updates preserve the existing route as before.
        if !providerChanged && !(provider == .amap && (vehicleChanged || consentChanged)) {
            amapVehicleMode = vehicle
            NiuRouteProviderSettings.setAmapVehicle(vehicle)
            amapConsent = consent
            NiuRouteProviderSettings.setAmapConsent(consent)
            amapKey = trimmedKey
            let affectsCurrentRouteService = routeServiceProvider == .amap && keyChanged
            if affectsCurrentRouteService {
                routingConfigGeneration += 1
            }
            let authorizationRevoked = (previousConsent && !consent) || (!previousKey.isEmpty && trimmedKey.isEmpty)
            let basemapSettingsChanged = streetBasemap == .amap && (keyChanged || consentChanged)
            if authorizationRevoked || affectsCurrentRouteService {
                // Clears in-flight AMap search/directions/reroute state; for Apple
                // routes this only cancels AMap tasks and preserves Apple work.
                cancelAmapRequestsForRevocation()
            }
            if basemapSettingsChanged {
                invalidateAmapBasemap()
            }
            if isRunning, !previewSuspended {
                if mode == .liveMap, basemapSettingsChanged {
                    requestImmediateMapRefresh()
                } else if mode == .rideDashboard {
                    scheduleDashboardTick(token: generation)
                }
            }
            let statusMessage: String
            if trimmedKey.isEmpty {
                statusMessage = streetBasemap == .amap
                    ? CWL("已清空高德 Web 服务 Key：已取消高德请求并清除高德底图缓存；当前保留路线示意与现有路线。")
                    : CWL("已清空高德 Web 服务 Key（本机钥匙串已删除）；现有路线与当前底图保留。")
            } else if keyChanged {
                statusMessage = streetBasemap == .amap
                    ? CWL("已更新高德 Web 服务 Key（保存在本机钥匙串）；高德底图将重新加载，现有路线保留。")
                    : CWL("已更新高德 Web 服务 Key（保存在本机钥匙串）；现有路线与当前底图保留。")
            } else if consentChanged && !consent {
                statusMessage = CWL("已撤销高德地图授权：已取消高德请求并清除高德底图缓存；现有路线保留。")
            } else if consentChanged {
                statusMessage = CWL("已更新高德地图授权；现有路线保留。")
            } else {
                statusMessage = CWL("已更新高德地图设置；现有路线保留。")
            }
            publishStatus(statusMessage)
            return
        }

        routeServiceProvider = provider
        NiuRouteProviderSettings.setProvider(provider)
        streetBasemap = NiuStreetBasemapSettings.load(for: provider)
        amapVehicleMode = vehicle
        NiuRouteProviderSettings.setAmapVehicle(vehicle)
        amapConsent = consent
        NiuRouteProviderSettings.setAmapConsent(consent)
        amapKey = trimmedKey
        routingConfigGeneration += 1
        if (previousConsent && !consent) || (!previousKey.isEmpty && trimmedKey.isEmpty) {
            cancelAmapRequestsForRevocation()
        }
        stopVoiceGuidance(clearMarker: true)
        cancelAutomaticReroute()
        NiuOffRouteReplanPolicy.reset(&offRouteReplanState)
        replanStatusMessage = nil
        _ = cancelDestinationRequests()
        routeAttempted = false
        routeInFlight = false
        routeOptions = []
        selectedRouteIndex = 0
        destination = nil
        destinationArea = nil
        destinationCanonicalWGS84 = nil
        destinationCanonicalAppleNative = nil
        destinationCanonicalIsAppleShifted = nil
        destinationPreservesLegacyRecentMarker = false
        routeSummaryText = nil
        routeFailureMessage = nil
        lastRouteStatus = nil
        isNavigationFollowing = false
        etaEstimator.reset()
        navigationProgress.reset()
        recordRouteGeometry(nil)
        invalidateMapSnapshotForExplicitRefresh()
        if provider == .amap {
            if !amapConsent {
                publishStatus(CWL("已切换至高德地图路线服务：请勾选同意发送搜索词、位置和目的地后再搜索目的地。"))
            } else if amapKey.isEmpty {
                publishStatus(CWL("已切换至高德地图路线服务：请填写高德 Web 服务 Key 后再搜索目的地。"))
            } else {
                publishStatus(CWL("已切换至高德地图路线服务，请重新选择目的地。{1}路线需自行确认通行权限。", [String(describing: (vehicle.title))]))
            }
        } else {
            publishStatus(CWL("已切换至 Apple 地图路线服务，请重新选择目的地。"))
        }
        requestImmediateMapRefresh()
    }

    func routeOptionCards() -> [NiuRouteOptionCard] {
        guard !routeOptions.isEmpty else { return [] }
        let now = clock()
        let speedKmh = isNavigationFollowing ? etaEstimator.effectiveSpeedKmh
            : NiuRouteEtaEstimator.defaultSpeedKmh
        let durationValues: [(Int, TimeInterval)] = routeOptions.enumerated().compactMap { index, option in
            guard let duration = NiuRouteEtaPresentation.optionDurationSeconds(option, speedKmh: speedKmh),
                  duration.isFinite, duration > 0 else { return nil }
            return (index, duration)
        }
        var fastestIndex: Int?
        if durationValues.count == routeOptions.count, durationValues.count >= 2,
           let minDuration = durationValues.map({ $0.1 }).min() {
            let minIndices = durationValues.filter { abs($0.1 - minDuration) < 0.5 }.map { $0.0 }
            if minIndices.count == 1 { fastestIndex = minIndices[0] }
        }
        let distances = routeOptions.map { $0.geometry.totalMeters }
        var shortestIndex: Int?
        if routeOptions.count >= 2, distances.allSatisfy({ $0.isFinite && $0 > 0 }),
           let minDistance = distances.min() {
            let minIndices = distances.enumerated().filter { abs($0.element - minDistance) < 0.5 }.map { $0.offset }
            if minIndices.count == 1 { shortestIndex = minIndices[0] }
        }
        return routeOptions.enumerated().map { index, option in
            let durationText: String
            let arrivalText: String
            let estimated = NiuRouteEtaPresentation.usesDistanceEstimate(option)
            if let duration = NiuRouteEtaPresentation.optionDurationSeconds(option, speedKmh: speedKmh),
               duration.isFinite, duration > 0 {
                let minutes = max(1, Int((duration / 60).rounded()))
                durationText = estimated ? CWL("约 {1} 分钟", [String(describing: (minutes))]) : CWL("{1} 分钟", [String(describing: (minutes))])
                let arrivalDate = Date(timeIntervalSince1970: now + duration)
                let components = Calendar.current.dateComponents([.hour, .minute], from: arrivalDate)
                arrivalText = String(format: estimated ? CWL("约 %02d:%02d 到达") : CWL("%02d:%02d 到达"),
                                     components.hour ?? 0, components.minute ?? 0)
            } else {
                durationText = "--"
                arrivalText = CWL("到达时间 --")
            }
            let distanceKm = String(format: "%.1f km", max(0, option.geometry.totalMeters) / 1000)
            let trimmedName = option.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let viaText: String
            if !trimmedName.isEmpty {
                viaText = CWL("途经 {1}", [String(describing: (trimmedName))])
            } else if let firstInstruction = option.geometry.steps
                .map({ $0.instruction.trimmingCharacters(in: .whitespacesAndNewlines) })
                .first(where: { !$0.isEmpty }) {
                viaText = firstInstruction
            } else if !option.geometry.steps.isEmpty {
                viaText = CWL("共 {1} 步", [String(describing: (option.geometry.steps.count))])
            } else {
                viaText = option.provider.title
            }
            var badges: [String] = []
            if index == 0 && routeOptions.count > 1 { badges.append("建议") }
            if fastestIndex == index { badges.append("最快") }
            if shortestIndex == index { badges.append("最短") }
            return NiuRouteOptionCard(
                index: index,
                title: CWL("路线 {1}", [String(describing: (index + 1))]),
                durationText: durationText,
                distanceText: distanceKm,
                arrivalText: arrivalText,
                viaText: viaText,
                badgeText: badges.isEmpty ? nil : badges.joined(separator: " · "),
                notes: option.notes,
                isSelected: index == selectedRouteIndex
            )
        }
    }

    func setVoiceGuidanceEnabled(_ enabled: Bool) {
        guard enabled != isVoiceGuidanceEnabled else { return }
        isVoiceGuidanceEnabled = enabled
        NiuVoiceGuidanceSettings.setEnabled(enabled)
        if !enabled { stopVoiceGuidance(clearMarker: false) }
    }

    private func stopVoiceGuidance(clearMarker: Bool) {
        if clearMarker { lastVoiceAnnouncementToken = nil }
        _ = speechSynthesizer.stopSpeaking(at: .immediate)
    }

    private func announceVoiceGuidanceIfNeeded(at location: CLLocation) {
        guard isRunning, mode == .liveMap, isNavigationFollowing, isVoiceGuidanceEnabled,
              locationAuthorized, hasSelectedRoute, let geometry = routeNavigationGeometry,
              let progress = currentRouteProgress(for: location) else { return }
        let snapshot = currentSnapshot
        guard snapshot.hasFix, !snapshot.signalLost else {
            stopVoiceGuidance(clearMarker: false)
            return
        }
        let offRoute = !progress.isDegenerate && progress.distanceFromRouteMeters > offRouteDistanceLimit
        guard !offRoute else {
            stopVoiceGuidance(clearMarker: false)
            return
        }
        let endpointDistance = routeEndpointDistance(from: location, geometry: geometry) ?? progress.remainingMeters
        let maneuver = geometry.upcomingManeuver(traveledMeters: progress.traveledMeters)
        guard let decision = NiuVoiceGuidancePolicy.decision(
            maneuver: maneuver,
            distanceToDestinationMeters: endpointDistance,
            isStale: false,
            isOffRoute: false
        ), decision.token != lastVoiceAnnouncementToken else { return }
        lastVoiceAnnouncementToken = decision.token
        _ = speechSynthesizer.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: decision.text)
        utterance.voice = AVSpeechSynthesisVoice(language: decision.languageCode)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        speechSynthesizer.speak(utterance)
    }

    private func refreshStaleStatusIfNeeded() {
        guard mode == .liveMap, let location = mapDisplayLocation else { return }
        let snapshot = currentSnapshot
        guard !snapshot.hasFix || snapshot.signalLost else { return }
        if statusText.hasPrefix("地图暂时不可用") || statusText.hasPrefix("Map temporarily unavailable") ||
            statusText.hasPrefix("地图快照") || statusText.hasPrefix("Map snapshot") { return }
        let status = routeStatusText(at: location)
        guard status != statusText else { return }
        statusText = status
        onStatus?(status)
    }

    private func stopVoiceIfStaleOrInactive() {
        guard speechSynthesizer.isSpeaking || speechSynthesizer.isPaused else { return }
        guard isNavigationFollowing, isVoiceGuidanceEnabled, locationAuthorized,
              let location = latestLocation, routeNavigationGeometry != nil,
              let progress = currentRouteProgress(for: location) else {
            stopVoiceGuidance(clearMarker: false)
            return
        }
        let snapshot = currentSnapshot
        let stale = !snapshot.hasFix || snapshot.signalLost
        let offRoute = !progress.isDegenerate && progress.distanceFromRouteMeters > offRouteDistanceLimit
        if stale || offRoute {
            stopVoiceGuidance(clearMarker: false)
        }
    }

    private func currentSystemInterfaceStyle() -> UIUserInterfaceStyle {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        if let window = scene?.windows.first(where: { $0.isKeyWindow }) ?? scene?.windows.first {
            let style = window.traitCollection.userInterfaceStyle
            if style != .unspecified { return style }
            if let screenStyle = window.windowScene?.screen.traitCollection.userInterfaceStyle,
               screenStyle != .unspecified {
                return screenStyle
            }
        }
        let fallback = UIScreen.main.traitCollection.userInterfaceStyle
        return fallback == .dark ? .dark : .light
    }

    private func effectiveMapInterfaceStyle() -> UIUserInterfaceStyle {
        let systemDark = currentSystemInterfaceStyle() == .dark
        return mapAppearanceMode.isNight(systemDark: systemDark) ? .dark : .light
    }

    private func invalidateMapAppearanceForExplicitRefresh() {
        resetOSMViewportState(clearTileMemory: false)
        lastSnapshotLocation = nil
        lastSnapshotWasRoute = false
        lastSnapshotBuffer = nil
        lastMapRenderAt = 0
        pendingExplicitMapRefresh = true
        lastNavigationBaseImage = nil
        lastInfoBoxBaseImage = nil
        lastNavigationHUDModel = nil
        lastNavigationModelSignature = nil
        lastReuseStatusKey = nil
    }

    /// Independent map display mode (auto/day/night): persists separately and refreshes the
    /// current preview/projection immediately without restarting route, projection or other modes.
    func setMapAppearanceMode(_ appearance: NiuMapAppearanceMode) {
        guard appearance != mapAppearanceMode else { return }
        mapAppearanceMode = appearance
        NiuMapAppearanceSettings.setMode(appearance)
        let effective = effectiveMapInterfaceStyle()
        let changed = effective != mapInterfaceStyle
        mapInterfaceStyle = effective
        guard isRunning, !previewSuspended, mode == .liveMap else {
            if changed { invalidateMapAppearanceForExplicitRefresh() }
            return
        }
        if changed { invalidateMapAppearanceForExplicitRefresh() }
        requestImmediateMapRefresh()
    }

    private func overviewWGS84Points(for location: CLLocation) -> [NiuGeoPoint] {
        var points: [NiuGeoPoint] = [NiuGeoPoint(latitude: location.coordinate.latitude,
                                                longitude: location.coordinate.longitude)]
        if let destinationPoint = displayDestinationWGS {
            points.append(destinationPoint)
        }
        for option in routeOptions {
            points.append(contentsOf: option.geometry.points)
        }
        return points
    }

    private func mapFallbackBackgroundColor() -> UIColor {
        mapInterfaceStyle == .dark
            ? UIColor(red: 0.07, green: 0.075, blue: 0.09, alpha: 1)
            : UIColor(red: 0.93, green: 0.94, blue: 0.95, alpha: 1)
    }

    private func overviewBasemapCovers(_ basemap: NiuAmapBasemap, current: NiuGeoPoint,
                                       destination: NiuGeoPoint?) -> Bool {
        guard !basemap.following else { return false }
        var points = [current]
        if let destination { points.append(destination) }
        let margin = 8.0
        let outputWidth = Double(targetSize.width)
        let outputHeight = Double(mapHUDSize(targetSize).height)
        for point in points {
            guard let world = NiuAmapStaticMapProjection.worldPoint(forWGS84: point, zoom: basemap.zoom) else {
                return false
            }
            let screenX = (world.x - basemap.originWorldX) * basemap.scaleX
            let screenY = (world.y - basemap.originWorldY) * basemap.scaleY
            guard screenX >= margin, screenX <= outputWidth - margin,
                  screenY >= margin, screenY <= outputHeight - margin else { return false }
        }
        return true
    }

    private func makeAmapBasemapPlan(following: Bool, location: CLLocation, heading: Double,
                                    snapshot: NiuRideSnapshot, now: TimeInterval) -> NiuAmapBasemapRequestPlan? {
        let currentPoint = NiuGeoPoint(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude)
        if following {
            let requestWidth = 1024
            let requestHeight = 1024
            let zoom = max(1, min(0, mapZoomStep) + NiuAmapStaticMapProjection.followingZoom(
                latitude: currentPoint.latitude,
                targetHeightPixels: Double(targetSize.height),
                speedKmh: snapshot.speedKmh
            ))
            let scale = NiuAmapStaticMapProjection.followingPixelsPerWorldPixel(
                latitude: currentPoint.latitude, zoom: zoom,
                targetWidth: Double(targetSize.width), targetHeight: Double(targetSize.height),
                speedKmh: snapshot.speedKmh
            ) * max(1, mapZoomFactor)
            let rawCenterGcj = NiuAmapCoordinate.wgs84ToGcj02(currentPoint)
            let centerGcj = NiuAmapWeb.roundedGcj02Coordinate(rawCenterGcj)
            guard let centerWorld = NiuAmapStaticMapProjection.worldPoint(forGcj02: centerGcj, zoom: zoom) else {
                return nil
            }
            return NiuAmapBasemapRequestPlan(
                following: true, zoom: zoom, centerGcj02: centerGcj,
                requestWidth: requestWidth, requestHeight: requestHeight,
                originWorldX: centerWorld.x - Double(requestWidth) / 2,
                originWorldY: centerWorld.y - Double(requestHeight) / 2,
                scaleX: scale, scaleY: scale
            )
        }
        let outputWidth = Double(max(1, targetSize.width))
        let outputHeight = Double(max(1, targetSize.height))
        guard let requestSize = NiuAmapStaticMapProjection.requestDimensions(outputWidth: outputWidth,
                                                                              outputHeight: outputHeight) else {
            return nil
        }
        let requestWidth = requestSize.width
        let requestHeight = requestSize.height
        let scaleX = requestSize.scaleX
        let scaleY = requestSize.scaleY
        let requestPadding = max(2, 24 / max(scaleX, scaleY))
        let points = overviewWGS84Points(for: location)
        guard let viewport = NiuAmapStaticMapProjection.fittedViewport(
            pointsWGS84: points, width: Double(requestWidth),
            height: Double(requestHeight) * Double(ultraVisibleMapFraction), padding: requestPadding
        ) else { return nil }
        let overviewZoom = max(1, viewport.zoom + min(0, mapZoomStep))
        guard let center = viewport.requestCenter(zoom: overviewZoom, fullHeight: Double(requestHeight)) else { return nil }
        let centerGcj = NiuAmapWeb.roundedGcj02Coordinate(center)
        guard let centerWorld = NiuAmapStaticMapProjection.worldPoint(forGcj02: centerGcj, zoom: overviewZoom) else {
            return nil
        }
        return NiuAmapBasemapRequestPlan(
            following: false, zoom: overviewZoom, centerGcj02: centerGcj,
            requestWidth: requestWidth, requestHeight: requestHeight,
            originWorldX: centerWorld.x - Double(requestWidth) / 2,
            originWorldY: centerWorld.y - Double(requestHeight) / 2,
            scaleX: scaleX, scaleY: scaleY
        )
    }

    private func isValidAmapStaticMapImageData(_ data: Data) -> Bool {
        let bytes = [UInt8](data.prefix(8))
        if bytes.count >= 8, Array(bytes.prefix(8)) == [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] {
            return true
        }
        if bytes.count >= 3, Array(bytes.prefix(3)) == [0xFF, 0xD8, 0xFF] {
            return true
        }
        return false
    }

    private func requestAmapBasemapIfNeeded(plan: NiuAmapBasemapRequestPlan, now: TimeInterval) {
        guard isRunning, !previewSuspended, mode == .liveMap,
              locationAuthorized, streetBasemap == .amap, amapConsent, !amapKey.isEmpty,
              !amapBasemapInFlight,
              now - amapBasemapLastAttemptAt >= amapBasemapMinimumInterval,
              now >= amapBasemapRetryAfter else { return }
        let key = amapKey
        let highDensity = plan.zoom < 17 && now >= amapStandardUntil
        guard let url = NiuAmapWeb.staticMapURL(centerGcj02: plan.centerGcj02, zoom: plan.zoom,
                                                width: plan.requestWidth, height: plan.requestHeight,
                                                key: key, highDensity: highDensity) else { return }
        let token = amapBasemapGeneration
        let configGeneration = routingConfigGeneration
        let sessionGeneration = generation
        let routeGeneration = destinationRequestGeneration
        amapBasemapInFlight = true
        amapBasemapLastAttemptAt = now
        amapBasemapTask = amapClient.fetch(url, timeout: 8,
                                           maximumBytes: NiuAmapWeb.maximumStaticMapBytes) { [weak self] result in
            guard let self,
                  token == self.amapBasemapGeneration,
                  configGeneration == self.routingConfigGeneration,
                  sessionGeneration == self.generation,
                  routeGeneration == self.destinationRequestGeneration,
                  self.isRunning, !self.previewSuspended, self.mode == .liveMap,
                  self.streetBasemap == .amap, self.amapConsent,
                  self.amapKey == key else { return }
            self.amapBasemapInFlight = false
            self.amapBasemapTask = nil
            func failed() {
                // Retain normal backoff and consent checks. Retry at 1x for the next five minutes.
                if highDensity { self.amapStandardUntil = self.clock() + 300 }
                self.handleAmapBasemapFailure()
            }
            switch result {
            case .failure:
                failed()
            case .success(let data):
                guard self.isValidAmapStaticMapImageData(data),
                      let image = UIImage(data: data),
                      let cgImage = image.cgImage,
                      (cgImage.width == plan.requestWidth && cgImage.height == plan.requestHeight) ||
                        (highDensity && cgImage.width == 2 * plan.requestWidth &&
                         cgImage.height == 2 * plan.requestHeight) else {
                    failed()
                    return
                }
                self.amapBasemap = NiuAmapBasemap(
                    image: image, zoom: plan.zoom,
                    originWorldX: plan.originWorldX, originWorldY: plan.originWorldY,
                    width: Double(plan.requestWidth), height: Double(plan.requestHeight),
                    scaleX: plan.scaleX, scaleY: plan.scaleY,
                    following: plan.following
                )
                self.amapPreparedImage = nil
                self.amapBasemapBackoff = 0
                self.amapBasemapRetryAfter = 0
                self.amapBasemapFallbackActive = false
                self.lastReuseStatusKey = nil
                self.pendingExplicitMapRefresh = true
                self.requestImmediateMapRefresh()
            }
        }
    }

    private func handleAmapBasemapFailure() {
        amapBasemapInFlight = false
        amapBasemapTask = nil
        amapBasemapBackoff = min(60, amapBasemapBackoff == 0 ? 4 : amapBasemapBackoff * 2)
        amapBasemapRetryAfter = clock() + amapBasemapBackoff
        amapBasemapFallbackActive = true
        lastReuseStatusKey = nil
        pendingExplicitMapRefresh = true
        onAmapMapDiagnostic?("高德底图刷新失败，保留可用底图或路线示意")
        requestImmediateMapRefresh()
    }

    private func handleAmapMapTick(token: UUID, location: CLLocation, now: TimeInterval, localOnly: Bool) {
        let snapshot = currentSnapshot
        let following = (isNavigationFollowing && hasSelectedRoute) || alignLiveLocation
        let currentWGS = NiuGeoPoint(latitude: location.coordinate.latitude,
                                     longitude: location.coordinate.longitude)
        let destinationWGS = displayDestinationWGS
        let routeActive = hasSelectedRoute
        let progress = following && routeActive ? currentRouteProgress(for: location) : nil
        let heading = following && routeActive ? navigationHeading(for: location, progress: progress) : 0
        let preload = basemapCachePreloadEnabled
        let targetWidth = Double(targetSize.width)
        let targetHeight = Double(targetSize.height)
        var basemapUsable = false
        var partialBasemap = false
        var needsBasemapPrefetch = true
        if let basemap = amapBasemap, basemap.following == following {
            if following {
                let metrics = NiuAmapStaticMapProjection.followingBasemapMetrics(
                    riderWGS84: currentWGS, headingDegrees: heading,
                    targetWidth: targetWidth, targetHeight: targetHeight,
                    basemapZoom: basemap.zoom,
                    basemapOriginX: basemap.originWorldX, basemapOriginY: basemap.originWorldY,
                    basemapWidth: basemap.width, basemapHeight: basemap.height,
                    scale: basemap.scaleX, anchorHeight: mapAnchorHeight
                )
                basemapUsable = NiuAmapBasemapContinuityPolicy.canRender(
                    metrics, preloadEnabled: preload,
                    targetWidth: targetWidth, targetHeight: targetHeight)
                partialBasemap = NiuAmapBasemapContinuityPolicy.usesPartial(
                    metrics, preloadEnabled: preload,
                    targetWidth: targetWidth, targetHeight: targetHeight)
                needsBasemapPrefetch = NiuAmapBasemapPrefetchPolicy.needsPrefetch(
                    metrics: metrics, preloadEnabled: preload,
                    speedKmh: snapshot.speedKmh, latitude: currentWGS.latitude,
                    zoom: basemap.zoom, scale: basemap.scaleX,
                    targetWidth: targetWidth, targetHeight: targetHeight)
            } else {
                let usable = overviewBasemapCovers(basemap, current: currentWGS, destination: destinationWGS)
                basemapUsable = usable
                needsBasemapPrefetch = !usable
            }
        } else {
            basemapUsable = false
            needsBasemapPrefetch = true
        }
        let amapBasemapReady = amapConsent && !amapKey.isEmpty
        if !localOnly, needsBasemapPrefetch, amapBasemapReady,
           !amapBasemapInFlight,
           now - amapBasemapLastAttemptAt >= amapBasemapMinimumInterval,
           now >= amapBasemapRetryAfter,
           let plan = makeAmapBasemapPlan(following: following, location: location,
                                          heading: heading, snapshot: snapshot, now: now) {
            requestAmapBasemapIfNeeded(plan: plan, now: now)
        } else if !localOnly, needsBasemapPrefetch, !amapBasemapReady, !amapBasemapFallbackActive {
            onAmapMapDiagnostic?(amapKey.isEmpty && !amapConsent
                ? "高德底图未启用：缺少 Key 与授权，保留路线示意（未发送高德请求）"
                : (amapKey.isEmpty
                    ? "高德底图未启用：缺少 Key，保留路线示意（未发送高德请求）"
                    : "高德底图未启用：尚未授权，保留路线示意（未发送高德请求）"))
        }
        let cachedLocation = lastSnapshotLocation
        let headingClose = !following || lastAmapRenderHeading.map {
            abs(NiuNavigationGeometry.angularDelta(from: $0, to: heading)) < 2
        } ?? false
        let reuseDistance: Double = following ? 0.35 : 8
        let canReuseFrame = !pendingExplicitMapRefresh &&
            (!following || lastMapSpeedText == NiuDashFormatting.speedText(snapshot)) &&
            lastSnapshotBuffer != nil &&
            lastSnapshotWasRoute == routeActive &&
            lastAmapRenderUsedBasemap == basemapUsable &&
            lastAmapRenderPartialBasemap == partialBasemap &&
            cachedLocation.map { location.distance(from: $0) < reuseDistance } == true &&
            headingClose
        if canReuseFrame, let existing = lastSnapshotBuffer {
            let statusKey = mapStatusCacheKey(location: location, snapshot: snapshot)
            if statusKey != lastReuseStatusKey {
                lastReuseStatusKey = statusKey
                let status = routeStatusText(at: location)
                let changed = statusText != status
                statusText = status
                lock.withLock {
                    latestBuffer = existing
                    latestBufferAt = now
                }
                if changed {
                    onStatus?(status)
                    if !isBackgroundExecution {
                        let image = latestImageFromBuffer()
                        onPreviewImage?(image, status)
                    }
                }
            } else {
                lock.withLock {
                    latestBuffer = existing
                    latestBufferAt = now
                }
            }
            return
        }
        let cadence: TimeInterval
        if following {
            cadence = NiuMapCadence.followInterval
        } else {
            cadence = max(1.5, Double(NiuMapCadence.milliseconds(speedKmh: snapshot.speedKmh)) / 1000 * 3)
        }
        guard pendingExplicitMapRefresh || now - lastMapRenderAt >= cadence else { return }
        renderAmapMapFrame(token: token, location: location, snapshot: snapshot, now: now,
                           following: following, heading: heading,
                           currentWGS: currentWGS, destinationWGS: destinationWGS,
                           routeActive: routeActive, basemapUsable: basemapUsable,
                           partialBasemap: partialBasemap)
    }

    private func renderAmapMapFrame(token: UUID, location: CLLocation, snapshot: NiuRideSnapshot, now: TimeInterval,
                                    following: Bool, heading: Double,
                                    currentWGS: NiuGeoPoint, destinationWGS: NiuGeoPoint?,
                                    routeActive: Bool, basemapUsable: Bool,
                                    partialBasemap: Bool) {
        let usedBasemap = basemapUsable ? amapBasemap : nil
        let partial = usedBasemap != nil && partialBasemap
        amapBasemapFallbackActive = usedBasemap == nil
        let previousPartial = lastAmapRenderPartialBasemap
        let previousUsedBasemap = lastAmapRenderUsedBasemap
        if previousPartial != partial || previousUsedBasemap != (usedBasemap != nil) {
            lastAmapRenderPartialBasemap = partial
            if partial {
                onAmapMapDiagnostic?("高德底图局部显示，变换与路线保持一致")
            } else if usedBasemap == nil {
                onAmapMapDiagnostic?("高德底图不可用，保留路线、定位与引导")
            } else {
                onAmapMapDiagnostic?("高德底图完整显示")
            }
        }
        let isDark = mapInterfaceStyle == .dark
        let fallbackColor = mapFallbackBackgroundColor()
        let outputSize = targetSize
        var baseImageForScene: UIImage?
        var drawBase: ((CGContext, UIImage) -> Void)?
        let project: (NiuGeoPoint) -> CGPoint
        if let basemap = usedBasemap {
            baseImageForScene = preparedAmapImage(for: basemap, night: isDark)
            if following {
                let riderWorld = NiuAmapStaticMapProjection.worldPoint(forWGS84: currentWGS, zoom: basemap.zoom)
                    ?? NiuMapProjectedPoint(x: basemap.originWorldX + basemap.width / 2,
                                            y: basemap.originWorldY + basemap.height / 2)
                let anchor = NiuAmapStaticMapProjection.followingAnchor(width: Double(targetSize.width),
                                                                       height: mapAnchorHeight)
                let scale = basemap.scaleX
                let affine = NiuAmapStaticMapProjection.followingAffine(riderWorld: riderWorld,
                                                                       headingDegrees: heading,
                                                                       anchor: anchor, scale: scale)
                let cgAffine = CGAffineTransform(a: CGFloat(affine.a), b: CGFloat(affine.b),
                                                 c: CGFloat(affine.c), d: CGFloat(affine.d),
                                                 tx: CGFloat(affine.tx), ty: CGFloat(affine.ty))
                project = { point in
                    guard let world = NiuAmapStaticMapProjection.worldPoint(forWGS84: point, zoom: basemap.zoom) else {
                        return CGPoint(x: -10000, y: -10000)
                    }
                    let mapped = affine.apply(world)
                    return CGPoint(x: mapped.x, y: mapped.y)
                }
                drawBase = { cg, image in
                    cg.setFillColor(fallbackColor.cgColor)
                    cg.fill(CGRect(origin: .zero, size: outputSize))
                    cg.saveGState()
                    cg.interpolationQuality = .high
                    cg.concatenate(cgAffine)
                    image.draw(in: CGRect(x: basemap.originWorldX, y: basemap.originWorldY,
                                          width: basemap.width, height: basemap.height))
                    cg.restoreGState()
                }
            } else {
                let scale = CGFloat(max(1, mapZoomFactor))
                let visible = mapHUDSize(targetSize)
                let bounds = CGRect(x: visible.width * (1 - scale) / 2, y: visible.height * (1 - scale) / 2,
                                    width: targetSize.width * scale, height: targetSize.height * scale)
                project = { point in
                    guard let world = NiuAmapStaticMapProjection.worldPoint(forWGS84: point, zoom: basemap.zoom) else {
                        return CGPoint(x: -10000, y: -10000)
                    }
                    return CGPoint(x: bounds.minX + CGFloat((world.x - basemap.originWorldX) * basemap.scaleX) * scale,
                                   y: bounds.minY + CGFloat((world.y - basemap.originWorldY) * basemap.scaleY) * scale)
                }
                drawBase = { cg, image in
                    cg.setFillColor(fallbackColor.cgColor)
                    cg.fill(CGRect(origin: .zero, size: outputSize))
                    cg.interpolationQuality = .high
                    image.draw(in: bounds)
                }
            }
        } else if following {
            let zoom = max(1, min(0, mapZoomStep) + NiuAmapStaticMapProjection.followingZoom(
                latitude: currentWGS.latitude,
                targetHeightPixels: Double(targetSize.height),
                speedKmh: snapshot.speedKmh
            ))
            let riderWorld = NiuAmapStaticMapProjection.worldPoint(forWGS84: currentWGS, zoom: zoom)
                ?? NiuMapProjectedPoint(x: 0, y: 0)
            let anchor = NiuAmapStaticMapProjection.followingAnchor(width: Double(targetSize.width),
                                                                   height: mapAnchorHeight)
            let scale = NiuAmapStaticMapProjection.followingPixelsPerWorldPixel(
                latitude: currentWGS.latitude, zoom: zoom,
                targetWidth: Double(targetSize.width), targetHeight: Double(targetSize.height),
                speedKmh: snapshot.speedKmh
            ) * max(1, mapZoomFactor)
            let affine = NiuAmapStaticMapProjection.followingAffine(riderWorld: riderWorld,
                                                                   headingDegrees: heading,
                                                                   anchor: anchor, scale: scale)
            project = { point in
                guard let world = NiuAmapStaticMapProjection.worldPoint(forWGS84: point, zoom: zoom) else {
                    return CGPoint(x: -10000, y: -10000)
                }
                let mapped = affine.apply(world)
                return CGPoint(x: mapped.x, y: mapped.y)
            }
        } else {
            let points = overviewWGS84Points(for: location)
            let visible = mapHUDSize(targetSize)
            let viewport = NiuAmapStaticMapProjection.fittedViewport(
                pointsWGS84: points, width: Double(visible.width),
                height: Double(visible.height), padding: 24
            )
            let cx = Double(visible.width) / 2
            let cy = Double(visible.height) / 2
            let scale = mapZoomFactor
            project = { point in
                guard let viewport, let mapped = viewport.screenPoint(forWGS84: point) else {
                    return CGPoint(x: -10000, y: -10000)
                }
                return CGPoint(x: cx + (mapped.x - cx) * scale, y: cy + (mapped.y - cy) * scale)
            }
        }
        let mapImage = renderMapImage(
            baseImage: baseImageForScene,
            drawBaseImage: drawBase,
            backgroundFill: usedBasemap == nil ? fallbackColor : nil,
            options: routeOptions, selectedIndex: selectedRouteIndex,
            current: currentWGS, destination: destinationWGS,
            progress: following && routeActive ? currentRouteProgress(for: location) : nil,
            following: following, provider: routeServiceProvider, project: project
        )
        let hudModel: NiuNavigationHUDModel?
        let hudSignature: NiuNavigationModelSignature?
        let finalImage: UIImage
        if following, let geometry = routeNavigationGeometry {
            let model = makeNavigationHUDModel(snapshot: snapshot, location: location,
                                                geometry: geometry, now: now)
            hudModel = model
            hudSignature = navigationModelSignature(snapshot: snapshot, location: location, now: now)
            finalImage = model.map { drawNavigationHUD(on: mapImage, model: $0) } ?? mapImage
        } else {
            hudModel = nil
            hudSignature = nil
            finalImage = drawOverviewInfoBoxes(on: mapImage, size: targetSize)
        }
        guard let cgImage = finalImage.cgImage,
              let buffer = NiuPixelBufferRenderer.render(
                image: cgImage, width: Int(targetSize.width), height: Int(targetSize.height)) else { return }
        recordMapDraw(started: now, snapshot: snapshot)
        lastSnapshotLocation = location
        lastSnapshotWasRoute = routeActive
        lastSnapshotBuffer = buffer
        lastNavigationBaseImage = following && routeActive ? mapImage : nil
        lastInfoBoxBaseImage = following && routeActive ? nil : mapImage
        lastNavigationHUDModel = hudModel
        lastNavigationModelSignature = hudSignature
        lastAmapRenderHeading = following ? heading : nil
        lastAmapRenderUsedBasemap = usedBasemap != nil
        pendingExplicitMapRefresh = false
        let status = routeStatusText(at: location)
        statusText = status
        lock.withLock { latestBuffer = buffer; latestBufferAt = now }
        onStatus?(status)
        onFrame?(buffer)
        if !isBackgroundExecution { onPreviewImage?(finalImage, status) }
    }

    /// Convert the source tile once, before rotation, route, markers and HUD.
    private func preparedAmapImage(for basemap: NiuAmapBasemap, night: Bool) -> UIImage {
        if let cached = amapPreparedImage, cached.night == night { return cached.image }
        let image = basemap.image
        // High-density day tiles already have subpixel coverage from downsampling.
        let standardDensity = image.cgImage?.width == Int(basemap.width)
        if !night && !standardDensity { return image }
        guard let source = image.cgImage,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: source.width, height: source.height,
                                  bitsPerComponent: 8, bytesPerRow: source.width * 4, space: space,
                                  bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue),
              let data = ctx.data else { return image }
        ctx.draw(source, in: CGRect(x: 0, y: 0, width: source.width, height: source.height))
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        if night {
            for i in stride(from: 0, to: ctx.bytesPerRow * source.height, by: 4) {
                let rgb = NiuAmapNightPalette.rgb(Int(bytes[i]), Int(bytes[i + 1]), Int(bytes[i + 2]))
                bytes[i] = UInt8(truncatingIfNeeded: rgb >> 16)
                bytes[i + 1] = UInt8(truncatingIfNeeded: rgb >> 8)
                bytes[i + 2] = UInt8(truncatingIfNeeded: rgb)
            }
        }
        if standardDensity {
            let pixels = UnsafeMutableBufferPointer(start: bytes, count: ctx.bytesPerRow * source.height)
            NiuAmapRoadEdges.smooth(pixels, width: source.width, height: source.height,
                                    rowBytes: ctx.bytesPerRow, night: night)
        }
        guard let cg = ctx.makeImage() else { return image }
        let result = UIImage(cgImage: cg, scale: image.scale, orientation: image.imageOrientation)
        amapPreparedImage = (night, result)
        return result
    }

    private func storeOSMTile(_ image: CGImage, for tile: NiuOSMTileCoordinate) {
        osmDecodedTiles[tile] = NiuOSMDayNightTile(day: image, night: nil)
        osmDecodedLRU.removeAll { $0 == tile }
        osmDecodedLRU.append(tile)
        while osmDecodedLRU.count > NiuOSMTilePolicy.maximumDecodedTiles {
            let evicted = osmDecodedLRU.removeFirst()
            osmDecodedTiles.removeValue(forKey: evicted)
        }
    }

    private func osmLiveTile(for tile: NiuOSMTileCoordinate) -> NiuOSMDayNightTile? {
        guard let entry = osmDecodedTiles[tile] else { return nil }
        if let index = osmDecodedLRU.firstIndex(of: tile) {
            osmDecodedLRU.remove(at: index)
            osmDecodedLRU.append(tile)
        }
        return entry
    }

    private func makeOSMNightImage(from source: CGImage) -> CGImage {
        let width = source.width, height = source.height
        guard width > 0, height > 0,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: width, height: height,
                                  bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                                  bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue |
                                      CGImageAlphaInfo.noneSkipLast.rawValue),
              let data = ctx.data else { return source }
        ctx.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        for index in stride(from: 0, to: ctx.bytesPerRow * height, by: 4) {
            let rgb = NiuAmapNightPalette.rgb(Int(bytes[index]), Int(bytes[index + 1]), Int(bytes[index + 2]))
            bytes[index] = UInt8(truncatingIfNeeded: rgb >> 16)
            bytes[index + 1] = UInt8(truncatingIfNeeded: rgb >> 8)
            bytes[index + 2] = UInt8(truncatingIfNeeded: rgb)
        }
        return ctx.makeImage() ?? source
    }

    private func osmNightTile(for tile: NiuOSMTileCoordinate, entry: NiuOSMDayNightTile) -> CGImage {
        if let night = entry.night { return night }
        let night = makeOSMNightImage(from: entry.day)
        if var current = osmDecodedTiles[tile] {
            current.night = night
            osmDecodedTiles[tile] = current
        }
        return night
    }

    private func requestOSMTilesIfNeeded(for plan: NiuOSMViewportPlan, now: TimeInterval) {
        guard isRunning, !previewSuspended, mode == .liveMap, locationAuthorized,
              streetBasemap == .openFreeMap,
              now >= osmBlockedUntil, now >= osmNextRequestAt else { return }
        let sessionToken = generation
        if osmCatalogTemplate == nil {
            guard osmCatalogTask == nil,
                  NiuOSMRequestPolicy.canStart(
                    inFlight: osmTileTasks.count + (osmPrefetchTask != nil ? 1 : 0), now: now,
                    nextRequestAt: osmNextRequestAt, blockedUntil: osmBlockedUntil) else { return }
            let requestGeneration = osmRequestsGeneration
            osmCatalogTask = osmTileClient.loadCatalog(timeout: NiuOSMTilePolicy.requestTimeoutSeconds) { [weak self] result in
                self?.finishOSMCatalogRequest(result: result, requestGeneration: requestGeneration,
                                              sessionToken: sessionToken)
            }
            if osmCatalogTask != nil {
                osmNextRequestAt = now + NiuOSMTilePolicy.minimumRequestIntervalSeconds
            }
            return
        }
        guard let template = osmCatalogTemplate,
              osmTileTasks.count + (osmPrefetchTask != nil ? 1 : 0) < NiuOSMTilePolicy.maximumConcurrentRequests else { return }
        for tile in plan.tiles {
            if osmDecodedTiles[tile] != nil { continue }
            let source = NiuOpenFreeMap.sourceTile(for: tile)
            if osmTileTasks[source] != nil { continue }
            // Reuse the one in-flight lookahead request if the viewport moves into its parent.
            if osmPrefetchTask != nil, osmPrefetchSource == source { continue }
            if let retryAt = osmTileFailures[source], now < retryAt { continue }
            let inFlight = osmTileTasks.count + (osmPrefetchTask != nil ? 1 : 0)
            guard NiuOSMRequestPolicy.canStart(
                inFlight: inFlight, now: now,
                nextRequestAt: osmNextRequestAt, blockedUntil: osmBlockedUntil) else { break }
            let requestGeneration = osmRequestsGeneration
            let task = osmTileClient.fetch(tile, template: template,
                                           timeout: NiuOSMTilePolicy.requestTimeoutSeconds) { [weak self] result in
                self?.finishOSMTileRequest(tile: tile, source: source, result: result,
                                           requestGeneration: requestGeneration, sessionToken: sessionToken)
            }
            guard let task else { continue }
            osmTileTasks[source] = task
            osmCacheMisses += 1
            osmNextRequestAt = now + NiuOSMTilePolicy.minimumRequestIntervalSeconds
        }
    }

    private func osmCurrentPlanHasUndecodedTile(for source: NiuOSMTileCoordinate) -> Bool {
        guard let plan = osmCurrentPlan else { return false }
        return plan.tiles.contains { tile in
            osmDecodedTiles[tile] == nil && NiuOpenFreeMap.sourceTile(for: tile) == source
        }
    }

    private func updateOSMLookahead(for plan: NiuOSMViewportPlan, location: CLLocation,
                                    snapshot: NiuRideSnapshot, progress: NiuRouteProgress?,
                                    routeActive: Bool, now: TimeInterval) {
        let locationValid = snapshot.hasFix && !snapshot.signalLost &&
            location.coordinate.latitude.isFinite && location.coordinate.longitude.isFinite &&
            abs(location.coordinate.latitude) <= 90 && abs(location.coordinate.longitude) <= 180 &&
            location.horizontalAccuracy.isFinite && location.horizontalAccuracy >= 0
        let eligible = NiuOSMPrefetchPlanner.isEligible(
            openFreeMapSelected: streetBasemap == .openFreeMap,
            preloadEnabled: basemapCachePreloadEnabled,
            running: isRunning,
            previewSuspended: previewSuspended,
            mode: mode,
            navigationFollowing: isNavigationFollowing,
            hasSelectedRoute: routeActive && hasSelectedRoute,
            locationAuthorized: locationAuthorized,
            locationValid: locationValid
        )
        guard eligible, let geometry = routeNavigationGeometry, let progress else {
            if osmPrefetchTask != nil || !osmLookaheadTiles.isEmpty || !osmPrefetchFailures.isEmpty {
                cancelOSMPrefetch(clearFailures: true)
            }
            return
        }
        let tiles = NiuOSMPrefetchPlanner.tiles(
            geometry: geometry, progress: progress, viewZoom: plan.zoom)
        osmLookaheadTiles = tiles
        if let source = osmPrefetchSource, !tiles.contains(source),
           !osmCurrentPlanHasUndecodedTile(for: source) {
            cancelOSMPrefetch(clearFailures: false)
        }
        if osmPrefetchFailures.count > 128 {
            osmPrefetchFailures = osmPrefetchFailures.filter { now < $0.value }
        }
    }

    private func requestOSMPrefetchIfIdle(for plan: NiuOSMViewportPlan, now: TimeInterval) {
        guard osmPrefetchTask == nil, osmCatalogTask == nil, !osmLookaheadTiles.isEmpty,
              isRunning, !previewSuspended, mode == .liveMap, locationAuthorized,
              streetBasemap == .openFreeMap, basemapCachePreloadEnabled,
              isNavigationFollowing, hasSelectedRoute,
              let template = osmCatalogTemplate else { return }
        let canWarm = NiuOSMPrefetchPlanner.canWarmVisibleFirst(
            plannedVisibleTiles: plan.tiles,
            decodedVisibleTiles: Set(osmDecodedTiles.keys),
            visibleInFlight: osmTileTasks.count,
            prefetchInFlight: osmPrefetchTask != nil,
            now: now,
            nextRequestAt: osmNextRequestAt,
            blockedUntil: osmBlockedUntil,
            prefetchBlockedUntil: osmPrefetchBlockedUntil
        )
        guard canWarm else { return }
        guard let source = NiuOSMPrefetchPlanner.nextMissingSourceTile(
            in: osmLookaheadTiles,
            isCachedOrDecoded: { tile in
                let source = NiuOpenFreeMap.sourceTile(for: tile)
                return self.osmDecodedTiles[source] != nil ||
                    self.osmTileClient.hasCachedParent(for: source)
            },
            isPending: { tile in
                self.osmTileTasks[NiuOpenFreeMap.sourceTile(for: tile)] != nil
            },
            retryAt: { tile in
                self.osmPrefetchFailures[NiuOpenFreeMap.sourceTile(for: tile)]
            },
            now: now
        ) else { return }
        let requestGeneration = osmRequestsGeneration
        let prefetchGeneration = osmPrefetchGeneration
        let sessionToken = generation
        let task = osmTileClient.fetch(source, template: template,
                                       timeout: NiuOSMTilePolicy.requestTimeoutSeconds) { [weak self] result in
            self?.finishOSMPrefetchRequest(source: source, result: result,
                                           requestGeneration: requestGeneration,
                                           prefetchGeneration: prefetchGeneration,
                                           sessionToken: sessionToken)
        }
        guard let task else { return }
        osmPrefetchTask = task
        osmPrefetchSource = source
        osmNextRequestAt = now + NiuOSMTilePolicy.minimumRequestIntervalSeconds
    }

    private func finishOSMPrefetchRequest(source: NiuOSMTileCoordinate,
                                          result: NiuOSMTileFetchResult,
                                          requestGeneration: Int,
                                          prefetchGeneration: Int,
                                          sessionToken: UUID) {
        guard requestGeneration == osmRequestsGeneration,
              prefetchGeneration == osmPrefetchGeneration,
              osmPrefetchSource == source else { return }
        osmPrefetchTask = nil
        osmPrefetchSource = nil
        guard sessionToken == generation, isRunning, !previewSuspended, mode == .liveMap,
              locationAuthorized, streetBasemap == .openFreeMap, basemapCachePreloadEnabled,
              isNavigationFollowing, hasSelectedRoute else { return }
        let doneNow = clock()
        switch result {
        case .success:
            osmPrefetchConsecutiveFailures = 0
            osmPrefetchBackoff = 0
            osmPrefetchBlockedUntil = 0
            if osmTileClient.hasCachedParent(for: source) {
                osmPrefetchFailures.removeValue(forKey: source)
            } else {
                // Data could not be retained under the LRU/byte cap; never loop on the same parent.
                osmPrefetchFailures[source] = .infinity
                onOsmMapDiagnostic?(CWL("OpenFreeMap 前方底图已下载但本地缓存容量不足，已跳过该区域重复预取"))
            }
        case .failure(let failure):
            if failure.kind == .cancelled { return }
            if failure.statusCode == 429 || failure.statusCode == 403 ||
                failure.kind == .throttled || failure.kind == .forbidden {
                let backoff = NiuOSMRequestPolicy.nextBackoff(current: osmBackoff, statusCode: failure.statusCode)
                osmBackoff = backoff
                let retryAfter = NiuOSMRequestPolicy.retryAfterDelay(
                    header: failure.retryAfterHeader, now: doneNow) ?? 0
                let delay = max(backoff, retryAfter)
                osmBlockedUntil = max(osmBlockedUntil, doneNow + delay)
                osmPrefetchFailures[source] = doneNow + delay
                onOsmMapDiagnostic?(CWL("OpenFreeMap 前方预取触发主机限流：{1}，{2} 秒后重试并优先保留当前视野",
                                          [failure.diagnosticMessage, String(describing: Int(ceil(delay)))]))
            } else {
                osmPrefetchConsecutiveFailures = min(osmPrefetchConsecutiveFailures + 1, 10)
                let backoff = NiuOSMRequestPolicy.nextBackoff(
                    current: osmPrefetchBackoff, statusCode: failure.statusCode)
                osmPrefetchBackoff = backoff
                let delay = max(backoff, 1)
                osmPrefetchBlockedUntil = max(osmPrefetchBlockedUntil, doneNow + delay)
                osmPrefetchFailures[source] = doneNow + delay
                onOsmMapDiagnostic?(CWL("OpenFreeMap 前方瓦片预取失败：{1}，不影响当前视野，预取将在 {2} 秒后重试",
                                          [failure.diagnosticMessage, String(describing: Int(ceil(delay)))]))
            }
        }
        if osmCurrentPlanHasUndecodedTile(for: source) {
            requestImmediateMapRefresh()
        }
    }

    private func finishOSMCatalogRequest(result: Result<String, NiuOSMTileFetchFailure>,
                                         requestGeneration: Int, sessionToken: UUID) {
        guard requestGeneration == osmRequestsGeneration else { return }
        osmCatalogTask = nil
        guard sessionToken == generation, isRunning, !previewSuspended, mode == .liveMap,
              locationAuthorized, streetBasemap == .openFreeMap else { return }
        let doneNow = clock()
        switch result {
        case .success(let template):
            osmCatalogTemplate = template
            osmTileFailures.removeAll()
            osmConsecutiveFailures = 0
            osmBackoff = 0
            osmBlockedUntil = 0
            onOsmMapDiagnostic?("OpenFreeMap 底图目录已获取并复用；按当前视野加载矢量瓦片")
            osmNeedsRedraw = true
            requestImmediateMapRefresh()
        case .failure(let failure):
            if failure.kind == .cancelled { return }
            osmFailures += 1
            osmConsecutiveFailures += 1
            let backoff = NiuOSMRequestPolicy.nextBackoff(current: osmBackoff, statusCode: failure.statusCode)
            osmBackoff = backoff
            let retryAfter = NiuOSMRequestPolicy.retryAfterDelay(
                header: failure.retryAfterHeader, now: doneNow) ?? 0
            let delay = max(backoff, retryAfter)
            osmBlockedUntil = max(osmBlockedUntil, doneNow + delay)
            onOsmMapDiagnostic?("OpenFreeMap 底图目录获取失败：\(failure.diagnosticMessage)，\(Int(ceil(delay))) 秒后重试并保留路线/定位示意")
            osmNeedsRedraw = true
            requestImmediateMapRefresh()
        }
    }

    private func finishOSMTileRequest(tile: NiuOSMTileCoordinate, source: NiuOSMTileCoordinate,
                                      result: NiuOSMTileFetchResult,
                                      requestGeneration: Int, sessionToken: UUID) {
        guard requestGeneration == osmRequestsGeneration else { return }
        osmTileTasks.removeValue(forKey: source)
        guard sessionToken == generation, isRunning, !previewSuspended, mode == .liveMap,
              locationAuthorized, streetBasemap == .openFreeMap else { return }
        let doneNow = clock()
        switch result {
        case .success(let image):
            osmConsecutiveFailures = 0
            osmBackoff = 0
            osmTileFailures.removeValue(forKey: source)
            storeOSMTile(image, for: tile)
            if osmCurrentPlan?.tiles.contains(tile) == true {
                osmNeedsRedraw = true
                requestImmediateMapRefresh()
            }
        case .failure(let failure):
            if failure.kind == .cancelled { return }
            osmFailures += 1
            osmConsecutiveFailures += 1
            if failure.kind == .notFound || failure.statusCode == 404 {
                osmRequestsGeneration += 1
                osmCatalogTask?.cancel()
                osmCatalogTask = nil
                osmTileTasks.values.forEach { $0.cancel() }
                osmTileTasks.removeAll()
                osmTileFailures.removeAll()
                cancelOSMPrefetch(clearFailures: true)
                osmCatalogTemplate = nil
                osmTileClient.invalidateCatalog()
                osmTileClient.clearTileCache()
                clearOSMTileMemory()
                let delay = max(NiuOSMRequestPolicy.nextBackoff(current: 0), 1)
                osmBackoff = delay
                osmBlockedUntil = max(osmBlockedUntil, doneNow + delay)
                onOsmMapDiagnostic?("OpenFreeMap 瓦片版本已更新（HTTP 404），清除旧缓存并重新获取底图目录；\(Int(ceil(delay))) 秒后重试")
                osmNeedsRedraw = true
                requestImmediateMapRefresh()
                return
            }
            let backoff = NiuOSMRequestPolicy.nextBackoff(current: osmBackoff, statusCode: failure.statusCode)
            osmBackoff = backoff
            let retryAfter = NiuOSMRequestPolicy.retryAfterDelay(
                header: failure.retryAfterHeader, now: doneNow) ?? 0
            let delay = max(backoff, retryAfter)
            osmBlockedUntil = max(osmBlockedUntil, doneNow + delay)
            osmTileFailures[source] = doneNow + delay
            onOsmMapDiagnostic?("\(failure.diagnosticMessage)，\(Int(ceil(delay))) 秒后重试并先保留路线/定位示意")
            if osmCurrentPlan?.tiles.contains(tile) == true {
                osmNeedsRedraw = true
                requestImmediateMapRefresh()
            }
        }
    }

    private func handleOSMMapTick(token: UUID, location: CLLocation, now: TimeInterval, localOnly: Bool) {
        guard token == generation, isRunning, !previewSuspended, mode == .liveMap,
              locationAuthorized, streetBasemap == .openFreeMap else { return }
        let snapshot = currentSnapshot
        let routeActive = hasSelectedRoute
        let following = (isNavigationFollowing && routeActive) || alignLiveLocation
        let currentWGS = NiuGeoPoint(latitude: location.coordinate.latitude,
                                     longitude: location.coordinate.longitude)
        let destinationWGS = displayDestinationWGS
        let progress = following && routeActive ? currentRouteProgress(for: location) : nil
        let heading = following && routeActive ? navigationHeading(for: location, progress: progress) : 0
        let width = Double(max(1, targetSize.width))
        let height = Double(max(1, targetSize.height))
        let plan: NiuOSMViewportPlan?
        if following {
            plan = NiuOSMViewportPlanner.following(
                location: currentWGS, headingDegrees: heading, speedKmh: snapshot.speedKmh,
                targetWidth: width, targetHeight: height, zoomStep: mapZoomStep, anchorHeight: mapAnchorHeight)
        } else {
            plan = NiuOSMViewportPlanner.overview(
                pointsWGS84: overviewWGS84Points(for: location),
                targetWidth: width, targetHeight: height, zoomStep: mapZoomStep, padding: 24,
                visibleHeight: Double(mapHUDSize(targetSize).height))
        }
        guard let plan else {
            if following, routeActive { refreshNavigationHUDIfNeeded() }
            return
        }
        // A fix can reuse decoded tiles. Only the regular tick advances the
        // request plan, so a new GPS callback never starts extra downloads.
        if localOnly {
            guard plan.tiles == osmPlannedTiles else { return }
        } else {
            let previousTiles = Set(osmPlannedTiles)
            if plan.tiles != osmPlannedTiles {
                let newTiles = plan.tiles.filter { !previousTiles.contains($0) }
                osmPlannedTiles = plan.tiles
                for tile in newTiles where osmDecodedTiles[tile] != nil { osmCacheHits += 1 }
                osmNeedsRedraw = true
            }
            osmCurrentPlan = plan
            if osmTileFailures.count > 128 {
                osmTileFailures = osmTileFailures.filter { now < $0.value }
            }
            let lookaheadProgress = isNavigationFollowing && routeActive ? progress : nil
            updateOSMLookahead(for: plan, location: location, snapshot: snapshot,
                               progress: lookaheadProgress, routeActive: routeActive, now: now)
            requestOSMTilesIfNeeded(for: plan, now: now)
            requestOSMPrefetchIfIdle(for: plan, now: now)
        }
        let isNight = mapInterfaceStyle == .dark
        let moved = lastOSMRenderLocation.map {
            $0.distance(from: location) >= (following ? 0.35 : 1.0)
        } ?? true
        let headingChanged = following && routeActive &&
            (lastOSMRenderHeading.map {
                abs(NiuNavigationGeometry.angularDelta(from: $0, to: heading)) >= 0.75
            } ?? true)
        let stateChanged = osmNeedsRedraw || pendingExplicitMapRefresh ||
            lastOSMRenderZoom != plan.zoom ||
            lastOSMRenderRouteRevision != routeGeometryRevision ||
            lastOSMRenderFollowing != following ||
            lastOSMRenderNight != isNight
        let cadence = following ? NiuMapCadence.followInterval
            : max(0.5, Double(NiuMapCadence.milliseconds(speedKmh: snapshot.speedKmh)) / 1000 * 2)
        let canRender = stateChanged || now - lastMapRenderAt >= cadence
        guard canRender else {
            if following, routeActive { refreshNavigationHUDIfNeeded() }
            return
        }
        let speedChanged = following && lastMapSpeedText != NiuDashFormatting.speedText(snapshot)
        guard stateChanged || moved || headingChanged || speedChanged || now - lastMapRenderAt >= max(cadence, 1.0) else {
            if following, routeActive { refreshNavigationHUDIfNeeded() }
            return
        }
        renderOSMMapFrame(token: token, location: location, snapshot: snapshot, now: now,
                          plan: plan, following: following, heading: heading,
                          routeActive: routeActive, currentWGS: currentWGS,
                          destinationWGS: destinationWGS)
    }

    private func renderOSMMapFrame(token: UUID, location: CLLocation, snapshot: NiuRideSnapshot, now: TimeInterval,
                                   plan: NiuOSMViewportPlan, following: Bool, heading: Double,
                                   routeActive: Bool, currentWGS: NiuGeoPoint,
                                   destinationWGS: NiuGeoPoint?) {
        guard token == generation, isRunning, !previewSuspended, mode == .liveMap,
              locationAuthorized, streetBasemap == .openFreeMap else { return }
        let isNight = mapInterfaceStyle == .dark
        var visible: [(NiuOSMTilePlacement, UIImage)] = []
        visible.reserveCapacity(plan.placements.count)
        for placement in plan.placements {
            guard let entry = osmLiveTile(for: placement.tile) else { continue }
            let cgImage = isNight ? osmNightTile(for: placement.tile, entry: entry) : entry.day
            visible.append((placement, UIImage(cgImage: cgImage, scale: 1, orientation: .up)))
        }
        let displayed = visible.count
        let planned = plan.placements.count
        let phase = NiuOSMBasemapStatePolicy.phase(
            active: true, displayedTiles: displayed, plannedTiles: planned,
            inFlight: osmTileTasks.count + (osmCatalogTask != nil ? 1 : 0), blocked: now < osmBlockedUntil,
            hasFailed: osmConsecutiveFailures > 0)
        osmDisplayPhase = phase
        osmLastDisplayedTileCount = displayed
        osmLastPlannedTileCount = planned
        if osmLastDiagnosticPhase != phase {
            osmLastDiagnosticPhase = phase
            let message: String
            switch phase {
            case .loading:
                message = CWL("OpenFreeMap 底图加载中：先显示路线与定位示意")
            case .ready:
                message = CWL("OpenFreeMap 底图已就绪（{1}/{2} 张瓦片）", [String(describing: displayed), String(describing: planned)])
            case .partial:
                message = CWL("OpenFreeMap 底图部分可用（{1}/{2} 张瓦片），其余继续加载", [String(describing: displayed), String(describing: planned)])
            case .unavailable:
                message = CWL("OpenFreeMap 底图暂不可用：保留路线、定位与引导")
            case .inactive:
                message = CWL("OpenFreeMap 底图未启用")
            }
            onOsmMapDiagnostic?(message)
        }
        let outputSize = targetSize
        let fallbackColor = mapFallbackBackgroundColor()
        let tileSize = CGFloat(NiuOSMTilePolicy.tileSize)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let baseImage = UIGraphicsImageRenderer(size: outputSize, format: format).image { rendererContext in
            let cg = rendererContext.cgContext
            cg.setFillColor(fallbackColor.cgColor)
            cg.fill(CGRect(origin: .zero, size: outputSize))
            guard !visible.isEmpty else { return }
            cg.interpolationQuality = .high
            let t = plan.transform
            let cgAffine = CGAffineTransform(a: CGFloat(t.a), b: CGFloat(t.b),
                                             c: CGFloat(t.c), d: CGFloat(t.d),
                                             tx: CGFloat(t.tx), ty: CGFloat(t.ty))
            cg.saveGState()
            cg.concatenate(cgAffine)
            for (placement, image) in visible {
                let worldX = CGFloat(placement.column) * tileSize
                let worldY = CGFloat(placement.row) * tileSize
                image.draw(in: CGRect(x: worldX, y: worldY, width: tileSize, height: tileSize))
            }
            cg.restoreGState()
        }
        let project: (NiuGeoPoint) -> CGPoint = { point in
            guard let mapped = plan.screenPoint(forWGS84: point) else {
                return CGPoint(x: -10000, y: -10000)
            }
            return CGPoint(x: mapped.x, y: mapped.y)
        }
        let mapImage = renderMapImage(
            baseImage: baseImage,
            drawBaseImage: { cg, image in
                cg.interpolationQuality = .high
                image.draw(in: CGRect(origin: .zero, size: outputSize))
            },
            backgroundFill: nil,
            options: routeOptions, selectedIndex: selectedRouteIndex,
            current: currentWGS, destination: destinationWGS,
            progress: following && routeActive ? currentRouteProgress(for: location) : nil,
            following: following, provider: routeServiceProvider, project: project
        )
        let hudModel: NiuNavigationHUDModel?
        let hudSignature: NiuNavigationModelSignature?
        let finalImage: UIImage
        if following, let geometry = routeNavigationGeometry {
            let model = makeNavigationHUDModel(snapshot: snapshot, location: location,
                                                geometry: geometry, now: now)
            hudModel = model
            hudSignature = navigationModelSignature(snapshot: snapshot, location: location, now: now)
            finalImage = model.map { drawNavigationHUD(on: mapImage, model: $0) } ?? drawOpenFreeMapAttribution(on: mapImage)
        } else {
            hudModel = nil
            hudSignature = nil
            finalImage = drawOverviewInfoBoxes(on: mapImage, size: outputSize)
        }
        guard let cgImage = finalImage.cgImage,
              let buffer = NiuPixelBufferRenderer.render(
                image: cgImage, width: Int(targetSize.width), height: Int(targetSize.height)) else { return }
        recordMapDraw(started: now, snapshot: snapshot)
        lastSnapshotLocation = location
        lastSnapshotWasRoute = routeActive
        lastSnapshotBuffer = buffer
        lastNavigationBaseImage = following && routeActive ? mapImage : nil
        lastInfoBoxBaseImage = following && routeActive ? nil : mapImage
        lastNavigationHUDModel = hudModel
        lastNavigationModelSignature = hudSignature
        lastOSMRenderLocation = location
        lastOSMRenderHeading = following ? heading : nil
        lastOSMRenderZoom = plan.zoom
        lastOSMRenderRouteRevision = routeGeometryRevision
        lastOSMRenderFollowing = following
        lastOSMRenderNight = isNight
        osmNeedsRedraw = false
        pendingExplicitMapRefresh = false
        lastReuseStatusKey = nil
        let status = routeStatusText(at: location)
        statusText = status
        lock.withLock { latestBuffer = buffer; latestBufferAt = now }
        onStatus?(status)
        onFrame?(buffer)
        if !isBackgroundExecution { onPreviewImage?(finalImage, status) }
    }

    private func mapTick(token: UUID) {
        guard token == generation, isRunning, !previewSuspended, mode == .liveMap else { return }
        requestWeatherIfNeeded()
        let effectiveStyle = effectiveMapInterfaceStyle()
        if effectiveStyle != mapInterfaceStyle {
            mapInterfaceStyle = effectiveStyle
            invalidateMapAppearanceForExplicitRefresh()
        }
        if streetBasemap == .amap {
            refreshNavigationHUDIfNeeded()
        }
        stopVoiceIfStaleOrInactive()
        refreshStaleStatusIfNeeded()
        guard locationAuthorized else { return }
        guard let location = mapDisplayLocation else { return }
        let stale = latestLocation == nil || !currentSnapshot.hasFix || currentSnapshot.signalLost
        if showingLastMapPosition != stale {
            showingLastMapPosition = stale
            redrawCurrentMapInfoBoxes()
        }
        drawMap(token: token, location: location, now: clock(), localOnly: false)
    }

    private func drawMap(token: UUID, location: CLLocation, now: TimeInterval, localOnly: Bool) {
        guard token == generation, isRunning, !previewSuspended, mode == .liveMap, locationAuthorized else { return }
        if streetBasemap == .amap {
            handleAmapMapTick(token: token, location: location, now: now, localOnly: localOnly)
        } else if streetBasemap == .openFreeMap {
            handleOSMMapTick(token: token, location: location, now: now, localOnly: localOnly)
        }
    }

    private func mapStatusCacheKey(location: CLLocation, snapshot: NiuRideSnapshot) -> String {
        "\(location.coordinate.latitude)|\(location.coordinate.longitude)|\(location.timestamp.timeIntervalSince1970)|\(snapshot.hasFix)|\(snapshot.signalLost)|\(hasSelectedRoute)|\(routeInFlight)|\(rerouteInFlight)|\(routeGeometryRevision)|\(isNavigationFollowing)|\(offRouteReplanThreshold.rawValue)|\(routeServiceProvider.rawValue)|\(amapBasemapFallbackActive)|\(routeFailureMessage ?? "")|\(replanStatusMessage ?? "")|\(destination?.name ?? "")"
    }

    private func navigationHeading(for location: CLLocation, progress: NiuRouteProgress?) -> Double {
        let snapshot = currentSnapshot
        let fresh = snapshot.hasFix && !snapshot.signalLost
        let moving = (snapshot.speedKmh ?? 0) >= 2.0
        let courseAccuracy = location.courseAccuracy
        let candidate: Double?
        if fresh, moving, location.course.isFinite, location.course >= 0, location.course <= 360,
           courseAccuracy.isFinite, courseAccuracy >= 0, courseAccuracy <= 30 {
            candidate = location.course
        } else if let bearing = progress?.segmentBearingDegrees, bearing.isFinite {
            candidate = bearing
        } else {
            candidate = lastNavigationHeadingDegrees
        }
        guard let candidate else {
            lastNavigationHeadingDegrees = 0
            return 0
        }
        let resolved = NiuNavigationGeometry.resolvedHeading(previous: lastNavigationHeadingDegrees,
                                                             candidate: candidate)
        lastNavigationHeadingDegrees = resolved
        return resolved
    }

    private func navigationModelSignature(snapshot: NiuRideSnapshot, location: CLLocation, now: TimeInterval) -> NiuNavigationModelSignature {
        NiuNavigationModelSignature(
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude,
            fixTimestamp: location.timestamp.timeIntervalSince1970,
            displaySpeed: snapshot.displaySpeed,
            hasFix: snapshot.hasFix,
            signalLost: snapshot.signalLost,
            minute: Int(now / 60),
            isDark: mapInterfaceStyle == .dark,
            routeRevision: routeGeometryRevision,
            replanMessage: replanStatusMessage,
            offRouteLimit: offRouteDistanceLimit,
            weatherSymbolName: mapWeatherSlot.report.map { niuWeatherSymbolName(for: $0.condition) },
            weatherTemperature: mapWeatherSlot.report.flatMap { niuWeatherTemperatureText($0.display.temperature) },
            etaMinutes: navigationEtaAnchor.map { NiuRouteEtaPresentation.display(anchor: $0, now: now).minutes },
            etaDeadline: navigationEtaAnchor?.deadlineEpochSeconds,
            etaRemainingMeters: navigationEtaAnchor?.remainingMeters
        )
    }

    private func refreshNavigationHUDIfNeeded(force: Bool = false) {
        guard isNavigationFollowing, let baseImage = lastNavigationBaseImage,
              let location = mapDisplayLocation, let geometry = routeNavigationGeometry else { return }
        let snapshot = currentSnapshot
        let now = clock()
        let signature = navigationModelSignature(snapshot: snapshot, location: location, now: now)
        if !force && signature == lastNavigationModelSignature { return }
        guard let model = makeNavigationHUDModel(snapshot: snapshot, location: location, geometry: geometry, now: now) else {
            return
        }
        lastNavigationModelSignature = signature
        if !force, let lastNavigationHUDModel, lastNavigationHUDModel == model { return }
        self.lastNavigationHUDModel = model
        let image = drawNavigationHUD(on: baseImage, model: model)
        guard let cgImage = image.cgImage,
              let buffer = NiuPixelBufferRenderer.render(
                image: cgImage, width: Int(targetSize.width), height: Int(targetSize.height)) else { return }
        lastSnapshotBuffer = buffer
        lock.withLock { latestBuffer = buffer; latestBufferAt = now }
        onFrame?(buffer)
        if !isBackgroundExecution { onPreviewImage?(image, statusText) }
    }

    private var mapInfoBoxColors: NiuMapInfoBoxColors {
        .palette(night: mapInterfaceStyle == .dark)
    }

    private func drawInfoBox(_ path: UIBezierPath, in cg: CGContext, colors: NiuMapInfoBoxColors) {
        let alpha = CGFloat(NiuMapInfoBoxSettings.backgroundAlpha(forTransparencyPercent: mapInfoBoxTransparencyPercent))
        guard alpha > 0 else { return }
        cg.saveGState()
        niuDashColor(colors.background, alpha: alpha).setFill()
        path.fill()
        niuDashColor(colors.text, alpha: min(0.22, alpha)).setStroke()
        path.lineWidth = 1
        path.stroke()
        cg.restoreGState()
    }

    /// Instant local redraw on transparency changes: no snapshot requests, backoff reset, navigation stop or cache loss.
    private func redrawCurrentMapInfoBoxes() {
        guard isRunning, !previewSuspended, mode == .liveMap else { return }
        if isNavigationFollowing {
            guard routeNavigationGeometry != nil else { return }
            refreshNavigationHUDIfNeeded(force: true)
            return
        }
        guard let baseImage = lastInfoBoxBaseImage else { return }
        let image = drawOverviewInfoBoxes(on: baseImage, size: targetSize)
        guard let cgImage = image.cgImage,
              let buffer = NiuPixelBufferRenderer.render(
                image: cgImage, width: Int(targetSize.width), height: Int(targetSize.height)) else { return }
        lastSnapshotBuffer = buffer
        let now = clock()
        lock.withLock { latestBuffer = buffer; latestBufferAt = now }
        onFrame?(buffer)
        if !isBackgroundExecution { onPreviewImage?(image, statusText) }
    }

    private func makeNavigationHUDModel(snapshot: NiuRideSnapshot, location: CLLocation,
                                        geometry: NiuRouteGeometry, now: TimeInterval) -> NiuNavigationHUDModel? {
        let point = NiuGeoPoint(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude)
        guard point.latitude.isFinite, point.longitude.isFinite, abs(point.latitude) <= 90, abs(point.longitude) <= 180 else {
            return nil
        }
        let progress = currentRouteProgress(for: location)
        let stale = !snapshot.hasFix || snapshot.signalLost
        let offRoute = progress.map {
            NiuRouteWarningPolicy.isOffRoute(following: isNavigationFollowing, progress: $0,
                                             threshold: offRouteDistanceLimit)
        } ?? false
        let fraction = navigationProgress.displayedFraction(
            rawFraction: progress?.fraction,
            onRoute: !stale && !offRoute && !(progress?.isDegenerate ?? true)
        )
        let speedText = snapshot.displaySpeed
        let isDark = mapInterfaceStyle == .dark
        let mapWeather = mapWeatherSlot.report?.display
        let weatherSymbol = mapWeather.map { niuWeatherSymbolName(for: $0.condition) }
        let weatherTemperature = mapWeather.flatMap { niuWeatherTemperatureText($0.temperature) }
        let display = routeRemainingDisplay(progress: progress, geometry: geometry, now: now)
        let etaArrival: String?
        let etaMinutes: String?
        let etaDistance: String?
        if let minutes = display.minutes, display.arrival != "--" {
            etaArrival = display.estimated ? CWL("约{1}", [String(describing: (display.arrival))]) : display.arrival
            etaMinutes = display.estimated ? CWL("约{1}", [String(describing: (minutes))]) : "\(minutes)"
            etaDistance = display.km
        } else {
            etaArrival = nil
            etaMinutes = nil
            etaDistance = nil
        }
        if stale {
            return NiuNavigationHUDModel(speedText: speedText, symbolName: "exclamationmark.triangle.fill",
                                         distanceText: nil, instructionText: CWL("GPS 信号弱 · 显示上次定位"),
                                         isWarning: true, progressFraction: fraction,
                                         pillText: CWL("等待定位"), isDark: isDark,
                                         etaArrivalText: etaArrival, etaMinutesText: etaMinutes,
                                         etaDistanceText: etaDistance,
                                         weatherSymbolName: weatherSymbol, weatherTemperature: weatherTemperature)
        }
        if offRoute {
            let warning = replanStatusMessage ?? CWL("已偏离路线，请沿路线骑行")
            let pill = rerouteInFlight ? CWL("重新规划中") : (replanStatusMessage != nil ? CWL("请沿原路线") : CWL("已偏离路线"))
            return NiuNavigationHUDModel(speedText: speedText, symbolName: "exclamationmark.triangle.fill",
                                         distanceText: nil, instructionText: warning,
                                         isWarning: true, progressFraction: fraction,
                                         pillText: pill, isDark: isDark,
                                         etaArrivalText: etaArrival, etaMinutesText: etaMinutes,
                                         etaDistanceText: etaDistance,
                                         weatherSymbolName: weatherSymbol, weatherTemperature: weatherTemperature)
        }
        let pillText = etaArrival != nil && etaMinutes != nil && etaDistance != nil
            ? "" : CWL("用时未知 · {1} km", [String(describing: (display.km))])
        if let traveled = progress?.traveledMeters,
           let maneuver = geometry.upcomingManeuver(traveledMeters: traveled) {
            return NiuNavigationHUDModel(speedText: speedText,
                                         symbolName: navigationSymbolName(for: maneuver.direction),
                                         distanceText: maneuver.distanceText,
                                         instructionText: maneuver.instruction, isWarning: false,
                                         progressFraction: fraction, pillText: pillText, isDark: isDark,
                                         etaArrivalText: etaArrival, etaMinutesText: etaMinutes,
                                         etaDistanceText: etaDistance,
                                         weatherSymbolName: weatherSymbol, weatherTemperature: weatherTemperature)
        }
        return NiuNavigationHUDModel(speedText: speedText,
                                     symbolName: navigationSymbolName(for: .destination),
                                     distanceText: formatNavigationDistance(display.remainingMeters),
                                     instructionText: CWL("到达目的地"), isWarning: false,
                                     progressFraction: fraction, pillText: pillText, isDark: isDark,
                                     etaArrivalText: etaArrival, etaMinutesText: etaMinutes,
                                     etaDistanceText: etaDistance,
                                     weatherSymbolName: weatherSymbol, weatherTemperature: weatherTemperature)
    }

    private func navigationSymbolName(for direction: NiuManeuverDirection) -> String {
        switch direction {
        case .left: return "arrow.turn.up.left"
        case .right: return "arrow.turn.up.right"
        case .slightLeft: return "arrow.up.left"
        case .slightRight: return "arrow.up.right"
        case .leftBack: return "arrow.down.left"
        case .rightBack: return "arrow.down.right"
        case .straight: return "arrow.up"
        case .uTurn: return "arrow.uturn.backward"
        case .rightUTurn: return "arrow.uturn.forward"
        case .roundaboutEntry: return "arrow.clockwise"
        case .roundaboutExit: return "arrow.up.right"
        case .roundaboutLeft: return "arrow.counterclockwise"
        case .roundaboutRight: return "arrow.clockwise"
        case .roundaboutStraight: return "arrow.up"
        case .roundaboutUTurn: return "arrow.uturn.backward"
        case .tunnel: return "road.lanes"
        case .crosswalk: return "figure.walk"
        case .destination: return "flag.fill"
        case .unknown: return "location.circle"
        }
    }

    private func formatNavigationDistance(_ meters: Double) -> String {
        let value = max(0, meters.isFinite ? meters : 0)
        if value >= 1000 {
            return String(format: CWL("%.1f 公里"), value / 1000)
        }
        return String(format: CWL("%.0f 米"), value.rounded())
    }

    private func currentRouteProgress(for location: CLLocation) -> NiuRouteProgress? {
        guard let geometry = routeNavigationGeometry else { return nil }
        let key = NiuNavigationProgressKey(latitude: location.coordinate.latitude,
                                           longitude: location.coordinate.longitude,
                                           routeRevision: routeGeometryRevision)
        if key == cachedNavigationProgressKey { return cachedNavigationProgress }
        let progress = geometry.progress(at: NiuGeoPoint(latitude: key.latitude, longitude: key.longitude))
        cachedNavigationProgressKey = key
        cachedNavigationProgress = progress
        return progress
    }

    private func routeRemainingDisplay(progress: NiuRouteProgress?, geometry: NiuRouteGeometry,
                                       now: TimeInterval) -> (remainingMeters: Double, km: String, minutes: Int?, arrival: String, estimated: Bool) {
        let option = selectedRouteOption
        let estimated = option.map(NiuRouteEtaPresentation.usesDistanceEstimate) ?? true
        if isNavigationFollowing {
            if let anchor = navigationEtaAnchor {
                let display = NiuRouteEtaPresentation.display(anchor: anchor, now: now)
                return (display.remainingMeters, display.km, display.minutes, display.arrival, display.estimated)
            }
            let fallbackMeters = progress?.remainingMeters ?? geometry.totalMeters
            let meters = fallbackMeters.isFinite ? max(0, fallbackMeters) : 0
            return (meters, String(format: "%.1f", meters / 1000), nil, "--", estimated)
        }
        // Preview always presents the full route overview, never a misleading partial remainder.
        let remainingMeters = geometry.totalMeters
        let safeRemaining = remainingMeters.isFinite ? max(0, remainingMeters) : 0
        let km = String(format: "%.1f", safeRemaining / 1000)
        guard let remainingSeconds = NiuRouteEtaPresentation.remainingDurationSeconds(
            option: option, geometry: geometry, remainingMeters: safeRemaining,
            speedKmh: NiuRouteEtaEstimator.defaultSpeedKmh),
              remainingSeconds.isFinite, remainingSeconds >= 0 else {
            return (remainingMeters, km, nil, "--", estimated)
        }
        let minutes = max(1, Int((remainingSeconds / 60).rounded()))
        let arrivalDate = Date(timeIntervalSince1970: now + remainingSeconds)
        let components = Calendar.current.dateComponents([.hour, .minute], from: arrivalDate)
        let arrival = String(format: "%02d:%02d", components.hour ?? 0, components.minute ?? 0)
        return (remainingMeters, km, minutes, arrival, estimated)
    }

    /// Real NIU navigation prompt fields for the currently followed BLE map route.
    /// Mirrors the map HUD semantics: turn, next-step distance, progress, remaining
    /// distance (10 m units), local arrival clock and next road name.
    func currentBLENavigationPrompt(now: Date = Date()) -> NiuBLENavigationPrompt? {
        guard isNavigationFollowing, let geometry = routeNavigationGeometry,
              let location = latestLocation else { return nil }
        let nowInterval = now.timeIntervalSince1970
        let progress = currentRouteProgress(for: location)
        let snapshot = currentSnapshot
        let stale = !snapshot.hasFix || snapshot.signalLost
        let offRoute = progress.map {
            NiuRouteWarningPolicy.isOffRoute(following: isNavigationFollowing, progress: $0,
                                             threshold: offRouteDistanceLimit)
        } ?? false
        let fraction = navigationProgress.displayedFraction(
            rawFraction: progress?.fraction,
            onRoute: !stale && !offRoute && !(progress?.isDegenerate ?? true)
        )
        let remainingMeters = max(0, progress?.remainingMeters ?? geometry.totalMeters)
        let maneuver = progress.flatMap { geometry.upcomingManeuver(traveledMeters: $0.traveledMeters) }
        func fallbackTurnCode(_ direction: NiuManeuverDirection) -> Int {
            switch direction {
            case .left: return NiuInstrumentTurnCode.left
            case .right: return NiuInstrumentTurnCode.right
            case .slightLeft: return NiuInstrumentTurnCode.slightLeft
            case .slightRight: return NiuInstrumentTurnCode.slightRight
            case .leftBack: return NiuInstrumentTurnCode.leftBack
            case .rightBack: return NiuInstrumentTurnCode.rightBack
            case .straight: return NiuInstrumentTurnCode.straight
            case .uTurn: return NiuInstrumentTurnCode.uTurn
            case .rightUTurn: return NiuInstrumentTurnCode.rightUTurn
            case .roundaboutEntry: return NiuInstrumentTurnCode.enterRoundabout
            case .roundaboutExit: return NiuInstrumentTurnCode.exitRoundabout
            case .roundaboutLeft: return NiuInstrumentTurnCode.roundaboutLeft
            case .roundaboutRight: return NiuInstrumentTurnCode.roundaboutRight
            case .roundaboutStraight: return NiuInstrumentTurnCode.roundaboutStraight
            case .roundaboutUTurn: return NiuInstrumentTurnCode.roundaboutUTurn
            case .tunnel: return NiuInstrumentTurnCode.tunnel
            case .crosswalk: return NiuInstrumentTurnCode.crosswalk
            case .destination: return NiuInstrumentTurnCode.arrive
            case .unknown: return NiuInstrumentTurnCode.straight
            }
        }
        let hasSteps = geometry.steps.contains { !$0.cue.text.isEmpty }
        var turnCode: Int
        if let maneuver {
            turnCode = NiuInstrumentTurnCode.forInstruction(maneuver.instruction)
                ?? fallbackTurnCode(maneuver.direction)
        } else if hasSteps {
            turnCode = NiuInstrumentTurnCode.arrive
        } else {
            turnCode = NiuInstrumentTurnCode.straight
        }
        let rawDistance = max(0, maneuver?.distanceMeters ?? remainingMeters)
        let distanceMeters = min(65_535, Int((rawDistance.isFinite ? rawDistance : 0).rounded()))
        if turnCode == NiuInstrumentTurnCode.arrive && distanceMeters == 0 {
            turnCode = NiuInstrumentTurnCode.arrived
        }
        let progressPercent = Int((min(1, max(0, fraction.isFinite ? fraction : 0)) * 100).rounded())
        let display = routeRemainingDisplay(progress: progress, geometry: geometry, now: nowInterval)
        var etaHour = 0
        var etaMinute = 0
        let parts = display.arrival.split(separator: ":")
        if parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]),
           (0...23).contains(h), (0...59).contains(m) {
            etaHour = h
            etaMinute = m
        } else {
            let seconds = NiuRouteEtaPresentation.remainingDurationSeconds(
                option: selectedRouteOption, geometry: geometry,
                remainingMeters: remainingMeters,
                speedKmh: NiuRouteEtaEstimator.defaultSpeedKmh) ?? 0
            let arrival = Date(timeIntervalSince1970: nowInterval + max(0, seconds))
            let comps = Calendar.current.dateComponents([.hour, .minute], from: arrival)
            etaHour = comps.hour ?? 0
            etaMinute = comps.minute ?? 0
        }
        let maneuverRoad = maneuver?.roadName.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let road = !maneuverRoad.isEmpty ? maneuverRoad
            : (selectedRouteOption?.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
        let remainDecametres = min(65_535, Int(floor(max(0, remainingMeters) / 10)))
        return NiuBLENavigationPrompt(turnCode: turnCode,
                                      distanceMeters: distanceMeters,
                                      progressPercent: progressPercent,
                                      remainDecametres: remainDecametres,
                                      etaHour: etaHour,
                                      etaMinute: etaMinute,
                                      roadName: road)
    }

    private func routeEndpointDistance(from location: CLLocation, geometry: NiuRouteGeometry) -> Double? {
        guard let endpoint = geometry.points.last else { return nil }
        return NiuNavigationGeometry.distanceMeters(
            from: NiuGeoPoint(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude),
            to: endpoint
        )
    }

    func routeDisplaySummary() -> NiuIndependentRouteSummary? {
        guard isRunning, mode == .liveMap, hasSelectedRoute else { return nil }
        let rawName = destination?.name ?? destination?.placemark.name
        let trimmedName = rawName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let destinationName = trimmedName?.isEmpty == false ? trimmedName : nil
        let snapshot = currentSnapshot
        let stale = !snapshot.hasFix || snapshot.signalLost
        let plannedSummary: (String?) -> NiuIndependentRouteSummary = { [self] warning in
            guard let geometry = self.routeNavigationGeometry else {
                return NiuIndependentRouteSummary(destinationName: destinationName,
                                                  remainingKm: "--", remainingMinutes: "--", arrivalTime: "--",
                                                  warning: warning)
            }
            let totalMeters = geometry.totalMeters
            let speed = NiuRouteEtaEstimator.defaultSpeedKmh
            let duration: TimeInterval?
            if let option = self.selectedRouteOption {
                duration = NiuRouteEtaPresentation.optionDurationSeconds(option, speedKmh: speed)
            } else {
                duration = NiuRouteEtaEstimator.estimatedDurationSeconds(distanceMeters: totalMeters, speedKmh: speed)
            }
            let km = String(format: "%.1f km", max(0, totalMeters) / 1000)
            guard let duration, duration.isFinite, duration > 0 else {
                return NiuIndependentRouteSummary(destinationName: destinationName,
                                                  remainingKm: km, remainingMinutes: "--",
                                                  arrivalTime: "--", warning: warning)
            }
            let estimated = self.selectedRouteOption.map(NiuRouteEtaPresentation.usesDistanceEstimate) ?? true
            let minutes = max(1, Int((duration / 60).rounded()))
            let arrivalDate = Date(timeIntervalSince1970: self.clock() + duration)
            let components = Calendar.current.dateComponents([.hour, .minute], from: arrivalDate)
            let arrival = String(format: "%02d:%02d", components.hour ?? 0, components.minute ?? 0)
            return NiuIndependentRouteSummary(destinationName: destinationName,
                                              remainingKm: km,
                                              remainingMinutes: estimated ? CWL("约 {1} 分钟", [String(describing: (minutes))]) : CWL("{1} 分钟", [String(describing: (minutes))]),
                                              arrivalTime: estimated ? CWL("约 {1} 到达", [String(describing: (arrival))]) : CWL("{1} 到达", [String(describing: (arrival))]),
                                              warning: warning)
        }
        func summary(display: (remainingMeters: Double, km: String, minutes: Int?, arrival: String, estimated: Bool),
                     warning: String?) -> NiuIndependentRouteSummary {
            let minutesText = display.minutes.map { display.estimated ? CWL("约 {1} 分钟", [String(describing: ($0))]) : CWL("{1} 分钟", [String(describing: ($0))]) } ?? "--"
            let arrivalText = display.minutes.map { _ in
                display.estimated ? CWL("约 {1} 到达", [String(describing: (display.arrival))]) : CWL("{1} 到达", [String(describing: (display.arrival))])
            } ?? "--"
            return NiuIndependentRouteSummary(destinationName: destinationName,
                                              remainingKm: "\(display.km) km",
                                              remainingMinutes: minutesText,
                                              arrivalTime: arrivalText,
                                              warning: warning)
        }
        guard let location = latestLocation, let geometry = routeNavigationGeometry,
              let progress = currentRouteProgress(for: location) else {
            if !isNavigationFollowing, !stale { return plannedSummary(CWL("路线更新中")) }
            return stale ? plannedSummary(CWL("等待定位 · 全程估算"))
                : NiuIndependentRouteSummary(destinationName: destinationName,
                                             remainingKm: "--", remainingMinutes: "--", arrivalTime: "--",
                                             warning: CWL("路线更新中"))
        }
        if !isNavigationFollowing {
            return plannedSummary(stale ? CWL("等待定位 · 全程估算") : nil)
        }
        if stale {
            let display = routeRemainingDisplay(progress: progress, geometry: geometry, now: clock())
            return summary(display: display, warning: CWL("等待定位"))
        }
        let offRoute = NiuRouteWarningPolicy.isOffRoute(following: isNavigationFollowing,
                                                        progress: progress,
                                                        threshold: offRouteDistanceLimit)
        if offRoute {
            let display = routeRemainingDisplay(progress: progress, geometry: geometry, now: clock())
            return summary(display: display, warning: replanStatusMessage ?? CWL("已偏离路线"))
        }
        let display = routeRemainingDisplay(progress: progress, geometry: geometry, now: clock())
        return summary(display: display, warning: nil)
    }

    private func mapFallbackStatusPrefix() -> String {
        switch streetBasemap {
        case .amap:
            if !amapConsent && amapKey.isEmpty {
                return CWL("路线示意（高德底图需设置 Key 并授权） · ")
            }
            if !amapConsent {
                return CWL("路线示意（高德底图需勾选授权） · ")
            }
            if amapKey.isEmpty {
                return CWL("路线示意（高德底图需设置 Key） · ")
            }
            return amapBasemapFallbackActive ? CWL("路线示意（高德底图不可用） · ") : ""
        case .openFreeMap:
            switch osmDisplayPhase {
            case .inactive, .ready:
                return ""
            case .loading:
                return CWL("路线示意（OpenFreeMap 底图加载中） · ")
            case .unavailable:
                return CWL("路线示意（OpenFreeMap 底图暂不可用） · ")
            case .partial:
                return CWL("OpenFreeMap 底图（部分加载） · ")
            }
        }
    }

    private func routeStatusText(at location: CLLocation) -> String {
        let snapshot = currentSnapshot
        let stale = !snapshot.hasFix || snapshot.signalLost
        if let routeFailureMessage {
            return routeFailureMessage
        }
        let fallbackPrefix = mapFallbackStatusPrefix()
        guard hasSelectedRoute else {
            if let destination {
                if stale {
                    return routeInFlight ? CWL("上次定位 · 已选终点：{1} · 正在规划骑行路线…", [String(describing: (destination.name ?? CWL("终点")))])
                        : CWL("上次定位 · 已选终点：{1} · 等待骑行路线", [String(describing: (destination.name ?? CWL("终点")))])
                }
                return routeInFlight ? CWL("已选终点：{1} · 正在规划骑行路线…", [String(describing: (destination.name ?? CWL("终点")))])
                    : CWL("已选终点：{1} · 等待骑行路线", [String(describing: (destination.name ?? CWL("终点")))])
            }
            return stale ? CWL("{1}上次定位 · 等待 GPS 更新", [String(describing: (fallbackPrefix))])
                : CWL("{1}实时地图 · 跟随当前 GPS 位置", [String(describing: (fallbackPrefix))])
        }
        let modeLabel = isNavigationFollowing ? CWL("导航中") : CWL("骑行路线")
        guard let geometry = routeNavigationGeometry,
              let progress = currentRouteProgress(for: location) else {
            return stale ? CWL("上次定位 · {1} · 等待定位更新", [String(describing: (modeLabel))])
                : CWL("{1} · 正在准备路线指引…", [String(describing: (modeLabel))])
        }
        if stale {
            if !isNavigationFollowing, let summary = routeDisplaySummary() {
                return CWL("{1}{2} · {3} · {4} · {5} · {6}", [String(describing: (fallbackPrefix)), String(describing: (modeLabel)), String(describing: (summary.warning ?? CWL("等待定位 · 全程估算"))), String(describing: (summary.remainingKm)), String(describing: (summary.remainingMinutes)), String(describing: (summary.arrivalTime))])
            }
            return CWL("{1}上次定位 · {2} · 等待定位更新（不提供实时引导）", [String(describing: (fallbackPrefix)), String(describing: (modeLabel))])
        }
        let offRoute = NiuRouteWarningPolicy.isOffRoute(following: isNavigationFollowing,
                                                        progress: progress,
                                                        threshold: offRouteDistanceLimit)
        if offRoute {
            return CWL("{1}{2} · {3}", [String(describing: (fallbackPrefix)), String(describing: (modeLabel)), String(describing: (replanStatusMessage ?? CWL("已偏离路线，请沿路线骑行")))])
        }
        if let maneuver = geometry.upcomingManeuver(traveledMeters: progress.traveledMeters) {
            return CWL("{1}{2} · 下一步：{3}", [String(describing: (fallbackPrefix)), String(describing: (modeLabel)), String(describing: (maneuver.guidanceText))])
        }
        return CWL("{1}{2} · 即将到达目的地", [String(describing: (fallbackPrefix)), String(describing: (modeLabel))])
    }

    private func drawRouteArrows(_ line: [CGPoint], size: CGSize, scale: CGFloat) {
        let path = UIBezierPath()
        let spacing = 54 * scale
        let bounds = CGRect(origin: .zero, size: size).insetBy(dx: -6, dy: -6)
        var offset = spacing / 2
        for (a, b) in zip(line, line.dropFirst()) {
            let length = hypot(b.x - a.x, b.y - a.y)
            guard length > 0, length.isFinite else { continue }
            let dx = (b.x - a.x) / length, dy = (b.y - a.y) / length
            // Skip samples outside the viewport even when a segment spans many kilometres.
            let center = (bounds.midX - a.x) * dx + (bounds.midY - a.y) * dy
            let radius = hypot(bounds.width, bounds.height) / 2
            var d = offset + max(0, ceil((center - radius - offset) / spacing)) * spacing
            while d < min(length, center + radius) {
                let x = a.x + d * dx, y = a.y + d * dy
                let tip = CGPoint(x: x + 2 * scale * dx, y: y + 2 * scale * dy)
                let bx = x - 2 * scale * dx, by = y - 2 * scale * dy
                path.move(to: CGPoint(x: bx - 3 * scale * dy, y: by + 3 * scale * dx))
                path.addLine(to: tip)
                path.addLine(to: CGPoint(x: bx + 3 * scale * dy, y: by - 3 * scale * dx))
                d += spacing
            }
            offset = (offset - length).truncatingRemainder(dividingBy: spacing)
            if offset < 0 { offset += spacing }
        }
        path.lineWidth = 2.3 * scale
        path.lineJoinStyle = .round
        UIColor.white.setStroke()
        path.stroke()
    }

    private func drawRouteLabels(_ paths: [Int: [CGPoint]], selected: Int, avoid: [CGPoint],
                                 size: CGSize, night: Bool) {
        let cards = routeOptionCards()
        let s = min(2, max(0.62, size.width / 800))
        let hud = NiuNavigationHUDLayout.renderScale(for: size)
        let safe = CGRect(x: 6*s, y: 74*hud, width: size.width - 12*s, height: size.height - 80*hud)
        var blocked = avoid.map { CGRect(x: $0.x - 19*s, y: $0.y - 19*s, width: 38*s, height: 38*s) }
        for index in [selected] + cards.indices.filter({ $0 != selected }) {
            guard let line = paths[index], cards.indices.contains(index) else { continue }
            let card = cards[index]
            guard card.durationText != "--" else { continue }
            let title = card.durationText.replacingOccurrences(of: " ", with: "") as NSString
            let parts = card.badgeText?.components(separatedBy: " · ") ?? []
            let badge = parts.prefix(size.width < 600 ? 1 : 2).joined(separator: " · ") as NSString
            let main = index == selected
            let ink = main ? UIColor.white : niuDashColor(night ? "#A9CEFF" : "#2363CF")
            let bg = niuDashColor(main ? "#3478F6" : (night ? "#2B323D" : "#FFFFFF"))
            let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 19*s), .foregroundColor: ink]
            let small: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 14*s), .foregroundColor: ink]
            let tw = title.size(withAttributes: attrs).width, bw = badge.size(withAttributes: small).width
            let w = max(tw, bw) + (size.width < 600 ? 14 : 22) * s
            let h: CGFloat = (badge.length == 0 ? 32 : 50) * s
            let segments: [CGFloat] = zip(line, line.dropFirst()).map { a, b in hypot(b.x - a.x, b.y - a.y) }
            let total = segments.reduce(CGFloat.zero, +)
            place: for fraction in [CGFloat(0.5), 0.32, 0.68, 0.2, 0.8, 0.42, 0.58] {
                var distance = total * fraction
                for (j, length) in segments.enumerated() where length > 0 {
                    if distance > length { distance -= length; continue }
                    let a = line[j], b = line[j + 1]
                    let x = a.x + (b.x - a.x) * distance / length
                    let y = a.y + (b.y - a.y) * distance / length
                    let tip = CGPoint(x: x, y: y)
                    guard CGRect(origin: .zero, size: size).contains(tip) else { break }
                    let dx: CGFloat = x < size.width / 2 ? -1 : 1
                    let dy: CGFloat = y < size.height / 2 ? 1 : -1
                    let candidates: [(CGFloat, CGFloat)] = [(dx, 0), (-dx, 0), (0, dy), (0, -dy), (dx, 1), (-dx, 1)]
                    for (sx, sy) in candidates {
                        let cx = sx == 0 ? x - dx*w*0.35 : x + sx * (w / 2 + (14 + sy*21)*s)
                        let cy = sx != 0 ? y : y + sy * (h / 2 + 14*s)
                        let box = CGRect(x: cx - w / 2, y: cy - h / 2, width: w, height: h)
                        guard safe.contains(box), !blocked.contains(where: { $0.intersects(box) }) else { continue }
                        let padded = box.insetBy(dx: -6*s, dy: -6*s)
                        guard !paths.values.contains(where: { route in
                            zip(route, route.dropFirst()).contains { start, end in
                                CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
                                       width: abs(end.x - start.x) + 1, height: abs(end.y - start.y) + 1).intersects(padded)
                            }
                        }) else { continue }
                        blocked.append(padded)
                        let tail = UIBezierPath()
                        tail.move(to: tip)
                        tail.addLine(to: CGPoint(x: cx - 9*s, y: cy - 9*s))
                        tail.addLine(to: CGPoint(x: cx + 9*s, y: cy + 9*s))
                        tail.close()
                        bg.setFill()
                        tail.fill()
                        UIBezierPath(roundedRect: box, cornerRadius: 12*s).fill()
                        title.draw(at: CGPoint(x: cx - tw/2, y: box.minY + 4*s), withAttributes: attrs)
                        badge.draw(at: CGPoint(x: cx - bw/2, y: box.minY + 28*s), withAttributes: small)
                        break place
                    }
                    break
                }
            }
        }
    }

    private func renderMapImage(baseImage: UIImage?,
                                drawBaseImage: ((CGContext, UIImage) -> Void)?,
                                backgroundFill: UIColor?,
                                options: [NiuRouteOption], selectedIndex: Int,
                                current: NiuGeoPoint, destination: NiuGeoPoint?,
                                progress: NiuRouteProgress?,
                                following: Bool,
                                provider: NiuRouteProvider?,
                                markerRotation: Double = 0,
                                project: (NiuGeoPoint) -> CGPoint) -> UIImage {
        let size = targetSize
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { context in
            let cg = context.cgContext
            let useDot = (following && self.alignWithInstrumentDot) || self.alignLiveLocation
            if let baseImage, let drawBaseImage {
                drawBaseImage(cg, baseImage)
            } else if let backgroundFill {
                cg.setFillColor(backgroundFill.cgColor)
                cg.fill(CGRect(origin: .zero, size: size))
            }
            let night = self.mapInterfaceStyle == .dark
            let style = NiuRouteLineStyle(night: night, viewportWidth: Double(size.width))
            let selected = options.indices.contains(selectedIndex) ? selectedIndex : 0
            var order = options.indices.filter { $0 != selected }
            if !options.isEmpty { order.append(selected) }
            var paths: [Int: [CGPoint]] = [:]
            func strokeRoute(_ line: [CGPoint], main: Bool, recent: Bool = false) {
                guard line.count > 1, line.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return }
                let path = UIBezierPath()
                path.move(to: line[0])
                for point in line.dropFirst() { path.addLine(to: point) }
                path.lineJoinStyle = .round
                path.lineCapStyle = .round
                let opacity: CGFloat = recent ? 0.60 : 1
                niuDashColor(main ? style.mainEdge : style.edge, alpha: opacity).setStroke()
                path.lineWidth = CGFloat(main ? style.mainOuterWidth : style.outerWidth)
                path.stroke()
                niuDashColor(main ? style.mainCore : style.core, alpha: opacity).setStroke()
                path.lineWidth = CGFloat(main ? style.mainWidth : style.width)
                path.stroke()
                if main && !recent { self.drawRouteArrows(line, size: size, scale: CGFloat(style.scale)) }
            }
            for index in order where !following || index == selected {
                let geometry = options[index].geometry
                if following {
                    let lines = geometry.navigationLines(progress: progress, maxDistance: self.offRouteDistanceLimit,
                                                         showRecent: self.ultraVisibleMapFraction < 1)
                    if !lines.recent.isEmpty { strokeRoute(lines.recent.map(project), main: true, recent: true) }
                    strokeRoute(lines.ahead.map(project), main: true)
                } else {
                    let line = geometry.points.map(project)
                    guard line.count > 1, line.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { continue }
                    paths[index] = line
                    strokeRoute(line, main: index == selected)
                }
            }
            let routeEndPoint = options.indices.contains(selected) ? options[selected].geometry.points.last : nil
            if !following && !paths.isEmpty {
                var avoid = [project(current)]
                if let end = destination ?? routeEndPoint { avoid.append(project(end)) }
                self.drawRouteLabels(paths, selected: selected, avoid: avoid, size: self.mapHUDSize(size), night: night)
            }
            if !following, let endPoint = destination ?? routeEndPoint {
                let point = project(endPoint)
                let radius = max(6, size.width / 80)
                cg.setFillColor(UIColor.systemRed.cgColor)
                cg.fillEllipse(in: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2))
                cg.setStrokeColor(UIColor.white.cgColor)
                cg.setLineWidth(max(2, radius / 3))
                cg.strokeEllipse(in: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2))
            }
            // AMap and OpenFreeMap following modes already use followingAnchor.
            if useDot { return }
            let currentPoint = project(current)
            if following {
                cg.saveGState()
                defer { cg.restoreGState() }
                cg.translateBy(x: currentPoint.x, y: currentPoint.y)
                cg.rotate(by: CGFloat(markerRotation) * .pi / 180)
                cg.translateBy(x: -currentPoint.x, y: -currentPoint.y)
                let radius = max(10, size.width / 50)
                let circle = CGRect(x: currentPoint.x - radius, y: currentPoint.y - radius,
                                    width: radius * 2, height: radius * 2)
                cg.setFillColor(UIColor.white.cgColor)
                cg.fillEllipse(in: circle)
                cg.setFillColor(niuDashColor("#387DFA").cgColor)
                cg.fillEllipse(in: circle.insetBy(dx: radius * 0.1, dy: radius * 0.1))
                cg.move(to: currentPoint)
                cg.addArc(center: currentPoint, radius: radius * 0.9, startAngle: .pi * 0.31,
                          endAngle: .pi * 0.69, clockwise: false)
                cg.setFillColor(niuDashColor("#D1E1FF", alpha: 0.4).cgColor)
                cg.fillPath()
                let arrow = UIBezierPath()
                arrow.move(to: CGPoint(x: currentPoint.x, y: currentPoint.y - radius * 0.68))
                arrow.addLine(to: CGPoint(x: currentPoint.x + radius * 0.54, y: currentPoint.y + radius * 0.52))
                arrow.addLine(to: CGPoint(x: currentPoint.x, y: currentPoint.y + radius * 0.30))
                arrow.addLine(to: CGPoint(x: currentPoint.x - radius * 0.54, y: currentPoint.y + radius * 0.52))
                arrow.close()
                arrow.lineJoinStyle = .round
                arrow.lineWidth = radius * 0.1
                UIColor.white.set()
                arrow.fill()
                arrow.stroke()
            } else {
                let radius = max(6, size.width / 70)
                cg.setFillColor(UIColor.systemBlue.cgColor)
                cg.fillEllipse(in: CGRect(x: currentPoint.x - radius, y: currentPoint.y - radius, width: radius * 2, height: radius * 2))
                cg.setStrokeColor(UIColor.white.cgColor)
                cg.setLineWidth(max(2, radius / 3))
                cg.strokeEllipse(in: CGRect(x: currentPoint.x - radius, y: currentPoint.y - radius, width: radius * 2, height: radius * 2))
            }
            // Static base image (AMap) / tile attribution (OpenFreeMap) is left untouched;
            // no app-added provider pill is drawn over the bottom-left corner.
        }
    }

    // The phone and dial may have identical dimensions but different unobstructed HUD areas.
    // Reuse the map and rider position. Repaint only the cards and attribution when necessary.
    func ultraSurface(_ size: CGSize?, fallback: CVPixelBuffer, visibleFraction: CGFloat = 1) -> CVPixelBuffer? {
        guard let size else { return nil }
        guard size != targetSize || visibleFraction != ultraVisibleMapFraction,
              let base = lastNavigationBaseImage ?? lastInfoBoxBaseImage,
              let cg = base.cgImage, cg.width >= Int(size.width), cg.height >= Int(size.height) else { return fallback }
        let image: UIImage
        if size == targetSize {
            image = base
        } else {
            let deltaX = CGFloat(cg.width) - size.width
            let deltaY = CGFloat(cg.height) - size.height
            let y = lastNavigationBaseImage == nil ? deltaY / 2 :
                CGFloat(NiuAmapStaticMapProjection.followingAnchor(width: Double(deltaX), height: Double(deltaY)).y)
            let rect = CGRect(x: (deltaX / 2).rounded(), y: y.rounded(),
                              width: size.width, height: size.height)
            guard let tile = cg.cropping(to: rect) else { return fallback }
            image = UIImage(cgImage: tile)
        }
        let painted: UIImage
        if let model = lastNavigationHUDModel, lastNavigationBaseImage != nil {
            painted = drawNavigationHUD(on: image, model: model, size: size, visibleFraction: visibleFraction)
        } else {
            painted = drawOverviewInfoBoxes(on: image, size: size, visibleFraction: visibleFraction)
        }
        guard let result = painted.cgImage else { return fallback }
        return NiuPixelBufferRenderer.render(image: result, width: Int(size.width), height: Int(size.height)) ?? fallback
    }

    private func drawOverviewInfoBoxes(on baseImage: UIImage, size: CGSize, visibleFraction: CGFloat? = nil) -> UIImage {
        let visible = mapHUDSize(size, visibleFraction: visibleFraction)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            baseImage.draw(in: CGRect(origin: .zero, size: size))
            let cg = context.cgContext
            let scale = NiuNavigationHUDLayout.renderScale(for: visible)
            cg.scaleBy(x: scale, y: scale)
            let logical = CGSize(width: visible.width / scale, height: visible.height / scale)
            let routeInfo = drawOverviewRouteInfo(in: cg, size: logical)
            if let weather = mapWeatherSlot.report?.display,
               let temperature = niuWeatherTemperatureText(weather.temperature) {
                _ = drawMapWeather(in: cg, size: logical, layout: .make(in: logical), hudScale: scale,
                                   occupiedUntil: routeInfo?.maxX ?? 0,
                                   symbol: niuWeatherSymbolName(for: weather.condition), temperature: temperature)
            }
            if showingLastMapPosition {
                let text = CWL("上次定位") as NSString
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: UIColor.white
                ]
                let box = text.size(withAttributes: attributes)
                let rect = CGRect(x: logical.width - box.width - 20, y: logical.height - box.height - 14,
                                  width: box.width + 12, height: box.height + 6)
                UIColor.black.withAlphaComponent(0.72).setFill()
                UIBezierPath(roundedRect: rect, cornerRadius: 6).fill()
                text.draw(at: CGPoint(x: rect.minX + 6, y: rect.minY + 3), withAttributes: attributes)
            }
            self.drawOpenFreeMapAttribution(in: cg, size: logical)
        }
    }

    /// Compact planned distance/time/arrival shown only on the overview map
    /// (HUD already owns those values during navigation following).
    @discardableResult
    private func drawOverviewRouteInfo(in cg: CGContext, size: CGSize) -> CGRect? {
        guard let option = selectedRouteOption, let geometry = routeNavigationGeometry else { return nil }
        let totalMeters = geometry.totalMeters
        guard totalMeters.isFinite, totalMeters >= 0 else { return nil }
        let duration = NiuRouteEtaPresentation.optionDurationSeconds(
            option, speedKmh: NiuRouteEtaEstimator.defaultSpeedKmh)
        let km = String(format: "%.1f km", max(0, totalMeters) / 1000)
        let snapshot = currentSnapshot
        let stale = !snapshot.hasFix || snapshot.signalLost
        let firstLine: String
        let secondLine: String
        if let duration, duration.isFinite, duration > 0 {
            let minutes = max(1, Int((duration / 60).rounded()))
            let estimated = NiuRouteEtaPresentation.usesDistanceEstimate(option)
            let arrivalDate = Date(timeIntervalSince1970: clock() + duration)
            let components = Calendar.current.dateComponents([.hour, .minute], from: arrivalDate)
            let arrival = String(format: "%02d:%02d", components.hour ?? 0, components.minute ?? 0)
            if stale {
                firstLine = CWL("等待定位 · 全程估算")
                let prefix = estimated ? CWL("约 ") : ""
                secondLine = CWL("{1} · {2}{3} 分钟 · {4}{5}", [String(describing: (km)), String(describing: (prefix)), String(describing: (minutes)), String(describing: (prefix)), String(describing: (arrival))])
            } else {
                firstLine = estimated ? CWL("{1} · 约 {2} 分钟", [String(describing: (km)), String(describing: (minutes))]) : CWL("{1} · {2} 分钟", [String(describing: (km)), String(describing: (minutes))])
                secondLine = estimated ? CWL("约 {1} 到达", [String(describing: (arrival))]) : CWL("{1} 到达", [String(describing: (arrival))])
            }
        } else if stale {
            firstLine = CWL("等待定位 · 全程估算")
            secondLine = km
        } else {
            firstLine = km
            secondLine = option.provider.title
        }
        let compact = size.height < 320
        let titleFont = UIFont.systemFont(ofSize: compact ? 10.5 : 12, weight: .semibold)
        let detailFont = UIFont.systemFont(ofSize: compact ? 11 : 13, weight: .bold)
        let padding: CGFloat = compact ? 8 : 10
        let spacing: CGFloat = 1
        let lineHeight = titleFont.lineHeight + spacing + detailFont.lineHeight
        let maxWidth = max(80, size.width * 0.62)
        let detailWidth = (secondLine as NSString).size(withAttributes: [.font: detailFont]).width
        let titleWidth = (firstLine as NSString).size(withAttributes: [.font: titleFont]).width
        let cardWidth = min(maxWidth, max(titleWidth, detailWidth) + padding * 2)
        let cardRect = CGRect(x: 10, y: 10, width: cardWidth, height: lineHeight + padding * 2)
        let path = UIBezierPath(roundedRect: cardRect, cornerRadius: compact ? 8 : 10)
        drawInfoBox(path, in: cg, colors: mapInfoBoxColors)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        (firstLine as NSString).draw(in: CGRect(x: cardRect.minX + padding, y: cardRect.minY + padding,
                                                width: cardRect.width - padding * 2, height: titleFont.lineHeight),
                                     withAttributes: [.font: titleFont,
                                                      .foregroundColor: niuDashColor(mapInfoBoxColors.text, alpha: 0.94),
                                                      .paragraphStyle: paragraph])
        (secondLine as NSString).draw(in: CGRect(x: cardRect.minX + padding,
                                                 y: cardRect.minY + padding + titleFont.lineHeight + spacing,
                                                 width: cardRect.width - padding * 2, height: detailFont.lineHeight),
                                      withAttributes: [.font: detailFont, .foregroundColor: niuDashColor(mapInfoBoxColors.text),
                                                       .paragraphStyle: paragraph])
        return cardRect
    }

    private func drawMapWeather(in cg: CGContext, size: CGSize, layout: NiuNavigationHUDLayout, hudScale: CGFloat,
                                occupiedUntil: CGFloat, symbol: String, temperature: String) -> CGRect? {
        guard !symbol.isEmpty, !temperature.isEmpty else { return nil }
        let compact = layout.compact
        let font = UIFont.monospacedDigitSystemFont(ofSize: compact ? 23 : 26, weight: .bold)
        let tempSize = (temperature as NSString).size(withAttributes: [.font: font])
        let config = UIImage.SymbolConfiguration(pointSize: compact ? 18 : 20, weight: .semibold)
        let icon = UIImage(systemName: symbol, withConfiguration: config)?
            .withTintColor(niuDashColor(mapInfoBoxColors.text), renderingMode: .alwaysOriginal)
        let iconSize = icon?.size ?? CGSize(width: compact ? 18 : 20, height: compact ? 18 : 20)
        let padding: CGFloat = compact ? 16 : 20
        let spacing: CGFloat = 8
        let rawWidth = ceil(tempSize.width + iconSize.width + spacing + padding * 2)
        let frame = layout.weatherFrame(in: size, measuredWidth: rawWidth, occupiedUntil: occupiedUntil,
                                        leftShift: CGFloat(weatherLeftPx) / hudScale, vertical: CGFloat(weatherDownPx) / hudScale)
        drawInfoBox(UIBezierPath(roundedRect: frame, cornerRadius: frame.height / 2), in: cg, colors: mapInfoBoxColors)
        cg.saveGState()
        defer { cg.restoreGState() }
        let scale = min(1, frame.width / rawWidth)
        cg.translateBy(x: frame.minX, y: frame.midY)
        cg.scaleBy(x: scale, y: scale)
        let rect = CGRect(x: 0, y: -frame.height / 2, width: rawWidth, height: frame.height)
        if let icon {
            icon.draw(in: CGRect(x: rect.minX + padding, y: rect.midY - icon.size.height / 2,
                                 width: icon.size.width, height: icon.size.height))
        }
        let tempX = rect.minX + padding + iconSize.width + spacing
        (temperature as NSString).draw(in: CGRect(x: tempX,
                                                  y: rect.midY - tempSize.height / 2,
                                                  width: max(0, rect.maxX - padding - tempX),
                                                  height: tempSize.height),
                                       withAttributes: [.font: font, .foregroundColor: niuDashColor(mapInfoBoxColors.text)])
        return frame
    }

    /// Always keep the required OpenFreeMap / OpenMapTiles / OpenStreetMap
    /// attribution readable on both phone preview and projected frames.
    private func drawOpenFreeMapAttribution(in cg: CGContext, size: CGSize) {
        guard streetBasemap == .openFreeMap,
              size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return }
        let text = "OpenFreeMap © OpenMapTiles © OpenStreetMap contributors" as NSString
        let compact = size.width < 550 || size.height < 320
        let margin: CGFloat = compact ? 6 : 10
        let maxTextWidth = max(40, size.width - margin * 2 - 10)
        let baseSize: CGFloat = compact ? 9.5 : 11.5
        var fontSize = baseSize
        var font = UIFont.systemFont(ofSize: fontSize, weight: .semibold)
        var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.white]
        var textSize = text.size(withAttributes: attributes)
        if textSize.width > maxTextWidth, textSize.width > 0 {
            fontSize = max(6, baseSize * maxTextWidth / textSize.width)
            font = UIFont.systemFont(ofSize: fontSize, weight: .semibold)
            attributes = [.font: font, .foregroundColor: UIColor.white]
            textSize = text.size(withAttributes: attributes)
        }
        let rect = CGRect(x: margin, y: max(0, size.height - textSize.height - (compact ? 7 : 10)),
                          width: min(ceil(textSize.width) + 10, size.width - margin * 2),
                          height: textSize.height + 4)
        cg.saveGState()
        UIColor.black.withAlphaComponent(0.68).setFill()
        UIBezierPath(roundedRect: rect, cornerRadius: 4).fill()
        text.draw(in: CGRect(x: rect.minX + 5, y: rect.minY + 2,
                             width: max(0, rect.width - 10), height: max(0, rect.height - 4)),
                  withAttributes: attributes)
        cg.restoreGState()
    }

    private func drawOpenFreeMapAttribution(on image: UIImage) -> UIImage {
        guard streetBasemap == .openFreeMap else { return image }
        let output = targetSize
        let visible = mapHUDSize(output)
        let scale = NiuNavigationHUDLayout.renderScale(for: visible)
        let logical = CGSize(width: visible.width / scale, height: visible.height / scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: output, format: format).image { context in
            image.draw(in: CGRect(origin: .zero, size: output))
            let cg = context.cgContext
            cg.saveGState()
            cg.scaleBy(x: scale, y: scale)
            self.drawOpenFreeMapAttribution(in: cg, size: logical)
            cg.restoreGState()
        }
    }

    private func drawNavigationHUD(on baseImage: UIImage, model: NiuNavigationHUDModel, size target: CGSize? = nil,
                                   visibleFraction: CGFloat? = nil) -> UIImage {
        let output = target ?? targetSize
        let hideNiuPromptCards = self.hideNiuPromptCards
        let visible = mapHUDSize(output, visibleFraction: visibleFraction)
        let hudScale = NiuNavigationHUDLayout.renderScale(for: visible)
        let size = CGSize(width: visible.width / hudScale, height: visible.height / hudScale)
        let layout = NiuNavigationHUDLayout.make(in: size, showSpeed: showMapSpeed)
        let colors = mapInfoBoxColors
        let primaryText = niuDashColor(colors.text)
        let secondaryText = primaryText.withAlphaComponent(0.94)
        let accent = niuDashColor(colors.accent)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: output, format: format).image { context in
            baseImage.draw(in: CGRect(origin: .zero, size: output))
            let cg = context.cgContext
            cg.scaleBy(x: hudScale, y: hudScale)
            func fillInfoBox(_ path: UIBezierPath) {
                self.drawInfoBox(path, in: cg, colors: colors)
            }
            func drawLine(_ text: String, in rect: CGRect, font: UIFont, color: UIColor,
                          alignment: NSTextAlignment, lineBreak: NSLineBreakMode) {
                let paragraph = NSMutableParagraphStyle()
                paragraph.alignment = alignment
                paragraph.lineBreakMode = lineBreak
                (text as NSString).draw(in: rect, withAttributes: [
                    .font: font, .foregroundColor: color, .paragraphStyle: paragraph
                ])
            }

            if self.showMapSpeed {
                let badgeRect = layout.speedBadgeRect
                fillInfoBox(UIBezierPath(ovalIn: badgeRect))
                var speedFontSize = layout.speedFontSize
                var speedFont = UIFont.monospacedDigitSystemFont(ofSize: speedFontSize, weight: .bold)
                let speedMaxWidth = badgeRect.width - (layout.compact ? 10 : 12)
                let measuredSpeedWidth = (model.speedText as NSString)
                    .size(withAttributes: [NSAttributedString.Key.font: speedFont]).width
                if measuredSpeedWidth > speedMaxWidth, measuredSpeedWidth > 0 {
                    speedFontSize = max(13, speedFontSize * speedMaxWidth / measuredSpeedWidth)
                    speedFont = UIFont.monospacedDigitSystemFont(ofSize: speedFontSize, weight: .bold)
                }
                let unitFont = UIFont.systemFont(ofSize: layout.speedUnitFontSize, weight: .semibold)
                let customSpacing: CGFloat = layout.compact ? 0 : 1
                let totalHeight = speedFont.lineHeight + customSpacing + unitFont.lineHeight
                let startY = badgeRect.midY - totalHeight / 2
                drawLine(model.speedText, in: CGRect(x: badgeRect.minX, y: startY,
                                                     width: badgeRect.width, height: speedFont.lineHeight),
                         font: speedFont, color: primaryText, alignment: .center, lineBreak: .byClipping)
                drawLine("km/h", in: CGRect(x: badgeRect.minX, y: startY + speedFont.lineHeight + customSpacing,
                                            width: badgeRect.width, height: unitFont.lineHeight),
                         font: unitFont, color: secondaryText, alignment: .center, lineBreak: .byClipping)
            }

            // 左上转向/距离/指令短卡片；蓝牙小牛导航提示开启时改由仪表右侧显示。
            let cardRect = layout.navigationCardRect
            let alert = niuDashColor(colors.warning)
            if !hideNiuPromptCards {
                fillInfoBox(UIBezierPath(roundedRect: cardRect, cornerRadius: layout.cardCornerRadius))
                let symbolConfig = UIImage.SymbolConfiguration(pointSize: layout.cardIconPointSize, weight: .bold)
                let symbol = UIImage(systemName: model.symbolName, withConfiguration: symbolConfig)
                    ?? UIImage(systemName: "arrow.up", withConfiguration: symbolConfig)
                let iconColor = model.isWarning ? alert : accent
                if let symbol = symbol?.withTintColor(iconColor, renderingMode: .alwaysOriginal) {
                    let symbolSize = symbol.size
                    let availableIconWidth = max(4, layout.cardTextLeftInset - layout.cardIconLeftPadding - 2)
                    let iconWidth = min(symbolSize.width, availableIconWidth)
                    let iconRect = CGRect(x: cardRect.minX + layout.cardIconLeftPadding,
                                          y: cardRect.midY - symbolSize.height / 2,
                                          width: iconWidth, height: symbolSize.height)
                    symbol.draw(in: iconRect)
                }
                let textX = cardRect.minX + layout.cardTextLeftInset
                let textWidth = max(0, cardRect.maxX - layout.cardTextRightInset - textX)
                if let distanceText = model.distanceText {
                    let distanceFont = UIFont.systemFont(ofSize: layout.distanceFontSize, weight: .bold)
                    let instructionFont = UIFont.systemFont(ofSize: layout.instructionFontSize, weight: .bold)
                    let rowSpacing: CGFloat = layout.compact ? 1 : 2
                    let contentHeight = distanceFont.lineHeight + rowSpacing + instructionFont.lineHeight
                    let top = cardRect.midY - contentHeight / 2
                    drawLine(distanceText, in: CGRect(x: textX, y: top, width: textWidth,
                                                      height: distanceFont.lineHeight),
                             font: distanceFont, color: primaryText, alignment: .left, lineBreak: .byTruncatingTail)
                    drawLine(model.instructionText, in: CGRect(x: textX,
                                                               y: top + distanceFont.lineHeight + rowSpacing,
                                                               width: textWidth, height: instructionFont.lineHeight),
                             font: instructionFont,
                             color: model.isWarning ? alert : secondaryText,
                             alignment: .left, lineBreak: .byTruncatingTail)
                } else {
                    let warningFont = UIFont.systemFont(ofSize: layout.instructionFontSize + 2, weight: .bold)
                    drawLine(model.instructionText, in: CGRect(x: textX, y: cardRect.midY - warningFont.lineHeight / 2,
                                                               width: textWidth, height: warningFont.lineHeight),
                             font: warningFont, color: alert, alignment: .left, lineBreak: .byTruncatingTail)
                }
            }

            let weather = drawMapWeather(in: cg, size: size, layout: layout, hudScale: hudScale,
                                         occupiedUntil: cardRect.maxX, symbol: model.weatherSymbolName ?? "",
                                         temperature: model.weatherTemperature ?? "")
            let trackX = layout.progressTrackX
            let trackTop = layout.progressTrackTopY
            let trackBottom = layout.trackEnd(above: weather)
            if trackBottom > trackTop + 4 {
                let fraction = CGFloat(min(1, max(0, model.progressFraction.isFinite ? model.progressFraction : 0)))
                let positionY = trackBottom - fraction * (trackBottom - trackTop)
                // Night mode can still have a light static map. Keep both edges opaque.
                let rail = niuDashColor("#14212C")
                cg.saveGState()
                cg.setLineCap(.round)
                func strokeTrack(to endY: CGFloat, width: CGFloat, color: UIColor) {
                    cg.setLineWidth(width)
                    cg.setStrokeColor(color.cgColor)
                    cg.move(to: CGPoint(x: trackX, y: trackBottom))
                    cg.addLine(to: CGPoint(x: trackX, y: endY))
                    cg.strokePath()
                }
                strokeTrack(to: trackTop, width: 10, color: .white)
                strokeTrack(to: trackTop, width: 7, color: rail)
                if positionY < trackBottom - 0.5 {
                    strokeTrack(to: positionY, width: 4, color: niuDashColor("#40EBC5"))
                }
                cg.translateBy(x: trackX, y: positionY)
                cg.setFillColor(rail.cgColor)
                cg.fillEllipse(in: CGRect(x: -10, y: -10, width: 20, height: 20))
                cg.setFillColor(UIColor.white.cgColor)
                cg.fillEllipse(in: CGRect(x: -8, y: -8, width: 16, height: 16))
                cg.setFillColor(rail.cgColor)
                cg.move(to: CGPoint(x: 0, y: -5.8))
                cg.addLine(to: CGPoint(x: 5.5, y: 4.5))
                cg.addLine(to: CGPoint(x: 0, y: 2))
                cg.addLine(to: CGPoint(x: -5.5, y: 4.5))
                cg.closePath()
                cg.fillPath()
                cg.restoreGState()
            }

            if !hideNiuPromptCards,
               let arrival = model.etaArrivalText, let minutes = model.etaMinutesText,
               let distance = model.etaDistanceText {
                let valueFont = UIFont.monospacedDigitSystemFont(ofSize: layout.compact ? 15 : 19, weight: .bold)
                let captionFont = UIFont.systemFont(ofSize: layout.compact ? 10 : 12, weight: .bold)
                let values = [arrival, minutes, distance]
                let captions = [CWL("预计到达"), CWL("分钟"), CWL("公里")]
                let valueHeight = valueFont.lineHeight
                let captionHeight = captionFont.lineHeight
                let columnGap: CGFloat = layout.compact ? 8 : 10
                let horizontalPadding: CGFloat = layout.compact ? 9 : 11
                let widths: [CGFloat] = values.enumerated().map { index, value in
                    let valueWidth = (value as NSString).size(withAttributes: [.font: valueFont]).width
                    let captionWidth = (captions[index] as NSString).size(withAttributes: [.font: captionFont]).width
                    return max(valueWidth, captionWidth).rounded(.up)
                }
                let rawContentWidth = widths.reduce(0, +) + columnGap * CGFloat(max(0, widths.count - 1))
                let pillRect = layout.arrivalFrame(in: size, measuredWidth: rawContentWidth + horizontalPadding * 2,
                                                   weather: weather)
                fillInfoBox(UIBezierPath(roundedRect: pillRect, cornerRadius: layout.cardCornerRadius))
                let availableInner = pillRect.width - horizontalPadding * 2
                let scale = min(1, availableInner / max(1, rawContentWidth))
                cg.saveGState()
                defer { cg.restoreGState() }
                cg.translateBy(x: pillRect.midX, y: pillRect.midY)
                cg.scaleBy(x: scale, y: scale)
                cg.translateBy(x: -pillRect.midX, y: -pillRect.midY)
                let contentHeight = valueHeight + 1 + captionHeight
                let contentTop = pillRect.midY - contentHeight / 2
                var cursorX = pillRect.midX - rawContentWidth / 2
                for index in 0..<values.count {
                    let columnWidth = widths[index]
                    drawLine(values[index],
                             in: CGRect(x: cursorX, y: contentTop, width: columnWidth, height: valueHeight),
                             font: valueFont, color: primaryText, alignment: .center, lineBreak: .byClipping)
                    drawLine(captions[index],
                             in: CGRect(x: cursorX, y: contentTop + valueHeight + 1,
                                        width: columnWidth, height: captionHeight),
                             font: captionFont, color: secondaryText, alignment: .center, lineBreak: .byClipping)
                    cursorX += columnWidth + columnGap
                }
            } else if !hideNiuPromptCards {
                let pillFont = UIFont.monospacedDigitSystemFont(ofSize: layout.arrivalFontSize, weight: .semibold)
                let text = model.pillText.isEmpty ? CWL("用时未知") : model.pillText
                let paragraph = NSMutableParagraphStyle()
                paragraph.alignment = .center
                paragraph.lineBreakMode = .byTruncatingTail
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: pillFont, .foregroundColor: primaryText, .paragraphStyle: paragraph
                ]
                let measured = (text as NSString).size(withAttributes: attributes)
                let pillRect = layout.arrivalFrame(in: size,
                    measuredWidth: measured.width.rounded(.up) + layout.arrivalPillPaddingHorizontal * 2,
                    weather: weather)
                fillInfoBox(UIBezierPath(roundedRect: pillRect, cornerRadius: layout.cardCornerRadius))
                drawLine(text,
                         in: CGRect(x: pillRect.minX + layout.arrivalPillPaddingHorizontal,
                                    y: pillRect.midY - pillFont.lineHeight / 2,
                                    width: pillRect.width - layout.arrivalPillPaddingHorizontal * 2,
                                    height: pillFont.lineHeight),
                         font: pillFont, color: primaryText, alignment: .center, lineBreak: .byTruncatingTail)
            }
            self.drawOpenFreeMapAttribution(in: cg, size: size)
        }
    }

    private(set) var routeSummaryText: String?

    @discardableResult
    private func cancelDestinationRequests() -> Int {
        activeSearch?.cancel()
        activeSearch = nil
        activeDirections?.cancel()
        activeDirections = nil
        activeAmapSearchTask?.cancel()
        activeAmapSearchTask = nil
        activeAmapDirectionsTask?.cancel()
        activeAmapDirectionsTask = nil
        routeInFlight = false
        cancelOSMPrefetch(clearFailures: true)
        pendingExplicitMapRefresh = false
        destinationRequestGeneration += 1
        return destinationRequestGeneration
    }

    private func cancelAutomaticReroute() {
        rerouteGeneration += 1
        rerouteInFlight = false
        activeRerouteDirections?.cancel()
        activeRerouteDirections = nil
        activeRerouteAmapTask?.cancel()
        activeRerouteAmapTask = nil
    }

    private func recentDestination(from item: MKMapItem,
                                   canonicalWGS84: NiuGeoPoint?,
                                   appleNative: NiuGeoPoint?,
                                   isAppleShifted: Bool?) -> NiuRecentDestination {
        let placemark = item.placemark
        let name = (item.name ?? placemark.name)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let candidateArea = destinationArea?.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackArea = [placemark.subLocality, placemark.locality, placemark.thoroughfare, placemark.name]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        let area = candidateArea?.isEmpty == false ? candidateArea : fallbackArea
        let stored = canonicalWGS84 ?? NiuGeoPoint(latitude: placemark.coordinate.latitude,
                                                   longitude: placemark.coordinate.longitude)
        let canonicalMarker: Bool? = canonicalWGS84 != nil
            ? true : (destinationPreservesLegacyRecentMarker ? nil : false)
        return NiuRecentDestination(
            name: name.isEmpty ? CWL("已选终点") : name,
            area: area,
            latitude: stored.latitude,
            longitude: stored.longitude,
            isCanonicalWGS84: canonicalMarker,
            appleNativeLatitude: appleNative?.latitude,
            appleNativeLongitude: appleNative?.longitude,
            isAppleShifted: isAppleShifted)
    }

    private func applyAcceptedDestination(_ item: MKMapItem,
                                          canonicalWGS84: NiuGeoPoint? = nil,
                                          appleNativeCoordinate: NiuGeoPoint? = nil,
                                          isAppleShifted: Bool? = nil,
                                          preservesUnmarkedRecentMarker: Bool = false,
                                          completion: (() -> Void)? = nil) {
        guard isRunning, !previewSuspended, mode == .liveMap else { return }
        destination = item
        destinationCanonicalWGS84 = canonicalWGS84
        destinationCanonicalAppleNative = appleNativeCoordinate
        destinationCanonicalIsAppleShifted = isAppleShifted
        destinationPreservesLegacyRecentMarker = preservesUnmarkedRecentMarker
        cancelAutomaticReroute()
        NiuOffRouteReplanPolicy.reset(&offRouteReplanState)
        replanStatusMessage = nil
        routeOptions = []
        selectedRouteIndex = 0
        routeAttempted = false
        routeSummaryText = nil
        routeFailureMessage = nil
        lastRouteStatus = nil
        isNavigationFollowing = false
        etaEstimator.reset()
        cachedNavigationProgressKey = nil
        cachedNavigationProgress = nil
        stopVoiceGuidance(clearMarker: true)
        navigationProgress.reset()
        recordRouteGeometry(nil)
        invalidateMapSnapshotForExplicitRefresh()
        completion?()
        if latestLocation != nil {
            calculateRoute()
        } else {
            publishStatus(CWL("已选择终点：{1}。等待 GPS 定位后规划骑行路线。", [String(describing: (item.name ?? CWL("终点")))]))
        }
        requestImmediateMapRefresh()
    }

    func planRecentDestination(_ recent: NiuRecentDestination) {
        guard isRunning, !previewSuspended, mode == .liveMap,
              recent.latitude.isFinite, recent.longitude.isFinite,
              abs(recent.latitude) <= 90, abs(recent.longitude) <= 180 else { return }
        let canonical = NiuRecentDestinationCoordinates.canonicalWGS84(for: recent)
        let nativePoint: NiuGeoPoint
        if routeServiceProvider == .apple {
            nativePoint = NiuRecentDestinationCoordinates.appleRequestCoordinate(for: recent)
        } else {
            guard let wgs84 = NiuRecentDestinationCoordinates.amapWGS84Coordinate(for: recent) else {
                publishStatus(CWL("该最近目的地尚未确认坐标，请重新搜索后再规划。"))
                return
            }
            nativePoint = wgs84
        }
        _ = cancelDestinationRequests()
        destinationArea = recent.area
        let placemark = MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: nativePoint.latitude,
                                                                       longitude: nativePoint.longitude))
        let item = MKMapItem(placemark: placemark)
        item.name = recent.name
        applyAcceptedDestination(item,
                                 canonicalWGS84: canonical,
                                 appleNativeCoordinate: recent.appleNativeCoordinate,
                                 isAppleShifted: recent.isAppleShifted,
                                 preservesUnmarkedRecentMarker: recent.isCanonicalWGS84 == nil)
    }

    func cancelPlaceSearch() {
        guard activeSearch != nil || activeAmapSearchTask != nil else { return }
        _ = cancelDestinationRequests()
    }

    func searchDestination(query: String, choose: @escaping ([DestinationChoice]) -> Void,
                           completion: @escaping (Result<String, Error>) -> Void) {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isRunning, !previewSuspended, mode == .liveMap else {
            completion(.failure(NSError(domain: "NiuMap", code: 16,
                userInfo: [NSLocalizedDescriptionKey: CWL("本机预览已暂停")])))
            return
        }
        guard !text.isEmpty else {
            completion(.failure(NSError(domain: "NiuMap", code: 1, userInfo: [NSLocalizedDescriptionKey: CWL("请输入终点名称或地址")])))
            return
        }
        let requestID = cancelDestinationRequests()
        let provider = routeServiceProvider
        let configGeneration = routingConfigGeneration
        let offer: ([(item: MKMapItem, area: String?, canonicalWGS84: NiuGeoPoint?)]) -> Void = { [weak self] items in
            guard let self, !items.isEmpty else { return }
            let choices = items.map { entry -> DestinationChoice in
                let (item, area, canonicalWGS84) = entry
                let point = item.placemark.coordinate
                let location = CLLocation(latitude: point.latitude, longitude: point.longitude)
                let distance = self.latestLocation.map { $0.distance(from: location) }
                var details: [String] = []
                if let meters = distance, meters.isFinite {
                    details.append(meters < 1000 ? String(format: CWL("直线 %.0f 米"), meters)
                                                : String(format: CWL("直线 %.1f 公里"), meters / 1000))
                }
                if let area, !area.isEmpty { details.append(area) }
                else { details.append(String(format: "%.5f, %.5f", point.latitude, point.longitude)) }
                let title = item.name ?? CWL("未命名地点")
                return DestinationChoice(title: title, detail: details.joined(separator: " · ")) { [weak self] in
                    guard let self, self.destinationRequestGeneration == requestID,
                          self.routingConfigGeneration == configGeneration,
                          self.isRunning, !self.previewSuspended, self.mode == .liveMap else { return }
                    self.destinationArea = area
                    self.applyAcceptedDestination(item, canonicalWGS84: canonicalWGS84) { completion(.success(title)) }
                }
            }
            if choices.count == 1 { choices[0].select() }
            else {
                self.publishStatus(CWL("找到 {1} 个地点，请选择目的地。", [String(describing: (choices.count))]))
                choose(choices)
            }
        }
        publishStatus(CWL("正在使用{1}搜索终点…", [String(describing: (provider.title))]))
        switch provider {
        case .apple:
            let request = MKLocalSearch.Request()
            request.naturalLanguageQuery = text
            if let location = latestLocation {
                request.region = MKCoordinateRegion(center: location.coordinate,
                                                    latitudinalMeters: 30_000, longitudinalMeters: 30_000)
            }
            let search = MKLocalSearch(request: request)
            activeSearch = search
            search.start { [weak self] response, error in
                DispatchQueue.main.async {
                    guard let self, requestID == self.destinationRequestGeneration,
                          configGeneration == self.routingConfigGeneration,
                          self.isRunning, !self.previewSuspended, self.mode == .liveMap else { return }
                    self.activeSearch = nil
                    if let error {
                        completion(.failure(error))
                        self.publishStatus(CWL("地点搜索失败（可能离线）：{1}", [String(describing: (error.localizedDescription))]))
                        return
                    }
                    guard let items = response?.mapItems, !items.isEmpty else {
                        completion(.failure(NSError(domain: "NiuMap", code: 2, userInfo: [NSLocalizedDescriptionKey: CWL("未找到匹配地点")])))
                        self.publishStatus(CWL("未找到匹配地点，请换关键词重试。"))
                        return
                    }
                    offer(items.prefix(10).map { item in
                        let place = item.placemark
                        return (item: item, area: place.title ?? place.locality ?? place.subLocality, canonicalWGS84: nil)
                    })
                }
            }
        case .amap:
            guard amapConsent else {
                let error = NSError(domain: "NiuMap", code: 11,
                                    userInfo: [NSLocalizedDescriptionKey: CWL("请先勾选同意将关键词、位置和目的地发送至高德。")])
                completion(.failure(error))
                publishStatus(CWL("高德搜索未启用：请勾选同意发送关键词、位置和目的地。"))
                return
            }
            guard !amapKey.isEmpty else {
                let error = NSError(domain: "NiuMap", code: 12,
                                    userInfo: [NSLocalizedDescriptionKey: CWL("请填写高德 Web 服务 Key。")])
                completion(.failure(error))
                publishStatus(CWL("请先填写并保存高德 Web 服务 Key 到本机钥匙串。"))
                return
            }
            guard let url = NiuAmapWeb.poiSearchURL(keywords: text, key: amapKey) else {
                let error = NSError(domain: "NiuMap", code: 13,
                                    userInfo: [NSLocalizedDescriptionKey: CWL("高德搜索参数无效。")])
                completion(.failure(error))
                publishStatus(CWL("高德搜索参数无效，请检查关键词与 Key。"))
                return
            }
            let task = amapClient.fetch(url) { [weak self] result in
                guard let self, requestID == self.destinationRequestGeneration,
                      configGeneration == self.routingConfigGeneration,
                      self.isRunning, !self.previewSuspended, self.mode == .liveMap else { return }
                self.activeAmapSearchTask = nil
                switch result {
                case .failure:
                    let error = NSError(domain: "NiuMap", code: 14,
                                        userInfo: [NSLocalizedDescriptionKey: CWL("高德地点搜索失败，请检查网络、Key 或配额。")])
                    completion(.failure(error))
                    self.publishStatus(CWL("高德地点搜索失败，请检查网络、Key 或配额后重试。"))
                case .success(let data):
                    do {
                        let pois = try NiuAmapWeb.parsePois(data: data)
                        offer(pois.prefix(10).map { poi in
                            let point = CLLocationCoordinate2D(latitude: poi.coordinate.latitude, longitude: poi.coordinate.longitude)
                            let item = MKMapItem(placemark: MKPlacemark(coordinate: point))
                            item.name = poi.name
                            return (item: item, area: poi.area, canonicalWGS84: poi.coordinate)
                        })
                    } catch {
                        let error = NSError(domain: "NiuMap", code: 15,
                                            userInfo: [NSLocalizedDescriptionKey: CWL("高德未找到匹配地点或响应无效。")])
                        completion(.failure(error))
                        self.publishStatus(CWL("高德地点搜索未返回可用结果，请更换关键词后重试。"))
                    }
                }
            }
            activeAmapSearchTask = task
        }
    }

    func clearDestination() {
        _ = cancelDestinationRequests()
        cancelAutomaticReroute()
        NiuOffRouteReplanPolicy.reset(&offRouteReplanState)
        replanStatusMessage = nil
        routeAttempted = false
        destination = nil
        destinationArea = nil
        destinationCanonicalWGS84 = nil
        destinationCanonicalAppleNative = nil
        destinationCanonicalIsAppleShifted = nil
        destinationPreservesLegacyRecentMarker = false
        routeOptions = []
        selectedRouteIndex = 0
        routeSummaryText = nil
        routeFailureMessage = nil
        lastRouteStatus = nil
        isNavigationFollowing = false
        etaEstimator.reset()
        cachedNavigationProgressKey = nil
        cachedNavigationProgress = nil
        stopVoiceGuidance(clearMarker: true)
        navigationProgress.reset()
        recordRouteGeometry(nil)
        invalidateMapSnapshotForExplicitRefresh()
        if latestLocation != nil && locationAuthorized {
            publishStatus(CWL("已清除终点与路线，正在绘制当前位置地图…"))
        } else {
            publishStatus(CWL("已清除终点与路线。"))
        }
        requestImmediateMapRefresh()
    }

    private func failInitialRoutePlanning(_ message: String) {
        routeInFlight = false
        activeDirections = nil
        activeAmapDirectionsTask = nil
        routeOptions = []
        selectedRouteIndex = 0
        routeSummaryText = nil
        lastRouteStatus = nil
        isNavigationFollowing = false
        etaEstimator.reset()
        cachedNavigationProgressKey = nil
        cachedNavigationProgress = nil
        cancelAutomaticReroute()
        NiuOffRouteReplanPolicy.reset(&offRouteReplanState)
        replanStatusMessage = nil
        stopVoiceGuidance(clearMarker: true)
        navigationProgress.reset()
        recordRouteGeometry(nil)
        routeFailureMessage = message
        publishStatus(message)
    }

    private func calculateRoute() {
        guard isRunning, !previewSuspended, mode == .liveMap,
              let location = latestLocation, let destination, !routeInFlight, !routeAttempted else { return }
        routeAttempted = true
        routeInFlight = true
        let requestID = destinationRequestGeneration
        let configGeneration = routingConfigGeneration
        let provider = routeServiceProvider
        activeDirections?.cancel()
        activeDirections = nil
        activeAmapDirectionsTask?.cancel()
        activeAmapDirectionsTask = nil
        publishStatus(CWL("正在使用{1}计算路线…", [String(describing: (provider.title))]))
        switch provider {
        case .apple:
            let appleRequestFix = NiuAppleRouteCoordinateFix(
                latitude: location.coordinate.latitude,
                longitude: location.coordinate.longitude,
                fixTimestamp: location.timestamp.timeIntervalSince1970,
                requestTimestamp: clock(),
                horizontalAccuracy: location.horizontalAccuracy)
            let request = MKDirections.Request()
            request.source = MKMapItem.forCurrentLocation()
            request.destination = destination
            // 电动两轮优先请求骑行路线；旧编译器仅在 SDK 没有 .cycling 时使用已文档化的兼容值。
            #if compiler(>=6.4)
            request.transportType = .cycling
            #else
            request.transportType = MKDirectionsTransportType(rawValue: 8)
            #endif
            request.requestsAlternateRoutes = true
            let directions = MKDirections(request: request)
            activeDirections = directions
            directions.calculate { [weak self] response, error in
                DispatchQueue.main.async {
                    guard let self, requestID == self.destinationRequestGeneration,
                          configGeneration == self.routingConfigGeneration,
                          self.isRunning, !self.previewSuspended, self.mode == .liveMap else { return }
                    self.routeInFlight = false
                    self.activeDirections = nil
                    if let error {
                        self.failInitialRoutePlanning(CWL("Apple 骑行路线计算失败（可能离线、缺少骑行道路或地区不支持）：{1}。可更换终点后重试。", [String(describing: (error.localizedDescription))]))
                        return
                    }
                    let routes = response?.routes ?? []
                    let responseFix = self.appleResponseFix(at: self.clock())
                    let ingestion = self.makeAppleRouteOptions(from: routes, requestFix: appleRequestFix,
                                                              responseFix: responseFix)
                    let options = ingestion.options
                    guard !options.isEmpty else {
                        self.failInitialRoutePlanning(self.appleRoutePlanningFailureMessage(for: ingestion.evaluation))
                        return
                    }
                    self.routeSummaryText = CWL("Apple 地图路线 · {1} 条备选", [String(describing: (options.count))])
                    self.lastRouteStatus = self.routeSummaryText
                    self.routeFailureMessage = nil
                    self.updateDestinationCanonicalCoordinate(from: ingestion)
                    self.applyPlannedRouteOptions(options, recordRecent: true)
                }
            }
        case .amap:
            guard amapConsent else {
                failInitialRoutePlanning(CWL("高德路线未启用：请勾选同意发送起点、终点与搜索关键词。"))
                return
            }
            guard !amapKey.isEmpty else {
                failInitialRoutePlanning(CWL("请先填写高德 Web 服务 Key 后再规划路线。"))
                return
            }
            let destinationPoint = destinationCanonicalWGS84 ?? NiuGeoPoint(
                latitude: destination.placemark.coordinate.latitude,
                longitude: destination.placemark.coordinate.longitude)
            let originPoint = NiuGeoPoint(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude)
            guard let url = NiuAmapWeb.directionURL(mode: amapVehicleMode, key: amapKey,
                                                    originWgs84: originPoint, destinationWgs84: destinationPoint,
                                                    plate: authorizedMotorPlate, plateConsent: hasAuthorizedMotorPlate) else {
                failInitialRoutePlanning(CWL("高德路线规划参数无效，请检查位置、终点与 Key。"))
                return
            }
            let mode = amapVehicleMode
            let task = amapRouteScheduler.fetch(url) { [weak self] result in
                guard let self, requestID == self.destinationRequestGeneration,
                      configGeneration == self.routingConfigGeneration,
                      self.isRunning, !self.previewSuspended, self.mode == .liveMap else { return }
                self.routeInFlight = false
                self.activeAmapDirectionsTask = nil
                switch result {
                case .failure:
                    self.failInitialRoutePlanning(CWL("高德路线规划失败，请检查网络、Key、配额或服务状态后重试。"))
                case .success(let data):
                    do {
                        let options = try NiuAmapWeb.parseRoutes(data: data, mode: mode, plateSubmitted: self.hasAuthorizedMotorPlate)
                        self.routeSummaryText = CWL("高德地图路线 · {1} 条备选", [String(describing: (options.count))])
                        self.lastRouteStatus = self.routeSummaryText
                        self.routeFailureMessage = nil
                        self.applyPlannedRouteOptions(options, recordRecent: true)
                    } catch NiuAmapWebError.restrictedRoute {
                        self.failInitialRoutePlanning(CWL("高德路线规划失败：找到的摩托车路线均受限行约束，无法导航。"))
                    } catch NiuAmapWebError.noUsableRoute {
                        self.failInitialRoutePlanning(CWL("高德路线规划失败：未找到可用的{1}路线，请更换终点或出行方式。", [String(describing: (mode.title))]))
                    } catch {
                        self.failInitialRoutePlanning(CWL("高德路线规划失败：响应无效，请检查 Key、配额或服务状态后重试。"))
                    }
                }
            }
            activeAmapDirectionsTask = task
        }
    }

    private func startAutomaticReroute() {
        guard isRunning, !previewSuspended, mode == .liveMap, isNavigationFollowing, hasSelectedRoute,
              let location = latestLocation, let destination, !rerouteInFlight else {
            NiuOffRouteReplanPolicy.finishRequest(success: false, state: &offRouteReplanState)
            return
        }
        let provider = routeServiceProvider
        let destinationPoint = destinationCanonicalWGS84 ?? NiuGeoPoint(
            latitude: destination.placemark.coordinate.latitude,
            longitude: destination.placemark.coordinate.longitude)
        let originPoint = NiuGeoPoint(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude)
        let destinationGeneration = destinationRequestGeneration
        let configGeneration = routingConfigGeneration
        let sessionGeneration = generation
        rerouteGeneration += 1
        let token = rerouteGeneration
        rerouteInFlight = true
        stopVoiceGuidance(clearMarker: false)
        replanStatusMessage = CWL("已偏离路线，正在重新规划路线…")
        publishStatus(replanStatusMessage ?? CWL("已偏离路线，正在重新规划路线…"))
        switch provider {
        case .apple:
            let appleRequestFix = NiuAppleRouteCoordinateFix(
                latitude: location.coordinate.latitude,
                longitude: location.coordinate.longitude,
                fixTimestamp: location.timestamp.timeIntervalSince1970,
                requestTimestamp: clock(),
                horizontalAccuracy: location.horizontalAccuracy)
            let request = MKDirections.Request()
            request.source = MKMapItem.forCurrentLocation()
            request.destination = destination
            #if compiler(>=6.4)
            request.transportType = .cycling
            #else
            request.transportType = MKDirectionsTransportType(rawValue: 8)
            #endif
            request.requestsAlternateRoutes = true
            let directions = MKDirections(request: request)
            activeRerouteDirections = directions
            directions.calculate { [weak self] response, error in
                DispatchQueue.main.async {
                    guard let self,
                          token == self.rerouteGeneration,
                          sessionGeneration == self.generation,
                          destinationGeneration == self.destinationRequestGeneration,
                          configGeneration == self.routingConfigGeneration,
                          self.isRunning, !self.previewSuspended, self.mode == .liveMap,
                          self.isNavigationFollowing else { return }
                    self.rerouteInFlight = false
                    self.activeRerouteDirections = nil
                    if let error {
                        self.handleRerouteFailure(CWL("Apple 路线服务不可用：{1}", [String(describing: (error.localizedDescription))]))
                        return
                    }
                    let routes = response?.routes ?? []
                    let responseFix = self.appleResponseFix(at: self.clock())
                    let ingestion = self.makeAppleRouteOptions(from: routes, requestFix: appleRequestFix,
                                                              responseFix: responseFix)
                    let options = ingestion.options
                    guard !options.isEmpty else {
                        let reason: String
                        if ingestion.evaluation.routeCount > 0,
                           ingestion.evaluation.usableRouteIndices.isEmpty,
                           !ingestion.evaluation.unsafeRouteIndices.isEmpty {
                            reason = CWL("Apple 路线坐标暂不可靠")
                        } else {
                            reason = CWL("未找到可用路线")
                        }
                        self.handleRerouteFailure(reason)
                        return
                    }
                    let destinationUpdated = self.updateDestinationCanonicalCoordinate(from: ingestion)
                    self.applyRerouteSuccess(options, updateRecentDestination: destinationUpdated)
                }
            }
        case .amap:
            guard amapConsent, !amapKey.isEmpty,
                  let url = NiuAmapWeb.directionURL(mode: amapVehicleMode, key: amapKey,
                                                    originWgs84: originPoint, destinationWgs84: destinationPoint,
                                                    plate: authorizedMotorPlate, plateConsent: hasAuthorizedMotorPlate) else {
                handleRerouteFailure(CWL("高德设置未就绪，请检查 Key 与同意选项"))
                return
            }
            let mode = amapVehicleMode
            let task = amapRouteScheduler.fetch(url) { [weak self] result in
                guard let self,
                      token == self.rerouteGeneration,
                      sessionGeneration == self.generation,
                      destinationGeneration == self.destinationRequestGeneration,
                      configGeneration == self.routingConfigGeneration,
                      self.isRunning, !self.previewSuspended, self.mode == .liveMap,
                      self.isNavigationFollowing else { return }
                self.rerouteInFlight = false
                self.activeRerouteAmapTask = nil
                switch result {
                case .failure:
                    self.handleRerouteFailure(CWL("高德路线服务不可用"))
                case .success(let data):
                    do {
                        let options = try NiuAmapWeb.parseRoutes(data: data, mode: mode, plateSubmitted: self.hasAuthorizedMotorPlate)
                        guard !options.isEmpty else {
                            self.handleRerouteFailure(CWL("未找到可用路线"))
                            return
                        }
                        self.applyRerouteSuccess(options)
                    } catch NiuAmapWebError.restrictedRoute {
                        self.handleRerouteFailure(CWL("摩托车路线均受限行约束"))
                    } catch NiuAmapWebError.noUsableRoute {
                        self.handleRerouteFailure(CWL("未找到可用{1}路线", [String(describing: (mode.title))]))
                    } catch {
                        self.handleRerouteFailure(CWL("响应无效"))
                    }
                }
            }
            activeRerouteAmapTask = task
        }
    }

    private func applyRerouteSuccess(_ options: [NiuRouteOption], updateRecentDestination: Bool = false) {
        let unique = NiuRouteOption.distinct(options)
        guard let first = unique.first else {
            handleRerouteFailure(CWL("未找到可用路线"))
            return
        }
        cancelAutomaticReroute()
        rerouteInFlight = false
        NiuOffRouteReplanPolicy.finishRequest(success: true, state: &offRouteReplanState)
        let handoffPoint: NiuGeoPoint? = {
            guard let location = latestLocation else { return nil }
            let snapshot = currentSnapshot
            let latitude = location.coordinate.latitude
            let longitude = location.coordinate.longitude
            guard snapshot.hasFix, !snapshot.signalLost,
                  latitude.isFinite, longitude.isFinite,
                  abs(latitude) <= 90, abs(longitude) <= 180 else { return nil }
            return NiuGeoPoint(latitude: latitude, longitude: longitude)
        }()
        let previousProgress = handoffPoint.flatMap { routeNavigationGeometry?.progress(at: $0) }
        let previousOnRoute = previousProgress.map {
            !$0.isDegenerate && $0.distanceFromRouteMeters <= offRouteDistanceLimit
        } ?? false
        let carriedDisplayed = navigationProgress.displayedFraction(
            rawFraction: previousProgress?.fraction, onRoute: previousOnRoute)
        let replacementStart = handoffPoint.flatMap { point -> Double? in
            guard let progress = first.geometry.progress(at: point),
                  !progress.isDegenerate,
                  progress.distanceFromRouteMeters <= offRouteDistanceLimit,
                  progress.fraction.isFinite else { return nil }
            return progress.fraction
        }
        routeOptions = unique
        selectedRouteIndex = 0
        replanStatusMessage = nil
        stopVoiceGuidance(clearMarker: true)
        recordRouteGeometry(first.geometry)
        navigationProgress.installAutoReplanAnchor(
            previousDisplayedFraction: carriedDisplayed,
            replacementStartFraction: replacementStart)
        seedPlannedNavigationEtaAnchor()
        routeFailureMessage = nil
        if updateRecentDestination, let destination {
            let recent = recentDestination(from: destination,
                                           canonicalWGS84: destinationCanonicalWGS84,
                                           appleNative: destinationCanonicalAppleNative,
                                           isAppleShifted: destinationCanonicalIsAppleShifted)
            if recent.latitude.isFinite, recent.longitude.isFinite,
               abs(recent.latitude) <= 90, abs(recent.longitude) <= 180 {
                let before = NiuRecentDestinationsStore.load()
                let after = NiuRecentDestinationsStore.updateExisting(recent)
                if after != before { recentsRevision += 1 }
            }
        }
        invalidateMapSnapshotForExplicitRefresh()
        publishStatus(CWL("已重新规划路线，继续导航…"))
        requestImmediateMapRefresh()
    }

    private func handleRerouteFailure(_ reason: String) {
        rerouteInFlight = false
        activeRerouteDirections = nil
        activeRerouteAmapTask = nil
        NiuOffRouteReplanPolicy.finishRequest(success: false, state: &offRouteReplanState)
        let message = CWL("偏航重算失败，保留原路线：{1}", [String(describing: (reason))])
        replanStatusMessage = message
        publishStatus(message)
    }

    // MARK: 骑行仪表（真实 GPS + 可选 BMS/云端 + 可选天气，原生绘制）

    private func scheduleDashboardTick(token: UUID) {
        guard !dashboardRefreshScheduled else { return }
        dashboardRefreshScheduled = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.dashboardRefreshScheduled = false
            self.dashboardTick(token: token)
        }
    }

    /// Dashboard redraw cadence follows Wi-Fi Output Settings (5...60 FPS), like Android.
    func setDashboardFrameRate(_ fps: Int) {
        let clamped = min(60, max(5, fps))
        guard dashboardFPS != clamped else { return }
        dashboardFPS = clamped
        guard isRunning, mode == .rideDashboard, !previewSuspended else { return }
        startDashboardTimer(token: generation)
    }

    private func startDashboardTimer(token: UUID) {
        dashboardTimer?.cancel()
        dashboardTimer = nil
        let intervalMs = max(16, Int((1000.0 / Double(min(60, max(5, dashboardFPS)))).rounded()))
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.main)
        timer.schedule(deadline: .now() + .milliseconds(max(10, intervalMs)),
                       repeating: .milliseconds(intervalMs),
                       leeway: .milliseconds(max(1, intervalMs / 5)))
        timer.setEventHandler { [weak self] in self?.scheduleDashboardTick(token: token) }
        timer.resume()
        dashboardTimer = timer
    }

    @MainActor
    private func dashboardTick(token: UUID) {
        guard token == generation, isRunning, !previewSuspended, mode == .rideDashboard else { return }
        let snapshot = currentSnapshot
        let options = NiuDashOptions.load()
        // 仅在此处按节流/同意策略异步发起天气请求；渲染函数本身从不访问网络。
        requestWeatherIfNeeded()
        let values = NiuDashData.read(snapshot, options)
        lastDashValues = values
        let status: String
        if snapshot.signalLost {
            status = CWL("GPS 信号丢失（超过 8 秒未更新）")
        } else if snapshot.hasFix {
            status = CWL("实时 GPS 数据")
        } else if !locationAuthorized && locationManager.authorizationStatus != .notDetermined {
            status = CWL("定位权限被拒绝")
        } else {
            status = CWL("等待真实 GPS 定位…")
        }
        statusText = status
        let weather: NiuWeatherDisplay? = dashboardWeatherSlot.report?.display
        let systemDark = currentSystemInterfaceStyle() == .dark
        let width = Int(targetSize.width), height = Int(targetSize.height)
        guard let buffer = renderDashboard(snapshot: snapshot, values: values, options: options,
                                           weather: weather, systemDark: systemDark,
                                           width: width, height: height) else { return }
        lock.withLock { latestBuffer = buffer; latestBufferAt = clock() }
        let image = isBackgroundExecution ? nil : latestImageFromBuffer()
        onFrame?(buffer)
        if !isBackgroundExecution { onPreviewImage?(image, status) }
    }

    @MainActor
    private func renderDashboard(snapshot: NiuRideSnapshot, values: NiuDashValues, options: NiuDashOptions,
                                 weather: NiuWeatherDisplay?, systemDark: Bool,
                                 width: Int, height: Int) -> CVPixelBuffer? {
        guard let image = NiuDashRenderer.shared.renderImage(snapshot: snapshot, values: values,
                                                             options: options, weather: weather,
                                                             systemDark: systemDark,
                                                             width: width, height: height),
              let cgImage = image.cgImage else { return nil }
        return NiuPixelBufferRenderer.render(image: cgImage, width: width, height: height, aspectFit: false)
    }
}

// MARK: - App 内独立投屏面板（仅小牛输出显示）

final class NiuAspectPreviewView: UIImageView {
    private let collapsesWhenEmpty: Bool
    private var aspectConstraint: NSLayoutConstraint?
    private var zeroHeightConstraint: NSLayoutConstraint?
    private var aspectRatio: CGFloat?

    init(collapsesWhenEmpty: Bool) {
        self.collapsesWhenEmpty = collapsesWhenEmpty
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        contentMode = .scaleAspectFit
        backgroundColor = .black
        if collapsesWhenEmpty {
            let constraint = heightAnchor.constraint(equalToConstant: 0)
            constraint.priority = UILayoutPriority(999)
            constraint.isActive = true
            zeroHeightConstraint = constraint
            isHidden = true
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @discardableResult
    func setAspectRatio(width: CGFloat, height: CGFloat) -> Bool {
        guard let ratio = NiuPreviewGeometry.aspectRatio(width: width, height: height) else { return false }
        apply(ratio: ratio)
        return true
    }

    func updateImage(_ image: UIImage?) {
        guard let image, let ratio = NiuPreviewGeometry.aspectRatio(for: image.size) else {
            self.image = nil
            if collapsesWhenEmpty { collapse() }
            return
        }
        apply(ratio: ratio)
        self.image = image
        isHidden = false
    }

    private func apply(ratio: CGFloat) {
        guard aspectRatio.map({ abs($0 - ratio) >= 0.0001 }) ?? true else { return }
        aspectRatio = ratio
        aspectConstraint?.isActive = false
        zeroHeightConstraint?.isActive = false
        let constraint = heightAnchor.constraint(equalTo: widthAnchor, multiplier: 1 / ratio)
        constraint.priority = UILayoutPriority(999)
        constraint.isActive = true
        aspectConstraint = constraint
    }

    private func collapse() {
        aspectConstraint?.isActive = false
        aspectConstraint = nil
        aspectRatio = nil
        zeroHeightConstraint?.isActive = true
        isHidden = true
    }
}

final class NiuIndependentPanelView: UIView {
    var onModeChange: ((NiuProjectionSourceMode) -> Void)?
    var onOpenDetails: (() -> Void)?
    var onSample: ((UIImage) -> Void)?
    var selectionLocked = false { didSet { updateButtons() } }
    var casting = false { didSet { updateSample() } }
    private var sourceButtons: [UIButton] = []
    private let statusLabel = UILabel()
    private let previewView = NiuAspectPreviewView(collapsesWhenEmpty: true)
    private let sampleView = NiuAspectPreviewView(collapsesWhenEmpty: true)
    private let sampleButton = UIButton(type: .system)
    private let detailsButton = UIButton(type: .system)
    private(set) var selectedMode: NiuProjectionSourceMode = .carPlay

    override init(frame: CGRect) {
        super.init(frame: frame)
        let heading = UILabel()
        heading.text = CWL("投屏来源")
        heading.font = .preferredFont(forTextStyle: .headline)
        heading.numberOfLines = 0
        heading.adjustsFontForContentSizeCategory = true
        sampleButton.configuration = .plain()
        sampleButton.configuration?.title = CWL("示例预览")
        sampleButton.configuration?.image = UIImage(systemName: "arrow.up.left.and.arrow.down.right")
        sampleButton.configuration?.imagePlacement = .trailing
        sampleButton.configuration?.buttonSize = .small
        sampleButton.configuration?.imagePadding = 6
        sampleButton.tintColor = .secondaryLabel
        sampleButton.addAction(UIAction { [weak self] _ in self?.showSample() }, for: .touchUpInside)
        let header = UIStackView(arrangedSubviews: [heading, UIView(), sampleButton, detailsButton])
        header.alignment = .center
        let picker = UIStackView()
        picker.distribution = .fillEqually
        picker.isLayoutMarginsRelativeArrangement = true
        picker.directionalLayoutMargins = .init(top: 4, leading: 4, bottom: 4, trailing: 4)
        picker.backgroundColor = .secondarySystemFill
        picker.layer.cornerRadius = 16
        for mode in NiuProjectionSourceMode.allCases {
            let button = UIButton(type: .system)
            var config = UIButton.Configuration.plain()
            config.title = mode.shortTitle
            let symbol: String
            switch mode {
            case .carPlay: symbol = "carplay"
            case .liveMap: symbol = "location"
            case .rideDashboard: symbol = "speedometer"
            }
            config.image = UIImage(systemName: symbol) ?? UIImage(systemName: mode.symbolName)
            config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 15)
            config.imagePadding = 5
            config.contentInsets = .init(top: 8, leading: 2, bottom: 8, trailing: 2)
            config.titleLineBreakMode = .byWordWrapping
            config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var result = incoming
                result.font = UIFont.preferredFont(forTextStyle: .subheadline)
                return result
            }
            button.configuration = config
            button.layer.cornerRadius = 12
            button.titleLabel?.numberOfLines = 0
            let minimum = button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
            minimum.priority = .defaultHigh
            minimum.isActive = true
            button.addAction(UIAction { [weak self] _ in
                guard let self, !self.selectionLocked, self.selectedMode != mode else { return }
                self.setMode(mode)
                self.onModeChange?(mode)
            }, for: .touchUpInside)
            picker.addArrangedSubview(button)
            sourceButtons.append(button)
        }
        for image in [previewView, sampleView] {
            image.layer.cornerRadius = 18
            image.layer.cornerCurve = .continuous
            image.clipsToBounds = true
            image.isUserInteractionEnabled = true
            image.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        sampleView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(showSample)))
        previewView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(openPreviewDetails)))
        statusLabel.font = .preferredFont(forTextStyle: .footnote)
        statusLabel.textColor = .secondaryLabel
        statusLabel.numberOfLines = 0
        statusLabel.adjustsFontForContentSizeCategory = true
        detailsButton.configuration = .plain()
        detailsButton.configuration?.buttonSize = .small
        detailsButton.addAction(UIAction { [weak self] _ in self?.onOpenDetails?() }, for: .touchUpInside)
        let stack = UIStackView(arrangedSubviews: [header, picker, sampleView, previewView, statusLabel])
        stack.axis = .vertical
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func showSample() {
        if let image = sampleView.image { onSample?(image) }
    }

    @objc private func openPreviewDetails() {
        if selectedMode.isIndependent { onOpenDetails?() }
    }

    private func updateButtons() {
        for (mode, button) in zip(NiuProjectionSourceMode.allCases, sourceButtons) {
            let chosen = selectedMode == mode
            button.isEnabled = !selectionLocked
            button.backgroundColor = chosen ? UIColor { traits in
                traits.userInterfaceStyle == .dark ? .systemGray5 : .white
            } : .clear
            button.layer.shadowOpacity = chosen ? 0.09 : 0
            button.layer.shadowRadius = 3
            button.layer.shadowOffset = CGSize(width: 0, height: 1)
            button.configuration?.baseForegroundColor = chosen ? .label : .secondaryLabel
            button.accessibilityTraits = chosen ? [.button, .selected] : .button
        }
    }

    private func updateSample() {
        let show = !casting && previewView.image == nil
        sampleButton.isHidden = !show
        guard show else {
            if sampleView.image != nil { sampleView.updateImage(nil) }
            return
        }
        let asset: String
        switch selectedMode {
        case .carPlay: asset = "niu_home_carplay"
        case .liveMap: asset = "niu_home_map"
        case .rideDashboard: asset = "niu_home_dash"
        }
        sampleView.updateImage(UIImage(named: asset, in: .main, compatibleWith: traitCollection))
    }

    func setMode(_ mode: NiuProjectionSourceMode) {
        if selectedMode != mode {
            previewView.updateImage(nil)
            statusLabel.text = nil
        }
        selectedMode = mode
        refresh(mode: mode)
    }

    func refresh(mode: NiuProjectionSourceMode? = nil, running: Bool = false, status: String? = nil) {
        let current = mode ?? selectedMode
        updateButtons()
        updateSample()
        detailsButton.isHidden = !current.isIndependent
        detailsButton.configuration?.title = current.shortTitle
        detailsButton.configuration?.image = UIImage(systemName: "slider.horizontal.3")
        detailsButton.configuration?.imagePadding = 6
        if let status { statusLabel.text = status }
        statusLabel.isHidden = !current.isIndependent || (!running && previewView.isHidden) || (statusLabel.text?.isEmpty ?? true)
    }

    func updatePreview(_ image: UIImage?, status: String? = nil) {
        guard selectedMode.isIndependent else { return }
        previewView.updateImage(image)
        if !sampleView.isHidden || image == nil { updateSample() }
        if let status, statusLabel.text != status { statusLabel.text = status }
        statusLabel.isHidden = image == nil || (statusLabel.text?.isEmpty ?? true)
    }
}

// MARK: - 独立投屏详情页（预览、地图与仪表控制）

final class NiuIndependentProjectionViewController: UIViewController, PHPickerViewControllerDelegate, MKMapViewDelegate, UITextFieldDelegate, UIGestureRecognizerDelegate {
    let coordinator: NiuIndependentCoordinator
    var onModeChange: ((NiuProjectionSourceMode) -> Void)?
    enum TabAction {
        case start, stop, cancel, home
        var title: String {
            switch self {
            case .start: return CWL("开始投屏")
            case .stop: return CWL("停止投屏")
            case .cancel: return CWL("取消连接")
            case .home: return CWL("返回首页")
            }
        }
    }
    var tabAction: (() -> TabAction)?
    var onTabAction: ((TabAction) -> Void)?
    private var visibleTabAction: TabAction?

    func finishTabPreview() {
        guard onTabAction != nil else { return }
        flushAmapKeyPersistence(applyToProducer: true)
        endSearchEditing()
        previewTimer?.invalidate()
        coordinator.stopPreviewIfActive()
    }

    var onRequestStart: (() -> Void)?
    var onRequestStop: (() -> Void)?
    var onRequestTargetSize: ((NiuProjectionSourceMode) -> CGSize)?

    private let initialTargetSize: CGSize
    private let scroll = UIScrollView()
    private let stack = UIStackView()
    private let sourceHeadingLabel = UILabel()
    private let modeControl = UISegmentedControl(items: NiuProjectionSourceMode.allCases.map(\.title))
    private let detailLabel = UILabel()
    private let warningLabel = UILabel()
    private let statusLabel = UILabel()
    private let previewView = NiuAspectPreviewView(collapsesWhenEmpty: false)
    private weak var mapWaitingLabel: UILabel?
    private let startButton = UIButton(type: .system)
    private let liveMapStatusContainer = UIStackView()
    private let liveMapRunningRow = UIStackView()
    private let liveMapStatusLabel = UILabel()
    private let stopProjectionButton = UIButton(type: .system)
    private let liveMapStartButton = UIButton(type: .system)
    private let mapControls = UIView()
    private let destinationStack = UIStackView()
    private let destinationMyLocationRow = UIStackView()
    private let destinationInputRow = UIStackView()
    private let destinationChoices = UIStackView()
    private var choiceGeneration: Int?
    private let destinationReadyRow = UIStackView()
    private let destinationNameLabel = UILabel()
    private let changeDestinationButton = UIButton(type: .system)
    private let searchField = UITextField()
    private let searchButton = UIButton(type: .system)
    private let clearRouteButton = UIButton(type: .system)
    private let navigationButton = UIButton(type: .system)
    private let recentsSection = UIStackView()
    private let recentsList = UIStackView()
    private let viewAllRecentsButton = UIButton(type: .system)
    private let routeSummaryContainer = UIStackView()
    private let routeWarningLabel = UILabel()
    private let routeActionsRow = UIStackView()
    private let voiceCard = UIView()
    private let voiceSwitch = UISwitch()
    private let routeOptionsScroll = UIScrollView()
    private let routeOptionsStack = UIStackView()
    private let routingSettingsCard = UIView()
    private let routingSettingsStack = UIStackView()
    private let providerControl = UISegmentedControl(items: NiuRouteProvider.allCases.map(\.title))
    private let mapModeControl = UISegmentedControl(items: NiuMapAppearanceMode.allCases.map(\.title))
    private let amapSettingsStack = UIStackView()
    private let amapKeyField = UITextField()
    private let amapVehicleControl = UISegmentedControl(items: NiuAmapVehicleMode.allCases.map(\.title))
    private let amapConsentSwitch = UISwitch()
    private let motorPlateStack = UIStackView()
    private let motorPlateField = UITextField()
    private let motorPlateConsentRow = UIStackView()
    private let motorPlateConsent = UISwitch()
    private let motorPlateStorageStatus = UILabel()
    private let amapHowToButton = UIButton(type: .system)
    private let mapZoomRow = UIStackView()
    private let zoomButtons = (0..<3).map { _ in UIButton(type: .system) }
    private let weatherOffsetRow = UIStackView()
    private let weatherOffsetSlider = UISlider()
    private let weatherOffsetValue = UILabel()
    private let weatherVerticalRow = UIStackView()
    private let weatherVerticalSlider = UISlider()
    private let weatherVerticalValue = UILabel()
    private let mapWeatherSwitch = UISwitch()
    private let mapWeatherRow = UIStackView()
    private let mapWeatherStatusLabel = UILabel()
    private let mapCachePreloadSwitch = UISwitch()
    private let mapCachePreloadRow = UIStackView()
    private let mapCachePreloadNote = UILabel()
    private let streetBasemapStack = UIStackView()
    private let streetBasemapControl = UISegmentedControl(items: [CWL("OpenFreeMap"), CWL("高德地图")])
    private let streetBasemapNote = UILabel()
    private let streetBasemapCopyrightButton = UIButton(type: .system)
    private let amapBasemapStatusLabel = UILabel()
    private let mapSpeedSwitch = UISwitch()
    private let isBLEOutput: Bool
    private let mapInfoBoxTransparencyRow = UIStackView()
    private let mapInfoBoxTransparencySlider = UISlider()
    private let mapInfoBoxTransparencyValueLabel = UILabel()
    private let amapVehicleLabel = UILabel()
    private let amapConsentRow = UIStackView()
    private let replanCard = UIView()
    private let replanControl = UISegmentedControl(items: NiuOffRouteReplanThreshold.allCases.map(\.title))
    private let routeInfoButton = UIButton(type: .system)
    private var selectedMode: NiuProjectionSourceMode
    private var previewImage: UIImage?
    private var pendingSearchReveal = false
    private var lastSearchViewportSize: CGSize = .zero
    private var lastSearchFieldFrame: CGRect = .zero
    private var lastNavigationButtonFollowing: Bool?
    private var lastProjectionButtonPrimary: Bool?
    private var currentRecents: [NiuRecentDestination] = []
    private var lastRecentsRevisionSeen = -1
    private var lastLiveMapRunning: Bool?
    private var lastRouteReady: Bool?
    private var lastDestinationEditing = false
    private var isEditingDestination = false
    private var lastStatusRowText: String?
    private var lastDestNameText: String?
    private var lastRouteWarningText: String?
    private var lastRouteOptionsSignature: String?
    private var lastRoutingProvider: NiuRouteProvider?
    private var lastAmapVehicle: NiuAmapVehicleMode?
    private var lastAmapConsent: Bool?
    private var lastMapWeather: Bool?
    private var lastBasemapCachePreload: Bool?
    private var lastStreetBasemap: NiuStreetBasemap?
    private var lastMapAppearanceMode: NiuMapAppearanceMode?
    private var lastMapInfoBoxTransparency: Double?
    private var lastReplanThreshold: NiuOffRouteReplanThreshold?
    private var keyPersistenceWorkItem: DispatchWorkItem?
    private var pendingKeyPersistenceText: String?

    // 骑行仪表手机端设置（仅在选中骑行仪表时显示；持久化并即时刷新预览/投屏）
    private let dashboardControls = UIView()
    private let dashboardStack = UIStackView()
    private let dashModeControl = UISegmentedControl(items: [CWL("自动"), CWL("日间"), CWL("夜间")])
    private let dashModeStatusLabel = UILabel()
    var instrumentConnected: (() -> Bool)?
    private let dashPhotoRow = UIStackView()
    private let dashPhotoActions = UIStackView()
    private let dashWheelStatus = UILabel()
    private let dashWheelDataRow = UIStackView()
    private var optionSummaries: [String: UILabel] = [:]
    private var dashPhotoButtons: [Int: UIView] = [:]
    private let dashPhotoOverlayControl = UIStackView()
    private let dashPhotoOverlayStatusLabel = UILabel()
    private let dashPhotoOverlaySlider = UISlider()
    private var dashPhotoImportInFlight = false
    private weak var activeDashCropController: NiuDashPhotoCropViewController?
    private let dashSceneButtons = (0..<3).map { _ in UIButton(type: .custom) }
    private let dashSceneImages = (0..<3).map { _ in UIImageView() }
    private let dashSceneCaptions = (0..<3).map { _ in UILabel() }
    private let dashSocControl = UISegmentedControl(items: ["BMS", CWL("云端")])
    private let dashRangeControl = UISegmentedControl(items: [CWL("实时"), CWL("云端")])
    private let dashBMSControls = UIStackView()
    private let dashMasterSwitch = UISwitch()
    private let dashFieldSwitches: [UISwitch] = (0..<6).map { _ in UISwitch() }
    private let dashWheelPressureSwitch = UISwitch()
    private let dashWheelTemperatureSwitch = UISwitch()
    private let dashWheelHelpLabel = UILabel()
    private let dashNoteLabel = UILabel()
    private let dashWeatherSwitch = UISwitch()
    private let dashWeatherStatusLabel = UILabel()
    private let dashCloudRow = UIStackView()
    private let dashCloudStatusLabel = UILabel()
    private let dashCloudRefreshButton = UIButton(type: .system)
    private var dashOptions = NiuDashOptions()
    private var dashStoredBits = 63
    private let dashFieldLabels = NiuDashFormatting.metricLabels
    private var lastDashSceneNight: Bool?

    init(coordinator: NiuIndependentCoordinator, mode: NiuProjectionSourceMode, initialTargetSize: CGSize,
         isBLEOutput: Bool = false) {
        self.isBLEOutput = isBLEOutput
        self.coordinator = coordinator
        self.selectedMode = mode
        self.initialTargetSize = initialTargetSize
        let stored = NiuDashPreferences.loadState()
        self.dashOptions = stored.options
        self.dashStoredBits = stored.storedBits
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = onTabAction == nil ? CWL("小牛独立投屏") : selectedMode.shortTitle
        view.backgroundColor = .systemGroupedBackground
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
            self?.flushAmapKeyPersistence(applyToProducer: true)
            self?.endSearchEditing()
            self?.dismiss(animated: true)
        })
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.keyboardDismissMode = .interactive
        scroll.alwaysBounceVertical = true
        view.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor)
        ])
        let backgroundTap = UITapGestureRecognizer(target: self, action: #selector(handleBackgroundTap(_:)))
        backgroundTap.cancelsTouchesInView = false
        backgroundTap.delegate = self
        view.addGestureRecognizer(backgroundTap)
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 16),
            stack.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -20),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -24)
        ])
        sourceHeadingLabel.text = CWL("画面来源")
        sourceHeadingLabel.font = .preferredFont(forTextStyle: .headline)
        sourceHeadingLabel.numberOfLines = 0
        stack.addArrangedSubview(sourceHeadingLabel)
        if onTabAction != nil {
            navigationItem.rightBarButtonItem = nil
            modeControl.isHidden = true
        }
        modeControl.selectedSegmentIndex = NiuProjectionSourceMode.allCases.firstIndex(of: selectedMode) ?? 0
        modeControl.addAction(UIAction { [weak self] _ in self?.modeChanged() }, for: .valueChanged)
        stack.addArrangedSubview(modeControl)
        detailLabel.font = .preferredFont(forTextStyle: .footnote)
        detailLabel.textColor = .secondaryLabel
        detailLabel.numberOfLines = 0
        stack.addArrangedSubview(detailLabel)
        warningLabel.text = CWL("独立来源只在你主动点击开始后运行，不启动 CarPlay、不需要 MFi 身份，也不会解除蓝牙车辆授权。")
        warningLabel.font = .preferredFont(forTextStyle: .footnote)
        warningLabel.textColor = .secondaryLabel
        warningLabel.numberOfLines = 0
        stack.addArrangedSubview(warningLabel)
        configureLiveMapStatusViews()
        if !previewView.setAspectRatio(width: initialTargetSize.width, height: initialTargetSize.height) {
            previewView.setAspectRatio(width: 16, height: 9)
        }
        previewView.layer.cornerRadius = 12
        previewView.clipsToBounds = true
        stack.addArrangedSubview(previewView)
        stack.addArrangedSubview(liveMapStatusContainer)
        let waiting = UILabel()
        waiting.text = CWL("正在获取定位和地图…")
        waiting.textColor = .lightGray
        waiting.isHidden = selectedMode != .liveMap
        waiting.font = .preferredFont(forTextStyle: .subheadline)
        waiting.textAlignment = .center
        waiting.numberOfLines = 0
        waiting.translatesAutoresizingMaskIntoConstraints = false
        previewView.addSubview(waiting)
        NSLayoutConstraint.activate([
            waiting.centerXAnchor.constraint(equalTo: previewView.centerXAnchor),
            waiting.centerYAnchor.constraint(equalTo: previewView.centerYAnchor),
            waiting.widthAnchor.constraint(lessThanOrEqualTo: previewView.widthAnchor, multiplier: 0.9)
        ])
        mapWaitingLabel = waiting
        let zoomTitle = UILabel()
        zoomTitle.text = CWL("地图缩放")
        zoomTitle.font = .preferredFont(forTextStyle: .subheadline)
        zoomTitle.adjustsFontForContentSizeCategory = true
        zoomTitle.numberOfLines = 0
        mapZoomRow.alignment = .center
        mapZoomRow.spacing = 8
        mapZoomRow.addArrangedSubview(zoomTitle)
        let stepper = UIStackView()
        stepper.alignment = .center
        stepper.backgroundColor = .secondarySystemGroupedBackground
        stepper.layer.cornerRadius = 22
        stepper.layer.cornerCurve = .continuous
        mapZoomRow.addArrangedSubview(stepper)
        for (index, button) in zoomButtons.enumerated() {
            button.accessibilityLabel = [CWL("缩小地图"), CWL("恢复自动缩放"), CWL("放大地图")][index]
            button.widthAnchor.constraint(equalToConstant: index == 1 ? 68 : 46).isActive = true
            button.heightAnchor.constraint(equalToConstant: 44).isActive = true
            if index == 1 {
                button.titleLabel?.font = .monospacedDigitSystemFont(ofSize: 15, weight: .semibold)
                let highlight = UIView()
                highlight.isUserInteractionEnabled = false
                highlight.backgroundColor = UIColor.systemBlue.withAlphaComponent(0.12)
                highlight.layer.cornerRadius = 16
                highlight.translatesAutoresizingMaskIntoConstraints = false
                button.insertSubview(highlight, at: 0)
                NSLayoutConstraint.activate([
                    highlight.leadingAnchor.constraint(equalTo: button.leadingAnchor),
                    highlight.trailingAnchor.constraint(equalTo: button.trailingAnchor),
                    highlight.topAnchor.constraint(equalTo: button.topAnchor, constant: 6),
                    highlight.bottomAnchor.constraint(equalTo: button.bottomAnchor, constant: -6)
                ])
            } else {
                let symbol = UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
                button.setImage(UIImage(systemName: index == 0 ? "minus" : "plus", withConfiguration: symbol), for: .normal)
            }
            button.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                let producer = self.coordinator.producer
                producer.setMapZoom(index == 1 ? 0 : producer.mapZoomStep + index - 1)
                self.refreshLiveMapSection()
            }, for: .touchUpInside)
            stepper.addArrangedSubview(button)
        }
        statusLabel.font = .preferredFont(forTextStyle: .footnote)
        statusLabel.adjustsFontForContentSizeCategory = true
        statusLabel.textColor = .secondaryLabel
        statusLabel.numberOfLines = 0
        stack.addArrangedSubview(statusLabel)
        configureDashboardControls()
        stack.addArrangedSubview(dashboardControls)
        configureDestinationCard()
        stack.addArrangedSubview(mapControls)
        configureRouteOptionsRow()
        stack.addArrangedSubview(routeOptionsScroll)
        configureRouteSummaryViews()
        stack.addArrangedSubview(routeSummaryContainer)
        stack.addArrangedSubview(mapZoomRow)
        configureRecentsSection()
        stack.addArrangedSubview(recentsSection)
        configureVoiceCard()
        stack.addArrangedSubview(voiceCard)
        configureReplanCard()
        stack.addArrangedSubview(replanCard)
        configureRoutingSettingsCard()
        stack.addArrangedSubview(routingSettingsCard)
        startButton.configuration = .borderedProminent()
        startButton.configuration?.title = selectedMode.startButtonTitle
        startButton.addAction(UIAction { [weak self] _ in self?.toggleStart() }, for: .touchUpInside)
        stack.addArrangedSubview(startButton)
        configureRouteInfoButton()
        stack.addArrangedSubview(routeInfoButton)

        // 预览与状态通过 coordinator 的当前值轮询，避免覆盖首页面板的回调。
        refreshUI()
    }

    private func makeIconView(_ name: String, color: UIColor, pointSize: CGFloat = 15) -> UIImageView {
        let view = UIImageView(image: UIImage(systemName: name,
                                              withConfiguration: UIImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)))
        view.tintColor = color
        view.contentMode = .scaleAspectFit
        view.translatesAutoresizingMaskIntoConstraints = false
        view.widthAnchor.constraint(equalToConstant: 20).isActive = true
        view.heightAnchor.constraint(equalToConstant: 20).isActive = true
        return view
    }

    private func makeSpacer() -> UIView {
        let view = UIView()
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    private func makeHairline() -> UIView {
        let view = UIView()
        view.backgroundColor = .separator
        view.translatesAutoresizingMaskIntoConstraints = false
        view.heightAnchor.constraint(equalToConstant: 0.5).isActive = true
        return view
    }

    private func configureLiveMapStatusViews() {
        liveMapStatusContainer.axis = .vertical
        liveMapStatusContainer.spacing = 8
        liveMapRunningRow.axis = .horizontal
        liveMapRunningRow.spacing = 8
        liveMapRunningRow.alignment = .center
        let dot = UIImageView(image: UIImage(systemName: "circle.fill"))
        dot.tintColor = .systemGreen
        dot.contentMode = .scaleAspectFit
        dot.translatesAutoresizingMaskIntoConstraints = false
        dot.widthAnchor.constraint(equalToConstant: 8).isActive = true
        dot.heightAnchor.constraint(equalToConstant: 8).isActive = true
        liveMapStatusLabel.font = .preferredFont(forTextStyle: .subheadline)
        liveMapStatusLabel.textColor = .label
        liveMapStatusLabel.text = CWL("投屏中")
        liveMapStatusLabel.numberOfLines = 0
        liveMapStatusLabel.adjustsFontForContentSizeCategory = true
        liveMapStatusLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        stopProjectionButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        stopProjectionButton.configuration = .tinted()
        stopProjectionButton.configuration?.image = UIImage(systemName: "stop.fill")
        stopProjectionButton.configuration?.imagePadding = 6
        stopProjectionButton.configuration?.title = CWL("停止投屏")
        stopProjectionButton.configuration?.baseForegroundColor = .systemRed
        stopProjectionButton.configuration?.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12)
        stopProjectionButton.addAction(UIAction { [weak self] _ in self?.toggleStart() }, for: .touchUpInside)
        liveMapRunningRow.addArrangedSubview(dot)
        liveMapRunningRow.addArrangedSubview(liveMapStatusLabel)
        liveMapRunningRow.addArrangedSubview(makeSpacer())
        liveMapRunningRow.addArrangedSubview(stopProjectionButton)
        liveMapStartButton.configuration = .borderedProminent()
        if onTabAction != nil { NiuHomeStyle.styleProjectionButton(liveMapStartButton) }
        liveMapStartButton.configuration?.buttonSize = .large
        liveMapStartButton.configuration?.image = UIImage(systemName: "play.fill")
        liveMapStartButton.configuration?.imagePadding = 8
        liveMapStartButton.configuration?.title = selectedMode.startButtonTitle
        liveMapStartButton.addAction(UIAction { [weak self] _ in self?.toggleStart() }, for: .touchUpInside)
        liveMapStatusContainer.addArrangedSubview(liveMapRunningRow)
        liveMapStatusContainer.addArrangedSubview(liveMapStartButton)
    }

    private func makeDashboardTitleLabel(_ text: String) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = .preferredFont(forTextStyle: .subheadline)
        label.textColor = .label
        label.adjustsFontForContentSizeCategory = true
        return label
    }

    /// Collapse the container, leaving each control's model-specific visibility intact.
    private func addOptions(to stack: UIStackView, title: String, icon: String, color: UIColor = .systemBlue) -> UIStackView {
        let button = UIButton(type: .system)
        button.accessibilityLabel = title
        let iconView = UIImageView(image: SettingsIcon.image(icon, color))
        iconView.contentMode = .scaleAspectFit
        let name = makeDashboardTitleLabel(title)
        name.numberOfLines = 0
        let summary = UILabel()
        summary.font = .preferredFont(forTextStyle: .footnote)
        summary.adjustsFontForContentSizeCategory = true
        summary.textColor = .secondaryLabel
        summary.numberOfLines = 0
        summary.textAlignment = .right
        summary.setContentHuggingPriority(UILayoutPriority(249), for: .horizontal)
        summary.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        optionSummaries[icon] = summary
        let arrow = UIImageView(image: UIImage(systemName: "chevron.down"))
        arrow.tintColor = .tertiaryLabel
        arrow.contentMode = .scaleAspectFit
        let row = UIStackView(arrangedSubviews: [iconView, name, summary, arrow])
        let titleLimit = name.widthAnchor.constraint(lessThanOrEqualTo: row.widthAnchor, multiplier: 0.50)
        row.spacing = 10
        row.alignment = .center
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: button.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: button.trailingAnchor),
            row.topAnchor.constraint(equalTo: button.topAnchor, constant: 6),
            row.bottomAnchor.constraint(equalTo: button.bottomAnchor, constant: -6),
            titleLimit,
            iconView.widthAnchor.constraint(equalToConstant: 28),
            iconView.heightAnchor.constraint(equalToConstant: 28),
            arrow.widthAnchor.constraint(equalToConstant: 16),
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        ])
        let options = UIStackView()
        options.axis = .vertical
        options.spacing = 10
        options.isHidden = true
        button.accessibilityValue = CWL("已折叠")
        button.addAction(UIAction { [weak button, weak options, weak arrow, weak summary] _ in
            guard let options else { return }
            options.isHidden.toggle()
            titleLimit.isActive = options.isHidden
            summary?.isHidden = !options.isHidden
            arrow?.image = UIImage(systemName: options.isHidden ? "chevron.down" : "chevron.up")
            button?.accessibilityValue = options.isHidden ? CWL("已折叠") : CWL("已展开")
        }, for: .touchUpInside)
        stack.addArrangedSubview(makeHairline())
        stack.addArrangedSubview(button)
        stack.addArrangedSubview(options)
        return options
    }

    private func configureDashboardControls() {
        dashboardControls.backgroundColor = .secondarySystemGroupedBackground
        dashboardControls.layer.cornerRadius = 14
        dashboardControls.clipsToBounds = true
        dashboardStack.axis = .vertical
        dashboardStack.spacing = 10
        dashboardStack.isLayoutMarginsRelativeArrangement = true
        dashboardStack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12)
        dashboardStack.translatesAutoresizingMaskIntoConstraints = false
        dashboardControls.addSubview(dashboardStack)
        NSLayoutConstraint.activate([
            dashboardStack.topAnchor.constraint(equalTo: dashboardControls.topAnchor),
            dashboardStack.leadingAnchor.constraint(equalTo: dashboardControls.leadingAnchor),
            dashboardStack.trailingAnchor.constraint(equalTo: dashboardControls.trailingAnchor),
            dashboardStack.bottomAnchor.constraint(equalTo: dashboardControls.bottomAnchor)
        ])

        // 显示模式
        let modeHeader = UIStackView(arrangedSubviews: [makeIconView("speedometer", color: .systemBlue),
                                                        makeDashboardTitleLabel(CWL("显示模式")), makeSpacer(), dashModeStatusLabel])
        modeHeader.axis = .horizontal
        modeHeader.spacing = 8
        modeHeader.alignment = .center
        dashModeStatusLabel.font = .preferredFont(forTextStyle: .caption1)
        dashModeStatusLabel.textColor = .secondaryLabel
        dashModeStatusLabel.adjustsFontForContentSizeCategory = true
        dashModeStatusLabel.textAlignment = .right
        dashModeStatusLabel.numberOfLines = 0
        dashboardStack.addArrangedSubview(modeHeader)
        dashModeControl.selectedSegmentIndex = dashOptions.mode
        dashModeControl.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.dashOptions.mode = max(0, min(2, self.dashModeControl.selectedSegmentIndex))
            self.saveAndApplyDashboardOptions()
        }, for: .valueChanged)
        dashboardStack.addArrangedSubview(dashModeControl)

        // 背景设置（原生三张场景缩略预览）
        let backgroundOptions = addOptions(to: dashboardStack, title: CWL("背景与照片"), icon: "photo", color: .systemPurple)
        let sceneRow = UIStackView(arrangedSubviews: dashSceneButtons)
        sceneRow.axis = .horizontal
        sceneRow.spacing = 8
        sceneRow.distribution = .fillEqually
        let sceneTitles = [CWL("雪山"), CWL("日落余晖"), CWL("纯黑")]
        for (index, button) in dashSceneButtons.enumerated() {
            let image = dashSceneImages[index]
            image.contentMode = .scaleAspectFill
            image.clipsToBounds = true
            image.layer.cornerRadius = 9
            image.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            image.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
            let caption = dashSceneCaptions[index]
            caption.text = sceneTitles[index]
            caption.font = .preferredFont(forTextStyle: .caption1)
            caption.adjustsFontForContentSizeCategory = true
            caption.numberOfLines = 0
            caption.textAlignment = .center
            let content = UIStackView(arrangedSubviews: [image, caption])
            content.axis = .vertical
            content.spacing = 4
            content.isUserInteractionEnabled = false
            content.translatesAutoresizingMaskIntoConstraints = false
            button.addSubview(content)
            NSLayoutConstraint.activate([
                content.topAnchor.constraint(equalTo: button.topAnchor),
                content.leadingAnchor.constraint(equalTo: button.leadingAnchor),
                content.trailingAnchor.constraint(equalTo: button.trailingAnchor),
                content.bottomAnchor.constraint(equalTo: button.bottomAnchor),
                image.heightAnchor.constraint(equalTo: image.widthAnchor,
                                              multiplier: niuDashBackgroundThumbnailHeightRatio),
                button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
            ])
            button.accessibilityLabel = CWL("背景：{1}", [String(describing: (sceneTitles[index]))])
            button.addAction(UIAction { [weak self] _ in self?.selectDashboardScene(index) }, for: .touchUpInside)
        }
        backgroundOptions.addArrangedSubview(sceneRow)
        dashPhotoRow.axis = .horizontal
        dashPhotoRow.spacing = 8
        dashPhotoRow.distribution = .fillEqually
        backgroundOptions.addArrangedSubview(dashPhotoRow)
        let editPhoto = UIButton(type: .system)
        editPhoto.configuration = .plain()
        editPhoto.configuration?.title = CWL("编辑")
        editPhoto.configuration?.image = UIImage(systemName: "pencil")
        editPhoto.configuration?.imagePadding = 4
        editPhoto.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.editDashPhoto(self.dashOptions.scene)
        }, for: .touchUpInside)
        let more = UIButton(type: .system)
        more.configuration = .plain()
        more.configuration?.title = CWL("更多")
        more.configuration?.image = UIImage(systemName: "ellipsis.circle")
        more.configuration?.imagePadding = 4
        more.showsMenuAsPrimaryAction = true
        more.menu = UIMenu(children: [
            UIAction(title: CWL("删除"), image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
                guard let self else { return }
                self.confirmRemoveDashPhoto(self.dashOptions.scene)
            }
        ])
        dashPhotoActions.distribution = .fillEqually
        dashPhotoActions.addArrangedSubview(editPhoto)
        dashPhotoActions.addArrangedSubview(more)
        backgroundOptions.addArrangedSubview(dashPhotoActions)
        dashPhotoOverlayControl.axis = .vertical
        dashPhotoOverlayControl.spacing = 4
        let overlayHeader = UIStackView(arrangedSubviews: [
            makeDashboardTitleLabel(CWL("整图遮罩")), makeSpacer(), dashPhotoOverlayStatusLabel
        ])
        overlayHeader.axis = .horizontal
        overlayHeader.spacing = 8
        overlayHeader.alignment = .firstBaseline
        dashPhotoOverlayStatusLabel.font = .preferredFont(forTextStyle: .caption1)
        dashPhotoOverlayStatusLabel.textColor = .secondaryLabel
        dashPhotoOverlayStatusLabel.adjustsFontForContentSizeCategory = true
        dashPhotoOverlayStatusLabel.textAlignment = .right
        dashPhotoOverlayStatusLabel.numberOfLines = 0
        dashPhotoOverlaySlider.minimumValue = 0
        dashPhotoOverlaySlider.maximumValue = 100
        dashPhotoOverlaySlider.isContinuous = true
        dashPhotoOverlaySlider.accessibilityLabel = CWL("整图遮罩")
        dashPhotoOverlaySlider.addAction(UIAction { [weak self] _ in
            self?.dashboardPhotoOverlayChanged()
        }, for: .valueChanged)
        let overlayEndAction = UIAction { [weak self] _ in
            self?.finishDashboardPhotoOverlayTracking()
        }
        dashPhotoOverlaySlider.addAction(overlayEndAction, for: .touchUpInside)
        dashPhotoOverlaySlider.addAction(overlayEndAction, for: .touchUpOutside)
        dashPhotoOverlaySlider.addAction(overlayEndAction, for: .touchCancel)
        dashPhotoOverlayControl.addArrangedSubview(overlayHeader)
        dashPhotoOverlayControl.addArrangedSubview(dashPhotoOverlaySlider)
        dashPhotoOverlayControl.isHidden = true
        backgroundOptions.addArrangedSubview(dashPhotoOverlayControl)
        let batteryOptions = addOptions(to: dashboardStack, title: CWL("电量与续航"), icon: "battery.75", color: .systemGreen)
        reloadDashPhotos()

        // 电量来源 / 预计续航
        let socGroup = UIStackView()
        socGroup.axis = .vertical
        socGroup.spacing = 6
        socGroup.addArrangedSubview(makeDashboardTitleLabel(CWL("电量来源")))
        dashSocControl.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            let cloud = self.dashSocControl.selectedSegmentIndex == 1
            self.dashOptions.cloudSoc = cloud
            self.saveAndApplyDashboardOptions()
            if cloud { self.refreshCloudFromSelector() }
        }, for: .valueChanged)
        let socRetap = UITapGestureRecognizer(target: self, action: #selector(dashboardSocRetapped))
        socRetap.cancelsTouchesInView = false
        dashSocControl.addGestureRecognizer(socRetap)
        socGroup.addArrangedSubview(dashSocControl)
        let rangeGroup = UIStackView()
        rangeGroup.axis = .vertical
        rangeGroup.spacing = 6
        rangeGroup.addArrangedSubview(makeDashboardTitleLabel(CWL("预计续航")))
        dashRangeControl.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            let cloud = self.dashRangeControl.selectedSegmentIndex == 1
            self.dashOptions.cloudRange = cloud
            self.saveAndApplyDashboardOptions()
            if cloud { self.refreshCloudFromSelector() }
        }, for: .valueChanged)
        let rangeRetap = UITapGestureRecognizer(target: self, action: #selector(dashboardRangeRetapped))
        rangeRetap.cancelsTouchesInView = false
        dashRangeControl.addGestureRecognizer(rangeRetap)
        rangeGroup.addArrangedSubview(dashRangeControl)
        let selectRow = UIStackView(arrangedSubviews: [socGroup, rangeGroup])
        selectRow.axis = .horizontal
        selectRow.spacing = 12
        selectRow.distribution = .fillEqually
        selectRow.alignment = .top
        batteryOptions.addArrangedSubview(selectRow)

        dashCloudStatusLabel.font = .preferredFont(forTextStyle: .caption1)
        dashCloudStatusLabel.textColor = .secondaryLabel
        dashCloudStatusLabel.adjustsFontForContentSizeCategory = true
        dashCloudStatusLabel.numberOfLines = 0
        dashCloudStatusLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        dashCloudRefreshButton.configuration = .plain()
        dashCloudRefreshButton.configuration?.title = CWL("刷新云端数据")
        dashCloudRefreshButton.configuration?.baseForegroundColor = .systemBlue
        dashCloudRefreshButton.configuration?.contentInsets = NSDirectionalEdgeInsets(top: 2, leading: 4, bottom: 2, trailing: 0)
        dashCloudRefreshButton.contentHorizontalAlignment = .trailing
        dashCloudRefreshButton.setContentHuggingPriority(.required, for: .horizontal)
        dashCloudRefreshButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        dashCloudRefreshButton.addAction(UIAction { [weak self] _ in self?.refreshCloudFromSelector() }, for: .touchUpInside)
        dashCloudRow.axis = .horizontal
        dashCloudRow.spacing = 8
        dashCloudRow.alignment = .center
        dashCloudRow.addArrangedSubview(dashCloudStatusLabel)
        dashCloudRow.addArrangedSubview(makeSpacer())
        dashCloudRow.addArrangedSubview(dashCloudRefreshButton)
        dashCloudRow.isHidden = true
        batteryOptions.addArrangedSubview(dashCloudRow)

        // 电池与 BMS 总开关 + 六项独立开关
        let batteryHeader = UIStackView(arrangedSubviews: [makeDashboardTitleLabel(CWL("电池与 BMS")), makeSpacer(), dashMasterSwitch])
        batteryHeader.axis = .horizontal
        batteryHeader.spacing = 8
        batteryHeader.alignment = .center
        dashMasterSwitch.accessibilityLabel = CWL("显示电池与 BMS")
        dashMasterSwitch.addAction(UIAction { [weak self] _ in self?.dashboardMasterChanged() }, for: .valueChanged)
        dashBMSControls.axis = .vertical
        dashBMSControls.spacing = dashboardStack.spacing
        dashBMSControls.addArrangedSubview(batteryHeader)

        let fieldsGrid = UIStackView()
        fieldsGrid.axis = .vertical
        fieldsGrid.spacing = 4
        for row in 0..<3 {
            let rowStack = UIStackView()
            rowStack.axis = .horizontal
            rowStack.spacing = 8
            rowStack.distribution = .fillEqually
            rowStack.alignment = .center
            for column in 0..<2 {
                let index = row * 2 + column
                let label = UILabel()
                label.text = dashFieldLabels[index]
                label.font = .preferredFont(forTextStyle: .footnote)
                label.textColor = .label
                label.adjustsFontForContentSizeCategory = true
                let toggle = dashFieldSwitches[index]
                toggle.accessibilityLabel = dashFieldLabels[index]
                toggle.addAction(UIAction { [weak self] _ in self?.dashboardFieldChanged(index) }, for: .valueChanged)
                let cell = UIStackView(arrangedSubviews: [label, makeSpacer(), toggle])
                cell.axis = .horizontal
                cell.spacing = 4
                cell.alignment = .center
                rowStack.addArrangedSubview(cell)
            }
            fieldsGrid.addArrangedSubview(rowStack)
        }
        dashBMSControls.addArrangedSubview(fieldsGrid)

        dashNoteLabel.font = .preferredFont(forTextStyle: .caption1)
        dashNoteLabel.textColor = .secondaryLabel
        dashNoteLabel.adjustsFontForContentSizeCategory = true
        dashNoteLabel.numberOfLines = 0
        dashBMSControls.addArrangedSubview(dashNoteLabel)
        batteryOptions.addArrangedSubview(dashBMSControls)
        let tireOptions = addOptions(to: dashboardStack, title: CWL("胎压与胎温"), icon: "gauge.with.dots.needle.50percent", color: .systemOrange)

        // 胎压/胎温独立于云端电量与 BMS 总开关，默认关闭。
        let wheelTitle = makeDashboardTitleLabel(CWL("胎压与胎温"))
        let wheelRow = UIStackView()
        wheelRow.axis = .horizontal
        wheelRow.spacing = 8
        wheelRow.distribution = .fillEqually
        wheelRow.alignment = .center
        let wheelItems: [(String, UISwitch)] = [
            (CWL("胎压"), dashWheelPressureSwitch),
            (CWL("胎温"), dashWheelTemperatureSwitch)
        ]
        for (title, toggle) in wheelItems {
            let label = UILabel()
            label.text = title
            label.font = .preferredFont(forTextStyle: .footnote)
            label.textColor = .label
            label.adjustsFontForContentSizeCategory = true
            label.numberOfLines = 0
            toggle.accessibilityLabel = title
            toggle.addAction(UIAction { [weak self] _ in self?.dashboardWheelChanged() }, for: .valueChanged)
            let cell = UIStackView(arrangedSubviews: [label, makeSpacer(), toggle])
            cell.axis = .horizontal
            cell.spacing = 4
            cell.alignment = .center
            wheelRow.addArrangedSubview(cell)
        }
        dashWheelHelpLabel.text = CWL("胎压和胎温来自小牛云端，需要登录小牛账号并绑定车辆，且车辆传感器支持并由云端提供数据。")
        dashWheelHelpLabel.font = .preferredFont(forTextStyle: .caption1)
        dashWheelHelpLabel.textColor = .secondaryLabel
        dashWheelHelpLabel.adjustsFontForContentSizeCategory = true
        dashWheelHelpLabel.numberOfLines = 0
        tireOptions.addArrangedSubview(wheelTitle)
        tireOptions.addArrangedSubview(wheelRow)
        dashWheelDataRow.axis = .vertical
        dashWheelDataRow.spacing = 6
        dashWheelStatus.font = .preferredFont(forTextStyle: .subheadline)
        dashWheelStatus.textColor = .label
        dashWheelStatus.numberOfLines = 0
        dashWheelStatus.adjustsFontForContentSizeCategory = true
        dashWheelDataRow.addArrangedSubview(dashWheelStatus)
        let refreshWheel = UIButton(type: .system)
        refreshWheel.configuration = .plain()
        refreshWheel.configuration?.title = CWL("刷新云端数据")
        refreshWheel.configuration?.image = UIImage(systemName: "arrow.clockwise")
        refreshWheel.configuration?.imagePadding = 6
        refreshWheel.addAction(UIAction { [weak self] _ in self?.refreshCloudFromSelector() }, for: .touchUpInside)
        dashWheelDataRow.addArrangedSubview(refreshWheel)
        tireOptions.addArrangedSubview(dashWheelDataRow)
        tireOptions.addArrangedSubview(dashWheelHelpLabel)

        let separator = makeHairline()
        dashboardStack.addArrangedSubview(separator)

        // 可选 Open-Meteo 天气（默认开启，可关闭并记住；仅发送当前 WGS84 坐标）
        let weatherLabel = UILabel()
        weatherLabel.text = CWL("仪表天气")
        weatherLabel.font = .preferredFont(forTextStyle: .footnote)
        weatherLabel.textColor = .label
        weatherLabel.adjustsFontForContentSizeCategory = true
        weatherLabel.numberOfLines = 1
        let weatherRow = UIStackView(arrangedSubviews: [weatherLabel, makeSpacer(), dashWeatherSwitch])
        weatherRow.axis = .horizontal
        weatherRow.spacing = 8
        weatherRow.alignment = .center
        dashWeatherSwitch.accessibilityLabel = CWL("在骑行仪表显示 Open-Meteo 天气")
        dashWeatherSwitch.addAction(UIAction { [weak self] _ in self?.dashboardWeatherChanged() }, for: .valueChanged)
        dashboardStack.addArrangedSubview(weatherRow)

        dashWeatherStatusLabel.font = .preferredFont(forTextStyle: .caption1)
        dashWeatherStatusLabel.textColor = .secondaryLabel
        dashWeatherStatusLabel.adjustsFontForContentSizeCategory = true
        dashWeatherStatusLabel.numberOfLines = 0
        dashboardStack.addArrangedSubview(dashWeatherStatusLabel)

        refreshDashboardControls()
    }

    private func reloadDashPhotos() {
        dashPhotoRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
        dashPhotoButtons.removeAll()
        let existingSlots = NiuDashAppearance.customScenes.filter { NiuDashPhotos.shared.photo($0) != nil }
        for slot in existingSlots {
            guard let photo = NiuDashPhotos.shared.photo(slot) else { continue }
            let view = makeDashPhotoThumbnail(slot: slot, photo: photo)
            dashPhotoButtons[slot] = view
            dashPhotoRow.addArrangedSubview(view)
            let selected = dashOptions.scene == slot
            view.layer.borderWidth = selected ? 2 : 1
            view.layer.borderColor = (selected ? UIColor.systemBlue : UIColor.separator).cgColor
            if let select = view.viewWithTag(1) as? UIButton {
                select.accessibilityTraits = selected ? [.button, .selected] : [.button]
            }
        }
        if existingSlots.count < 3 {
            let upload = NiuDashUploadButton(frame: .zero)
            upload.addAction(UIAction { [weak self] _ in self?.chooseDashPhoto() }, for: .touchUpInside)
            upload.heightAnchor.constraint(equalTo: upload.widthAnchor,
                                           multiplier: niuDashBackgroundThumbnailHeightRatio).isActive = true
            dashPhotoRow.addArrangedSubview(upload)
        }
        let placeholders = max(0, 3 - existingSlots.count - (existingSlots.count < 3 ? 1 : 0))
        for _ in 0..<placeholders {
            let placeholder = UIView()
            placeholder.heightAnchor.constraint(equalTo: placeholder.widthAnchor,
                                                multiplier: niuDashBackgroundThumbnailHeightRatio).isActive = true
            dashPhotoRow.addArrangedSubview(placeholder)
        }
        dashPhotoRow.isHidden = false
    }

    private func makeDashPhotoThumbnail(slot: Int, photo: UIImage) -> UIView {
        let container = UIView(frame: .zero)
        container.clipsToBounds = true
        container.layer.cornerRadius = 9
        container.backgroundColor = .secondarySystemFill
        container.accessibilityLabel = CWL("自定义背景 {1}", [String(describing: (slot - 2))])
        let preview = UIImageView(image: photo)
        preview.contentMode = .scaleAspectFill
        preview.clipsToBounds = true
        preview.translatesAutoresizingMaskIntoConstraints = false
        let select = UIButton(type: .custom)
        select.tag = 1
        select.translatesAutoresizingMaskIntoConstraints = false
        select.accessibilityLabel = CWL("自定义背景 {1}", [String(describing: (slot - 2))])
        select.addAction(UIAction { [weak self] _ in self?.selectDashboardScene(slot) }, for: .touchUpInside)
        container.addSubview(preview)
        container.addSubview(select)
        let check = UIImageView(image: UIImage(systemName: "checkmark.circle.fill"))
        check.tintColor = .systemBlue
        check.backgroundColor = .white
        check.layer.cornerRadius = 9
        check.clipsToBounds = true
        check.tag = 2
        check.isHidden = dashOptions.scene != slot
        check.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(check)
        NSLayoutConstraint.activate([
            check.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -4),
            check.topAnchor.constraint(equalTo: container.topAnchor, constant: 4),
            check.widthAnchor.constraint(equalToConstant: 18),
            check.heightAnchor.constraint(equalToConstant: 18),
            preview.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            preview.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            preview.topAnchor.constraint(equalTo: container.topAnchor),
            preview.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            select.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            select.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            select.topAnchor.constraint(equalTo: container.topAnchor),
            select.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            container.heightAnchor.constraint(equalTo: container.widthAnchor,
                                              multiplier: niuDashBackgroundThumbnailHeightRatio)
        ])
        return container
    }

    private func chooseDashPhoto() {
        guard !dashPhotoImportInFlight, presentedViewController == nil else { return }
        var configuration = PHPickerConfiguration()
        configuration.filter = .images
        configuration.selectionLimit = 1
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = self
        present(picker, animated: true)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        guard let provider = results.first?.itemProvider else {
            picker.dismiss(animated: true)
            return
        }
        guard !dashPhotoImportInFlight else {
            picker.dismiss(animated: true)
            return
        }
        let identifier = provider.registeredTypeIdentifiers.first { UTType($0)?.conforms(to: .image) == true }
            ?? UTType.image.identifier
        dashPhotoImportInFlight = true
        dashPhotoRow.isUserInteractionEnabled = false
        picker.dismiss(animated: true) { [weak self] in
            provider.loadFileRepresentation(forTypeIdentifier: identifier) { [weak self] url, _ in
                let data = url.flatMap(NiuDashPhotos.jpeg)
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.dashPhotoImportInFlight = false
                    self.dashPhotoRow.isUserInteractionEnabled = true
                    guard let data, let image = UIImage(data: data) else {
                        self.showDashPhotoError()
                        return
                    }
                    self.presentDashPhotoEditor(image: image, slot: nil, initialState: NiuDashCropState(),
                                                originalData: data)
                }
            }
        }
    }

    private func editDashPhoto(_ slot: Int) {
        guard !dashPhotoImportInFlight, presentedViewController == nil else { return }
        guard let image = NiuDashPhotos.shared.original(slot) else {
            showDashPhotoError()
            return
        }
        presentDashPhotoEditor(image: image, slot: slot, initialState: NiuDashPhotos.shared.cropState(slot),
                               originalData: nil)
    }

    private func currentDashboardTargetAspect() -> CGFloat {
        let size = resolvedTargetSize(for: .rideDashboard)
        return niuDashPhotoTargetAspect(width: size.width, height: size.height)
    }

    private func presentDashPhotoEditor(image: UIImage, slot: Int?, initialState: NiuDashCropState,
                                        originalData: Data?) {
        guard presentedViewController == nil else { return }
        let targetAspect = currentDashboardTargetAspect()
        let controller = NiuDashPhotoCropViewController(image: image, slot: slot,
                                                       initialState: initialState,
                                                       originalData: originalData,
                                                       targetAspect: targetAspect)
        activeDashCropController = controller
        controller.onApply = { [weak self] source, state, suppliedOriginalData, completion in
            DispatchQueue.global(qos: .userInitiated).async {
                let result: Result<Int, Error>
                do {
                    let savedSlot = try NiuDashPhotos.shared.save(slot: slot, source: source,
                                                                  originalData: suppliedOriginalData,
                                                                  state: state, aspect: targetAspect)
                    result = .success(savedSlot)
                } catch {
                    result = .failure(error)
                }
                DispatchQueue.main.async {
                    guard let self else { return }
                    switch result {
                    case .success(let savedSlot):
                        let editor = self.activeDashCropController
                        editor?.navigationController?.isModalInPresentation = false
                        let dismissTarget: UIViewController?
                        if let navigation = editor?.navigationController {
                            dismissTarget = navigation
                        } else {
                            dismissTarget = editor
                        }
                        let complete: () -> Void = { [weak self] in
                            guard let self else { return }
                            self.activeDashCropController = nil
                            self.reloadDashPhotos()
                            if slot == nil {
                                self.selectDashboardScene(savedSlot)
                            } else if self.dashOptions.scene == savedSlot {
                                self.selectDashboardScene(savedSlot)
                            } else {
                                self.refreshDashboardControls()
                            }
                        }
                        if let dismissTarget {
                            dismissTarget.dismiss(animated: true, completion: complete)
                        } else {
                            complete()
                        }
                    case .failure(let error):
                        completion(error)
                    }
                }
            }
        }
        let navigation = UINavigationController(rootViewController: controller)
        navigation.modalPresentationStyle = .pageSheet
        present(navigation, animated: true)
    }

    private func confirmRemoveDashPhoto(_ slot: Int) {
        let alert = UIAlertController(title: CWL("删除这张自定义背景？"), message: CWL("不会删除相册中的原图。"), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: CWL("取消"), style: .cancel))
        alert.addAction(UIAlertAction(title: CWL("删除"), style: .destructive) { [weak self] _ in
            guard let self else { return }
            do {
                try NiuDashPhotos.shared.remove(slot)
                self.reloadDashPhotos()
                if self.dashOptions.scene == slot {
                    self.selectDashboardScene(0)
                } else {
                    self.refreshDashboardControls()
                }
            } catch {
                self.showDashPhotoError()
            }
        })
        present(alert, animated: true)
    }

    private func showDashPhotoError() {
        let alert = UIAlertController(title: CWL("无法更新自定义背景"), message: CWL("请重试或选择其他图片。"), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: CWL("好"), style: .default))
        present(alert, animated: true)
    }

    private func selectDashboardScene(_ index: Int) {
        dashOptions.scene = NiuDashAppearance.clampedScene(index)
        saveAndApplyDashboardOptions()
    }

    private func saveAndApplyDashboardOptions() {
        NiuDashPreferences.save(dashOptions, storedBits: dashStoredBits)
        refreshDashboardControls()
        coordinator.producer.refreshDashboardNow()
    }

    private func dashboardMasterChanged() {
        if dashMasterSwitch.isOn {
            let restored = dashStoredBits == 0 ? NiuDashOptions.allVisibleMask : dashStoredBits
            dashStoredBits = restored
            dashOptions.mask = restored
            dashStoredBits = restored
        } else {
            if dashOptions.mask != 0 { dashStoredBits = dashOptions.mask }
            dashOptions.mask = 0
        }
        saveAndApplyDashboardOptions()
    }

    private func dashboardFieldChanged(_ index: Int) {
        guard dashFieldSwitches.indices.contains(index) else { return }
        let bit = 1 << index
        var bits = dashOptions.mask
        if bits == 0 {
            bits = dashStoredBits == 0 ? NiuDashOptions.allVisibleMask : dashStoredBits
        }
        if dashFieldSwitches[index].isOn {
            bits |= bit
        } else {
            bits &= ~bit
        }
        bits &= NiuDashOptions.allVisibleMask
        dashStoredBits = bits
        dashOptions.mask = bits
        saveAndApplyDashboardOptions()
    }

    private func refreshCloudFromSelector() {
        NiuDashData.requestCloudRefresh()
        coordinator.producer.refreshDashboardNow()
        refreshDashboardControls()
    }

    @objc private func dashboardSocRetapped() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.dashSocControl.selectedSegmentIndex == 1, self.dashOptions.cloudSoc else { return }
            self.refreshCloudFromSelector()
        }
    }

    @objc private func dashboardRangeRetapped() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.dashRangeControl.selectedSegmentIndex == 1, self.dashOptions.cloudRange else { return }
            self.refreshCloudFromSelector()
        }
    }

    private func dashboardWheelChanged() {
        dashOptions.wheelPressure = dashWheelPressureSwitch.isOn
        dashOptions.wheelTemperature = dashWheelTemperatureSwitch.isOn
        saveAndApplyDashboardOptions()
        if dashOptions.wheelPressure || dashOptions.wheelTemperature {
            refreshCloudFromSelector()
        }
    }

    private func dashboardWeatherChanged() {
        let enabled = dashWeatherSwitch.isOn
        coordinator.producer.setDashboardWeatherEnabled(enabled)
        statusLabel.text = coordinator.currentStatus
        refreshDashboardControls()
        refreshLiveMapSection()
        coordinator.producer.refreshDashboardNow()
    }

    private func dashboardNoteText() -> String {
        let mask = dashOptions.mask & NiuDashOptions.allVisibleMask
        if mask == 0 { return CWL("电池信息已隐藏，重新开启可恢复之前的选择。") }
        var parts: [String] = []
        let localRangeVisible = (mask & 2) != 0 && !dashOptions.cloudRange
        let energyVisible = (mask & 4) != 0
        if localRangeVisible {
            parts.append("实时续航按 BMS 剩余电量和近 200 km 平均能耗估算。")
        } else if energyVisible {
            parts.append("平均能耗按近 200 km 计算。")
        }
        if localRangeVisible || energyVisible {
            parts.append("实时续航和平均能耗需同一块电池累计 200 km 有效骑行数据。")
        }
        if (mask & 16) != 0 {
            parts.append("内阻差取自 JK 保护板各通道电阻读数，可能包含采样线电阻，不等同于电芯实测内阻。")
        }
        return parts.joined(separator: " ")
    }

    private func dashboardPhotoOverlayActivePercent(night: Bool) -> Int {
        NiuDashPhotoOverlay.percent(day: dashOptions.photoOverlayDayPercent,
                                    night: dashOptions.photoOverlayNightPercent,
                                    isNight: night)
    }

    private func dashboardPhotoOverlayStatus(night: Bool, percent: Int) -> String {
        CWL(night ? "夜间 · 黑色 {1}%" : "日间 · 白色 {1}%", [String(percent)])
    }

    private func refreshDashboardPhotoOverlay(night: Bool) {
        let custom = NiuDashAppearance.customScenes.contains(dashOptions.scene) &&
            NiuDashPhotos.shared.photo(dashOptions.scene) != nil
        if dashPhotoOverlayControl.isHidden == custom {
            dashPhotoOverlayControl.isHidden = !custom
        }
        guard custom else { return }
        let percent = dashboardPhotoOverlayActivePercent(night: night)
        let status = dashboardPhotoOverlayStatus(night: night, percent: percent)
        if dashPhotoOverlayStatusLabel.text != status {
            dashPhotoOverlayStatusLabel.text = status
        }
        if dashPhotoOverlaySlider.accessibilityValue != status {
            dashPhotoOverlaySlider.accessibilityValue = status
        }
        if !dashPhotoOverlaySlider.isTracking,
           abs(dashPhotoOverlaySlider.value - Float(percent)) > 0.0001 {
            dashPhotoOverlaySlider.setValue(Float(percent), animated: false)
        }
    }

    private func dashboardPhotoOverlayChanged() {
        guard NiuDashAppearance.customScenes.contains(dashOptions.scene),
              NiuDashPhotos.shared.photo(dashOptions.scene) != nil else { return }
        let percent = NiuDashPhotoOverlay.clamped(Int(dashPhotoOverlaySlider.value.rounded()))
        let night = NiuDashAppearance.isNight(mode: dashOptions.mode,
                                              systemDark: coordinator.producer.currentSystemIsDark)
        var changed = false
        if night {
            if dashOptions.photoOverlayNightPercent != percent {
                dashOptions.photoOverlayNightPercent = percent
                changed = true
            }
        } else if dashOptions.photoOverlayDayPercent != percent {
            dashOptions.photoOverlayDayPercent = percent
            changed = true
        }
        guard changed else { return }
        NiuDashPreferences.save(dashOptions, storedBits: dashStoredBits)
        let status = dashboardPhotoOverlayStatus(night: night, percent: percent)
        if dashPhotoOverlayStatusLabel.text != status {
            dashPhotoOverlayStatusLabel.text = status
        }
        if dashPhotoOverlaySlider.accessibilityValue != status {
            dashPhotoOverlaySlider.accessibilityValue = status
        }
        coordinator.producer.refreshDashboardNow()
    }

    private func finishDashboardPhotoOverlayTracking() {
        guard !dashPhotoOverlayControl.isHidden else { return }
        let night = NiuDashAppearance.isNight(mode: dashOptions.mode,
                                              systemDark: coordinator.producer.currentSystemIsDark)
        let percent = dashboardPhotoOverlayActivePercent(night: night)
        if abs(dashPhotoOverlaySlider.value - Float(percent)) > 0.0001 {
            dashPhotoOverlaySlider.setValue(Float(percent), animated: false)
        }
    }

    private func refreshDashboardControls() {
        guard isViewLoaded else { return }
        let systemDark = coordinator.producer.currentSystemIsDark
        let night = NiuDashAppearance.isNight(mode: dashOptions.mode, systemDark: systemDark)
        if dashModeControl.selectedSegmentIndex != dashOptions.mode {
            dashModeControl.selectedSegmentIndex = dashOptions.mode
        }
        let display = night ? CWL("夜间") : CWL("日间")
        let modeText = dashOptions.mode == 0 ? CWL("跟随系统 · 当前{1}", [String(describing: (display))]) : CWL("固定{1}模式", [String(describing: (display))])
        if dashModeStatusLabel.text != modeText { dashModeStatusLabel.text = modeText }

        let sceneAppearanceChanged = lastDashSceneNight != night
        lastDashSceneNight = night
        let titles = [CWL("雪山"), CWL("日落余晖"), CWL("纯黑")]
        let scene = titles.indices.contains(dashOptions.scene) ? titles[dashOptions.scene] : CWL("自定义背景")
        optionSummaries["photo"]?.text = scene + " · " + (dashOptions.mode == 0 ? CWL("自动") : display)
        var sources: [String] = []
        if dashOptions.effectiveMask & 1 != 0 {
            sources.append(CWL("电量 {1}", [dashOptions.cloudSoc ? CWL("云端") : "BMS"]))
        }
        if dashOptions.effectiveMask & 2 != 0 {
            sources.append(CWL("续航 {1}", [dashOptions.cloudRange ? CWL("云端") : CWL("实时")]))
        }
        optionSummaries["battery.75"]?.text = sources.isEmpty ? CWL("已隐藏") : sources.joined(separator: " · ")
        optionSummaries["gauge.with.dots.needle.50percent"]?.text =
            (dashOptions.wheelPressure ? CWL("胎压开") : CWL("胎压关")) + " · " +
            (dashOptions.wheelTemperature ? CWL("胎温开") : CWL("胎温关"))
        dashPhotoActions.isHidden = dashPhotoButtons[dashOptions.scene] == nil
        for (index, button) in dashSceneButtons.enumerated() {
            let thumbnail = dashSceneImages[index]
            if sceneAppearanceChanged || thumbnail.image == nil {
                thumbnail.image = NiuDashRenderer.shared.sceneThumbnail(
                    scene: index, night: night, size: CGSize(width: 540, height: 243))
            }
            let selected = dashOptions.scene == index
            thumbnail.layer.borderWidth = selected ? 2 : 1
            thumbnail.layer.borderColor = (selected ? UIColor.systemBlue : UIColor.separator).cgColor
            dashSceneCaptions[index].textColor = selected ? .systemBlue : .secondaryLabel
            button.accessibilityLabel = CWL("背景：{1}{2}", [String(describing: (titles[index])), String(describing: (selected ? CWL("，已选择") : ""))])
            button.accessibilityTraits = selected ? [.button, .selected] : [.button]
        }

        for (slot, button) in dashPhotoButtons {
            let selected = dashOptions.scene == slot
            button.viewWithTag(2)?.isHidden = !selected
            button.layer.borderWidth = selected ? 2 : 1
            button.layer.borderColor = (selected ? UIColor.systemBlue : UIColor.separator).cgColor
            if let select = button.viewWithTag(1) as? UIButton {
                select.accessibilityTraits = selected ? [.button, .selected] : [.button]
            }
        }
        refreshDashboardPhotoOverlay(night: night)
        let socIndex = dashOptions.cloudSoc ? 1 : 0
        if dashSocControl.selectedSegmentIndex != socIndex { dashSocControl.selectedSegmentIndex = socIndex }
        let rangeIndex = dashOptions.cloudRange ? 1 : 0
        if dashRangeControl.selectedSegmentIndex != rangeIndex { dashRangeControl.selectedSegmentIndex = rangeIndex }

        // Hiding the entire arranged stack also collapses the grid and help text.
        // The stored BMS switches are left untouched when changing sources.
        if dashBMSControls.isHidden != dashOptions.cloudSoc {
            dashBMSControls.isHidden = dashOptions.cloudSoc
        }
        let masterOn = !dashOptions.cloudSoc && dashOptions.mask != 0
        if dashMasterSwitch.isOn != masterOn { dashMasterSwitch.setOn(masterOn, animated: false) }
        let bits = masterOn ? dashOptions.mask : dashStoredBits
        for (index, toggle) in dashFieldSwitches.enumerated() {
            let isOn = (bits & (1 << index)) != 0
            if toggle.isOn != isOn { toggle.setOn(isOn, animated: false) }
            if toggle.isEnabled != masterOn { toggle.isEnabled = masterOn }
            toggle.alpha = masterOn ? 1 : 0.45
        }

        let note = dashboardNoteText()
        if dashNoteLabel.text != note { dashNoteLabel.text = note }
        if dashWheelPressureSwitch.isOn != dashOptions.wheelPressure {
            dashWheelPressureSwitch.setOn(dashOptions.wheelPressure, animated: false)
        }
        if dashWheelTemperatureSwitch.isOn != dashOptions.wheelTemperature {
            dashWheelTemperatureSwitch.setOn(dashOptions.wheelTemperature, animated: false)
        }

        let batteryCloudVisible = ((dashOptions.effectiveMask & 1) != 0 && dashOptions.cloudSoc) ||
            ((dashOptions.effectiveMask & 2) != 0 && dashOptions.cloudRange)
        let wheelVisible = dashOptions.wheelPressure || dashOptions.wheelTemperature
        if dashCloudRow.isHidden == batteryCloudVisible { dashCloudRow.isHidden = !batteryCloudVisible }
        if batteryCloudVisible {
            let note = coordinator.producer.latestDashValues?.cloudNote.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let status = note.isEmpty ? (NiuKqiCloudMemorySession.current() == nil ? NiuDashCloudLoginNote : CWL("正在获取云端数据…")) : note
            if dashCloudStatusLabel.text != status { dashCloudStatusLabel.text = status }
        }
        if dashWheelDataRow.isHidden == wheelVisible { dashWheelDataRow.isHidden = !wheelVisible }
        if wheelVisible {
            let values = coordinator.producer.latestDashValues
            func reading(_ pressure: Double?, _ temperature: Double?, _ historical: Bool?) -> String {
                var parts: [String] = []
                if dashOptions.wheelPressure { parts.append(pressure.map { String(format: "%.2f bar", $0) } ?? "—") }
                if dashOptions.wheelTemperature { parts.append(temperature.map { String(format: "%.0f°C", $0) } ?? "—") }
                if historical == true { parts.append(CWL("历史读数")) }
                return parts.joined(separator: " · ")
            }
            let summary = CWL("前轮 {1}，后轮 {2}", [
                reading(values?.frontPressureBar, values?.frontTemperatureC, values?.frontWheelHistorical),
                reading(values?.backPressureBar, values?.backTemperatureC, values?.backWheelHistorical)
            ])
            let note = values?.wheelNote.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let status = note.isEmpty ? (NiuKqiCloudMemorySession.current() == nil ? NiuDashCloudLoginNote : CWL("正在获取胎压胎温数据…")) : note
            let text = summary + "\n" + status
            if dashWheelStatus.text != text { dashWheelStatus.text = text }
        }

        let weatherEnabled = coordinator.producer.isDashboardWeatherEnabled
        if dashWeatherSwitch.isOn != weatherEnabled { dashWeatherSwitch.setOn(weatherEnabled, animated: false) }
        let weatherStatus = coordinator.producer.dashboardWeatherStatusText
        if dashWeatherStatusLabel.text != weatherStatus { dashWeatherStatusLabel.text = weatherStatus }
    }

    private func configureDestinationCard() {
        mapControls.backgroundColor = .secondarySystemGroupedBackground
        mapControls.layer.cornerRadius = 14
        mapControls.clipsToBounds = true
        destinationStack.axis = .vertical
        destinationStack.spacing = 0
        destinationStack.translatesAutoresizingMaskIntoConstraints = false
        mapControls.addSubview(destinationStack)
        NSLayoutConstraint.activate([
            destinationStack.topAnchor.constraint(equalTo: mapControls.topAnchor),
            destinationStack.leadingAnchor.constraint(equalTo: mapControls.leadingAnchor),
            destinationStack.trailingAnchor.constraint(equalTo: mapControls.trailingAnchor),
            destinationStack.bottomAnchor.constraint(equalTo: mapControls.bottomAnchor)
        ])
        destinationMyLocationRow.axis = .horizontal
        destinationMyLocationRow.spacing = 10
        destinationMyLocationRow.alignment = .center
        destinationMyLocationRow.isLayoutMarginsRelativeArrangement = true
        destinationMyLocationRow.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12)
        destinationMyLocationRow.addArrangedSubview(makeIconView("location.fill", color: .systemBlue))
        let myLocationLabel = UILabel()
        myLocationLabel.text = CWL("我的位置")
        myLocationLabel.font = .preferredFont(forTextStyle: .body)
        myLocationLabel.textColor = .label
        destinationMyLocationRow.addArrangedSubview(myLocationLabel)
        destinationMyLocationRow.addArrangedSubview(makeSpacer())

        destinationInputRow.axis = .horizontal
        destinationInputRow.spacing = 8
        destinationInputRow.alignment = .center
        destinationInputRow.isLayoutMarginsRelativeArrangement = true
        destinationInputRow.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 8)
        destinationInputRow.addArrangedSubview(makeIconView("mappin.circle.fill", color: .systemRed))
        searchField.placeholder = CWL("输入目的地")
        searchField.borderStyle = .none
        searchField.backgroundColor = .clear
        searchField.font = .preferredFont(forTextStyle: .body)
        searchField.returnKeyType = .search
        searchField.clearButtonMode = .whileEditing
        searchField.delegate = self
        searchField.inputAccessoryView = makeKeyboardToolbar()
        searchField.addAction(UIAction { [weak self] _ in self?.beginSearchEditing() }, for: .editingDidBegin)
        searchField.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.pendingSearchReveal = false
            let text = (self.searchField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty, self.coordinator.producer.hasReadyNavigationRoute, self.isEditingDestination {
                self.isEditingDestination = false
                self.refreshLiveMapSection()
            }
        }, for: .editingDidEnd)
        searchField.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        searchField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        destinationInputRow.addArrangedSubview(searchField)
        var searchConfig = UIButton.Configuration.plain()
        searchConfig.image = UIImage(systemName: "magnifyingglass",
                                     withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold))
        searchConfig.baseForegroundColor = .systemBlue
        searchConfig.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 2)
        searchButton.configuration = searchConfig
        searchButton.accessibilityLabel = CWL("搜索终点")
        searchButton.setContentHuggingPriority(.required, for: .horizontal)
        searchButton.addAction(UIAction { [weak self] _ in self?.searchDestination() }, for: .touchUpInside)
        destinationInputRow.addArrangedSubview(searchButton)

        destinationReadyRow.axis = .horizontal
        destinationReadyRow.spacing = 10
        destinationReadyRow.alignment = .center
        destinationReadyRow.isLayoutMarginsRelativeArrangement = true
        destinationReadyRow.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 8)
        destinationReadyRow.addArrangedSubview(makeIconView("mappin.circle.fill", color: .systemRed))
        destinationNameLabel.font = .preferredFont(forTextStyle: .body)
        destinationNameLabel.textColor = .label
        destinationNameLabel.lineBreakMode = .byTruncatingTail
        destinationNameLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        destinationReadyRow.addArrangedSubview(destinationNameLabel)
        changeDestinationButton.configuration = .plain()
        changeDestinationButton.configuration?.title = CWL("更换")
        changeDestinationButton.configuration?.baseForegroundColor = .systemBlue
        changeDestinationButton.configuration?.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 0)
        changeDestinationButton.setContentHuggingPriority(.required, for: .horizontal)
        changeDestinationButton.addAction(UIAction { [weak self] _ in self?.beginChangingDestination() }, for: .touchUpInside)
        destinationReadyRow.addArrangedSubview(changeDestinationButton)

        destinationReadyRow.isHidden = true
        destinationStack.addArrangedSubview(destinationMyLocationRow)
        destinationStack.addArrangedSubview(makeHairline())
        destinationStack.addArrangedSubview(destinationInputRow)
        destinationChoices.axis = .vertical
        destinationChoices.isHidden = true
        destinationStack.addArrangedSubview(destinationChoices)
        searchField.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.clearDestinationChoices()
            self.coordinator.producer.cancelPlaceSearch()
        }, for: .editingChanged)
        destinationStack.addArrangedSubview(destinationReadyRow)
    }

    private func configureRecentsSection() {
        recentsSection.axis = .vertical
        recentsSection.spacing = 6
        let header = UIStackView()
        header.axis = .horizontal
        header.spacing = 8
        header.alignment = .center
        let title = UILabel()
        title.text = CWL("最近目的地")
        title.font = .preferredFont(forTextStyle: .subheadline)
        title.textColor = .secondaryLabel
        viewAllRecentsButton.configuration = .plain()
        viewAllRecentsButton.configuration?.title = CWL("查看全部")
        viewAllRecentsButton.configuration?.baseForegroundColor = .systemBlue
        viewAllRecentsButton.configuration?.contentInsets = NSDirectionalEdgeInsets(top: 2, leading: 4, bottom: 2, trailing: 0)
        viewAllRecentsButton.addAction(UIAction { [weak self] _ in self?.openAllRecents() }, for: .touchUpInside)
        header.addArrangedSubview(title)
        header.addArrangedSubview(makeSpacer())
        header.addArrangedSubview(viewAllRecentsButton)
        recentsList.axis = .vertical
        recentsList.spacing = 6
        recentsSection.addArrangedSubview(header)
        recentsSection.addArrangedSubview(recentsList)
        currentRecents = NiuRecentDestinationsStore.load()
        lastRecentsRevisionSeen = coordinator.producer.recentsRevision
        rebuildRecentsRows()
    }

    private func configureRouteSummaryViews() {
        routeSummaryContainer.axis = .vertical
        routeSummaryContainer.spacing = 8
        routeWarningLabel.font = .preferredFont(forTextStyle: .footnote)
        routeWarningLabel.textColor = .systemOrange
        routeWarningLabel.numberOfLines = 0
        routeWarningLabel.isHidden = true
        routeActionsRow.axis = .horizontal
        routeActionsRow.spacing = 8
        routeActionsRow.distribution = .fillEqually
        navigationButton.configuration = .borderedProminent()
        navigationButton.configuration?.title = CWL("开始导航")
        navigationButton.configuration?.image = UIImage(systemName: "location.north.fill")
        navigationButton.configuration?.imagePadding = 6
        navigationButton.configuration?.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        navigationButton.accessibilityLabel = CWL("开始导航")
        navigationButton.isHidden = true
        navigationButton.addAction(UIAction { [weak self] _ in self?.toggleNavigationFollowing() }, for: .touchUpInside)
        clearRouteButton.configuration = .bordered()
        clearRouteButton.configuration?.image = UIImage(systemName: "xmark.circle")
        clearRouteButton.configuration?.imagePadding = 6
        clearRouteButton.configuration?.title = CWL("清除路线")
        clearRouteButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.flushAmapKeyPersistence(applyToProducer: true)
            self.endSearchEditing()
            self.isEditingDestination = false
            self.coordinator.producer.clearDestination()
            self.statusLabel.text = self.coordinator.currentStatus
            self.refreshNavigationControls()
            self.refreshLiveMapSection()
        }, for: .touchUpInside)
        routeActionsRow.addArrangedSubview(navigationButton)
        routeActionsRow.addArrangedSubview(clearRouteButton)
        routeSummaryContainer.addArrangedSubview(routeWarningLabel)
        routeSummaryContainer.addArrangedSubview(routeActionsRow)
    }

    private func configureVoiceCard() {
        voiceCard.backgroundColor = .secondarySystemGroupedBackground
        voiceCard.layer.cornerRadius = 14
        voiceCard.clipsToBounds = true
        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = 10
        row.alignment = .center
        row.isLayoutMarginsRelativeArrangement = true
        row.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12)
        row.translatesAutoresizingMaskIntoConstraints = false
        voiceCard.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: voiceCard.topAnchor),
            row.leadingAnchor.constraint(equalTo: voiceCard.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: voiceCard.trailingAnchor),
            row.bottomAnchor.constraint(equalTo: voiceCard.bottomAnchor)
        ])
        row.addArrangedSubview(makeIconView("speaker.wave.2.fill", color: .secondaryLabel))
        let label = UILabel()
        label.text = CWL("语音播报")
        label.font = .preferredFont(forTextStyle: .body)
        label.textColor = .label
        row.addArrangedSubview(label)
        row.addArrangedSubview(makeSpacer())
        voiceSwitch.isOn = coordinator.producer.isVoiceGuidanceEnabled
        voiceSwitch.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.coordinator.producer.setVoiceGuidanceEnabled(self.voiceSwitch.isOn)
        }, for: .valueChanged)
        row.addArrangedSubview(voiceSwitch)
    }

    private func configureRouteOptionsRow() {
        routeOptionsScroll.showsHorizontalScrollIndicator = false
        routeOptionsScroll.alwaysBounceHorizontal = true
        routeOptionsScroll.clipsToBounds = false
        routeOptionsScroll.isHidden = true
        routeOptionsStack.axis = .horizontal
        routeOptionsStack.spacing = 10
        routeOptionsStack.alignment = .center
        routeOptionsStack.translatesAutoresizingMaskIntoConstraints = false
        routeOptionsScroll.addSubview(routeOptionsStack)
        NSLayoutConstraint.activate([
            routeOptionsStack.topAnchor.constraint(equalTo: routeOptionsScroll.contentLayoutGuide.topAnchor),
            routeOptionsStack.bottomAnchor.constraint(equalTo: routeOptionsScroll.contentLayoutGuide.bottomAnchor),
            routeOptionsStack.leadingAnchor.constraint(equalTo: routeOptionsScroll.contentLayoutGuide.leadingAnchor),
            routeOptionsStack.trailingAnchor.constraint(equalTo: routeOptionsScroll.contentLayoutGuide.trailingAnchor),
            routeOptionsStack.heightAnchor.constraint(equalTo: routeOptionsScroll.frameLayoutGuide.heightAnchor),
            routeOptionsScroll.heightAnchor.constraint(equalToConstant: 118)
        ])
    }

    private func configureRoutingSettingsCard() {
        routingSettingsCard.backgroundColor = .secondarySystemGroupedBackground
        routingSettingsCard.layer.cornerRadius = 14
        routingSettingsCard.clipsToBounds = true
        routingSettingsStack.axis = .vertical
        routingSettingsStack.spacing = 8
        routingSettingsStack.isLayoutMarginsRelativeArrangement = true
        routingSettingsStack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12)
        routingSettingsStack.translatesAutoresizingMaskIntoConstraints = false
        routingSettingsCard.addSubview(routingSettingsStack)
        NSLayoutConstraint.activate([
            routingSettingsStack.topAnchor.constraint(equalTo: routingSettingsCard.topAnchor),
            routingSettingsStack.leadingAnchor.constraint(equalTo: routingSettingsCard.leadingAnchor),
            routingSettingsStack.trailingAnchor.constraint(equalTo: routingSettingsCard.trailingAnchor),
            routingSettingsStack.bottomAnchor.constraint(equalTo: routingSettingsCard.bottomAnchor)
        ])
        let title = UILabel()
        title.text = CWL("路线服务")
        title.font = .preferredFont(forTextStyle: .subheadline)
        title.textColor = .secondaryLabel
        routingSettingsStack.addArrangedSubview(title)
        providerControl.selectedSegmentIndex = NiuRouteProvider.allCases.firstIndex(of: coordinator.producer.currentRouteProvider) ?? 0
        providerControl.addAction(UIAction { [weak self] _ in self?.syncRoutingSettingsFromUI() }, for: .valueChanged)
        routingSettingsStack.addArrangedSubview(providerControl)
        let displayOptions = addOptions(to: routingSettingsStack, title: CWL("地图显示与导航提示"), icon: "map")
        let mapModeLabel = UILabel()
        mapModeLabel.text = CWL("地图显示模式")
        mapModeLabel.font = .preferredFont(forTextStyle: .footnote)
        mapModeLabel.textColor = .secondaryLabel
        mapModeLabel.adjustsFontForContentSizeCategory = true
        displayOptions.addArrangedSubview(mapModeLabel)
        mapModeControl.selectedSegmentIndex = NiuMapAppearanceMode.allCases.firstIndex(of: coordinator.producer.currentMapAppearanceMode) ?? 0
        mapModeControl.accessibilityLabel = CWL("独立地图显示模式")
        mapModeControl.addAction(UIAction { [weak self] _ in self?.mapAppearanceChanged() }, for: .valueChanged)
        displayOptions.addArrangedSubview(mapModeControl)

        let speedTitle = UILabel()
        speedTitle.text = CWL("显示速度")
        speedTitle.font = .preferredFont(forTextStyle: .footnote)
        speedTitle.adjustsFontForContentSizeCategory = true
        mapSpeedSwitch.accessibilityLabel = speedTitle.text
        mapSpeedSwitch.isOn = coordinator.producer.showMapSpeed
        mapSpeedSwitch.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.coordinator.producer.setShowMapSpeed(self.mapSpeedSwitch.isOn)
        }, for: .valueChanged)
        let speedRow = UIStackView(arrangedSubviews: [speedTitle, mapSpeedSwitch])
        speedRow.alignment = .center
        speedRow.spacing = 8
        displayOptions.addArrangedSubview(speedRow)

        if isBLEOutput {
            let title = UILabel()
            title.text = CWL("对齐仪表白点并隐藏车辆箭头")
            title.font = .preferredFont(forTextStyle: .footnote)
            title.adjustsFontForContentSizeCategory = true
            title.numberOfLines = 0
            let toggle = UISwitch()
            toggle.accessibilityLabel = title.text
            toggle.accessibilityHint = CWL("仅在蓝牙地图导航投屏时生效")
            toggle.isOn = coordinator.producer.useBLEWhiteDot
            toggle.addAction(UIAction { [weak self, weak toggle] _ in
                guard let toggle else { return }
                self?.coordinator.producer.setUseBLEWhiteDot(toggle.isOn)
            }, for: .valueChanged)
            let row = UIStackView(arrangedSubviews: [title, toggle])
            row.alignment = .center
            row.spacing = 8
            displayOptions.addArrangedSubview(row)

            let navTitle = UILabel()
            navTitle.text = CWL("使用小牛导航提示")
            navTitle.font = .preferredFont(forTextStyle: .footnote)
            navTitle.adjustsFontForContentSizeCategory = true
            navTitle.numberOfLines = 0
            let navToggle = UISwitch()
            navToggle.accessibilityLabel = navTitle.text
            navToggle.accessibilityHint = CWL("仅在蓝牙地图导航投屏时生效")
            navToggle.isOn = coordinator.producer.useBLENiuNavigationPrompt
            navToggle.addAction(UIAction { [weak self, weak navToggle] _ in
                guard let navToggle else { return }
                self?.coordinator.producer.setUseBLENiuNavigationPrompt(navToggle.isOn)
            }, for: .valueChanged)
            let navRow = UIStackView(arrangedSubviews: [navTitle, navToggle])
            navRow.alignment = .center
            navRow.spacing = 8
            displayOptions.addArrangedSubview(navRow)
        }

        // 信息框透明度：仅影响独立地图预览/导航（OpenFreeMap 与高德）的信息框底色透明度，默认 34% 透明。
        mapInfoBoxTransparencyRow.axis = .horizontal
        mapInfoBoxTransparencyRow.spacing = 8
        mapInfoBoxTransparencyRow.alignment = .center
        let transparencyTitleLabel = UILabel()
        transparencyTitleLabel.text = CWL("信息框透明度")
        transparencyTitleLabel.font = .preferredFont(forTextStyle: .footnote)
        transparencyTitleLabel.textColor = .label
        transparencyTitleLabel.adjustsFontForContentSizeCategory = true
        transparencyTitleLabel.setContentHuggingPriority(.required, for: .horizontal)
        transparencyTitleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        let initialTransparency = coordinator.producer.currentMapInfoBoxTransparencyPercent
        let initialTransparencyText = "\(Int(initialTransparency.rounded()))%"
        mapInfoBoxTransparencySlider.minimumValue = 0
        mapInfoBoxTransparencySlider.maximumValue = 100
        mapInfoBoxTransparencySlider.value = Float(initialTransparency)
        mapInfoBoxTransparencySlider.isContinuous = true
        mapInfoBoxTransparencySlider.accessibilityLabel = CWL("信息框透明度百分比")
        mapInfoBoxTransparencySlider.accessibilityValue = initialTransparencyText
        mapInfoBoxTransparencySlider.setContentHuggingPriority(.defaultLow, for: .horizontal)
        mapInfoBoxTransparencySlider.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        mapInfoBoxTransparencySlider.addAction(UIAction { [weak self] _ in self?.mapInfoBoxTransparencyChanged() },
                                                for: .valueChanged)
        mapInfoBoxTransparencyValueLabel.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        mapInfoBoxTransparencyValueLabel.textColor = .label
        mapInfoBoxTransparencyValueLabel.textAlignment = .right
        mapInfoBoxTransparencyValueLabel.text = initialTransparencyText
        mapInfoBoxTransparencyValueLabel.accessibilityLabel = CWL("当前信息框透明度")
        mapInfoBoxTransparencyValueLabel.setContentHuggingPriority(.required, for: .horizontal)
        mapInfoBoxTransparencyValueLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        mapInfoBoxTransparencyValueLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 38).isActive = true
        mapInfoBoxTransparencyRow.addArrangedSubview(transparencyTitleLabel)
        mapInfoBoxTransparencyRow.addArrangedSubview(mapInfoBoxTransparencySlider)
        mapInfoBoxTransparencyRow.addArrangedSubview(mapInfoBoxTransparencyValueLabel)
        displayOptions.addArrangedSubview(mapInfoBoxTransparencyRow)
        let weatherOptions = addOptions(to: routingSettingsStack, title: CWL("地图天气与位置"), icon: "cloud.sun")

        // 可选 Open-Meteo 地图天气（独立于骑行仪表开关，默认开启，可关闭并记住；仅发送当前 WGS84 坐标）
        mapWeatherRow.axis = .horizontal
        mapWeatherRow.spacing = 8
        mapWeatherRow.alignment = .center
        let mapWeatherLabel = UILabel()
        mapWeatherLabel.text = CWL("地图天气")
        mapWeatherLabel.font = .preferredFont(forTextStyle: .footnote)
        mapWeatherLabel.textColor = .label
        mapWeatherLabel.numberOfLines = 0
        mapWeatherLabel.lineBreakMode = .byWordWrapping
        mapWeatherLabel.adjustsFontForContentSizeCategory = true
        mapWeatherLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        mapWeatherLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        mapWeatherLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        mapWeatherSwitch.isOn = coordinator.producer.isMapWeatherEnabled
        mapWeatherSwitch.accessibilityLabel = CWL("在独立地图显示 Open-Meteo 天气")
        mapWeatherSwitch.addAction(UIAction { [weak self] _ in self?.mapWeatherChanged() }, for: .valueChanged)
        mapWeatherSwitch.setContentHuggingPriority(.required, for: .horizontal)
        mapWeatherSwitch.setContentCompressionResistancePriority(.required, for: .horizontal)
        mapWeatherSwitch.setContentCompressionResistancePriority(.required, for: .vertical)
        mapWeatherRow.addArrangedSubview(mapWeatherLabel)
        mapWeatherRow.addArrangedSubview(mapWeatherSwitch)
        weatherOptions.addArrangedSubview(mapWeatherRow)
        let offsetTitle = UILabel()
        offsetTitle.text = CWL("天气左移")
        weatherOffsetRow.spacing = 12
        weatherOffsetRow.alignment = .center
        weatherOffsetSlider.accessibilityLabel = offsetTitle.text
        weatherOffsetSlider.maximumValue = Float(NiuIndependentSourceProducer.maxWeatherLeftPx)
        weatherOffsetSlider.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            let px = Int(self.weatherOffsetSlider.value.rounded())
            self.weatherOffsetValue.text = "\(px) px"
            self.coordinator.producer.setWeatherLeftPx(px)
        }, for: .valueChanged)
        weatherOffsetValue.font = .monospacedDigitSystemFont(ofSize: 15, weight: .medium)
        weatherOffsetValue.textAlignment = .right
        weatherOffsetValue.widthAnchor.constraint(equalToConstant: 62).isActive = true
        weatherOffsetSlider.setContentHuggingPriority(.defaultLow, for: .horizontal)
        weatherOffsetRow.addArrangedSubview(offsetTitle)
        weatherOffsetRow.addArrangedSubview(weatherOffsetSlider)
        weatherOffsetRow.addArrangedSubview(weatherOffsetValue)
        weatherOptions.addArrangedSubview(weatherOffsetRow)
        let verticalTitle = UILabel()
        verticalTitle.text = CWL("上下偏移")
        weatherVerticalRow.spacing = 12
        weatherVerticalRow.alignment = .center
        weatherVerticalSlider.accessibilityLabel = verticalTitle.text
        weatherVerticalSlider.minimumValue = -240
        weatherVerticalSlider.maximumValue = Float(NiuIndependentSourceProducer.maxWeatherLeftPx)
        weatherVerticalSlider.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            let px = Int(self.weatherVerticalSlider.value.rounded())
            self.weatherVerticalValue.text = "\(px) px"
            self.coordinator.producer.setWeatherDownPx(px)
        }, for: .valueChanged)
        weatherVerticalValue.font = .monospacedDigitSystemFont(ofSize: 15, weight: .medium)
        weatherVerticalValue.textAlignment = .right
        weatherVerticalValue.widthAnchor.constraint(equalToConstant: 62).isActive = true
        weatherVerticalSlider.setContentHuggingPriority(.defaultLow, for: .horizontal)
        weatherVerticalRow.addArrangedSubview(verticalTitle)
        weatherVerticalRow.addArrangedSubview(weatherVerticalSlider)
        weatherVerticalRow.addArrangedSubview(weatherVerticalValue)
        weatherOptions.addArrangedSubview(weatherVerticalRow)
        mapWeatherStatusLabel.font = .preferredFont(forTextStyle: .caption1)
        mapWeatherStatusLabel.textColor = .secondaryLabel
        mapWeatherStatusLabel.numberOfLines = 0
        mapWeatherStatusLabel.adjustsFontForContentSizeCategory = true
        mapWeatherStatusLabel.isHidden = true
        mapWeatherSwitch.accessibilityHint = coordinator.producer.mapWeatherStatusText
        weatherOptions.addArrangedSubview(mapWeatherStatusLabel)
        let cacheOptions = addOptions(to: routingSettingsStack, title: CWL("底图缓存"), icon: "externaldrive", color: .systemTeal)

        // 底图缓存与预加载：位于地图天气附近，默认开启并持久化；仅当前行程临时复用，不承诺离线地图。
        // OpenFreeMap 导航时先当前视野再前方 2 公里预取；高德保持既有增强预加载行为。
        mapCachePreloadRow.axis = .horizontal
        mapCachePreloadRow.spacing = 8
        mapCachePreloadRow.alignment = .center
        let mapCachePreloadTitleLabel = UILabel()
        mapCachePreloadTitleLabel.text = CWL("底图缓存与预加载")
        mapCachePreloadTitleLabel.font = .preferredFont(forTextStyle: .footnote)
        mapCachePreloadTitleLabel.textColor = .label
        mapCachePreloadTitleLabel.numberOfLines = 0
        mapCachePreloadTitleLabel.adjustsFontForContentSizeCategory = true
        mapCachePreloadTitleLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        mapCachePreloadTitleLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        mapCachePreloadSwitch.isOn = coordinator.producer.isBasemapCachePreloadEnabled
        mapCachePreloadSwitch.accessibilityLabel = CWL("底图缓存与预加载")
        mapCachePreloadSwitch.accessibilityHint = CWL("预取前方 2 公里底图，不保证离线；请求会披露大致区域。")
        mapCachePreloadSwitch.addAction(UIAction { [weak self] _ in self?.mapCachePreloadChanged() },
                                        for: .valueChanged)
        mapCachePreloadSwitch.setContentHuggingPriority(.required, for: .horizontal)
        mapCachePreloadSwitch.setContentCompressionResistancePriority(.required, for: .horizontal)
        mapCachePreloadSwitch.setContentCompressionResistancePriority(.required, for: .vertical)
        mapCachePreloadRow.addArrangedSubview(mapCachePreloadTitleLabel)
        mapCachePreloadRow.addArrangedSubview(mapCachePreloadSwitch)
        cacheOptions.addArrangedSubview(mapCachePreloadRow)
        mapCachePreloadNote.text = CWL("导航时沿路线预取前方 2 公里底图，不保证离线；请求会向 OpenFreeMap 披露大致区域。")
        mapCachePreloadNote.font = .preferredFont(forTextStyle: .caption1)
        mapCachePreloadNote.textColor = .secondaryLabel
        mapCachePreloadNote.numberOfLines = 2
        mapCachePreloadNote.adjustsFontForContentSizeCategory = true
        cacheOptions.addArrangedSubview(mapCachePreloadNote)
        cacheOptions.addArrangedSubview(makeDetailsButton { [weak self] in self?.showBasemapCacheDetails() })

        // 地图底图：按路线服务分别保存（OpenFreeMap / 高德地图），
        // 底图与路线服务可分别切换，切换时不重置当前路线与导航。
        streetBasemapStack.axis = .vertical
        streetBasemapStack.spacing = 4
        let streetBasemapTitleLabel = UILabel()
        streetBasemapTitleLabel.text = CWL("地图底图")
        streetBasemapTitleLabel.font = .preferredFont(forTextStyle: .subheadline)
        streetBasemapTitleLabel.textColor = .secondaryLabel
        streetBasemapTitleLabel.adjustsFontForContentSizeCategory = true
        streetBasemapStack.addArrangedSubview(streetBasemapTitleLabel)
        streetBasemapControl.selectedSegmentIndex = NiuStreetBasemap.allCases.firstIndex(of: coordinator.producer.currentStreetBasemap) ?? 0
        streetBasemapControl.accessibilityLabel = CWL("地图底图")
        streetBasemapControl.accessibilityHint = CWL("每种路线服务分别记住底图。切换不影响导航。")
        streetBasemapControl.setTitleTextAttributes([.font: UIFont.systemFont(ofSize: 12, weight: .medium)], for: .normal)
        streetBasemapControl.setTitleTextAttributes([.font: UIFont.systemFont(ofSize: 12, weight: .semibold)], for: .selected)
        streetBasemapControl.addAction(UIAction { [weak self] _ in self?.streetBasemapChanged() }, for: .valueChanged)
        streetBasemapStack.addArrangedSubview(streetBasemapControl)
        streetBasemapNote.text = CWL("每种路线服务分别记住底图。切换不影响导航。")
        streetBasemapNote.font = .preferredFont(forTextStyle: .caption1)
        streetBasemapNote.textColor = .secondaryLabel
        streetBasemapNote.numberOfLines = 0
        streetBasemapNote.adjustsFontForContentSizeCategory = true
        streetBasemapStack.addArrangedSubview(streetBasemapNote)
        streetBasemapStack.addArrangedSubview(makeDetailsButton { [weak self] in self?.showStreetBasemapDetails() })
        streetBasemapCopyrightButton.configuration = .plain()
        streetBasemapCopyrightButton.configuration?.title = CWL("底图版权与署名")
        streetBasemapCopyrightButton.configuration?.baseForegroundColor = .systemBlue
        streetBasemapCopyrightButton.configuration?.contentInsets = NSDirectionalEdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0)
        streetBasemapCopyrightButton.contentHorizontalAlignment = .leading
        streetBasemapCopyrightButton.titleLabel?.numberOfLines = 0
        streetBasemapCopyrightButton.titleLabel?.lineBreakMode = .byWordWrapping
        streetBasemapCopyrightButton.addAction(UIAction { [weak self] _ in self?.openOpenFreeMapCopyright() }, for: .touchUpInside)
        streetBasemapStack.addArrangedSubview(streetBasemapCopyrightButton)
        routingSettingsStack.insertArrangedSubview(streetBasemapStack, at: 2)

        amapSettingsStack.axis = .vertical
        amapSettingsStack.spacing = 8
        amapBasemapStatusLabel.font = .preferredFont(forTextStyle: .footnote)
        amapBasemapStatusLabel.textColor = .systemOrange
        amapBasemapStatusLabel.numberOfLines = 0
        amapBasemapStatusLabel.adjustsFontForContentSizeCategory = true
        amapBasemapStatusLabel.isHidden = true
        amapSettingsStack.addArrangedSubview(amapBasemapStatusLabel)
        amapKeyField.placeholder = CWL("高德 Web 服务 Key（保存在本机钥匙串，清空即删除）")
        amapKeyField.borderStyle = .roundedRect
        amapKeyField.isSecureTextEntry = true
        amapKeyField.autocapitalizationType = .none
        amapKeyField.autocorrectionType = .no
        amapKeyField.spellCheckingType = .no
        amapKeyField.clearButtonMode = .whileEditing
        amapKeyField.returnKeyType = .done
        amapKeyField.textContentType = .none
        amapKeyField.text = coordinator.producer.currentAmapKey
        amapKeyField.addAction(UIAction { [weak self] _ in
            self?.scheduleAmapKeyPersistence()
        }, for: .editingChanged)
        amapKeyField.addAction(UIAction { [weak self] _ in
            self?.flushAmapKeyPersistence(applyToProducer: true)
            self?.syncRoutingSettingsFromUI()
        }, for: .editingDidEnd)
        amapKeyField.addAction(UIAction { [weak self] _ in
            self?.flushAmapKeyPersistence(applyToProducer: true)
            self?.amapKeyField.resignFirstResponder()
            self?.syncRoutingSettingsFromUI()
        }, for: .editingDidEndOnExit)
        amapSettingsStack.addArrangedSubview(amapKeyField)
        amapVehicleLabel.text = CWL("高德出行方式")
        amapVehicleLabel.font = .preferredFont(forTextStyle: .footnote)
        amapVehicleLabel.textColor = .secondaryLabel
        amapSettingsStack.addArrangedSubview(amapVehicleLabel)
        amapVehicleControl.selectedSegmentIndex = NiuAmapVehicleMode.allCases.firstIndex(of: coordinator.producer.currentAmapVehicleMode) ?? 1
        amapVehicleControl.addAction(UIAction { [weak self] _ in self?.syncRoutingSettingsFromUI() }, for: .valueChanged)
        amapSettingsStack.addArrangedSubview(amapVehicleControl)
        motorPlateStack.axis = .vertical
        motorPlateStack.spacing = 4
        let plateLabel = UILabel()
        plateLabel.text = CWL("号牌")
        plateLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        let plateRow = UIStackView(arrangedSubviews: [plateLabel, motorPlateField])
        plateRow.spacing = 12
        plateRow.alignment = .center
        motorPlateField.placeholder = CWL("可选，本机加密保存")
        motorPlateField.accessibilityLabel = CWL("摩托车号牌")
        motorPlateField.textAlignment = .right
        motorPlateField.clearButtonMode = .always
        motorPlateField.autocapitalizationType = .allCharacters
        motorPlateField.autocorrectionType = .no
        motorPlateField.spellCheckingType = .no
        motorPlateField.inputAccessoryView = makeKeyboardToolbar()
        motorPlateField.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        motorPlateField.text = NiuAmapKeyStore.load(slot: NiuAmapKeyStore.plateAccount)
        motorPlateField.addAction(UIAction { [weak self] _ in self?.motorPlateEdited() }, for: .editingChanged)
        motorPlateField.addAction(UIAction { [weak self] _ in self?.persistMotorPlate() }, for: .editingDidEnd)
        motorPlateStack.addArrangedSubview(plateRow)
        motorPlateStorageStatus.font = .preferredFont(forTextStyle: .caption1)
        motorPlateStorageStatus.numberOfLines = 0
        motorPlateStorageStatus.textColor = .systemOrange
        motorPlateStorageStatus.isHidden = true
        motorPlateStack.addArrangedSubview(motorPlateStorageStatus)
        let plateConsentLabel = UILabel()
        plateConsentLabel.text = CWL("同意在摩托车算路和偏航重算时向高德发送号牌，用于限行判断。")
        plateConsentLabel.numberOfLines = 0
        plateConsentLabel.font = .preferredFont(forTextStyle: .footnote)
        plateConsentLabel.textColor = .secondaryLabel
        motorPlateConsentRow.spacing = 10
        motorPlateConsentRow.alignment = .center
        motorPlateConsentRow.addArrangedSubview(plateConsentLabel)
        motorPlateConsent.accessibilityLabel = plateConsentLabel.text
        motorPlateConsent.setContentCompressionResistancePriority(.required, for: .horizontal)
        motorPlateConsent.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.motorPlateField.resignFirstResponder()
            self.coordinator.producer.authorizeMotorPlate(self.motorPlateField.text, consent: self.motorPlateConsent.isOn)
            self.updateRoutingSettingsUI()
        }, for: .valueChanged)
        motorPlateConsentRow.addArrangedSubview(motorPlateConsent)
        motorPlateStack.addArrangedSubview(motorPlateConsentRow)
        amapSettingsStack.addArrangedSubview(motorPlateStack)
        amapConsentRow.axis = .horizontal
        amapConsentRow.spacing = 8
        amapConsentRow.alignment = .center
        let consentLabel = UILabel()
        consentLabel.text = CWL("同意将搜索词、当前位置（含底图中心）和目的地发送至高德，用于搜索、路线规划、偏航重算与底图加载")
        consentLabel.font = .preferredFont(forTextStyle: .footnote)
        consentLabel.textColor = .label
        consentLabel.numberOfLines = 0
        consentLabel.lineBreakMode = .byWordWrapping
        consentLabel.adjustsFontForContentSizeCategory = true
        consentLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        consentLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        consentLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        amapConsentSwitch.isOn = coordinator.producer.isAmapConsentEnabled
        amapConsentSwitch.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.applyAmapConsent(self.amapConsentSwitch.isOn)
        }, for: .valueChanged)
        amapConsentSwitch.setContentHuggingPriority(.required, for: .horizontal)
        amapConsentSwitch.setContentCompressionResistancePriority(.required, for: .horizontal)
        amapConsentSwitch.setContentCompressionResistancePriority(.required, for: .vertical)
        amapConsentRow.addArrangedSubview(consentLabel)
        amapConsentRow.addArrangedSubview(amapConsentSwitch)
        amapSettingsStack.addArrangedSubview(amapConsentRow)
        amapHowToButton.configuration = .plain()
        amapHowToButton.configuration?.title = CWL("如何获取高德 Web 服务 Key")
        amapHowToButton.configuration?.baseForegroundColor = .systemBlue
        amapHowToButton.configuration?.contentInsets = NSDirectionalEdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0)
        amapHowToButton.contentHorizontalAlignment = .leading
        amapHowToButton.addAction(UIAction { [weak self] _ in self?.showAmapHelp() }, for: .touchUpInside)
        amapSettingsStack.addArrangedSubview(amapHowToButton)
        let note = UILabel()
        note.text = CWL("使用高德路线或底图需填写 Key 并授权。Key 仅存本机，清空即可删除。发送号牌需单独授权。")
        note.font = .preferredFont(forTextStyle: .caption1)
        note.textColor = .secondaryLabel
        note.numberOfLines = 4
        amapSettingsStack.addArrangedSubview(note)
        amapSettingsStack.isHidden = coordinator.producer.currentRouteProvider != .amap && coordinator.producer.currentStreetBasemap != .amap
        routingSettingsStack.insertArrangedSubview(amapSettingsStack, at: 3)
        updateRoutingSettingsUI()
    }

    private func scheduleAmapKeyPersistence() {
        keyPersistenceWorkItem?.cancel()
        let text = amapKeyField.text ?? ""
        pendingKeyPersistenceText = text
        // Clearing the field should apply promptly without waiting for end editing.
        if NiuAmapKeyStore.normalized(text).isEmpty {
            coordinator.producer.setAmapKey("")
        }
        let work = DispatchWorkItem { [weak self] in
            self?.persistAmapKeyValue(applyToProducer: false, showFailure: true)
        }
        keyPersistenceWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func flushAmapKeyPersistence(applyToProducer: Bool) {
        keyPersistenceWorkItem?.cancel()
        keyPersistenceWorkItem = nil
        guard pendingKeyPersistenceText != nil else { return }
        persistAmapKeyValue(applyToProducer: applyToProducer, showFailure: true)
    }

    private func persistAmapKeyValue(applyToProducer: Bool, showFailure: Bool) {
        let raw = NiuAmapKeyStore.normalized(amapKeyField.text ?? pendingKeyPersistenceText ?? "")
        pendingKeyPersistenceText = nil
        if applyToProducer {
            coordinator.producer.setAmapKey(raw)
        }
        let saved = NiuAmapKeyStore.save(raw)
        if !saved, showFailure {
            statusLabel.text = CWL("无法保存高德 Web 服务 Key 到本机钥匙串，请稍后重试。")
        }
    }

    private func mapWeatherChanged() {
        let enabled = mapWeatherSwitch.isOn
        coordinator.producer.setMapWeatherEnabled(enabled)
        statusLabel.text = coordinator.currentStatus
        updateRoutingSettingsUI()
        refreshLiveMapSection()
    }

    private func mapCachePreloadChanged() {
        let enabled = mapCachePreloadSwitch.isOn
        coordinator.producer.setBasemapCachePreloadEnabled(enabled)
        statusLabel.text = coordinator.currentStatus
        updateRoutingSettingsUI()
        refreshLiveMapSection()
    }

    private func streetBasemapChanged() {
        let basemaps = NiuStreetBasemap.allCases
        guard basemaps.indices.contains(streetBasemapControl.selectedSegmentIndex) else { return }
        coordinator.producer.setStreetBasemap(basemaps[streetBasemapControl.selectedSegmentIndex])
        statusLabel.text = coordinator.currentStatus
        updateRoutingSettingsUI()
        refreshLiveMapSection()
        promptForAmapIfNeeded()
    }

    private func openOpenFreeMapCopyright() {
        let alert = UIAlertController(
            title: CWL("底图版权与署名"),
            message: CWL("OpenFreeMap © OpenMapTiles © OpenStreetMap contributors"),
            preferredStyle: .alert)
        let links: [(String, String)] = [
            (CWL("OpenFreeMap"), "https://openfreemap.org/"),
            ("OpenMapTiles", "https://openmaptiles.org/"),
            (CWL("OpenStreetMap 版权"), "https://www.openstreetmap.org/copyright")
        ]
        for (title, rawURL) in links {
            alert.addAction(UIAlertAction(title: title, style: .default) { _ in
                guard let url = URL(string: rawURL) else { return }
                UIApplication.shared.open(url, options: [:], completionHandler: nil)
            })
        }
        alert.addAction(UIAlertAction(title: CWL("关闭"), style: .cancel))
        present(alert, animated: true)
    }

    private func mapAppearanceChanged() {
        let modes = NiuMapAppearanceMode.allCases
        guard modes.indices.contains(mapModeControl.selectedSegmentIndex) else { return }
        coordinator.producer.setMapAppearanceMode(modes[mapModeControl.selectedSegmentIndex])
        updateRoutingSettingsUI()
        refreshLiveMapSection()
    }

    private func mapInfoBoxTransparencyChanged() {
        let percent = Double(Int(mapInfoBoxTransparencySlider.value.rounded()))
        if abs(mapInfoBoxTransparencySlider.value - Float(percent)) > 0.001 {
            mapInfoBoxTransparencySlider.setValue(Float(percent), animated: false)
        }
        let text = "\(Int(percent))%"
        if mapInfoBoxTransparencyValueLabel.text != text {
            mapInfoBoxTransparencyValueLabel.text = text
        }
        mapInfoBoxTransparencySlider.accessibilityValue = text
        coordinator.producer.setMapInfoBoxTransparencyPercent(percent)
        lastMapInfoBoxTransparency = coordinator.producer.currentMapInfoBoxTransparencyPercent
    }

    private func configureReplanCard() {
        replanCard.backgroundColor = .secondarySystemGroupedBackground
        replanCard.layer.cornerRadius = 14
        replanCard.clipsToBounds = true
        let content = UIStackView()
        content.axis = .vertical
        content.spacing = 6
        content.isLayoutMarginsRelativeArrangement = true
        content.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12)
        content.translatesAutoresizingMaskIntoConstraints = false
        replanCard.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: replanCard.topAnchor),
            content.leadingAnchor.constraint(equalTo: replanCard.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: replanCard.trailingAnchor),
            content.bottomAnchor.constraint(equalTo: replanCard.bottomAnchor)
        ])
        let title = UILabel()
        title.text = CWL("偏航自动重算")
        title.font = .preferredFont(forTextStyle: .subheadline)
        title.textColor = .label
        content.addArrangedSubview(title)
        let note = UILabel()
        note.text = CWL("导航中连续 5 秒偏离所选路线后自动重算。30 秒冷却，失败保留原路线。定位精度需 ≤25m，15m 挡位需 ≤15m。")
        note.font = .preferredFont(forTextStyle: .caption1)
        note.textColor = .secondaryLabel
        note.numberOfLines = 0
        content.addArrangedSubview(note)
        replanControl.selectedSegmentIndex = NiuOffRouteReplanThreshold.allCases.firstIndex(of: coordinator.producer.currentOffRouteReplanThreshold)
            ?? NiuOffRouteReplanThreshold.allCases.firstIndex(of: NiuOffRouteReplanThreshold.defaultThreshold) ?? 0
        replanControl.addAction(UIAction { [weak self] _ in self?.syncReplanFromUI() }, for: .valueChanged)
        content.addArrangedSubview(replanControl)
    }

    private func motorPlateEdited() {
        motorPlateConsent.isOn = false
        coordinator.producer.authorizeMotorPlate(nil, consent: false)
        motorPlateConsentRow.isHidden = (motorPlateField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if motorPlateField.markedTextRange == nil { persistMotorPlate() }
    }

    private func persistMotorPlate() {
        let value = (motorPlateField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let ok = value.count <= 32 && NiuAmapKeyStore.save(value, slot: NiuAmapKeyStore.plateAccount)
        motorPlateStorageStatus.text = value.count > 32 ? CWL("号牌过长，请检查。") : CWL("无法更新钥匙串中的号牌，请重试。")
        motorPlateStorageStatus.isHidden = ok
    }

    private func applyAmapConsent(_ enabled: Bool) {
        coordinator.producer.setMapConsent(enabled)
        updateRoutingSettingsUI()
        statusLabel.text = coordinator.currentStatus
        refreshNavigationControls()
        refreshLiveMapSection()
    }

    private func promptForAmapIfNeeded() {
        guard isDetailVisibleForPreview, !isBeingDismissed, presentedViewController == nil,
              navigationController?.topViewController === self,
              (coordinator.producer.currentRouteProvider == .amap ||
                coordinator.producer.currentStreetBasemap == .amap),
              NiuRouteProviderSettings.shouldPromptForAmap(mode: selectedMode) else { return }
        let alert = UIAlertController(title: CWL("允许向高德地图发送位置和搜索信息吗？"),
            message: CWL("使用高德地图路线或高德底图时，CarWithin 会将搜索词、当前位置（含底图中心）和目的地发送给高德，用于搜索、路线规划、偏航重算和加载底图。不使用高德路线或高德底图时不会请求高德服务。你可以随时在高德地图设置中关闭授权。"),
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: CWL("暂不"), style: .cancel) { [weak self] _ in
            self?.applyAmapConsent(false)
        })
        alert.addAction(UIAlertAction(title: CWL("同意"), style: .default) { [weak self] _ in
            self?.applyAmapConsent(true)
        })
        present(alert, animated: true)
    }

    private func syncRoutingSettingsFromUI() {
        keyPersistenceWorkItem?.cancel()
        keyPersistenceWorkItem = nil
        pendingKeyPersistenceText = nil
        let rawKey = NiuAmapKeyStore.normalized(amapKeyField.text ?? "")
        coordinator.producer.setAmapKey(rawKey)
        if !NiuAmapKeyStore.save(rawKey) {
            statusLabel.text = CWL("无法保存高德 Web 服务 Key 到本机钥匙串，请稍后重试。")
        }
        let providers = NiuRouteProvider.allCases
        let provider = providers.indices.contains(providerControl.selectedSegmentIndex)
            ? providers[providerControl.selectedSegmentIndex] : .apple
        let vehicles = NiuAmapVehicleMode.allCases
        let vehicle = vehicles.indices.contains(amapVehicleControl.selectedSegmentIndex)
            ? vehicles[amapVehicleControl.selectedSegmentIndex] : .electrobike
        coordinator.producer.configureRouteProvider(provider, vehicle: vehicle,
                                                    amapKey: rawKey,
                                                    consent: amapConsentSwitch.isOn)
        updateRoutingSettingsUI()
        statusLabel.text = coordinator.currentStatus
        refreshNavigationControls()
        refreshLiveMapSection()
        if provider == .amap { promptForAmapIfNeeded() }
    }

    private func updateRoutingSettingsUI() {
        let producer = coordinator.producer
        let provider = producer.currentRouteProvider
        let basemap = producer.currentStreetBasemap
        if let index = NiuRouteProvider.allCases.firstIndex(of: provider),
           providerControl.selectedSegmentIndex != index {
            providerControl.selectedSegmentIndex = index
        }
        if let index = NiuStreetBasemap.allCases.firstIndex(of: basemap),
           streetBasemapControl.selectedSegmentIndex != index {
            streetBasemapControl.selectedSegmentIndex = index
        }
        streetBasemapControl.accessibilityValue = streetBasemapTitle(basemap)
        streetBasemapCopyrightButton.isHidden = basemap != .openFreeMap
        streetBasemapStack.isHidden = false
        if let index = NiuAmapVehicleMode.allCases.firstIndex(of: producer.currentAmapVehicleMode),
           amapVehicleControl.selectedSegmentIndex != index {
            amapVehicleControl.selectedSegmentIndex = index
        }
        if amapConsentSwitch.isOn != producer.isAmapConsentEnabled {
            amapConsentSwitch.setOn(producer.isAmapConsentEnabled, animated: false)
        }
        if let mapIndex = NiuMapAppearanceMode.allCases.firstIndex(of: producer.currentMapAppearanceMode),
           mapModeControl.selectedSegmentIndex != mapIndex {
            mapModeControl.selectedSegmentIndex = mapIndex
        }
        if mapWeatherSwitch.isOn != producer.isMapWeatherEnabled {
            mapWeatherSwitch.setOn(producer.isMapWeatherEnabled, animated: false)
        }
        optionSummaries["map"]?.text = producer.currentMapAppearanceMode.title
        optionSummaries["cloud.sun"]?.text = producer.isMapWeatherEnabled ? CWL("开") : CWL("关")
        optionSummaries["externaldrive"]?.text = producer.isBasemapCachePreloadEnabled ? CWL("开") : CWL("关")
        let openFreeMapSelected = basemap == .openFreeMap
        if mapCachePreloadSwitch.isOn != producer.isBasemapCachePreloadEnabled {
            mapCachePreloadSwitch.setOn(producer.isBasemapCachePreloadEnabled, animated: false)
        }
        mapCachePreloadSwitch.isEnabled = true
        mapCachePreloadRow.alpha = 1
        mapCachePreloadNote.alpha = 1
        let cacheNote: String
        let cacheHint: String
        if openFreeMapSelected {
            cacheNote = CWL("导航时沿路线预取前方 2 公里底图，不保证离线；请求会向 OpenFreeMap 披露大致区域。")
            cacheHint = CWL("预取前方 2 公里底图，不保证离线；请求会披露大致区域。")
        } else {
            cacheNote = CWL("仅当前行程内临时复用并预取已加载的高德底图；超出范围保留路线示意，不保存离线地图。")
            cacheHint = CWL("仅当前行程临时复用并预取高德底图，不提供离线地图。")
        }
        if mapCachePreloadNote.text != cacheNote { mapCachePreloadNote.text = cacheNote }
        mapCachePreloadSwitch.accessibilityHint = cacheHint
        mapCachePreloadSwitch.accessibilityValue = producer.isBasemapCachePreloadEnabled ? CWL("已开启") : CWL("已关闭")
        weatherOffsetRow.isHidden = !producer.isMapWeatherEnabled
        if !weatherOffsetSlider.isTracking {
            weatherOffsetSlider.value = Float(producer.weatherLeftPx)
            weatherOffsetValue.text = "\(producer.weatherLeftPx) px"
        }
        weatherVerticalRow.isHidden = !producer.isMapWeatherEnabled
        if !weatherVerticalSlider.isTracking {
            weatherVerticalSlider.value = Float(producer.weatherDownPx)
            weatherVerticalValue.text = "\(producer.weatherDownPx) px"
        }
        mapSpeedSwitch.isOn = producer.showMapSpeed
        let transparencyPercent = producer.currentMapInfoBoxTransparencyPercent
        if abs(mapInfoBoxTransparencySlider.value - Float(transparencyPercent)) > 0.01 {
            mapInfoBoxTransparencySlider.setValue(Float(transparencyPercent), animated: false)
        }
        let transparencyText = "\(Int(transparencyPercent.rounded()))%"
        if mapInfoBoxTransparencyValueLabel.text != transparencyText {
            mapInfoBoxTransparencyValueLabel.text = transparencyText
        }
        mapInfoBoxTransparencySlider.accessibilityValue = transparencyText
        if let index = NiuOffRouteReplanThreshold.allCases.firstIndex(of: producer.currentOffRouteReplanThreshold),
           replanControl.selectedSegmentIndex != index {
            replanControl.selectedSegmentIndex = index
        }
        let routeControlsHidden = provider != .amap
        let amapRequired = provider == .amap || basemap == .amap
        motorPlateStack.isHidden = routeControlsHidden || producer.currentAmapVehicleMode != .motor
        let plate = (motorPlateField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        motorPlateConsentRow.isHidden = plate.isEmpty || plate.count > 32
        motorPlateConsent.isEnabled = producer.isAmapConsentEnabled
        motorPlateConsent.isOn = producer.hasAuthorizedMotorPlate
        if amapVehicleLabel.isHidden != routeControlsHidden {
            amapVehicleLabel.isHidden = routeControlsHidden
        }
        if amapVehicleControl.isHidden != routeControlsHidden {
            amapVehicleControl.isHidden = routeControlsHidden
        }
        if amapConsentRow.isHidden == amapRequired {
            amapConsentRow.isHidden = !amapRequired
        }
        let amapKeyMissing = producer.currentAmapKey.isEmpty
        let amapConsentMissing = !producer.isAmapConsentEnabled
        if amapRequired, amapKeyMissing || amapConsentMissing {
            let scope: String
            if basemap == .amap, provider != .amap {
                scope = CWL("当前选择高德底图")
            } else if provider == .amap, basemap != .amap {
                scope = CWL("当前选择高德路线服务")
            } else {
                scope = CWL("当前选择高德底图与高德路线服务")
            }
            let missing: String
            if amapKeyMissing && amapConsentMissing {
                missing = CWL("尚未填写高德 Web 服务 Key 且未勾选授权")
            } else if amapKeyMissing {
                missing = CWL("尚未填写高德 Web 服务 Key")
            } else {
                missing = CWL("尚未勾选高德地图授权")
            }
            let text = CWL("{1}：{2}。不会请求高德服务，仅保留路线示意；请在本卡片填写并保存 Key、勾选上方授权后加载。", [String(describing: (scope)), String(describing: (missing))])
            amapBasemapStatusLabel.text = text
            amapBasemapStatusLabel.isHidden = false
            amapBasemapStatusLabel.accessibilityLabel = text
        } else {
            amapBasemapStatusLabel.text = nil
            amapBasemapStatusLabel.isHidden = true
        }
        // Map weather is independent of the selected route provider.
        if mapWeatherRow.isHidden { mapWeatherRow.isHidden = false }
        let weatherStatus = producer.mapWeatherStatusText
        mapWeatherStatusLabel.isHidden = !producer.isMapWeatherError
        mapWeatherSwitch.accessibilityHint = weatherStatus
        if mapWeatherStatusLabel.text != weatherStatus { mapWeatherStatusLabel.text = weatherStatus }
        if amapSettingsStack.isHidden != !amapRequired {
            amapSettingsStack.isHidden = !amapRequired
        }
        lastRoutingProvider = producer.currentRouteProvider
        lastAmapVehicle = producer.currentAmapVehicleMode
        lastAmapConsent = producer.isAmapConsentEnabled
        lastMapWeather = producer.isMapWeatherEnabled
        lastBasemapCachePreload = producer.isBasemapCachePreloadEnabled
        lastStreetBasemap = producer.currentStreetBasemap
        lastMapAppearanceMode = producer.currentMapAppearanceMode
        lastMapInfoBoxTransparency = producer.currentMapInfoBoxTransparencyPercent
        lastReplanThreshold = producer.currentOffRouteReplanThreshold
    }

    private func streetBasemapTitle(_ basemap: NiuStreetBasemap) -> String {
        switch basemap {
        case .openFreeMap: return CWL("OpenFreeMap")
        case .amap: return CWL("高德地图")
        }
    }

    private func syncReplanFromUI() {
        let thresholds = NiuOffRouteReplanThreshold.allCases
        guard thresholds.indices.contains(replanControl.selectedSegmentIndex) else { return }
        coordinator.producer.setOffRouteReplanThreshold(thresholds[replanControl.selectedSegmentIndex])
        statusLabel.text = coordinator.currentStatus
        refreshLiveMapSection()
    }

    private func makeDetailsButton(_ action: @escaping () -> Void) -> UIButton {
        let button = UIButton(type: .system)
        button.configuration = .plain()
        button.configuration?.title = CWL("详细说明")
        button.configuration?.baseForegroundColor = .systemBlue
        button.configuration?.contentInsets = NSDirectionalEdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0)
        button.contentHorizontalAlignment = .leading
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return button
    }

    private func showBasemapCacheDetails() {
        let details: String
        switch coordinator.producer.currentStreetBasemap {
        case .openFreeMap:
            details = CWL("开启后导航时先显示当前画面，再沿路线预取前方 2 公里内可能用到的底图；关闭后仍正常加载当前画面，只停止预取。请求会向 OpenFreeMap 披露大致区域，不保证离线可用。")
        case .amap:
            details = CWL("仅在当前行程内临时复用已加载的高德底图并提前预取；超出覆盖范围时保留路线示意，不保存离线地图。")
        }
        SettingsDetailsPresenter.present(from: self, text: details)
    }

    private func showStreetBasemapDetails() {
        SettingsDetailsPresenter.present(from: self, text: CWL("每种路线服务分别记住底图。Apple 地图默认使用 OpenFreeMap，无需 Key。高德底图需要 Key 和授权。切换底图不会重置当前路线。"))
    }

    private func showAmapHelp() {
        let bundleID = Bundle.main.bundleIdentifier ?? CWL("未知")
        let detailedMessage = CWL("""
        1. 打开高德开放平台控制台：https://console.amap.com/dev/key/app
        2. 创建应用并添加 Key，服务平台选择「Web 服务」（不要选 Web 端 JS 或 SDK）。
        3. 当前 Web 服务 Key 不要求绑定 Bundle ID；当前 Bundle ID：{1}（仅供 SDK 类型信息参考，可复制）。
        4. 将 Key 粘贴到本页输入框。Key 自动保存在本机钥匙串（仅本设备、不同步、不写日志），清空输入框即可删除。
        5. 搜索会发送关键词与当前位置，路线规划与偏航重算会发送起点和终点，底图加载会发送底图中心；高德路线需先勾选同意。
        6. 地图底图按路线服务分别保存：Apple 地图默认 OpenFreeMap（无需 Key），高德地图默认高德底图（需本页 Key 与授权）；可分别切换，只选高德底图不会请求高德路线搜索；Apple 路线不受高德 Key、授权或底图切换影响。OpenFreeMap 开启缓存与预加载时会先显示当前画面，再沿路线预取前方 2 公里内底图，请求会披露大致区域。摩托车可选填号牌，单独授权后仅用于高德算路和偏航重算。
        """, [bundleID])
        let alert = UIAlertController(
            title: CWL("如何获取高德 Web 服务 Key"),
            message: CWL("在高德开放平台创建「Web 服务」Key 并粘贴。Key 仅存本机钥匙串，清空即删除；使用需授权。"),
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: CWL("复制 Bundle ID"), style: .default) { _ in
            UIPasteboard.general.string = bundleID
        })
        alert.addAction(UIAlertAction(title: CWL("详细说明"), style: .default) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                SettingsDetailsPresenter.present(from: self, text: detailedMessage)
            }
        })
        alert.addAction(UIAlertAction(title: CWL("知道了"), style: .cancel))
        present(alert, animated: true)
    }

    private func rebuildRouteOptionCards(_ cards: [NiuRouteOptionCard]) {
        routeOptionsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for card in cards {
            routeOptionsStack.addArrangedSubview(makeRouteOptionCard(card))
        }
    }

    private func makeRouteOptionCard(_ card: NiuRouteOptionCard) -> UIControl {
        let control = UIControl()
        control.translatesAutoresizingMaskIntoConstraints = false
        control.layer.cornerRadius = 14
        control.layer.borderWidth = card.isSelected ? 2 : 1
        control.layer.borderColor = (card.isSelected ? UIColor.systemBlue : UIColor.separator).cgColor
        control.backgroundColor = card.isSelected
            ? UIColor.systemBlue.withAlphaComponent(0.12)
            : UIColor.secondarySystemGroupedBackground
        control.widthAnchor.constraint(equalToConstant: 190).isActive = true
        control.heightAnchor.constraint(equalToConstant: 112).isActive = true
        control.addAction(UIAction { [weak self] _ in self?.selectRouteOptionFromCard(card.index) }, for: .touchUpInside)
        let titleLabel = UILabel()
        titleLabel.text = card.title
        titleLabel.font = .preferredFont(forTextStyle: .subheadline)
        titleLabel.textColor = .label
        let badgeLabel = UILabel()
        badgeLabel.text = card.badgeText
        badgeLabel.font = .preferredFont(forTextStyle: .caption1)
        badgeLabel.textColor = .systemBlue
        badgeLabel.isHidden = card.badgeText == nil
        let header = UIStackView(arrangedSubviews: [titleLabel, makeSpacer(), badgeLabel])
        header.axis = .horizontal
        header.spacing = 6
        header.alignment = .center
        let timeLabel = UILabel()
        timeLabel.text = card.durationText
        timeLabel.font = .monospacedDigitSystemFont(ofSize: 20, weight: .bold)
        timeLabel.textColor = .label
        let detailLabel = UILabel()
        detailLabel.text = "\(card.distanceText) · \(card.arrivalText)"
        detailLabel.font = .preferredFont(forTextStyle: .caption1)
        detailLabel.textColor = .secondaryLabel
        detailLabel.lineBreakMode = .byTruncatingTail
        let viaLabel = UILabel()
        viaLabel.text = card.viaText
        viaLabel.font = .preferredFont(forTextStyle: .caption1)
        viaLabel.textColor = .label
        viaLabel.lineBreakMode = .byTruncatingTail
        let stack = UIStackView(arrangedSubviews: [header, timeLabel, detailLabel, viaLabel])
        stack.axis = .vertical
        stack.spacing = 2
        stack.alignment = .fill
        if let notes = card.notes, !notes.isEmpty {
            let notesLabel = UILabel()
            notesLabel.text = notes
            notesLabel.font = .preferredFont(forTextStyle: .caption2)
            notesLabel.textColor = .systemOrange
            notesLabel.lineBreakMode = .byTruncatingTail
            stack.addArrangedSubview(notesLabel)
        }
        stack.isUserInteractionEnabled = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        control.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: control.topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: control.bottomAnchor, constant: -8),
            stack.leadingAnchor.constraint(equalTo: control.leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: control.trailingAnchor, constant: -10)
        ])
        return control
    }

    private func selectRouteOptionFromCard(_ index: Int) {
        guard selectedMode == .liveMap, coordinator.isRunningIndependent, coordinator.activeMode == .liveMap,
              !coordinator.producer.isNavigationFollowing else { return }
        flushAmapKeyPersistence(applyToProducer: true)
        endSearchEditing()
        coordinator.producer.selectRouteOption(index)
        statusLabel.text = coordinator.currentStatus
        refreshNavigationControls()
        refreshLiveMapSection()
    }

    private func configureRouteInfoButton() {
        routeInfoButton.configuration = .plain()
        routeInfoButton.configuration?.title = CWL("骑行路线说明")
        routeInfoButton.configuration?.image = UIImage(systemName: "info.circle")
        routeInfoButton.configuration?.imagePadding = 4
        routeInfoButton.configuration?.baseForegroundColor = .secondaryLabel
        routeInfoButton.configuration?.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 4)
        routeInfoButton.contentHorizontalAlignment = .leading
        routeInfoButton.addAction(UIAction { [weak self] _ in self?.showRouteInfo() }, for: .touchUpInside)
    }

    private func rebuildRecentsRows() {
        recentsList.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for recent in currentRecents.prefix(3) {
            recentsList.addArrangedSubview(makeRecentRow(for: recent))
        }
        viewAllRecentsButton.isHidden = currentRecents.isEmpty
    }

    private func makeRecentRow(for recent: NiuRecentDestination) -> UIControl {
        let control = UIControl()
        control.backgroundColor = .secondarySystemGroupedBackground
        control.layer.cornerRadius = 12
        control.clipsToBounds = true
        control.addAction(UIAction { [weak self] _ in self?.selectRecentDestination(recent) }, for: .touchUpInside)
        let clock = makeIconView("clock.arrow.circlepath", color: .secondaryLabel, pointSize: 14)
        let nameLabel = UILabel()
        nameLabel.text = recent.name
        nameLabel.font = .preferredFont(forTextStyle: .subheadline)
        nameLabel.textColor = .label
        nameLabel.lineBreakMode = .byTruncatingTail
        var labels: [UIView] = [nameLabel]
        if let area = recent.area, !area.isEmpty {
            let areaLabel = UILabel()
            areaLabel.text = area
            areaLabel.font = .preferredFont(forTextStyle: .caption1)
            areaLabel.textColor = .secondaryLabel
            areaLabel.lineBreakMode = .byTruncatingTail
            labels.append(areaLabel)
        }
        let textStack = UIStackView(arrangedSubviews: labels)
        textStack.axis = .vertical
        textStack.spacing = 1
        textStack.alignment = .leading
        let trailing = makeIconView("location", color: .tertiaryLabel, pointSize: 13)
        let row = UIStackView(arrangedSubviews: [clock, textStack, makeSpacer(), trailing])
        row.axis = .horizontal
        row.spacing = 10
        row.alignment = .center
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        control.addSubview(row)
        NSLayoutConstraint.activate([
            row.centerYAnchor.constraint(equalTo: control.centerYAnchor),
            row.leadingAnchor.constraint(equalTo: control.leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: control.trailingAnchor, constant: -12),
            control.heightAnchor.constraint(equalToConstant: 52)
        ])
        return control
    }

    private func selectRecentDestination(_ recent: NiuRecentDestination) {
        flushAmapKeyPersistence(applyToProducer: true)
        endSearchEditing()
        isEditingDestination = false
        coordinator.producer.planRecentDestination(recent)
        statusLabel.text = coordinator.currentStatus
        refreshNavigationControls()
        refreshLiveMapSection()
    }

    private func beginChangingDestination() {
        flushAmapKeyPersistence(applyToProducer: true)
        endSearchEditing()
        isEditingDestination = true
        searchField.text = ""
        refreshLiveMapSection()
        searchField.becomeFirstResponder()
        beginSearchEditing()
    }

    private func openAllRecents() {
        endSearchEditing()
        let recentsController = NiuRecentDestinationsViewController(recents: currentRecents)
        recentsController.onSelect = { [weak self] recent in
            self?.selectRecentDestination(recent)
        }
        recentsController.onChange = { [weak self] updated in
            guard let self else { return }
            self.currentRecents = updated
            self.rebuildRecentsRows()
            self.refreshLiveMapSection()
        }
        let navigation = UINavigationController(rootViewController: recentsController)
        present(navigation, animated: true)
    }

    private func showRouteInfo() {
        let basemapNote: String
        let visibleBasemap: String
        switch coordinator.producer.currentStreetBasemap {
        case .openFreeMap:
            basemapNote = CWL("当前底图为 OpenFreeMap 矢量瓦片（© OpenFreeMap © OpenMapTiles © OpenStreetMap contributors）；按当前视野联网获取。导航时开启「底图缓存与预加载」会先显示当前画面，再沿路线预取前方 2 公里内底图（请求会披露大致区域，不保证离线可用）；底图失败时保留路线、定位、导航与语音示意。")
            visibleBasemap = CWL("底图：OpenFreeMap 矢量瓦片（© OpenFreeMap © OpenMapTiles © OpenStreetMap contributors），按当前视野联网获取；失败时保留路线与导航示意。")
        case .amap:
            basemapNote = CWL("当前底图为高德静态底图，需要高德 Web 服务 Key 与授权；Key 仅保存在本机钥匙串，清空或撤销授权时会取消高德请求并清除高德底图缓存；无 Key 或授权时保留路线示意且不请求高德服务。")
            visibleBasemap = CWL("底图：高德静态底图，需 Key 与授权；Key 存本机钥匙串，撤销清缓存，无 Key 保留路线示意。")
        }
        let detailedMessage = CWL("地图底图按路线服务分别保存：Apple 地图默认 OpenFreeMap（无需 Key，矢量瓦片），高德地图默认高德底图（需高德 Web 服务 Key 与授权）；路线服务可选 Apple 地图（搜索与 MKDirections 路线）或高德 Web 服务（搜索与路线）。可分别切换底图，切换底图不会重置当前路线与导航。独立地图与骑行仪表各有一个独立的 Open-Meteo 天气开关（默认开启，可分别关闭并保存），开启时仅发送当前位置获取天气，不发送路线或目的地。规划可返回多条备选路线，选中路线与已返回备选可随时切换；Apple 路线按约 25 km/h 距离估算，开始骑行后按本次实际移动均速更新（高德有效时长保持原值，缺失时同样估算并标注“约”）；基于真实定位与所选路线折线计算进度、下一动作距离和预计时间。支持可选语音播报与偏航自动重算（关闭/15m/30m/50m/100m，连续 5 秒、精度≤25m（15m 挡位≤15m）、30 秒冷却，失败保留原路线并显示重试状态），不提供车道级指引。{1}最近目的地仅保存在本机，可在「查看全部」中删除或清空。", [String(describing: (basemapNote))])
        let message = visibleBasemap + "\n\n" + CWL("底图与路线服务可分别切换，不影响路线与导航。天气仅发送当前位置，最近目的地仅存本机。")
        let alert = UIAlertController(title: CWL("骑行路线说明"), message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: CWL("详细说明"), style: .default) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                SettingsDetailsPresenter.present(from: self, text: detailedMessage)
            }
        })
        alert.addAction(UIAlertAction(title: CWL("知道了"), style: .default))
        present(alert, animated: true)
    }

    private func refreshLiveMapSection() {
        let producer = coordinator.producer
        let isLiveMap = selectedMode == .liveMap
        let running = isLiveMap && coordinator.isRunningIndependent && coordinator.activeMode == .liveMap
        let routeReady = running && producer.hasReadyNavigationRoute
        let summary = running ? producer.routeDisplaySummary() : nil
        let isDashboard = selectedMode == .rideDashboard
        let topControl = isLiveMap || isDashboard
        let projectionActive = topControl && coordinator.isRunningIndependent && coordinator.activeMode == selectedMode
        let casting = projectionActive && coordinator.isCastingIndependent
        sourceHeadingLabel.isHidden = topControl
        detailLabel.isHidden = topControl
        warningLabel.isHidden = topControl
        liveMapStatusContainer.isHidden = !topControl
        dashboardControls.isHidden = !isDashboard
        if isDashboard { refreshDashboardControls() }
        mapZoomRow.isHidden = !isLiveMap
        let step = producer.mapZoomStep
        zoomButtons[0].isEnabled = step > -2
        let zoomValue = ["0.25×", "0.5×", CWL("自动"), "2×", "4×"][step + 2]
        zoomButtons[1].setTitle(zoomValue, for: .normal)
        zoomButtons[1].accessibilityValue = zoomValue
        zoomButtons[2].isEnabled = step < 2
        mapControls.isHidden = !running
        routeSummaryContainer.isHidden = !(running && routeReady && summary != nil)
        routingSettingsCard.isHidden = !isLiveMap
        replanCard.isHidden = !isLiveMap
        voiceCard.isHidden = !isLiveMap
        routeInfoButton.isHidden = !isLiveMap
        startButton.isHidden = topControl || !selectedMode.isIndependent
        statusLabel.isHidden = isLiveMap && !running

        liveMapStartButton.isEnabled = selectedMode.isIndependent
        stopProjectionButton.isEnabled = true
        if projectionActive {
            let state = casting ? (instrumentConnected?() == true ? CWL("仪表已连接") : CWL("连接中")) : CWL("仅本机预览")
            let route = isLiveMap ? " · " + (producer.isNavigationFollowing ? CWL("导航中") : CWL("导航未开始")) : ""
            let status = state + route + " · " + producer.targetResolutionText
            if liveMapStatusLabel.text != status { liveMapStatusLabel.text = status }
            liveMapRunningRow.isHidden = false
            liveMapStartButton.isHidden = casting
            if !casting { liveMapStartButton.configuration?.title = selectedMode.startButtonTitle }
            stopProjectionButton.isHidden = !casting
        } else {
            liveMapRunningRow.isHidden = true
            liveMapStartButton.isHidden = false
            liveMapStartButton.configuration?.title = selectedMode.startButtonTitle
            stopProjectionButton.isHidden = false
        }
        if let action = tabAction?() {
            liveMapStartButton.isHidden = false
            liveMapStartButton.configuration?.title = action.title
            if visibleTabAction != action {
                visibleTabAction = action
                NiuHomeStyle.setActive(action == .stop || action == .cancel, button: liveMapStartButton, waiting: action == .cancel)
                if action == .home { liveMapStartButton.configuration?.image = UIImage(systemName: "house.fill") }
            }
            stopProjectionButton.isHidden = true
        }
        let mapWeatherStatus = producer.mapWeatherStatusText
        mapWeatherStatusLabel.isHidden = !producer.isMapWeatherError
        mapWeatherSwitch.accessibilityHint = mapWeatherStatus
        if mapWeatherStatusLabel.text != mapWeatherStatus { mapWeatherStatusLabel.text = mapWeatherStatus }

        if lastRouteReady != routeReady || lastDestinationEditing != isEditingDestination {
            lastRouteReady = routeReady
            lastDestinationEditing = isEditingDestination
            let showReady = routeReady && !isEditingDestination
            destinationReadyRow.isHidden = !showReady
            destinationInputRow.isHidden = showReady
        }
        if let summary {
            let name = summary.destinationName ?? CWL("已选目的地")
            if lastDestNameText != name {
                lastDestNameText = name
                destinationNameLabel.text = name
            }
            if lastRouteWarningText != summary.warning {
                lastRouteWarningText = summary.warning
                routeWarningLabel.text = summary.warning
                routeWarningLabel.isHidden = summary.warning == nil
            }
        }
        if voiceSwitch.isOn != producer.isVoiceGuidanceEnabled {
            voiceSwitch.setOn(producer.isVoiceGuidanceEnabled, animated: false)
        }
        if producer.recentsRevision != lastRecentsRevisionSeen {
            lastRecentsRevisionSeen = producer.recentsRevision
            currentRecents = NiuRecentDestinationsStore.load()
            rebuildRecentsRows()
        }
        if let generation = choiceGeneration, generation != producer.destinationRequestGeneration || !running {
            clearDestinationChoices()
        }
        let showRecents = destinationChoices.isHidden && running && !routeReady && !producer.hasPendingOrActiveDestination && !currentRecents.isEmpty
        recentsSection.isHidden = !showRecents
        let following = running && producer.isNavigationFollowing
        let cards = (running && !following && routeReady) ? producer.routeOptionCards() : []
        let cardsSignature = cards.map {
            "\($0.index)|\($0.durationText)|\($0.distanceText)|\($0.arrivalText)|\($0.viaText)|\($0.badgeText ?? "")|\($0.notes ?? "")|\($0.isSelected)"
        }.joined(separator: "||")
        if cardsSignature != lastRouteOptionsSignature {
            lastRouteOptionsSignature = cardsSignature
            rebuildRouteOptionCards(cards)
        }
        routeOptionsScroll.isHidden = cards.isEmpty
        if lastRoutingProvider != producer.currentRouteProvider ||
            lastAmapVehicle != producer.currentAmapVehicleMode ||
            lastAmapConsent != producer.isAmapConsentEnabled ||
            lastMapWeather != producer.isMapWeatherEnabled ||
            lastBasemapCachePreload != producer.isBasemapCachePreloadEnabled ||
            lastStreetBasemap != producer.currentStreetBasemap ||
            lastMapAppearanceMode != producer.currentMapAppearanceMode ||
            lastMapInfoBoxTransparency != producer.currentMapInfoBoxTransparencyPercent ||
            lastReplanThreshold != producer.currentOffRouteReplanThreshold {
            updateRoutingSettingsUI()
        }
        if lastLiveMapRunning != running {
            lastLiveMapRunning = running
        }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if let previousTraitCollection,
           traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
            lastRouteOptionsSignature = nil
            refreshLiveMapSection()
            if selectedMode == .rideDashboard {
                refreshDashboardControls()
                coordinator.producer.refreshDashboardNow()
            }
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard searchField.isFirstResponder, !mapControls.isHidden else {
            lastSearchViewportSize = .zero
            lastSearchFieldFrame = .zero
            return
        }
        let viewport = scroll.bounds.size
        let fieldFrame = searchField.convert(searchField.bounds, to: scroll)
        guard pendingSearchReveal || viewport != lastSearchViewportSize || fieldFrame != lastSearchFieldFrame else { return }
        pendingSearchReveal = false
        lastSearchViewportSize = viewport
        lastSearchFieldFrame = fieldFrame
        guard !scroll.isDragging, !scroll.isTracking, !scroll.isDecelerating else { return }
        let buttonFrame = searchButton.isHidden ? nil : searchButton.convert(searchButton.bounds, to: scroll)
        revealActiveSearchField(fieldFrame: fieldFrame, buttonFrame: buttonFrame)
    }

    private var previewTimer: Timer?

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        previewTimer?.invalidate()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let self else { return }
            let image = self.coordinator.latestPreviewImage
            if self.previewView.image !== image { self.previewView.updateImage(image) }
            self.mapWaitingLabel?.isHidden = image != nil || self.selectedMode != .liveMap
            let active = self.coordinator.activeMode == self.selectedMode
            let casting = active && self.coordinator.isCastingIndependent
            if active && self.coordinator.isRunningIndependent {
                let status = self.coordinator.currentStatus
                if self.statusLabel.text != status { self.statusLabel.text = status }
            }
            let title = casting ? CWL("停止投屏")
                : self.selectedMode.startButtonTitle
            if self.startButton.configuration?.title != title {
                self.startButton.configuration?.title = title
            }
            let enabled = !(self.coordinator.isCastingIndependent)
            if self.modeControl.isEnabled != enabled { self.modeControl.isEnabled = enabled }
            self.refreshNavigationControls()
            self.refreshLiveMapSection()
        }
        RunLoop.main.add(timer, forMode: .common)
        previewTimer = timer
        NotificationCenter.default.removeObserver(self, name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(projectionAppBackgrounded),
                                               name: UIApplication.didEnterBackgroundNotification, object: nil)
        refreshUI()
        updatePreviewLifecycle()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        updatePreviewLifecycle()
        promptForAmapIfNeeded()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        flushAmapKeyPersistence(applyToProducer: true)
        previewTimer?.invalidate()
        previewTimer = nil
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        let dismissed = navigationController?.isBeingDismissed == true || isMovingFromParent ||
            navigationController?.viewIfLoaded?.window == nil
        if dismissed {
            coordinator.producer.authorizeMotorPlate(nil, consent: false)
            persistAmapKeyValue(applyToProducer: true, showFailure: false)
            coordinator.stopPreviewIfActive()
        }
    }

    @objc private func projectionAppBackgrounded(_ notification: Notification) {
        flushAmapKeyPersistence(applyToProducer: false)
    }

    deinit {
        previewTimer?.invalidate()
        NotificationCenter.default.removeObserver(self)
    }

    private var isDetailVisibleForPreview: Bool {
        isViewLoaded && viewIfLoaded?.window != nil &&
            UIApplication.shared.applicationState == .active
    }

    func resumePreviewOnForeground() {
        updatePreviewLifecycle()
        promptForAmapIfNeeded()
    }

    private func updatePreviewLifecycle() {
        guard isDetailVisibleForPreview else { return }
        guard selectedMode == .liveMap || selectedMode == .rideDashboard else {
            if coordinator.isPreviewOnly { coordinator.stopPreviewIfActive() }
            return
        }
        guard !coordinator.isCastingIndependent else { return }
        let existing = coordinator.isPreviewOnly && coordinator.activeMode == selectedMode
        if coordinator.startPreview(mode: selectedMode, targetSize: resolvedTargetSize(for: selectedMode),
                                    forBluetooth: isBLEOutput), !existing {
            refreshUI()
        }
    }

    private func modeChanged() {
        let modes = NiuProjectionSourceMode.allCases
        guard modes.indices.contains(modeControl.selectedSegmentIndex) else { return }
        flushAmapKeyPersistence(applyToProducer: true)
        if coordinator.isPreviewOnly { coordinator.stopPreviewIfActive() }
        endSearchEditing()
        isEditingDestination = false
        selectedMode = modes[modeControl.selectedSegmentIndex]
        NiuIndependentSettings.setSourceMode(selectedMode)
        let target = resolvedTargetSize(for: selectedMode)
        if target != initialTargetSize {
            _ = previewView.setAspectRatio(width: target.width, height: target.height)
        }
        onModeChange?(selectedMode)
        refreshUI()
        updatePreviewLifecycle()
        promptForAmapIfNeeded()
    }

    private func resolvedTargetSize(for mode: NiuProjectionSourceMode) -> CGSize {
        onRequestTargetSize?(mode) ?? initialTargetSize
    }

    private func refreshUI() {
        switch selectedMode {
        case .liveMap: navigationItem.title = CWL("地图与导航")
        case .rideDashboard: navigationItem.title = CWL("骑行仪表设置")
        case .carPlay: navigationItem.title = CWL("小牛独立投屏")
        }
        detailLabel.text = selectedMode.detail
        let isIndependent = selectedMode.isIndependent
        let active = coordinator.isRunningIndependent && coordinator.activeMode == selectedMode
        let casting = active && coordinator.isCastingIndependent
        startButton.isEnabled = isIndependent
        startButton.configuration?.title = casting ? CWL("停止投屏")
            : selectedMode.startButtonTitle
        modeControl.isEnabled = !coordinator.isCastingIndependent
        if selectedMode == .rideDashboard { refreshDashboardControls() }
        refreshNavigationControls()
        refreshLiveMapSection()
        if !isIndependent {
            statusLabel.text = CWL("CarPlay 默认来源不需要独立投屏；请在首页直接启动 CarPlay。")
        } else if !active && ((statusLabel.text?.isEmpty) ?? true) {
            statusLabel.text = CWL("点击「{1}」后开始投屏。", [selectedMode.startButtonTitle])
        } else if active {
            statusLabel.text = coordinator.currentStatus
        }
        startButton.setNeedsLayout()
    }

    private func refreshNavigationControls() {
        let producer = coordinator.producer
        let liveRunning = selectedMode == .liveMap && coordinator.isRunningIndependent && coordinator.activeMode == .liveMap
        let canNavigate = liveRunning && producer.hasReadyNavigationRoute
        let following = canNavigate && producer.isNavigationFollowing
        if navigationButton.isHidden != !canNavigate {
            navigationButton.isHidden = !canNavigate
        }
        if canNavigate {
            if lastNavigationButtonFollowing != following {
                lastNavigationButtonFollowing = following
                var config = UIButton.Configuration.borderedProminent()
                config.title = following ? CWL("结束导航") : CWL("开始导航")
                config.image = UIImage(systemName: "location.north.fill")
                config.imagePadding = 6
                config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
                navigationButton.configuration = config
                navigationButton.accessibilityLabel = following ? CWL("结束导航") : CWL("开始导航")
            }
        } else {
            lastNavigationButtonFollowing = nil
        }
        let projectionPrimary = !canNavigate
        if lastProjectionButtonPrimary != projectionPrimary {
            lastProjectionButtonPrimary = projectionPrimary
            let casting = coordinator.isCastingIndependent && coordinator.activeMode == selectedMode
            let currentTitle = startButton.configuration?.title ??
                (casting ? CWL("停止投屏") : selectedMode.startButtonTitle)
            var config: UIButton.Configuration = projectionPrimary ? .borderedProminent() : .bordered()
            config.title = currentTitle
            startButton.configuration = config
        }
    }

    private func toggleNavigationFollowing() {
        flushAmapKeyPersistence(applyToProducer: true)
        endSearchEditing()
        let producer = coordinator.producer
        guard selectedMode == .liveMap, coordinator.isRunningIndependent, coordinator.activeMode == .liveMap,
              producer.hasReadyNavigationRoute else { return }
        if producer.isNavigationFollowing {
            producer.endNavigationFollowing()
        } else {
            producer.startNavigationFollowing()
        }
        statusLabel.text = coordinator.currentStatus
        refreshNavigationControls()
    }

    private func toggleStart() {
        if let onTabAction {
            if let visibleTabAction { onTabAction(visibleTabAction) }
            return
        }
        flushAmapKeyPersistence(applyToProducer: true)
        endSearchEditing()
        if coordinator.isCastingIndependent {
            onRequestStop?()
        } else if selectedMode.isIndependent {
            onRequestStart?()
        }
        refreshUI()
        updatePreviewLifecycle()
    }

    private func makeKeyboardToolbar() -> UIToolbar {
        let toolbar = UIToolbar(frame: CGRect(x: 0, y: 0, width: 0, height: 44))
        let symbolConfiguration = UIImage.SymbolConfiguration(pointSize: 18, weight: .regular)
        let symbol = UIImage(systemName: "keyboard.chevron.compact.down", withConfiguration: symbolConfiguration)
            ?? UIImage(systemName: "chevron.down", withConfiguration: symbolConfiguration)
        let dismissItem = UIBarButtonItem(image: symbol, style: .plain,
                                          target: self, action: #selector(dismissSearchKeyboard))
        dismissItem.accessibilityLabel = CWL("收起键盘")
        toolbar.items = [
            UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil),
            dismissItem
        ]
        toolbar.sizeToFit()
        return toolbar
    }

    @objc private func dismissSearchKeyboard() {
        endSearchEditing()
    }

    @objc private func handleBackgroundTap(_ gesture: UITapGestureRecognizer) {
        guard searchField.isFirstResponder else { return }
        endSearchEditing()
    }

    private func endSearchEditing() {
        if searchField.markedTextRange != nil { searchField.unmarkText() }
        view.endEditing(true)
    }

    private func beginSearchEditing() {
        guard searchField.isFirstResponder else { return }
        pendingSearchReveal = true
        lastSearchViewportSize = .zero
        lastSearchFieldFrame = .zero
        view.setNeedsLayout()
        view.layoutIfNeeded()
        guard pendingSearchReveal, !scroll.isDragging, !scroll.isTracking, !scroll.isDecelerating else { return }
        pendingSearchReveal = false
        let fieldFrame = searchField.convert(searchField.bounds, to: scroll)
        let buttonFrame = searchButton.isHidden ? nil : searchButton.convert(searchButton.bounds, to: scroll)
        lastSearchViewportSize = scroll.bounds.size
        lastSearchFieldFrame = fieldFrame
        revealActiveSearchField(fieldFrame: fieldFrame, buttonFrame: buttonFrame)
    }

    private func revealActiveSearchField(fieldFrame: CGRect, buttonFrame: CGRect?) {
        guard searchField.isFirstResponder, fieldFrame.width > 0, fieldFrame.height > 0 else { return }
        let visible = scroll.bounds.inset(by: scroll.adjustedContentInset)
        guard visible.height > 0 else { return }
        let padding = min(12, visible.height / 4)
        let minY = visible.minY + padding
        let maxY = visible.maxY - padding
        var target = fieldFrame
        if let buttonFrame {
            let combined = fieldFrame.union(buttonFrame)
            if combined.height <= maxY - minY { target = combined }
        }
        let currentOffsetY = scroll.contentOffset.y
        let offsetY: CGFloat
        if target.height > maxY - minY {
            offsetY = fieldFrame.minY - padding - scroll.adjustedContentInset.top
        } else if target.maxY > maxY {
            offsetY = currentOffsetY + (target.maxY - maxY)
        } else if target.minY < minY {
            offsetY = currentOffsetY - (minY - target.minY)
        } else {
            return
        }
        let minOffsetY = -scroll.adjustedContentInset.top
        let maxOffsetY = max(minOffsetY, scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom)
        let clamped = min(max(offsetY, minOffsetY), maxOffsetY)
        guard abs(clamped - currentOffsetY) > 0.5 else { return }
        scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: clamped), animated: true)
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        guard textField.markedTextRange == nil else { return false }
        if (textField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            textField.resignFirstResponder()
        } else {
            searchDestination()
        }
        return false
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        var current = touch.view
        while let view = current {
            if view is UIControl || view is UITextView { return false }
            current = view.superview
        }
        return true
    }

    private func clearDestinationChoices() {
        destinationChoices.arrangedSubviews.forEach { $0.removeFromSuperview() }
        destinationChoices.isHidden = true
        choiceGeneration = nil
    }

    private func showDestinationChoices(_ choices: [NiuIndependentSourceProducer.DestinationChoice]) {
        clearDestinationChoices()
        choiceGeneration = coordinator.producer.destinationRequestGeneration
        for choice in choices {
            destinationChoices.addArrangedSubview(makeHairline())
            var config = UIButton.Configuration.plain()
            config.title = choice.title
            config.subtitle = choice.detail
            config.titleAlignment = .leading
            config.subtitleLineBreakMode = .byWordWrapping
            config.image = UIImage(systemName: "mappin.circle")
            config.imagePadding = 10
            config.titlePadding = 3
            config.baseForegroundColor = .label
            config.subtitleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
                var result = attributes
                result.foregroundColor = .secondaryLabel
                return result
            }
            let row = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in
                self?.clearDestinationChoices()
                choice.select()
            })
            row.contentHorizontalAlignment = .leading
            row.heightAnchor.constraint(greaterThanOrEqualToConstant: 52).isActive = true
            destinationChoices.addArrangedSubview(row)
        }
        destinationChoices.isHidden = false
        recentsSection.isHidden = true
    }

    private func searchDestination() {
        clearDestinationChoices()
        flushAmapKeyPersistence(applyToProducer: true)
        searchField.resignFirstResponder()
        statusLabel.text = CWL("正在搜索终点…")
        coordinator.producer.searchDestination(query: searchField.text ?? "", choose: { [weak self] choices in
            self?.showDestinationChoices(choices)
        }) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let name):
                self.isEditingDestination = false
                self.searchField.text = ""
                self.statusLabel.text = CWL("已选择终点：{1}，正在规划路线…", [String(describing: (name))])
                self.refreshLiveMapSection()
                self.refreshNavigationControls()
            case .failure(let error):
                self.statusLabel.text = CWL("搜索失败：{1}", [String(describing: (error.localizedDescription))])
            }
        }
    }
}

final class NiuRecentDestinationsViewController: UITableViewController {
    private var recents: [NiuRecentDestination]
    var onSelect: ((NiuRecentDestination) -> Void)?
    var onChange: (([NiuRecentDestination]) -> Void)?

    init(recents: [NiuRecentDestination]) {
        self.recents = recents
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = CWL("最近目的地")
        tableView.backgroundColor = .systemGroupedBackground
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
        updateClearButton()
    }

    private func updateClearButton() {
        let clear = UIBarButtonItem(title: CWL("清空"), style: .plain, target: self, action: #selector(confirmClear))
        clear.isEnabled = !recents.isEmpty
        navigationItem.leftBarButtonItem = clear
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        recents.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "RecentDestinationCell")
            ?? UITableViewCell(style: .subtitle, reuseIdentifier: "RecentDestinationCell")
        let recent = recents[indexPath.row]
        var config = cell.defaultContentConfiguration()
        config.text = recent.name
        config.secondaryText = recent.area
        config.image = UIImage(systemName: "clock.arrow.circlepath")
        config.imageToTextPadding = 10
        config.textProperties.color = .label
        config.secondaryTextProperties.color = .secondaryLabel
        cell.contentConfiguration = config
        let locationView = UIImageView(image: UIImage(systemName: "location"))
        locationView.tintColor = .tertiaryLabel
        cell.accessoryView = locationView
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let recent = recents[indexPath.row]
        let callback = onSelect
        dismiss(animated: true) {
            callback?(recent)
        }
    }

    override func tableView(_ tableView: UITableView, commit editingStyle: UITableViewCell.EditingStyle,
                            forRowAt indexPath: IndexPath) {
        guard editingStyle == .delete, recents.indices.contains(indexPath.row) else { return }
        let updated = NiuRecentDestinationsStore.remove(recents[indexPath.row])
        recents = updated
        tableView.reloadData()
        updateClearButton()
        onChange?(updated)
    }

    @objc private func confirmClear() {
        let alert = UIAlertController(title: CWL("清空最近目的地？"), message: CWL("仅清除本机保存的最近目的地，不会清除当前路线。"), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: CWL("取消"), style: .cancel))
        alert.addAction(UIAlertAction(title: CWL("清空"), style: .destructive) { [weak self] _ in
            guard let self else { return }
            let updated = NiuRecentDestinationsStore.clear()
            self.recents = updated
            self.tableView.reloadData()
            self.updateClearButton()
            self.onChange?(updated)
        })
        present(alert, animated: true)
    }
}
