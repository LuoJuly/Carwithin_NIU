import Foundation
import CoreGraphics
import CoreImage
import CoreMedia
import CoreVideo
import UIKit

/// Two independent prediction chains feed a bounded, latest-frame compositor.
/// Only the browser needs Annex B. Separate mode reuses the decoded main frame for the phone.
final class UltraCompositor: @unchecked Sendable {
    private let main = ClusterBluetoothDecoder()
    var mainAspect: Double? {
        guard let frame = main.frame else { return nil }
        return Double(CVPixelBufferGetWidth(frame)) / Double(max(1, CVPixelBufferGetHeight(frame)))
    }
    private let instruments = ClusterBluetoothDecoder()
    var instrumentDecodedAt: TimeInterval? { instruments.ultraDecodedAt }
    func rebuildInstrumentOnKey() { instruments.requestUltraRebuild() }
    private let worker = DispatchQueue(label: "CarWithin.ultra.render", qos: .userInitiated)
    private let context = CIContext(options: [.cacheIntermediates: false])
    // Keep background output independent of foreground GPU availability.
    private lazy var softwareContext = CIContext(options: [.useSoftwareRenderer: true, .cacheIntermediates: false])
    private var softwareRendering = false
    private let cluster: CarPlayClusterSession
    private let dashboard: UltraDashboard
    let browser: Bool
    private var timer: DispatchSourceTimer?
    private var encoder: H264Encoder?
    private var encoderEpoch = 0
    private var separateOutput = false
    private var lastKey = -Double.infinity
    private var lastOutput = -Double.infinity
    private var lastPhoneOutput = -Double.infinity
    private var reportedCrop = ""
    private var previousPhone: CVPixelBuffer?
    private var previousMain: CVPixelBuffer?
    private var previousCluster: CVPixelBuffer?
    private var previousPanel: CVPixelBuffer?
    private var previousView: UltraView?
    private var reportedCard = false
    private var previousCard: UInt64?
    private var previousTrack: UltraTrack?
    private var musicCard = UltraMusicCard()
    private var previousDrawing: UltraDashboard.Drawing?
    private var previousStrip: CGRect?
    private var nightStrip = false
    private var nextLightProbe: TimeInterval = 0
    private var overlay: CIImage?
    // Confined to worker. A candidate can publish only while it is still the requested scene.
    private struct Slot {
        var snapshot: UltraDashboard.Snapshot
        let engine: LocalInstrumentScene?

        init(_ state: UltraDashboard.Snapshot) {
            snapshot = state
            if let theme = state.theme, theme.archiveID != nil {
                engine = LocalInstrumentScene(theme: theme)
            } else {
                engine = nil
            }
        }
    }
    private var active: Slot?
    private var candidate: Slot?
    private var previousScene: CIImage?
    private var mapSwitch = UltraMapSwitch()
    private var nextSwitchProbe: TimeInterval = 0
    private var dock = UltraMainDock()
    private var dockSize = CGSize.zero
    private var nextDockProbe: TimeInterval = 0
    private var lastProbeFrame: TimeInterval?
    private var learningDock = false
    private var mirrored = false
    private var lastDock: UltraMainDock.Match?
    var onSceneStatus: ((String) -> Void)?

    // Sparse luma statistics before compositing. Never copy or log pixels.
    private static func sample(_ buffer: CVPixelBuffer, region: CGRect? = nil) -> UltraCenterSample? {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let pitch = CVPixelBufferGetBytesPerRow(buffer)
        var sample = UltraCenterSample()
        let full = CGRect(x: 0, y: 0, width: width, height: height)
        let box = full.intersection(region ?? full)
        guard !box.isEmpty else { return nil }
        let dx = max(1, Int(box.width) / 48), dy = max(1, Int(box.height) / 18)
        for y in stride(from: Int(box.minY) + dy / 2, to: Int(box.maxY), by: dy) {
            let row = base.advanced(by: y * pitch)
            for x in stride(from: Int(box.minX) + dx / 2, to: Int(box.maxX), by: dx) {
                let p = row.advanced(by: x * 4)
                let weighted = 29 * Int(p[0]) + 150 * Int(p[1]) + 77 * Int(p[2])
                sample.add(weighted >> 8)
            }
        }
        return sample
    }
    private var force = true
    private var failed = false
    // Set once before start. Output callbacks run off the media queue.
    var onPhoneFrame: ((CVPixelBuffer, CarPlayClusterSession.PhoneSource) -> Void)?
    var onFrame: ((CVPixelBuffer, UltraView, Bool, UltraMusicPanel?, Bool, UltraMapHit?, CVPixelBuffer?) -> Void)?
    private var previousPreview = false
    var onPacket: ((Data) -> Void)?
    var onFailure: (() -> Void)?
    var requestKey: ((Bool) -> Void)?

    init(cluster: CarPlayClusterSession, dashboard: UltraDashboard, browser: Bool) {
        self.cluster = cluster
        self.dashboard = dashboard
        self.browser = browser
    }

    func start() {
        let timer = DispatchSource.makeTimerSource(queue: worker)
        timer.schedule(deadline: .now(), repeating: .milliseconds(33), leeway: .milliseconds(3))
        timer.setEventHandler { [weak self] in autoreleasepool { self?.render() } }
        self.timer = timer
        timer.resume()
    }

    func stop() {
        timer?.cancel()
        timer = nil
        worker.async { [self] in
            resetEncoder()
            previousPhone = nil
            previousMain = nil
            previousCluster = nil
            previousPanel = nil
            previousTrack = nil
            musicCard = UltraMusicCard()
            overlay = nil
            active = nil
            candidate = nil
            previousScene = nil
        }
    }

    func refresh() { worker.async { [weak self] in self?.force = true } }

    func setDiagnostics(_ log: @escaping (Int, String) -> Void) {
        main.diagnostic = { log(110, $0) }
        instruments.diagnostic = { log(111, $0) }
    }

    func receive(_ data: Data, codec: VideoCodec, map: Bool, key: Bool, senderTime: Int64?) {
        let decoder = map ? instruments : main
        decoder.append(data, keyframe: key, ultraCodec: codec, senderTime: senderTime) { [weak self] in self?.requestKey?(map) }
    }

    func end(map: Bool) {
        (map ? instruments : main).reset()
        worker.async { [weak self] in
            guard let self else { return }
            if !map {
                self.dock = UltraMainDock()
                self.lastProbeFrame = nil
                self.nextDockProbe = 0
            }
            self.force = true
        }
    }

    private static func fit(_ image: CIImage, in box: CGRect) -> CIImage {
        let scale = min(box.width / image.extent.width, box.height / image.extent.height)
        let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return scaled.transformed(by: CGAffineTransform(translationX: box.midX - scaled.extent.midX,
                                                        y: box.midY - scaled.extent.midY))
    }

    // Clamp after the dock crop, before scaling. The caller chooses the extent
    // to paint without changing the map's aspect ratio or touch coordinates.
    private static func localWindowMap(_ map: CIImage, in video: CGRect, canvas: CGRect) -> CIImage {
        let extent = map.extent
        guard extent.width > 0, extent.height > 0, video.width > 0, video.height > 0 else {
            return CIImage(color: .black).cropped(to: canvas)
        }
        let scale = min(video.width / extent.width, video.height / extent.height)
        let scaled = map.clampedToExtent()
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .transformed(by: CGAffineTransform(translationX: video.midX - extent.midX * scale,
                                               y: video.midY - extent.midY * scale))
        return scaled.cropped(to: video).composited(over: CIImage(color: .black)).cropped(to: canvas)
    }

    // Local composition only: one antialiased rounded window in final scene
    // coordinates, blended over the intact theme scene (or transparent full).
    fileprivate static func roundedMap(_ picture: CIImage, rect: CGRect, radius: CGFloat,
                                   canvas: CGRect, over scene: CIImage?) -> CIImage {
        let clear = CIImage(color: .clear).cropped(to: canvas)
        let background = scene?.cropped(to: canvas) ?? clear
        let source = picture.extent == canvas ? picture : picture.composited(over: clear).cropped(to: canvas)
        guard let shape = CIFilter(name: "CIRoundedRectangleGenerator", parameters: [
            "inputExtent": CIVector(cgRect: CGRect(origin: .zero, size: rect.size)),
            "inputRadius": radius,
            "inputColor": CIColor(red: 1, green: 1, blue: 1, alpha: 1)
        ])?.outputImage else {
            return source.cropped(to: rect).composited(over: background).cropped(to: canvas)
        }
        let mask = shape.transformed(by: CGAffineTransform(translationX: rect.minX, y: rect.minY))
        let padded = mask.composited(over: clear).cropped(to: canvas)
        return source.applyingFilter("CIBlendWithAlphaMask", parameters: [
            kCIInputBackgroundImageKey: background,
            kCIInputMaskImageKey: padded
        ]).cropped(to: canvas)
    }

    private static func place(_ image: CIImage, from src: CGRect, to dst: CGRect) -> CIImage {
        let sx = dst.width/src.width, sy = dst.height/src.height
        return image.cropped(to: src).clampedToExtent()
            .transformed(by: CGAffineTransform(a: sx, b: 0, c: 0, d: sy,
                                               tx: dst.minX-src.minX*sx, ty: dst.minY-src.minY*sy))
            .cropped(to: dst)
    }

    // Move complete factory panels, preserving their original ticks and animation.
    static func arranged(_ scene: CIImage, drawing: UltraDashboard.Drawing, plan: UltraPanel,
                         nightStrip: Bool) -> CIImage {
        var result = CIImage(color: .clear).cropped(to: plan.canvas)
        if plan.media {
            let strip = plan.ci(plan.left)
            let glass = CIImage(color: nightStrip
                ? CIColor(red: 6/255.0, green: 15/255.0, blue: 27/255.0, alpha: 0.72)
                : CIColor(red: 247/255.0, green: 251/255.0, blue: 1, alpha: 0.70))
            result = glass.cropped(to: strip).composited(over: result)
            let h = strip.height*(plan.footer == nil ? 0.68 : 0.47)
            let cy = strip.height*(plan.footer == nil ? 0.5 : 0.69)
            // Only the speed moves up to make room for pressure. Match the
            // center slot cleared by UltraDashboard.drawInstruments.
            let speedWidth = min(plan.size.width * (448.0 / 1920), strip.width / 3)
            let sideWidth = (strip.width - speedWidth) / 2
            func readouts(_ start: CGFloat, _ width: CGFloat, x: CGFloat, centerY: CGFloat, span: CGFloat) -> CIImage {
                let src = CGRect(x: start, y: 98, width: width, height: 106)
                let dst = CGRect(x: x, y: centerY-h/2, width: span, height: h)
                return place(scene, from: src, to: dst)
            }
            let row = readouts(736, 448, x: strip.midX-speedWidth/2, centerY: cy, span: speedWidth)
                .composited(over: readouts(0, 736, x: strip.minX, centerY: strip.midY, span: sideWidth))
                .composited(over: readouts(1184, 736, x: strip.maxX-sideWidth, centerY: strip.midY, span: sideWidth))
            let color = nightStrip ? CIColor(red: 1, green: 1, blue: 1)
                : CIColor(red: 14/255.0, green: 38/255.0, blue: 59/255.0)
            let ink = CIImage(color: color).cropped(to: strip)
                .applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: row])
                .cropped(to: strip)
            result = ink.composited(over: result)
        } else {
            for (left, target) in [(true, Optional(plan.left)), (false, plan.right)] {
                guard let target else { continue }
                let dial = drawing.selection.layout.dial(left: left)
                let source = CGRect(x: dial.midX-300, y: 720-dial.midY-300, width: 600, height: 600)
                result = place(scene, from: source, to: plan.ci(target)).composited(over: result)
            }
        }
        if var footer = plan.footer {
            let w = min(plan.media ? plan.left.width : footer.width, footer.height*8.6)
            footer = CGRect(x: footer.midX-w/2, y: footer.minY, width: w, height: footer.height)
            let row = CGRect(x: 660, y: 8, width: 600, height: 74)
            var pressure = place(scene, from: row, to: plan.ci(footer))
            if plan.media && nightStrip {
                // Keep the transparent gaps and the lighter weight of the icons.
                let white = CIVector(x: 0, y: 0, z: 0, w: 1)
                pressure = pressure.applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": white, "inputGVector": white, "inputBVector": white
                ])
            }
            result = pressure.composited(over: result)
        }
        return result.cropped(to: plan.canvas)
    }

    fileprivate static func localMapsMediaPicture(_ map: CIImage, plan: UltraPanel, overlay: CIImage?,
                                                  snapToWindow: Bool = false) -> CIImage {
        let area = plan.ci(plan.videoMap)
        // Snap only codec rounding errors. For a different host aspect keep
        // the entire visible map and extend the edges outside the touch area.
        let picture = snapToWindow ? place(map, from: map.extent, to: area)
                                   : localWindowMap(map, in: area, canvas: area)
        // Clip blur, tint and readings together so the side controls stay sharp.
        guard let overlay else { return picture }
        let strip = plan.ci(plan.left)
        let sample = strip.insetBy(dx: -4, dy: -4).intersection(area)
        let blur = picture.cropped(to: sample).clampedToExtent()
            .applyingGaussianBlur(sigma: 1).cropped(to: strip)
        var panel = overlay.cropped(to: strip).composited(over: blur)
        if strip.minX > 0 {
            panel = roundedMap(panel, rect: strip, radius: strip.height * 0.20, canvas: strip, over: nil)
        }
        return panel.composited(over: picture).cropped(to: plan.canvas)
    }

    private func wantsMain(_ panel: CVPixelBuffer?, source: UltraMapSource, now: TimeInterval) -> Bool {
        switch source {
        case .factory, .independent: return false
        case .main: return true
        case .smart: break
        }
        if now >= nextSwitchProbe {
            nextSwitchProbe = now + 0.5
            var usable: Bool? = false
            if let panel, let decoded = instrumentDecodedAt, now - decoded < 8 {
                usable = Self.sample(panel).map { !$0.nearBlack }
            }
            mapSwitch.observe(usable: usable, now: now)
        }
        return mapSwitch.usingMain
    }

    private func probeDock(_ buffer: CVPixelBuffer) {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else {
            dock = UltraMainDock()
            return
        }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { dock = UltraMainDock(); return }
        let pitch = CVPixelBufferGetBytesPerRow(buffer)
        dock.sample(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer)) { x, y in
            base.load(fromByteOffset: y * pitch + x * 4, as: UInt32.self)
        }
    }

    private func instrumentsForFrame(_ state: UltraDashboard.Snapshot, now: Double)
        -> (drawing: UltraDashboard.Drawing, theme: UltraTheme?, image: CIImage?) {
        if active == nil || state.theme?.archiveID == nil && active?.engine != nil {
            active = Slot(state)
        }
        guard let current = active else { return (state.drawing, state.theme, nil) }
        if current.snapshot.matches(state) {
            candidate = nil
            active?.snapshot = state
            return (state.drawing, state.theme, current.engine?.latest(state.drawing, now: now, log: onSceneStatus))
        }

        if candidate?.snapshot.matches(state) != true { candidate = Slot(state) }
        let image = candidate?.engine?.latest(state.drawing, now: now, log: onSceneStatus, replacing: true)
        if image != nil || candidate?.engine == nil {
            candidate?.snapshot = state
            active = candidate
            candidate = nil
            return (state.drawing, state.theme, image)
        }

        // Keep the previous layout, map mask and hit regions together, but advance live telemetry.
        let old = current.snapshot.drawing
        let live = UltraDashboard.Drawing(selection: old.selection, values: state.drawing.values,
                                          options: old.options, speedScale: old.speedScale)
        return (live, current.snapshot.theme, current.engine?.latest(live, now: now, log: onSceneStatus))
    }

    private func render() {
        let input = dashboard.mapInput
        let primary = main.timedUltraFrame
        let center = dashboard.externalMap ? input.full : primary.image
        let panel = instruments.frame
        if cluster.negotiatedSecondary { cluster.markSecondaryReady(panel != nil) }
        let requested = dashboard.view
        let inactive = dashboard.useSoftwareRendering
        if softwareRendering != inactive {
            softwareRendering = inactive
            force = true
            onSceneStatus?(inactive ? CWL("Ultra 已切换后台软件合成。") : CWL("Ultra 已恢复前台合成。"))
        }
        if separateOutput != (requested == .separate) {
            separateOutput = requested == .separate
            if browser { resetEncoder() }
            force = true
        }
        let now = ProcessInfo.processInfo.systemUptime
        // The phone is independent of instrument readiness and refresh rate.
        // A main-only update must not trigger another encode of a static dial.
        let phoneSource = cluster.phoneSource
        let preview = phoneSource == .instrument
        if preview != previousPreview {
            previousPreview = preview
            force = true
        }
        if !preview {
            let raw = phoneSource == .secondary ? panel : center
            if let raw, force || previousPhone !== raw || now - lastPhoneOutput >= 1 {
                onPhoneFrame?(raw, phoneSource)
                previousPhone = raw
                lastPhoneOutput = now
            }
        } else {
            previousPhone = nil
        }
        let hidden = (requested == .main || requested == .secondary) && !preview
        let frame = hidden ? nil : instrumentsForFrame(dashboard.snapshot, now: now)
        let drawing = frame?.drawing
        let native = frame?.image
        var plan = drawing.map { UltraPanel($0.selection.layout, output: dashboard.output, options: $0.options) }
        let independent = input.source == .independent
        let currentTrack = drawing == nil || independent ? nil : cluster.currentTrack()
        // The music card covers only the upper area in MapsMedia. Keep the
        // same live image under the strip even if there is no 111 stream.
        let mayMirror = input.source.usesMainVideo && center != nil && drawing != nil &&
            (input.source == .main || cluster.mode != .turn) &&
            (currentTrack == nil || plan?.media == true)
        let mirror: Bool
        if mayMirror {
            mirror = wantsMain(panel, source: input.source, now: now)
        } else {
            mirror = false
            mapSwitch = UltraMapSwitch()
            nextSwitchProbe = 0
        }
        if mirror != mirrored {
            mirrored = mirror
            force = true
            dock = UltraMainDock()
            lastDock = nil
            lastProbeFrame = nil
            nextDockProbe = 0
            onSceneStatus?(mirror ? CWL("Ultra 仪表地图切换到主屏 110。") : CWL("Ultra 仪表已停止使用主屏导航。"))
        }
        if mirror, let center, let plan {
            let size = CGSize(width: CVPixelBufferGetWidth(center), height: CVPixelBufferGetHeight(center))
            let settings = dashboard.dockSettings
            if size != dockSize || learningDock != settings.automatic {
                dockSize = size
                learningDock = settings.automatic
                dock = UltraMainDock()
                lastProbeFrame = nil
                nextDockProbe = 0
            }
            if settings.mode == .auto, now >= nextDockProbe,
               let decoded = primary.time, decoded != lastProbeFrame {
                lastProbeFrame = decoded
                nextDockProbe = now + 0.5
                probeDock(center)
                if settings.automatic, let measured = dock.measurement {
                    dashboard.dockCalibration?.record(measured, size: size)
                }
            }
            let zone = plan.videoMap
            let cut = settings.crop(size: size, zone: zone, detected: dock.confirmed,
                                    innerBoundary: dock.boundary?.pixels ?? 0)
            let edge = cut?.edge.rawValue ?? "full"
            let report = "\(Int(size.width))×\(Int(size.height))|\(edge)|\(cut?.pixels ?? 0)"
            if report != reportedCrop {
                reportedCrop = report
                if let calibration = dashboard.dockCalibration {
                    calibration.report(report)
                } else {
                    dashboard.transientDockReport = report
                }
            }
            if lastDock != cut {
                lastDock = cut
                force = true
                onSceneStatus?(CWL("Ultra 主屏导航裁切宽度或高度为 {1} 像素。", [String(lastDock?.pixels ?? 0)]))
            }
        }
        let hasPanel = panel != nil || (requested != .secondary && drawing != nil && (center != nil || input.frame != nil))
        // A vehicle waiting for its first 111 frame must not stall the phone's gauges.
        let phoneOnly = requested == .secondary && panel == nil && preview && drawing != nil
        guard let view = phoneOnly ? UltraView.cluster : requested.resolved(main: center != nil, cluster: hasPanel) else { return }
        let track = currentTrack
        let clusterVideo = independent ? input.frame : (mirror ? center : panel)
        let dockCrop = mirror ? lastDock : nil
        if !independent, plan?.media == true, let clusterVideo {
            let frame = CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(clusterVideo),
                               height: CVPixelBufferGetHeight(clusterVideo))
            let source = dockCrop?.crop(frame) ?? frame
            plan?.reserveNavigationEdges(source: source.size, outputScaleX: mirror ? dashboard.outputScaleX : 1)
        }
        let strip = plan?.media == true ? plan?.left : nil
        let card = independent || drawing == nil || track != nil ? nil : cluster.layer()
        let previousNight = nightStrip
        if plan?.media == true, let clusterVideo, now >= nextLightProbe {
            nextLightProbe = now + 0.5
            nightStrip = Self.sample(clusterVideo)?.mediaNight(previous: nightStrip)
                ?? drawing?.selection.dark ?? nightStrip
        }
        let changed = previousNight != nightStrip || previousView != view || drawing != previousDrawing ||
                      previousScene !== native || previousStrip != strip
        guard force || changed || track != previousTrack || previousCard != card?.revision ||
              (view == .secondary && previousPanel !== panel) ||
              ((view == .main || view == .pair) && previousMain !== center) || (drawing != nil && previousCluster !== clusterVideo) ||
              now - lastOutput >= 1 else { return }

        let compact = view == .pair && !browser
        let solo = view == .cluster || view == .separate
        let output = UltraPanel.canvasSize(for: dashboard.output)
        let rawPanel = view == .secondary ? panel : nil
        let width = rawPanel.map { CVPixelBufferGetWidth($0) } ?? (solo || dashboard.externalMap ? Int(output.width) : (compact ? 1280 : 1920))
        let height = rawPanel.map { CVPixelBufferGetHeight($0) } ?? (solo || dashboard.externalMap ? Int(output.height) : (compact ? 960 : 720))
        if browser && (previousView != view || (rawPanel != nil && previousPanel.map {
            CVPixelBufferGetWidth($0) != width || CVPixelBufferGetHeight($0) != height
        } == true)) { resetEncoder() }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let pairWidth: CGFloat = dashboard.externalMap ? bounds.width : (browser ? 960 : 1280)
        let lower = CGRect(x: bounds.midX - pairWidth / 2, y: 0, width: pairWidth, height: bounds.height / 2)
        let full = plan?.canvas ?? bounds
        var canvas = CIImage(color: .black).cropped(to: bounds)
        if let rawPanel {
            canvas = CIImage(cvPixelBuffer: rawPanel)
        } else if view == .main || view == .pair, let center {
            let box = view == .pair ? lower : bounds
            canvas = Self.fit(CIImage(cvPixelBuffer: center), in: box).composited(over: canvas)
        }
        if changed {
            if let drawing, let plan, let raw = native ?? UltraDashboard.render(drawing, theme: frame?.theme) {
                overlay = Self.arranged(raw, drawing: drawing, plan: plan, nightStrip: nightStrip)
            } else { overlay = nil }
            previousScene = native
            previousStrip = strip
        }
        var musicPanel: UltraMusicPanel?
        var mapHit: UltraMapHit?
        var phone: CIImage?
        if let plan {
            var map = clusterVideo.map { CIImage(cvPixelBuffer: $0) } ?? CIImage(color: .black).cropped(to: full)
            // Local canvases have no dock. Trim only the codec alignment excess
            // so the same uniform scale covers the window on both platforms.
            if independent, let frame = clusterVideo,
               CVPixelBufferGetWidth(frame) > 0, CVPixelBufferGetHeight(frame) > 0 {
                let extent = map.extent
                let aspect = plan.videoMap.width / max(1, plan.videoMap.height)
                let width = min(extent.width, extent.height * aspect)
                let height = min(extent.height, extent.width / max(0.001, aspect))
                if extent.width - width <= 8 && extent.height - height <= 8 {
                    map = map.cropped(to: CGRect(x: extent.midX - width / 2, y: extent.midY - height / 2,
                                                 width: width, height: height))
                }
            }
            if let cut = dockCrop {
                map = map.cropped(to: cut.crop(map.extent))
            }
            let video = plan.ci(plan.map)
            let visible = plan.media ? plan.videoMap : plan.fittedMap(map.extent.size)
            let snap = plan.media && mirror &&
                plan.fittedMap(map.extent.size, outputScaleX: dashboard.outputScaleX) == plan.videoMap
            let mapRadius: CGFloat = plan.media ? 0 : 0.092 * min(visible.width, visible.height)
            let windowRadius: CGFloat = plan.media ? 0 : 0.092 * min(video.width, video.height)
            if mirror, let center, track == nil {
                mapHit = UltraMapHit(canvas: full.size, window: visible, source: map.extent,
                                     decoded: CIImage(cvPixelBuffer: center).extent.size, radius: mapRadius,
                                     snapToWindow: snap, blockedStrip: strip)
            }
            // Local bounded windows use one rounded mask over the intact scene;
            // music that fills the window becomes that mask's opaque source.
            let localBounded = mapRadius > 0
            let music = musicCard.image(for: track, in: video, outerRadius: windowRadius,
                                        opaqueFill: localBounded)
            if let music { musicPanel = UltraMusicPanel(extent: music.extent, canvas: full.size) }
            let musicFillsWindow = localBounded && music?.extent == video
            var picture: CIImage
            if plan.media {
                picture = Self.localMapsMediaPicture(map, plan: plan, overlay: overlay, snapToWindow: snap)
            } else if localBounded {
                let rect = musicFillsWindow ? video : plan.ci(visible)
                let source: CIImage
                if musicFillsWindow, let music {
                    source = music
                } else {
                    source = Self.localWindowMap(map, in: rect, canvas: full)
                }
                picture = Self.roundedMap(source, rect: rect, radius: musicFillsWindow ? windowRadius : mapRadius,
                                          canvas: full, over: overlay)
            } else {
                picture = Self.fit(map, in: video).composited(over: CIImage(color: .black)).cropped(to: full)
            }
            if !plan.media, !localBounded, let overlay { picture = overlay.composited(over: picture) }
            if let music, !musicFillsWindow {
                picture = music.composited(over: picture)
            } else if let card {
                let turn = card.positioned(in: video)
                mapHit?.blocked = plan.ci(turn.extent)
                picture = turn.composited(over: picture)
                if !reportedCard {
                    onSceneStatus?(CWL("已叠加自定义转向卡"))
                    reportedCard = true
                }
            } else {
                reportedCard = false
            }
            let box = view == .pair ? lower.offsetBy(dx: 0, dy: lower.height) : bounds
            if view != .main && view != .secondary { canvas = Self.fit(picture, in: box).composited(over: canvas) }
            if preview && !solo { phone = picture }
        }

        var result: CVPixelBuffer?
        let options: [CFString: Any] = [kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any],
                                        kCVPixelBufferMetalCompatibilityKey: true]
        guard CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA,
                                  options as CFDictionary, &result) == kCVReturnSuccess, let result else {
            reportFailure()
            return
        }
        let renderer = softwareRendering ? softwareContext : context
        renderer.render(canvas.cropped(to: bounds), to: result)
        guard dashboard.view == requested else { force = true; return }
        var local: CVPixelBuffer?
        if let phone, CVPixelBufferCreate(kCFAllocatorDefault, Int(full.width), Int(full.height),
                                         kCVPixelFormatType_32BGRA, options as CFDictionary, &local) == kCVReturnSuccess,
           let local {
            renderer.render(phone.cropped(to: full), to: local)
        }
        if phoneOnly {
            onPhoneFrame?(result, .instrument)
        } else {
            onFrame?(result, view, solo && overlay != nil, musicPanel, mirror, mapHit,
                     preview ? (solo ? result : local) : nil)
        }
        if browser && !phoneOnly {
            let key = force || view != previousView || now - lastKey >= 1
            encode(result, width: width, height: height, key: key, now: now)
        }
        previousView = view
        previousTrack = track
        previousCard = card?.revision
        if let drawing, drawing != previousDrawing { dashboard.didPresent(drawing) }
        previousDrawing = drawing
        previousMain = center
        previousCluster = clusterVideo
        previousPanel = rawPanel
        lastOutput = now
        force = false
    }

    private func resetEncoder() {
        encoderEpoch &+= 1
        encoder?.invalidate()
        encoder = nil
        lastKey = -.infinity
    }

    private func reportFailure() {
        if !failed { failed = true; onFailure?() }
    }

    private func encode(_ image: CVPixelBuffer, width: Int, height: Int, key: Bool, now: Double) {
        do {
            if encoder == nil {
                let epoch = encoderEpoch
                encoder = try H264Encoder(width: width, height: height, fps: 30, bitrate: 8_000_000,
                                          keyframeInterval: 30) { [weak self] result in
                    self?.worker.async { [weak self] in
                        guard let self, self.encoderEpoch == epoch,
                              (self.dashboard.view == .separate) == self.separateOutput else { return }
                        switch result {
                        case .success(let frame):
                            self.failed = false
                            self.onPacket?(frame.data)
                        case .failure(let error):
                            if case H264EncoderError.frameDropped = error {
                                self.force = true
                            } else {
                                self.resetEncoder()
                                self.reportFailure()
                            }
                        }
                    }
                }
            }
            try encoder?.encode(image, presentationTime: CMTime(seconds: now, preferredTimescale: 90000),
                                forceKeyframe: key)
            if key { lastKey = now }
        } catch {
            resetEncoder()
            reportFailure()
        }
    }
}


/// One asynchronous worker per active or warming scene. At most one render is outstanding
/// and a late result can never be shown for a different layout.
private final class LocalInstrumentScene: @unchecked Sendable {
    private let queue = DispatchQueue(label: "CarWithin.ultra.scene", qos: .userInitiated)
    private let lock = NSLock()
    private let theme: UltraTheme
    private var pending = false
    private var latestChoice: UltraSelection?
    private var latestPower = false
    private var image: CIImage?
    private var failed = false
    private var lastRequest = -Double.infinity

    // Confined to queue.
    private var current: UltraSelection?
    private var currentPower = false
    private var vm: UltraScene?
    private var began = 0.0
    private var published = false
    private var lastDrawing: UltraDashboard.Drawing?
    private var reportedInputs: [String]?
    private var lastReport = -Double.infinity
    private var refreshUntil = 0.0
    private var lastDraw = 0.0
    private var emptySince: Double?

    init(theme: UltraTheme) {
        self.theme = theme
    }

    func latest(_ drawing: UltraDashboard.Drawing, now: Double,
                log: ((String) -> Void)?, replacing: Bool = false) -> CIImage? {
        lock.lock()
        defer { lock.unlock() }
        let same = latestChoice == drawing.selection && latestPower == drawing.showsPower
        let cached = same ? image : nil
        guard !pending, !same || (!failed && now - lastRequest >= 0.075) else { return cached }
        pending = true
        lastRequest = now
        queue.async { [weak self] in
            guard let self else { return }
            autoreleasepool { self.update(drawing, log: log, replacing: replacing) }
        }
        return cached
    }

    private func update(_ drawing: UltraDashboard.Drawing, log: ((String) -> Void)?, replacing: Bool) {
        do {
            let result = try render(drawing, log: log)
            lock.withLock {
                if latestChoice != drawing.selection || latestPower != drawing.showsPower || result != nil { image = result }
                latestPower = drawing.showsPower
                latestChoice = drawing.selection
                failed = false
                pending = false
            }
        } catch {
            vm = nil
            current = nil
            let reason = (error as? UltraScene.Failure).map { String(describing: $0) } ?? "archive"
            log?(replacing ? CWL("主题切换失败（{1}），保留当前表盘。", [reason])
                           : CWL("本地合成自绘回退（{1}）。请检查原始 ZIP 和主题版本。", [reason]))
            lock.withLock {
                latestChoice = drawing.selection
                image = nil
                latestPower = drawing.showsPower
                failed = true
                pending = false
            }
        }
    }

    fileprivate func render(_ drawing: UltraDashboard.Drawing, log: ((String) -> Void)?,
                            warmup: Bool = false) throws -> CIImage? {
        let selection = drawing.selection
        if current != selection || currentPower != drawing.showsPower {
            vm = nil
            vm = try theme.openScene(selection, speedScale: drawing.speedScale, singlePower: drawing.showsPower)
            currentPower = drawing.showsPower
            current = selection
            published = false
            emptySince = nil
            began = ProcessInfo.processInfo.systemUptime
            refreshUntil = began + 3
        }
        guard let vm else { throw UltraScene.Failure.startup }
        let now = ProcessInfo.processInfo.systemUptime
        let layers = try vm.tick(now - began, drawing.values, dial: drawing.rightGauge, options: drawing.options)
        if warmup { return nil }
        // Startup initially produces only backing layers. Never replace a
        // usable dashboard with an empty or stalled animation.
        guard layers >= 8 else {
            if let emptySince, now - emptySince > 2 { throw UltraScene.Failure.paint }
            if emptySince == nil { emptySince = now }
            return nil
        }
        emptySince = nil
        if lastDrawing != drawing {
            lastDrawing = drawing
            refreshUntil = max(refreshUntil, now + 0.6)
        }
        if published && now > refreshUntil && now - lastDraw < 0.5 { return nil }
        let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let ctx = CGContext(data: nil, width: 1920, height: 720, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info)
        else { throw UltraScene.Failure.paint }
        ctx.translateBy(x: 0, y: 720)
        ctx.scaleBy(x: 1, y: -1)
        try vm.draw(in: ctx)
        let window = selection.layout.mapRect
        // MapsMedia uses the entire video as a background under persistent gauges.
        if window.width < 1920 || window.height < 720 {
            let localBounded = selection.layout.mapCornerRadius > 0
            if !localBounded { ctx.clear(window) }
        }
        // A nonempty layer tree can still be clipped down to a transparent
        // canvas. Check the BGRA alpha channel before replacing the fallback.
        ctx.flush()
        guard let pixels = ctx.data?.assumingMemoryBound(to: UInt8.self) else { throw UltraScene.Failure.paint }
        var coverage = 0
        for y in stride(from: 4, to: 720, by: 8) {
            let row = pixels.advanced(by: y * ctx.bytesPerRow)
            for x in stride(from: 4, to: 1920, by: 8) where row[x * 4 + 3] > 16 {
                coverage += 1
            }
            if coverage >= 32 { break }
        }
        guard coverage >= 32 else {
            if now - began < 2 { return nil }
            throw UltraScene.Failure.paint
        }
        UltraDashboard.drawInstruments(drawing, in: ctx, native: true)
        if let log, now - lastReport >= 3 {
            let v = drawing.values
            let flags = [v.kmh != nil, v.charge != nil, v.front != nil, v.rear != nil].map { $0 ? "1" : "0" }
            if flags != reportedInputs {
                reportedInputs = flags
                lastReport = now
                log(CWL("本地合成实时数据可用性，速度 {1}，电量映射油量 {2}，前轮胎压 {3}，后轮胎压 {4}。", flags))
            }
        }
        guard let cg = ctx.makeImage() else { throw UltraScene.Failure.paint }
        lastDraw = now
        if !published {
            log?(CWL("本地合成原厂 Luau 场景已出画，布局 {1}，配色 {2}，可见图层 {3}。",
                         [selection.layout.name, selection.palette.id, String(layers)]))
            published = true
        }
        return CIImage(cgImage: cg)
    }
}


/// A preview has a short-lived VM and synthetic readings. It never starts
/// location services, opens a projection, or sends a command to the phone.
actor UltraThemePreviewRenderer {
    static let shared = UltraThemePreviewRenderer()
    private let context = CIContext(options: [.cacheIntermediates: false])

    // The fixed 345×255 Bluetooth test image is not a scalable map. Reuse its
    // badges at their original proportions, drawing the roads for this viewport.
    private func previewMap(in rect: CGRect, visibleSize: CGSize) -> CIImage? {
        guard !rect.isEmpty, let art = UIImage(named: "carwithin_test_route")?.cgImage else { return nil }
        let route = UltraPreviewRoute(visibleSize)
        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        format.scale = 1
        let bitmap = UIGraphicsImageRenderer(size: rect.size, format: format).image { renderer in
            let ctx = renderer.cgContext
            let w = route.w, h = rect.height / route.scale, x = route.arrow.midX, y = route.bendY
            ctx.scaleBy(x: route.scale, y: route.scale)
            func color(_ hex: Int) -> UIColor {
                UIColor(red: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                        blue: CGFloat(hex & 255) / 255, alpha: 1)
            }
            func line(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat) {
                ctx.move(to: CGPoint(x: x1, y: y1))
                ctx.addLine(to: CGPoint(x: x2, y: y2))
                ctx.strokePath()
            }
            color(0x101b28).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.saveGState()
            ctx.translateBy(x: x, y: y)
            ctx.rotate(by: -26 * .pi / 180)
            ctx.translateBy(x: -x, y: -y)
            color(0x243343).setStroke()
            ctx.setLineWidth(7)
            let span = w + h
            for offset in stride(from: -span, to: span * 2, by: 58) {
                line(offset, -span, offset, span * 2)
                line(-span, offset, span * 2, offset)
            }
            ctx.restoreGState()
            color(0x344658).setStroke()
            ctx.setLineWidth(15)
            line(w * 0.78, -10, w * 0.63, h + 10)
            color(0x43566a).setStroke()
            ctx.setLineWidth(21)
            line(-10, y + 48, x, y)
            line(x - 16, -10, x, y)
            let path = UIBezierPath()
            path.move(to: CGPoint(x: x, y: h + 10))
            path.addLine(to: CGPoint(x: x, y: y + 18))
            path.addQuadCurve(to: CGPoint(x: x + 18, y: y), controlPoint: CGPoint(x: x, y: y))
            path.addLine(to: CGPoint(x: w + 10, y: y))
            for (tint, width) in [(0x42566b, 23), (0x071e33, 16), (0x49d4ef, 10)] {
                color(tint).setStroke()
                path.lineWidth = CGFloat(width)
                path.stroke()
            }
            let a = route.arrow
            let arrow = UIBezierPath()
            arrow.move(to: CGPoint(x: a.midX, y: a.minY))
            arrow.addLine(to: CGPoint(x: a.maxX, y: a.maxY))
            arrow.addLine(to: CGPoint(x: a.midX, y: a.maxY - 8))
            arrow.addLine(to: CGPoint(x: a.minX, y: a.maxY))
            arrow.close()
            arrow.lineJoinStyle = .round
            arrow.lineWidth = 6
            UIColor.white.setStroke()
            arrow.stroke()
            color(0x1285ff).setFill()
            arrow.fill()
            func badge(_ sx: CGFloat, _ sy: CGFloat, _ box: CGRect, _ radius: CGFloat) {
                let src = CGRect(origin: CGPoint(x: sx, y: sy), size: box.size)
                guard let badge = art.cropping(to: src) else { return }
                ctx.saveGState()
                UIBezierPath(roundedRect: box, cornerRadius: radius).addClip()
                UIImage(cgImage: badge).draw(in: box)
                ctx.restoreGState()
            }
            badge(12, 12, route.turn, 15)
            badge(263, 17, route.demo, 12)
            badge(286, 196, route.logo, 11)
        }
        guard let image = bitmap.cgImage else { return nil }
        return CIImage(cgImage: image).transformed(by: CGAffineTransform(translationX: rect.minX, y: rect.minY))
    }

    func snapshot(theme: UltraTheme, selection: UltraSelection,
                  options: UltraDisplayOptions, speedScale: UltraSpeedScale, output: CGSize) async -> (CGImage, Bool)? {
        guard !Task.isCancelled else { return nil }
        // Synthetic previews keep a fixed daytime icon; weather daylight never follows the theme.
        let values = UltraReadings(kmh: 42, charge: 86, range: 98, front: 2.3, rear: 2.4, powerWatts: 950,
                                    frontC: 9, rearC: 10, batteryC: 34, mosC: 38, weatherC: 17, weatherCode: 2,
                                    weatherIsDay: true)
        let drawing = UltraDashboard.Drawing(selection: selection, values: values, options: options, speedScale: speedScale)
        var plan = UltraPanel(selection.layout, output: output, options: options)
        if UltraMapSource.load() != .independent {
            plan.reserveNavigationEdges(source: plan.videoMap.size)
        }
        func snapshotImage(_ frame: CIImage) -> CGImage? {
            // The sample route above is always drawn on a dark basemap.
            let dials = UltraCompositor.arranged(frame, drawing: drawing, plan: plan, nightStrip: true)
            let rect = plan.ci(plan.videoMap)
            guard let map = previewMap(in: rect, visibleSize: plan.map.size) else {
                return context.createCGImage(dials, from: plan.canvas)
            }
            let picture = plan.media
                ? UltraCompositor.localMapsMediaPicture(map, plan: plan, overlay: dials)
                : UltraCompositor.roundedMap(map, rect: rect, radius: 0.092 * min(rect.width, rect.height),
                                             canvas: plan.canvas, over: dials)
            return context.createCGImage(picture, from: plan.canvas)
        }
        if theme.archiveID != nil {
            let instrument = LocalInstrumentScene(theme: theme)
            do {
                // Run the opening fade without rasterizing each intermediate frame.
                for step in 0..<36 {
                    if step > 0 { try await Task.sleep(nanoseconds: 33_000_000) }
                    try Task.checkCancellation()
                    if let frame = try instrument.render(drawing, log: nil, warmup: step < 21),
                       let image = snapshotImage(frame) {
                        return (image, true)
                    }
                }
            } catch { /* Use the same fallback as the live compositor. */ }
        }
        guard !Task.isCancelled, let frame = UltraDashboard.render(drawing, theme: theme),
              let image = snapshotImage(frame) else { return nil }
        return (image, false)
    }
}
