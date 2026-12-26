import Foundation
import UIKit
import CoreImage
import CoreVideo

enum ClusterCardCorner: String, CaseIterable, Sendable {
    case topLeft, topRight, bottomLeft, bottomRight

    static let preference = "carPlayClusterCardCorner"
    static func load() -> Self {
        UserDefaults.standard.string(forKey: preference).flatMap(Self.init(rawValue:)) ?? .topLeft
    }
}

/// Shared only by copies of one receiver configuration. The phone always displays stream 110.
final class CarPlayClusterSession: @unchecked Sendable {
    let ultra: UltraDashboard?
    private var cachedDrawing: UltraDashboard.Drawing?
    private var cachedInstruments: ClusterCardLayer?
    let supportsGuidance: Bool
    let bluetooth: ClusterBluetoothDecoder?
    private let lock = NSLock()
    private var selected: CarPlayClusterMode
    private var changedDestination = false
    private var secondary = false
    private var route = ClusterRoute()
    private var corner = ClusterCardCorner.load()
    private var cachedCard: ClusterRoute.Card?
    private var cachedCorner: ClusterCardCorner?
    private var cachedLayer: ClusterCardLayer?
    private var revision: UInt64 = 0

    init(mode: CarPlayClusterMode, supportsGuidance: Bool, bluetooth: Bool, ultra: UltraDashboard? = nil) {
        self.ultra = ultra
        selected = mode
        self.supportsGuidance = supportsGuidance
        self.bluetooth = bluetooth ? ClusterBluetoothDecoder() : nil
    }

    var mode: CarPlayClusterMode { lock.withLock { selected } }
    func select(_ mode: CarPlayClusterMode) {
        lock.withLock {
            if selected.url != mode.url { changedDestination = true }
            selected = mode
        }
    }

    // Legacy map users need no extra command. After any live change, a new
    // stream can revert to the URL advertised in the original /info response.
    var openingURL: String? {
        lock.withLock { changedDestination || selected == .turn || selected == .combined ? selected.url : nil }
    }
    func setCorner(_ value: ClusterCardCorner) { lock.withLock { corner = value } }

    func setSecondary(_ value: Bool) {
        lock.withLock { secondary = value }
        if !value { bluetooth?.reset() }
    }

    func clearRoute() {
        lock.withLock {
            route = ClusterRoute()
            cachedCard = nil
            cachedLayer = nil
        }
    }
    func receive(_ message: IAP2Message) {
        lock.withLock { route.receive(message, now: ProcessInfo.processInfo.systemUptime) }
    }

    // Rasterize only when guidance changes. Neither the receiver queue nor the
    // iAP2 callback waits on drawing or video encoding.
    func layer() -> ClusterCardLayer? {
        let (card, position) = lock.withLock {
            (secondary && selected == .custom ? route.card(at: ProcessInfo.processInfo.systemUptime) : nil, corner)
        }
        if card == nil, let ultra, lock.withLock({ secondary }), let drawing = ultra.drawing {
            if let cached = lock.withLock({ cachedDrawing == drawing ? cachedInstruments : nil }) { return cached }
            guard let image = ultra.render(drawing) else { return nil }
            return lock.withLock {
                revision &+= 1
                cachedDrawing = drawing
                cachedInstruments = ClusterCardLayer(image: image, corner: .bottomLeft, revision: revision)
                return cachedInstruments
            }
        }
        guard let card else { return nil }
        if let layer = lock.withLock({ cachedCard == card && cachedCorner == position ? cachedLayer : nil }) {
            return layer
        }
        guard let image = ClusterCardLayer.draw(card) else { return nil }
        return lock.withLock {
            revision &+= 1
            cachedCard = card
            cachedCorner = position
            cachedLayer = ClusterCardLayer(image: image, corner: position, revision: revision)
            return cachedLayer
        }
    }

    func bluetoothFrame() -> CVPixelBuffer? {
        guard lock.withLock({ secondary }), let bluetooth, let source = bluetooth.frame else { return nil }
        guard let layer = layer() else { return source }
        return bluetooth.composite(layer, over: source)
    }
}

struct ClusterCardLayer {
    let image: CIImage
    let corner: ClusterCardCorner
    let revision: UInt64

    func composite(over source: CIImage, in rect: CGRect) -> CIImage {
        let margin = min(rect.width, rect.height) * 0.035
        let scale = min(rect.width * 0.47 / image.extent.width, rect.height * 0.36 / image.extent.height)
        let card = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let left = corner == .topLeft || corner == .bottomLeft
        let top = corner == .topLeft || corner == .topRight
        let x = left ? rect.minX + margin : rect.maxX - card.extent.width - margin
        let y = top ? rect.maxY - card.extent.height - margin : rect.minY + margin
        return card.transformed(by: CGAffineTransform(translationX: x.rounded(), y: y.rounded()))
            .composited(over: source)
    }

    private static func glyph(_ card: ClusterRoute.Card) -> String {
        switch card.type {
        case 1, 20, 47: return "arrow.turn.up.left"
        case 2, 21, 48: return "arrow.turn.up.right"
        case 4, 18, 19, 26: return card.leftHandTraffic ? "arrow.uturn.right" : "arrow.uturn.left"
        case 6, 7, 28...46: return "arrow.triangle.2.circlepath"
        case 10, 12, 24, 25, 27: return "flag.checkered"
        case 13, 22, 49, 52: return "arrow.up.left"
        case 14, 23, 50, 53: return "arrow.up.right"
        case 3, 5, 8, 9, 11, 15, 16, 17, 51: return "arrow.up"
        default: return "location.circle.fill"
        }
    }

    static func draw(_ card: ClusterRoute.Card) -> CIImage? {
        func distance(_ meters: Int) -> String {
            meters < 1000 ? String(format: CWL("%d 米"), meters) :
                String(format: CWL("%.1f 公里"), Double(meters) / 1000)
        }
        var details: [String] = []
        if let arrival = card.arrival {
            let formatter = DateFormatter()
            formatter.dateFormat = "HH:mm"
            details.append(formatter.string(from: Date(timeIntervalSince1970: TimeInterval(arrival))))
        }
        if let seconds = card.remainingSeconds {
            details.append(String(format: CWL("%d 分钟"), (seconds + 59) / 60))
        }
        if let meters = card.remainingMeters { details.append(distance(meters)) }
        let size = CGSize(width: 420, height: 198)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let bitmap = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            let bounds = CGRect(origin: .zero, size: size)
            UIColor(red: 0.04, green: 0.10, blue: 0.16, alpha: 0.95).setFill()
            UIBezierPath(roundedRect: bounds, cornerRadius: 28).fill()
            let mint = UIColor(red: 0.38, green: 0.97, blue: 0.82, alpha: 1)
            let icon = UIImage(systemName: glyph(card), withConfiguration: UIImage.SymbolConfiguration(weight: .bold))
            icon?.withTintColor(mint, renderingMode: .alwaysOriginal).draw(in: CGRect(x: 22, y: 16, width: 64, height: 64))
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byTruncatingTail
            func line(_ text: String, _ x: CGFloat, _ y: CGFloat, _ font: CGFloat, _ color: UIColor) {
                let available = size.width - x - 18
                let preferred = UIFont.systemFont(ofSize: font, weight: .semibold)
                let measured = (text as NSString).size(withAttributes: [.font: preferred]).width
                let fitted = font * min(1, max(0.76, available / max(1, measured)))
                (text as NSString).draw(in: CGRect(x: x, y: y, width: available, height: font * 1.3),
                    withAttributes: [.font: preferred.withSize(fitted),
                                     .foregroundColor: color, .paragraphStyle: style])
            }
            line(distance(card.meters), 104, 10, 56, .white)
            line(card.road, 22, 84, 42, .white)
            line(details.joined(separator: " · "), 22, 143, 32, mint)
        }
        return bitmap.cgImage.map { CIImage(cgImage: $0) }
    }
}

/// NIU Bluetooth uses H.264 for the CarPlay canvas. Decode only 111 here.
/// Keep at most three compressed frames queued and one decoded frame for JPEG capture.
final class ClusterBluetoothDecoder: @unchecked Sendable {
    private let worker = DispatchQueue(label: "CarWithin.cluster.ble", qos: .userInitiated)
    private let slots = DispatchSemaphore(value: 3)
    private let lock = NSLock()
    private var latest: CVPixelBuffer?
    private var epoch = 0
    private var failed = false
    private var parameters = VideoParameterSets(codec: .h264)
    private var decoder: TailingH264Decoder?
    private let context = CIContext(options: [.cacheIntermediates: false])
    var frame: CVPixelBuffer? { lock.withLock { latest } }

    func reset() {
        lock.withLock { latest = nil; epoch &+= 1 }
        worker.async { [self] in
            decoder?.invalidate()
            decoder = nil
            parameters = VideoParameterSets(codec: .h264)
        }
    }

    func append(_ data: Data, keyframe: Bool, request: @escaping () -> Void) {
        guard slots.wait(timeout: .now()) == .success else {
            lock.withLock { failed = true }
            request()
            return
        }
        let run = lock.withLock { epoch }
        worker.async { [self] in
            defer { slots.signal() }
            guard lock.withLock({ run == epoch }) else { return }
            do {
                var picture: [Data] = []
                var rebuild = lock.withLock { () -> Bool in
                    defer { failed = false }
                    return failed
                }
                for unit in try AnnexB.units(in: data) {
                    if VideoCodec.h264.parameterSet(unit) != nil {
                        if parameters.absorb(unit) { rebuild = true }
                    } else { picture.append(unit) }
                }
                if rebuild { decoder?.invalidate(); decoder = nil }
                if decoder == nil {
                    guard keyframe, parameters.isComplete else { request(); return }
                    decoder = try TailingH264Decoder(configuration: parameters.decoderConfigurationRecord(),
                        output: { [weak self] buffer in
                            guard let self else { return }
                            self.lock.withLock { if self.epoch == run { self.latest = buffer } }
                        }, failure: { [weak self] _ in
                            guard let self else { return }
                            self.lock.withLock { self.failed = true }
                            request()
                        })
                }
                guard let decoder, !picture.isEmpty else { return }
                try decoder.decode(AnnexB.lengthPrefixed(picture),
                    presentationTimeMicroseconds: Int64(ProcessInfo.processInfo.systemUptime * 1_000_000),
                    isKeyframe: keyframe)
                decoder.waitForFrames()
            } catch {
                decoder?.invalidate()
                decoder = nil
                request()
            }
        }
    }

    func composite(_ layer: ClusterCardLayer, over source: CVPixelBuffer) -> CVPixelBuffer {
        var result: CVPixelBuffer?
        guard CVPixelBufferCreate(kCFAllocatorDefault, CVPixelBufferGetWidth(source), CVPixelBufferGetHeight(source),
            kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &result) == kCVReturnSuccess,
            let result else { return source }
        let image = CIImage(cvPixelBuffer: source)
        context.render(layer.composite(over: image, in: image.extent), to: result)
        return result
    }
}
