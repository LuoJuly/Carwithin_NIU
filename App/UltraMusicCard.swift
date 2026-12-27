import CoreImage
import ImageIO
import UIKit

/// Render only when the visible metadata or the layout changes, on the
/// compositor queue. The phone continues to own the underlying map stream.
struct UltraMusicCard {
    private var last: UltraTrack?
    private var cached: CIImage?
    private var cover: UIImage?
    private var lastZone = CGRect.zero

    mutating func image(for track: UltraTrack?, in zone: CGRect) -> CIImage? {
        guard let track else { self = Self(); return nil }
        if last == track, lastZone == zone { return cached }
        if last?.artwork != track.artwork { cover = track.artwork.flatMap(Self.thumbnail) }
        last = track
        lastZone = zone
        // MapsMedia shares its lower strip with the speed and range widgets.
        let box = zone.width > 1000 ? zone.intersection(CGRect(x: 660, y: 234, width: 600, height: 462)) : zone
        guard !box.isEmpty else { cached = nil; return nil }
        let height: CGFloat = box.height >= box.width ? 600 : 480
        let size = CGSize(width: 600, height: height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let artwork = cover
        let bitmap = UIGraphicsImageRenderer(size: size, format: format).image { canvas in
            let context = canvas.cgContext
            let bounds = CGRect(origin: .zero, size: size)
            // The underlying instrument map should remain visible at all four corners.
            UIBezierPath(roundedRect: bounds, cornerRadius: 36).addClip()
            let tint = UIColor(red: 0.31, green: 0.91, blue: 0.79, alpha: 1)
            let colors = [UIColor(red: 0.09, green: 0.19, blue: 0.22, alpha: 1).cgColor,
                          UIColor(red: 0.045, green: 0.085, blue: 0.115, alpha: 1).cgColor]
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                         colors: colors as CFArray, locations: nil) {
                // A short diagonal leaves a triangular strip beyond the last stop.
                context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: height),
                                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }
            let side = height - 268
            let art = CGRect(x: (600 - side) / 2, y: 26, width: side, height: side)
            context.saveGState()
            UIBezierPath(roundedRect: art, cornerRadius: 24).addClip()
            if let artwork {
                let scale = max(side / artwork.size.width, side / artwork.size.height)
                let w = artwork.size.width * scale, h = artwork.size.height * scale
                artwork.draw(in: CGRect(x: art.midX - w / 2, y: art.midY - h / 2, width: w, height: h))
            } else {
                UIColor.white.withAlphaComponent(0.06).setFill()
                context.fill(art)
                let symbol = track.status == 2 ? "pause.fill" : "music.note"
                let icon = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 100))
                if let icon {
                    icon.withTintColor(tint, renderingMode: .alwaysOriginal).draw(
                        at: CGPoint(x: art.midX - icon.size.width / 2, y: art.midY - icon.size.height / 2))
                }
            }
            context.restoreGState()

            func line(_ value: String, y: CGFloat, font: UIFont, alpha: CGFloat, alignment: NSTextAlignment = .center) {
                let style = NSMutableParagraphStyle()
                style.lineBreakMode = .byTruncatingTail
                style.alignment = alignment
                (value as NSString).draw(in: CGRect(x: 36, y: y, width: 528, height: font.lineHeight + 4),
                                         withAttributes: [.paragraphStyle: style, .font: font,
                                                          .foregroundColor: UIColor.white.withAlphaComponent(alpha)])
            }
            line(track.title, y: height - 224, font: .systemFont(ofSize: 46, weight: .bold), alpha: 1)
            let detail = [track.artist, track.album, track.player].first { !$0.isEmpty } ?? ""
            line(detail, y: height - 162, font: .systemFont(ofSize: 34, weight: .medium), alpha: 0.76)
            if let duration = track.duration, duration > 0, let position = track.position {
                let elapsed = min(position, duration)
                let bar = CGRect(x: 36, y: height - 92, width: 528, height: 9)
                UIColor.white.withAlphaComponent(0.2).setFill()
                UIBezierPath(roundedRect: bar, cornerRadius: 4.5).fill()
                var fill = bar
                fill.size.width *= CGFloat(elapsed) / CGFloat(duration)
                tint.setFill()
                UIBezierPath(roundedRect: fill, cornerRadius: 4.5).fill()
                func time(_ ms: Int) -> String { String(format: "%d:%02d", ms / 60000, ms / 1000 % 60) }
                let font = UIFont.monospacedDigitSystemFont(ofSize: 28, weight: .medium)
                line(time(elapsed), y: height - 68, font: font, alpha: 0.85, alignment: .left)
                line(time(duration), y: height - 68, font: font, alpha: 0.85, alignment: .right)
            }
        }
        guard let cg = bitmap.cgImage else { cached = nil; return nil }
        let image = CIImage(cgImage: cg)
        let scale = min(box.width / size.width, box.height / size.height)
        cached = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .transformed(by: CGAffineTransform(translationX: box.midX - size.width * scale / 2,
                                               y: box.midY - size.height * scale / 2))
        return cached
    }

    private static func thumbnail(_ data: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = info[kCGImagePropertyPixelWidth] as? Int, let h = info[kCGImagePropertyPixelHeight] as? Int,
              (1...4096).contains(w), (1...4096).contains(h) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 336]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
}
