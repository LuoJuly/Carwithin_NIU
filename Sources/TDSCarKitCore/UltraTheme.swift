import Foundation
import CoreGraphics
import Compression
import CryptoKit

import UltraLuau

/// Source-only interpreter for fixed, digest-verified CarDDP data modules.
/// Run on the import worker. Persist values and images, never VM state or code.
final class UltraModule {
    private let handle: OpaquePointer
    init?(_ source: Data) {
        guard let vm = source.withUnsafeBytes({ bytes in
            cw_theme_load(bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count)
        }) else { return nil }
        handle = vm
    }
    deinit { cw_theme_close(handle) }

    func text(_ path: String) -> String? {
        guard let result = cw_theme_text(handle, path) else { return nil }
        return String(validatingUTF8: result)
    }

    func number(_ path: String) -> Double? {
        var value = 0.0
        guard cw_theme_number(handle, path, &value) == 1, value.isFinite else { return nil }
        return value
    }

    func frame(_ path: String) -> CGRect? {
        guard let x = number(path + "/#1/#1"), let y = number(path + "/#1/#2"),
              let width = number(path + "/#2/#1"), let height = number(path + "/#2/#2"),
              x >= 0, y >= 0, width > 0, height > 0, x + width <= 4096, y + height <= 4096 else { return nil }
        return CGRect(x: x, y: y, width: width, height: height)
    }
}

/// Pinned CarDDP archives only. No archive paths are extracted to disk.
struct UltraTheme: Codable, Sendable {
    let identifier: String
    let version: UInt32
    let minimumSDKVersion: String
    let cluster: String
    let center: String
    let layouts: [UltraLayout]
    let ring: Data
    struct Digits: Codable, Sendable {
        let atlas: Data
        let boxes: [String: CGRect]
        let advances: [String: Double]
    }
    var digits: Digits? = nil
    var modules: Int? = nil
    // Older imports have only the static layout, colors and glyphs.
    var archiveID: String? = nil

    private static func archiveURL(_ id: String) throws -> URL {
        guard allowed.contains(id) else { throw ImportError.unsupported }
        let fm = FileManager.default
        var dir = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask,
                             appropriateFor: nil, create: true).appendingPathComponent("UltraScenes", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try dir.setResourceValues(values)
        return dir.appendingPathComponent(id + ".zip")
    }

    static func removeArchive(_ id: String?) {
        guard let id, let url = try? archiveURL(id) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    func openScene(_ choice: UltraSelection) throws -> UltraScene {
        guard let archiveID, let layout = layouts.first(where: { $0.id == choice.layout.id }),
              layout.palettes.contains(where: { $0.id == choice.palette.id }) else { throw ImportError.unsupported }
        let url = try Self.archiveURL(archiveID)
        let length = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard (1...60_000_000).contains(length) else { throw ImportError.tooLarge }
        let data = try Data(contentsOf: url)
        guard SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == archiveID
        else { throw ImportError.unsupported }
        let inner = try ThemeZip(data: data).member("AssetData/CarPlayAccessory.assets.zip")
        let scene = try UltraScene()
        try ThemeZip(data: inner).visit { name, bytes in
            try scene.add(name, bytes)
        }
        try scene.start(display: cluster, selection: choice)
        return scene
    }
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
        do {
            var theme = try parseVerified(data)
            try data.write(to: archiveURL(hash), options: .atomic)
            theme.archiveID = hash
            return theme
        }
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
        let inner = try ThemeZip(data: zip.member("AssetData/CarPlayAccessory.assets.zip"))
        let font = "r/Cluster_Display/Fonts/Stable-SoftNumeric-Medium-200/"
        func module(_ path: String) -> UltraModule? {
            guard let source = try? inner.member(path) else { return nil }
            return UltraModule(source)
        }
        let script = module("r/ThemeData.lua")
        let package = module("r/PackageData.lua")
        let typography = module(font + "LayoutData.lua")
        let index = package?.text("displays/#1/id") == cluster.id ? 1 : 2
        let layouts = (cluster.layouts ?? []).enumerated().compactMap { offset, item -> UltraLayout? in
            let base = "displays/#" + String(index) + "/layouts/#" + String(offset + 1)
            let matches = package?.text(base + "/id") == item.id
            guard let style = styles[item.layoutStyleID] else { return nil }
            let colors = style.keys.sorted().compactMap { id -> UltraLayout.Palette? in
                guard let palette = palettes[id] else { return nil }
                let accent = palette["accentColor"] as? [String: String]
                let root = "palettes/" + id + "/"
                var fills = [String: String]()
                for key in ["radial.platter", "radial.largeText", "radial.primaryActive", "modular.largeText", "mapsMedia.primaryActive"] {
                    for mode in ["lightMode", "darkMode"] {
                        let path = root + "colors/" + key + "/dynamic/value/" + mode + "/stops/0.0"
                        fills[key + "." + mode] = script?.text(path)
                    }
                }
                return .init(id: id, light: script?.text(root + "accentColor/lightMode") ?? accent?["lightMode"] ?? "#009b88ff",
                             dark: script?.text(root + "accentColor/darkMode") ?? accent?["darkMode"] ?? "#54eedaff",
                             fills: fills.isEmpty ? nil : fills)
            }
            guard let first = colors.first(where: { $0.id == defaults[item.layoutStyleID] }) ?? colors.first else { return nil }
            var active = [String: String]()
            var zones = [String: CGRect]()
            for (i, zone) in item.zones.enumerated() {
                let options = zone.components.filter { !$0.name.contains("ADAS") }
                if let component = options.first(where: { $0.name == "DCA_Map" }) ?? options.first {
                    active[zone.id] = component.id
                    let root = base + "/zones/#" + String(i + 1)
                    var frame = UltraLayout.zone(zone.frame)
                    if matches, package?.text(root + "/id") == zone.id,
                       let box = package?.frame(root + "/frame"), box.maxX <= 1920, box.maxY <= 720 { frame = box }
                    zones[component.name] = frame
                }
            }
            return UltraLayout(id: item.id, name: item.displayName, active: active,
                               palettes: [first] + colors.filter { $0.id != first.id }, zones: zones)
        }
        guard !layouts.isEmpty else { throw ProtocolError.malformed("CarDDP layouts") }
        var digits: Digits?
        if let typography, let atlas = try? inner.member(font + "Stable-SoftNumeric-Medium-200.png") {
            var boxes = [String: CGRect](), advances = [String: Double]()
            for digit in 0...9 {
                let key = String(digit), root = "characters/" + String(digit)
                guard let box = typography.frame(root + "/textureBoundingBox"),
                      let advance = typography.number(root + "/advance/#1"), (1...300).contains(advance) else { continue }
                boxes[key] = box
                advances[key] = advance
            }
            if boxes.count == 10 { digits = Digits(atlas: atlas, boxes: boxes, advances: advances) }
        }
        let count = [package, script, typography].compactMap { $0 }.count
        let ring = try inner.member("r/Cluster_Display/Images/decorative_speedometer.png")
        return UltraTheme(identifier: pkg.identifier, version: pkg.version, minimumSDKVersion: pkg.minimumSDKVersion,
                          cluster: cluster.id, center: center.id, layouts: layouts, ring: ring, digits: digits, modules: count)
    }
}

/// Read a single named entry using the central directory (including archives
/// with data descriptors). Only called after checking the full archive digest.
private struct ThemeZip {
    let data: Data
    func member(_ path: String) throws -> Data {
        var result: Data?
        try visit(path: path) { _, bytes in result = bytes }
        guard let result else { throw ProtocolError.malformed("CarDDP member") }
        return result
    }

    // Walk once for the full scene, never extract paths to the filesystem.
    func visit(path: String? = nil, _ body: (String, Data) throws -> Void) throws {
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
            let key = String(decoding: data[name..<last], as: UTF8.self)
            if path.map({ $0 == key }) ?? (key.hasSuffix(".lua") || key.hasSuffix(".png")) {
                let local = try int(record+42), size = try int(record+24), compressed = try int(record+20)
                let offset = try local + 30 + int(local+26, 2) + int(local+28, 2)
                guard try int(local) == 0x04034b50, offset + compressed <= data.count,
                      (1...48_000_000).contains(size), compressed > 0 else { throw invalid }
                let method = try int(record+10, 2)
                if method == 0 && compressed == size {
                    try body(key, Data(data[offset..<offset+size]))
                } else {
                    guard method == 8 else { throw invalid }
                    var output = Data(count: size)
                    let written = output.withUnsafeMutableBytes { dest in
                        data.withUnsafeBytes { source in
                            compression_decode_buffer(dest.bindMemory(to: UInt8.self).baseAddress!, size,
                                source.bindMemory(to: UInt8.self).baseAddress! + offset, compressed, nil, COMPRESSION_ZLIB)
                        }
                    }
                    guard written == size else { throw invalid }
                    try body(key, output)
                }
                if path != nil { return }
            }
            record = try last + int(record+30, 2) + int(record+32, 2)
        }
    }
}

/// Single-owner VM. Runtime failures never propagate onto the projection queue.
final class UltraScene {
    private let vm: OpaquePointer
    enum Failure: Error { case resources, startup, tick, paint }
    init() throws {
        guard let ptr = cw_scene_create() else { throw Failure.resources }
        vm = ptr
    }
    deinit { cw_scene_free(vm) }

    func add(_ path: String, _ data: Data) throws {
        let ok = data.withUnsafeBytes { bytes in
            cw_scene_add(vm, path, bytes.bindMemory(to: UInt8.self).baseAddress, data.count)
        }
        guard ok == 1 else { throw Failure.resources }
    }
    func start(display: String, selection: UltraSelection) throws {
        guard cw_scene_start(vm, display, selection.layout.id.uppercased(), selection.palette.id,
                             selection.dark ? 1 : 0) == 1 else { throw Failure.startup }
    }
    func tick(_ time: Double, _ values: UltraReadings) throws -> Int {
        let n = cw_scene_tick(vm, time, Double(values.kmh ?? -1), Double(values.charge ?? -1))
        guard n >= 0 else { throw Failure.tick }
        return Int(n)
    }
    func draw(in context: CGContext) throws {
        guard cw_scene_draw(vm, Unmanaged.passUnretained(context).toOpaque()) > 0 else { throw Failure.paint }
    }
}
