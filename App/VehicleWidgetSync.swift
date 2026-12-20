#if os(iOS) && !targetEnvironment(macCatalyst)
import UIKit
import ImageIO
import WidgetKit

// Account calls stay in the app. Only bounded PNGs and the latest values cross the group.
@MainActor
enum VehicleWidgetSync {
    private static let ownerKey = "widget.vehicle.owner"
    private static var download: Task<Void, Never>?
    private static var attempt: UUID?

    private static func reload() {
        WidgetCenter.shared.reloadTimelines(ofKind: ProjectionPreviewStore.kind)
    }

    static func clear() {
        download?.cancel()
        download = nil
        attempt = nil
        UserDefaults.standard.removeObject(forKey: ownerKey)
        ProjectionPreviewStore.clearVehicle()
        reload()
    }

    static func refresh(links: NiuVehicleArt? = nil) {
        guard ProjectionPreviewStore.available,
              let owner = NiuKqiCredentialVault.shared.savedCloudSOCIdentity(),
              let bound = NiuKqiCloudMemorySession.current(), bound.isUsable() else { return }
        let defaults = UserDefaults.standard
        if defaults.string(forKey: ownerKey) != owner {
            clear()
            defaults.set(owner, forKey: ownerKey)
        }
        let age = ProjectionPreviewStore.battery(now: .now).map { Date().timeIntervalSince($0.date) } ?? .infinity
        if age >= 300 {
            NiuDashData.requestCloudRefresh()
        }
        guard links != nil || (download == nil && ProjectionPreviewStore.artwork() == nil) else { return }
        download?.cancel()
        let id = UUID()
        attempt = id
        download = Task {
            defer { if attempt == id { download = nil } }
            var source = links
            if source == nil, let fleet = try? await NiuKqiCloud.fetchBoundVehicles(bound.session),
               let selected = fleet.first(where: { $0.sn == bound.sn }) {
                source = selected.art
                if selected.art.day.isEmpty {
                    source = await NiuKqiCloud.fetchFeatures(bound.session, vehicle: selected).art
                }
            }
            guard let source, !Task.isCancelled else { return }
            let day = await firstImage(source.day)
            let night = await firstImage(source.night)
            guard let image = day ?? night, !Task.isCancelled, attempt == id,
                  bound.generation == NiuKqiCloudMemorySession.current()?.generation,
                  owner == NiuKqiCredentialVault.shared.savedCloudSOCIdentity() else { return }
            if ProjectionPreviewStore.saveArtwork(.init(day: image, night: day == nil ? nil : night)) { reload() }
        }
    }

    static func updateBattery(_ info: NiuKqiCloudBatteryInfo, generation: UInt64) {
        guard ProjectionPreviewStore.available,
              let current = NiuKqiCloudMemorySession.current(), current.generation == generation,
              let owner = NiuKqiCredentialVault.shared.savedCloudSOCIdentity(),
              owner == UserDefaults.standard.string(forKey: ownerKey) else { return }
        let now = Date()
        let value = ProjectionPreviewStore.Battery(date: now, percent: info.socPercent.map { Int($0.rounded()) },
                                                  rangeKm: info.estimatedMileageKm.map { Int($0.rounded()) })
        if let last = ProjectionPreviewStore.battery(now: now), now.timeIntervalSince(last.date) < 60,
           value.percent == last.percent, value.rangeKm == last.rangeKm { return }
        if ProjectionPreviewStore.saveBattery(value) { reload() }
    }

    nonisolated private static func firstImage(_ urls: [URL]) async -> Data? {
        for url in urls {
            guard !Task.isCancelled else { return nil }
            guard let data = try? await NiuKqiCloud.downloadArtwork(url),
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 800
                  ] as CFDictionary), let cropped = trim(image),
                  let png = UIImage(cgImage: cropped).pngData() else { continue }
            return png
        }
        return nil
    }

    // NIU side views often occupy only the bottom half of a square transparent canvas.
    nonisolated private static func trim(_ image: CGImage) -> CGImage? {
        let w = image.width, h = image.height
        guard w > 0, h > 0, w <= 800, h <= 800,
              let mask = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                   space: CGColorSpaceCreateDeviceRGB(),
                                   bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue),
              let pixels = mask.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        defer { withExtendedLifetime(mask) {} }
        mask.setBlendMode(.copy)
        mask.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        var left = w, right = -1, top = h, bottom = -1
        for y in 0..<h {
            for x in 0..<w where pixels[(y * w + x) * 4 + 3] > 12 {
                left = min(left, x)
                right = max(right, x)
                top = min(top, y)
                bottom = max(bottom, y)
            }
        }
        guard right > left, bottom > top else { return nil }
        return image.cropping(to: CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1))
    }
}
#endif
