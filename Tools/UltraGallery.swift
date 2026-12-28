import Foundation
import UIKit
import CoreGraphics

/// Simulator-only Ultra gallery renderer.
/// Appended to App/AppDelegate.swift inside the workflow's temporary runner
/// checkout. Every gauge pixel comes from UltraThemePreviewRenderer.snapshot;
/// this file only composes the three PNGs over a schematic map drawn in the
/// transparent center window. Nothing here is part of the shipped target.
enum UltraGallery {
    private struct PreviewSpec {
        let layoutName: String
        let paletteID: String
        let fileName: String
    }

    private enum GalleryError: Error, CustomStringConvertible {
        case message(String)

        var description: String {
            switch self {
            case .message(let text): return text
            }
        }
    }

    private static let specs = [
        PreviewSpec(layoutName: "Cobranded", paletteID: "custom", fileName: "ultra-classic.png"),
        PreviewSpec(layoutName: "DigiRing", paletteID: "green", fileName: "ultra-ring.png"),
        PreviewSpec(layoutName: "Modular", paletteID: "blue", fileName: "ultra-modular.png")
    ]

    private static let canvasSize = CGSize(width: 1920, height: 720)

    @MainActor
    static func run() async {
        let fileManager = FileManager.default
        guard let documents = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first else {
            log("Documents directory unavailable")
            return
        }
        let statusURL = documents.appendingPathComponent("ultra-gallery-status.txt")
        let inputURL = documents.appendingPathComponent("ultra-gallery.zip")
        try? fileManager.removeItem(at: statusURL)

        do {
            guard fileManager.fileExists(atPath: inputURL.path) else {
                throw GalleryError.message("missing \(inputURL.lastPathComponent) in Documents")
            }
            let theme = try UltraTheme.read(inputURL)
            let archiveVersion = UltraTheme.assets.first(where: { $0.sha256 == theme.archiveID }).map { String($0.version) } ?? "unknown"
            log("archive=\(theme.archiveID ?? "nil") version=\(archiveVersion) layouts=\(theme.layouts.count)")

            var lines: [String] = []
            for spec in specs {
                guard let layout = theme.layouts.first(where: { $0.name == spec.layoutName }) else {
                    let names = theme.layouts.map(\.name).joined(separator: ", ")
                    throw GalleryError.message("layout \(spec.layoutName) not found; available: \(names)")
                }
                guard let palette = layout.palettes.first(where: { $0.id.caseInsensitiveCompare(spec.paletteID) == .orderedSame }) else {
                    let ids = layout.palettes.map(\.id).joined(separator: ", ")
                    throw GalleryError.message("palette \(spec.paletteID) not found for \(spec.layoutName); available: \(ids)")
                }

                let selection = UltraSelection(layout: layout, palette: palette, dark: true)
                let result = await UltraThemePreviewRenderer.shared.snapshot(
                    theme: theme,
                    selection: selection,
                    options: UltraDisplayOptions(),
                    speedScale: .urban
                )
                guard let result = result else {
                    throw GalleryError.message("\(spec.layoutName): snapshot returned nil")
                }
                let snapshot = result.0
                let native = result.1
                guard native else {
                    throw GalleryError.message("\(spec.layoutName): snapshot is not native (result.1 == false)")
                }
                guard snapshot.width == 1920, snapshot.height == 720 else {
                    throw GalleryError.message("\(spec.layoutName): snapshot \(snapshot.width)x\(snapshot.height), expected 1920x720")
                }

                let image = compose(snapshot: snapshot, mapRect: layout.mapRect,
                                    cornerRadius: layout.mapCornerRadius)
                guard let rendered = image.cgImage, rendered.width == 1920, rendered.height == 720 else {
                    throw GalleryError.message("\(spec.layoutName): composed image is not 1920x720")
                }
                let visible = visibleMapFraction(of: rendered, in: layout.mapRect)
                guard visible >= 0.35 else {
                    throw GalleryError.message("\(spec.layoutName): map window not visible (light fraction \(String(format: "%.2f", visible)))")
                }
                guard let png = image.pngData() else {
                    throw GalleryError.message("\(spec.layoutName): PNG encoding failed")
                }
                let outputURL = documents.appendingPathComponent(spec.fileName)
                try png.write(to: outputURL, options: .atomic)
                log("\(spec.layoutName) palette=\(palette.id) layoutID=\(layout.id) native=\(native) mapRect=\(NSStringFromCGRect(layout.mapRect)) mapVisible=\(String(format: "%.2f", visible)) file=\(spec.fileName) bytes=\(png.count)")
                lines.append("\(spec.fileName) layout=\(layout.name) palette=\(palette.id) layoutID=\(layout.id) native=\(native)")
            }

            let status = "ok\n" + lines.joined(separator: "\n") + "\n"
            try status.write(to: statusURL, atomically: true, encoding: .utf8)
            log("wrote \(specs.count) previews")
        } catch {
            let message = "failed: \(error)"
            log(message)
            try? (message + "\n").write(to: statusURL, atomically: true, encoding: .utf8)
        }
    }

    private static func log(_ message: String) {
        NSLog("UltraGallery: %@", message)
    }

    @MainActor
    private static func compose(snapshot: CGImage, mapRect: CGRect, cornerRadius: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: canvasSize, format: format)
        return renderer.image { rendererContext in
            let context = rendererContext.cgContext
            context.setFillColor(UIColor.black.cgColor)
            context.fill(CGRect(origin: .zero, size: canvasSize))

            let window = mapRect.intersection(CGRect(origin: .zero, size: canvasSize))
            if !window.isNull, !window.isEmpty, window.width > 1, window.height > 1 {
                context.saveGState()
                let clip = UIBezierPath(roundedRect: window, cornerRadius: cornerRadius)
                context.addPath(clip.cgPath)
                context.clip()
                drawSchematicMap(in: context, rect: window)
                context.restoreGState()
            }

            UIImage(cgImage: snapshot).draw(in: CGRect(origin: .zero, size: canvasSize))
        }
    }

    private static func visibleMapFraction(of image: CGImage, in rect: CGRect) -> Double {
        let width = image.width
        let height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: 1, y: -1)
            context.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
            return true
        }
        guard drawn else { return 0 }

        let minX = max(0, Int(rect.minX.rounded(.up)) + 12)
        let maxX = min(width - 1, Int(rect.maxX.rounded(.down)) - 12)
        let minY = max(0, Int(rect.minY.rounded(.up)) + 12)
        let maxY = min(height - 1, Int(rect.maxY.rounded(.down)) - 12)
        guard minX < maxX, minY < maxY else { return 0 }

        var bright = 0
        var total = 0
        var y = minY
        while y <= maxY {
            var x = minX
            while x <= maxX {
                let offset = (y * width + x) * 4
                let sum = Int(pixels[offset]) + Int(pixels[offset + 1]) + Int(pixels[offset + 2])
                if sum >= 240 { bright += 1 }
                total += 1
                x += 4
            }
            y += 4
        }
        return total > 0 ? Double(bright) / Double(total) : 0
    }

    /// Stand-in navigation surface for the transparent center window only.
    /// Logical drawing space is 600 x 480 with the origin at the window's
    /// top-left; no text, logos, or real-world locations are rendered.
    private static func drawSchematicMap(in context: CGContext, rect: CGRect) {
        let sx = rect.width / 600.0
        let sy = rect.height / 480.0
        let unit = min(sx, sy)

        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * sx, y: rect.minY + y * sy)
        }
        func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> UIColor {
            UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255.0,
                    green: CGFloat((hex >> 8) & 0xFF) / 255.0,
                    blue: CGFloat(hex & 0xFF) / 255.0,
                    alpha: alpha)
        }
        func linePath(_ points: [(CGFloat, CGFloat)]) -> UIBezierPath {
            let path = UIBezierPath()
            for (index, item) in points.enumerated() {
                let p = point(item.0, item.1)
                if index == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
            return path
        }
        func fill(_ path: UIBezierPath, _ fillColor: UIColor, stroke strokeColor: UIColor? = nil, width: CGFloat = 1) {
            context.setFillColor(fillColor.cgColor)
            context.addPath(path.cgPath)
            context.fillPath()
            if let strokeColor = strokeColor {
                context.setStrokeColor(strokeColor.cgColor)
                context.setLineWidth(width)
                context.setLineJoin(.round)
                context.addPath(path.cgPath)
                context.strokePath()
            }
        }
        func stroke(_ path: UIBezierPath, _ strokeColor: UIColor, width: CGFloat, cap: CGLineCap = .round) {
            context.setStrokeColor(strokeColor.cgColor)
            context.setLineWidth(width)
            context.setLineCap(cap)
            context.setLineJoin(.round)
            context.addPath(path.cgPath)
            context.strokePath()
        }
        func roundedFrame(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
            let origin = point(x, y)
            return CGRect(x: origin.x, y: origin.y, width: w * sx, height: h * sy)
        }
        func block(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ hex: UInt32, courtyard: Bool = false) {
            let frame = roundedFrame(x, y, w, h)
            fill(UIBezierPath(roundedRect: frame, cornerRadius: 5 * unit), color(hex),
                 stroke: UIColor(white: 0.15, alpha: 0.07), width: 1)
            if courtyard {
                let insetX = w * 0.29
                let insetY = h * 0.29
                let inner = roundedFrame(x + insetX, y + insetY, w - insetX * 2, h - insetY * 2)
                fill(UIBezierPath(roundedRect: inner, cornerRadius: 3 * unit), color(0xF4F2EC))
            }
        }
        func park(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
            let frame = roundedFrame(x, y, w, h)
            fill(UIBezierPath(roundedRect: frame, cornerRadius: 7 * unit), color(0xCFEDDA),
                 stroke: color(0xB7DFC5), width: 1.2 * unit)
        }
        func tree(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) {
            let center = point(x, y)
            let r = radius * unit
            fill(UIBezierPath(ovalIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)),
                 color(0xA6D8B8))
            let inner = r * 0.62
            fill(UIBezierPath(ovalIn: CGRect(x: center.x - inner - 0.4 * unit, y: center.y - inner - 0.4 * unit,
                                             width: inner * 2, height: inner * 2)), color(0xC4E7D2))
        }

        // Land base.
        fill(UIBezierPath(rect: rect), color(0xF1EFE8))

        // City blocks, varied tones per parcel.
        block(6, 98, 42, 34, 0xEAE5D9)
        block(64, 96, 40, 36, 0xE0E6E9)
        block(124, 95, 40, 37, 0xEFE8DB)
        block(170, 95, 42, 37, 0xE5E9DE)
        block(230, 95, 42, 37, 0xE0E6E9)
        block(277, 95, 45, 37, 0xEAE5D9, courtyard: true)
        block(342, 96, 47, 36, 0xEAE4E8)
        block(407, 96, 49, 36, 0xE0E6E9)

        block(6, 150, 42, 32, 0xE0E6E9)
        block(64, 148, 40, 34, 0xEAE5D9)
        block(124, 147, 46, 35, 0xE5E9DE)
        block(176, 147, 36, 35, 0xEAE4E8)
        block(230, 147, 44, 34, 0xEFE8DB)
        block(279, 147, 43, 34, 0xE0E6E9, courtyard: true)
        block(342, 148, 47, 34, 0xE5E9DE)
        block(407, 146, 49, 36, 0xEAE5D9)
        block(477, 146, 62, 36, 0xE0E6E9)
        block(556, 148, 40, 34, 0xEAE4E8)

        block(124, 207, 88, 38, 0xEFE8DB)
        block(230, 207, 88, 38, 0xE0E6E9)
        block(342, 212, 47, 33, 0xEAE5D9)
        block(407, 212, 49, 33, 0xE5E9DE)
        block(477, 212, 62, 33, 0xEAE4E8, courtyard: true)
        block(556, 212, 40, 33, 0xEFE8DB)

        block(124, 262, 42, 42, 0xE0E6E9)
        block(172, 262, 40, 42, 0xEAE4E8)
        block(230, 261, 62, 31, 0xEFE8DB)
        block(342, 261, 47, 43, 0xEAE5D9)
        block(407, 260, 49, 40, 0xE0E6E9, courtyard: true)
        block(477, 261, 62, 40, 0xE5E9DE)
        block(556, 261, 40, 42, 0xEAE5D9)

        block(6, 326, 42, 64, 0xEAE4E8)
        block(64, 326, 44, 64, 0xEFE8DB)
        block(124, 326, 42, 36, 0xE5E9DE)
        block(232, 352, 42, 34, 0xEAE5D9)
        block(278, 352, 34, 34, 0xE0E6E9)
        block(342, 320, 47, 72, 0xE0E6E9)
        block(407, 320, 49, 58, 0xEAE5D9)

        block(232, 412, 34, 56, 0xEFE8DB)
        block(272, 412, 36, 56, 0xE5E9DE, courtyard: true)

        // Parkland and street trees.
        park(16, 205, 90, 97)
        let parkPath = UIBezierPath()
        parkPath.move(to: point(24, 288))
        parkPath.addCurve(to: point(48, 250), controlPoint1: point(32, 274), controlPoint2: point(38, 258))
        parkPath.addCurve(to: point(72, 266), controlPoint1: point(58, 244), controlPoint2: point(66, 276))
        parkPath.addCurve(to: point(98, 232), controlPoint1: point(78, 256), controlPoint2: point(86, 244))
        stroke(parkPath, color(0xE8F6EC), width: 3.2 * unit)
        tree(30, 220, 3.6)
        tree(54, 216, 3.0)
        tree(82, 224, 4.2)
        tree(42, 236, 3.2)
        tree(24, 256, 2.6)
        tree(36, 278, 3.0)
        tree(72, 286, 3.6)
        tree(92, 278, 3.2)

        park(477, 96, 62, 36)
        tree(488, 108, 3.0)
        tree(506, 118, 3.4)
        tree(522, 106, 3.0)
        tree(530, 120, 2.6)
        park(557, 96, 40, 36)
        tree(566, 110, 3.0)
        tree(582, 118, 3.2)
        tree(566, 122, 2.4)

        let plaza = UIBezierPath()
        plaza.move(to: point(174, 326))
        plaza.addLine(to: point(212, 326))
        plaza.addLine(to: point(212, 336))
        plaza.addLine(to: point(180, 354))
        plaza.addLine(to: point(174, 356))
        plaza.close()
        fill(plaza, color(0xCFEDDA), stroke: color(0xB7DFC5), width: 1.2 * unit)
        tree(190, 336, 2.5)
        tree(200, 332, 2.0)

        let pocket = UIBezierPath()
        pocket.move(to: point(130, 412))
        pocket.addLine(to: point(198, 418))
        pocket.addLine(to: point(208, 480))
        pocket.addLine(to: point(126, 480))
        pocket.close()
        fill(pocket, color(0xCFEDDA), stroke: color(0xB7DFC5), width: 1.2 * unit)
        tree(148, 436, 3.2)
        tree(172, 430, 2.8)
        tree(160, 456, 3.6)
        tree(186, 450, 3.0)
        tree(142, 466, 2.6)
        tree(192, 470, 3.0)

        // Waterfront greenway, water, and subtle wave marks.
        let greenway = UIBezierPath()
        greenway.move(to: point(612, 306))
        greenway.addCurve(to: point(494, 358), controlPoint1: point(566, 316), controlPoint2: point(528, 338))
        greenway.addCurve(to: point(402, 395), controlPoint1: point(462, 377), controlPoint2: point(432, 386))
        greenway.addCurve(to: point(304, 482), controlPoint1: point(366, 410), controlPoint2: point(338, 434))
        greenway.addLine(to: point(612, 482))
        greenway.close()
        fill(greenway, color(0xD4EFDC))
        tree(556, 332, 3.0)
        tree(516, 354, 3.0)
        tree(476, 376, 2.8)
        tree(438, 393, 2.6)
        tree(388, 416, 2.4)

        let water = UIBezierPath()
        water.move(to: point(612, 326))
        water.addCurve(to: point(498, 376), controlPoint1: point(568, 334), controlPoint2: point(532, 356))
        water.addCurve(to: point(410, 412), controlPoint1: point(466, 394), controlPoint2: point(438, 402))
        water.addCurve(to: point(332, 482), controlPoint1: point(378, 426), controlPoint2: point(352, 448))
        water.addLine(to: point(612, 482))
        water.close()
        stroke(water, color(0xD9EDF9), width: 5.5 * unit)
        fill(water, color(0xB6DBF1))
        let waves = UIBezierPath()
        waves.move(to: point(540, 386))
        waves.addQuadCurve(to: point(566, 384), controlPoint: point(553, 377))
        waves.move(to: point(506, 414))
        waves.addQuadCurve(to: point(534, 412), controlPoint: point(520, 405))
        waves.move(to: point(556, 434))
        waves.addQuadCurve(to: point(584, 432), controlPoint: point(570, 425))
        waves.move(to: point(420, 454))
        waves.addQuadCurve(to: point(446, 452), controlPoint: point(433, 445))
        stroke(waves, UIColor(white: 1, alpha: 0.42), width: 2 * unit)

        // Street network: local lanes first, then collectors, then arterials.
        let localRoads: [[(CGFloat, CGFloat)]] = [
            [(220, 87), (224, 196), (220, 313), (220, 402)],
            [(56, -8), (60, 90), (56, 190)],
            [(-8, 142), (140, 137), (333, 143)],
            [(122, 256), (150, 258), (329, 251)],
            [(398, -8), (402, 88), (397, 198), (400, 312), (402, 384)],
            [(330, 143), (466, 136), (608, 144)],
            [(327, 251), (464, 256), (608, 250)],
            [(550, 86), (546, 168), (552, 260), (548, 330)],
            [(222, 400), (330, 400)]
        ]
        let secondaryRoads: [[(CGFloat, CGFloat)]] = [
            [(116, -12), (112, 150), (118, 300), (112, 494)],
            [(464, -12), (470, 120), (464, 270), (470, 370), (462, 494)],
            [(-12, 92), (150, 84), (340, 88), (500, 82), (612, 92)],
            [(-12, 312), (160, 318), (330, 312), (500, 308), (612, 314)]
        ]
        let mainRoads: [[(CGFloat, CGFloat)]] = [
            [(-12, 196), (140, 190), (300, 196), (450, 204), (612, 198)],
            [(336, -12), (332, 140), (329, 200), (326, 300), (318, 492)],
            [(-12, 467), (130, 396), (300, 300), (326.5, 287.5)]
        ]
        func drawRoads(_ roads: [[(CGFloat, CGFloat)]], width: CGFloat, casingExtra: CGFloat,
                       casing: UIColor, surface: UIColor) {
            for road in roads {
                stroke(linePath(road), casing, width: width + casingExtra * 2)
            }
            for road in roads {
                stroke(linePath(road), surface, width: width)
            }
        }
        drawRoads(localRoads, width: 4.2 * unit, casingExtra: 1.5 * unit,
                  casing: color(0xDDDCD4), surface: color(0xF9F8F3))
        drawRoads(secondaryRoads, width: 7.5 * unit, casingExtra: 1.8 * unit,
                  casing: color(0xD4D4CD), surface: color(0xFDFCF8))
        drawRoads(mainRoads, width: 11.5 * unit, casingExtra: 2.2 * unit,
                  casing: color(0xC9C5BA), surface: color(0xFFFDF7))

        for road in mainRoads {
            context.saveGState()
            context.setStrokeColor(color(0xE4D6AA, 0.8).cgColor)
            context.setLineWidth(1.1 * unit)
            context.setLineCap(.butt)
            context.setLineJoin(.round)
            context.setLineDash(phase: 0, lengths: [5.5 * unit, 6.5 * unit])
            context.addPath(linePath(road).cgPath)
            context.strokePath()
            context.restoreGState()
        }

        // Bright route: diagonal approach, north on the arterial, east turn.
        let route = UIBezierPath()
        route.move(to: point(46, 438))
        route.addLine(to: point(130, 396))
        route.addLine(to: point(300, 300))
        route.addLine(to: point(326.5, 287.5))
        route.addLine(to: point(328.8, 214))
        route.addQuadCurve(to: point(346, 198.4), controlPoint: point(329.6, 200.4))
        route.addLine(to: point(424, 202.7))
        stroke(route, color(0x0B4DA2), width: 10.5 * unit)
        stroke(route, color(0x1E88FF), width: 6.3 * unit)

        let start = point(46, 438)
        let startOuter = UIBezierPath(ovalIn: CGRect(x: start.x - 4.6 * unit, y: start.y - 4.6 * unit,
                                                     width: 9.2 * unit, height: 9.2 * unit))
        fill(startOuter, UIColor.white, stroke: color(0x1E88FF), width: 2.4 * unit)

        // Vehicle marker: white-backed blue arrow aligned with the route.
        let marker = point(424, 202.7)
        let heading = atan2(0.75 * sy, 14 * sx)
        context.saveGState()
        context.translateBy(x: marker.x, y: marker.y)
        context.rotate(by: heading)
        let backing = UIBezierPath(ovalIn: CGRect(x: -14.5 * unit, y: -14.5 * unit,
                                                  width: 29 * unit, height: 29 * unit))
        context.setShadow(offset: CGSize(width: 0, height: 1.5 * unit), blur: 4 * unit,
                          color: UIColor(white: 0, alpha: 0.25).cgColor)
        context.setFillColor(UIColor.white.cgColor)
        context.addPath(backing.cgPath)
        context.fillPath()
        context.setShadow(offset: .zero, blur: 0, color: UIColor.clear.cgColor)
        context.setStrokeColor(color(0xCBD9EA).cgColor)
        context.setLineWidth(1.4 * unit)
        context.addPath(backing.cgPath)
        context.strokePath()

        let arrow = UIBezierPath()
        arrow.move(to: CGPoint(x: 12.5 * unit, y: 0))
        arrow.addLine(to: CGPoint(x: -8.5 * unit, y: -8.5 * unit))
        arrow.addLine(to: CGPoint(x: -3.2 * unit, y: 0))
        arrow.addLine(to: CGPoint(x: -8.5 * unit, y: 8.5 * unit))
        arrow.close()
        context.setFillColor(color(0x1E88FF).cgColor)
        context.addPath(arrow.cgPath)
        context.fillPath()
        context.setStrokeColor(color(0x0B4DA2).cgColor)
        context.setLineWidth(1.6 * unit)
        context.setLineJoin(.round)
        context.addPath(arrow.cgPath)
        context.strokePath()
        context.restoreGState()
    }
}
