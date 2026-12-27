import Foundation
import Compression
import CryptoKit

/// Pinned, previously verified CarDDP archives. Never extract paths to disk or
/// execute modules from a user-selected file. Cache only the display subset.
struct UltraTheme: Codable, Sendable {
    let identifier: String
    let version: UInt32
    let minimumSDKVersion: String
    let cluster: String
    let center: String
    let layouts: [UltraLayout]
    let ring: Data
    private static let allowed: Set<String> = [
        "3b3e9bd67245c48a05f280adbd70851e9ef5ef5bfdb78c7e3b15e3df0cffe78f",
        "88c71460b95efae30076f7df10a1d822c0c9afd18a2ce565d2906e2b7b460168",
        "04818644c0c36a0d38d995f7d1a6d75ed979ce06f6dddd27ebe48c4b3f59ba76",
        "1a8cde71883f0f0ec16d9acbff970597d286d698d6cb6dddd90329efb62891ad",
        "a2f48ecc5281c264b0a5557e78d485f417cb82cbceccf4fb9da0a1026328fa15"
    ]

    private struct Package: Decodable {
        struct Display: Decodable {
            struct Layout: Decodable {
                struct Zone: Decodable {
                    struct Component: Decodable { let id, name: String }
                    let id: String
                    let components: [Component]
                    let frame: [[Double]]
                }
                let id, displayName, layoutStyleID: String
                let zones: [Zone]
            }
            let id, type: String
            let layouts: [Layout]?
        }
        let identifier, minimumSDKVersion: String
        let version: UInt32
        let displays: [Display]
    }

    enum ImportError: Error, Equatable {
        case unreadable, notArchive, tooLarge, unsupported, malformed
    }

    // File providers can supply short reads. Bound the entire stream, then
    // verify the exact original bytes before exposing anything to the parser.
    static func read(_ url: URL) throws -> UltraTheme {
        guard url.isFileURL else { throw ImportError.unreadable }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let limit = 60_000_000
        var data = Data()
        do {
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            while let chunk = try file.read(upToCount: min(1_048_576, limit + 1 - data.count)),
                  !chunk.isEmpty {
                guard chunk.count <= limit - data.count else { throw ImportError.tooLarge }
                data.append(chunk)
                if data.count >= 4 && !data.starts(with: [0x50, 0x4b, 3, 4]) { throw ImportError.notArchive }
            }
        } catch let error as ImportError { throw error }
        catch { throw ImportError.unreadable }
        guard data.count >= 4 else { throw ImportError.notArchive }
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard allowed.contains(hash) else { throw ImportError.unsupported }
        do { return try parseVerified(data) }
        catch { throw ImportError.malformed }
    }

    private static func parseVerified(_ data: Data) throws -> UltraTheme {
        let zip = ThemeZip(data: data)
        let folder = "AssetData/CarPlayPhone.assets/"
        let pkg = try JSONDecoder().decode(Package.self, from: zip.member(folder + "package.json"))
        guard let cluster = pkg.displays.first(where: { $0.type == "cluster" }),
              let center = pkg.displays.first(where: { $0.type == "centerConsole" }),
              let theme = try JSONSerialization.jsonObject(with: zip.member(folder + "theme.json")) as? [String: Any],
              let palettes = theme["palettes"] as? [String: [String: Any]],
              let styles = theme["layoutStyles"] as? [String: [String: Any]],
              let defaults = theme["defaultPaletteIDs"] as? [String: String]
        else { throw ProtocolError.malformed("CarDDP displays") }
        let layouts = (cluster.layouts ?? []).compactMap { item -> UltraLayout? in
            guard let style = styles[item.layoutStyleID] else { return nil }
            let colors = style.keys.sorted().compactMap { id -> UltraLayout.Palette? in
                guard let palette = palettes[id] else { return nil }
                let accent = palette["accentColor"] as? [String: String]
                return .init(id: id, light: accent?["lightMode"] ?? "#009b88ff", dark: accent?["darkMode"] ?? "#54eedaff")
            }
            guard let first = colors.first(where: { $0.id == defaults[item.layoutStyleID] }) ?? colors.first else { return nil }
            var active = [String: String]()
            var zones = [String: CGRect]()
            for zone in item.zones {
                let options = zone.components.filter { !$0.name.contains("ADAS") }
                if let component = options.first(where: { $0.name == "DCA_Map" }) ?? options.first {
                    active[zone.id] = component.id
                    zones[component.name] = UltraLayout.zone(zone.frame)
                }
            }
            return UltraLayout(id: item.id, name: item.displayName, active: active,
                               palettes: [first] + colors.filter { $0.id != first.id }, zones: zones)
        }
        guard !layouts.isEmpty else { throw ProtocolError.malformed("CarDDP layouts") }
        let inner = try ThemeZip(data: zip.member("AssetData/CarPlayAccessory.assets.zip"))
        let ring = try inner.member("r/Cluster_Display/Images/decorative_speedometer.png")
        return UltraTheme(identifier: pkg.identifier, version: pkg.version, minimumSDKVersion: pkg.minimumSDKVersion,
                          cluster: cluster.id, center: center.id, layouts: layouts, ring: ring)
    }
}

/// Read a single named entry using the central directory (including archives
/// with data descriptors). Only called after checking the full archive digest.
private struct ThemeZip {
    let data: Data
    func member(_ path: String) throws -> Data {
        let invalid = ProtocolError.malformed("CarDDP ZIP")
        func int(_ offset: Int, _ count: Int = 4) throws -> Int {
            guard offset >= 0, offset + count <= data.count else { throw invalid }
            return data[offset..<offset+count].reversed().reduce(0) { ($0 << 8) | Int($1) }
        }
        guard let end = data.range(of: Data([80, 75, 5, 6]), options: .backwards)?.lowerBound else { throw invalid }
        var record = try int(end + 16)
        let entries = try int(end + 10, 2)
        for _ in 0..<entries {
            guard try int(record) == 0x02014b50 else { throw invalid }
            let name = record + 46, last = try name + int(record+28, 2)
            guard last <= data.count else { throw invalid }
            if data[name..<last].elementsEqual(path.utf8) {
                let local = try int(record+42), size = try int(record+24), compressed = try int(record+20)
                let offset = try local + 30 + int(local+26, 2) + int(local+28, 2)
                guard try int(local) == 0x04034b50, offset + compressed <= data.count,
                      (1...48_000_000).contains(size), compressed > 0 else { throw invalid }
                let method = try int(record+10, 2)
                if method == 0 && compressed == size { return Data(data[offset..<offset+size]) }
                guard method == 8 else { throw invalid }
                var output = Data(count: size)
                let written = output.withUnsafeMutableBytes { dest in
                    data.withUnsafeBytes { source in
                        compression_decode_buffer(dest.bindMemory(to: UInt8.self).baseAddress!, size,
                            source.bindMemory(to: UInt8.self).baseAddress! + offset, compressed, nil, COMPRESSION_ZLIB)
                    }
                }
                guard written == size else { throw invalid }
                return output
            }
            record = try last + int(record+30, 2) + int(record+32, 2)
        }
        throw invalid
    }
}
