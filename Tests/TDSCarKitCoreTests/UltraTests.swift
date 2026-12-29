import XCTest
import CoreGraphics
@testable import TDSCarKitCore

final class UltraTests: XCTestCase {
    typealias Fields = [String: Any]

    func testMainMapPreferenceAndNineLayouts() throws {
        let name = UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { prefs.removePersistentDomain(forName: name) }
        XCTAssertEqual(UltraMapSource.load(prefs), .factory)
        XCTAssertEqual(UltraMapQuality.load(prefs), .hd)
        prefs.set("smart", forKey: UltraMapSource.preference)
        XCTAssertEqual(UltraMapSource.load(prefs), .smart)
        prefs.set("unrecognized", forKey: UltraMapSource.preference)
        XCTAssertEqual(UltraMapSource.load(prefs), .factory)
        let output = CGSize(width: 800, height: 336)
        for key in ["Cobranded", "DigiRing", "Modular", "DigiBand", "DigiBandTicks",
                    "SingleDigiRing", "SingleDigiBand", "SingleDigiBandTicks", "MapsMedia"] {
            let layout = UltraLayout(id: key, name: key, active: [:], palettes: [])
            let requested = UltraMapQuality.hd.request(layout: layout, output: output)
            if key.hasPrefix("Single") {
                XCTAssertEqual(requested, CGSize(width: 856, height: 752))
            } else if key == "MapsMedia" {
                XCTAssertEqual(requested.width, 1920)
            } else {
                XCTAssertEqual(requested, CGSize(width: 832, height: 600))
            }
            for quality in UltraMapQuality.allCases {
                let size = quality.request(layout: layout, output: output)
                XCTAssertTrue((320...1920).contains(Int(size.width)) && (320...1080).contains(Int(size.height)))
                XCTAssertEqual(Int(size.width) % 8 + Int(size.height) % 8, 0)
            }
        }
    }

    func testBlackStartupAndSmartMapRecovery() {
        var state = UltraMapSwitch()
        state.observe(usable: false, now: 0)
        state.observe(usable: true, now: 1.5)
        XCTAssertFalse(state.usingMain)
        state.observe(usable: false, now: 2)
        state.observe(usable: false, now: 4)
        XCTAssertTrue(state.usingMain)
        state.observe(usable: true, now: 5)
        state.observe(usable: nil, now: 5.5)
        state.observe(usable: true, now: 6)
        XCTAssertTrue(state.usingMain)
        state.observe(usable: true, now: 7)
        XCTAssertFalse(state.usingMain)
    }

    func testMainDockRequiresRepeatedIconBarAndConvertsBottomOrigin() {
        let frame = CGRect(x: 0, y: 0, width: 320, height: 240)
        for edge in [UltraMainDock.Edge.left, .right, .bottom] {
            var detector = UltraMainDock()
            func color(_ x: Int, _ y: Int) -> UInt32 {
                let depth = edge == .bottom ? 239 - y : (edge == .left ? x : 319 - x)
                if depth >= 32 { return 0xeeeeee }
                let t = edge == .bottom ? x : y
                return (9...22).contains(depth) && t % 40 < 16 ? 0x88bbff : 0x181818
            }
            detector.sample(width: 320, height: 240, pixel: color)
            XCTAssertNil(detector.confirmed)
            detector.sample(width: 320, height: 240, pixel: color)
            XCTAssertEqual(detector.confirmed, UltraMainDock.Match(edge: edge, pixels: 32))
            XCTAssertEqual(detector.confirmed?.crop(frame),
                           CGRect(x: edge == .left ? 32 : 0, y: edge == .bottom ? 32 : 0,
                                  width: edge == .bottom ? 320 : 288, height: edge == .bottom ? 208 : 240))
            for _ in 0..<2 {
                detector.sample(width: 320, height: 240) { x, _ in x < 32 ? 0 : 0xffffff }
                XCTAssertNil(detector.confirmed)
            }
        }
    }

    func testMainMapTouchesExcludeLetterboxingAndInstrument() throws {
        let aspect = 832.0 / 600
        XCTAssertNil(UltraView.main.mainPoint(x: 0.1, y: 0.5, browser: false, aspect: aspect))
        XCTAssertNil(UltraView.pair.mainPoint(x: 0.5, y: 0.2, browser: true, aspect: aspect))
        XCTAssertNil(UltraView.pair.mainPoint(x: 0.3, y: 0.8, browser: true, aspect: aspect))
        let hit = try XCTUnwrap(UltraView.pair.mainPoint(x: 0.435, y: 0.75, browser: true, aspect: aspect))
        XCTAssertEqual(hit.0, 0.25, accuracy: 0.0001)
        XCTAssertEqual(hit.1, 0.5, accuracy: 0.0001)
    }

    func testUltraMediaSubscriptionAndArtworkNegotiation() throws {
        let address = "00:11:22:33:44:55"
        let basic = try AccessoryMessages.identification(name: "test", deviceID: address)
        XCTAssertEqual(basic, try AccessoryMessages.identification(name: "test", deviceID: address, nowPlaying: true))
        let ultra = try AccessoryMessages.identification(name: "test", deviceID: address, requestUltra: true, nowPlaying: true)
        XCTAssertEqual(ultra.parameters.first { $0.id == 6 }?.value, Data([0x43, 1, 0x50, 0, 0x50, 2]))
        for artwork in [false, true] {
            let request = try AccessoryMessages.startNowPlaying(artwork: artwork)
            XCTAssertEqual(request.id, 0x5000)
            XCTAssertEqual(try IAP2Parameter.parse(request.parameters[0].value).contains { $0.id == 26 }, artwork)
        }
    }

    func testMusicButtonsFollowRenderedCluster() {
        let panel = UltraMusicPanel(extent: CGRect(x: 660, y: 120, width: 600, height: 480))
        for (index, button) in UltraMusicPanel.Button.allCases.enumerated() {
            let x = Double(780 + index * 180) / 1920
            let y = 524.0 / 720
            XCTAssertEqual(panel.button(x: x, y: y, view: .cluster, browser: false), button)
            XCTAssertEqual(panel.button(x: x / 2 + 0.25, y: y / 2, view: .pair, browser: true), button)
            XCTAssertEqual(panel.button(x: x, y: y / 2, view: .pair, browser: false), button)
            XCTAssertNil(panel.button(x: x, y: y, view: .pair, browser: false))
            XCTAssertNil(panel.button(x: x, y: y, view: .main, browser: false))
        }
        let single = UltraMusicPanel(extent: CGRect(x: 1290, y: 90, width: 600, height: 600))
        let center = 1590.0 / 1920
        let y = 554.0 / 720
        XCTAssertEqual(single.button(x: center, y: y, view: UltraView.separate.touchTarget(local: false), browser: true), .playPause)
        XCTAssertNil(single.button(x: center, y: y, view: UltraView.separate.touchTarget(local: true), browser: true))
        XCTAssertNil(single.button(x: 0.82, y: y / 2, view: .pair, browser: true))
        XCTAssertNil(single.button(x: center, y: 0.2, view: .cluster, browser: false))
        // MapsMedia fits a 600×480 card in 600×462, leaving the lower strip free.
        let maps = UltraMusicPanel(extent: CGRect(x: 671.25, y: 234, width: 577.5, height: 462))
        XCTAssertEqual(maps.button(x: 0.5, y: 0.57, view: .cluster, browser: true), .playPause)
        XCTAssertNil(maps.button(x: 0.5, y: 0.8, view: .cluster, browser: true))
    }

    func testMusicTouchIsCapturedOnlyAtInitialContact() {
        var touches = UltraMusicTouches()
        XCTAssertEqual(touches.update(source: "local", count: 1, hit: .next).press, .next)
        XCTAssertNil(touches.update(source: "local", count: 1, hit: .next).press)
        XCTAssertTrue(touches.update(source: "local", count: 1, hit: nil).consume)
        XCTAssertFalse(touches.update(source: "remote", count: 1, hit: nil).consume)
        XCTAssertNil(touches.update(source: "remote", count: 1, hit: .previous).press)
        XCTAssertTrue(touches.update(source: "local", count: 0, hit: nil).consume)
        XCTAssertFalse(touches.update(source: "remote", count: 0, hit: nil).consume)
        XCTAssertNil(touches.update(source: "remote", count: 2, hit: .previous).press)
        XCTAssertEqual(touches.update(source: "local", count: 1, hit: .playPause).press, .playPause)
    }

    func testFactoryWeatherPositions() throws {
        for name in ["Cobranded", "DigiRing", "DigiBandTicks", "DigiBand", "Modular", "MapsMedia"] {
            let layout = UltraLayout(id: "1", name: name, active: [:], palettes: [])
            let slot = try XCTUnwrap(layout.weatherSlot)
            let panel = layout.dial(left: false)
            XCTAssertTrue(panel.contains(slot))
            if name == "Modular" || name == "MapsMedia" {
                XCTAssertEqual(slot.midX, panel.minX + 68)
                XCTAssertLessThan(slot.maxX, panel.minX + 150)
            } else {
                XCTAssertEqual(slot.midX, panel.midX)
                XCTAssertGreaterThan(slot.minY, panel.midY + 50)
                XCTAssertLessThan(slot.maxY, panel.midY + 140)
            }
        }
        for name in ["SingleDigiBand", "SingleDigiRing", "SingleDigiBandTicks", "unknown"] {
            XCTAssertNil(UltraLayout(id: "1", name: name, active: [:], palettes: []).weatherSlot)
        }
    }

    func testAutomaticMusicAndNavigationPriority() throws {
        func field(_ id: UInt16, _ bytes: [UInt8]) throws -> Data {
            try IAP2Parameter(id: id, value: Data(bytes)).encoded()
        }
        var media = UltraMusic()
        let item = try field(1, [65, 0]) + field(26, [7]) + field(12, [67])
        let playing = try field(0, [1]) + field(1, [0, 0, 3, 232])
        media.update(IAP2Message(id: 0x5001, parameters: [
            IAP2Parameter(id: 1, value: playing), IAP2Parameter(id: 0, value: item)]))
        XCTAssertEqual(media.track.position, 1000)
        XCTAssertEqual(media.track.artist, "C")
        XCTAssertFalse(media.track.visible(in: .map, navigating: false))
        XCTAssertTrue(media.track.visible(in: .automatic, navigating: false))
        var route = ClusterRoute()
        route.receive(IAP2Message(id: 0x5201, parameters: [IAP2Parameter(id: 1, value: Data([1]))]), now: 1)
        XCTAssertFalse(media.track.visible(in: .automatic, navigating: route.isNavigating))
        XCTAssertTrue(media.track.visible(in: .music, navigating: route.isNavigating))
        route.receive(IAP2Message(id: 0x5201, parameters: [IAP2Parameter(id: 1, value: Data([2]))]), now: 2)
        XCTAssertTrue(media.track.visible(in: .automatic, navigating: route.isNavigating))
        XCTAssertNil(media.transfer(Data([8, 4])))
        XCTAssertEqual(media.transfer(Data([7, 4])), Data([7, 1]))
        XCTAssertNil(media.transfer(Data([7, 0x80, 0xff, 0xd8])))
        XCTAssertEqual(media.transfer(Data([7, 0x40, 0xff])), Data([7, 5]))
        XCTAssertNotNil(media.track.artwork)
        let old = media.track
        media.update(IAP2Message(id: 0x5001, parameters: [IAP2Parameter(id: 0, value: try field(4, [1]))]))
        XCTAssertEqual(media.track, old)
        media.update(IAP2Message(id: 0x5001, parameters: [IAP2Parameter(id: 0, value: try field(1, [66]))]))
        XCTAssertEqual(media.track.title, "B")
        XCTAssertEqual(media.track.artist, "")
        XCTAssertNil(media.track.artwork)
        XCTAssertNil(media.track.position)
        XCTAssertNil(media.transfer(Data([7, 0xc0, 0xff, 0xd8, 0xff])))
        media.update(IAP2Message(id: 0x5001, parameters: [IAP2Parameter(id: 1, value: try field(0, [2]))]))
        XCTAssertFalse(media.track.visible(in: .automatic, navigating: false))
        XCTAssertTrue(media.track.visible(in: .music, navigating: false))
    }

    func testIsolatedClusterSceneDrawsAndRejectsInvalidResources() throws {
        let scene = try UltraScene()
        let source = Data("""
        local layer = CP.DPLayer.create()
        layer.frame = CP.DPRect(0, 0, 10, 10)
        layer.backgroundColor = CP.DPColor(1, 0, 0, 1)
        CP.setRootLayer("Cluster_Display", layer)
        assert(io == nil and os == nil)
        assert(CP.getVehicleData({2})[2] == CP.INVALIDVALUE)
        local limits = CP.getVehicleData({4, 5})
        assert(limits[4] == 80 and limits[5] == 50)
        assert(next(CP.setVehicleData({[2] = 42})) == nil)
        local speeds = {0, 0, 42, 0}
        local task = CP.DPLuaTask.create()
        task:run(function()
            for index, expected in ipairs({CP.INVALIDVALUE, 0, 85, CP.INVALIDVALUE}) do
                coroutine.yield()
                local values = CP.getVehicleData({2, 3, 8, 22})
                assert(values[8] == expected and values[22] == expected)
                assert(math.abs(values[2] - speeds[index]) < 1e-6 and
                       math.abs(values[3] - speeds[index] / 1.609344) < 1e-6)
                local dial = CP.getVehicleData({18, 21})
                if expected == 85 then
                    assert(values[2] == 42 and dial[18] == 6800 and dial[21] == CP.INVALIDVALUE)
                    local t = CP.getVehicleData({26, 28, 29, 30, 31, 37})
                    assert(t[26] == 98 and t[28] == 151 and t[29] == false)
                    assert(t[30] == 1082 and t[31] == 32 and t[37] == 0)
                else
                    assert(dial[18] == CP.INVALIDVALUE and dial[21] == CP.INVALIDVALUE)
                end
            end
        end)
        """.utf8)
        XCTAssertThrowsError(try scene.add("../main.lua", source))
        XCTAssertThrowsError(try scene.add("main.luac", source))
        try scene.add("main.lua", source)
        let color = UltraLayout.Palette(id: "custom", light: "", dark: "")
        let layout = UltraLayout(id: "6C45CC47-EC01-527A-B40D-1316AA9C936F", name: "test", active: [:], palettes: [color])
        let choice = UltraSelection(layout: layout, palette: color, dark: true)
        try scene.start(display: "Cluster_Display", selection: choice, speedScale: .urban)
        XCTAssertEqual(try scene.tick(0, UltraReadings()), 1)
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 10, height: 10, bitsPerComponent: 8,
                                          bytesPerRow: 40, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        try scene.draw(in: ctx)
        let bytes = try XCTUnwrap(ctx.data).assumingMemoryBound(to: UInt8.self)
        XCTAssertEqual(Array(UnsafeBufferPointer(start: bytes, count: 4)), [255, 0, 0, 255])
        XCTAssertEqual(try scene.tick(0.1, UltraReadings(charge: 0)), 1)
        XCTAssertEqual(try scene.tick(0.2, UltraReadings(kmh: 42, charge: 85, range: 98, frontC: 0, rearC: 32),
                                     dial: UltraRightInstrument(.init(charge: 85, powerWatts: 3250), dual: true)), 1)
        XCTAssertEqual(try scene.tick(0.3, UltraReadings()), 1)
        XCTAssertThrowsError(try scene.tick(-1, UltraReadings()))
        XCTAssertThrowsError(try scene.draw(in: ctx))

        let bad = try UltraScene()
        try bad.add("main.lua", Data("require('../escape')".utf8))
        XCTAssertThrowsError(try bad.start(display: "Cluster_Display", selection: choice))
    }

    func testDestOutChildIsIsolatedToItsParentGroup() throws {
        let scene = try UltraScene()
        let source = Data("""
        assert(CP.DPLayer.BLEND.DESTOUT == 8)
        local root = CP.DPLayer.create()
        root.frame = CP.DPRect(0, 0, 10, 10)
        local base = CP.DPLayer.create()
        base.frame = CP.DPRect(0, 0, 10, 10)
        base.backgroundColor = CP.DPColor(0, 1, 0, 1)
        root:addSublayer(base)
        local parent = CP.DPLayer.create()
        parent.frame = CP.DPRect(0, 0, 10, 10)
        parent.backgroundColor = CP.DPColor(0, 0, 1, 1)
        root:addSublayer(parent)
        local cut = CP.DPLayer.create()
        cut.frame = CP.DPRect(3, 3, 4, 4)
        cut.backgroundColor = CP.DPColor(1, 1, 1, 1)
        cut.blendMode = CP.DPLayer.BLEND.DESTOUT
        parent:addSublayer(cut)
        CP.setRootLayer("Cluster_Display", root)
        """.utf8)
        try scene.add("main.lua", source)
        let color = UltraLayout.Palette(id: "custom", light: "", dark: "")
        let layout = UltraLayout(id: "6C45CC47-EC01-527A-B40D-1316AA9C936F", name: "test", active: [:], palettes: [color])
        let choice = UltraSelection(layout: layout, palette: color, dark: true)
        try scene.start(display: "Cluster_Display", selection: choice)
        XCTAssertGreaterThan(try scene.tick(0, UltraReadings()), 0)
        let width = 10, height = 10
        let ctx = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        try scene.draw(in: ctx)
        let bytes = try XCTUnwrap(ctx.data).assumingMemoryBound(to: UInt8.self)
        func pixel(_ x: Int, _ y: Int) -> [UInt8] {
            let offset = (y * width + x) * 4
            return Array(UnsafeBufferPointer(start: bytes + offset, count: 4))
        }
        XCTAssertEqual(pixel(5, 5), [0, 255, 0, 255], "DESTOUT must reveal the opaque base")
        XCTAssertEqual(pixel(1, 1), [0, 0, 255, 255], "neighboring parent color must stay unchanged")
        XCTAssertEqual(pixel(8, 8), [0, 0, 255, 255])
    }

    func testThemeImportRejectsWrongFileAndRepackedArchive() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertThrowsError(try UltraTheme.read(file)) {
            XCTAssertEqual($0 as? UltraTheme.ImportError, .unreadable)
        }
        try Data("not a CarDDP ZIP".utf8).write(to: file)
        XCTAssertThrowsError(try UltraTheme.read(file)) {
            XCTAssertEqual($0 as? UltraTheme.ImportError, .notArchive)
        }
        var untrusted = Data([0x50, 0x4b, 3, 4])
        untrusted.append(Data(count: 1_048_576))
        try untrusted.write(to: file)
        XCTAssertThrowsError(try UltraTheme.read(file)) {
            XCTAssertEqual($0 as? UltraTheme.ImportError, .unsupported)
        }
    }

    func testThemeHandshakeAndFallback() throws {
        let id = "02:03:04:05:06:07"
        let normal = try AccessoryMessages.identification(name: "Test", deviceID: id, requestUltra: false)
        let legacy = try AccessoryMessages.identification(name: "Test", deviceID: id)
        XCTAssertEqual(try normal.encoded(), try legacy.encoded())
        let ultra = try AccessoryMessages.identification(name: "Test", deviceID: id, requestUltra: true)
        let transport = try XCTUnwrap(ultra.parameters.first { $0.id == 24 })
        let fields = try IAP2Parameter.parse(transport.value)
        XCTAssertEqual(fields.last?.id, 5)
        XCTAssertEqual(fields.last?.value, Data())
        XCTAssertFalse(fields.contains { $0.id == 6 })
        let start = try AccessoryMessages.startSession(address: "::1", port: 7000, deviceID: id, theme: ("example", 985, "19.0"))
        let asset = try XCTUnwrap(start.parameters.first { $0.id == 7 })
        XCTAssertEqual(try IAP2Parameter.parse(asset.value).last?.value, Data([0, 0, 3, 217]))
        let fallback = try AccessoryMessages.startSession(address: "::1", port: 7000, deviceID: id)
        XCTAssertFalse(fallback.parameters.contains { $0.id >= 6 })
    }

    func testThemedWirelessStartupChoosesOneTransport() throws {
        let wifi = try AccessoryMessages.WiFi(ssid: "test", password: "", channel: 1)
        let key = Data(repeating: 42, count: 32)
        let id = "02:03:04:05:06:07"
        let wireless = try AccessoryMessages.startSession(address: "10.0.0.1", port: 7000, deviceID: id,
            wifi: wifi, airPlayPublicKey: key, theme: ("example", 985, "19.0"))
        XCTAssertEqual(wireless.parameters.map(\.id), [1, 2, 3, 4, 5, 6, 7])
        XCTAssertEqual(wireless.parameters.first { $0.id == 4 }?.value, Data((String(repeating: "2a", count: 32) + "\0").utf8))
        let ordinary = try AccessoryMessages.startSession(address: "10.0.0.1", port: 7000, deviceID: id, wifi: wifi)
        XCTAssertEqual(ordinary.parameters.map(\.id), [0, 1, 2, 3, 4, 5])
    }

    func testUltraOnlyReleasesPermanentAccessoryScreen() throws {
        let request = try XCTUnwrap(UltraAttempt.releaseScreen(["resourceID": 1, "entity": 2, "permanentEntity": 2]))
        XCTAssertEqual(request["type"] as? String, "changeModes")
        let params = try XCTUnwrap(request["params"] as? Fields)
        XCTAssertEqual(params["resources"] as? [[String: Int]], [["resourceID": 1, "transferType": 2]])
        for (id, owner, permanent) in [(2, 2, 2), (1, 1, 1), (1, 2, 1), (1, 1, 2)] {
            XCTAssertNil(UltraAttempt.releaseScreen(["resourceID": id, "entity": owner, "permanentEntity": permanent]))
        }
        XCTAssertNil(UltraAttempt.releaseScreen([:]))
    }

    func testFragmentedAndCoalescedData() throws {
        var frames = UltraFrames()
        var sync = UltraFrames.pack(Data([1, 2]))
        sync.replaceSubrange(4..<8, with: "sync".utf8)
        sync[12] = 42
        sync[27] = 99
        XCTAssertTrue(try frames.receive(sync.prefix(19)).isEmpty)
        let packets = try frames.receive(Data(sync.dropFirst(19)) + UltraFrames.pack(Data([3])))
        XCTAssertEqual(packets.map(\.message), [Data([1, 2]), Data([3])])
        let reply = try XCTUnwrap(packets.first?.receipt)
        XCTAssertEqual(reply[12], 42)
        XCTAssertEqual(reply[27], 99)
        XCTAssertTrue(try frames.receive(reply).isEmpty)
        XCTAssertThrowsError(try frames.receive(Data(count: 32)))
    }

    func testStreamNumberNormalization() {
        XCTAssertEqual(UltraFrames.streamID(NSNumber(value: Int64(-1))), UInt64.max)
        XCTAssertEqual(UltraFrames.streamID(String(UInt64.max)), UltraFrames.streamID("-1"))
        XCTAssertEqual(UltraFrames.streamID(NSNumber(value: 123)), 123)
        XCTAssertNil(UltraFrames.streamID(true))
        XCTAssertNil(UltraFrames.streamID(1.5))
        XCTAssertNil(UltraFrames.streamID("01"))
    }

    func testNumericKeysReferencesAndBounds() throws {
        let dict = try UltraPack.decode(Data([0xe2, 0x41, 0x61, 0x31, 0x00, 0x0f, 0x41, 0x62, 0xa1]))
        XCTAssertEqual(dict["a"] as? Int, 3840)
        XCTAssertEqual(dict["b"] as? Int, 3840)
        let id = UUID()
        XCTAssertEqual(try UltraPack.decode(UltraPack.encode(["id": id]))["id"] as? UUID, id)
        let values = [3842: -6727, 3843: 186, 64000: 500]
        XCTAssertEqual(try UltraPack.decode(UltraPack.encode(values)) as? [Int: Int], values)
        XCTAssertThrowsError(try UltraPack.decode(Data([0xe1, 0x08, 0xa0])))
        XCTAssertThrowsError(try UltraPack.decode(Data([0xef, 0x08, 0x08])))
        XCTAssertThrowsError(try UltraPack.decode(Data([0xe0, 0])))
    }

    func testSpeedScaleKeepsLiveSpeedIndependentOfDialRange() throws {
        XCTAssertEqual(UltraSpeedScale.allCases.map { $0.rawValue }, [300, 40, 60, 80, 100, 120])
        XCTAssertEqual(UltraSpeedScale.allCases.map { $0.mph }, [186, 25, 37, 50, 62, 75])
        XCTAssertNil(UltraSpeedScale.city.fraction(nil))
        XCTAssertEqual(UltraSpeedScale.city.fraction(30), 0.5)
        XCTAssertEqual(UltraSpeedScale.city.fraction(85), 1)
        for scale in UltraSpeedScale.allCases {
            let sample = UltraReadings(kmh: 85)
            let vehicle = UltraVehicle(labels: [], sample: sample, speedScale: scale)
            let plugins = try XCTUnwrap(vehicle.info["pluginConfigs"] as? [Fields])
            let accessories = try XCTUnwrap(plugins.first?["accessories"] as? [Fields])
            let services = try XCTUnwrap(accessories.first?["services"] as? [Fields])
            let fields = try XCTUnwrap(services.first?["characteristics"] as? [Fields])
            func initial(_ id: Int) -> Int? {
                fields.first { $0["iid"] as? Int == id }?["initialValue"] as? Int
            }
            XCTAssertEqual(initial(3842), 85)
            XCTAssertEqual(initial(3844), scale.rawValue)
            XCTAssertEqual(initial(3845), scale.mph)
        }
    }

    func testRightDialAvailabilityRespectsNavigation() throws {
        let dual = ["Cobranded", "DigiRing", "DigiBand", "DigiBandTicks", "Modular"]
        let other = ["SingleDigiRing", "SingleDigiBand", "SingleDigiBandTicks", "MapsMedia"]
        for name in dual + other {
            var layout = UltraLayout(id: name, name: name, active: [:], palettes: [])
            if dual.contains(name) {
                let rect = try XCTUnwrap(layout.rightInstrument)
                XCTAssertFalse(rect.intersects(layout.mapRect))
                layout.zones = ["DCA_Map": rect]
                XCTAssertNil(layout.rightInstrument)
            } else {
                XCTAssertNil(layout.rightInstrument)
            }
        }
    }

    func testUltraReadoutFallbackAndTemperatureSources() {
        var sample = UltraReadings(front: 2.1, previousRear: 2.5, frontC: 0, rearC: 31,
                                   batteryC: 36, mosC: 42, weatherC: 17)
        XCTAssertEqual(sample.outside(.front), 0)
        XCTAssertEqual(sample.outside(.weather), 17)
        XCTAssertEqual(sample.temperature(.rear), 31)
        XCTAssertEqual(sample.temperature(.battery), 36)
        XCTAssertEqual(sample.temperature(.mos), 42)
        sample.frontC = nil
        XCTAssertEqual(sample.outside(.front), 17)
        XCTAssertEqual(UltraRightInstrument(sample, dual: false).center(.power), .pressure)
        sample.charge = 90
        sample.powerWatts = -600
        for scale in UltraDisplayOptions.Limit.allCases {
            let gauge = UltraRightInstrument(sample, dual: false, options: .init(track: .power, limit: scale))
            XCTAssertEqual(gauge.center(.pressure), .pressure)
            XCTAssertEqual(gauge.trackFraction ?? -1, 600 / Double(scale.rawValue), accuracy: 0.0001)
            XCTAssertEqual(gauge.powerKW, -0.6)
        }
        sample.front = nil
        sample.previousRear = nil
        XCTAssertEqual(UltraRightInstrument(sample, dual: false).center(.pressure), .battery)
    }

    func testRightTracksStayIndependentOfTextAndEachOther() {
        let both = UltraRightInstrument(.init(charge: 86, powerWatts: 3250), dual: true)
        XCTAssertEqual(both.trackFraction, 0.86)
        XCTAssertEqual(both.bandFraction, 1)
        XCTAssertEqual(both.maximum, 2)
        XCTAssertEqual(both.center(.power), .power)
        XCTAssertEqual(both.center(.battery), .battery)
        let battery = UltraRightInstrument(.init(charge: 86), dual: true)
        XCTAssertEqual(battery.trackFraction, 0.86)
        XCTAssertNil(battery.bandFraction)
        XCTAssertEqual(battery.center(.power), .battery)
        XCTAssertEqual(battery.maximum, 2)
        let power = UltraRightInstrument(.init(powerWatts: -1250), dual: true)
        XCTAssertEqual(power.powerKW, -1.25)
        XCTAssertEqual(power.bandFraction, 0.625)
        XCTAssertNil(power.trackFraction)
        XCTAssertEqual(power.center(.battery), .power)
        let invalid = UltraRightInstrument(.init(charge: 101, powerWatts: .nan), dual: true)
        XCTAssertNil(invalid.trackFraction)
        XCTAssertNil(invalid.bandFraction)
        let zero = UltraRightInstrument(.init(charge: 0, powerWatts: 0), dual: true)
        XCTAssertEqual(zero.bandFraction, 0)
        XCTAssertEqual(zero.trackFraction, 0)
        let single = UltraRightInstrument(.init(charge: 90, powerWatts: 3250), dual: false)
        XCTAssertNil(single.bandFraction)
        XCTAssertEqual(single.trackFraction, 0.9)
        XCTAssertEqual(single.maximum, 100)
    }

    func testHistoricalTemperaturesStayLocalAndRespectSourceSelection() {
        var sample = UltraReadings(weatherC: 10, previousFrontC: 8, previousRearC: 0)
        XCTAssertEqual(sample.temperature(.rear), 0)
        XCTAssertNil(sample.temperature(.battery))
        XCTAssertNil(sample.temperature(.mos))
        XCTAssertEqual(sample.outside(.front), 8)
        XCTAssertEqual(sample.outside(.weather), 10)
        sample.rearC = 12
        sample.frontC = 7
        XCTAssertEqual(sample.temperature(.rear), 12)
        XCTAssertEqual(sample.outside(.front), 7)
    }

    func testPreviousPressureIsDisplayOnlyAndIndependentPerWheel() {
        var sample = UltraReadings(previousFront: 2.25, previousRear: 2.5)
        XCTAssertEqual(Array(sample.displayRows.suffix(2)), ["2.25 bar", "2.50 bar"])
        XCTAssertEqual(Array(sample.rows.suffix(2)), ["—", "—"])
        sample.front = 2.35
        XCTAssertEqual(Array(sample.displayRows.suffix(2)), ["2.35 bar", "2.50 bar"])
        XCTAssertEqual(Array(sample.rows.suffix(2)), ["2.35 bar", "—"])
        sample.rear = 2.6
        XCTAssertEqual(sample.displayRows, sample.rows)
        let invalid = UltraReadings(previousFront: .nan, previousRear: -1)
        XCTAssertEqual(invalid.displayRows, UltraReadings().rows)
    }

    func testReadSubscribeExpireAndRejectControl() throws {
        let sample = UltraReadings(kmh: 50, charge: 63, front: 2.4, previousRear: 2.6)
        let vehicle = UltraVehicle(labels: ["SOC", "km", "F", "R"], sample: sample)
        XCTAssertTrue(PropertyListSerialization.propertyList(vehicle.info, isValidFor: .binary))
        func inner(_ packet: Data) throws -> UltraPack.Map {
            try UltraPack.decode(XCTUnwrap(UltraPack.decode(packet)["pluginData"] as? Data))
        }
        func ask(_ cmd: String, _ values: Any) throws -> UltraPack.Map {
            let payload = try UltraPack.encode(["command": cmd, "transactionID": 17, "values": values] as Fields)
            let message = try UltraPack.encode(["pluginID": 0, "pluginData": payload] as Fields)
            return try inner(XCTUnwrap(vehicle.receive(message)))
        }
        XCTAssertEqual(try ask("configRequest", [Int]())["command"] as? String, "configResponse")
        let config = try UltraPack.encode(["command": "configRequest"] as Fields)
        let request = try UltraPack.encode(["pluginID": 0, "pluginData": config] as Fields)
        let pushed = try inner(XCTUnwrap(vehicle.receive(request)))
        XCTAssertEqual(pushed["command"] as? String, "configNotify")
        XCTAssertNil(pushed["transactionID"])
        let subscribed = try ask("registerRequest", [3842, 3843, 1304, 1320, 1328, 9999])
        XCTAssertEqual(subscribed["transactionID"] as? Int, 17)
        let values = try XCTUnwrap(subscribed["values"] as? UltraPack.Map)
        XCTAssertEqual(values[3843] as? Int, 31)
        XCTAssertEqual(values[1304] as? String, "63%")
        XCTAssertEqual(values[1320] as? String, "2.40 bar")
        XCTAssertEqual(values[1328] as? String, "—")
        XCTAssertEqual((subscribed["errors"] as? [Int: Int])?[9999], -6727)
        XCTAssertEqual((try ask("writeRequest", [3842: 11])["errors"] as? [Int: Int])?[3842], -6727)
        XCTAssertEqual((try ask("controlRequest", [1: 11])["errors"] as? [Int: Int])?[1], -6735)
        XCTAssertNil(try vehicle.update(sample))
        let expired = try inner(XCTUnwrap(vehicle.update(UltraReadings())))
        XCTAssertEqual((expired["errors"] as? [Int: Int])?[3842], -6727)
        XCTAssertEqual(expired["command"] as? String, "updateNotify")
        XCTAssertNil(try vehicle.update(UltraReadings()))
        XCTAssertEqual(try ask("unregisterRequest", "*")["command"] as? String, "unregisterResponse")
        XCTAssertNil(try vehicle.update(sample))
        let all = try ask("registerRequest", "*")
        XCTAssertEqual((all["values"] as? UltraPack.Map)?[3842] as? Int, 50)
        _ = try ask("unregisterRequest", [3842])
        let change = try inner(XCTUnwrap(vehicle.update(UltraReadings(kmh: 60))))
        XCTAssertNil((change["values"] as? UltraPack.Map)?[3842])
        vehicle.resetSubscriptions()
        XCTAssertNil(try vehicle.update(sample))
    }

    func testPinnedModuleInterpreterAndSandbox() throws {
        let source = Data(#"local v: number = 40; return {name="DigiRing", rect={{v+2,3},{600,480}}}"#.utf8)
        let vm = try XCTUnwrap(UltraModule(source))
        XCTAssertEqual(vm.text("name"), "DigiRing")
        XCTAssertEqual(vm.frame("rect"), CGRect(x: 42, y: 3, width: 600, height: 480))
        XCTAssertNil(vm.number("rect/#1/#9"))
        XCTAssertNil(UltraModule(Data("return require('anything')".utf8)))
        XCTAssertNil(UltraModule(Data("return os.time()".utf8)))
        XCTAssertNil(UltraModule(Data("return false".utf8)))
        XCTAssertNil(UltraModule(Data([0, 1, 2, 3])))
    }

    func testRetiredStartupSelectionMigratesWithoutChangingLocalPreference() throws {
        let suite = "UltraTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(UltraAttempt.load(defaults), .managed)
        defaults.set("plugin", forKey: UltraAttempt.preference)
        XCTAssertEqual(UltraAttempt.load(defaults), .managed)
        XCTAssertEqual(defaults.string(forKey: UltraAttempt.preference), "managed")
        defaults.set("local", forKey: UltraAttempt.preference)
        XCTAssertEqual(UltraAttempt.load(defaults), .local)
        XCTAssertEqual(defaults.string(forKey: UltraAttempt.preference), "local")
    }

    func testNativeUltraDeviceRequirementIsConservative() {
        for identifier in ["iPhone13,1", "iPhone13,2", "iPhone13,3", "iPhone13,4",
                           "iPhone14,2", "iPhone14,6", "iPhone15,4", "iPhone16,1",
                           "iPhone17,1", "iPhone20,2"] {
            XCTAssertTrue(UltraAttempt.supportsNativeDevice(identifier), identifier)
        }
        for identifier in ["iPhone12,1", "iPhone12,8", "iPhone13,0", "iPhone13,5",
                           "iPhone13", "iPhone13,1,2", "iPhone14", "iPhone14,0",
                           "iPhone14,-1", "iPhone14,+1", "iPhone14,01", "iPhone014,1",
                           "iPhone 14,1", "iPhone14,1 ", "iPhone14,1a", "iPhone14,",
                           "iPhone,1", "iPhone", "ipad13,1", "iPad13,1", "iPod9,1",
                           "arm64", "x86_64", "", "unknown"] {
            XCTAssertFalse(UltraAttempt.supportsNativeDevice(identifier), identifier)
        }
    }

    func testNativeUltraRequiresBothSupportedOSAndDevice() {
        XCTAssertFalse(UltraAttempt.supportsNative(modelIdentifier: "iPhone15,2",
                                                   operatingSystemSupportsUltra: false))
        XCTAssertFalse(UltraAttempt.supportsNative(modelIdentifier: "iPhone13,1",
                                                   operatingSystemSupportsUltra: false))
        XCTAssertFalse(UltraAttempt.supportsNative(modelIdentifier: "iPhone12,1",
                                                   operatingSystemSupportsUltra: true))
        XCTAssertFalse(UltraAttempt.supportsNative(modelIdentifier: "iPad13,1",
                                                   operatingSystemSupportsUltra: true))
        XCTAssertFalse(UltraAttempt.supportsNative(modelIdentifier: "arm64",
                                                   operatingSystemSupportsUltra: true))
        XCTAssertTrue(UltraAttempt.supportsNative(modelIdentifier: "iPhone13,1",
                                                  operatingSystemSupportsUltra: true))
        XCTAssertTrue(UltraAttempt.supportsNative(modelIdentifier: "iPhone16,2",
                                                  operatingSystemSupportsUltra: true))
    }

    func testUnsupportedDevicesUseLocalWithoutOverwritingSavedPreference() throws {
        let suite = "UltraTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        // A new device on an older iOS version has no saved preference.
        XCTAssertEqual(UltraAttempt.effectiveLoad(defaults, nativeSupported: false), .local)
        XCTAssertNil(defaults.string(forKey: UltraAttempt.preference))
        XCTAssertEqual(UltraAttempt.effective(raw: nil, nativeSupported: false), .local)

        // An existing managed choice takes effect as local and survives the fallback.
        defaults.set(UltraAttempt.managed.rawValue, forKey: UltraAttempt.preference)
        XCTAssertEqual(UltraAttempt.effectiveLoad(defaults, nativeSupported: false), .local)
        XCTAssertEqual(defaults.string(forKey: UltraAttempt.preference), "managed")
        XCTAssertEqual(UltraAttempt.effective(raw: "managed", nativeSupported: false), .local)

        // Upgrading to a supported system or device restores the saved choice.
        XCTAssertEqual(UltraAttempt.effectiveLoad(defaults, nativeSupported: true), .managed)
        XCTAssertEqual(UltraAttempt.effective(raw: "managed", nativeSupported: true), .managed)

        // A supported device keeps an explicit local choice.
        defaults.set(UltraAttempt.local.rawValue, forKey: UltraAttempt.preference)
        XCTAssertEqual(UltraAttempt.effectiveLoad(defaults, nativeSupported: true), .local)
        XCTAssertEqual(UltraAttempt.effectiveLoad(defaults, nativeSupported: false), .local)
        XCTAssertEqual(UltraAttempt.effective(raw: "local", nativeSupported: true), .local)
        XCTAssertEqual(UltraAttempt.effective(raw: "local", nativeSupported: false), .local)
        XCTAssertEqual(UltraAttempt.effective(raw: "plugin", nativeSupported: true), .managed)
    }

    func testManagedNegotiationAndIndependentLanes() {
        let offer = ["hevc", "iAPChannel", "uiSync", "vehicleStateProtocol"]
        XCTAssertEqual(UltraProfile.enabled(offer, installed: true, canDecodeHEVC: true), ["uiSync", "hevc"])
        XCTAssertEqual(UltraProfile.enabled(offer, installed: false, canDecodeHEVC: true), ["vehicleStateProtocol"])
        XCTAssertTrue(UltraProfile.enabled(["iAPChannel", "vehicleStateProtocol"], installed: true,
                                           canDecodeHEVC: true).isEmpty)
        XCTAssertTrue(UltraProfile.enabled(offer, installed: true, canDecodeHEVC: true, attempt: .local).isEmpty)
        for index in 1...4 {
            let ids = (1...4).map { UltraProfile.streamID(isIAP: $0 == index, reserved: true, ordinal: $0) }
            XCTAssertEqual(Set(ids).count, 4)
            XCTAssertEqual(ids[index - 1], 1)
        }
        XCTAssertEqual(UltraProfile.streamID(isIAP: false, reserved: false, ordinal: 1), 1)
    }

    func testIAPLinkOverCommunicationFrames() throws {
        var link = UltraIAPLink()
        let handshake = try link.opening()
        var stream = UltraFrames()
        var packet = UltraFrames.pack(handshake)
        packet.replaceSubrange(16..<20, with: "comm".utf8)
        XCTAssertTrue(try stream.receive(packet.prefix(8)).isEmpty)
        let frame = try XCTUnwrap(stream.receive(packet.dropFirst(8)).first)
        XCTAssertTrue(frame.isCommunication)
        XCTAssertTrue(try link.receive(frame.message.prefix(7)).replies.isEmpty)
        XCTAssertEqual(try link.receive(frame.message.dropFirst(7)).replies.count, 1)
        XCTAssertTrue(link.linked)
        let update = IAP2Message(id: 0x5201)
        let bytes = try update.encoded()
        let first = try IAP2Packet(control: 0x40, sequence: 3, acknowledgement: 0, session: 10,
                                   payload: bytes.prefix(4)).encoded()
        let last = try IAP2Packet(control: 0x40, sequence: 4, acknowledgement: 0, session: 10,
                                  payload: bytes.dropFirst(4)).encoded()
        XCTAssertTrue(try link.receive(first).messages.isEmpty)
        XCTAssertEqual(try link.receive(first + last).messages, [update])
        XCTAssertThrowsError(try link.receive(Data([0, 0])))
    }

    func testUltraWeatherSlotUsesConditionsNotTireTemperature() {
        var values = UltraReadings(frontC: 6, weatherC: 18)
        XCTAssertNil(values.weatherSymbol(isDay: true))
        values.weatherCode = 0
        XCTAssertEqual(values.weatherSymbol(isDay: true), "sun.max.fill")
        XCTAssertEqual(values.weatherSymbol(isDay: false), "moon.stars.fill")
        values.weatherCode = 1
        XCTAssertEqual(values.weatherSymbol(isDay: true), "sun.max.fill")
        XCTAssertEqual(values.weatherSymbol(isDay: false), "moon.stars.fill")
        values.weatherCode = 2
        XCTAssertEqual(values.weatherSymbol(isDay: true), "cloud.sun.fill")
        XCTAssertEqual(values.weatherSymbol(isDay: false), "cloud.moon.fill")
        values.weatherCode = 3
        XCTAssertEqual(values.weatherSymbol(isDay: true), "cloud.fill")
        values.weatherCode = 61
        XCTAssertEqual(values.weatherSymbol(isDay: true), "cloud.rain.fill")
        XCTAssertEqual(values.weatherSymbol(isDay: false), "cloud.rain.fill")
        XCTAssertEqual(values.outside(.front), 6)
        values.weatherCode = -1
        XCTAssertNil(values.weatherSymbol(isDay: true))
        XCTAssertNil(values.weatherSymbol(isDay: false))
    }

    func testUltraWeatherDaylightFallsBackToPhoneLocalHour() {
        XCTAssertTrue(UltraReadings.daylight(isDay: true, hour: 23))
        XCTAssertFalse(UltraReadings.daylight(isDay: false, hour: 12))
        for hour in [0, 5, 18, 23] {
            XCTAssertFalse(UltraReadings.daylight(isDay: nil, hour: hour))
        }
        for hour in [6, 12, 17] {
            XCTAssertTrue(UltraReadings.daylight(isDay: nil, hour: hour))
        }
        let missing = UltraReadings(weatherCode: 0, weatherIsDay: nil)
        XCTAssertEqual(missing.weatherSymbol(isDay: UltraReadings.daylight(isDay: missing.weatherIsDay, hour: 12)),
                       "sun.max.fill")
        XCTAssertEqual(missing.weatherSymbol(isDay: UltraReadings.daylight(isDay: missing.weatherIsDay, hour: 18)),
                       "moon.stars.fill")
    }

    func testUltraSpeedRequiresPermissionAndForegroundOrBackgroundOptIn() {
        for foreground in [false, true] {
            for allow in [false, true] {
                XCTAssertFalse(UltraSpeedSample.mayUpdate(foreground: foreground, authorized: false,
                                                          backgroundAllowed: allow))
                XCTAssertEqual(UltraSpeedSample.mayUpdate(foreground: foreground, authorized: true,
                                                          backgroundAllowed: allow), foreground || allow)
            }
        }
    }

    func testUltraSpeedInvalidAndOldSamplesDoNotFreezeOrReplaceAFreshSpeed() {
        var sample = UltraSpeedSample()
        XCTAssertNil(sample.value(at: 90))
        sample.accept(metersPerSecond: 10, timestamp: 100, now: 101)
        for invalid in [-1, Double.nan, Double.infinity, 100] {
            sample.accept(metersPerSecond: invalid, timestamp: 101, now: 101)
        }
        sample.accept(metersPerSecond: 5, timestamp: 99, now: 101)
        sample.accept(metersPerSecond: 7, timestamp: 110, now: 101)
        XCTAssertEqual(sample.value(at: 105), 36)
        XCTAssertNil(sample.value(at: 105.1))
        sample.accept(metersPerSecond: 0, timestamp: 106, now: 106)
        XCTAssertEqual(sample.value(at: 106), 0)
        sample.accept(metersPerSecond: 11.6, timestamp: 107, now: 107)
        XCTAssertEqual(sample.value(at: 107), 42)
        XCTAssertEqual(sample.accepted, 3)
    }

    func testUltraInstrumentSilenceBacksOffAndRecoversAfterThreeAttempts() {
        var progress = UltraInstrumentProgress(now: 0)
        XCTAssertEqual(progress.check(now: 5, received: nil, decoded: nil, canRequest: true), .none)
        XCTAssertEqual(progress.check(now: 6, received: nil, decoded: nil, canRequest: false), .none)
        XCTAssertEqual(progress.attempts, 0)
        for t in [6.0, 16, 36, 96] {
            XCTAssertEqual(progress.check(now: t, received: nil, decoded: nil, canRequest: true),
                           .request(rebuild: false))
            XCTAssertEqual(progress.check(now: t + 2, received: nil, decoded: nil, canRequest: true), .none)
        }
        XCTAssertEqual(progress.check(now: 100, received: 99, decoded: 99, canRequest: true), .resumed)
        XCTAssertEqual(progress.check(now: 102, received: 101, decoded: 101, canRequest: true), .none)
        XCTAssertEqual(progress.attempts, 0)
        XCTAssertEqual(progress.check(now: 108, received: 101, decoded: 101, canRequest: true),
                       .request(rebuild: false))
    }

    func testUltraInstrumentStalledDecoderAndStaticMapAreDistinct() {
        var progress = UltraInstrumentProgress(now: 0)
        XCTAssertEqual(progress.check(now: 8, received: 7, decoded: 1, canRequest: true),
                       .request(rebuild: false))
        XCTAssertEqual(progress.check(now: 18, received: 17, decoded: 1, canRequest: true),
                       .request(rebuild: true))
        XCTAssertEqual(progress.check(now: 20, received: 19, decoded: 19, canRequest: true), .resumed)
        XCTAssertEqual(progress.check(now: 26, received: 19, decoded: 19, canRequest: true), .none)
        XCTAssertEqual(progress.check(now: 38, received: 19, decoded: 19, canRequest: true),
                       .request(rebuild: false))
    }

    func testUltraDisplayAndFeatureContract() throws {
        let offer = ["hevc", "uiSync", "vehicleStateProtocol"]
        XCTAssertEqual(UltraProfile.enabled(offer, installed: true, canDecodeHEVC: true), ["uiSync", "hevc"])
        XCTAssertTrue(UltraProfile.enabled(offer, installed: true, canDecodeHEVC: true, attempt: .local).isEmpty)
        XCTAssertTrue(UltraProfile.enabled(["uiSync"], installed: true, canDecodeHEVC: true).isEmpty)
        XCTAssertTrue(UltraProfile.enabled(offer, installed: true, canDecodeHEVC: false).isEmpty)
        XCTAssertEqual(UltraProfile.enabled(offer, installed: false, canDecodeHEVC: true), ["vehicleStateProtocol"])
        let a = UUID().uuidString, b = UUID().uuidString
        let streams: [Fields] = [["type": 110, "uuid": a], ["type": 111, "uuid": b]]
        let panels = UltraProfile.panels(streams, center: "Center_Display", cluster: "Cluster_Display")
        XCTAssertEqual(panels.compactMap { $0["uid"] as? String }, ["Center_Display", "Cluster_Display"])
        XCTAssertEqual(panels.compactMap { ($0["initialVideoStreams"] as? [Fields])?.first?["uuid"] as? String }, [a, b])
        XCTAssertEqual(panels.compactMap { $0["properties"] as? [String] },
                       [["DPManaged"], ["DPManaged", "showsInstruments"]])
        XCTAssertTrue(UltraProfile.panels([streams[0]], center: "center", cluster: "cluster").isEmpty)
    }

    func testUltraProfilesKeepPanelContractsSeparate() throws {
        let main = UUID().uuidString, alt = UUID().uuidString
        let streams: [Fields] = [["type": 110, "uuid": main], ["type": 111, "uuid": alt]]
        let panels = UltraProfile.panels(streams, center: "C", cluster: "D", attempt: .managed)
        XCTAssertEqual(panels.count, 2)
        for panel in panels {
            XCTAssertEqual(Set(panel.keys), Set(["uid", "properties", "initialVideoStreams"]))
        }
        XCTAssertTrue(UltraProfile.panels(streams, center: "C", cluster: "D", attempt: .local).isEmpty)
        let base: Fields = ["resources": [["resourceID": 1]], "appStates": [["appStateID": 1]]]
        let managed = UltraProfile.modes(base, attempt: .managed)
        XCTAssertEqual((managed["resources"] as? [Fields])?.count, 0)
        XCTAssertNil(managed["initialPermanentEntity"])
        let local = UltraProfile.modes(base, attempt: .local)
        XCTAssertEqual(local["resources"] as? [[String: Int]], [["resourceID": 1]])
        XCTAssertNil(local["initialPermanentEntity"])
        XCTAssertTrue(PropertyListSerialization.propertyList(managed, isValidFor: .binary))
    }

    func testUltraMainBarOnlyChangesTheMainDisplayContract() throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertEqual(UltraMainBar.load(defaults), .factory)
        defaults.set("unknown", forKey: UltraMainBar.preference)
        XCTAssertEqual(UltraMainBar.load(defaults), .factory)
        defaults.set(UltraView.separate.rawValue, forKey: UltraView.preference)
        defaults.set(UltraMainBar.sidebar.rawValue, forKey: UltraMainBar.preference)
        XCTAssertEqual(UltraMainBar.load(defaults), .sidebar)
        XCTAssertEqual(UltraView.load(defaults), .separate)
        let streams: [Fields] = [110, 111].map {
            ["type": $0, "uuid": UUID().uuidString, "widthPixels": 1920, "heightPixels": 720]
        }
        let original = UltraProfile.panels(streams, center: "C", cluster: "D")
        let side = UltraProfile.panels(streams, center: "C", cluster: "D", mainBar: .sidebar)
        XCTAssertEqual(side.count, 2)
        XCTAssertEqual(side.first?["properties"] as? [String], [])
        XCTAssertEqual(original.first?["properties"] as? [String], ["DPManaged"])
        var expected = original
        guard expected.count == 2 else { return XCTFail("Missing factory panel") }
        expected[0]["properties"] = [String]()
        XCTAssertEqual(side as NSArray, expected as NSArray)
        XCTAssertTrue(PropertyListSerialization.propertyList(side, isValidFor: .binary))
        let modes: Fields = ["resources": [["resourceID": 1], ["resourceID": 2]],
                             "appStates": [["appStateID": 1]]]
        let standard = UltraProfile.modes(modes, attempt: .managed, mainBar: .sidebar)
        XCTAssertEqual(standard as NSDictionary, modes as NSDictionary)
        XCTAssertTrue(UltraProfile.panels(streams, center: "C", cluster: "D",
                                          attempt: .local, mainBar: .sidebar).isEmpty)
    }

    func testUltraScreenDoesNotChangeSecondaryNavigation() throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertEqual(UltraView.load(defaults), .separate)
        defaults.set("unknown", forKey: UltraView.preference)
        XCTAssertEqual(UltraView.load(defaults), .separate)
        defaults.set(CarPlayClusterMode.combined.rawValue, forKey: CarPlayClusterMode.preference)
        for view in UltraView.allCases {
            defaults.set(view.rawValue, forKey: UltraView.preference)
            XCTAssertEqual(UltraView.load(defaults), view)
            XCTAssertEqual(CarPlayClusterMode.load(defaults), .combined)
        }
    }

    func testLocalUltraCombinedPreferenceIsIndependent() throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertEqual(CarPlayClusterMode.load(defaults), .main)
        XCTAssertEqual(CarPlayClusterMode.loadLocalUltra(defaults), .combined)
        defaults.set(CarPlayClusterMode.turn.rawValue, forKey: CarPlayClusterMode.preference)
        XCTAssertEqual(CarPlayClusterMode.load(defaults), .turn)
        XCTAssertEqual(CarPlayClusterMode.loadLocalUltra(defaults), .combined)
        for mode in CarPlayClusterMode.allCases {
            defaults.set(mode.rawValue, forKey: CarPlayClusterMode.localUltraPreference)
            XCTAssertEqual(CarPlayClusterMode.loadLocalUltra(defaults), mode == .main ? .combined : mode)
            XCTAssertEqual(CarPlayClusterMode.load(defaults), .turn)
        }
        defaults.set(CarPlayClusterMode.map.rawValue, forKey: CarPlayClusterMode.localUltraPreference)
        XCTAssertEqual(CarPlayClusterMode.loadLocalUltra(defaults), .map)
        XCTAssertEqual(CarPlayClusterMode.loadLocalUltra(try XCTUnwrap(UserDefaults(suiteName: name))), .map)
        defaults.set("unknown", forKey: CarPlayClusterMode.localUltraPreference)
        XCTAssertEqual(CarPlayClusterMode.loadLocalUltra(defaults), .combined)
        defaults.set(CarPlayClusterMode.combined.rawValue, forKey: CarPlayClusterMode.localUltraPreference)
        defaults.set(CarPlayClusterMode.custom.rawValue, forKey: CarPlayClusterMode.preference)
        XCTAssertEqual(CarPlayClusterMode.loadLocalUltra(defaults), .combined)
        XCTAssertEqual(CarPlayClusterMode.load(defaults), .custom)
        defaults.set(CarPlayClusterMode.main.rawValue, forKey: CarPlayClusterMode.preference)
        XCTAssertEqual(CarPlayClusterMode.load(defaults), .main)
        XCTAssertEqual(CarPlayClusterMode.loadLocalUltra(defaults), .combined)
        defaults.removeObject(forKey: CarPlayClusterMode.localUltraPreference)
        XCTAssertEqual(CarPlayClusterMode.loadLocalUltra(defaults), .combined)
        defaults.removeObject(forKey: CarPlayClusterMode.preference)
        defaults.set(true, forKey: "browserInstrumentMap")
        XCTAssertEqual(CarPlayClusterMode.load(defaults), .map)
        XCTAssertEqual(CarPlayClusterMode.loadLocalUltra(defaults), .combined)
        defaults.set(false, forKey: "browserInstrumentMap")
        XCTAssertEqual(CarPlayClusterMode.load(defaults), .main)
    }

    func testManagedWarmupAndLocalFallbackOverlaySelection() {
        XCTAssertEqual(UltraOverlaySource.resolve(attempt: .managed, frame: false, failed: false), .waiting)
        XCTAssertEqual(UltraOverlaySource.resolve(attempt: .managed, frame: true, failed: false), .factory)
        XCTAssertEqual(UltraOverlaySource.resolve(attempt: .managed, frame: false, failed: true), .local)
        XCTAssertEqual(UltraOverlaySource.resolve(attempt: .managed, frame: true, failed: true), .factory)
        XCTAssertEqual(UltraOverlaySource.resolve(attempt: .local, frame: false, failed: false), .local)
        XCTAssertEqual(UltraOverlaySource.resolve(attempt: .local, frame: false, failed: true), .local)
        XCTAssertEqual(UltraOverlaySource.resolve(attempt: .local, frame: true, failed: false), .factory)
        XCTAssertEqual(UltraOverlaySource.resolve(attempt: .local, frame: true, failed: true), .factory)
    }

    func testSceneSelectionRequiresNonMainViewAndVerifiedArchiveForLocal() {
        let color = UltraLayout.Palette(id: "custom", light: "", dark: "")
        let layout = UltraLayout(id: "ring", name: "DigiRing", active: [:], palettes: [color])
        let managed = UltraSelection(layout: layout, palette: color, dark: true)
        let local = UltraSelection(layout: layout, palette: color, dark: false)
        XCTAssertNil(UltraAttempt.managed.sceneSelection(.main, managed: managed, local: local, hasArchive: true))
        XCTAssertEqual(UltraAttempt.managed.sceneSelection(.cluster, managed: managed, local: local, hasArchive: false), managed)
        XCTAssertEqual(UltraAttempt.managed.sceneSelection(.pair, managed: managed, local: local, hasArchive: true), managed)
        XCTAssertNil(UltraAttempt.managed.sceneSelection(.separate, managed: nil, local: local, hasArchive: true))
        XCTAssertEqual(UltraAttempt.local.sceneSelection(.cluster, managed: nil, local: local, hasArchive: true), local)
        XCTAssertEqual(UltraAttempt.local.sceneSelection(.separate, managed: managed, local: local, hasArchive: true), local)
        XCTAssertNil(UltraAttempt.local.sceneSelection(.pair, managed: managed, local: local, hasArchive: false))
        XCTAssertNil(UltraAttempt.local.sceneSelection(.main, managed: managed, local: local, hasArchive: true))
        XCTAssertNil(UltraAttempt.local.sceneSelection(.cluster, managed: managed, local: nil, hasArchive: true))
    }

    func testUltraIdleRecoveryIsBoundedAndRequiresOnlyEmptyRecords() {
        XCTAssertEqual(UltraAttempt.managed.next, .local)
        XCTAssertNil(UltraAttempt.local.next)
        func idle(_ bytes: Int, main: Bool = false, ui: Bool = false, visible: Bool = false) -> Bool {
            UltraAttempt.stalled(mapBytes: bytes, emptyRecords: 7, mainStarted: main, uiRequested: ui, presented: visible)
        }
        XCTAssertTrue(idle(896))
        XCTAssertFalse(idle(897))
        XCTAssertFalse(idle(896, main: true))
        XCTAssertFalse(idle(896, ui: true))
        XCTAssertFalse(idle(896, visible: true))
    }

    func testLocalClusterNeedsLiveVideoAndNeverClaimsNativeSync() {
        for view in UltraView.allCases {
            XCTAssertNil(UltraAttempt.local.resolvedView(view, main: false, cluster: false, hasLayout: true))
            XCTAssertEqual(UltraAttempt.local.resolvedView(view, main: true, cluster: false, hasLayout: true), view)
            let fallback: UltraView? = view == .separate ? nil : .main
            XCTAssertEqual(UltraAttempt.local.resolvedView(view, main: true, cluster: false, hasLayout: false), fallback)
            XCTAssertEqual(UltraAttempt.managed.resolvedView(view, main: true, cluster: false, hasLayout: true), fallback)
        }
        XCTAssertEqual(UltraAttempt.local.resolvedView(.pair, main: false, cluster: true, hasLayout: true), .cluster)
        XCTAssertTrue(UltraProfile.panels([], center: "A", cluster: "B", attempt: .local).isEmpty)
    }

    private var consoleProfile: UltraConsoleProfile {
        .init(id: "primary", name: "Wallpaper", palette: "blue", palettes: ["blue", "green"], requiresDark: false)
    }

    func testManagedCenterRequestsItsOwnLayoutAndConfirmsAtVideoPTS() throws {
        let color = UltraLayout.Palette(id: "custom", light: "", dark: "")
        let cluster = UltraLayout(id: "ring", name: "Cobranded", active: ["zone": "map"], palettes: [color])
        let choice = UltraSelection(layout: cluster, palette: color, dark: false)
        var center = UltraSync(console: consoleProfile, selection: choice)
        let display = "Center_Display"
        func plist(_ fields: Fields) throws -> Data {
            try PropertyListSerialization.data(fromPropertyList: fields, format: .binary, options: 0)
        }
        func unpack(_ value: Any?) throws -> Fields {
            let bytes = try XCTUnwrap(value as? Data)
            return try XCTUnwrap(PropertyListSerialization.propertyList(from: bytes, format: nil) as? Fields)
        }
        func command(_ frame: Data) throws -> Fields {
            let packet = try UltraPack.decode(frame)
            XCTAssertEqual(packet["displayUUID"] as? String, display)
            let body = try unpack(packet["data"])
            return try unpack(body["data"])
        }
        _ = try center.begin(display: display)
        let ack = try plist(["type": 1, "ssn": 1, "psn": 1, "version": 2])
        let replies = try center.receive(panel: ["displayUUID": display, "data": ack])
        XCTAssertEqual(replies.count, 3)
        guard replies.count == 3 else { return }
        let request = try command(replies[1])
        XCTAssertEqual(request["type"] as? Int, 5)
        var fields = try XCTUnwrap(request["data"] as? Fields)
        XCTAssertEqual(fields["layoutID"] as? String, "primary")
        XCTAssertEqual(fields["paletteID"] as? String, "blue")
        XCTAssertEqual((fields["activeComponents"] as? Fields)?.count, 0)
        let allow = try command(replies[2])
        XCTAssertEqual(allow["type"] as? Int, 17)
        XCTAssertEqual((allow["data"] as? Fields)?["allow"] as? Bool, true)
        XCTAssertEqual(center.console?.confirmed, false)
        XCTAssertTrue(try center.receive(panel: ["displayUUID": display, "data": ack]).isEmpty)

        fields["pts"] = 8.5
        let completion = try plist(["type": 6, "data": fields])
        let payload = try plist(["type": 2, "ssn": 1, "psn": 2, "data": completion])
        XCTAssertEqual(try center.receive(panel: ["displayUUID": display, "data": payload]).count, 1)
        center.consoleFrame(8.3)
        XCTAssertEqual(center.console?.confirmed, false)
        center.consoleFrame(8.48)
        XCTAssertEqual(center.console?.confirmed, true)
        XCTAssertEqual(center.selected, choice)
        let focus = try center.refreshConsole(display: display, layout: false)
        let transfer = try command(XCTUnwrap(focus.first))
        XCTAssertEqual(transfer["type"] as? Int, 7)
        let token = try XCTUnwrap(center.console?.token)
        XCTAssertEqual((transfer["data"] as? Fields)?["tokenID"] as? Int, token)
        XCTAssertTrue(try center.refreshConsole(display: display, layout: false).isEmpty)
        _ = try center.begin(display: display)
        XCTAssertEqual(center.console?.confirmed, false)
        XCTAssertNotEqual(center.console?.token, token)
        XCTAssertFalse(center.ready)
    }

    func testConsoleRejectsStaleFocusAndOrdersTransitions() {
        var console = UltraConsole(profile: consoleProfile, dark: false)
        let token = console.token
        XCTAssertTrue(console.receive(8, ["tokenID": token + 1]).isEmpty)
        XCTAssertTrue(console.ownsFocus)
        XCTAssertEqual(console.receive(8, ["tokenID": token]).first?.type, 7)
        XCTAssertFalse(console.ownsFocus)
        _ = console.receive(7, ["tokenID": token])
        XCTAssertTrue(console.ownsFocus)
        _ = console.receive(9, ["isTransitioning": true])
        _ = console.receive(3, ["layoutID": "primary", "paletteID": "green"])
        _ = console.receive(2, ["pts": 10.0, "regions": ["home"]])
        _ = console.receive(2, ["pts": 9.0, "regions": ["bad"]])
        _ = console.receive(6, ["layoutID": "ring"])
        _ = console.receive(6, ["layoutID": "primary", "pts": 10.1])
        console.frame(9.8)
        XCTAssertTrue(console.transitioning)
        XCTAssertEqual(console.regions, 0)
        console.frame(10)
        XCTAssertEqual(console.regions, 1)
        XCTAssertFalse(console.confirmed)
        console.frame(10.1)
        XCTAssertTrue(console.confirmed)
        XCTAssertEqual(console.rejected, 3)
        XCTAssertEqual(console.palette, "green")
        _ = console.receive(19, ["preference": 2])
        XCTAssertTrue(console.dark)
        _ = console.receive(19, ["preference": 0])
        XCTAssertFalse(console.dark)
    }

    func testPinnedDownloadsAndOlderCenterCache() throws {
        XCTAssertEqual(Set(UltraTheme.assets.map(\.sha256)).count, 5)
        for asset in UltraTheme.assets {
            XCTAssertEqual(asset.url.host, "updates.cdn-apple.com")
            XCTAssertEqual(asset.url.scheme, "https")
            XCTAssertEqual(asset.sha256.count, 64)
            XCTAssertTrue((1...60_000_000).contains(asset.bytes))
            var old = UltraTheme(identifier: asset.identifier, version: asset.version,
                                 minimumSDKVersion: "19.0", cluster: "Cluster_Display",
                                 center: "Center_Display", layouts: [], ring: Data())
            XCTAssertNil(old.consoleProfile)
            old.archiveID = asset.sha256
            XCTAssertTrue(old.requiresDarkCluster)
            XCTAssertEqual(old.consoleProfile?.requiresDark, false)
            XCTAssertEqual(old.consoleProfile?.name, "Wallpaper")
            XCTAssertEqual(old.consoleProfile?.palette, "blue")
        }
        var sample = UltraCenterSample()
        XCTAssertFalse(sample.blank)
        sample.add(255)
        sample.add(252)
        XCTAssertTrue(sample.blank)
        sample.add(70)
        XCTAssertFalse(sample.blank)
    }

    func testActiveUiSyncResetAndLateReplies() throws {
        let color = UltraLayout.Palette(id: "green", light: "", dark: "")
        let layout = UltraLayout(id: "ring", name: "DigiRing", active: [:], palettes: [color])
        let choice = UltraSelection(layout: layout, palette: color, dark: false)
        var a = UltraSync(layouts: [], selection: choice, drivesCluster: false)
        var b = UltraSync(layouts: [layout], selection: choice)
        let request = try UltraPack.decode(a.begin(display: "Center_Display"))
        XCTAssertEqual(request["displayUUID"] as? String, "Center_Display")
        XCTAssertNil(try a.bootstrapCluster(display: "Center_Display", attempt: 1))
        let first = try XCTUnwrap(b.bootstrapCluster(display: "Cluster_Display", attempt: 1))
        let second = try XCTUnwrap(b.bootstrapCluster(display: "Cluster_Display", attempt: 2))
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(try b.bootstrapCluster(display: "Cluster_Display", attempt: 3), second)
        XCTAssertEqual(b.sessionNumber, 2)
        XCTAssertNil(try b.bootstrapCluster(display: "Cluster_Display", attempt: 5))
        XCTAssertEqual(b.pendingClusterHandshake, second)
        XCTAssertNil(a.pendingClusterHandshake)
        func message(_ display: String, _ sn: Int, kind: Int = 1, psn: Int = 1) throws -> UltraPack.Map {
            let head = ["type": kind, "ssn": sn, "psn": psn, "asn": 1, "version": 2]
            let body = try PropertyListSerialization.data(fromPropertyList: head, format: .binary, options: 0)
            return ["displayUUID": display, "data": body]
        }
        XCTAssertTrue(try b.receive(panel: message("Cluster_Display", 1)).isEmpty)
        XCTAssertEqual(try a.receive(panel: message("Center_Display", 1)).count, 1)
        XCTAssertTrue(a.ready)
        XCTAssertFalse(b.ready)
        XCTAssertEqual(try b.receive(panel: message("Cluster_Display", 2)).count, 4)
        XCTAssertTrue(b.ready)
        XCTAssertNil(try b.bootstrapCluster(display: "Cluster_Display", attempt: 4))
        XCTAssertNil(b.pendingClusterHandshake)
        XCTAssertEqual(try b.receive(panel: message("Cluster_Display", 2, kind: 2, psn: 5)).count, 1)
        XCTAssertFalse(b.ready)
        var transport = UltraFrames()
        var frame = UltraFrames.pack(Data([1]))
        XCTAssertFalse(try XCTUnwrap(transport.receive(frame).first).isUICommand)
        frame.replaceSubrange(16..<20, with: "comm".utf8)
        XCTAssertTrue(try XCTUnwrap(transport.receive(frame).first).isUICommand)
        frame.replaceSubrange(4..<8, with: "sync".utf8)
        let acknowledged = try XCTUnwrap(transport.receive(frame).first)
        XCTAssertTrue(acknowledged.isUICommand)
        XCTAssertNotNil(acknowledged.receipt)
        frame[31] = 1
        XCTAssertFalse(try XCTUnwrap(transport.receive(frame).first).isUICommand)
    }

    func testManagedPeerResetPreservesSessionAndRetries() throws {
        let palette = UltraLayout.Palette(id: "blue", light: "", dark: "")
        let layout = UltraLayout(id: "ring", name: "SingleDigiRing", active: [:], palettes: [palette],
                                 zones: ["DCA_Map": CGRect(x: 1290, y: 30, width: 600, height: 600)])
        XCTAssertFalse(layout.mapRect.intersects(layout.dial(left: false)))
        XCTAssertEqual(layout.dial(left: true).midX, 960)
        let choice = UltraSelection(layout: layout, palette: palette, dark: false)
        let display = "Cluster_Display"
        func message(_ kind: Int, _ session: Int, _ sequence: Int) throws -> UltraPack.Map {
            let head = ["type": kind, "ssn": session, "psn": sequence, "version": 2]
            let data = try PropertyListSerialization.data(fromPropertyList: head, format: .binary, options: 0)
            return ["displayUUID": display, "data": data]
        }
        for session in [1, 9] {
            var sync = UltraSync(layouts: [layout], selection: choice, acceptPeerReset: true)
            _ = try sync.begin(display: display)
            let reset = try message(0, session, 4)
            let answer = try XCTUnwrap(sync.receive(panel: reset).first)
            XCTAssertTrue(sync.clusterTrace?.contains("type=0") == true)
            let body = try XCTUnwrap(UltraPack.decode(answer)["data"] as? Data)
            let header = try XCTUnwrap(PropertyListSerialization.propertyList(from: body, format: nil) as? [String: Int])
            XCTAssertEqual(header["ssn"], session)
            XCTAssertEqual(header["asn"], 4)
            XCTAssertEqual(header["psn"], session == 1 ? 2 : 1)
            XCTAssertEqual(header["type"], 1)
            XCTAssertEqual(try sync.receive(panel: reset), [answer])
            XCTAssertEqual(try sync.begin(display: display), answer)
            XCTAssertEqual(try sync.bootstrapCluster(display: display, attempt: 2), answer)
            XCTAssertEqual(try sync.bootstrapCluster(display: display, attempt: 4), answer)
            XCTAssertEqual(sync.pendingClusterHandshake, answer)
            XCTAssertTrue(try sync.receive(panel: message(1, 3, 5)).isEmpty)
            XCTAssertFalse(sync.ready)
            XCTAssertEqual(try sync.receive(panel: message(1, session, 5)).count, 3)
            XCTAssertTrue(sync.ready)
            XCTAssertFalse(sync.awaitingPeerConfirmation)
        }
    }

    func testFactoryCrossingResetWatchdogAndStaleConfirmation() throws {
        let palette = UltraLayout.Palette(id: "blue", light: "", dark: "")
        let layout = UltraLayout(id: "ring", name: "SingleDigiRing", active: [:], palettes: [palette],
                                 zones: ["DCA_Map": CGRect(x: 1290, y: 30, width: 600, height: 600)])
        let choice = UltraSelection(layout: layout, palette: palette, dark: false)
        let display = "Cluster_Display"
        func message(_ kind: Int, _ session: Int, _ sequence: Int, id: Any? = 55) throws -> UltraPack.Map {
            var head: Fields = ["type": kind, "ssn": session, "psn": sequence, "version": 2]
            if let id { head["id"] = id }
            let data = try PropertyListSerialization.data(fromPropertyList: head, format: .binary, options: 0)
            return ["displayUUID": display, "data": data]
        }
        func header(_ packet: Data) throws -> Fields {
            let body = try XCTUnwrap(UltraPack.decode(packet)["data"] as? Data)
            return try XCTUnwrap(PropertyListSerialization.propertyList(from: body, format: nil) as? Fields)
        }
        var sync = UltraSync(layouts: [layout], selection: choice, acceptPeerReset: false,
                             resetTimeout: 1)
        let initial = try sync.begin(display: display, at: 0)
        XCTAssertEqual(try header(initial)["ssn"] as? Int, 1)
        // A peer RESET crossing our outstanding initial RESET is ignored.
        XCTAssertTrue(try sync.receive(panel: try message(0, 9, 1), at: 0.1).isEmpty)
        XCTAssertEqual(sync.sessionNumber, 1)
        XCTAssertTrue(sync.awaitingPeerConfirmation)
        XCTAssertEqual(sync.ignoredPeerResets, 1)
        XCTAssertNil(try sync.watchdog(display: display, now: 0.5))
        // Watchdog expiry renews the session and ignores stale confirmation.
        let renewed = try XCTUnwrap(sync.watchdog(display: display, now: 1.1))
        XCTAssertEqual(try header(renewed)["ssn"] as? Int, 2)
        XCTAssertEqual(try header(renewed)["type"] as? Int, 0)
        XCTAssertEqual(sync.sessionNumber, 2)
        XCTAssertTrue(try sync.receive(panel: try message(1, 1, 1), at: 1.2).isEmpty)
        XCTAssertFalse(sync.ready)
        XCTAssertEqual(sync.ignoredConfirmations, 1)
        let replies = try sync.receive(panel: try message(1, 2, 1), at: 1.3)
        XCTAssertEqual(replies.count, 4)
        XCTAssertTrue(sync.ready)
        XCTAssertFalse(sync.awaitingPeerConfirmation)
        XCTAssertEqual(try header(replies[0])["ssn"] as? Int, 2)
        XCTAssertEqual(try header(replies[0])["type"] as? Int, 1)
        // A peer RESET after ready starts a fresh own session, retaining identity.
        let peerAfterReady = try sync.receive(panel: try message(0, 77, 4), at: 2)
        XCTAssertEqual(peerAfterReady.count, 1)
        XCTAssertFalse(sync.ready)
        XCTAssertEqual(sync.sessionNumber, 3)
        let peerHeader = try header(XCTUnwrap(peerAfterReady.first))
        XCTAssertEqual(peerHeader["type"] as? Int, 0)
        XCTAssertEqual(peerHeader["ssn"] as? Int, 3)
        XCTAssertEqual(peerHeader["id"] as? Int, 55)
        // A confirmation without the established identity is rejected.
        XCTAssertTrue(try sync.receive(panel: try message(1, 3, 1, id: nil), at: 2.1).isEmpty)
        XCTAssertFalse(sync.ready)
        XCTAssertEqual(try sync.receive(panel: try message(1, 3, 1), at: 2.2).count, 4)
        XCTAssertTrue(sync.ready)
        // Native-to-Swift fallback starts above the last native session number.
        var fallback = UltraSync(layouts: [layout], selection: choice, initialSession: 2)
        let fallbackReset = try fallback.begin(display: display, at: 0)
        XCTAssertEqual(try header(fallbackReset)["ssn"] as? Int, 3)
    }

    func testUltraWireObserverPublishesOnlyWireConfirmations() throws {
        let palette = UltraLayout.Palette(id: "green", light: "", dark: "")
        let blue = UltraLayout.Palette(id: "blue", light: "", dark: "")
        let zone = "D6E7BC4C-744C-5944-BA96-8F578A31ED6D"
        let layout = UltraLayout(id: "8BC9ABB1-CB20-595E-92BF-D8F099BF3515", name: "DigiRing",
                                 active: [zone: "map"], palettes: [palette, blue])
        let selection = UltraSelection(layout: layout, palette: palette, dark: true)
        func plist(_ value: Fields) throws -> Data {
            try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
        }
        func outer(_ header: Fields) throws -> Data {
            try plist(header)
        }
        func command(_ code: Int, fields: Fields) throws -> Data {
            try plist(["type": 2, "ssn": 3, "psn": 2,
                       "data": try plist(["type": code, "data": fields])])
        }
        var observer = UltraWireObserver(display: "Cluster_Display", drivesCluster: true,
                                         layouts: [layout], selection: selection,
                                         requiresDark: false, automaticDark: false)
        observer.observeOutgoing(try outer(["type": 0, "ssn": 3, "psn": 1, "asn": 0, "version": 2]))
        XCTAssertFalse(observer.state.ready)
        // Stale session confirmation must be ignored.
        observer.observeIncoming(try outer(["type": 1, "ssn": 2, "psn": 1, "version": 2]))
        XCTAssertFalse(observer.state.ready)
        XCTAssertEqual(observer.state.ignoredConfirmations, 1)
        // Incoming matching confirmation alone is not ready until Lua accepts it.
        observer.observeIncoming(try outer(["type": 1, "ssn": 3, "psn": 1, "version": 2]))
        XCTAssertFalse(observer.state.ready)
        observer.observeOutgoing(try outer(["type": 1, "ssn": 3, "psn": 2, "asn": 1, "version": 2]))
        XCTAssertTrue(observer.state.ready)
        observer.observeOutgoing(try plist(["type": 2, "ssn": 3, "psn": 3,
                                            "data": try plist(["type": 5, "data": [
                                                "layoutID": layout.id, "paletteID": "green",
                                                "activeComponents": [zone: "map"]]])]))
        XCTAssertEqual(observer.state.layoutRequests, 1)
        XCTAssertFalse(observer.state.layoutConfirmed)
        XCTAssertFalse(observer.state.mapConfirmed)
        // Empty confirmation frames never invent success.
        observer.observeIncoming(try command(6, fields: ["layoutID": layout.id, "activeComponents": [:]]))
        XCTAssertFalse(observer.state.mapConfirmed)
        XCTAssertTrue(observer.state.layoutConfirmed)
        observer.observeIncoming(try command(3, fields: ["layoutIdentifier": layout.id,
                                                          "activeComponents": [zone: "map"]]))
        observer.observeIncoming(try command(6, fields: ["layoutIdentifier": layout.id,
                                                          "paletteIdentifier": "blue",
                                                          "appearanceMode": 0]))
        XCTAssertTrue(observer.state.mapConfirmed)
        XCTAssertEqual(observer.state.selected.layout.id, layout.id)
        XCTAssertEqual(observer.state.selected.palette.id, "blue")
        XCTAssertFalse(observer.state.selected.dark)
        observer.observeIncoming(try command(19, fields: ["preference": 2]))
        XCTAssertTrue(observer.state.selected.dark)
        // A later reset clears ready and confirmations.
        observer.observeOutgoing(try outer(["type": 0, "ssn": 4, "psn": 1, "asn": 0, "version": 2]))
        XCTAssertFalse(observer.state.ready)
        XCTAssertFalse(observer.state.layoutConfirmed)
        XCTAssertFalse(observer.state.mapConfirmed)
    }

    func testUltraIncomingNtpTimestampNormalization() throws {
        // Real 32.32 NTP timestamp above 2^53 and above Int64.max.
        let ntp: UInt64 = (0xE57A_5680 << 32) | 0x8000_0000
        XCTAssertGreaterThan(ntp, UInt64(Int64.max))
        // Binary plists store signed 64-bit integers; preserve the high bit pattern.
        let stored: Any = Int64(bitPattern: ntp)
        let inner = try PropertyListSerialization.data(fromPropertyList:
            ["type": 2, "data": ["current_ntp_time": stored]] as Fields,
            format: .binary, options: 0)
        let outer = try PropertyListSerialization.data(fromPropertyList:
            ["type": 2, "ssn": 1, "psn": 2, "data": inner] as Fields, format: .binary, options: 0)
        let normalized = try XCTUnwrap(UltraIncomingPlist.normalize(outer))
        let header = try XCTUnwrap(PropertyListSerialization.propertyList(from: normalized, format: nil) as? Fields)
        let commandData = try XCTUnwrap(header["data"] as? Data)
        let command = try XCTUnwrap(PropertyListSerialization.propertyList(from: commandData, format: nil) as? Fields)
        let fields = try XCTUnwrap(command["data"] as? Fields)
        XCTAssertNil(fields["current_ntp_time"])
        let expected = Double(ntp >> 32) + Double(ntp & 0xffff_ffff) / 4_294_967_296.0
        XCTAssertEqual(try XCTUnwrap(fields["pts"] as? Double), expected, accuracy: 0.000001)
        // Existing pts is preserved, and only the consumed source timestamp is removed.
        let existingInner = try PropertyListSerialization.data(fromPropertyList:
            ["type": 2, "data": ["pts": 3.0, "current_ntp_time": stored]] as Fields,
            format: .binary, options: 0)
        let existing = try PropertyListSerialization.data(fromPropertyList:
            ["type": 2, "ssn": 1, "psn": 2, "data": existingInner] as Fields, format: .binary, options: 0)
        let preservedOuter = try XCTUnwrap(UltraIncomingPlist.normalize(existing))
        let preservedHeader = try XCTUnwrap(PropertyListSerialization.propertyList(from: preservedOuter, format: nil) as? Fields)
        let preservedData = try XCTUnwrap(preservedHeader["data"] as? Data)
        let preservedCommand = try XCTUnwrap(PropertyListSerialization.propertyList(from: preservedData, format: nil) as? Fields)
        let preservedFields = try XCTUnwrap(preservedCommand["data"] as? Fields)
        XCTAssertEqual(try XCTUnwrap(preservedFields["pts"] as? Double), 3.0, accuracy: 0.000001)
        XCTAssertNil(preservedFields["current_ntp_time"])
        XCTAssertNil(UltraIncomingPlist.normalize(Data("notplist".utf8)))
    }

    func testUltraNativeScriptPolicyRequiresManagedFactoryVerifiedTheme() {
        let palette = UltraLayout.Palette(id: "green", light: "", dark: "")
        let layout = UltraLayout(id: "8BC9ABB1-CB20-595E-92BF-D8F099BF3515", name: "DigiRing",
                                 active: [:], palettes: [palette])
        let profile = UltraConsoleProfile(id: "9E19BC4E-5251-5821-A0BA-26479A79F722", name: "Wallpaper",
                                          palette: "blue", palettes: ["blue"], requiresDark: false)
        let digits = UltraTheme.Digits(atlas: Data(), boxes: [:], advances: [:])
        var theme = UltraTheme(identifier: "44C9FA31EC", version: 985, minimumSDKVersion: "19.0",
                               cluster: "Cluster_Display", center: "Center_Display", layouts: [layout],
                               ring: Data(), digits: digits, modules: 3)
        theme.archiveID = UltraTheme.assets[0].sha256
        theme.console = profile
        XCTAssertTrue(theme.supportsNativeScriptUI)
        XCTAssertTrue(UltraNativeScriptPolicy.enabled(attempt: .managed, mainBar: .factory, theme: theme))
        XCTAssertFalse(UltraNativeScriptPolicy.enabled(attempt: .local, mainBar: .factory, theme: theme))
        XCTAssertFalse(UltraNativeScriptPolicy.enabled(attempt: .managed, mainBar: .sidebar, theme: theme))
        XCTAssertFalse(UltraNativeScriptPolicy.enabled(attempt: .managed, mainBar: .factory, theme: nil))
        var missingArchive = theme
        missingArchive.archiveID = nil
        XCTAssertFalse(missingArchive.supportsNativeScriptUI)
        XCTAssertFalse(UltraNativeScriptPolicy.enabled(attempt: .managed, mainBar: .factory,
                                                       theme: missingArchive))
        var missingModules = theme
        missingModules.modules = 2
        XCTAssertFalse(missingModules.supportsNativeScriptUI)
    }

    func testPlistRoundTripThroughScriptRuntime() throws {
        let input: Fields = [
            "number": 42, "text": "hello", "flag": true, "no": false,
            "emptyArray": [Any](), "emptyDict": [String: Any](),
            "data": Data([1, 2, 3, 4]),
            "nested": [["deeper": "中文"]]
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: input,
                                                           format: .binary, options: 0)
        let scene = try UltraScene()
        let source = Data("""
        local raw = CP.createAssetRAW("input.plist")
        assert(raw ~= nil)
        local value = CP.parsePlist(raw)
        assert(value ~= nil)
        assert(value.number == 42 and value.text == "hello")
        assert(value.flag == true and value.no == false)
        assert(#value.emptyArray == 0 and getmetatable(value.emptyArray) ~= nil)
        assert(getmetatable(value.emptyDict) == nil)
        assert(type(value.data) == "userdata" and #value.data == 4)
        assert(value.nested[1].deeper == "中文")
        local encoded = CP.createPlist(value)
        assert(encoded ~= nil and #encoded > 0)
        local decoded = CP.parsePlist(encoded)
        assert(decoded.number == 42 and decoded.text == "hello")
        assert(decoded.flag == true and decoded.no == false)
        assert(#decoded.emptyArray == 0 and getmetatable(decoded.emptyArray) ~= nil)
        assert(getmetatable(decoded.emptyDict) == nil)
        assert(#decoded.data == 4 and decoded.nested[1].deeper == "中文")
        assert(CP.parsePlist("not a plist") == nil)
        assert(CP.createPlist({ bad = function() end }) == nil)
        """.utf8)
        try scene.add("main.lua", source)
        try scene.add("input.plist", plistData)
        let color = UltraLayout.Palette(id: "custom", light: "", dark: "")
        let layout = UltraLayout(id: "6C45CC47-EC01-527A-B40D-1316AA9C936F", name: "test",
                                 active: [:], palettes: [color])
        try scene.start(display: "Cluster_Display",
                        selection: .init(layout: layout, palette: color, dark: true))
        XCTAssertGreaterThanOrEqual(try scene.tick(0, UltraReadings()), 0)
    }

    func testLocalMapFillsInsetWithoutStretchingCards() {
        let wide = CGRect(x: 0, y: 0, width: 1920, height: 720)
        let ring = UltraLayout(id: "a", name: "DigiRing", active: [:], palettes: [])
        let single = UltraLayout(id: "b", name: "SingleDigiRing", active: [:], palettes: [])
        let maps = UltraLayout(id: "c", name: "MapsMedia", active: [:], palettes: [])
        XCTAssertEqual(ring.localMapSize, CGSize(width: 800, height: 640))
        XCTAssertEqual(single.localMapSize, CGSize(width: 800, height: 800))
        XCTAssertEqual(maps.localMapSize, CGSize(width: 1920, height: 512))
        XCTAssertEqual(ring.localMapCrop(wide, mode: .map), CGRect(x: 510, y: 0, width: 900, height: 720))
        XCTAssertEqual(single.localMapCrop(wide, mode: .custom), CGRect(x: 600, y: 0, width: 720, height: 720))
        XCTAssertEqual(maps.localMapCrop(wide, mode: .map), wide)
        let negotiated = CGRect(x: 0, y: 0, width: 1920, height: 512)
        XCTAssertEqual(maps.localMapCrop(negotiated, mode: .map), negotiated)
        XCTAssertEqual(maps.localMapCrop(negotiated, mode: .combined), negotiated)
        XCTAssertEqual(maps.localMapCrop(wide, mode: .combined), wide)
        XCTAssertEqual(ring.localMapCrop(wide, mode: .combined), wide)
        XCTAssertEqual(ring.localMapCrop(wide, mode: .turn), wide)
        XCTAssertEqual(ring.localMapCrop(ring.mapRect, mode: .map), ring.mapRect)
    }

    func testLocalMapCornerRadiusAndMapsMediaGeometry() throws {
        let ring = UltraLayout(id: "a", name: "DigiRing", active: [:], palettes: [])
        XCTAssertEqual(ring.mapCornerRadius, 56)
        let single = UltraLayout(id: "b", name: "SingleDigiRing", active: [:], palettes: [])
        XCTAssertEqual(single.mapCornerRadius, 56)
        let maps = UltraLayout(id: "c", name: "MapsMedia", active: [:], palettes: [])
        XCTAssertEqual(maps.mapRect, CGRect(x: 0, y: 0, width: 1920, height: 720))
        XCTAssertEqual(maps.mapCornerRadius, 0)
        XCTAssertNil(ring.localMapsMedia)
        XCTAssertNil(single.localMapsMedia)
        let media = try XCTUnwrap(maps.localMapsMedia)
        XCTAssertEqual(media.mapBox, CGRect(x: 0, y: 204, width: 1920, height: 516))
        XCTAssertEqual(media.strip, CGRect(x: 0, y: 0, width: 1920, height: 204))
        XCTAssertEqual(media.strip.maxY, media.mapBox.minY)
        XCTAssertEqual(media.mapBox.maxY, 720)
        XCTAssertEqual(media.stripColor, 0x242528)
        XCTAssertEqual(media.paddingColor, 0x2A2E32)
        XCTAssertNotEqual(media.paddingColor, 0)
        XCTAssertEqual(media.secondarySize, CGSize(width: 1920, height: 512))
        XCTAssertEqual(maps.localMapSize, media.secondarySize)
        var odd = UltraLayout(id: "d", name: "DigiRing", active: [:], palettes: [])
        odd.zones = ["DCA_Map": CGRect(x: 100, y: 100, width: 600, height: 500)]
        XCTAssertEqual(odd.mapCornerRadius, 0)
        XCTAssertNil(odd.localMapsMedia)
        var zoneSingle = UltraLayout(id: "e", name: "SingleDigiBand", active: [:], palettes: [])
        zoneSingle.zones = ["DCA_Map": CGRect(x: 100, y: 100, width: 600, height: 600)]
        XCTAssertEqual(zoneSingle.mapCornerRadius, 56)
        XCTAssertNil(zoneSingle.localMapsMedia)
        var fullCustom = UltraLayout(id: "f", name: "DigiRing", active: [:], palettes: [])
        fullCustom.zones = ["DCA_Map": CGRect(x: 0, y: 0, width: 1920, height: 720)]
        XCTAssertEqual(fullCustom.mapCornerRadius, 0)
        XCTAssertNil(fullCustom.localMapsMedia)
    }

    func testManagedFallbackWaitsForVideoAndYieldsToSync() {
        var state = UltraManagedFallback()
        func active(_ t: Double, _ eligible: Bool, _ ready: Bool, _ main: Bool, _ cluster: Bool) -> Bool {
            state.active(at: t, eligible: eligible, synchronized: ready, main: main, cluster: cluster)
        }
        XCTAssertFalse(active(0, true, false, false, false))
        XCTAssertFalse(active(2, true, false, true, true))
        XCTAssertFalse(active(3, true, false, true, true))
        XCTAssertTrue(active(3.5, true, false, true, true))
        XCTAssertFalse(active(4, true, true, true, true))
        XCTAssertFalse(active(5, true, true, true, false))
        XCTAssertTrue(active(7, true, true, true, false))
        XCTAssertFalse(active(8, false, false, true, true))
        XCTAssertFalse(active(9, true, false, false, true))
        XCTAssertTrue(active(11, true, false, false, true))
        XCTAssertFalse(active(12, true, false, false, false))
    }

    func testNearBlackSampleRequiresDarkMeasuredPicture() {
        var sample = UltraCenterSample()
        XCTAssertFalse(sample.nearBlack)
        sample.add(0)
        sample.add(0)
        XCTAssertTrue(sample.blank)
        XCTAssertTrue(sample.nearBlack)
        sample.add(8)
        XCTAssertTrue(sample.nearBlack)
        sample.add(9)
        XCTAssertFalse(sample.nearBlack)

        var lowContrast = UltraCenterSample()
        lowContrast.add(20)
        lowContrast.add(26)
        XCTAssertTrue(lowContrast.blank)
        XCTAssertFalse(lowContrast.nearBlack)

        var white = UltraCenterSample()
        white.add(255)
        white.add(255)
        XCTAssertTrue(white.blank)
        XCTAssertFalse(white.nearBlack)
    }

    func testManagedMapRecoveryIgnoresVisibleMusicCardAndLocalFallbackStaysMapCapable() {
        let palette = UltraLayout.Palette(id: "custom", light: "", dark: "")
        let layout = UltraLayout(id: "cobranded", name: "Cobranded", active: [:], palettes: [palette])
        var policy = UltraManagedMapRecovery()
        func step(_ t: Double, musicVisible: Bool) -> UltraManagedMapRecovery.Decision? {
            policy.evaluate(at: t, attempt: .managed, view: .separate, mode: .combined,
                            layout: layout, synchronized: false,
                            observation: .nearBlack, active: true, musicVisible: musicVisible)
        }
        // Forced music or automatic music while not navigating must never retry or restart.
        for t in stride(from: 0.0, through: 40.0, by: 2.0) {
            XCTAssertNil(step(t, musicVisible: true))
        }
        XCTAssertNil(step(0, musicVisible: false))
        let first = step(4, musicVisible: false)
        XCTAssertEqual(first?.action, .retryMap(url: "maps:/car/instrumentcluster", attempt: 1))
        let firstGeneration = first?.claim.generation ?? 0
        // Showing the music card cancels an in-progress retry cycle.
        XCTAssertNil(step(5, musicVisible: true))
        XCTAssertGreaterThan(policy.generation, firstGeneration)
        XCTAssertNil(step(6, musicVisible: false))
        XCTAssertNil(step(8, musicVisible: false))
        XCTAssertEqual(step(10, musicVisible: false)?.action,
                       .retryMap(url: "maps:/car/instrumentcluster", attempt: 1))

        XCTAssertEqual(UltraManagedMapRecovery.localFallbackMode(.turn), .combined)
        XCTAssertEqual(UltraManagedMapRecovery.localFallbackMode(.main), .combined)
        XCTAssertEqual(UltraManagedMapRecovery.localFallbackMode(.map), .map)
        XCTAssertEqual(UltraManagedMapRecovery.localFallbackMode(.combined), .combined)
        XCTAssertEqual(UltraManagedMapRecovery.localFallbackMode(.custom), .custom)
    }

    func testManagedMapRecoveryRetriesTwiceThenFallsBackOnce() {
        let palette = UltraLayout.Palette(id: "custom", light: "", dark: "")
        let layout = UltraLayout(id: "cobranded", name: "Cobranded", active: [:], palettes: [palette])
        var policy = UltraManagedMapRecovery()
        func step(_ t: Double) -> UltraManagedMapRecovery.Decision? {
            policy.evaluate(at: t, attempt: .managed, view: .separate, mode: .map,
                            layout: layout, synchronized: false,
                            observation: .nearBlack, active: true)
        }
        XCTAssertNil(step(0))
        XCTAssertNil(step(2))
        let first = step(4)
        XCTAssertEqual(first?.action, .retryMap(url: "maps:/car/instrumentcluster/map", attempt: 1))
        XCTAssertEqual(first?.claim.layoutID, "cobranded")
        XCTAssertEqual(first?.claim.mode, .map)
        XCTAssertEqual(first?.claim.view, .separate)
        XCTAssertNil(step(8))
        let second = step(9)
        XCTAssertEqual(second?.action, .retryMap(url: "maps:/car/instrumentcluster/map", attempt: 2))
        XCTAssertEqual(second?.claim, first?.claim)
        XCTAssertNil(step(13))
        let fallback = step(14)
        XCTAssertEqual(fallback?.action, .switchLocal)
        XCTAssertEqual(fallback?.claim, first?.claim)
        XCTAssertNil(step(19))
        XCTAssertNil(step(40))
    }

    func testManagedMapRecoveryUsesCurrentMapURLAndResetsOnHealthyMap() {
        let palette = UltraLayout.Palette(id: "custom", light: "", dark: "")
        let layout = UltraLayout(id: "cobranded", name: "Cobranded", active: [:], palettes: [palette])
        var policy = UltraManagedMapRecovery()
        func step(_ t: Double, _ observation: UltraManagedMapRecovery.Observation,
                  mode: CarPlayClusterMode = .combined) -> UltraManagedMapRecovery.Decision? {
            policy.evaluate(at: t, attempt: .managed, view: .cluster, mode: mode,
                            layout: layout, synchronized: false,
                            observation: observation, active: true)
        }
        XCTAssertNil(step(0, .nearBlack))
        XCTAssertNil(step(2, .nearBlack))
        // A healthy varied map resets even while cluster sync is missing.
        XCTAssertNil(step(3, .other))
        XCTAssertNil(step(4, .nearBlack))
        XCTAssertNil(step(6, .nearBlack))
        let retry = step(8, .nearBlack)
        XCTAssertEqual(retry?.action, .retryMap(url: "maps:/car/instrumentcluster", attempt: 1))
        // Missing measurement is not proof and restarts the grace window.
        XCTAssertNil(step(9, .missing))
        XCTAssertNil(step(10, .nearBlack))
        XCTAssertNil(step(12, .nearBlack))
        XCTAssertEqual(step(14, .nearBlack)?.action,
                       .retryMap(url: "maps:/car/instrumentcluster", attempt: 1))
    }

    func testManagedMapRecoveryIgnoresIneligibleModesSyncAndAttempt() {
        let palette = UltraLayout.Palette(id: "custom", light: "", dark: "")
        let layout = UltraLayout(id: "cobranded", name: "Cobranded", active: [:], palettes: [palette])
        func assertIgnored(attempt: UltraAttempt = .managed, view: UltraView = .separate,
                           mode: CarPlayClusterMode = .map, synchronized: Bool = false,
                           observation: UltraManagedMapRecovery.Observation = .nearBlack) {
            var policy = UltraManagedMapRecovery()
            for t in stride(from: 0.0, through: 40.0, by: 2.0) {
                XCTAssertNil(policy.evaluate(at: t, attempt: attempt, view: view, mode: mode,
                                             layout: layout, synchronized: synchronized,
                                             observation: observation, active: true))
            }
        }
        assertIgnored(mode: .turn)
        assertIgnored(mode: .main)
        assertIgnored(view: .main)
        assertIgnored(attempt: .local)
        assertIgnored(synchronized: true)
        assertIgnored(observation: .other)
        assertIgnored(observation: .missing)
        XCTAssertTrue(UltraManagedMapRecovery.mapMode(.map))
        XCTAssertTrue(UltraManagedMapRecovery.mapMode(.combined))
        XCTAssertTrue(UltraManagedMapRecovery.mapMode(.custom))
    }

    func testManagedMapRecoveryDefersInactiveFallbackAndResetsOnContextChange() {
        let palette = UltraLayout.Palette(id: "custom", light: "", dark: "")
        let layout = UltraLayout(id: "cobranded", name: "Cobranded", active: [:], palettes: [palette])
        var policy = UltraManagedMapRecovery()
        func step(_ t: Double, active: Bool = true,
                  mode: CarPlayClusterMode = .map, layout: UltraLayout) -> UltraManagedMapRecovery.Decision? {
            policy.evaluate(at: t, attempt: .managed, view: .separate, mode: mode,
                            layout: layout, synchronized: false,
                            observation: .nearBlack, active: active)
        }
        XCTAssertNil(step(0, layout: layout))
        XCTAssertEqual(step(4, layout: layout)?.action,
                       .retryMap(url: "maps:/car/instrumentcluster/map", attempt: 1))
        XCTAssertEqual(step(9, layout: layout)?.action,
                       .retryMap(url: "maps:/car/instrumentcluster/map", attempt: 2))
        // Background deferral: no local restart until active with the same claim.
        XCTAssertNil(step(14, active: false, layout: layout))
        XCTAssertNil(step(16, active: false, layout: layout))
        XCTAssertEqual(step(18, active: true, layout: layout)?.action, .switchLocal)
        XCTAssertNil(step(20, active: true, layout: layout))

        // Any mode, layout or session change restarts the grace window and invalidates old claims.
        var changed = UltraManagedMapRecovery()
        func next(_ t: Double, mode: CarPlayClusterMode, layout: UltraLayout) -> UltraManagedMapRecovery.Decision? {
            changed.evaluate(at: t, attempt: .managed, view: .separate, mode: mode,
                             layout: layout, synchronized: false,
                             observation: .nearBlack, active: true)
        }
        XCTAssertNil(next(0, mode: .map, layout: layout))
        let first = next(4, mode: .map, layout: layout)
        XCTAssertEqual(first?.action, .retryMap(url: "maps:/car/instrumentcluster/map", attempt: 1))
        let oldGeneration = first?.claim.generation
        XCTAssertNil(next(5, mode: .combined, layout: layout))
        XCTAssertEqual(changed.generation, (oldGeneration ?? 0) + 1)
        XCTAssertNil(next(8, mode: .combined, layout: layout))
        XCTAssertEqual(next(9, mode: .combined, layout: layout)?.action,
                       .retryMap(url: "maps:/car/instrumentcluster", attempt: 1))
        let otherLayout = UltraLayout(id: "other", name: "Cobranded", active: [:], palettes: [palette])
        XCTAssertNil(next(10, mode: .combined, layout: otherLayout))
        XCTAssertNil(next(13, mode: .combined, layout: otherLayout))
        XCTAssertEqual(next(14, mode: .combined, layout: otherLayout)?.action,
                       .retryMap(url: "maps:/car/instrumentcluster", attempt: 1))
        changed.cancel()
        XCTAssertNil(next(15, mode: .combined, layout: otherLayout))
        XCTAssertNil(next(18, mode: .combined, layout: otherLayout))
        XCTAssertEqual(next(19, mode: .combined, layout: otherLayout)?.action,
                       .retryMap(url: "maps:/car/instrumentcluster", attempt: 1))
    }

    func testSeparateKeepsPhoneInteractiveWithoutMirroringToCluster() {
        let mode = UltraView.separate
        XCTAssertNil(mode.resolved(main: true, cluster: false))
        XCTAssertEqual(mode.resolved(main: false, cluster: true), .separate)
        XCTAssertEqual(mode.resolved(main: true, cluster: true), .separate)
        let phone = mode.touchTarget(local: true)
        XCTAssertEqual(phone.mainX(0.1, browserCanvas: true), 0.1)
        XCTAssertEqual(phone.mainY(0.2), 0.2)
        let vehicle = mode.touchTarget(local: false)
        XCTAssertNil(vehicle.mainX(0.5, browserCanvas: false))
        XCTAssertNil(vehicle.mainY(0.8))
        XCTAssertEqual(UltraView.pair.touchTarget(local: true), .pair)
    }

    func testProjectionFallbackAndTouchRouting() {
        for mode in UltraView.allCases {
            XCTAssertNil(mode.resolved(main: false, cluster: false))
            XCTAssertEqual(mode.resolved(main: true, cluster: false), mode == .separate ? nil : .main)
            XCTAssertEqual(mode.resolved(main: true, cluster: true), mode)
        }
        XCTAssertEqual(UltraView.pair.resolved(main: false, cluster: true), .cluster)
        XCTAssertNil(UltraView.main.resolved(main: false, cluster: true))
        XCTAssertEqual(UltraView.cluster.resolved(main: false, cluster: true), .cluster)
        XCTAssertNil(UltraView.cluster.mainY(0.9))
        XCTAssertNil(UltraView.pair.mainX(0.1, browserCanvas: true))
        XCTAssertNil(UltraView.pair.mainX(0.9, browserCanvas: true))
        XCTAssertEqual(UltraView.pair.mainX(0.25, browserCanvas: true), 0)
        XCTAssertEqual(UltraView.pair.mainX(0.75, browserCanvas: true), 1)
        XCTAssertEqual(UltraView.pair.mainX(0.1, browserCanvas: false), 0.1)
        XCTAssertNil(UltraView.pair.mainY(0.49))
        XCTAssertEqual(UltraView.pair.mainY(0.5), 0)
        XCTAssertEqual(UltraView.pair.mainY(0.75), 0.5)
        XCTAssertEqual(UltraView.pair.mainY(1), 1)
        XCTAssertEqual(UltraView.main.mainY(0.7), 0.7)
    }

    func testCarDDPZonesAndCachedLayout() throws {
        let old = Data(#"{"name":"DigiRing","id":"1","active":{},"palettes":[]}"#.utf8)
        var layout = try JSONDecoder().decode(UltraLayout.self, from: old)
        XCTAssertEqual(layout.mapRect, CGRect(x: 660, y: 120, width: 600, height: 480))
        XCTAssertEqual(layout.dial(left: true).width, 600)
        XCTAssertNil(UltraLayout.zone([[1, 2], [1920, 721]]))
        XCTAssertNil(UltraLayout.zone([[0], [1, 2]]))
        let frame = try XCTUnwrap(UltraLayout.zone([[0, 0], [1920, 720]]))
        layout.zones = ["DCA_Map": frame]
        let data = try PropertyListEncoder().encode(layout)
        XCTAssertEqual(try PropertyListDecoder().decode(UltraLayout.self, from: data).mapRect, frame)
    }

    func testClusterRequestsOnlyRemoteMapAndRetriesUntilAcknowledged() throws {
        let zone = "D6E7BC4C-744C-5944-BA96-8F578A31ED6D"
        let palette = UltraLayout.Palette(id: "custom", light: "", dark: "")
        let legacy = UltraLayout(id: "demo", name: "Cobranded",
                                 active: [zone: "map", "local": "speed"], palettes: [palette])
        XCTAssertEqual(legacy.remoteComponents, [zone: "map"])
        let display = "Cluster_Display"
        var sync = UltraSync(layouts: [legacy], selection: .init(layout: legacy, palette: palette, dark: false),
                             acceptPeerReset: true, requiresDark: true)
        func message(_ fields: Fields) throws -> UltraPack.Map {
            let data = try PropertyListSerialization.data(fromPropertyList: fields, format: .binary, options: 0)
            return ["displayUUID": display, "data": data]
        }
        func parse(_ data: Data?) throws -> Fields {
            let bytes = try XCTUnwrap(data)
            return try XCTUnwrap(PropertyListSerialization.propertyList(from: bytes, format: nil) as? Fields)
        }
        let reset = try sync.begin(display: display)
        XCTAssertEqual(try sync.retryClusterReset(display: display, renew: false), reset)
        let start = try sync.receive(panel: message(["type": 1, "ssn": 1, "psn": 1, "version": 2]))
        XCTAssertEqual(start.count, 4)
        let head = try parse(UltraPack.decode(start[1])["data"] as? Data)
        let request = try parse(head["data"] as? Data)
        XCTAssertEqual(request["type"] as? Int, 5)
        let layout = try XCTUnwrap(request["data"] as? Fields)
        XCTAssertEqual(layout["activeComponents"] as? [String:String], [zone:"map"])
        XCTAssertEqual(layout["appearanceMode"] as? Int, 1)
        let token = sync.mapRequestID
        XCTAssertEqual(sync.retryMapIfNeeded(token), start[1])
        XCTAssertNil(sync.retryMapIfNeeded(token))
        let complete = try PropertyListSerialization.data(fromPropertyList: ["type": 6, "data": layout] as Fields,
                                                          format: .binary, options: 0)
        _ = try sync.receive(panel: message(["type": 2, "psn": 2, "ssn": 1, "data": complete]))
        XCTAssertTrue(sync.mapConfirmed)
        _ = try sync.begin(display: display)
        XCTAssertFalse(sync.mapConfirmed)
        XCTAssertNil(sync.retryMapIfNeeded(token))
    }

    func testUiSyncSessionAndPhoneChoice() throws {
        let palette = UltraLayout.Palette(id: "green", light: "", dark: "")
        let second = UltraLayout.Palette(id: "blue", light: "", dark: "")
        let layout = UltraLayout(id: "test", name: "test", active: ["zone": "map"], palettes: [palette, second])
        var sync = UltraSync(layouts: [layout], selection: .init(layout: layout, palette: palette, dark: false))
        func plist(_ fields: Fields) throws -> Data {
            try PropertyListSerialization.data(fromPropertyList: fields, format: .binary, options: 0)
        }
        func packet(_ fields: Fields) throws -> Data {
            try UltraPack.encode(["displayUUID": "Cluster_Display", "data": try plist(fields)] as Fields)
        }
        var console = UltraSync(layouts: [], selection: sync.selected, drivesCluster: false)
        _ = try console.receive(packet(["type": 0, "id": 7]))
        XCTAssertEqual(try console.receive(packet(["type": 1, "ssn": 1, "version": 2, "id": 7])).count, 1)
        XCTAssertFalse(sync.ready)
        let reset = try sync.receive(packet(["type": 0, "id": 12]))
        XCTAssertEqual(reset.count, 1)
        XCTAssertTrue(try sync.receive(packet(["type": 1, "ssn": 3])).isEmpty)
        let replies = try sync.receive(packet(["type": 1, "ssn": 1, "psn": 1, "version": 2, "id": 12]))
        XCTAssertEqual(replies.count, 4)
        XCTAssertTrue(sync.ready)
        let appearance = try plist(["type": 19, "data": ["preference": 2]])
        XCTAssertEqual(try sync.receive(packet(["type": 2, "ssn": 1, "psn": 2, "data": appearance])).count, 1)
        XCTAssertTrue(sync.selected.dark)
        let color = try plist(["type": 16, "data": ["paletteID": "blue"]])
        _ = try sync.receive(packet(["type": 2, "ssn": 1, "psn": 3, "data": color]))
        XCTAssertEqual(sync.selected.palette.id, "blue")
        _ = try sync.receive(packet(["type": 0]))
        XCTAssertFalse(sync.ready)
    }

    func testUltraSyncMapConfirmationRequiresComponentsAndIgnoresPeerLayoutRequest() throws {
        let palette = UltraLayout.Palette(id: "green", light: "", dark: "")
        let layout = UltraLayout(id: "ring", name: "DigiRing", active: ["zone": "map"],
                                 palettes: [palette])
        let selection = UltraSelection(layout: layout, palette: palette, dark: false)
        var sync = UltraSync(layouts: [layout], selection: selection)
        func plist(_ fields: Fields) throws -> Data {
            try PropertyListSerialization.data(fromPropertyList: fields, format: .binary, options: 0)
        }
        func packet(_ fields: Fields) throws -> Data {
            try UltraPack.encode(["displayUUID": "Cluster_Display", "data": try plist(fields)] as Fields)
        }
        _ = try sync.begin(display: "Cluster_Display", at: 0)
        let started = try sync.receive(packet(["type": 1, "ssn": 1, "psn": 1, "version": 2, "id": 7]),
                                       at: 0.1)
        XCTAssertEqual(started.count, 4)
        XCTAssertTrue(sync.ready)
        let requestID = sync.mapRequestID
        // A peer REQUEST_LAYOUT is acknowledged without emitting a competing layout request.
        let peerRequest = try plist(["type": 2, "data": [
            "layoutID": layout.id, "paletteID": palette.id, "activeComponents": ["zone": "map"]
        ]])
        let acknowledged = try sync.receive(packet(["type": 2, "ssn": 1, "psn": 2, "data": peerRequest]),
                                            at: 0.2)
        XCTAssertEqual(acknowledged.count, 1)
        XCTAssertEqual(sync.mapRequestID, requestID)
        XCTAssertFalse(sync.mapConfirmed)
        // An END_LAYOUT_TRANSITION without matching components cannot confirm the map.
        let empty = try plist(["type": 6, "data": [
            "layoutID": layout.id, "paletteID": palette.id, "activeComponents": Fields()
        ]])
        _ = try sync.receive(packet(["type": 2, "ssn": 1, "psn": 3, "data": empty]), at: 0.3)
        XCTAssertFalse(sync.mapConfirmed)
        let confirmed = try plist(["type": 6, "data": [
            "layoutID": layout.id, "paletteID": palette.id, "activeComponents": ["zone": "map"]
        ]])
        _ = try sync.receive(packet(["type": 2, "ssn": 1, "psn": 4, "data": confirmed]), at: 0.4)
        XCTAssertTrue(sync.mapConfirmed)
    }

    func testRightGaugeWarningRangesAndThresholds() {
        let layouts: [UltraRightGaugeLayout] = [.digiRing, .digiBand, .modular]
        func assertEmpty(_ warning: UltraRightGaugeWarning, layout: UltraRightGaugeLayout,
                         file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertEqual(warning.kind, .none, file: file, line: line)
            XCTAssertTrue(warning.reserve.isEmpty, file: file, line: line)
            XCTAssertTrue(warning.crossed.isEmpty, file: file, line: line)
            XCTAssertTrue(warning.visibleCrossed.isEmpty, file: file, line: line)
            XCTAssertEqual(warning.ranges(for: layout), UltraRightGaugeRanges.none, file: file, line: line)
        }
        for layout in layouts {
            for percent in [0, 16, 20] {
                let gauge = UltraRightInstrument(UltraReadings(charge: percent), dual: false,
                                                 options: .init(track: .battery))
                let warning = gauge.rightWarning
                XCTAssertEqual(warning.kind, .battery)
                XCTAssertEqual(warning.fraction ?? -1, Double(percent) / 100, accuracy: 1e-9)
                XCTAssertEqual(warning.reserve, .init(start: 0, end: 0.2))
                XCTAssertEqual(warning.crossed, .init(start: 0, end: 0.2))
                let ranges = warning.ranges(for: layout)
                XCTAssertEqual(ranges.reserveStart, 0)
                XCTAssertEqual(ranges.reserveEnd, 0.2, accuracy: 1e-9)
                XCTAssertEqual(ranges.crossedStart, 0)
                XCTAssertEqual(ranges.crossedEnd, layout.isBand ? 0 : 0.2, accuracy: 1e-9)
                if percent == 0 {
                    XCTAssertTrue(warning.visibleCrossed.isEmpty)
                } else {
                    XCTAssertEqual(warning.visibleCrossed.start, 0, accuracy: 1e-9)
                    XCTAssertEqual(warning.visibleCrossed.end, Double(percent) / 100, accuracy: 1e-9)
                }
            }
            for percent in [21, 70, 79, 80, 87, 100] {
                let gauge = UltraRightInstrument(UltraReadings(charge: percent), dual: false,
                                                 options: .init(track: .battery))
                assertEmpty(gauge.rightWarning, layout: layout)
                XCTAssertEqual(gauge.rightWarning.fraction ?? -1, Double(percent) / 100, accuracy: 1e-9)
            }
            for limit in UltraDisplayOptions.Limit.allCases {
                for percent in [0, 16, 20, 21, 70, 79, 80, 87, 100] {
                    let watts = Double(limit.rawValue) * Double(percent) / 100
                    let options = UltraDisplayOptions(center: .pressure, track: .power, limit: limit)
                    let gauge = UltraRightInstrument(UltraReadings(charge: 21, powerWatts: watts),
                                                     dual: false, options: options)
                    let warning = gauge.rightWarning
                    XCTAssertEqual(warning.kind, .power)
                    XCTAssertEqual(warning.fraction ?? -1, Double(percent) / 100, accuracy: 1e-9)
                    XCTAssertEqual(warning.reserve, .init(start: 0.8, end: 1))
                    XCTAssertEqual(warning.crossed, .init(start: 0.8, end: 1))
                    let ranges = warning.ranges(for: layout)
                    XCTAssertEqual(ranges.reserveStart, 0.8)
                    XCTAssertEqual(ranges.reserveEnd, 1)
                    XCTAssertEqual(ranges.crossedStart, 0.8)
                    XCTAssertEqual(ranges.crossedEnd, layout.isBand ? 0 : 1)
                    let p = Double(percent) / 100
                    if p > 0.8 {
                        XCTAssertEqual(warning.visibleCrossed.start, 0.8, accuracy: 1e-9)
                        XCTAssertEqual(warning.visibleCrossed.end, p, accuracy: 1e-9)
                    } else {
                        XCTAssertTrue(warning.visibleCrossed.isEmpty)
                    }
                }
                for percent in [0, 16, 79, 80, 87, 100] {
                    let watts = Double(limit.rawValue) * Double(percent) / 100
                    let options = UltraDisplayOptions(track: .power, limit: limit)
                    let positive = UltraRightInstrument(UltraReadings(powerWatts: watts),
                                                        dual: false, options: options).rightWarning
                    let negative = UltraRightInstrument(UltraReadings(powerWatts: -watts),
                                                        dual: false, options: options).rightWarning
                    XCTAssertEqual(positive, negative)
                }
            }
            let powerMissing = UltraRightInstrument(UltraReadings(), dual: false,
                                                    options: .init(track: .power)).rightWarning
            assertEmpty(powerMissing, layout: layout)
            XCTAssertNil(powerMissing.fraction)
            let batteryMissing = UltraRightInstrument(UltraReadings(), dual: false,
                                                      options: .init(track: .battery)).rightWarning
            assertEmpty(batteryMissing, layout: layout)
            XCTAssertNil(batteryMissing.fraction)
        }
        // Center reading changes and power-limit switches do not leak into warning ranges.
        let pressure = UltraRightInstrument(UltraReadings(charge: 16, front: 2.1, powerWatts: 700),
                                            dual: false,
                                            options: .init(center: .pressure, track: .power, limit: .medium))
        XCTAssertEqual(pressure.center(.pressure), .pressure)
        XCTAssertEqual(pressure.rightWarning.kind, .power)
        XCTAssertEqual(pressure.rightWarning.fraction ?? -1, 0.35, accuracy: 1e-9)
        XCTAssertEqual(pressure.rightWarning.reserve, .init(start: 0.8, end: 1))
    }

    func testRightGaugeLayoutGeometryAndScope() throws {
        XCTAssertNil(UltraRightGaugeLayout(layoutName: "Cobranded"))
        XCTAssertNil(UltraRightGaugeLayout(layoutName: "DigiBandTicks"))
        XCTAssertNil(UltraRightGaugeLayout(layoutName: "MapsMedia"))
        XCTAssertNil(UltraRightGaugeLayout(layoutName: "SingleDigiRing"))
        XCTAssertNil(UltraRightGaugeLayout(layoutName: "SingleDigiBand"))

        let ring = UltraRightGaugeLayout.digiRing
        XCTAssertEqual(ring.geometry.shape, .arc)
        XCTAssertEqual(ring.geometry.radius, 265)
        XCTAssertEqual(ring.geometry.startAngle, 2.4127379, accuracy: 1e-7)
        XCTAssertEqual(ring.geometry.endAngle, 0.72885472, accuracy: 1e-7)
        XCTAssertTrue(ring.geometry.clockwise)
        XCTAssertEqual(ring.geometry.trackWidth, 30)
        XCTAssertEqual(ring.geometry.warningWidth, 10)
        XCTAssertEqual(ring.geometry.cap, .round)

        let band = UltraRightGaugeLayout.digiBand
        XCTAssertTrue(band.isBand)
        XCTAssertEqual(band.geometry.shape, .arc)
        XCTAssertEqual(band.geometry.radius, 233)
        XCTAssertEqual(band.geometry.startAngle * 180 / .pi, 135, accuracy: 1e-6)
        XCTAssertEqual(band.geometry.endAngle * 180 / .pi, 45, accuracy: 1e-6)
        XCTAssertTrue(band.geometry.clockwise)
        XCTAssertEqual(band.geometry.trackWidth, 94)
        XCTAssertEqual(band.geometry.warningWidth, 94)
        XCTAssertEqual(band.geometry.cap, .butt)

        let modular = UltraRightGaugeLayout.modular
        XCTAssertEqual(modular.geometry.shape, .line)
        XCTAssertEqual(modular.geometry.lineStartX, 43)
        XCTAssertEqual(modular.geometry.lineStartY, 325)
        XCTAssertEqual(modular.geometry.lineEndX, 557)
        XCTAssertEqual(modular.geometry.lineEndY, 325)
        XCTAssertEqual(modular.geometry.trackWidth, 22)
        XCTAssertEqual(modular.geometry.warningWidth, 7)
        XCTAssertEqual(modular.geometry.cap, .round)

        let layout = UltraLayout(id: "ring", name: "DigiRing", active: [:], palettes: [])
        let rect = try XCTUnwrap(layout.rightInstrument)
        var disabled = layout
        disabled.zones = ["DCA_Map": rect]
        XCTAssertNil(disabled.rightInstrument)

        let battery = UltraRightInstrument(UltraReadings(charge: 16), dual: false,
                                           options: .init(track: .battery))
        let power = UltraRightInstrument(UltraReadings(charge: 16, powerWatts: 2400), dual: false,
                                         options: .init(track: .power, limit: .high))
        XCTAssertEqual(battery.rightWarning.kind, .battery)
        XCTAssertEqual(power.rightWarning.kind, .power)
        XCTAssertEqual(power.rightWarning.ranges(for: .digiRing),
                       .init(reserveStart: 0.8, reserveEnd: 1, crossedStart: 0.8, crossedEnd: 1))
        XCTAssertEqual(power.rightWarning.ranges(for: .digiBand),
                       .init(reserveStart: 0.8, reserveEnd: 1, crossedStart: 0, crossedEnd: 0))
    }

    func testNativeSceneOverridesOnlyRightRedlineRangesWithoutStaleState() throws {
        let scene = try UltraScene()
        let source = Data("""
        local root = CP.DPLayer.create()
        root.frame = CP.DPRect(0, 0, 10, 10)
        local function line(name, r, g, b, endFraction, blend)
            local path = CP.DPPath.create()
            path:moveTo(CP.DPPoint(0, 5))
            path:lineTo(CP.DPPoint(10, 5))
            local layer = CP.DPShapeLayer.create()
            layer.name = name
            layer.frame = CP.DPRect(0, 0, 10, 10)
            layer.path = path
            layer.strokeColor = CP.DPColor(r, g, b, 1)
            layer.lineWidth = 4
            layer.lineCap = CP.DPShapeLayer.LINECAP.BUTT
            layer.strokeStart = 0
            layer.strokeEnd = endFraction
            if blend then layer.blendMode = blend end
            return layer
        end
        local outer = line("TachometerRedline", 1, 0, 0, 1)
        local warning = line("TachometerRedline", 0, 1, 0, 1)
        local mask = line("TachometerRedline", 1, 1, 1, 0.5, CP.DPLayer.BLEND.DESTOUT)
        warning:addSublayer(mask)
        outer:addSublayer(warning)
        root:addSublayer(outer)
        CP.setRootLayer("Cluster_Display", root)
        """.utf8)
        try scene.add("main.lua", source)
        let palette = UltraLayout.Palette(id: "custom", light: "", dark: "")
        let layout = UltraLayout(id: "8BC9ABB1-CB20-595E-92BF-D8F099BF3515", name: "DigiRing",
                                 active: [:], palettes: [palette])
        try scene.start(display: "Cluster_Display",
                        selection: .init(layout: layout, palette: palette, dark: true))
        func pixels(at points: [(Int, Int)]) throws -> [[UInt8]] {
            let ctx = try XCTUnwrap(CGContext(data: nil, width: 10, height: 10, bitsPerComponent: 8,
                                              bytesPerRow: 40, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            try scene.draw(in: ctx)
            let bytes = try XCTUnwrap(ctx.data).assumingMemoryBound(to: UInt8.self)
            return points.map { point in
                let (x, y) = point
                return Array(UnsafeBufferPointer(start: bytes + (y * 10 + x) * 4, count: 4))
            }
        }
        XCTAssertGreaterThan(try scene.tick(0, UltraReadings()), 0)
        var result = try pixels(at: [(2, 5), (7, 5)])
        XCTAssertEqual(result[0], [255, 0, 0, 255])
        XCTAssertEqual(result[1], [0, 255, 0, 255])

        let options = UltraDisplayOptions(track: .power, limit: .medium)
        let values = UltraReadings(powerWatts: 1740)
        let gauge = UltraRightInstrument(values, dual: false, options: options)
        XCTAssertGreaterThan(try scene.tick(0.1, values, dial: gauge, options: options), 0)
        result = try pixels(at: [(2, 5), (9, 5)])
        XCTAssertEqual(result[0], [0, 0, 0, 0])
        XCTAssertEqual(result[1], [0, 255, 0, 255])

        // The legacy tick restores original ranges so no frame keeps stale overrides.
        XCTAssertGreaterThan(try scene.tick(0.2, UltraReadings()), 0)
        result = try pixels(at: [(2, 5), (9, 5)])
        XCTAssertEqual(result[0], [255, 0, 0, 255])
        XCTAssertEqual(result[1], [0, 255, 0, 255])
    }
}
