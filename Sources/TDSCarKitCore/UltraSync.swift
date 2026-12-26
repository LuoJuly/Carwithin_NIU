import Foundation

struct UltraLayout: Codable, Equatable, Sendable {
    struct Palette: Codable, Equatable, Sendable {
        let id: String
        let light: String
        let dark: String
    }
    let id: String
    let name: String
    let active: [String: String]
    let palettes: [Palette]
}

struct UltraSelection: Equatable, Sendable {
    var layout: UltraLayout
    var palette: UltraLayout.Palette
    var dark: Bool
}

/// A fresh state machine is required for each UI synchronization connection.
struct UltraSync {
    private typealias Fields = [String: Any]
    private var session = 0, tx = 1, rx = 0
    private var phoneID: Any?
    private var waiting = false
    private(set) var ready = false
    private let layouts: [UltraLayout]
    private(set) var selected: UltraSelection
    private let automaticDark: Bool
    private let drivesCluster: Bool

    init(layouts: [UltraLayout], selection: UltraSelection, drivesCluster: Bool = true) {
        self.drivesCluster = drivesCluster
        self.layouts = layouts
        selected = selection
        automaticDark = selection.dark
    }

    private static func plist(_ data: Data) throws -> Fields {
        guard data.count < 131072, data.starts(with: "bplist00".utf8),
              let fields = try PropertyListSerialization.propertyList(from: data, format: nil) as? Fields
        else { throw ProtocolError.malformed("UI sync plist") }
        return fields
    }

    private mutating func packet(_ panel: UltraPack.Map, _ kind: Int, version: Int? = nil,
                                 command: Int? = nil, content: Fields = [:]) throws -> Data {
        var frame = panel
        var header: Fields = ["type": kind, "ssn": session, "psn": tx, "asn": rx]
        tx += 1
        if let version {
            header["version"] = version
            if version == 2 { header["id"] = phoneID }
        }
        if let command {
            let payload: Fields = ["type": command, "data": content]
            header["data"] = try PropertyListSerialization.data(fromPropertyList: payload, format: .binary, options: 0)
        }
        frame["data"] = try PropertyListSerialization.data(fromPropertyList: header, format: .binary, options: 0)
        return try UltraPack.encode(frame)
    }

    mutating func receive(_ message: Data) throws -> [Data] {
        try receive(panel: UltraPack.decode(message))
    }

    mutating func receive(panel envelope: UltraPack.Map) throws -> [Data] {
        var panel = envelope
        guard let body = panel.removeValue(forKey: "data") as? Data else { return [] }
        let header = try Self.plist(body)
        guard let type = header["type"] as? Int else { return [] }
        if type == 0 {
            if waiting { return [] }
            session += 1
            tx = 1
            rx = 0
            waiting = true
            ready = false
            phoneID = header["id"]
            return [try packet(panel, 0, version: 2)]
        }
        guard header["ssn"] as? Int == session, session > 0 else { return [] }
        let sequence = header["psn"] as? Int ?? 0
        if type == 1 && waiting {
            ready = true
            waiting = false
            rx = sequence
            let version = min(2, max(1, header["version"] as? Int ?? 1))
            if !drivesCluster { return [try packet(panel, 1, version: version)] }
            let layout: Fields = ["layoutID": selected.layout.id, "paletteID": selected.palette.id,
                                  "activeComponents": selected.layout.active, "appearanceMode": selected.dark ? 1 : 0,
                                  "fadeInNewLayout": true, "fadeOutOldLayout": true]
            return try [packet(panel, 1, version: version), packet(panel, 2, command: 17, content: ["allow": true]),
                        packet(panel, 2, command: 5, content: layout), packet(panel, 2, command: 7, content: ["tokenID": 4711])]
        }
        guard ready, type == 2 || type == 3 else { return [] }
        let duplicate = sequence > 0 && sequence <= rx
        rx = max(rx, sequence)
        guard type == 2 else { return [] }
        var replies = [Data]()
        if header["noAck"] as? Bool != true { replies.append(try packet(panel, 3)) }
        guard drivesCluster, !duplicate, let bytes = header["data"] as? Data else { return replies }
        let command = try Self.plist(bytes)
        let values = command["data"] as? Fields ?? [:]
        switch command["type"] as? Int {
        case 3, 16:
            let id = (values["layoutID"] ?? values["layoutIdentifier"]) as? String
            let palette = (values["paletteID"] ?? values["paletteIdentifier"]) as? String
            if let layout = layouts.first(where: { $0.id == id }),
               let color = layout.palettes.first(where: { $0.id == (palette ?? selected.palette.id) }) ?? layout.palettes.first {
                selected.layout = layout
                selected.palette = color
            }
        case 19:
            if let mode = values["preference"] as? Int, (0...2).contains(mode) {
                selected.dark = mode == 0 ? automaticDark : mode == 2
            }
        case 8: replies.append(try packet(panel, 2, command: 7, content: ["tokenID": 4711]))
        default: break
        }
        return replies
    }
}
