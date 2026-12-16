import CoreGraphics
import XCTest
@testable import TDSCarKitCore

final class ANTBMSCardConfigurationTests: XCTestCase {
    private func reading(cells: [Double?] = [4.1, nil, 4.106], temperatures: [Double?] = [nil, 14],
                         protection: UInt64 = 0) -> ANTBMSReading {
        ANTBMSReading(voltage: 82.78, current: -12.3, power: -1018, stateOfCharge: 78,
            stateOfHealth: 100, stateCode: 4, capacityAh: 170, remainingAh: 131.92,
            cells: cells, temperatures: temperatures, mosTemperature: 15,
            protectionBits: protection, warningBits: 0)
    }

    func testExistingUsersKeepAllMetricsInTwoLines() {
        let card = ANTBMSCardConfiguration()
        XCTAssertEqual(card.size, .medium)
        XCTAssertEqual(card.lines(for: reading()),
                       ["蚂蚁  78%  82.78V  14°C", "-12.3A  -1018W  压差 6mV"])
    }

    func testCompactCardPreservesExistingFields() {
        let card = ANTBMSCardConfiguration(savedFields: ANTBMSCardConfiguration.compactFields.map(\.rawValue))
        XCTAssertEqual(card.lines(for: reading()), ["蚂蚁  78%  82.78V  压差 6mV"])
    }

    func testLegacySixFieldPreferencesRemainUnchanged() {
        let legacy = ANTBMSCardConfiguration(savedFields: ["charge", "voltage", "temperature",
                                                           "current", "power", "cellDelta"])
        XCTAssertEqual(legacy.fields, [.charge, .voltage, .temperature, .current, .power, .cellDelta])
    }

    func testCapacityFieldShowsRemainingOverTotalAndNeverFakesMissingValues() {
        XCTAssertEqual(ANTBMSCardConfiguration.Field.capacitySummary.text(reading()), "131.92/170.0Ah")
        var missing = reading()
        missing.available.remove("remaining")
        XCTAssertEqual(ANTBMSCardConfiguration.Field.capacitySummary.text(missing), "--/--Ah")
    }

    func testSavedFieldsNormalizeDuplicatesAndUnknownValues() {
        let card = ANTBMSCardConfiguration(savedFields: ["cellDelta", "unknown", "voltage", "cellDelta"], sizeRawValue: 99)
        XCTAssertEqual(card.fields, [.cellDelta, .voltage])
        XCTAssertEqual(card.size, .medium)
        XCTAssertEqual(ANTBMSCardConfiguration(savedFields: []).fields, ANTBMSCardConfiguration().fields)
        XCTAssertEqual(ANTBMSCardConfiguration(savedFields: ["unknown"]).fields, ANTBMSCardConfiguration().fields)
    }

    func testLastMetricCannotBeHiddenAndSelectionCanBeSavedAndRestored() {
        var card = ANTBMSCardConfiguration(savedFields: ["cellDelta"], sizeRawValue: 2)
        XCTAssertFalse(card.set(.cellDelta, visible: false))
        XCTAssertTrue(card.set(.voltage, visible: true))
        XCTAssertTrue(card.set(.cellDelta, visible: false))
        let restored = ANTBMSCardConfiguration(savedFields: card.fields.map(\.rawValue), sizeRawValue: card.size.rawValue)
        XCTAssertEqual(restored, card)
        XCTAssertEqual(restored.fields, [.voltage])
    }

    func testMissingSensorsAreUnknownAndAlarmSurvivesFieldSelection() {
        let card = ANTBMSCardConfiguration(savedFields: ["temperature", "cellDelta"])
        XCTAssertEqual(card.lines(for: reading(cells: [nil, nil], temperatures: [], protection: 1)),
            ["蚂蚁  --°C  压差 --mV · 告警"])
    }

    func testCustomOrderIsRenderedAndSurvivesTogglingAndRestoring() {
        var card = ANTBMSCardConfiguration(savedFields: ["cellDelta", "voltage", "charge"])
        XCTAssertEqual(card.lines(for: reading()), ["蚂蚁  压差 6mV  82.78V  78%"])
        card.move(.charge, to: 0)
        XCTAssertEqual(card.fields, [.charge, .cellDelta, .voltage])
        card.set(.current, visible: true)
        XCTAssertEqual(card.fields, [.charge, .cellDelta, .voltage, .current])
        card.set(.voltage, visible: false)
        XCTAssertEqual(card.fields, [.charge, .cellDelta, .current])
        let restored = ANTBMSCardConfiguration(savedFields: card.fields.map(\.rawValue),
            sizeRawValue: card.size.rawValue, positionRawValue: card.position.rawValue,
            backgroundRawValue: card.background.rawValue)
        XCTAssertEqual(restored, card)
        let previous = card
        card.move(.temperature, to: 0)
        card.move(.charge, to: -1)
        card.move(.charge, to: 99)
        XCTAssertEqual(card, previous)
    }

    func testExistingPositionsAndBackgroundSurviveUpgrade() {
        XCTAssertEqual(ANTBMSCardConfiguration(positionRawValue: 0).position, .topRight)
        XCTAssertEqual(ANTBMSCardConfiguration(positionRawValue: 1).position, .bottomRight)
        let card = ANTBMSCardConfiguration(positionRawValue: 2, backgroundRawValue: 0)
        XCTAssertEqual(card.position, .topLeft)
        XCTAssertTrue(card.position.isAtTop)
        XCTAssertFalse(card.position.isAtRight)
        XCTAssertEqual(card.background.opacity, 0.45)
        let fallback = ANTBMSCardConfiguration(positionRawValue: 99, backgroundRawValue: 99)
        XCTAssertEqual(fallback.position, .topRight)
        XCTAssertEqual(fallback.background.opacity, 0.86)
        XCTAssertFalse(ANTBMSCardConfiguration.Position.bottomLeft.isAtTop)
        XCTAssertFalse(ANTBMSCardConfiguration.Position.bottomLeft.isAtRight)
    }

    func testNewPreferencesPreserveLegacyDefaultsAndInvalidValues() {
        let legacy = ANTBMSCardConfiguration()
        XCTAssertEqual(legacy.style, .classic); XCTAssertEqual(legacy.lossDisplay, .legacy)
        XCTAssertNil(legacy.customAnchor)
        let invalid = ANTBMSCardConfiguration(styleRawValue: 99, lossDisplayRawValue: 99, anchorX: .nan, anchorY: 0.5)
        XCTAssertEqual(invalid, legacy)
        XCTAssertNil(ANTBMSCardConfiguration(anchorX: 0.4).customAnchor)
    }
    func testScenesAreExplicitStableAndKeepPlacementAndAppearance() {
        for scene in ANTBMSCardConfiguration.Scene.allCases {
            var card = ANTBMSCardConfiguration(sizeRawValue: 2, positionRawValue: 3, backgroundRawValue: 0,
                lossDisplayRawValue: 1, anchorX: 0.2, anchorY: 0.6)
            card.apply(scene)
            XCTAssertEqual(card.fields, scene.fields); XCTAssertEqual(card.fields.first, .charge)
            XCTAssertEqual(card.style, .prominent); XCTAssertEqual(card.mode, .custom)
            XCTAssertEqual(card.size, .large); XCTAssertEqual(card.background, .light); XCTAssertEqual(card.lossDisplay, .hidden)
            XCTAssertEqual(card.customAnchor, .init(x: 0.2, y: 0.6))
            let before = card
            _ = card.lines(for: reading()); _ = card.lines(for: reading(cells: [], temperatures: []))
            XCTAssertEqual(card, before)
        }
    }
    func testCustomPositionClampsAndCornerSelectionResetsIt() {
        var card = ANTBMSCardConfiguration(anchorX: -9, anchorY: 10)
        XCTAssertEqual(card.anchor, .init(x: 0, y: 1))
        card.snap(to: .topRight)
        XCTAssertNil(card.customAnchor); XCTAssertEqual(card.anchor, .init(x: 1, y: 0))
        XCTAssertEqual(ANTBMSCardConfiguration.Anchor(x: .infinity, y: .nan), .init(x: 0.5, y: 0.5))
    }
    func testPlacementStaysInsideEveryCanvasWithTallCardsAndPortraitOutput() {
        for size in ANTBMSCardConfiguration.Size.allCases {
            for position in ANTBMSCardConfiguration.Position.allCases {
                var card = ANTBMSCardConfiguration(sizeRawValue: size.rawValue, positionRawValue: position.rawValue)
                for dimensions in [(480,272),(848,480),(1024,600),(800,480),(1600,770),(1024,484),(2048,968),(480,800),(20,12)] {
                    let bounds = CGRect(x: 13, y: 17, width: dimensions.0, height: dimensions.1)
                    for height in [64,72,122,176,252,1800] {
                        let image = CGSize(width: 640, height: height)
                        let rect = card.overlayFrame(in: bounds, imageSize: image)
                        XCTAssertTrue(bounds.contains(rect), "\(bounds) \(rect)")
                        XCTAssertEqual(rect.width / rect.height, image.width / image.height, accuracy: 0.0001)
                    }
                    card.customAnchor = .init(x: 0.3, y: 0.7)
                    let rect = card.overlayFrame(in: bounds, imageSize: CGSize(width: 640, height: 252))
                    XCTAssertTrue(bounds.contains(rect))
                    card.customAnchor = nil
                }
            }
        }
    }
    func testNormalizedTravelRemainsStableAcrossResolutions() {
        let card = ANTBMSCardConfiguration(anchorX: 0.3, anchorY: 0.7)
        for dimensions in [(480,272),(848,480),(1024,600),(2048,968)] {
            let bounds = CGRect(x: 0, y: 0, width: dimensions.0, height: dimensions.1)
            let frame = card.overlayFrame(in: bounds, imageSize: CGSize(width: 640, height: 186))
            let margin = max(6, bounds.width * 0.007)
            XCTAssertEqual((frame.minX - margin) / (bounds.width - margin * 2 - frame.width), 0.3, accuracy: 0.0001)
            XCTAssertEqual((frame.minY - margin) / (bounds.height - margin * 2 - frame.height), 0.7, accuracy: 0.0001)
        }
        XCTAssertEqual(card.overlayFrame(in: .zero, imageSize: CGSize(width: 640, height: 176)), .zero)
    }
    func testProminentFieldsCanBeReorderedWithoutLosingPlacement() {
        var card = ANTBMSCardConfiguration(anchorX: 0.2, anchorY: 0.4)
        card.apply(.monitoring); card.move(.cellDelta, to: 0)
        XCTAssertEqual(card.fields.first, .cellDelta)
        XCTAssertEqual(card.style, .prominent); XCTAssertEqual(card.anchor, .init(x: 0.2, y: 0.4))
        let restored = ANTBMSCardConfiguration(savedFields: card.fields.map(\.rawValue), sizeRawValue: card.size.rawValue,
            positionRawValue: card.position.rawValue, backgroundRawValue: card.background.rawValue, modeRawValue: card.mode.rawValue,
            styleRawValue: card.style.rawValue, lossDisplayRawValue: card.lossDisplay.rawValue, anchorX: card.anchor.x, anchorY: card.anchor.y)
        XCTAssertEqual(restored, card)
    }

    func testCapacityFieldsPreserveRealZeroAndExplicitMissingAvailability() {
        var value = reading()
        XCTAssertEqual(ANTBMSCardConfiguration.Field.capacity.text(value), "170.00Ah")
        XCTAssertEqual(ANTBMSCardConfiguration.Field.remaining.text(value), "131.92Ah")
        var zero = ANTBMSReading(voltage: 0, current: 0, power: 0, stateOfCharge: 0, stateOfHealth: nil, stateCode: 1,
            capacityAh: 0, remainingAh: 0, cells: [], temperatures: [], mosTemperature: nil, protectionBits: 0, warningBits: 0)
        XCTAssertEqual(ANTBMSCardConfiguration.Field.remaining.text(zero), "0.00Ah")
        zero.available = []; value.available.remove("capacity"); value.available.remove("remaining")
        XCTAssertEqual(ANTBMSCardConfiguration.Field.remaining.text(zero), "--Ah")
        XCTAssertEqual(ANTBMSCardConfiguration.Field.capacity.text(value), "--Ah")
        XCTAssertEqual(ANTBMSCardConfiguration.Field.remaining.text(value), "--Ah")
        XCTAssertTrue(ANTBMSCardConfiguration.Scene.charging.fields.contains(.capacity))
        XCTAssertTrue(ANTBMSCardConfiguration.Scene.charging.fields.contains(.remaining))
    }

    func testInstrumentStripIsAppendedWithoutChangingLegacyStyleValues() {
        let styles = ANTBMSCardConfiguration.Style.allCases
        XCTAssertEqual(styles.map(\.rawValue), [0, 1, 2, 3])
        XCTAssertEqual(styles.map(\.title), ["经典两行", "大字卡片", "竖版卡片", "仪表简条"])
        XCTAssertEqual(ANTBMSCardConfiguration(styleRawValue: 0).style, .classic)
        XCTAssertEqual(ANTBMSCardConfiguration(styleRawValue: 1).style, .prominent)
        XCTAssertEqual(ANTBMSCardConfiguration(styleRawValue: 2).style, .vertical)
        XCTAssertEqual(ANTBMSCardConfiguration(styleRawValue: 3).style, .instrumentStrip)
        XCTAssertEqual(ANTBMSCardConfiguration(styleRawValue: 4).style, .classic)
        XCTAssertEqual(ANTBMSCardConfiguration(styleRawValue: 99).style, .classic)
        XCTAssertEqual(ANTBMSCardConfiguration(styleRawValue: -1).style, .classic)
    }

    func testInstrumentStripShowsFirstThreeFieldsInOrderWithoutDeviceName() {
        var card = ANTBMSCardConfiguration(savedFields: ["power", "voltage", "charge", "temperature", "current"])
        card.style = .instrumentStrip
        XCTAssertEqual(card.fields, [.power, .voltage, .charge, .temperature, .current])
        XCTAssertEqual(card.lines(for: reading()), ["-1018W  82.78V  78%"])
        XCTAssertFalse(card.lines(for: reading()).joined().contains(reading().family.shortName))
        card.apply(.riding)
        card.style = .instrumentStrip
        XCTAssertEqual(card.lines(for: reading()), ["78%  82.78V  -1018W"])
    }

    func testInstrumentStripKeepsAlarmAndUnknownValues() {
        var card = ANTBMSCardConfiguration(savedFields: ["temperature", "cellDelta"])
        card.style = .instrumentStrip
        let missing = reading(cells: [nil, nil], temperatures: [], protection: 1)
        XCTAssertEqual(card.lines(for: missing), ["--°C  压差 --mV · 告警"])
        XCTAssertEqual(card.lines(for: missing).count, 1)
        let healthy = reading(cells: [nil, nil], temperatures: [])
        XCTAssertEqual(card.lines(for: healthy), ["--°C  压差 --mV"])
        var unavailable = reading()
        unavailable.available.remove("charge")
        unavailable.available.remove("voltage")
        unavailable.available.remove("power")
        card = ANTBMSCardConfiguration(savedFields: ["charge", "voltage", "power"])
        card.style = .instrumentStrip
        XCTAssertEqual(card.lines(for: unavailable), ["--%  --V  --W"])
    }

    func testInstrumentStripLayoutShrinksThenDropsItemsWhenOverwide() {
        var card = ANTBMSCardConfiguration(savedFields: ["charge", "voltage", "power"])
        card.style = .instrumentStrip
        let value = reading()
        let measure: (String, CGFloat) -> CGFloat = { text, size in CGFloat(text.count) * size }
        let full = card.instrumentStripLayout(for: value, availableWidth: 1000, fontSize: 20,
                                             minimumFontSize: 10, measure: measure)
        XCTAssertEqual(full.text, "78%  82.78V  -1018W")
        XCTAssertEqual(full.itemCount, 3)
        XCTAssertEqual(full.fontSize, 20)
        let shrunk = card.instrumentStripLayout(for: value, availableWidth: 300, fontSize: 20,
                                               minimumFontSize: 10, measure: measure)
        XCTAssertEqual(shrunk.itemCount, 3)
        XCTAssertLessThan(shrunk.fontSize, 20)
        XCTAssertGreaterThanOrEqual(shrunk.fontSize, 10)
        XCTAssertLessThanOrEqual(measure(shrunk.text, shrunk.fontSize), 300)
        let reduced = card.instrumentStripLayout(for: value, availableWidth: 100, fontSize: 20,
                                                minimumFontSize: 10, measure: measure)
        XCTAssertEqual(reduced.itemCount, 1)
        XCTAssertEqual(reduced.text, "78%")
        XCTAssertEqual(reduced.fontSize, 20)
    }

    func testInstrumentStripLayoutRetainsAlarmAndHandlesInvalidRanges() {
        var card = ANTBMSCardConfiguration(savedFields: ["charge", "voltage", "power"])
        card.style = .instrumentStrip
        let alarm = reading(protection: 1)
        let measure: (String, CGFloat) -> CGFloat = { text, size in CGFloat(text.count) * size }
        let narrowAlarm = card.instrumentStripLayout(for: alarm, availableWidth: 80, fontSize: 20,
                                                   minimumFontSize: 10, measure: measure)
        XCTAssertEqual(narrowAlarm.itemCount, 1)
        XCTAssertTrue(narrowAlarm.text.contains("告警"))
        XCTAssertLessThanOrEqual(measure(narrowAlarm.text, narrowAlarm.fontSize), 80)
        let zeroWidth = card.instrumentStripLayout(for: alarm, availableWidth: 0, fontSize: 20,
                                                   minimumFontSize: 10, measure: measure)
        XCTAssertEqual(zeroWidth.itemCount, 1)
        XCTAssertTrue(zeroWidth.text.contains("告警"))
        XCTAssertGreaterThanOrEqual(zeroWidth.fontSize, 1)
        XCTAssertTrue(zeroWidth.fontSize.isFinite)
        let invalid = card.instrumentStripLayout(for: alarm, availableWidth: .nan, fontSize: -3,
                                                 minimumFontSize: .nan, measure: measure)
        XCTAssertEqual(invalid.itemCount, 1)
        XCTAssertTrue(invalid.text.contains("告警"))
        XCTAssertTrue(invalid.fontSize.isFinite)
        XCTAssertGreaterThanOrEqual(invalid.fontSize, 1)
        let emptyFields = ANTBMSCardConfiguration(savedFields: ["charge", "voltage", "temperature", "current",
                                                                 "power", "cellDelta"])
        var emptyStrip = emptyFields
        emptyStrip.style = .instrumentStrip
        XCTAssertEqual(emptyStrip.instrumentStripTokens(for: reading()).count, 3)
        XCTAssertEqual(ANTBMSCardConfiguration.instrumentStripFieldLimit, 3)
    }

    func testSwitchingToInstrumentStripAndBackPreservesFieldsAndPreferences() {
        let original = ANTBMSCardConfiguration(savedFields: ["cellDelta", "voltage"], sizeRawValue: 2,
            positionRawValue: 3, backgroundRawValue: 0, modeRawValue: 1, styleRawValue: 1,
            lossDisplayRawValue: 1, anchorX: 0.2, anchorY: 0.6)
        var card = original
        card.style = .instrumentStrip
        XCTAssertEqual(card.fields, original.fields)
        XCTAssertEqual(card.size, original.size)
        XCTAssertEqual(card.position, original.position)
        XCTAssertEqual(card.background, original.background)
        XCTAssertEqual(card.mode, original.mode)
        XCTAssertEqual(card.lossDisplay, original.lossDisplay)
        XCTAssertEqual(card.customAnchor, original.customAnchor)
        let saved = ANTBMSCardConfiguration(savedFields: card.fields.map(\.rawValue),
            sizeRawValue: card.size.rawValue, positionRawValue: card.position.rawValue,
            backgroundRawValue: card.background.rawValue, modeRawValue: card.mode.rawValue,
            styleRawValue: card.style.rawValue, lossDisplayRawValue: card.lossDisplay.rawValue,
            anchorX: card.customAnchor?.x, anchorY: card.customAnchor?.y)
        XCTAssertEqual(saved, card)
        card.style = .classic
        XCTAssertEqual(card.fields, original.fields)
        XCTAssertEqual(card.background, original.background)
        XCTAssertEqual(card.size, original.size)
        XCTAssertEqual(card.position, original.position)
        XCTAssertEqual(card.lossDisplay, original.lossDisplay)
        XCTAssertEqual(card.customAnchor, original.customAnchor)
        let restored = ANTBMSCardConfiguration(savedFields: card.fields.map(\.rawValue),
            sizeRawValue: card.size.rawValue, positionRawValue: card.position.rawValue,
            backgroundRawValue: card.background.rawValue, modeRawValue: card.mode.rawValue,
            styleRawValue: card.style.rawValue, lossDisplayRawValue: card.lossDisplay.rawValue,
            anchorX: card.customAnchor?.x, anchorY: card.customAnchor?.y)
        XCTAssertEqual(restored.style, .classic)
        XCTAssertEqual(restored.fields, original.fields)
    }

    func testEveryStyleRendersAndNonStripStylesKeepFamilyAndLines() {
        let value = reading()
        let expectedClassic = ["蚂蚁  78%  82.78V  14°C", "-12.3A  -1018W  压差 6mV"]
        for style in ANTBMSCardConfiguration.Style.allCases {
            var card = ANTBMSCardConfiguration()
            card.style = style
            XCTAssertFalse(card.lines(for: value).isEmpty)
            if style != .instrumentStrip {
                XCTAssertEqual(card.lines(for: value), expectedClassic)
                XCTAssertEqual(card.lines(for: value).joined(), expectedClassic.joined())
            }
        }
    }

}
