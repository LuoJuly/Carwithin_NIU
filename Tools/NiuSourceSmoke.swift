import Foundation

func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

@main
struct NiuSourceSmoke {
    static func main() throws {
    // 1. 来源选择：默认 CarPlay，可持久化切换。
    let defaults = UserDefaults(suiteName: "NiuSourceSmoke-\(UUID().uuidString)")!
    expect(NiuIndependentSettings.sourceMode(defaults: defaults) == .carPlay, "默认来源必须保持 CarPlay")
    for mode in NiuProjectionSourceMode.allCases {
        NiuIndependentSettings.setSourceMode(mode, defaults: defaults)
        expect(NiuIndependentSettings.sourceMode(defaults: defaults) == mode, "来源选择应持久化 \(mode.rawValue)")
        expect(mode.isIndependent == (mode != .carPlay), "CarPlay 是唯一非独立来源")
    }

    // 2. 骑行统计：真实 GPS 速度、距离、精度过滤、信号丢失。
    let tracker = NiuRideTracker()
    tracker.start(at: 1_000)
    var snap = tracker.snapshot(at: 1_000)
    expect(!snap.hasFix && !snap.signalLost && snap.displaySpeed == "--", "初始无定位不能显示虚假速度")
    let bad = NiuLocationFix(latitude: 31.0, longitude: 121.0, timestamp: 1_001, speedMetersPerSecond: 8, horizontalAccuracy: 150)
    _ = tracker.update(bad)
    expect(!tracker.snapshot(at: 1_001).hasFix, "精度超限样本必须忽略")
    let first = NiuLocationFix(latitude: 31.0, longitude: 121.0, timestamp: 1_002, speedMetersPerSecond: 10, horizontalAccuracy: 5)
    snap = tracker.update(first)
    expect(snap.hasFix && abs((snap.speedKmh ?? -1) - 36) < 0.01, "速度应来自真实 GPS 样本")
    expect(snap.distanceMeters == 0, "首个有效的点不应产生距离")
    let second = NiuLocationFix(latitude: 31.001, longitude: 121.0, timestamp: 1_012, speedMetersPerSecond: nil, horizontalAccuracy: 5)
    snap = tracker.update(second)
    expect(snap.distanceMeters > 100 && snap.distanceMeters < 120, "两点距离应约 111 米")
    expect((snap.speedKmh ?? 0) > 39.9 && (snap.speedKmh ?? 0) < 40.2, "无速度字段时用真实位移/时间推导约 40 km/h")
    let stale = tracker.update(NiuLocationFix(latitude: 31.005, longitude: 121.0, timestamp: 1_011, speedMetersPerSecond: 20, horizontalAccuracy: 5))
    expect(stale.distanceMeters == snap.distanceMeters, "乱序旧样本不得改变距离")
    let ageSnapshot = tracker.snapshot(at: 1_016)
    expect(ageSnapshot.speedKmh == nil && !ageSnapshot.signalLost, "超过 3 秒速度过期显示 --，未到 8 秒不算丢失")
    let lost = tracker.snapshot(at: 1_021)
    expect(lost.signalLost && lost.speedKmh == nil && lost.accuracyMeters == nil, "超过 8 秒应明确信号丢失")
    expect(lost.displayElapsed == "00:21" && lost.displayDistanceKm == "0.11", "时长/里程格式正确")
    tracker.reset()
    expect(tracker.snapshot(at: 1_030).elapsed == 0, "reset 清空状态")

    // 3. 地图范围：包含终点，宽高比匹配。
    let region = NiuMapBounds.fitted(points: [NiuGeoPoint(latitude: 31.0, longitude: 121.0),
                                              NiuGeoPoint(latitude: 31.02, longitude: 121.04)],
                                     aspectRatio: 2.0, padding: 1.2)!
    expect(region.latitudeDelta > 0.02 && region.longitudeDelta > 0.04, "范围必须覆盖全部点")
    let lonScale = cos(region.center.latitude * .pi / 180)
    expect(abs((region.longitudeDelta * lonScale) / region.latitudeDelta - 2.0) < 0.02, "范围宽高比应匹配目标")
    expect(NiuMapBounds.fitted(points: [], aspectRatio: 1) == nil, "无真实坐标不生成区域")

    // 4. 帧 IPC：AES-GCM 密文、随机 nonce、错误密钥/篡改/会话拒绝。
    let secret = Data((0..<32).map { UInt8($0) })
    let wrongSecret = Data((0..<32).map { UInt8(255 - $0) })
    let session = UUID()
    let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0xFF, 0xD9])
    let header = NiuScreenFrameHeader(sessionID: session, sequence: 7, timestampMilliseconds: 123_456,
                                      width: 345, height: 255)
    let packet1 = try NiuScreenIPC.encode(jpegData: jpeg, header: header, secret: secret)
    let packet2 = try NiuScreenIPC.encode(jpegData: jpeg, header: header, secret: secret)
    expect(packet1 != packet2, "每次封装必须使用随机 nonce")
    let raw = [UInt8](packet1)
    let jpegBytes = [UInt8](jpeg)
    expect(!(raw.windowsContains(jpegBytes)), "线上包不得包含明文 JPEG 字节")
    let decoded = try NiuScreenIPC.decode(packet1, secret: secret, expectedSession: session)
    expect(decoded.header.sequence == 7 && decoded.header.width == 345 && decoded.jpegData == jpeg, "密文可正确解封")
    do {
        _ = try NiuScreenIPC.decode(packet1, secret: wrongSecret, expectedSession: session)
        expect(false, "错误密钥必须拒绝")
    } catch {}
    var tampered = raw
    tampered[tampered.count - 5] ^= 0x01
    do {
        _ = try NiuScreenIPC.decode(Data(tampered), secret: secret, expectedSession: session)
        expect(false, "篡改密文必须拒绝")
    } catch {}
    do {
        _ = try NiuScreenIPC.decode(packet1, secret: secret, expectedSession: UUID())
        expect(false, "错误会话必须拒绝")
    } catch let error as NiuScreenIPCError {
        expect(error == .sessionMismatch, "错误会话应报告 sessionMismatch")
    } catch {
        expect(false, "错误会话应报告 NiuScreenIPCError")
    }

    // 5. 真实回环服务端/客户端（仅 127.0.0.1，随机端口，认证会话）。
    let server = NiuScreenLoopbackServer(secret: secret, sessionID: session)
    let port = try server.start()
    expect(port > 0, "回环服务应分配端口")
    server.update(jpegData: jpeg, width: 345, height: 255, timestampMilliseconds: 123_456)
    let client = NiuScreenLoopbackClient(secret: secret, sessionID: session)
    let fetched = client.fetch(port: port, timeoutMilliseconds: 600)
    expect(fetched?.jpegData == jpeg, "回环客户端应收到可解封的帧")
    let wrongClient = NiuScreenLoopbackClient(secret: wrongSecret, sessionID: session)
    expect(wrongClient.fetch(port: port, timeoutMilliseconds: 300) == nil, "错误密钥不能读取回环画面")
    server.clearFrame()
    expect(client.fetch(port: port, timeoutMilliseconds: 300) == nil, "无新帧时不发送旧画面")
    server.stop()
    expect(client.fetch(port: port, timeoutMilliseconds: 200) == nil, "停止后端口不再提供画面")

    // 6. 共享配置模型（不触碰磁盘位置/画面）。
    let storeDefaults = UserDefaults(suiteName: "NiuSourceSmokeStore-\(UUID().uuidString)")!
    let config = NiuBroadcastWifiConfiguration(targetAddress: "192.168.1.1", localAddress: "172.20.10.2",
                                               linkModeRaw: 1, width: 800, height: 260, bitrate: 2_000_000,
                                               frameRate: 12, useTimestampCountdown: true, strictStart: true,
                                               fragmentDelayMilliseconds: 1)
    NiuBroadcastSharedStore.save(configuration: config, defaults: storeDefaults)
    expect(NiuBroadcastSharedStore.loadConfiguration(defaults: storeDefaults) == config, "共享配置往返")
    NiuBroadcastSharedStore.save(port: 45678, defaults: storeDefaults)
    expect(NiuBroadcastSharedStore.loadPort(defaults: storeDefaults) == 45678, "端口往返")
    let rawSession = "11111111-2222-3333-4444-555555555555"
    storeDefaults.set(rawSession, forKey: NiuBroadcastSharedStore.sessionKey)
    NiuBroadcastSharedStore.requestStop(defaults: storeDefaults)
    expect(NiuBroadcastSharedStore.loadPort(defaults: storeDefaults) == nil, "显式停止撤销端口")
    expect(NiuBroadcastSharedStore.loadConfiguration(defaults: storeDefaults) == nil, "显式停止撤销配置")
    expect(NiuBroadcastSharedStore.isStopRequested(sessionID: UUID(uuidString: rawSession)!, defaults: storeDefaults),
           "显式停止向扩展发送会话停止标记")

    // 7. 预览比例：按实际画面尺寸计算高度，拒绝无效尺寸。
    let wide = NiuPreviewGeometry.aspectRatio(width: 800, height: 260)!
    expect(abs(wide - 800.0 / 260.0) < 0.0001, "800×260 宽高比正确")
    expect(abs(NiuPreviewGeometry.height(forWidth: 400, aspectRatio: wide)! - 130) < 0.01,
           "400pt 宽下 800×260 预览高度应为 130pt")
    let ble = NiuPreviewGeometry.aspectRatio(width: 345, height: 255)!
    expect(abs(NiuPreviewGeometry.height(forWidth: 400, aspectRatio: ble)! - 400.0 * 255.0 / 345.0) < 0.01,
           "400pt 宽下 345×255 预览按实际比例缩放")
    let standard = NiuPreviewGeometry.aspectRatio(width: 1920, height: 1080)!
    expect(abs(NiuPreviewGeometry.height(forWidth: 400, aspectRatio: standard)! - 225) < 0.01,
           "16:9 预览宽度 400pt 时高度为 225pt")
    expect(NiuPreviewGeometry.aspectRatio(width: 0, height: 260) == nil, "零宽度无效")
    expect(NiuPreviewGeometry.aspectRatio(width: 800, height: -1) == nil, "负高度无效")
    expect(NiuPreviewGeometry.aspectRatio(width: .nan, height: 260) == nil, "NaN 无效")
    expect(NiuPreviewGeometry.aspectRatio(for: .zero) == nil, "零尺寸无效")
    expect(NiuPreviewGeometry.height(forWidth: 400, aspectRatio: 0) == nil, "零比例无效")
    expect(NiuPreviewGeometry.height(forWidth: .infinity, aspectRatio: wide) == nil, "无限宽度无效")

        print("NiuSourceSmoke passed: source modes, ride stats, map bounds, AES-GCM IPC, loopback, shared store and preview geometry")
    }
}

private extension Array where Element == UInt8 {
    func windowsContains(_ needle: [UInt8]) -> Bool {
        guard !needle.isEmpty, count >= needle.count else { return false }
        for index in 0...(count - needle.count) {
            if Array(self[index..<(index + needle.count)]) == needle { return true }
        }
        return false
    }
}
