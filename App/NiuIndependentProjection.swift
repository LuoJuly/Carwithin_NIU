import CoreImage
import CoreLocation
import MapKit
import ReplayKit
import UIKit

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
    var currentStatus: String { producer.statusText }

    func latestFrame() -> CVPixelBuffer? { producer.latestFrame() }

    /// 只启动来源并推送真实帧；不会自行开启 CarPlay 或 BLE 授权。
    @discardableResult
    func start(mode: NiuProjectionSourceMode, channel: OutputChannel, targetSize: CGSize,
               wifiConfiguration: NiuBroadcastWifiConfiguration? = nil) -> Bool {
        guard mode.isIndependent else {
            stop()
            return false
        }
        stop()
        activeMode = mode
        self.channel = channel
        let token = UUID()
        generation = token
        if mode == .phoneScreen {
            guard let defaults = NiuBroadcastSharedStore.ensureSharedDefaults() else {
                handleStatus("无法访问 App Group 共享容器：请使用包含 App Groups 授权的签名安装，并先打开一次 App。")
                handlePreview(nil, "无法访问 App Group 共享容器：请使用包含 App Groups 授权的签名安装，并先打开一次 App。")
                return false
            }
            _ = NiuBroadcastSharedStore.rotateSession(defaults: defaults)
            if let wifiConfiguration {
                NiuBroadcastSharedStore.save(configuration: wifiConfiguration, defaults: defaults)
            } else {
                defaults.removeObject(forKey: NiuBroadcastSharedStore.configKey)
            }
            NiuBroadcastSharedStore.save(status: NiuBroadcastStatus(state: "waiting",
                message: "等待在系统屏幕直播中选择 CarWithin", updatedAt: clock(), frames: 0), defaults: defaults)
        }
        producer.start(mode: mode, targetSize: targetSize)
        return true
    }

    func stop(reason: String? = nil) {
        generation = UUID()
        let wasPhoneScreen = activeMode == .phoneScreen && producer.isRunning
        let wasIndependent = activeMode.isIndependent
        activeMode = .carPlay
        channel = .preview
        if wasPhoneScreen, let defaults = NiuBroadcastSharedStore.sharedDefaults() {
            // 显式停止：通知扩展结束并撤销旧配置/端口，返回后不自动恢复旧直播。
            NiuBroadcastSharedStore.requestStop(defaults: defaults)
            defaults.removeObject(forKey: NiuBroadcastSharedStore.statusKey)
        }
        producer.stop()
        if let reason, wasIndependent {
            handleStatus(reason)
            handlePreview(nil, reason)
        } else if wasIndependent {
            handleStatus("独立投屏已停止")
            handlePreview(nil, "独立投屏已停止")
        }
    }

    /// BLE 画面请求由控制器按需调用；只在独立来源运行且帧仍新鲜时返回真实帧。
    func freshFrameForBLE(maxAge: TimeInterval = 3.0) -> CVPixelBuffer? {
        guard isRunningIndependent, producer.hasFreshFrame(now: clock(), maxAge: maxAge) else { return nil }
        return producer.latestFrame()
    }

    private func handleFrame(_ buffer: CVPixelBuffer) {
        let token = generation
        guard activeMode.isIndependent, producer.isRunning else { return }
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

// MARK: - 来源帧生产者（定位、地图、仪表、整屏回环）

final class NiuIndependentSourceProducer: NSObject, CLLocationManagerDelegate {
    private let lock = NSLock()
    private let renderQueue = DispatchQueue(label: "CarWithin.niu.independent.render", qos: .userInitiated)
    private let ciContext = CIContext(options: [.cacheIntermediates: false])
    private var latestBuffer: CVPixelBuffer?
    private var latestBufferAt: TimeInterval = 0
    private var generation = UUID()
    private var mode: NiuProjectionSourceMode = .carPlay
    private var targetSize = CGSize(width: 345, height: 255)
    private var running = false

    private let locationManager = CLLocationManager()
    private let rideTracker = NiuRideTracker()
    private var latestLocation: CLLocation?
    private var locationAuthorized = false
    private var mapTimer: DispatchSourceTimer?
    private var dashboardTimer: DispatchSourceTimer?
    private var snapshotInFlight = false
    private var activeSnapshotter: MKMapSnapshotter?
    private var mapRequestGeneration = 0
    private var mapBackoff: TimeInterval = 0
    private var nextMapAttemptAt: TimeInterval = 0
    private var lastSnapshotLocation: CLLocation?
    private var lastSnapshotWasRoute = false
    private var lastSnapshotBuffer: CVPixelBuffer?
    private var route: MKRoute?
    private var destination: MKMapItem?
    private var destinationRequestGeneration = 0
    private var routeAttempted = false
    private var routeInFlight = false
    private var activeSearch: MKLocalSearch?
    private var activeDirections: MKDirections?
    private var lastRouteStatus: String?
    private var screenClient: NiuScreenLoopbackClient?
    private var screenSession: UUID?
    private var screenTimer: DispatchSourceTimer?
    private var screenInFlight = false
    private var screenHadFrame = false
    private var screenLastFrameAt: TimeInterval = 0
    private var screenStatusMessage = ""
    private var screenLastSequence: UInt32?
    private var lastBroadcastProblem: String?
    private var lastBroadcastProblemAt: TimeInterval = -.infinity
    private var lastScreenNotifiedStatus = ""
    private var latestAcceptedLocationTimestamp: TimeInterval = 0

    var onFrame: ((CVPixelBuffer) -> Void)?
    var onPreviewImage: ((UIImage?, String) -> Void)?
    var onStatus: ((String) -> Void)?
    private(set) var statusText = "等待启动独立来源"
    var clock: () -> TimeInterval = { Date().timeIntervalSince1970 }

    override init() {
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBest
        locationManager.distanceFilter = 2
        locationManager.activityType = .automotiveNavigation
    }

    var isRunning: Bool { lock.withLock { running } }

    func latestFrame() -> CVPixelBuffer? {
        lock.withLock { latestBuffer }
    }

    func hasFreshFrame(now: TimeInterval, maxAge: TimeInterval) -> Bool {
        lock.withLock { latestBuffer != nil && now - latestBufferAt <= maxAge }
    }

    func start(mode: NiuProjectionSourceMode, targetSize: CGSize) {
        stopInternal(notify: false)
        guard mode.isIndependent else { return }
        let token = UUID()
        generation = token
        self.mode = mode
        self.targetSize = CGSize(width: max(64, targetSize.width.rounded()),
                                 height: max(64, targetSize.height.rounded()))
        lock.withLock {
            running = true
            latestBuffer = nil
            latestBufferAt = 0
        }
        switch mode {
        case .phoneScreen:
            startScreenRelay(token: token)
        case .liveMap:
            rideTracker.start(at: clock())
            startLocationUpdates()
            startMapTimer(token: token)
            publishStatus("正在等待真实 GPS 定位与地图快照…")
        case .rideDashboard:
            rideTracker.start(at: clock())
            startLocationUpdates()
            startDashboardTimer(token: token)
            publishStatus("正在等待真实 GPS 定位…")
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
        screenTimer?.cancel(); screenTimer = nil
        locationManager.stopUpdatingLocation()
        snapshotInFlight = false
        activeSnapshotter?.cancel(); activeSnapshotter = nil
        mapRequestGeneration += 1
        activeSearch?.cancel(); activeSearch = nil
        activeDirections?.cancel(); activeDirections = nil
        destinationRequestGeneration += 1
        routeInFlight = false
        routeAttempted = false
        screenInFlight = false
        screenClient = nil
        screenSession = nil
        screenHadFrame = false
        screenLastSequence = nil
        lastBroadcastProblem = nil
        lastBroadcastProblemAt = -.infinity
        lastScreenNotifiedStatus = ""
        latestAcceptedLocationTimestamp = 0
        route = nil
        destination = nil
        routeSummaryText = nil
        lastSnapshotLocation = nil
        lastSnapshotWasRoute = false
        lastSnapshotBuffer = nil
        lastMapRenderAt = 0
        nextMapAttemptAt = 0
        mapBackoff = 0
        lastRouteStatus = nil
        latestLocation = nil
        rideTracker.reset()
        mode = .carPlay
        if notify && wasRunning {
            publishStatus("独立投屏已停止")
            emitPreview(nil, "独立投屏已停止")
        }
    }

    // MARK: 状态与预览

    private func publishStatus(_ text: String) {
        statusText = text
        onStatus?(text)
        let image = latestImageFromBuffer()
        onPreviewImage?(image, text)
    }

    private func emitPreview(_ image: UIImage?, _ text: String) {
        onPreviewImage?(image, text)
    }

    private func latestImageFromBuffer() -> UIImage? {
        guard let buffer = latestFrame() else { return nil }
        let ciImage = CIImage(cvPixelBuffer: buffer)
        guard let cgImage = ciContext.createCGImage(ciImage, from: ciImage.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }

    private func deliver(_ buffer: CVPixelBuffer) {
        guard isRunning else { return }
        lock.withLock {
            latestBuffer = buffer
            latestBufferAt = clock()
        }
        let image = latestImageFromBuffer()
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isRunning else { return }
            self.onFrame?(buffer)
            self.onPreviewImage?(image, self.statusText)
        }
    }

    // MARK: 手机整屏（ReplayKit 扩展帧，经认证的本机回环读取）

    private func startScreenRelay(token: UUID) {
        guard let defaults = NiuBroadcastSharedStore.sharedDefaults(),
              let current = NiuBroadcastSharedStore.currentSession(defaults: defaults) else {
            publishStatus("无法读取手机整屏会话：请确认签名包含 App Groups 授权。")
            return
        }
        screenSession = current.session
        screenClient = NiuScreenLoopbackClient(secret: current.secret, sessionID: current.session)
        screenLastFrameAt = clock()
        screenLastSequence = nil
        lastBroadcastProblem = nil
        lastBroadcastProblemAt = -.infinity
        lastScreenNotifiedStatus = ""
        publishStatus("等待 iPhone 屏幕直播帧…请在系统「屏幕录制」中选择 CarWithin 直播。")
        emitPreview(nil, statusText)
        let timer = DispatchSource.makeTimerSource(queue: renderQueue)
        timer.schedule(deadline: .now() + 0.1, repeating: .milliseconds(90), leeway: .milliseconds(15))
        timer.setEventHandler { [weak self] in self?.pollScreen(token: token) }
        timer.resume()
        screenTimer = timer
    }

    private func notifyScreenStatusIfChanged(_ status: String, token: UUID) {
        guard status != lastScreenNotifiedStatus else { return }
        lastScreenNotifiedStatus = status
        statusText = status
        DispatchQueue.main.async { [weak self] in
            guard let self, token == self.generation, self.isRunning, self.mode == .phoneScreen else { return }
            self.onStatus?(status)
        }
    }

    private func pollScreen(token: UUID) {
        guard token == generation, isRunning, mode == .phoneScreen else { return }
        guard !screenInFlight else { return }
        screenInFlight = true
        defer { screenInFlight = false }
        guard let defaults = NiuBroadcastSharedStore.sharedDefaults() else { return }
        let now = clock()
        // 读取扩展报告的传输/签名状态；Wi-Fi 失败不能被后续回环预览覆盖。
        if let broadcastStatus = NiuBroadcastSharedStore.loadStatus(defaults: defaults) {
            let age = now - broadcastStatus.updatedAt
            if age >= 0, age < 30 {
                if broadcastStatus.isFailure, !broadcastStatus.message.isEmpty {
                    lastBroadcastProblem = broadcastStatus.message
                    lastBroadcastProblemAt = now
                } else if broadcastStatus.state == "live" || broadcastStatus.state == "waiting" || broadcastStatus.state == "stopped" {
                    lastBroadcastProblem = nil
                }
            }
        }
        let extensionProblem: String? = lastBroadcastProblem.flatMap { now - lastBroadcastProblemAt < 30 ? $0 : nil }
        guard let port = NiuBroadcastSharedStore.loadPort(defaults: defaults),
              let client = screenClient else {
            if screenHadFrame || now - screenLastFrameAt > 2.5 {
                screenHadFrame = false
                screenLastSequence = nil
                lock.withLock { latestBuffer = nil; latestBufferAt = 0 }
                let base = "手机整屏直播未运行：请打开系统屏幕录制选择 CarWithin 直播（不保持后台时请停留本页）。"
                let status = extensionProblem.map { "\($0)（直播已停止或不可用）" } ?? base
                notifyScreenStatusIfChanged(status, token: token)
                emitPreview(nil, status)
            }
            return
        }
        guard let decoded = client.fetch(port: port) else {
            if let extensionProblem {
                notifyScreenStatusIfChanged("手机整屏：\(extensionProblem)", token: token)
            }
            if screenHadFrame && now - screenLastFrameAt > 2.5 {
                screenHadFrame = false
                screenLastSequence = nil
                lock.withLock { latestBuffer = nil; latestBufferAt = 0 }
                let status = extensionProblem.map { "手机整屏：\($0)" } ?? "手机整屏直播画面中断，等待新的屏幕帧…"
                notifyScreenStatusIfChanged(status, token: token)
                emitPreview(nil, status)
            }
            return
        }
        // 取消/停止/切换来源后丢弃迟到结果。
        guard token == generation, isRunning, mode == .phoneScreen else { return }
        // 拒绝超过 3 秒的旧帧、时间戳缺失/异常的帧与重复序号，避免旧图重新冒充实时画面。
        let header = decoded.header
        guard header.timestampMilliseconds > 0 else {
            notifyScreenStatusIfChanged("手机整屏帧缺少有效时间戳，已丢弃。", token: token)
            return
        }
        let frameEpoch = Double(header.timestampMilliseconds) / 1000
        let frameAge = now - frameEpoch
        guard frameAge >= -2, frameAge <= 3 else {
            let status = "手机整屏帧已过期（\(String(format: "%.1f", max(0, frameAge))) 秒前），已丢弃并等待新帧。"
            if screenHadFrame && now - screenLastFrameAt > 2.5 {
                screenHadFrame = false
                screenLastSequence = nil
                lock.withLock { latestBuffer = nil; latestBufferAt = 0 }
                emitPreview(nil, status)
            }
            notifyScreenStatusIfChanged(status, token: token)
            return
        }
        if let last = screenLastSequence, last == header.sequence { return }
        guard let cgImage = UIImage(data: decoded.jpegData)?.cgImage else { return }
        let width = Int(targetSize.width), height = Int(targetSize.height)
        guard let buffer = NiuPixelBufferRenderer.render(image: cgImage, width: width, height: height) else {
            notifyScreenStatusIfChanged("无法转换手机整屏画面（内存不足）。", token: token)
            return
        }
        screenLastSequence = header.sequence
        screenHadFrame = true
        screenLastFrameAt = now
        let baseStatus = "手机整屏直播中 · \(width)×\(height) · 帧 \(header.sequence)"
        let status = extensionProblem.map { "\(baseStatus) · Wi-Fi 输出异常：\($0)" } ?? baseStatus
        notifyScreenStatusIfChanged(status, token: token)
        lock.withLock {
            latestBuffer = buffer
            latestBufferAt = now
        }
        let image = UIImage(cgImage: cgImage)
        DispatchQueue.main.async { [weak self] in
            guard let self, token == self.generation, self.isRunning, self.mode == .phoneScreen else { return }
            self.onFrame?(buffer)
            self.onPreviewImage?(image, status)
        }
    }

    // MARK: 定位

    private func startLocationUpdates() {
        let status = locationManager.authorizationStatus
        switch status {
        case .authorizedWhenInUse, .authorizedAlways:
            locationAuthorized = true
            locationManager.startUpdatingLocation()
        case .notDetermined:
            locationAuthorized = false
            locationManager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            locationAuthorized = false
            publishStatus("定位权限被拒绝：请在系统「设置 › CarWithin › 位置」中允许使用期间访问，无法在不获取定位时生成地图/仪表。")
        @unknown default:
            locationAuthorized = false
            publishStatus("当前定位授权不可用。")
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard isRunning, mode == .liveMap || mode == .rideDashboard else { return }
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            locationAuthorized = true
            manager.startUpdatingLocation()
            publishStatus("已获得定位权限，等待真实 GPS 信号…")
        case .denied, .restricted:
            locationAuthorized = false
            manager.stopUpdatingLocation()
            publishStatus("定位权限被拒绝：请在系统「设置 › CarWithin › 位置」中允许使用期间访问。")
        case .notDetermined:
            break
        @unknown default:
            break
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard isRunning, mode == .liveMap || mode == .rideDashboard, let location = locations.last else { return }
        let accuracy = location.horizontalAccuracy
        guard location.coordinate.latitude.isFinite, location.coordinate.longitude.isFinite,
              accuracy >= 0, accuracy <= NiuRideTracker.maximumAccuracyMeters else {
            if mode == .rideDashboard {
                publishStatus("GPS 精度不足（\(String(format: "%.0f", accuracy)) m），已忽略该样本。")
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
        let before = rideTracker.snapshot(at: clock())
        let after = rideTracker.update(fix)
        guard after.hasFix, fixTimestamp >= latestAcceptedLocationTimestamp else { return }
        latestAcceptedLocationTimestamp = fixTimestamp
        latestLocation = location
        if mode == .rideDashboard {
            if after.hasFix {
                statusText = after.signalLost ? "GPS 信号丢失（超过 8 秒未更新）" : "骑行仪表实时显示"
            }
            _ = before
        } else if mode == .liveMap {
            if after.signalLost {
                publishStatus("GPS 信号丢失（超过 8 秒未更新），正在等待新的定位样本。")
            } else {
                if destination != nil, route == nil, !routeAttempted, !routeInFlight {
                    calculateRoute()
                }
                if !before.hasFix {
                    publishStatus("已定位，正在生成实时地图…")
                }
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard isRunning, mode == .liveMap || mode == .rideDashboard else { return }
        let ns = error as NSError
        if ns.domain == kCLErrorDomain, ns.code == CLError.denied.rawValue {
            publishStatus("定位权限被拒绝：请在系统设置允许 CarWithin 访问位置。")
        } else {
            publishStatus("定位暂时不可用：\(error.localizedDescription)。等待真实 GPS 信号。")
        }
    }

    private var currentSnapshot: NiuRideSnapshot { rideTracker.snapshot(at: clock()) }

    // MARK: 独立地图（真实定位 + 可选骑行路线，仅路线显示、非逐向导航）

    private var lastMapRenderAt: TimeInterval = 0

    private func startMapTimer(token: UUID) {
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.main)
        timer.schedule(deadline: .now() + 0.15, repeating: .milliseconds(150), leeway: .milliseconds(30))
        timer.setEventHandler { [weak self] in self?.mapTick(token: token) }
        timer.resume()
        mapTimer = timer
    }

    private func cancelMapSnapshot() {
        mapRequestGeneration += 1
        snapshotInFlight = false
        activeSnapshotter?.cancel()
        activeSnapshotter = nil
    }

    private func mapTick(token: UUID) {
        guard token == generation, isRunning, mode == .liveMap, !snapshotInFlight else { return }
        let now = clock()
        let snapshot = currentSnapshot
        guard let location = latestLocation, snapshot.hasFix, !snapshot.signalLost else { return }
        guard now >= nextMapAttemptAt else { return }
        let routeActive = route != nil
        // 静止或小幅移动时复用最近快照，不重复请求地图瓦片；只刷新帧新鲜度。
        if let last = lastSnapshotLocation, lastSnapshotWasRoute == routeActive,
           location.distance(from: last) < 8, let existing = lastSnapshotBuffer {
            let status = routeStatusText(at: location)
            statusText = status
            lock.withLock {
                latestBuffer = existing
                latestBufferAt = now
            }
            return
        }
        // 地图快照是有网络开销的操作：至少间隔 1.5 秒，行驶时才适度加快，绝不按 2–6 次/秒请求。
        let cadence = max(1.5, Double(NiuMapCadence.milliseconds(speedKmh: snapshot.speedKmh)) / 1000 * 3)
        guard now - lastMapRenderAt >= cadence else { return }
        lastMapRenderAt = now
        let points = mapPoints(for: location)
        let aspect = targetSize.width / max(1, targetSize.height)
        guard let fitted = NiuMapBounds.fitted(points: points, aspectRatio: Double(aspect)) else { return }
        mapRequestGeneration += 1
        let requestID = mapRequestGeneration
        snapshotInFlight = true
        let request = MKMapSnapshotter.Options()
        request.region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: fitted.center.latitude, longitude: fitted.center.longitude),
            span: MKCoordinateSpan(latitudeDelta: fitted.latitudeDelta, longitudeDelta: fitted.longitudeDelta)
        )
        request.size = targetSize
        request.scale = 1
        request.showsBuildings = false
        request.mapType = .standard
        let snapshotter = MKMapSnapshotter(options: request)
        activeSnapshotter = snapshotter
        snapshotter.start(with: renderQueue) { [weak self] snap, error in
            DispatchQueue.main.async { [weak self] in
                guard let self, requestID == self.mapRequestGeneration, token == self.generation,
                      self.isRunning, self.mode == .liveMap else { return }
                self.snapshotInFlight = false
                self.activeSnapshotter = nil
                if let error {
                    self.mapBackoff = min(15, self.mapBackoff == 0 ? 2 : self.mapBackoff * 2)
                    self.nextMapAttemptAt = self.clock() + self.mapBackoff
                    self.publishStatus("地图暂时不可用（可能离线或网络受限）：\(error.localizedDescription)。将在 \(Int(self.mapBackoff)) 秒后重试。")
                    return
                }
                guard let snap else {
                    self.mapBackoff = min(15, self.mapBackoff == 0 ? 2 : self.mapBackoff * 2)
                    self.nextMapAttemptAt = self.clock() + self.mapBackoff
                    self.publishStatus("地图快照未返回结果，稍后重试。")
                    return
                }
                // 完成时用最新定位画标记，但不把 latestLocation 回退到旧样本。
                let markerLocation = self.latestLocation ?? location
                let image = self.drawMapSnapshot(snap, route: self.route,
                                                 current: markerLocation.coordinate,
                                                 destination: self.destination?.placemark.coordinate)
                guard let cgImage = image.cgImage,
                      let buffer = NiuPixelBufferRenderer.render(
                        image: cgImage, width: Int(self.targetSize.width), height: Int(self.targetSize.height))
                else {
                    self.publishStatus("地图快照渲染失败。")
                    return
                }
                self.mapBackoff = 0
                self.nextMapAttemptAt = 0
                self.lastMapRenderAt = self.clock()
                self.lastSnapshotLocation = markerLocation
                self.lastSnapshotWasRoute = self.route != nil
                self.lastSnapshotBuffer = buffer
                let status = self.routeStatusText(at: markerLocation)
                self.statusText = status
                self.lock.withLock { self.latestBuffer = buffer; self.latestBufferAt = self.clock() }
                self.onFrame?(buffer)
                self.onPreviewImage?(image, status)
            }
        }
    }

    private func mapPoints(for location: CLLocation) -> [NiuGeoPoint] {
        var points = routePoints(for: route)
        points.append(NiuGeoPoint(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude))
        if let destination {
            points.append(NiuGeoPoint(latitude: destination.placemark.coordinate.latitude,
                                      longitude: destination.placemark.coordinate.longitude))
        }
        return points
    }

    private func routeStatusText(at location: CLLocation) -> String {
        if currentSnapshot.signalLost { return "GPS 信号丢失（超过 8 秒未更新）" }
        guard let route else {
            if let destination {
                return routeInFlight ? "已选终点：\(destination.name ?? "终点") · 正在规划骑行路线…"
                    : "已选终点：\(destination.name ?? "终点") · 等待骑行路线"
            }
            return "实时地图 · 跟随当前 GPS 位置"
        }
        let progress = routeProgress(from: location.coordinate, route: route)
        let remainingKm = String(format: "%.1f", progress.remainingMeters / 1000)
        let fraction = progress.remainingMeters / max(route.distance, 1)
        let minutes = max(1, Int((route.expectedTravelTime * fraction / 60).rounded()))
        let instruction = progress.instruction ?? "沿骑行路线行驶"
        return "骑行路线 · 剩余约 \(remainingKm) km · 约 \(minutes) 分钟 · \(instruction)"
    }

    private func routeProgress(from coordinate: CLLocationCoordinate2D, route: MKRoute) -> (remainingMeters: Double, instruction: String?) {
        let count = route.polyline.pointCount
        var traveledFraction = 0.0
        if count > 0 {
            var coords = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: count)
            route.polyline.getCoordinates(&coords, range: NSRange(location: 0, length: count))
            if count == 1 {
                traveledFraction = 0
            } else {
                // 在等距投影的线段上找最近点，使用累计米数而非顶点索引比例计算已行驶比例。
                let reference = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
                var cumulative = [Double](repeating: 0, count: count)
                for index in 1..<count {
                    let a = CLLocation(latitude: coords[index - 1].latitude, longitude: coords[index - 1].longitude)
                    let b = CLLocation(latitude: coords[index].latitude, longitude: coords[index].longitude)
                    cumulative[index] = cumulative[index - 1] + b.distance(from: a)
                }
                let total = cumulative[count - 1]
                guard total > 0 else { traveledFraction = 0; return (remainingForRoute(route, fraction: 0), nil) }
                var bestDistance = Double.greatestFiniteMagnitude
                var bestTraveled = 0.0
                for index in 0..<(count - 1) {
                    let aCoord = coords[index], bCoord = coords[index + 1]
                    let midLat = (aCoord.latitude + bCoord.latitude) / 2
                    let metersPerLon = max(1, 111_320 * cos(midLat * .pi / 180))
                    let ax = aCoord.longitude * metersPerLon, ay = aCoord.latitude * 111_320
                    let bx = bCoord.longitude * metersPerLon, by = bCoord.latitude * 111_320
                    let px = coordinate.longitude * metersPerLon, py = coordinate.latitude * 111_320
                    let dx = bx - ax, dy = by - ay
                    let lengthSq = dx * dx + dy * dy
                    let t = lengthSq > 0 ? min(1, max(0, ((px - ax) * dx + (py - ay) * dy) / lengthSq)) : 0
                    let qx = ax + dx * t, qy = ay + dy * t
                    let distSq = (px - qx) * (px - qx) + (py - qy) * (py - qy)
                    if distSq < bestDistance {
                        bestDistance = distSq
                        bestTraveled = cumulative[index] + (cumulative[index + 1] - cumulative[index]) * t
                    }
                }
                _ = reference
                traveledFraction = min(1, max(0, bestTraveled / total))
            }
        }
        var instruction: String?
        var bestStep = Double.greatestFiniteMagnitude
        for step in route.steps where !step.instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let stepCount = step.polyline.pointCount
            guard stepCount > 0 else { continue }
            var coords = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: stepCount)
            step.polyline.getCoordinates(&coords, range: NSRange(location: 0, length: stepCount))
            for item in coords {
                let dLat = item.latitude - coordinate.latitude
                let dLon = item.longitude - coordinate.longitude
                let distance = dLat * dLat + dLon * dLon
                if distance < bestStep {
                    bestStep = distance
                    instruction = step.instructions.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
        }
        return (remainingForRoute(route, fraction: traveledFraction), instruction)
    }

    private func remainingForRoute(_ route: MKRoute, fraction: Double) -> Double {
        max(0, route.distance * (1 - min(1, max(0, fraction))))
    }

    private func routePoints(for route: MKRoute?) -> [NiuGeoPoint] {
        guard let route else { return [] }
        let count = route.polyline.pointCount
        guard count > 0 else { return [] }
        var coords = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: count)
        route.polyline.getCoordinates(&coords, range: NSRange(location: 0, length: count))
        // 路线很长时等距采样并始终保留末点，避免只取前 240 个点漏掉终点。
        let maximumSamples = 240
        if count <= maximumSamples {
            return coords.map { NiuGeoPoint(latitude: $0.latitude, longitude: $0.longitude) }
        }
        let strideStep = max(1, Int(ceil(Double(count - 1) / Double(maximumSamples - 1))))
        var points: [NiuGeoPoint] = []
        var index = 0
        while index < count { points.append(NiuGeoPoint(latitude: coords[index].latitude, longitude: coords[index].longitude)); index += strideStep }
        let last = coords[count - 1]
        let lastPoint = NiuGeoPoint(latitude: last.latitude, longitude: last.longitude)
        if let existing = points.last, existing != lastPoint { points.append(lastPoint) }
        return points
    }

    private func drawMapSnapshot(_ snapshot: MKMapSnapshotter.Snapshot, route: MKRoute?,
                                 current: CLLocationCoordinate2D, destination: CLLocationCoordinate2D?) -> UIImage {
        let size = targetSize
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { context in
            snapshot.image.draw(in: CGRect(origin: .zero, size: size))
            let cg = context.cgContext
            if let route {
                let count = route.polyline.pointCount
                if count > 0 {
                    var coords = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: count)
                    route.polyline.getCoordinates(&coords, range: NSRange(location: 0, length: count))
                    let path = UIBezierPath()
                    for (index, coordinate) in coords.enumerated() {
                        let point = snapshot.point(for: coordinate)
                        if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
                    }
                    UIColor.systemBlue.setStroke()
                    path.lineWidth = max(3, size.width / 150)
                    path.lineJoinStyle = .round
                    path.lineCapStyle = .round
                    path.stroke()
                }
            }
            if let destination {
                let point = snapshot.point(for: destination)
                let radius = max(5, size.width / 90)
                cg.setFillColor(UIColor.systemRed.cgColor)
                cg.fillEllipse(in: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2))
                cg.setStrokeColor(UIColor.white.cgColor)
                cg.setLineWidth(2)
                cg.strokeEllipse(in: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2))
            }
            let currentPoint = snapshot.point(for: current)
            let radius = max(6, size.width / 70)
            cg.setFillColor(UIColor.systemBlue.cgColor)
            cg.fillEllipse(in: CGRect(x: currentPoint.x - radius, y: currentPoint.y - radius, width: radius * 2, height: radius * 2))
            cg.setStrokeColor(UIColor.white.cgColor)
            cg.setLineWidth(max(2, radius / 3))
            cg.strokeEllipse(in: CGRect(x: currentPoint.x - radius, y: currentPoint.y - radius, width: radius * 2, height: radius * 2))
            // 保留 Apple 地图署名，避免快照关闭标签后失去归属信息。
            let attribution = " 地图" as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: max(9, min(12, size.height * 0.045)), weight: .semibold),
                .foregroundColor: UIColor.white
            ]
            let textSize = attribution.size(withAttributes: attributes)
            let badgeRect = CGRect(x: 6, y: size.height - textSize.height - 8,
                                   width: textSize.width + 10, height: textSize.height + 4)
            cg.setFillColor(UIColor.black.withAlphaComponent(0.55).cgColor)
            cg.fill(badgeRect)
            attribution.draw(at: CGPoint(x: badgeRect.minX + 5, y: badgeRect.minY + 2), withAttributes: attributes)
        }
    }

    private(set) var routeSummaryText: String?

    func searchDestination(query: String, completion: @escaping (Result<String, Error>) -> Void) {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            completion(.failure(NSError(domain: "NiuMap", code: 1, userInfo: [NSLocalizedDescriptionKey: "请输入终点名称或地址"])))
            return
        }
        activeSearch?.cancel()
        activeDirections?.cancel()
        activeSearch = nil
        activeDirections = nil
        routeInFlight = false
        cancelMapSnapshot()
        destinationRequestGeneration += 1
        let requestID = destinationRequestGeneration
        mapBackoff = 0
        nextMapAttemptAt = 0
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        if let location = latestLocation {
            request.region = MKCoordinateRegion(center: location.coordinate,
                                                latitudinalMeters: 30_000, longitudinalMeters: 30_000)
        }
        let search = MKLocalSearch(request: request)
        activeSearch = search
        publishStatus("正在搜索终点…")
        search.start { [weak self] response, error in
            DispatchQueue.main.async {
                guard let self, requestID == self.destinationRequestGeneration,
                      self.isRunning, self.mode == .liveMap else { return }
                self.activeSearch = nil
                if let error {
                    completion(.failure(error))
                    self.publishStatus("地点搜索失败（可能离线）：\(error.localizedDescription)")
                    return
                }
                guard let item = response?.mapItems.first else {
                    completion(.failure(NSError(domain: "NiuMap", code: 2, userInfo: [NSLocalizedDescriptionKey: "未找到匹配地点"])))
                    self.publishStatus("未找到匹配地点，请换关键词重试。")
                    return
                }
                self.destination = item
                self.route = nil
                self.routeAttempted = false
                self.routeSummaryText = nil
                self.lastRouteStatus = nil
                self.lastSnapshotLocation = nil
                self.lastMapRenderAt = 0
                completion(.success(item.name ?? "已选终点"))
                if self.latestLocation != nil {
                    self.calculateRoute()
                } else {
                    self.publishStatus("已选择终点：\(item.name ?? "终点")。等待 GPS 定位后规划骑行路线。")
                }
            }
        }
    }

    func clearDestination() {
        destinationRequestGeneration += 1
        activeSearch?.cancel(); activeSearch = nil
        activeDirections?.cancel(); activeDirections = nil
        routeInFlight = false
        routeAttempted = false
        destination = nil
        route = nil
        routeSummaryText = nil
        lastRouteStatus = nil
        lastSnapshotLocation = nil
        lastMapRenderAt = 0
        nextMapAttemptAt = 0
        mapBackoff = 0
        cancelMapSnapshot()
        publishStatus("已清除终点与路线。")
    }

    private func calculateRoute() {
        guard mode == .liveMap, let location = latestLocation, let destination, !routeInFlight, !routeAttempted else { return }
        routeAttempted = true
        routeInFlight = true
        let requestID = destinationRequestGeneration
        activeDirections?.cancel()
        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: location.coordinate))
        request.destination = destination
        // 电动两轮优先请求骑行路线；旧编译器仅在 SDK 没有 .cycling 时使用已文档化的兼容值。
        #if compiler(>=6.4)
        request.transportType = .cycling
        #else
        request.transportType = MKDirectionsTransportType(rawValue: 8)
        #endif
        request.requestsAlternateRoutes = false
        publishStatus("正在计算骑行路线（仅显示路线，不提供逐向语音导航）…")
        let directions = MKDirections(request: request)
        activeDirections = directions
        directions.calculate { [weak self] response, error in
            DispatchQueue.main.async {
                guard let self, requestID == self.destinationRequestGeneration,
                      self.isRunning, self.mode == .liveMap else { return }
                self.routeInFlight = false
                self.activeDirections = nil
                if let error {
                    self.route = nil
                    self.routeSummaryText = nil
                    self.lastRouteStatus = nil
                    self.lastSnapshotLocation = nil
                    self.publishStatus("骑行路线计算失败（可能离线、缺少骑行道路或地区不支持）：\(error.localizedDescription)。可更换终点后重试。")
                    return
                }
                guard let route = response?.routes.first else {
                    self.route = nil
                    self.routeSummaryText = nil
                    self.publishStatus("未找到可用的骑行路线，请更换终点后重试。")
                    return
                }
                self.route = route
                let km = String(format: "%.1f", route.distance / 1000)
                let minutes = max(1, Int((route.expectedTravelTime / 60).rounded()))
                let summary = "骑行路线 · \(km) km · 约 \(minutes) 分钟（Apple 地图路线，仅显示，非逐向语音导航）"
                self.routeSummaryText = summary
                self.lastRouteStatus = summary
                self.lastSnapshotLocation = nil
                self.lastMapRenderAt = 0
                self.nextMapAttemptAt = 0
                self.mapBackoff = 0
                self.publishStatus(summary)
            }
        }
    }

    // MARK: 骑行仪表（真实 GPS 速度/时长/里程）

    private func startDashboardTimer(token: UUID) {
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.main)
        timer.schedule(deadline: .now() + 0.1, repeating: .milliseconds(250), leeway: .milliseconds(50))
        timer.setEventHandler { [weak self] in self?.dashboardTick(token: token) }
        timer.resume()
        dashboardTimer = timer
    }

    private func dashboardTick(token: UUID) {
        guard token == generation, isRunning, mode == .rideDashboard else { return }
        let snapshot = currentSnapshot
        let status: String
        if snapshot.signalLost {
            status = "GPS 信号丢失（超过 8 秒未更新）"
        } else if snapshot.hasFix {
            status = "实时 GPS 数据"
        } else if !locationAuthorized && locationManager.authorizationStatus != .notDetermined {
            status = "定位权限被拒绝"
        } else {
            status = "等待真实 GPS 定位…"
        }
        statusText = status
        let width = Int(targetSize.width), height = Int(targetSize.height)
        guard let buffer = renderDashboard(snapshot: snapshot, status: status, width: width, height: height) else { return }
        lock.withLock { latestBuffer = buffer; latestBufferAt = clock() }
        let image = latestImageFromBuffer()
        onFrame?(buffer)
        onPreviewImage?(image, status)
    }

    private func renderDashboard(snapshot: NiuRideSnapshot, status: String, width: Int, height: Int) -> CVPixelBuffer? {
        let size = CGSize(width: width, height: height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            UIColor.black.setFill()
            UIBezierPath(rect: CGRect(origin: .zero, size: size)).fill()
            let landscape = CGFloat(width) / CGFloat(height) > 1.55
            let padding = max(10, CGFloat(min(width, height)) * (landscape ? 0.08 : 0.06))
            let dim = UIColor(white: 0.62, alpha: 1)
            let accent = status.hasPrefix("GPS 信号丢失") ? UIColor.systemOrange : UIColor.systemCyan
            func draw(_ text: String, in rect: CGRect, size fontSize: CGFloat, weight: UIFont.Weight = .bold,
                      color: UIColor = .white, align: NSTextAlignment = .left) {
                let paragraph = NSMutableParagraphStyle()
                paragraph.alignment = align
                paragraph.lineBreakMode = .byClipping
                let font = UIFont.monospacedDigitSystemFont(ofSize: fontSize, weight: weight)
                (text as NSString).draw(in: rect, withAttributes: [
                    .font: font, .foregroundColor: color, .paragraphStyle: paragraph
                ])
            }
            if landscape {
                let column = (CGFloat(width) - padding * 2) / 3
                let big = min(CGFloat(height) * 0.48, column * 0.62)
                draw(snapshot.displaySpeed, in: CGRect(x: padding, y: padding * 0.5, width: column, height: big * 1.05),
                     size: big, weight: .heavy, color: .white)
                draw("km/h", in: CGRect(x: padding, y: padding * 0.5 + big, width: column, height: 20), size: 14, weight: .semibold, color: dim)
                draw("用时", in: CGRect(x: padding + column, y: padding * 0.8, width: column, height: 16), size: 13, weight: .semibold, color: dim)
                draw(snapshot.displayElapsed, in: CGRect(x: padding + column, y: padding * 0.8 + 16, width: column, height: min(40, CGFloat(height) * 0.25)),
                     size: min(34, CGFloat(height) * 0.18), weight: .bold, color: .white)
                draw("里程 km", in: CGRect(x: padding + column * 2, y: padding * 0.8, width: column, height: 16), size: 13, weight: .semibold, color: dim)
                draw(snapshot.displayDistanceKm, in: CGRect(x: padding + column * 2, y: padding * 0.8 + 16, width: column, height: min(40, CGFloat(height) * 0.25)),
                     size: min(34, CGFloat(height) * 0.18), weight: .bold, color: .white)
                let footerY = CGFloat(height) - padding * 0.9 - 14
                draw(status, in: CGRect(x: padding, y: footerY, width: CGFloat(width) - padding * 2, height: 16),
                     size: 12, weight: .semibold, color: accent, align: .center)
            } else {
                let half = (CGFloat(height) - padding * 2) / 2
                let speedSize = min(CGFloat(height) * 0.30, CGFloat(width) * 0.30)
                draw("速度", in: CGRect(x: padding, y: padding * 0.4, width: CGFloat(width) * 0.4, height: 14),
                     size: 11, weight: .semibold, color: dim)
                draw(snapshot.displaySpeed, in: CGRect(x: padding, y: padding * 0.4 + 12, width: CGFloat(width) * 0.66, height: speedSize * 1.1),
                     size: speedSize, weight: .heavy, color: .white)
                draw("km/h", in: CGRect(x: padding, y: padding * 0.4 + 12 + speedSize, width: 60, height: 16),
                     size: 12, weight: .semibold, color: dim)
                draw("用时", in: CGRect(x: CGFloat(width) * 0.56, y: padding * 0.6, width: CGFloat(width) * 0.38, height: 14),
                     size: 11, weight: .semibold, color: dim)
                draw(snapshot.displayElapsed, in: CGRect(x: CGFloat(width) * 0.52, y: padding * 0.6 + 15, width: CGFloat(width) * 0.44, height: 28),
                     size: min(26, speedSize * 0.72), weight: .bold, color: accent, align: .right)
                let row2Y = padding + half * 0.9
                draw("里程 km", in: CGRect(x: padding, y: row2Y, width: 100, height: 14), size: 11, weight: .semibold, color: dim)
                draw(snapshot.displayDistanceKm, in: CGRect(x: padding, y: row2Y + 15, width: 120, height: 26),
                     size: min(26, speedSize * 0.72), weight: .bold, color: .white)
                draw("精度", in: CGRect(x: CGFloat(width) * 0.53, y: row2Y, width: 60, height: 14), size: 11, weight: .semibold, color: dim)
                draw(snapshot.displayAccuracy, in: CGRect(x: CGFloat(width) * 0.52, y: row2Y + 15, width: CGFloat(width) * 0.43, height: 24),
                     size: 18, weight: .bold, color: .white, align: .right)
                let footerY = CGFloat(height) - padding - 14
                draw(status, in: CGRect(x: padding, y: footerY, width: CGFloat(width) - padding * 2, height: 16),
                     size: 11, weight: .semibold, color: accent, align: .center)
            }
        }
        guard let cgImage = image.cgImage else { return nil }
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
    var onToggleOutput: (() -> Void)?
    private let titleLabel = UILabel()
    private let modeControl: UISegmentedControl
    private let detailLabel = UILabel()
    private let statusLabel = UILabel()
    private let previewView = NiuAspectPreviewView(collapsesWhenEmpty: true)
    private let detailsButton = UIButton(type: .system)
    private let toggleButton = UIButton(type: .system)
    private(set) var selectedMode: NiuProjectionSourceMode = .carPlay

    override init(frame: CGRect) {
        modeControl = UISegmentedControl(items: NiuProjectionSourceMode.allCases.map(\.shortTitle))
        super.init(frame: frame)
        backgroundColor = .secondarySystemGroupedBackground
        layer.cornerRadius = 18
        layer.cornerCurve = .continuous
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14)
        ])
        titleLabel.text = "小牛独立投屏来源"
        titleLabel.font = .preferredFont(forTextStyle: .headline)
        titleLabel.numberOfLines = 0
        titleLabel.adjustsFontForContentSizeCategory = true
        stack.addArrangedSubview(titleLabel)
        modeControl.selectedSegmentIndex = 0
        for (index, mode) in NiuProjectionSourceMode.allCases.enumerated() {
            modeControl.setTitle(mode.shortTitle, forSegmentAt: index)
        }
        modeControl.accessibilityLabel = "小牛画面来源"
        modeControl.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            let mode = self.modeForSelectedIndex()
            self.selectedMode = mode
            self.refresh(mode: mode)
            self.onModeChange?(mode)
        }, for: .valueChanged)
        stack.addArrangedSubview(modeControl)
        detailLabel.font = .preferredFont(forTextStyle: .footnote)
        detailLabel.textColor = .secondaryLabel
        detailLabel.numberOfLines = 0
        detailLabel.adjustsFontForContentSizeCategory = true
        stack.addArrangedSubview(detailLabel)
        previewView.layer.cornerRadius = 8
        previewView.clipsToBounds = true
        stack.addArrangedSubview(previewView)
        statusLabel.font = .preferredFont(forTextStyle: .footnote)
        statusLabel.textColor = .secondaryLabel
        statusLabel.numberOfLines = 0
        statusLabel.adjustsFontForContentSizeCategory = true
        stack.addArrangedSubview(statusLabel)
        detailsButton.configuration = .tinted()
        detailsButton.configuration?.title = "打开独立投屏画面/控制"
        detailsButton.addAction(UIAction { [weak self] _ in self?.onOpenDetails?() }, for: .touchUpInside)
        toggleButton.configuration = .borderedProminent()
        toggleButton.configuration?.title = "开始独立投屏"
        toggleButton.addAction(UIAction { [weak self] _ in self?.onToggleOutput?() }, for: .touchUpInside)
        let buttons = UIStackView(arrangedSubviews: [detailsButton, toggleButton])
        buttons.axis = .vertical
        buttons.spacing = 8
        stack.addArrangedSubview(buttons)
        refresh(mode: .carPlay)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func modeForSelectedIndex() -> NiuProjectionSourceMode {
        let modes = NiuProjectionSourceMode.allCases
        return modes.indices.contains(modeControl.selectedSegmentIndex) ? modes[modeControl.selectedSegmentIndex] : .carPlay
    }

    func setMode(_ mode: NiuProjectionSourceMode) {
        selectedMode = mode
        if let index = NiuProjectionSourceMode.allCases.firstIndex(of: mode) {
            modeControl.selectedSegmentIndex = index
        }
        refresh(mode: mode)
    }

    func refresh(mode: NiuProjectionSourceMode? = nil, running: Bool = false, status: String? = nil) {
        let current = mode ?? selectedMode
        detailLabel.text = current.detail
        modeControl.isEnabled = !running
        toggleButton.isEnabled = current.isIndependent
        toggleButton.configuration?.title = running ? "停止独立投屏" : "开始独立投屏"
        detailsButton.isEnabled = current.isIndependent
        if let status {
            statusLabel.text = status
        } else if !current.isIndependent {
            statusLabel.text = "当前保持 CarPlay 默认来源；选择其他来源后才能使用独立投屏。"
        } else if statusLabel.text?.isEmpty ?? true {
            statusLabel.text = "独立来源不需要 CarPlay 身份、监听服务或凭据。"
        }
    }

    func updatePreview(_ image: UIImage?, status: String? = nil) {
        previewView.updateImage(image)
        if let status, statusLabel.text != status { statusLabel.text = status }
    }
}

// MARK: - 独立投屏详情页（预览、地图控制、系统屏幕直播）

final class NiuIndependentProjectionViewController: UIViewController, MKMapViewDelegate, UITextFieldDelegate, UIGestureRecognizerDelegate {
    let coordinator: NiuIndependentCoordinator
    var onModeChange: ((NiuProjectionSourceMode) -> Void)?
    var onRequestStart: (() -> Void)?
    var onRequestStop: (() -> Void)?

    private let initialTargetSize: CGSize
    private let scroll = UIScrollView()
    private let stack = UIStackView()
    private let modeControl = UISegmentedControl(items: NiuProjectionSourceMode.allCases.map(\.title))
    private let detailLabel = UILabel()
    private let statusLabel = UILabel()
    private let previewView = NiuAspectPreviewView(collapsesWhenEmpty: false)
    private let startButton = UIButton(type: .system)
    private let mapControls = UIStackView()
    private let searchField = UITextField()
    private let searchButton = UIButton(type: .system)
    private let clearRouteButton = UIButton(type: .system)
    private let broadcastContainer = UIStackView()
    private let broadcastNote = UILabel()
    private let broadcastPicker = RPSystemBroadcastPickerView()
    private weak var pickerHost: UIView?
    private let usableBroadcastExtensionID: String?
    private var selectedMode: NiuProjectionSourceMode
    private var previewImage: UIImage?
    private var pendingSearchReveal = false
    private var lastSearchViewportSize: CGSize = .zero
    private var lastSearchFieldFrame: CGRect = .zero

    init(coordinator: NiuIndependentCoordinator, mode: NiuProjectionSourceMode, initialTargetSize: CGSize) {
        self.coordinator = coordinator
        self.selectedMode = mode
        self.initialTargetSize = initialTargetSize
        self.usableBroadcastExtensionID = NiuIndependentSettings.availableBroadcastExtensionIdentifier()
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "小牛独立投屏"
        view.backgroundColor = .systemGroupedBackground
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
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
        let heading = UILabel()
        heading.text = "画面来源"
        heading.font = .preferredFont(forTextStyle: .headline)
        heading.numberOfLines = 0
        stack.addArrangedSubview(heading)
        modeControl.selectedSegmentIndex = NiuProjectionSourceMode.allCases.firstIndex(of: selectedMode) ?? 0
        modeControl.addAction(UIAction { [weak self] _ in self?.modeChanged() }, for: .valueChanged)
        stack.addArrangedSubview(modeControl)
        detailLabel.font = .preferredFont(forTextStyle: .footnote)
        detailLabel.textColor = .secondaryLabel
        detailLabel.numberOfLines = 0
        stack.addArrangedSubview(detailLabel)
        let warning = UILabel()
        warning.text = "独立来源只在你主动点击开始后运行，不启动 CarPlay、不需要 MFi 身份，也不会解除蓝牙车辆授权。"
        warning.font = .preferredFont(forTextStyle: .footnote)
        warning.textColor = .secondaryLabel
        warning.numberOfLines = 0
        stack.addArrangedSubview(warning)
        if !previewView.setAspectRatio(width: initialTargetSize.width, height: initialTargetSize.height) {
            previewView.setAspectRatio(width: 16, height: 9)
        }
        previewView.layer.cornerRadius = 12
        previewView.clipsToBounds = true
        stack.addArrangedSubview(previewView)
        statusLabel.font = .preferredFont(forTextStyle: .callout)
        statusLabel.textColor = .systemBlue
        statusLabel.numberOfLines = 0
        stack.addArrangedSubview(statusLabel)
        startButton.configuration = .borderedProminent()
        startButton.configuration?.title = "开始独立投屏"
        startButton.addAction(UIAction { [weak self] _ in self?.toggleStart() }, for: .touchUpInside)
        stack.addArrangedSubview(startButton)

        searchField.placeholder = "搜索终点（例如：天安门）"
        searchField.borderStyle = .roundedRect
        searchField.returnKeyType = .search
        searchField.clearButtonMode = .whileEditing
        searchField.delegate = self
        searchField.inputAccessoryView = makeKeyboardToolbar()
        searchField.addAction(UIAction { [weak self] _ in self?.beginSearchEditing() }, for: .editingDidBegin)
        searchField.addAction(UIAction { [weak self] _ in self?.pendingSearchReveal = false }, for: .editingDidEnd)
        searchButton.configuration = .tinted()
        searchButton.configuration?.title = "搜索终点并规划骑行路线"
        searchButton.addAction(UIAction { [weak self] _ in self?.searchDestination() }, for: .touchUpInside)
        clearRouteButton.configuration = .tinted()
        clearRouteButton.configuration?.title = "清除终点/路线"
        clearRouteButton.addAction(UIAction { [weak self] _ in
            self?.endSearchEditing()
            self?.coordinator.producer.clearDestination()
            self?.statusLabel.text = self?.coordinator.currentStatus
        }, for: .touchUpInside)
        mapControls.axis = .vertical
        mapControls.spacing = 8
        mapControls.addArrangedSubview(searchField)
        mapControls.addArrangedSubview(searchButton)
        mapControls.addArrangedSubview(clearRouteButton)
        stack.addArrangedSubview(mapControls)
        let routeNote = UILabel()
        routeNote.text = "路线来自 Apple 地图 MKDirections 骑行路线，仅显示路线、剩余距离与简单步骤，不提供逐向语音导航；离线或地区不支持时会明确提示并可更换终点重试。"
        routeNote.font = .preferredFont(forTextStyle: .caption1)
        routeNote.textColor = .secondaryLabel
        routeNote.numberOfLines = 0
        stack.addArrangedSubview(routeNote)
        mapControls.addArrangedSubview(routeNote)

        broadcastNote.font = .preferredFont(forTextStyle: .footnote)
        broadcastNote.textColor = .secondaryLabel
        broadcastNote.numberOfLines = 0
        broadcastNote.text = "手机整屏需要系统 ReplayKit 直播：点击下方系统按钮，在「屏幕录制」选择 CarWithin 并手动开始。不采集麦克风/音频；系统允许时扩展会保持 Wi-Fi 输出，离开 App 后受系统后台策略影响，详见文档。"
        broadcastContainer.axis = .vertical
        broadcastContainer.spacing = 8
        broadcastContainer.addArrangedSubview(broadcastNote)
        let host = UIView()
        host.translatesAutoresizingMaskIntoConstraints = false
        host.heightAnchor.constraint(equalToConstant: 48).isActive = true
        broadcastPicker.translatesAutoresizingMaskIntoConstraints = false
        broadcastPicker.preferredExtension = usableBroadcastExtensionID ??
            NiuIndependentSettings.broadcastExtensionBundleIdentifier()
        broadcastPicker.showsMicrophoneButton = false
        host.addSubview(broadcastPicker)
        NSLayoutConstraint.activate([
            broadcastPicker.centerXAnchor.constraint(equalTo: host.centerXAnchor),
            broadcastPicker.centerYAnchor.constraint(equalTo: host.centerYAnchor),
            broadcastPicker.widthAnchor.constraint(equalToConstant: 44),
            broadcastPicker.heightAnchor.constraint(equalToConstant: 44)
        ])
        broadcastContainer.addArrangedSubview(host)
        stack.addArrangedSubview(broadcastContainer)

        // 预览与状态通过 coordinator 的当前值轮询，避免覆盖首页面板的回调。
        refreshUI()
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
            let title: String
            if self.coordinator.isRunningIndependent && self.coordinator.activeMode == self.selectedMode {
                let status = self.coordinator.currentStatus
                if self.statusLabel.text != status { self.statusLabel.text = status }
                title = "停止独立投屏"
            } else {
                title = "开始独立投屏"
            }
            if self.startButton.configuration?.title != title {
                self.startButton.configuration?.title = title
            }
            let enabled = !self.coordinator.isRunningIndependent
            if self.modeControl.isEnabled != enabled { self.modeControl.isEnabled = enabled }
        }
        RunLoop.main.add(timer, forMode: .common)
        previewTimer = timer
        refreshUI()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        previewTimer?.invalidate()
        previewTimer = nil
    }

    deinit {
        previewTimer?.invalidate()
    }

    private func modeChanged() {
        let modes = NiuProjectionSourceMode.allCases
        guard modes.indices.contains(modeControl.selectedSegmentIndex) else { return }
        endSearchEditing()
        selectedMode = modes[modeControl.selectedSegmentIndex]
        NiuIndependentSettings.setSourceMode(selectedMode)
        onModeChange?(selectedMode)
        refreshUI()
    }

    private func refreshUI() {
        detailLabel.text = selectedMode.detail
        let isIndependent = selectedMode.isIndependent
        let running = coordinator.isRunningIndependent && coordinator.activeMode == selectedMode
        startButton.isEnabled = isIndependent
        startButton.configuration?.title = running ? "停止独立投屏" : "开始独立投屏"
        modeControl.isEnabled = !coordinator.isRunningIndependent
        mapControls.isHidden = selectedMode != .liveMap
        broadcastContainer.isHidden = selectedMode != .phoneScreen
        startButton.isHidden = !isIndependent
        broadcastPicker.isHidden = usableBroadcastExtensionID == nil
        if selectedMode == .phoneScreen, !running {
            if let problem = NiuIndependentSettings.phoneScreenSigningProblem() {
                broadcastNote.text = problem
                statusLabel.text = problem
                startButton.isEnabled = false
            } else {
                broadcastNote.text = "手机整屏需要系统 ReplayKit 直播：点击下方系统按钮，在「屏幕录制」选择 CarWithin 并手动开始。不采集麦克风/音频；开始后可由扩展保持 Wi-Fi 输出，关闭独立投屏会通知扩展结束。"
                if ((statusLabel.text?.isEmpty) ?? true) {
                    statusLabel.text = "点击「开始独立投屏」准备会话，再点系统直播按钮手动开始屏幕直播。"
                }
            }
            return
        }
        if !isIndependent {
            statusLabel.text = "CarPlay 默认来源不需要独立投屏；请在首页直接启动 CarPlay。"
        } else if !running && ((statusLabel.text?.isEmpty) ?? true) {
            statusLabel.text = "点击「开始独立投屏」后才会读取或生成画面；当前未运行。"
        } else if running {
            statusLabel.text = coordinator.currentStatus
        }
        startButton.setNeedsLayout()
    }

    private func toggleStart() {
        endSearchEditing()
        if coordinator.isRunningIndependent {
            onRequestStop?()
        } else if selectedMode.isIndependent {
            onRequestStart?()
        }
        refreshUI()
    }

    private func makeKeyboardToolbar() -> UIToolbar {
        let toolbar = UIToolbar(frame: CGRect(x: 0, y: 0, width: 0, height: 44))
        toolbar.items = [
            UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil),
            UIBarButtonItem(title: "收起键盘", style: .done, target: self, action: #selector(dismissSearchKeyboard))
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

    private func searchDestination() {
        searchField.resignFirstResponder()
        statusLabel.text = "正在搜索终点…"
        coordinator.producer.searchDestination(query: searchField.text ?? "") { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let name):
                self.statusLabel.text = "已选择终点：\(name)，正在规划路线…"
            case .failure(let error):
                self.statusLabel.text = "搜索失败：\(error.localizedDescription)"
            }
        }
    }
}
