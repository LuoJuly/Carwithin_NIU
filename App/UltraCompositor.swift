import Foundation
import CoreGraphics
import CoreImage
import CoreMedia
import CoreVideo

/// Two independent prediction chains feed a bounded, latest-frame compositor.
/// Only the browser needs Annex B. Separate mode reuses the decoded main frame for the phone.
final class UltraCompositor: @unchecked Sendable {
    private let main = ClusterBluetoothDecoder()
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
    private var previousPhone: CVPixelBuffer?
    private var previousMain: CVPixelBuffer?
    private var previousCluster: CVPixelBuffer?
    private var previousView: UltraView?
    private var previousCard: UInt64?
    private var previousTrack: UltraTrack?
    private var musicCard = UltraMusicCard()
    private var previousDrawing: UltraDashboard.Drawing?
    private var overlay: CIImage?
    private var scene: ManagedInstrumentScene?
    private var previousScene: CIImage?
    private var previousSource: UltraOverlaySource?
    private var recovery = UltraManagedFallback()
    private var recovering = false
    private var mapRecovery = UltraManagedMapRecovery()
    private var mapSwitch = UltraMapSwitch()
    private var nextSwitchProbe: TimeInterval = 0
    private var dock = UltraMainDock()
    private var nextDockProbe: TimeInterval = 0
    private var mirrored = false
    private var lastDock: UltraMainDock.Match?
    var onSceneStatus: ((String) -> Void)?
    var onMapRecovery: ((UltraManagedMapRecovery.Decision) -> Void)?
    var onCenterFrame: ((Double?, UltraCenterSample?) -> Void)? {
        didSet {
            main.centerPicture = { [weak self] buffer, seconds in
                guard let self else { return }
                let now = ProcessInfo.processInfo.systemUptime
                let measure = self.probeLock.withLock { () -> Bool in
                    guard now - self.lastProbe >= 0.6 else { return false }
                    self.lastProbe = now
                    return true
                }
                self.onCenterFrame?(seconds, measure ? Self.sample(buffer) : nil)
            }
        }
    }
    private let probeLock = NSLock()
    private var lastProbe = -Double.infinity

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
    private var nextMapProbe: TimeInterval = 0
    private var lastMapReport: String?

    // Sample pre-composition video 111 only. Never replace map pixels. The
    // pure policy decides whether sustained measured near-black needs recovery.
    private func inspectMap(_ panel: CVPixelBuffer?, layout: UltraLayout, view: UltraView,
                            mode: CarPlayClusterMode, synchronized: Bool, active: Bool,
                            musicVisible: Bool, now: TimeInterval) {
        guard now >= nextMapProbe else { return }
        nextMapProbe = now + 2
        let zone = layout.mapRect
        let size = "\(Int(zone.minX)),\(Int(zone.minY)) \(Int(zone.width))×\(Int(zone.height))"
        var source = "—", luminance = "—", condition = "no-frame"
        var observation = UltraManagedMapRecovery.Observation.missing
        if let panel {
            let w = CVPixelBufferGetWidth(panel), h = CVPixelBufferGetHeight(panel)
            source = "\(w)×\(h)"
            let region: CGRect? = w == 1920 && h == 720 ? zone : nil
            if let probe = Self.sample(panel, region: region) {
                luminance = "\(probe.minimum)…\(probe.maximum)"
                condition = probe.blank ? "flat" : "varied"
                observation = probe.nearBlack ? .nearBlack : .other
            } else {
                condition = "unmeasured"
            }
        }
        let decision = mapRecovery.evaluate(at: now, attempt: dashboard.attempt, view: view,
                                            mode: mode, layout: layout, synchronized: synchronized,
                                            observation: observation, active: active,
                                            musicVisible: musicVisible)
        dashboard.updateManagedMapRecoveryGeneration(mapRecovery.generation)
        if let decision {
            // Keep requesting the native map, but don't tear down a working
            // primary stream when smart mode is already showing it.
            if decision.action != .switchLocal || !mirrored { onMapRecovery?(decision) }
        }
        let key = [layout.name, size, source, condition].joined(separator: "/")
        guard lastMapReport != key else { return }
        lastMapReport = key
        onSceneStatus?(CWL("Ultra 111 地图采样，布局 {1}，窗口 {2}，视频 {3}，亮度 {4}，状态 {5}。",
                           [layout.name, size, source, luminance, condition]))
    }

    private func cancelMapRecovery() {
        let before = mapRecovery.generation
        mapRecovery.cancel()
        if mapRecovery.generation != before {
            dashboard.updateManagedMapRecoveryGeneration(mapRecovery.generation)
        }
    }

    private var force = true
    private var failed = false
    // Set once before start. Output callbacks run off the media queue.
    var onPhoneFrame: ((CVPixelBuffer) -> Void)?
    var onFrame: ((CVPixelBuffer, UltraView, Bool, UltraMusicPanel?, Bool) -> Void)?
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
            previousTrack = nil
            musicCard = UltraMusicCard()
            overlay = nil
            scene = nil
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
        refresh()
    }

    private func fit(_ image: CIImage, in box: CGRect) -> CIImage {
        let scale = min(box.width / image.extent.width, box.height / image.extent.height)
        let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return scaled.transformed(by: CGAffineTransform(translationX: box.midX - scaled.extent.midX,
                                                        y: box.midY - scaled.extent.midY))
    }

    // Local bounded windows: aspect-fit the clamped map with deliberate
    // letterboxing; sub-pixel matches extend to the exact window to avoid a seam.
    private static func localWindowMap(_ map: CIImage, in video: CGRect, canvas: CGRect) -> CIImage {
        let extent = map.extent
        guard extent.width > 0, extent.height > 0, video.width > 0, video.height > 0 else {
            return CIImage(color: .black).cropped(to: canvas)
        }
        let scale = min(video.width / extent.width, video.height / extent.height)
        let width = extent.width * scale, height = extent.height * scale
        let fitted = CGRect(x: video.midX - width / 2, y: video.midY - height / 2,
                            width: width, height: height)
        let crop = abs(width - video.width) <= 1 && abs(height - video.height) <= 1 ? video : fitted
        let scaled = map.clampedToExtent()
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .transformed(by: CGAffineTransform(translationX: video.midX - extent.midX * scale,
                                               y: video.midY - extent.midY * scale))
        return scaled.cropped(to: crop).composited(over: CIImage(color: .black)).cropped(to: canvas)
    }

    // Local composition only: one antialiased rounded window in final scene
    // coordinates, blended over the intact theme scene (or transparent full).
    private static func roundedMap(_ picture: CIImage, rect: CGRect, radius: CGFloat,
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

    private static func color(_ hex: UInt32) -> CIColor {
        CIColor(red: CGFloat((hex >> 16) & 0xff) / 255,
                green: CGFloat((hex >> 8) & 0xff) / 255,
                blue: CGFloat(hex & 0xff) / 255,
                alpha: 1)
    }

    // Local composition only: MapsMedia reserves the opaque bottom strip for
    // gauges and fits the whole map into the upper box without stretching or
    // cropping, filling any aspect-fit gaps with subdued non-black padding.
    private func localMapsMediaPicture(_ map: CIImage, geometry: UltraLayout.LocalMapsMedia,
                                       canvas: CGRect) -> CIImage {
        let fitted = fit(map, in: geometry.mapBox)
        let mapArea = CIImage(color: Self.color(geometry.paddingColor)).cropped(to: geometry.mapBox)
        let mapPicture = fitted.composited(over: mapArea).cropped(to: geometry.mapBox)
        let strip = CIImage(color: Self.color(geometry.stripColor)).cropped(to: geometry.strip)
        return mapPicture.composited(over: strip).cropped(to: canvas)
    }

    private func wantsMain(_ panel: CVPixelBuffer?, layout: UltraLayout, now: TimeInterval) -> Bool {
        switch dashboard.mapSource {
        case .factory: return false
        case .main: return true
        case .smart: break
        }
        if now >= nextSwitchProbe {
            nextSwitchProbe = now + 0.5
            var usable: Bool? = false
            if let panel, let decoded = instrumentDecodedAt, now - decoded < 8 {
                let native = dashboard.attempt == .managed && CVPixelBufferGetWidth(panel) == 1920 &&
                    CVPixelBufferGetHeight(panel) == 720
                usable = Self.sample(panel, region: native ? layout.mapRect : nil).map { !$0.nearBlack }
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

    private func render() {
        let center = main.frame, panel = instruments.frame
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
        if requested == .separate {
            if let center, previousPhone !== center || now - lastPhoneOutput >= 1 {
                onPhoneFrame?(center)
                previousPhone = center
                lastPhoneOutput = now
            }
        } else {
            previousPhone = nil
        }
        var drawing = requested == .main ? nil : dashboard.drawing
        let candidate = requested != .main && dashboard.attempt == .managed ? dashboard.selection : nil
        let synchronized = drawing != nil
        let fallback = recovery.active(at: now, eligible: candidate != nil, synchronized: drawing != nil,
                                       main: center != nil, cluster: panel != nil)
        if fallback != recovering {
            recovering = fallback
            if fallback, let candidate {
                onSceneStatus?(CWL("DPManaged 本机接管仪表，布局 {1}，同步 {2}，视频 111 {3}。继续等待手机。",
                                   [candidate.layout.name, drawing == nil ? "0" : "1", panel == nil ? "0" : "1"]))
            } else if drawing != nil && panel != nil && candidate != nil {
                onSceneStatus?(CWL("DPManaged 仪表同步和视频已就绪，结束本机接管。"))
            }
        }
        if fallback, drawing == nil, let candidate {
            drawing = dashboard.drawing(for: candidate)
        }
        // Warm the scene in parallel with the phone handshake. Keep live video
        // visible, but do not publish the warmup as a synchronized instrument.
        // Local composition uses the same worker with its own selection.
        let sceneChoice = dashboard.attempt.sceneSelection(
            requested, managed: candidate, local: drawing?.selection,
            hasArchive: dashboard.theme?.archiveID != nil)
        var native: CIImage?
        var failedScene = false
        if let sceneChoice, let theme = dashboard.theme {
            if scene == nil { scene = ManagedInstrumentScene(theme: theme, attempt: dashboard.attempt) }
            let input = drawing ?? dashboard.drawing(for: sceneChoice)
            if let result = scene?.latest(input, now: now, log: onSceneStatus) {
                native = result.frame
                failedScene = result.failed
            }
        } else if scene != nil {
            scene = nil
        }
        let source = UltraOverlaySource.resolve(attempt: dashboard.attempt,
                                                frame: native != nil, failed: failedScene)
        let local = dashboard.attempt == .local && drawing != nil
        let currentTrack = requested == .main || drawing == nil ? nil : cluster.currentTrack()
        let mayMirror = dashboard.mapSource != .factory && requested != .main && center != nil && drawing != nil &&
            (dashboard.mapSource == .main || UltraManagedMapRecovery.mapMode(cluster.mode)) &&
            currentTrack == nil
        let mirror: Bool
        if mayMirror, let drawing {
            mirror = wantsMain(panel, layout: drawing.selection.layout, now: now)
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
            nextDockProbe = 0
            onSceneStatus?(mirror ? CWL("Ultra 仪表地图切换到主屏 110。") : CWL("Ultra 仪表已停止使用主屏导航。"))
        }
        if mirror, let center, now >= nextDockProbe {
            nextDockProbe = now + 0.5
            probeDock(center)
            if lastDock != dock.confirmed {
                lastDock = dock.confirmed
                force = true
                onSceneStatus?(CWL("Ultra 主屏导航裁切宽度或高度为 {1} 像素。", [String(lastDock?.pixels ?? 0)]))
            }
        }
        let hasPanel = mirror || panel != nil || (fallback && source != .waiting)
        guard let view = dashboard.attempt.resolvedView(requested, main: center != nil, cluster: hasPanel,
                                                        hasLayout: drawing != nil) else {
            cancelMapRecovery()
            return
        }
        let track = view == .main ? nil : currentTrack
        let musicVisible = track != nil
        if let candidate, view != .main, !musicVisible {
            inspectMap(panel, layout: candidate.layout, view: view, mode: cluster.mode,
                       synchronized: synchronized, active: !inactive, musicVisible: musicVisible, now: now)
        } else {
            cancelMapRecovery()
        }
        let factoryFallback = local && view != .separate && dashboard.mapSource == .factory
        let clusterVideo = mirror ? center : (panel ?? (factoryFallback ? center : nil))
        let card = view == .main || track != nil ? nil : cluster.layer()
        let changed = previousView != view || drawing != previousDrawing ||
                      previousScene !== native || previousSource != source
        guard force || changed || track != previousTrack || previousCard != card?.revision ||
              ((view == .main || view == .pair) && previousMain !== center) || (view != .main && previousCluster !== clusterVideo) ||
              now - lastOutput >= 1 else { return }

        let compact = view == .pair && !browser
        let width = compact ? 1280 : 1920, height = compact ? 960 : 720
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let pairWidth: CGFloat = browser ? 960 : 1280
        let lower = CGRect(x: bounds.midX - pairWidth / 2, y: 0, width: pairWidth, height: bounds.height / 2)
        let full = CGRect(x: 0, y: 0, width: 1920, height: 720)
        var canvas = CIImage(color: .black).cropped(to: bounds)
        if view == .main || view == .pair, let center {
            let box = view == .pair ? lower : bounds
            canvas = fit(CIImage(cvPixelBuffer: center), in: box).composited(over: canvas)
        }
        if changed {
            switch source {
            case .factory: overlay = drawing == nil ? nil : native
            case .local: overlay = drawing.flatMap { dashboard.render($0) }
            case .waiting: overlay = nil
            }
            previousSource = source
            previousScene = native
        }
        var musicPanel: UltraMusicPanel?
        if view != .main, clusterVideo != nil || fallback || local {
            var map = clusterVideo.map { CIImage(cvPixelBuffer: $0) } ?? CIImage(color: .black).cropped(to: full)
            if mirror, let cut = dock.confirmed {
                map = map.cropped(to: cut.crop(map.extent))
            } else if !mirror, local, panel != nil, let drawing {
                let crop = drawing.selection.layout.localMapCrop(map.extent, mode: cluster.mode)
                if crop != map.extent { map = map.cropped(to: crop) }
            }
            var video = full
            if let drawing {
                let zone = drawing.selection.layout.mapRect
                video = CGRect(x: zone.minX, y: 720 - zone.maxY, width: zone.width, height: zone.height)
            }
            let localMaps = (local || mirror) ? drawing?.selection.layout.localMapsMedia : nil
            let mapRadius = drawing?.selection.layout.mapCornerRadius ?? 0
            if let localMaps { video = localMaps.mapBox }
            // Full-size phone layers already have the map positioned by uiSync.
            // A zone-sized layer instead needs placement in the package's coordinates.
            let target = !local && !mirror && map.extent.size == full.size ? full : video
            // Local bounded windows use one rounded mask over the intact scene;
            // music that fills the window becomes that mask's opaque source.
            let localBounded = (local || mirror) && mapRadius > 0
            let music = musicCard.image(for: track, in: video, outerRadius: mapRadius,
                                        opaqueFill: localBounded)
            if let music { musicPanel = UltraMusicPanel(extent: music.extent) }
            let musicFillsWindow = localBounded && music?.extent == video
            var picture: CIImage
            if let localMaps {
                picture = localMapsMediaPicture(map, geometry: localMaps, canvas: full)
            } else if localBounded {
                let source: CIImage
                if musicFillsWindow, let music {
                    source = music
                } else {
                    source = Self.localWindowMap(map, in: video, canvas: full)
                }
                picture = Self.roundedMap(source, rect: video, radius: mapRadius, canvas: full,
                                          over: overlay)
            } else {
                picture = fit(map, in: target).composited(over: CIImage(color: .black)).cropped(to: full)
            }
            if !localBounded, let overlay { picture = overlay.composited(over: picture) }
            if let music, !musicFillsWindow {
                picture = music.composited(over: picture)
            } else if let card {
                picture = card.composite(over: picture, in: video)
            }
            let box = view == .pair ? lower.offsetBy(dx: 0, dy: lower.height) : bounds
            canvas = fit(picture, in: box).composited(over: canvas)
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
        onFrame?(result, view, drawing != nil && overlay != nil, musicPanel, mirror)
        if browser {
            let key = force || view != previousView || now - lastKey >= 1
            encode(result, width: width, height: height, key: key, now: now)
        }
        previousView = view
        previousTrack = track
        previousCard = card?.revision
        previousDrawing = drawing
        previousMain = center
        previousCluster = clusterVideo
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


/// The live compositor's single scene worker. At most one render is outstanding
/// and a late result can never be shown for a different layout.
private final class ManagedInstrumentScene: @unchecked Sendable {
    private let queue = DispatchQueue(label: "CarWithin.ultra.scene", qos: .userInitiated)
    private let lock = NSLock()
    private let theme: UltraTheme
    private let attempt: UltraAttempt
    private var pending = false
    private var latestChoice: UltraSelection?
    private var image: CIImage?
    private var failed = false
    private var lastRequest = -Double.infinity

    // Confined to queue.
    private var current: UltraSelection?
    private var vm: UltraScene?
    private var began = 0.0
    private var published = false
    private var lastDrawing: UltraDashboard.Drawing?
    private var reportedInputs: [String]?
    private var lastReport = -Double.infinity
    private var refreshUntil = 0.0
    private var lastDraw = 0.0
    private var emptySince: Double?

    init(theme: UltraTheme, attempt: UltraAttempt) {
        self.theme = theme
        self.attempt = attempt
    }

    func latest(_ drawing: UltraDashboard.Drawing, now: Double,
                log: ((String) -> Void)?) -> (frame: CIImage?, failed: Bool) {
        lock.lock()
        defer { lock.unlock() }
        let same = latestChoice == drawing.selection
        let cached = (frame: same ? image : nil, failed: same && failed)
        guard !pending, !same || (!failed && now - lastRequest >= 0.075) else { return cached }
        pending = true
        lastRequest = now
        queue.async { [weak self] in
            guard let self else { return }
            autoreleasepool { self.update(drawing, log: log) }
        }
        return cached
    }

    private func update(_ drawing: UltraDashboard.Drawing, log: ((String) -> Void)?) {
        do {
            let result = try render(drawing, log: log)
            lock.withLock {
                if latestChoice != drawing.selection || result != nil { image = result }
                latestChoice = drawing.selection
                failed = false
                pending = false
            }
        } catch {
            vm = nil
            current = nil
            let reason = (error as? UltraScene.Failure).map { String(describing: $0) } ?? "archive"
            let message: String
            if attempt == .local {
                message = CWL("本地合成自绘回退（{1}）。请检查原始 ZIP 和主题版本。", [reason])
            } else {
                message = CWL("DPManaged 自绘回退（{1}）。请检查原始 ZIP 和主题版本。", [reason])
            }
            log?(message)
            lock.withLock {
                latestChoice = drawing.selection
                image = nil
                failed = true
                pending = false
            }
        }
    }

    fileprivate func render(_ drawing: UltraDashboard.Drawing, log: ((String) -> Void)?,
                            warmup: Bool = false) throws -> CIImage? {
        let selection = drawing.selection
        if current != selection {
            vm = nil
            vm = try theme.openScene(selection, speedScale: drawing.speedScale)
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
            // Local bounded windows keep the theme scene intact as the backdrop
            // for the compositor's one rounded mask. Native DPManaged and other
            // windows keep their rectangular clear.
            let localBounded = attempt == .local && selection.layout.mapCornerRadius > 0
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
                if attempt == .local {
                    log(CWL("本地合成实时数据可用性，速度 {1}，电量映射油量 {2}，前轮胎压 {3}，后轮胎压 {4}。", flags))
                } else {
                    log(CWL("DPManaged 实时数据可用性，速度 {1}，电量映射油量 {2}，前轮胎压 {3}，后轮胎压 {4}。", flags))
                }
            }
        }
        guard let cg = ctx.makeImage() else { throw UltraScene.Failure.paint }
        lastDraw = now
        if !published {
            if attempt == .local {
                log?(CWL("本地合成原厂 Luau 场景已出画，布局 {1}，配色 {2}，可见图层 {3}。",
                         [selection.layout.name, selection.palette.id, String(layers)]))
            } else {
                log?(CWL("DPManaged 原厂 Luau 场景已出画，布局 {1}，配色 {2}，可见图层 {3}。",
                         [selection.layout.name, selection.palette.id, String(layers)]))
            }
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

    func snapshot(theme: UltraTheme, selection: UltraSelection,
                  options: UltraDisplayOptions, speedScale: UltraSpeedScale) async -> (CGImage, Bool)? {
        guard !Task.isCancelled else { return nil }
        // Synthetic previews keep a fixed daytime icon; weather daylight never follows the theme.
        let values = UltraReadings(kmh: 42, charge: 86, range: 98, front: 2.3, rear: 2.4, powerWatts: 950,
                                    frontC: 24, rearC: 32, batteryC: 34, mosC: 38, weatherC: 17, weatherCode: 2,
                                    weatherIsDay: true)
        let drawing = UltraDashboard.Drawing(selection: selection, values: values, options: options, speedScale: speedScale)
        if theme.archiveID != nil {
            // Preview never emits live diagnostics; the verified scene is shared by both startup modes.
            let instrument = ManagedInstrumentScene(theme: theme, attempt: .local)
            do {
                // Run the opening fade without rasterizing each intermediate frame.
                for step in 0..<36 {
                    if step > 0 { try await Task.sleep(nanoseconds: 33_000_000) }
                    try Task.checkCancellation()
                    if let frame = try instrument.render(drawing, log: nil, warmup: step < 21),
                       let image = frame.cgImage ?? context.createCGImage(frame, from: frame.extent) {
                        return (image, true)
                    }
                }
            } catch { /* Use the same fallback as the live compositor. */ }
        }
        guard !Task.isCancelled, let frame = UltraDashboard.render(drawing, theme: theme),
              let image = frame.cgImage ?? context.createCGImage(frame, from: frame.extent) else { return nil }
        return (image, false)
    }
}
