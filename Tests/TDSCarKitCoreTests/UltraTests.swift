import XCTest
import CoreGraphics
@testable import TDSCarKitCore

final class UltraTests: XCTestCase {
    func testPressureRowHasEqualMarginsIncludingTheUnit() {
        let edge = UltraPressureRow.valueOffset + 36 / 2
        XCTAssertEqual(UltraPressureRow.iconOffset - 16 / 2, -edge)
        XCTAssertEqual(UltraPressureRow.frontCenter - edge, -(UltraPressureRow.unitX + 8))
        XCTAssertLessThan(UltraPressureRow.frontCenter + edge, UltraPressureRow.rearCenter - edge)
        XCTAssertLessThan(UltraPressureRow.rearCenter + edge, UltraPressureRow.unitX - 8)
        XCTAssertLessThan(UltraPressureRow.unitX + 8, 78)
    }

    func testSinglePowerKeepsSpeedAndRangeIndependent() throws {
        let name = UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { prefs.removePersistentDomain(forName: name) }
        XCTAssertFalse(UltraDisplayOptions.load(prefs).singlePower)
        prefs.set(true, forKey: UltraDisplayOptions.singlePowerKey)
        let options = UltraDisplayOptions.load(prefs)
        for style in ["SingleDigiRing", "SingleDigiBand", "SingleDigiBandTicks"] {
            XCTAssertTrue(options.showsPower(style))
        }
        XCTAssertFalse(options.showsPower("DigiRing"))
        XCTAssertFalse(options.showsPower("MapsMedia"))
        var readings = UltraReadings(kmh: 42, range: 33, powerWatts: -950)
        XCTAssertEqual(readings.singlePowerText, "-0.95")
        XCTAssertEqual(readings.powerFraction(.medium), 0.475, accuracy: 0.001)
        readings.powerWatts = 3100
        XCTAssertEqual(readings.powerFraction(.high), 1)
        XCTAssertEqual(readings.singlePowerText, "3.10")
        readings.powerWatts = 0
        XCTAssertEqual(readings.singlePowerText, "0.00")
        readings.powerWatts = nil
        XCTAssertEqual(readings.singlePowerText, "—")
        XCTAssertEqual(readings.kmh, 42)
        XCTAssertEqual(readings.range, 33)
    }

    func testPhonePreviewUsesRenderedCanvasForOversizedBrowser() {
        let layout = UltraLayout(id: "1", name: "SingleDigiRing", active: [:], palettes: [])
        let reported = CGSize(width: 1290, height: 2220)
        let canvas = UltraPanel.canvasSize(for: reported)
        let panel = UltraPanel(layout, output: reported, options: .init(bottomPressure: true))
        XCTAssertEqual(canvas, CGSize(width: 800, height: 336))
        XCTAssertEqual(canvas, panel.size)
        XCTAssertEqual(1140 * canvas.height / canvas.width, 478.8, accuracy: 0.001)
        let portrait = CGSize(width: 900, height: 1600)
        XCTAssertEqual(UltraPanel.canvasSize(for: portrait), portrait)
    }

    func testLocalPanelAndCroppedTouch() throws {
        let layout = UltraLayout(id: "1", name: "Cobranded", active: [:], palettes: [])
        var options = UltraDisplayOptions(bottomPressure: false)
        let size = CGSize(width: 800, height: 336)
        let golden = UltraPanel(layout, output: size, options: options)
        XCTAssertEqual(golden.map, CGRect(x: 247, y: 7, width: 306, height: 322))
        let decoded = UltraMapQuality.smooth.request(layout: layout, output: size, options: options)
        XCTAssertEqual(decoded, CGSize(width: 704, height: 648))
        let local = UltraMapQuality.smooth.request(layout: layout, output: size,
                                                   dock: UltraDockSettings(mode: .full), options: options)
        XCTAssertEqual(local, CGSize(width: 616, height: 648))
        let cut = try XCTUnwrap(UltraDockSettings().crop(size: decoded, zone: golden.map, detected: .left))
        let src = cut.crop(CGRect(origin: .zero, size: decoded))
        var hit = UltraMapHit(canvas: size, window: golden.map, source: src, decoded: decoded, radius: 24)
        let point = try XCTUnwrap(hit.point(x: 0.5, y: 0.5, view: .cluster, browser: false))
        XCTAssertGreaterThan(point.0, 0.5)
        XCTAssertEqual(point.1, 0.5, accuracy: 0.0001)
        XCTAssertNil(hit.point(x: 0.1, y: 0.5, view: .cluster, browser: false))
        XCTAssertNil(hit.point(x: 0.5, y: 0.75, view: .pair, browser: true))
        hit.blocked = CGRect(x: 385, y: 150, width: 30, height: 36)
        XCTAssertNil(hit.point(x: 0.5, y: 0.5, view: .cluster, browser: false))
        XCTAssertNotNil(hit.point(x: 0.5, y: 0.7, view: .cluster, browser: false))
        options.proportion = .large
        XCTAssertEqual(UltraPanel(layout, output: size, options: options).map,
                       CGRect(x: 268, y: 19, width: 264, height: 298))
        for name in ["Cobranded", "DigiRing", "DigiBand", "DigiBandTicks", "Modular", "MapsMedia",
                     "SingleDigiRing", "SingleDigiBand", "SingleDigiBandTicks"] {
            let style = UltraLayout(id: name, name: name, active: [:], palettes: [])
            for (w,h) in [(800,336),(800,260),(800,480),(480,192),(1024,600),(345,255)] {
                for ratio in [UltraProportion.large, .golden] {
                    for pressure in [true, false] {
                        let panel = UltraPanel(style, output: CGSize(width: w,height: h),
                                               options: .init(bottomPressure: pressure, proportion: ratio))
                        XCTAssertTrue(panel.canvas.contains(panel.map))
                        XCTAssertEqual(panel.videoMap, name == "MapsMedia" ? panel.canvas : panel.map)
                        XCTAssertEqual(panel.videoMap.height * panel.visibleMapFraction, panel.map.height, accuracy: 0.001)
                        if panel.media { XCTAssertTrue(panel.videoMap.contains(panel.left)) }
                        let route = UltraPreviewRoute(panel.map.size)
                        let bounds = CGRect(x: 0, y: 0, width: route.w, height: route.h)
                        for box in [route.turn, route.demo, route.logo, route.arrow] {
                            XCTAssertTrue(bounds.contains(box))
                        }
                        XCTAssertLessThan(route.turn.maxX, route.demo.minX)
                        XCTAssertLessThan(route.turn.maxY, route.bendY)
                        XCTAssertGreaterThan(route.arrow.minY, route.bendY + 18)
                        XCTAssertLessThan(route.arrow.maxX, route.logo.minX)
                        XCTAssertFalse(panel.map.intersects(panel.left))
                        if let right = panel.right { XCTAssertFalse(panel.map.intersects(right)) }
                        if let bar = panel.footer {
                            XCTAssertTrue(panel.canvas.contains(bar))
                            XCTAssertEqual(bar.midX, panel.canvas.midX, accuracy: 0.01)
                        }
                    }
                }
            }
        }
    }

    func testMainMapPreferenceAndNineLayouts() throws {
        let name = UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { prefs.removePersistentDomain(forName: name) }
        XCTAssertEqual(UltraMapSource.load(prefs), .main)
        XCTAssertEqual(UltraMapQuality.load(prefs), .smooth)
        prefs.set("factory", forKey: UltraMapSource.preference)
        XCTAssertEqual(UltraMapSource.load(prefs), .factory)
        prefs.set("smart", forKey: UltraMapSource.preference)
        XCTAssertEqual(UltraMapSource.load(prefs), .smart)
        prefs.set("independent", forKey: UltraMapSource.preference)
        let independent = UltraMapSource.load(prefs)
        XCTAssertEqual(independent, .independent)
        XCTAssertFalse(independent.usesMainVideo)
        XCTAssertFalse(independent.needsSecondaryVideo)
        XCTAssertEqual(independent.clusterMode(.map), .main)
        prefs.set("unrecognized", forKey: UltraMapSource.preference)
        XCTAssertEqual(UltraMapSource.load(prefs), .main)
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
                let zone = layout.localMapsMedia?.mapBox ?? layout.mapRect
                for preference in [UltraDockSettings.Layout.side, .bottom] {
                    let settings = UltraDockSettings(layout: preference)
                    let actual = quality.request(layout: layout, output: output, dock: settings)
                    let cut = try XCTUnwrap(settings.crop(size: actual, zone: zone, detected: nil))
                    XCTAssertEqual(cut.edge, preference == .bottom ? .bottom : .left)
                    let visible = cut.crop(CGRect(origin: .zero, size: actual))
                    XCTAssertEqual(visible.width / visible.height, zone.width / zone.height, accuracy: 0.02)
                }
            }
        }
    }

    func testDockUsesActualFrameInsteadOfSampleThickness() {
        let zone = CGRect(x: 275, y: 68, width: 250, height: 200)
        let settings = UltraDockSettings()
        let actual = CGSize(width: 832, height: 600)
        typealias Match = UltraMainDock.Match
        XCTAssertEqual(settings.crop(size: actual, zone: zone, detected: nil), Match(edge: .left, pixels: 82))
        XCTAssertEqual(UltraDockSettings(layout: .bottom).crop(size: actual, zone: zone, detected: nil),
                       Match(edge: .left, pixels: 82))
        XCTAssertEqual(settings.crop(size: actual, zone: zone, detected: .right), Match(edge: .right, pixels: 82))
        XCTAssertEqual(settings.crop(size: actual, zone: zone, detected: .bottom), Match(edge: .bottom, pixels: 80))
        XCTAssertEqual(settings.crop(size: CGSize(width: 752, height: 696), zone: zone, detected: nil),
                       Match(edge: .bottom, pixels: 94))
        XCTAssertEqual(settings.crop(size: CGSize(width: 1920, height: 720), zone: zone, detected: nil)?.pixels, 96)
        XCTAssertNil(settings.crop(size: CGSize(width: 750, height: 600), zone: zone, detected: nil))
        XCTAssertNil(UltraDockSettings(mode: .full).crop(size: actual, zone: zone, detected: .left))
        let manual = UltraDockSettings(mode: .right, percent: 20)
        XCTAssertEqual(manual.crop(size: actual, zone: zone, detected: .left), Match(edge: .right, pixels: 120))
        let learned = UltraDockSettings(layout: .auto, lastDock: .bottom)
        let layout = UltraLayout(id: "Cobranded", name: "", active: [:], palettes: [])
        let output = CGSize(width: 800, height: 336)
        XCTAssertEqual(UltraMapQuality.hd.request(layout: layout, output: output, dock: learned),
                       CGSize(width: 752, height: 696))
    }

    func testMeasuredDockChangesNextRequestAndKeepsEdgeTouchesInSync() throws {
        let name = "UltraDock-" + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { prefs.removePersistentDomain(forName: name) }
        let layout = UltraLayout(id: "c", name: "MapsMedia", active: [:], palettes: [])
        let canvas = CGSize(width: 640, height: 260)
        let options = UltraDisplayOptions(bottomPressure: true, proportion: .golden)
        let panel = UltraPanel(layout, output: canvas, options: options)
        let first = try XCTUnwrap(UltraDockCalibration(scope: "A", defaults: prefs))
        first.record(.init(edge: .left, pixels: 63), size: CGSize(width: 1280, height: 309), defaults: prefs)
        let initial = UltraDockSettings.load(prefs, calibration: first)
        XCTAssertNil(initial.learnedFraction)
        XCTAssertEqual(UltraMapQuality.smooth.request(layout: layout, output: canvas, dock: initial,
                                                       options: options, outputScaleX: 1.25),
                       CGSize(width: 1352, height: 520))
        let next = UltraDockSettings.load(prefs, calibration: UltraDockCalibration(scope: "A", defaults: prefs))
        let size = UltraMapQuality.smooth.request(layout: layout, output: canvas, dock: next,
                                                 options: options, outputScaleX: 1.25)
        XCTAssertEqual(size, CGSize(width: 1408, height: 528))
        let cut = try XCTUnwrap(next.crop(size: size, zone: panel.videoMap, detected: .left, innerBoundary: 108))
        let source = cut.crop(CGRect(origin: .zero, size: size))
        XCTAssertEqual(panel.fittedMap(source.size, outputScaleX: 1.25), panel.videoMap)
        var hit = UltraMapHit(canvas: canvas, window: panel.videoMap, source: source, decoded: size,
                              radius: 0, snapToWindow: true, interactiveBounds: panel.map)
        let left = try XCTUnwrap(hit.point(x: 0, y: 0.3, view: .cluster, browser: false))
        XCTAssertEqual(left.0, 108.0 / 1408, accuracy: 0.00001)
        XCTAssertEqual(left.1, 0.3, accuracy: 0.00001)
        hit.blocked = CGRect(x: 300, y: 120, width: 40, height: 25)
        XCTAssertNil(hit.point(x: 0.5, y: 0.5, view: .cluster, browser: false))
        // At 208 px the shorter strip now exposes the map. The strip itself still blocks taps.
        let exposed = try XCTUnwrap(hit.point(x: 0.5, y: 0.8, view: .cluster, browser: false))
        XCTAssertEqual(exposed.1, 0.8, accuracy: 0.00001)
        XCTAssertNil(hit.point(x: 0.5, y: Double(panel.left.midY / canvas.height), view: .cluster, browser: false))
        XCTAssertNotNil(hit.point(x: 0.5, y: 0.75, view: .cluster, browser: false))
        let nearly = CGSize(width: 1278.5, height: 520)
        XCTAssertEqual(panel.fittedMap(nearly, outputScaleX: 1.25), panel.videoMap)
        XCTAssertNotEqual(panel.fittedMap(nearly, outputScaleX: 1.5), panel.videoMap)
        for quality in UltraMapQuality.allCases {
            let request = quality.request(zone: panel.videoMap.size, dock: next, outputScaleX: 1.25)
            XCTAssertTrue((320...1920).contains(request.width) && (320...1080).contains(request.height))
            XCTAssertEqual(Int(request.width) % 8 + Int(request.height) % 8, 0)
        }
        // Rounding the measured menu separately may make an adjacent block fit better.
        first.record(.init(edge: .left, pixels: 44), size: size, defaults: prefs)
        let refined = UltraDockSettings.load(prefs, calibration: UltraDockCalibration(scope: "A", defaults: prefs))
        XCTAssertEqual(UltraMapQuality.smooth.request(zone: panel.videoMap.size, dock: refined, outputScaleX: 1.25),
                       CGSize(width: 1344, height: 528))
    }

    func testDockMemoryIsScopedPerAxisAndHonorsManualOverridesAndReset() throws {
        let name = "UltraDock-" + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { prefs.removePersistentDomain(forName: name) }
        func load(_ scope: String) -> UltraDockSettings {
            UltraDockSettings.load(prefs, calibration: UltraDockCalibration(scope: scope, defaults: prefs))
        }
        XCTAssertNil(UltraDockCalibration(scope: nil, defaults: prefs))
        let a = try XCTUnwrap(load("A").calibration)
        let b = try XCTUnwrap(load("B").calibration)
        let size = CGSize(width: 1280, height: 400)
        a.record(.init(edge: .left, pixels: 150), size: size, defaults: prefs)
        XCTAssertNil(load("A").learnedFraction)
        a.record(.init(edge: .left, pixels: 44), size: size, defaults: prefs)
        a.record(.init(edge: .left, pixels: 45), size: size, defaults: prefs)
        XCTAssertNil(load("B").learnedFraction)
        b.record(.init(edge: .right, pixels: 80), size: size, defaults: prefs)
        a.record(.init(edge: .bottom, pixels: 72), size: size, defaults: prefs)
        XCTAssertEqual(load("A").fraction, 0.11, accuracy: 0.00001)
        prefs.set("auto", forKey: UltraDockSettings.layoutKey)
        XCTAssertTrue(load("A").prefersBottom)
        XCTAssertEqual(load("A").fraction, 0.18, accuracy: 0.00001)
        prefs.set("left", forKey: UltraDockSettings.modeKey)
        XCTAssertNil(load("A").learnedFraction)
        prefs.set("auto", forKey: UltraDockSettings.modeKey)
        prefs.set(15, forKey: UltraDockSettings.percentKey)
        XCTAssertNil(load("A").learnedFraction)
        XCTAssertEqual(load("A").fraction, 0.15, accuracy: 0.00001)
        prefs.set("full", forKey: UltraDockSettings.modeKey)
        XCTAssertEqual(load("A").fraction, 0)
        prefs.set("auto", forKey: UltraDockSettings.modeKey)
        prefs.set(0, forKey: UltraDockSettings.percentKey)
        a.report("1280×400|bottom|72", defaults: prefs)
        XCTAssertNotNil(prefs.string(forKey: UltraDockCalibration.reportKey("A")))
        UltraDockCalibration.reset(scope: "A", defaults: prefs)
        a.report("1280×400|left|44", defaults: prefs)
        a.record(.init(edge: .left, pixels: 44), size: size, defaults: prefs)
        XCTAssertNil(prefs.string(forKey: UltraDockCalibration.reportKey("A")))
        XCTAssertNil(load("A").learnedFraction)
        XCTAssertNil(load("A").lastDock)
        XCTAssertEqual(load("B").fraction, 0.20, accuracy: 0.00001)
    }

    func testMediaSpeedMovesWithoutChangingFactoryScale() throws {
        let layout = UltraLayout(id: "c", name: "MapsMedia", active: [:], palettes: [])
        let src = UltraMediaSpeed.source
        for (w, h) in [(345,255), (640,260), (800,260), (800,480), (1920,720), (1280,260)] {
            let size = CGSize(width: w, height: h)
            for ratio in [UltraProportion.large, .golden] {
                let off = UltraPanel(layout, output: size, options: .init(bottomPressure: false, proportion: ratio))
                let on = UltraPanel(layout, output: size, options: .init(bottomPressure: true, proportion: ratio))
                let single = UltraMediaSpeed(strip: off.left, pressure: off.footer != nil).frame
                let raised = UltraMediaSpeed(strip: on.left, pressure: on.footer != nil).frame
                let scale = raised.width / src.width
                XCTAssertEqual(single.size, raised.size)
                XCTAssertEqual(scale, raised.height / src.height, accuracy: 0.001)
                if w == 1920 { XCTAssertEqual(scale, 1, accuracy: 0.001) }
                XCTAssertEqual(raised.midX, size.width / 2, accuracy: 0.001)
                XCTAssertEqual(single.midX, raised.midX, accuracy: 0.001)
                XCTAssertEqual(single.midY, off.left.midY, accuracy: 0.001)
                XCTAssertEqual(single.midY - raised.midY, on.left.height * 0.215, accuracy: 0.001)
                XCTAssertEqual(off.left, on.left)
                if h == 260 {
                    XCTAssertEqual(on.left.height, ratio == .golden ? 49 : 57)
                    if w == 640 { XCTAssertEqual(scale, 1.0 / 3, accuracy: 0.001) }
                }
                let footer = try XCTUnwrap(on.footer)
                XCTAssertGreaterThanOrEqual(raised.midY - 32 * scale, on.left.minY)
                XCTAssertLessThanOrEqual(raised.midY + 32 * scale, footer.minY)
            }
        }
    }

    func testMapOnlyUsesWholeCanvasAndRestoresGauges() throws {
        let name = UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { prefs.removePersistentDomain(forName: name) }
        let original = UltraDisplayOptions.load(prefs)
        XCTAssertFalse(original.mapOnly)
        prefs.set(true, forKey: UltraDisplayOptions.mapOnlyKey)
        let options = UltraDisplayOptions.load(prefs)
        XCTAssertTrue(options.mapOnly)
        let size = CGSize(width: 800, height: 260)
        for style in ["MapsMedia", "SingleDigiRing", "DigiRing"] {
            let layout = UltraLayout(id: "c", name: style, active: [:], palettes: [])
            let panel = UltraPanel(layout, output: size, options: options)
            XCTAssertEqual(panel.map, CGRect(origin: .zero, size: size))
            XCTAssertEqual(panel.videoMap, panel.map)
            XCTAssertEqual(panel.visibleMapFraction, 1)
            XCTAssertTrue(panel.left.isEmpty)
            XCTAssertNil(panel.right)
            XCTAssertNil(panel.footer)
            let hit = UltraMapHit(canvas: size, window: panel.videoMap, source: panel.map,
                                  decoded: size, radius: 0, interactiveBounds: panel.map)
            XCTAssertNotNil(hit.point(x: 0.5, y: 0.99, view: .cluster, browser: false))
            XCTAssertFalse(UltraPanel(layout, output: size, options: original).left.isEmpty)
        }
        prefs.set(false, forKey: UltraDisplayOptions.mapOnlyKey)
        XCTAssertEqual(UltraDisplayOptions.load(prefs), original)
    }

    func testMapsMediaStripSpansFullWidthOverFullHeightVideo() {
        let layout = UltraLayout(id: "c", name: "MapsMedia", active: [:], palettes: [])
        for size in [CGSize(width: 640, height: 260), CGSize(width: 800, height: 260),
                     CGSize(width: 345, height: 255)] {
            for pressure in [false, true] {
                let panel = UltraPanel(layout, output: size, options: .init(bottomPressure: pressure))
                XCTAssertEqual(panel.videoMap, panel.canvas)
                XCTAssertEqual(panel.left.minX, 0)
                XCTAssertEqual(panel.left.width, size.width)
                XCTAssertEqual(panel.left.minY, panel.map.maxY)
                XCTAssertEqual(panel.left.maxY, size.height)
                XCTAssertEqual(panel.map.union(panel.left), panel.canvas)
            }
        }
    }

    func testMapsMediaEdgeExtensionKeepsDockAndPaddingOutOfTouchArea() throws {
        let layout = UltraLayout(id: "c", name: "MapsMedia", active: [:], palettes: [])
        let decoded = CGSize(width: 1280, height: 404)
        for width: CGFloat in [800, 640] {
            let size = CGSize(width: width, height: 260)
            let panel = UltraPanel(layout, output: size, options: .init(bottomPressure: true, proportion: .golden))
            XCTAssertEqual(panel.map.height, 211)
            let cut = try XCTUnwrap(UltraDockSettings().crop(size: decoded, zone: panel.videoMap,
                                                            detected: .left, innerBoundary: 63))
            let source = cut.crop(CGRect(origin: .zero, size: decoded))
            let visible = panel.fittedMap(source.size)
            XCTAssertEqual(visible.width / visible.height, 1217.0 / 404, accuracy: 0.0001)
            XCTAssertEqual(visible.midX, panel.videoMap.midX, accuracy: 0.001)
            XCTAssertEqual(visible.midY, panel.videoMap.midY, accuracy: 0.001)
            let hit = UltraMapHit(canvas: size, window: panel.videoMap, source: source, decoded: decoded,
                                  radius: 0, interactiveBounds: panel.map)
            let y = Double(panel.videoMap.midY / size.height)
            let center = try XCTUnwrap(hit.point(x: 0.5, y: y, view: .cluster, browser: false))
            XCTAssertEqual(center.0, Double(source.midX / decoded.width), accuracy: 0.0001)
            XCTAssertNotNil(hit.point(x: 0.5, y: 210.0/260, view: .cluster, browser: false))
            XCTAssertNil(hit.point(x: 0.5, y: 211.0/260, view: .cluster, browser: false))
            if width == 800 {
                XCTAssertTrue((8...9).contains(visible.minX))
                XCTAssertNil(hit.point(x: 0.001, y: y, view: .cluster, browser: false))
                XCTAssertNil(hit.point(x: 0.999, y: y, view: .cluster, browser: false))
            } else {
                XCTAssertNil(hit.point(x: 0.5, y: 0.001, view: .cluster, browser: false))
                XCTAssertNotNil(hit.point(x: 0.5, y: 0.75, view: .cluster, browser: false))
            }
        }
    }

    func testFloatingDockOverWallpaperAndVisibleRoundedWindow() throws {
        var detector = UltraMainDock()
        func sample(icons: Bool) {
            detector.sample(width: 2000, height: 824) { x, y in
                if x < 11 || x >= 148 { return 0x292625 }
                if icons && (36...122).contains(x) && y % 120 < 50 { return 0x0077ee }
                return 0xeddecd
            }
        }
        sample(icons: false)
        sample(icons: false)
        XCTAssertNil(detector.boundary)
        sample(icons: true)
        XCTAssertNil(detector.boundary)
        sample(icons: true)
        let match = try XCTUnwrap(detector.boundary)
        XCTAssertEqual(match.edge, .left)
        XCTAssertTrue((148...155).contains(match.pixels))
        XCTAssertNil(detector.measurement)
        sample(icons: true)
        XCTAssertEqual(detector.measurement, match)
        sample(icons: false)
        XCTAssertNil(detector.measurement)
        XCTAssertEqual(detector.boundary, match)

        let size = CGSize(width: 800, height: 260)
        let layout = UltraLayout(id: "1", name: "SingleDigiRing", active: [:], palettes: [])
        let panel = UltraPanel(layout, output: size, options: .init(bottomPressure: true, proportion: .golden))
        let source = match.crop(CGRect(x: 0, y: 0, width: 2000, height: 824))
        let window = panel.fittedMap(source.size)
        XCTAssertGreaterThan(window.minX, panel.map.minX)
        XCTAssertEqual(window.height, panel.map.height, accuracy: 0.001)
        XCTAssertEqual(window.midX, panel.map.midX, accuracy: 0.001)
        XCTAssertEqual(window.width / window.height, source.width / source.height, accuracy: 0.001)
        let hit = UltraMapHit(canvas: size, window: window, source: source,
                              decoded: CGSize(width: 2000, height: 824), radius: window.height * 0.092)
        XCTAssertNil(hit.point(x: (window.minX + 1) / size.width, y: (window.minY + 1) / size.height,
                               view: .cluster, browser: false))
        XCTAssertNotNil(hit.point(x: window.midX / size.width, y: window.midY / size.height,
                                  view: .cluster, browser: false))
        let wide = panel.fittedMap(CGSize(width: 1700, height: 400))
        XCTAssertEqual(wide.width, panel.map.width, accuracy: 0.001)
        XCTAssertGreaterThan(wide.minY, panel.map.minY)
    }

    func testFloatingNightDockProtectsMapFromResidualIcons() throws {
        let frame = CGSize(width: 1280, height: 527)
        let zone = CGRect(x: 306, y: 7, width: 487, height: 213)
        let settings = UltraDockSettings()
        let planned = try XCTUnwrap(settings.crop(size: frame, zone: zone, detected: .left))
        XCTAssertEqual(planned.pixels, 75)
        var detector = UltraMainDock()
        func sample(_ depth: Int, icons: Bool = true) {
            detector.sample(width: 1280, height: 527) { x, y in
                if x < 7 || x >= depth { return 0x142e38 }
                if icons && (23...78).contains(x) && y % 88 < 40 { return 0xf0ffff }
                return 0x243a44
            }
        }
        sample(95, icons: false)
        sample(95, icons: false)
        XCTAssertNil(detector.boundary)
        sample(75)
        sample(95)
        XCTAssertNil(detector.boundary)
        sample(95)
        let match = try XCTUnwrap(detector.boundary)
        XCTAssertEqual(match.edge, .left)
        XCTAssertTrue((95...99).contains(match.pixels))
        let cut = settings.crop(size: frame, zone: zone, detected: match.edge, innerBoundary: match.pixels)
        XCTAssertEqual(cut, match)
        XCTAssertEqual(settings.crop(size: frame, zone: zone, detected: .left, innerBoundary: 60)?.pixels, 60)
        XCTAssertEqual(UltraDockSettings(mode: .right).crop(size: frame, zone: zone,
            detected: match.edge, innerBoundary: match.pixels), UltraMainDock.Match(edge: .right, pixels: 75))
        XCTAssertEqual(UltraDockSettings(percent: 10).crop(size: frame, zone: zone,
            detected: match.edge, innerBoundary: match.pixels)?.pixels, 53)
        XCTAssertNil(UltraDockSettings(mode: .full).crop(size: frame, zone: zone,
            detected: match.edge, innerBoundary: match.pixels))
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
            XCTAssertEqual(detector.confirmed, edge)
            let zone = CGRect(x: 0, y: 0, width: edge == .bottom ? 320 : 288, height: edge == .bottom ? 208 : 240)
            let cut = UltraDockSettings().crop(size: frame.size, zone: zone, detected: detector.confirmed)
            XCTAssertEqual(cut?.crop(frame),
                           CGRect(x: edge == .left ? 32 : 0, y: edge == .bottom ? 32 : 0,
                                  width: edge == .bottom ? 320 : 288, height: edge == .bottom ? 208 : 240))
            for _ in 0..<2 {
                detector.sample(width: 320, height: 240) { x, _ in x < 32 ? 0 : 0xffffff }
                XCTAssertEqual(detector.confirmed, edge)
            }
            detector.sample(width: 640, height: 480) { _, _ in 0 }
            XCTAssertNil(detector.confirmed)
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
        XCTAssertEqual(basic.parameters.first { $0.id == 6 }?.value, Data([0x43, 1]))
        let ultra = try AccessoryMessages.identification(name: "test", deviceID: address, nowPlaying: true)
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

    func testLocalMapRoutingAndLegacyStatusBar() throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertEqual(UltraDockSettings.load(defaults).layout, .side)
        defaults.set("sidebar", forKey: "ultraMainBar")
        XCTAssertEqual(UltraDockSettings.load(defaults).layout, .side)
        defaults.set("factory", forKey: "ultraMainBar")
        XCTAssertEqual(UltraDockSettings.load(defaults).layout, .bottom)
        defaults.set("auto", forKey: UltraDockSettings.layoutKey)
        XCTAssertEqual(UltraDockSettings.load(defaults).layout, .auto)
        for mode in CarPlayClusterMode.allCases {
            XCTAssertNil(UltraMapSource.main.clusterMode(mode).url)
            XCTAssertNotNil(UltraMapSource.smart.clusterMode(mode).url)
            XCTAssertNotNil(UltraMapSource.factory.clusterMode(mode).url)
        }
    }

    func testRawSecondaryIsReadOnlyAndIndependentOfGaugeMap() {
        XCTAssertEqual(UltraMapSource.main.clusterMode(.turn, phoneSecondary: true), .turn)
        XCTAssertEqual(UltraMapSource.main.clusterMode(.combined, vehicleSecondary: true), .combined)
        XCTAssertEqual(UltraMapSource.main.clusterMode(.main, vehicleSecondary: true), .map)
        XCTAssertEqual(UltraMapSource.main.clusterMode(.combined), .main)
        XCTAssertNil(UltraView.secondary.mainPoint(x: 0.5, y: 0.5, browser: true, aspect: 2))
        XCTAssertNil(UltraView.secondary.resolved(main: true, cluster: false))
        XCTAssertEqual(UltraView.secondary.resolved(main: false, cluster: true), .secondary)
    }

    func testIndependentMapTargetsUseOutputOrDialAndKeepBothAspects() {
        let output = CGSize(width: 640, height: 260)
        let window = CGSize(width: 480, height: 560)
        for phone in [true, false] {
            for vehicle in [true, false] {
                let plan = UltraMapSurfaces(output: output, window: window, quality: .smooth,
                                            phoneMap: phone, vehicleMap: vehicle)
                XCTAssertEqual(plan.full, phone || vehicle ? CGSize(width: 1280, height: 520) : nil)
                XCTAssertEqual(plan.dial, phone && vehicle ? nil : window)
                XCTAssertEqual(plan.canvas.width, phone || vehicle ? 1280 : 480)
                XCTAssertEqual(plan.canvas.height, phone && vehicle ? 520 : 560)
                let media = UltraMapSurfaces(output: output, window: CGSize(width: 1280, height: 520),
                                             quality: .smooth, phoneMap: phone, vehicleMap: vehicle,
                                             visibleFraction: 199.0 / 260)
                XCTAssertEqual(media.dialVisibleFraction, phone && vehicle ? 1 : 199.0 / 260)
                XCTAssertEqual(media.canvas, CGSize(width: 1280, height: 520))
            }
        }
    }

    func testVehicleSelectionAndLegacyCustomCard() throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertTrue(CarPlayClusterMode.vehicleMain(defaults))
        defaults.set(true, forKey: "browserInstrumentMap")
        XCTAssertTrue(CarPlayClusterMode.vehicleMain(defaults))
        defaults.set("custom", forKey: CarPlayClusterMode.preference)
        XCTAssertTrue(CarPlayClusterMode.vehicleMain(defaults))
        defaults.set(false, forKey: CarPlayClusterMode.vehicleMainKey)
        XCTAssertFalse(CarPlayClusterMode.vehicleMain(defaults))
        XCTAssertEqual(CarPlayClusterMode.navigation(defaults), .map)
        defaults.set(true, forKey: CarPlayClusterMode.vehicleMainKey)
        defaults.set("turn", forKey: CarPlayClusterMode.preference)
        XCTAssertTrue(CarPlayClusterMode.vehicleMain(defaults))
        XCTAssertEqual(CarPlayClusterMode.navigation(defaults), .turn)
    }

    func testSpeedScaleKeepsLiveSpeedIndependentOfDialRange() throws {
        XCTAssertEqual(UltraSpeedScale.allCases.map { $0.rawValue }, [300, 40, 60, 80, 100, 120])
        XCTAssertEqual(UltraSpeedScale.allCases.map { $0.mph }, [186, 25, 37, 50, 62, 75])
        XCTAssertNil(UltraSpeedScale.city.fraction(nil))
        XCTAssertEqual(UltraSpeedScale.city.fraction(30), 0.5)
        XCTAssertEqual(UltraSpeedScale.city.fraction(85), 1)
        for scale in UltraSpeedScale.allCases {
            let sample = UltraReadings(kmh: 85)
            _ = scale.fraction(sample.kmh)
            XCTAssertEqual(sample.kmh, 85)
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

    func testMediaMissingSpeedAndPressureAreDisplayOnly() {
        let strip = CGRect(x: 0, y: 211, width: 640, height: 49)
        var sample = UltraReadings()
        XCTAssertNil(sample.kmh)
        XCTAssertEqual(sample.mediaSpeedText, "0")
        XCTAssertFalse(sample.hasMediaPressure)
        let centered = UltraMediaSpeed(strip: strip, pressure: sample.hasMediaPressure).frame
        XCTAssertEqual(centered.midY, strip.midY, accuracy: 0.001)
        sample.kmh = 32
        sample.rear = 2.4
        XCTAssertEqual(sample.mediaSpeedText, "32")
        XCTAssertTrue(sample.hasMediaPressure)
        let raised = UltraMediaSpeed(strip: strip, pressure: sample.hasMediaPressure).frame
        XCTAssertLessThan(raised.midY, centered.midY)
        XCTAssertEqual(raised.size, centered.size)
        XCTAssertTrue(UltraReadings(previousFront: 2.3).hasMediaPressure)
        XCTAssertFalse(UltraReadings(front: .nan, rear: -1).hasMediaPressure)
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
            XCTAssertEqual(CarPlayClusterMode.loadLocalUltra(defaults), mode == .main ? .combined : (mode == .custom ? .map : mode))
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

    func testPinnedDownloadsAndOlderClusterCache() throws {
        XCTAssertEqual(Set(UltraTheme.assets.map(\.sha256)).count, 5)
        for asset in UltraTheme.assets {
            XCTAssertEqual(asset.url.host, "updates.cdn-apple.com")
            XCTAssertEqual(asset.url.scheme, "https")
            XCTAssertEqual(asset.sha256.count, 64)
            XCTAssertTrue((1...60_000_000).contains(asset.bytes))
            var old = UltraTheme(identifier: asset.identifier, version: asset.version,
                                 minimumSDKVersion: "19.0", cluster: "Cluster_Display",
                                 center: "Center_Display", layouts: [], ring: Data())
            old.archiveID = asset.sha256
            XCTAssertTrue(old.requiresDarkCluster)
        }
        var sample = UltraCenterSample()
        XCTAssertFalse(sample.blank)
        sample.add(255)
        sample.add(252)
        XCTAssertTrue(sample.blank)
        sample.add(70)
        XCTAssertFalse(sample.blank)
    }

    func testLocalMapFillsInsetWithoutStretchingCards() {
        let wide = CGRect(x: 0, y: 0, width: 1920, height: 720)
        let ring = UltraLayout(id: "a", name: "DigiRing", active: [:], palettes: [])
        let single = UltraLayout(id: "b", name: "SingleDigiRing", active: [:], palettes: [])
        let maps = UltraLayout(id: "c", name: "MapsMedia", active: [:], palettes: [])
        XCTAssertEqual(ring.localMapSize, CGSize(width: 800, height: 640))
        XCTAssertEqual(single.localMapSize, CGSize(width: 800, height: 800))
        XCTAssertEqual(maps.localMapSize, wide.size)
        XCTAssertEqual(ring.localMapCrop(wide, mode: .map), CGRect(x: 510, y: 0, width: 900, height: 720))
        XCTAssertEqual(single.localMapCrop(wide, mode: .custom), CGRect(x: 600, y: 0, width: 720, height: 720))
        XCTAssertEqual(maps.localMapCrop(wide, mode: .map), wide)
        let negotiated = CGRect(x: 0, y: 0, width: 1280, height: 520)
        XCTAssertEqual(maps.localMapCrop(negotiated, mode: .map), negotiated)
        XCTAssertEqual(maps.localMapCrop(negotiated, mode: .combined), negotiated)
        XCTAssertEqual(maps.localMapCrop(wide, mode: .combined), wide)
        XCTAssertEqual(ring.localMapCrop(wide, mode: .combined), wide)
        XCTAssertEqual(ring.localMapCrop(wide, mode: .turn), wide)
        XCTAssertEqual(ring.localMapCrop(ring.mapRect, mode: .map), ring.mapRect)
    }

    func testMediaStripFollowsMapWithHysteresis() {
        var sample = UltraCenterSample()
        XCTAssertTrue(sample.mediaNight(previous: true))
        sample.add(40)
        XCTAssertTrue(sample.mediaNight(previous: false))
        sample.add(216)
        XCTAssertTrue(sample.mediaNight(previous: true))
        XCTAssertFalse(sample.mediaNight(previous: false))
        sample.add(240)
        XCTAssertFalse(sample.mediaNight(previous: true))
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
        XCTAssertEqual(media.mapBox, maps.mapRect)
        XCTAssertEqual(media.strip, CGRect(x: 0, y: 0, width: 1920, height: 204))
        XCTAssertTrue(media.mapBox.contains(media.strip))
        XCTAssertEqual(media.mapBox.maxY, 720)
        XCTAssertEqual(media.secondarySize, CGSize(width: 1920, height: 720))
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
            XCTAssertEqual(mode.resolved(main: true, cluster: false), (mode == .separate || mode == .secondary) ? nil : .main)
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
                    XCTAssertEqual(ranges.crossedStart, layout.isBand ? 0 : 0.8)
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
