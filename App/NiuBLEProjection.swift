import Foundation
import Dispatch

#if canImport(UIKit)
import UIKit
#endif

// NIU BLE navigation image preparation and transfer reference module.
//
// This file is transport-neutral on purpose. It does not open radios, discover
// peripherals, create GATT clients, or assume a wire command layout. Callers
// must explicitly supply an already-authorized transport (or a local simulated
// peer) that reports its own session, MTU, protocol version and connection
// state. No code here pretends to be connected.
//
// Only the navigation-image file-info/metadata bytes, the zero-indexed JPEG
// chunk payloads, and the verified INNER ACK data-field codec are asserted by
// the local reference vectors. The other enum cases are semantic messages for a future
// authorized transport; they are not invented wire commands.

public enum NiuBLEProjectionError: Error, Equatable, CustomStringConvertible, Sendable {
    case notConnected
    case disconnected
    case busy
    case invalidConfiguration
    case invalidMetadata
    case invalidTransport
    case fileTooSmall(Int)
    case fileTooLarge(Int)
    case tooManyChunks(Int)
    case acknowledgementTimeout(attempts: Int)
    case sessionMismatch(expected: UInt32, received: UInt32)
    case staleAcknowledgement(expected: UInt16, received: UInt16)
    case unexpectedAcknowledgement(expected: UInt16, received: UInt16)
    case invalidMissingIndices
    case transportFailure
    case nonMonotonicTime
    case invalidTime
    case sessionNotBound
    case pacingWait(remaining: TimeInterval)

    public var description: String {
        switch self {
        case .notConnected: return "transport is not connected"
        case .disconnected: return "transport disconnected during transfer"
        case .busy: return "another file transfer is active"
        case .invalidConfiguration: return "invalid sender configuration"
        case .invalidMetadata: return "invalid image metadata"
        case .invalidTransport: return "transport MTU/version leaves no payload budget"
        case .fileTooSmall(let bytes): return "file is too small (\(bytes) bytes)"
        case .fileTooLarge(let bytes): return "file is too large (\(bytes) bytes)"
        case .tooManyChunks(let count): return "chunk count \(count) exceeds UInt16"
        case .acknowledgementTimeout(let attempts): return "acknowledgement timeout after \(attempts) attempts"
        case .sessionMismatch(let expected, let received): return "stale session \(received), expected \(expected)"
        case .staleAcknowledgement(let expected, let received): return "stale ack \(received), expected \(expected)"
        case .unexpectedAcknowledgement(let expected, let received): return "unexpected ack \(received), expected \(expected)"
        case .invalidMissingIndices: return "invalid selective missing-index list"
        case .transportFailure: return "transport send failed"
        case .nonMonotonicTime: return "monotonic clock moved backwards"
        case .invalidTime: return "time must be finite"
        case .sessionNotBound: return "no file session is bound"
        case .pacingWait(let remaining): return "pacing wait \(remaining)s before next file"
        }
    }
}

public struct NiuBLEProjectionMetadata: Equatable {
    public static let encodedLength = 12

    public let width: UInt16
    public let height: UInt16
    public let byteLength: UInt32

    public init(width: UInt16, height: UInt16, byteLength: UInt32) throws {
        guard width > 0, height > 0 else {
            throw NiuBLEProjectionError.invalidMetadata
        }
        self.width = width
        self.height = height
        self.byteLength = byteLength
    }

    // Big-endian width, height, length, 1, 0, 0.
    public var encoded: Data {
        var data = Data(capacity: NiuBLEProjectionMetadata.encodedLength)
        data.appendBigEndian(width)
        data.appendBigEndian(height)
        data.appendBigEndian(byteLength)
        data.appendBigEndian(UInt16(1))
        data.append(UInt8(0))
        data.append(UInt8(0))
        return data
    }
}

/// Canonical navigation file info: one type byte 0x01 followed by the unchanged
/// 12-byte big-endian metadata. This is only a local description; it is not a
/// GATT frame and does not imply an authorized vehicle session.
public struct NiuBLEProjectionFileInfo: Equatable {
    public static let kind: UInt8 = 0x01
    public static let encodedLength = 1 + NiuBLEProjectionMetadata.encodedLength

    public let metadata: NiuBLEProjectionMetadata

    public init(metadata: NiuBLEProjectionMetadata) {
        self.metadata = metadata
    }

    public init(width: UInt16, height: UInt16, byteLength: UInt32) throws {
        self.metadata = try NiuBLEProjectionMetadata(width: width,
                                                     height: height,
                                                     byteLength: byteLength)
    }

    /// Strict decoder for the local 13-byte form. Rejects wrong kind, wrong
    /// length, zero dimensions and non-canonical metadata flags.
    public init?(encoded: Data) {
        let bytes = Data(encoded)
        guard bytes.count == NiuBLEProjectionFileInfo.encodedLength,
              bytes[0] == NiuBLEProjectionFileInfo.kind else { return nil }
        let width = bytes.readBigEndianUInt16(at: 1)
        let height = bytes.readBigEndianUInt16(at: 3)
        let byteLength = bytes.readBigEndianUInt32(at: 5)
        let flag = bytes.readBigEndianUInt16(at: 9)
        guard width > 0, height > 0, flag == 1, bytes[11] == 0, bytes[12] == 0,
              let metadata = try? NiuBLEProjectionMetadata(width: width,
                                                           height: height,
                                                           byteLength: byteLength) else {
            return nil
        }
        self.metadata = metadata
    }

    public var encoded: Data {
        var data = Data(capacity: NiuBLEProjectionFileInfo.encodedLength)
        data.append(NiuBLEProjectionFileInfo.kind)
        data.append(metadata.encoded)
        return data
    }
}

/// Status byte of the verified INNER ACK data field, never a raw GATT frame.
public enum NiuBLEProjectionInnerAckStatus: UInt8, Equatable, Sendable {
    case success = 0x00
    case missing = 0x01
    case checksum = 0x02
    case unstable = 0x03
    case wrongSequence = 0x04
}

public struct NiuBLEProjectionInnerAck: Equatable, Sendable {
    /// Normal group portion: status + count + six big-endian UInt16 slots.
    public static let groupLength = 14
    /// Echoed UInt32 index at the front of the verified INNER ACK data field.
    public static let echoedIndexLength = 4
    public static let encodedLength = echoedIndexLength + groupLength
    public static let maximumMissingCount = 6

    public let echoedIndex: UInt32
    public let status: NiuBLEProjectionInnerAckStatus
    public let missingIndices: [UInt16]

    public init(echoedIndex: UInt32,
                status: NiuBLEProjectionInnerAckStatus,
                missingIndices: [UInt16] = []) {
        self.echoedIndex = echoedIndex
        self.status = status
        self.missingIndices = missingIndices
    }

    /// Bridges a decoded, verified ACK to the existing semantic sender input.
    /// Raw notifications must be decoded first; they are never semantic ACKs by
    /// themselves.
    public func semanticAcknowledgement(sessionToken: UInt32,
                                        confirmedThroughIndex: UInt16) -> NiuBLEProjectionAcknowledgement {
        NiuBLEProjectionAcknowledgement(sessionToken: sessionToken,
                                        confirmedThroughIndex: confirmedThroughIndex,
                                        missingIndices: missingIndices)
    }
}

public enum NiuBLEProjectionInnerAckError: Error, Equatable, CustomStringConvertible {
    case invalidLength(Int)
    case staleEchoedIndex(expected: UInt32, received: UInt32)
    case invalidMissingCount(Int)
    case duplicateMissingIndex(UInt16)
    case missingIndexOutOfWindow(UInt16)
    case checksumFailure
    case unstable
    case wrongSequence
    case unknownStatus(UInt8)

    public var description: String {
        switch self {
        case .invalidLength(let count): return "INNER ACK length \(count) is invalid"
        case .staleEchoedIndex(let expected, let received):
            return "INNER ACK echoed index \(received), expected \(expected)"
        case .invalidMissingCount(let count): return "INNER ACK missing count \(count) is invalid"
        case .duplicateMissingIndex(let index): return "INNER ACK duplicate missing index \(index)"
        case .missingIndexOutOfWindow(let index): return "INNER ACK missing index \(index) is outside the group"
        case .checksumFailure: return "INNER ACK reports a checksum failure"
        case .unstable: return "INNER ACK reports an unstable link"
        case .wrongSequence: return "INNER ACK reports a wrong sequence"
        case .unknownStatus(let status): return "INNER ACK status \(status) is unknown"
        }
    }
}

/// Decodes only the verified INNER ACK data field. It deliberately has no raw
/// GATT parser: callers must strip and validate their own outer framing first.
public enum NiuBLEProjectionInnerAckCodec {
    public static func encode(echoedIndex: UInt32,
                              status: NiuBLEProjectionInnerAckStatus,
                              missingIndices: [UInt16] = []) throws -> Data {
        let bytes: Data
        switch status {
        case .success:
            guard missingIndices.isEmpty else {
                throw NiuBLEProjectionInnerAckError.invalidMissingCount(missingIndices.count)
            }
            bytes = encodeGroup(status: status, missingIndices: [])
        case .missing:
            guard (1...NiuBLEProjectionInnerAck.maximumMissingCount).contains(missingIndices.count) else {
                throw NiuBLEProjectionInnerAckError.invalidMissingCount(missingIndices.count)
            }
            guard Set(missingIndices).count == missingIndices.count else {
                throw NiuBLEProjectionInnerAckError.duplicateMissingIndex(
                    missingIndices.first { index in
                        missingIndices.filter { $0 == index }.count > 1
                    } ?? 0
                )
            }
            bytes = encodeGroup(status: status, missingIndices: missingIndices)
        case .checksum:
            throw NiuBLEProjectionInnerAckError.checksumFailure
        case .unstable:
            throw NiuBLEProjectionInnerAckError.unstable
        case .wrongSequence:
            throw NiuBLEProjectionInnerAckError.wrongSequence
        }
        var data = Data(capacity: NiuBLEProjectionInnerAck.encodedLength)
        data.appendBigEndian(echoedIndex)
        data.append(bytes)
        return data
    }

    /// Decode a 14-byte normal group when the caller has already validated the
    /// echoed UInt32 index separately.
    public static func decodeGroup(_ data: Data,
                                   group: ClosedRange<UInt16>) throws -> (status: NiuBLEProjectionInnerAckStatus,
                                                                          missingIndices: [UInt16]) {
        let bytes = Data(data)
        guard bytes.count == NiuBLEProjectionInnerAck.groupLength else {
            throw NiuBLEProjectionInnerAckError.invalidLength(bytes.count)
        }
        let rawStatus = bytes[0]
        let count = Int(bytes[1])
        guard let status = NiuBLEProjectionInnerAckStatus(rawValue: rawStatus) else {
            throw NiuBLEProjectionInnerAckError.unknownStatus(rawStatus)
        }
        switch status {
        case .success:
            guard count == 0 else {
                throw NiuBLEProjectionInnerAckError.invalidMissingCount(count)
            }
            return (.success, [])
        case .missing:
            guard (1...NiuBLEProjectionInnerAck.maximumMissingCount).contains(count) else {
                throw NiuBLEProjectionInnerAckError.invalidMissingCount(count)
            }
            var missing: [UInt16] = []
            var seen = Set<UInt16>()
            for slot in 0..<count {
                let index = bytes.readBigEndianUInt16(at: 2 + slot * 2)
                guard group.contains(index) else {
                    throw NiuBLEProjectionInnerAckError.missingIndexOutOfWindow(index)
                }
                guard seen.insert(index).inserted else {
                    throw NiuBLEProjectionInnerAckError.duplicateMissingIndex(index)
                }
                missing.append(index)
            }
            return (.missing, missing)
        case .checksum:
            throw NiuBLEProjectionInnerAckError.checksumFailure
        case .unstable:
            throw NiuBLEProjectionInnerAckError.unstable
        case .wrongSequence:
            throw NiuBLEProjectionInnerAckError.wrongSequence
        }
    }

    /// Decode the complete verified INNER ACK data field: echoed UInt32 index +
    /// 14-byte normal group. The expected index must be supplied by the caller
    /// from its own in-flight request; it is never guessed here.
    public static func decode(_ data: Data,
                              expectedEchoedIndex: UInt32,
                              group: ClosedRange<UInt16>) throws -> NiuBLEProjectionInnerAck {
        let bytes = Data(data)
        guard bytes.count == NiuBLEProjectionInnerAck.encodedLength else {
            throw NiuBLEProjectionInnerAckError.invalidLength(bytes.count)
        }
        let echoedIndex = bytes.readBigEndianUInt32(at: 0)
        guard echoedIndex == expectedEchoedIndex else {
            throw NiuBLEProjectionInnerAckError.staleEchoedIndex(expected: expectedEchoedIndex,
                                                                  received: echoedIndex)
        }
        let groupBytes = bytes.subdata(in: NiuBLEProjectionInnerAck.echoedIndexLength
                                       ..< NiuBLEProjectionInnerAck.encodedLength)
        let decoded = try decodeGroup(groupBytes, group: group)
        return NiuBLEProjectionInnerAck(echoedIndex: echoedIndex,
                                        status: decoded.status,
                                        missingIndices: decoded.missingIndices)
    }

    private static func encodeGroup(status: NiuBLEProjectionInnerAckStatus,
                                    missingIndices: [UInt16]) -> Data {
        var bytes = Data(capacity: NiuBLEProjectionInnerAck.groupLength)
        bytes.append(status.rawValue)
        bytes.append(UInt8(missingIndices.count))
        for slot in 0..<NiuBLEProjectionInnerAck.maximumMissingCount {
            let index = slot < missingIndices.count ? missingIndices[slot] : 0
            bytes.appendBigEndian(index)
        }
        return bytes
    }
}

public enum NiuBLEProjectionChecksum: Equatable {
    // Type 1: sum of bytes modulo 65536.
    case sum16
    // Type 2: reflected CRC32, init 0, xorout 0, caller-negotiated polynomial.
    // There is deliberately no default polynomial; do not guess it.
    case reflectedCRC32(polynomial: UInt32)

    public var type: UInt8 {
        switch self {
        case .sum16: return 1
        case .reflectedCRC32: return 2
        }
    }

    public func value(for data: Data) -> UInt32 {
        switch self {
        case .sum16:
            var total: UInt32 = 0
            for byte in data {
                total = (total + UInt32(byte)) & 0xFFFF
            }
            return total
        case .reflectedCRC32(let polynomial):
            var crc: UInt32 = 0
            for byte in data {
                crc ^= UInt32(byte)
                for _ in 0..<8 {
                    if (crc & 1) == 1 {
                        crc = (crc >> 1) ^ polynomial
                    } else {
                        crc >>= 1
                    }
                }
            }
            return crc
        }
    }
}

public enum NiuBLEProjectionFraming {
    // Payload budget = MTU minus framing overhead minus notification overhead.
    public static func payloadBudget(mtu: Int, protocolVersion: Int) -> Int {
        guard mtu > 0, protocolVersion > 0 else { return 0 }
        let versionOverhead = protocolVersion >= 21 ? 15 : 8
        let notificationOverhead = mtu > 23 ? 3 : 0
        return max(0, mtu - versionOverhead - notificationOverhead)
    }

    public static func chunkCount(byteLength: Int, payloadBudget: Int) -> Int {
        guard byteLength > 0, payloadBudget > 0 else { return 0 }
        return (byteLength - 1) / payloadBudget + 1
    }
}

public enum NiuBLEProjectionPacing {
    // 2 s below 30 km/h, 3 s at or above 30 km/h, safe 3 s fallback.
    public static func interval(speedKmh: Double?) -> TimeInterval {
        guard let speedKmh = speedKmh, speedKmh.isFinite else { return 3 }
        return speedKmh >= 30 ? 3 : 2
    }
}

public struct NiuBLEProjectionTransferDescriptor: Equatable {
    public let metadata: NiuBLEProjectionMetadata
    public let chunkCount: UInt16
    public let payloadBudget: Int
    public let checksumType: UInt8
    public let checksumValue: UInt32

    public init(metadata: NiuBLEProjectionMetadata,
                chunkCount: UInt16,
                payloadBudget: Int,
                checksumType: UInt8,
                checksumValue: UInt32) {
        self.metadata = metadata
        self.chunkCount = chunkCount
        self.payloadBudget = payloadBudget
        self.checksumType = checksumType
        self.checksumValue = checksumValue
    }

    /// Canonical local 13-byte navigation file info for this descriptor.
    public var fileInfo: NiuBLEProjectionFileInfo {
        NiuBLEProjectionFileInfo(metadata: metadata)
    }
}

public enum NiuBLEProjectionMessage: Equatable {
    case transferStart(NiuBLEProjectionTransferDescriptor)
    case metadata(NiuBLEProjectionMetadata)
    case dataChunk(index: UInt16, payload: Data)
    case confirmRequest(throughIndex: UInt16)
}

public struct NiuBLEProjectionAcknowledgement: Equatable {
    public let sessionToken: UInt32
    public let confirmedThroughIndex: UInt16
    /// Semantic selective-retransmit hint; never a wire command. Empty means all
    /// chunks through `confirmedThroughIndex` were received.
    public let missingIndices: [UInt16]

    public init(sessionToken: UInt32, confirmedThroughIndex: UInt16, missingIndices: [UInt16] = []) {
        self.sessionToken = sessionToken
        self.confirmedThroughIndex = confirmedThroughIndex
        self.missingIndices = missingIndices
    }
}

// An explicitly supplied, already-authorized transport. Implementations are
// responsible for the actual radio/wire behavior and for reporting truthful
// connection and session state. The sender captures sessionToken at begin()
// and requires it to stay unchanged for that file; a token change fails the
// active transfer closed. Offline adapters must therefore use a token that is
// unique per file (or an equivalent local per-file binding), and rotate it
// before the next begin().
public protocol NiuBLEProjectionTransport: AnyObject {
    var sessionToken: UInt32 { get }
    var isConnected: Bool { get }
    var mtu: Int { get }
    var protocolVersion: Int { get }
    func send(_ message: NiuBLEProjectionMessage) throws
}

/// Optional small UI boundary. A real System Connected or matched GATT service is
/// never business-ready; only an explicitly supplied authorized session maps to
/// `.ready`. The local loopback never uses this to imply authorization.
public enum NiuBLEControllerPhase: Equatable, Sendable {
    case idle
    case connecting
    case systemConnected
    case serviceDetected
    case disconnected
    case error
}

public enum NiuBLEControllerState: Equatable, Sendable {
    case idle
    case connecting
    case systemConnected
    case serviceDetectedWaitingForAuthorizedSession
    case ready
    case disconnected
    case error

    public var title: String {
        switch self {
        case .idle: return "空闲"
        case .connecting: return "正在连接"
        case .systemConnected: return "系统已连接"
        case .serviceDetectedWaitingForAuthorizedSession: return "服务已发现，等待已授权车辆会话"
        case .ready: return "已授权会话就绪"
        case .disconnected: return "已断开"
        case .error: return "连接错误"
        }
    }
}

public enum NiuBLEControllerStateMapping {
    public static func state(for phase: NiuBLEControllerPhase,
                             authorizedSessionReady: Bool) -> NiuBLEControllerState {
        switch phase {
        case .idle: return .idle
        case .connecting: return .connecting
        case .systemConnected: return .systemConnected
        case .serviceDetected:
            return authorizedSessionReady ? .ready : .serviceDetectedWaitingForAuthorizedSession
        case .disconnected: return .disconnected
        case .error: return .error
        }
    }
}

/// An explicitly supplied ready session, if a future authorized adapter exists.
/// Identity is stable for one connection; readiness can drop to false on
/// timeout, disconnect or cancellation, which fails the sender closed.
/// Replies are delivered separately to `NiuBLEProjectionSender.receive`.
public protocol NiuBLEProjectionAuthorizedSession: AnyObject {
    var connectionGeneration: UInt32 { get }
    var isReady: Bool { get }
    var mtu: Int { get }
    var protocolVersion: Int { get }
    func send(_ message: NiuBLEProjectionMessage) throws
}

public final class NiuBLEProjectionAuthorizedSessionTransport: NiuBLEProjectionTransport {
    private let session: NiuBLEProjectionAuthorizedSession

    public init(session: NiuBLEProjectionAuthorizedSession) {
        self.session = session
    }

    public var sessionToken: UInt32 { session.connectionGeneration }
    public var isConnected: Bool { session.isReady }
    public var mtu: Int { session.mtu }
    public var protocolVersion: Int { session.protocolVersion }

    public func send(_ message: NiuBLEProjectionMessage) throws {
        try session.send(message)
    }
}

/// An explicitly injected, already-authorized navigation-only channel. There is
/// no default provider, no generic byte-send API, and no packet builder here.
/// Implementations must own real device/connection identity and a verified
/// navigation-only encoder.
protocol NiuBLEProjectionNavigationChannel: AnyObject {
    var connectionGeneration: UInt32 { get }
    var isReady: Bool { get }
    var protocolVersion: Int { get }
    /// Negotiated ATT MTU supplied by the authorized adapter; never inferred
    /// from the observed write limit.
    var mtu: Int { get }
    /// `maximumWriteValueLength(for: .withResponse)` observed at bind time.
    var maximumWriteLength: Int { get }
    /// Encode one semantic navigation message with the injected authorized codec.
    func encodeNavigationFrame(_ message: NiuBLEProjectionMessage) throws -> Data
    /// Start exactly one acknowledged characteristic write. The completion must
    /// be called exactly once, from any queue.
    func writeNavigationFrame(_ frame: Data, completion: @escaping (Result<Void, Error>) -> Void)
}

enum NiuBLEProjectionNavigationTransportError: Error, Equatable, CustomStringConvertible {
    case staleConnection
    case notReady
    case invalidFrame
    case writeLimitExceeded(limit: Int)
    case queueFull
    case timedOut
    case writeFailed
    case closed

    var description: String {
        switch self {
        case .staleConnection: return "navigation connection generation changed"
        case .notReady: return "authorized navigation channel is not ready"
        case .invalidFrame: return "authorized encoder produced an empty frame"
        case .writeLimitExceeded(let limit): return "frame exceeds observed write limit \(limit)"
        case .queueFull: return "navigation write queue is full"
        case .timedOut: return "navigation write timed out"
        case .writeFailed: return "navigation write failed"
        case .closed: return "navigation transport is closed"
        }
    }
}

/// Small internal transport for a future authorized navigation-only adapter.
/// It serializes acknowledged writes, binds to the live connection generation,
/// checks the observed write limit, fails closed on timeout or disconnect, and
/// only forwards ephemeral notifications for the active generation. It is never
/// constructed by the app UI and has no default channel or encoder.
final class NiuBLEProjectionNavigationTransport: NiuBLEProjectionTransport {
    enum State: Equatable {
        case idle
        case writing
        case failed(NiuBLEProjectionNavigationTransportError)
        case closed
    }

    private let channel: NiuBLEProjectionNavigationChannel
    private let boundGeneration: UInt32
    private let boundMaximumWriteLength: Int
    private let timeout: TimeInterval
    private let maximumQueuedFrames: Int
    private let lock = NSLock()
    private let timeoutQueue = DispatchQueue(label: "carkit.niu.navigation.timeout")
    private var pendingFrames: [Data] = []
    private var writeInFlight = false
    private var writeToken: UInt64 = 0
    private var currentState: State = .idle
    private var notificationObserver: ((Data) -> Void)?

    init(channel: NiuBLEProjectionNavigationChannel,
         timeout: TimeInterval = 5,
         maximumQueuedFrames: Int = 256) {
        precondition(timeout > 0 && timeout.isFinite)
        precondition(maximumQueuedFrames > 0)
        self.channel = channel
        self.boundGeneration = channel.connectionGeneration
        self.boundMaximumWriteLength = channel.maximumWriteLength
        self.timeout = timeout
        self.maximumQueuedFrames = maximumQueuedFrames
    }

    var sessionToken: UInt32 { boundGeneration }
    var mtu: Int { channel.mtu }
    var protocolVersion: Int { channel.protocolVersion }
    var observedMaximumWriteLength: Int { boundMaximumWriteLength }

    var isConnected: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isHealthyLocked()
    }

    var state: State {
        lock.lock()
        defer { lock.unlock() }
        return currentState
    }

    var pendingWriteCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return pendingFrames.count
    }

    func setNotificationObserver(_ observer: ((Data) -> Void)?) {
        lock.lock()
        notificationObserver = observer
        lock.unlock()
    }

    func send(_ message: NiuBLEProjectionMessage) throws {
        let frame = try channel.encodeNavigationFrame(message)
        guard !frame.isEmpty else {
            throw NiuBLEProjectionNavigationTransportError.invalidFrame
        }

        var startWrite = false
        lock.lock()
        switch currentState {
        case .closed:
            lock.unlock()
            throw NiuBLEProjectionNavigationTransportError.closed
        case .failed(let error):
            lock.unlock()
            throw error
        case .idle, .writing:
            break
        }
        guard channel.isReady, channel.connectionGeneration == boundGeneration else {
            let error = NiuBLEProjectionNavigationTransportError.staleConnection
            failLocked(error)
            lock.unlock()
            throw error
        }
        let writeLimit = min(boundMaximumWriteLength, channel.maximumWriteLength)
        guard writeLimit > 0, frame.count <= writeLimit else {
            let error = NiuBLEProjectionNavigationTransportError.writeLimitExceeded(
                limit: max(0, writeLimit)
            )
            failLocked(error)
            lock.unlock()
            throw error
        }
        guard pendingFrames.count < maximumQueuedFrames else {
            let error = NiuBLEProjectionNavigationTransportError.queueFull
            failLocked(error)
            lock.unlock()
            throw error
        }
        pendingFrames.append(frame)
        startWrite = !writeInFlight
        lock.unlock()

        if startWrite {
            startNextWrite()
        }
    }

    /// Only a notification carrying the bound, live generation reaches the
    /// observer. The payload is not parsed or promoted to a semantic ACK here.
    func deliverNotification(_ data: Data, generation: UInt32) {
        lock.lock()
        guard generation == boundGeneration,
              isHealthyLocked(),
              let observer = notificationObserver else {
            lock.unlock()
            return
        }
        lock.unlock()
        observer(data)
    }

    func invalidate() {
        lock.lock()
        currentState = .closed
        writeInFlight = false
        pendingFrames.removeAll()
        notificationObserver = nil
        lock.unlock()
    }

    private func isHealthyLocked() -> Bool {
        switch currentState {
        case .closed, .failed:
            return false
        case .idle, .writing:
            return channel.isReady && channel.connectionGeneration == boundGeneration
        }
    }

    private func failLocked(_ error: NiuBLEProjectionNavigationTransportError) {
        currentState = .failed(error)
        writeInFlight = false
        pendingFrames.removeAll()
    }

    private func startNextWrite() {
        var frame: Data?
        var token: UInt64 = 0
        lock.lock()
        guard !writeInFlight, !pendingFrames.isEmpty else {
            lock.unlock()
            return
        }
        switch currentState {
        case .closed, .failed:
            lock.unlock()
            return
        case .idle, .writing:
            break
        }
        guard channel.isReady, channel.connectionGeneration == boundGeneration else {
            failLocked(.staleConnection)
            lock.unlock()
            return
        }
        let writeLimit = min(boundMaximumWriteLength, channel.maximumWriteLength)
        guard writeLimit > 0, pendingFrames[0].count <= writeLimit else {
            failLocked(.writeLimitExceeded(limit: max(0, writeLimit)))
            lock.unlock()
            return
        }
        frame = pendingFrames.removeFirst()
        writeInFlight = true
        writeToken &+= 1
        token = writeToken
        currentState = .writing
        lock.unlock()

        guard let frame else { return }
        timeoutQueue.asyncAfter(deadline: .now() + timeout) { [weak self] in
            self?.timedOut(token: token)
        }
        channel.writeNavigationFrame(frame) { [weak self] result in
            self?.complete(token: token, result: result)
        }
    }

    private func complete(token: UInt64, result: Result<Void, Error>) {
        var continueWriting = false
        lock.lock()
        guard writeInFlight, writeToken == token else {
            lock.unlock()
            return
        }
        writeInFlight = false
        switch result {
        case .success:
            currentState = .idle
            continueWriting = !pendingFrames.isEmpty
        case .failure:
            failLocked(.writeFailed)
        }
        lock.unlock()
        if continueWriting {
            startNextWrite()
        }
    }

    private func timedOut(token: UInt64) {
        lock.lock()
        guard writeInFlight, writeToken == token else {
            lock.unlock()
            return
        }
        failLocked(.timedOut)
        lock.unlock()
    }
}

public struct NiuBLEProjectionConfiguration {
    public var minimumFileBytes: Int
    public var maximumFileBytes: Int
    public var chunkGroupSize: Int
    public var maxRetriesPerGroup: Int
    public var acknowledgementTimeout: TimeInterval
    public var checksum: NiuBLEProjectionChecksum
    /// Optional local semantic cap; nil preserves the transport-derived budget.
    public var maxPayloadBudget: Int?
    /// Exact payload budget already computed from the authorized task MTU
    /// (for example by `NiuAdaptiveNavigationImageProfile.usableBytes`). When set it
    /// replaces the legacy framing deduction instead of being capped by it, so
    /// the same overhead is never subtracted twice.
    public var explicitPayloadBudget: Int?

    public init(minimumFileBytes: Int = 2048,
                maximumFileBytes: Int = 256 * 1024,
                chunkGroupSize: Int = 30,
                maxRetriesPerGroup: Int = 3,
                acknowledgementTimeout: TimeInterval = 5,
                checksum: NiuBLEProjectionChecksum = .sum16,
                maxPayloadBudget: Int? = nil,
                explicitPayloadBudget: Int? = nil) {
        self.minimumFileBytes = minimumFileBytes
        self.maximumFileBytes = maximumFileBytes
        self.chunkGroupSize = chunkGroupSize
        self.maxRetriesPerGroup = maxRetriesPerGroup
        self.acknowledgementTimeout = acknowledgementTimeout
        self.checksum = checksum
        self.maxPayloadBudget = maxPayloadBudget
        self.explicitPayloadBudget = explicitPayloadBudget
    }
}

public enum NiuBLEProjectionSenderState: Equatable {
    case idle
    case awaitingAcknowledgement(expectedIndex: UInt16, attempt: Int)
    case completed
    case failed(NiuBLEProjectionError)
}

public final class NiuBLEProjectionSender {
    public let configuration: NiuBLEProjectionConfiguration
    public private(set) var state: NiuBLEProjectionSenderState = .idle
    public private(set) var jpegQuality: Double = 0.50
    public private(set) var confirmedThroughIndex: UInt16?
    public private(set) var lastTransferDescriptor: NiuBLEProjectionTransferDescriptor?

    private let transport: NiuBLEProjectionTransport
    private var boundSessionToken: UInt32?
    private var fileData = Data()
    private var payloadBudget = 0
    private var chunkCount = 0
    private var groupStart = 0
    private var expectedIndex: UInt16 = 0
    private var groupSentAt: TimeInterval = 0
    private var lastCompletedAt: TimeInterval?
    private var lastNow: TimeInterval?

    public init(transport: NiuBLEProjectionTransport,
                configuration: NiuBLEProjectionConfiguration = NiuBLEProjectionConfiguration()) throws {
        guard configuration.minimumFileBytes >= 0,
              configuration.maximumFileBytes >= configuration.minimumFileBytes,
              configuration.chunkGroupSize > 0,
              configuration.chunkGroupSize <= Int(UInt16.max),
              configuration.maxRetriesPerGroup >= 0,
              configuration.acknowledgementTimeout > 0,
              configuration.acknowledgementTimeout.isFinite,
              (configuration.maxPayloadBudget ?? 1) > 0,
              (configuration.explicitPayloadBudget ?? 1) > 0 else {
            throw NiuBLEProjectionError.invalidConfiguration
        }
        self.transport = transport
        self.configuration = configuration
    }

    public var isActive: Bool {
        if case .awaitingAcknowledgement = state { return true }
        return false
    }

    public func begin(fileData: Data,
                      width: UInt16,
                      height: UInt16,
                      speedKmh: Double?,
                      now: TimeInterval) throws {
        if isActive {
            throw NiuBLEProjectionError.busy
        }
        guard transport.isConnected else {
            throw NiuBLEProjectionError.notConnected
        }

        // Validate the caller's length before copying, then normalize slices to
        // a zero-based Data so every chunk range starts at index 0 regardless
        // of the caller's original startIndex.
        let inputByteCount = fileData.count
        guard inputByteCount > 0,
              inputByteCount >= configuration.minimumFileBytes else {
            throw NiuBLEProjectionError.fileTooSmall(inputByteCount)
        }
        guard inputByteCount <= configuration.maximumFileBytes else {
            throw NiuBLEProjectionError.fileTooLarge(inputByteCount)
        }
        guard inputByteCount <= Int(UInt32.max) else {
            throw NiuBLEProjectionError.fileTooLarge(inputByteCount)
        }
        let normalizedData = Data(fileData)
        let byteCount = normalizedData.count

        let metadata = try NiuBLEProjectionMetadata(width: width,
                                                    height: height,
                                                    byteLength: UInt32(byteCount))
        let budget: Int
        if let explicit = configuration.explicitPayloadBudget {
            // The caller already subtracted the authorized task-MTU overhead once.
            guard explicit > 0 else { throw NiuBLEProjectionError.invalidTransport }
            budget = explicit
        } else {
            let transportBudget = NiuBLEProjectionFraming.payloadBudget(mtu: transport.mtu,
                                                                        protocolVersion: transport.protocolVersion)
            budget = configuration.maxPayloadBudget.map { min($0, transportBudget) } ?? transportBudget
        }
        guard budget > 0 else {
            throw NiuBLEProjectionError.invalidTransport
        }
        let count = NiuBLEProjectionFraming.chunkCount(byteLength: byteCount,
                                                       payloadBudget: budget)
        guard count > 0, count <= Int(UInt16.max) else {
            throw NiuBLEProjectionError.tooManyChunks(count)
        }

        try record(now: now)
        if let lastCompletedAt = lastCompletedAt {
            let interval = NiuBLEProjectionPacing.interval(speedKmh: speedKmh)
            let elapsed = now - lastCompletedAt
            if elapsed < interval {
                throw NiuBLEProjectionError.pacingWait(remaining: interval - elapsed)
            }
        }

        let checksum = configuration.checksum
        let descriptor = NiuBLEProjectionTransferDescriptor(
            metadata: metadata,
            chunkCount: UInt16(count),
            payloadBudget: budget,
            checksumType: checksum.type,
            checksumValue: checksum.value(for: normalizedData)
        )

        self.boundSessionToken = transport.sessionToken
        self.fileData = normalizedData
        self.payloadBudget = budget
        self.chunkCount = count
        self.groupStart = 0
        self.expectedIndex = 0
        self.confirmedThroughIndex = nil
        self.lastTransferDescriptor = descriptor

        try emit(.transferStart(descriptor))
        try emit(.metadata(metadata))
        let firstEnd = min(configuration.chunkGroupSize, count) - 1
        try sendGroup(start: 0,
                      expectedIndex: UInt16(firstEnd),
                      attempt: 0,
                      now: now)
    }

    @discardableResult
    public func tick(now: TimeInterval) -> NiuBLEProjectionSenderState {
        guard isActive else { return state }
        if let error = currentSessionError() {
            fail(error)
            return state
        }
        do {
            try record(now: now)
        } catch {
            return state
        }
        guard case .awaitingAcknowledgement(let expected, let currentAttempt) = state else {
            return state
        }
        guard now - groupSentAt >= configuration.acknowledgementTimeout else {
            return state
        }
        guard currentAttempt < configuration.maxRetriesPerGroup else {
            fail(.acknowledgementTimeout(attempts: currentAttempt + 1))
            return state
        }
        do {
            try sendGroup(start: groupStart,
                          expectedIndex: expected,
                          attempt: currentAttempt + 1,
                          now: now)
        } catch {
            // emit() already marked the state failed.
        }
        return state
    }

    public func receive(_ acknowledgement: NiuBLEProjectionAcknowledgement,
                        now: TimeInterval) throws {
        guard isActive else {
            let error = NiuBLEProjectionError.unexpectedAcknowledgement(
                expected: expectedIndex,
                received: acknowledgement.confirmedThroughIndex
            )
            fail(error)
            throw error
        }
        if let error = currentSessionError() {
            fail(error)
            throw error
        }
        guard let boundSessionToken = boundSessionToken else {
            let error = NiuBLEProjectionError.sessionNotBound
            fail(error)
            throw error
        }
        guard case .awaitingAcknowledgement(let expected, let currentAttempt) = state else {
            let error = NiuBLEProjectionError.unexpectedAcknowledgement(
                expected: expectedIndex,
                received: acknowledgement.confirmedThroughIndex
            )
            fail(error)
            throw error
        }
        guard acknowledgement.sessionToken == boundSessionToken else {
            let error = NiuBLEProjectionError.sessionMismatch(
                expected: boundSessionToken,
                received: acknowledgement.sessionToken
            )
            fail(error)
            throw error
        }
        guard acknowledgement.confirmedThroughIndex == expected else {
            let error: NiuBLEProjectionError
            if acknowledgement.confirmedThroughIndex < expected {
                error = .staleAcknowledgement(expected: expected,
                                              received: acknowledgement.confirmedThroughIndex)
            } else {
                error = .unexpectedAcknowledgement(expected: expected,
                                                   received: acknowledgement.confirmedThroughIndex)
            }
            fail(error)
            throw error
        }

        // Only a current, in-order ACK may advance the monotonic clock.
        try record(now: now)

        if !acknowledgement.missingIndices.isEmpty {
            let missing = acknowledgement.missingIndices
            let unique = Set(missing)
            let lower = groupStart
            let upper = Int(expected)
            guard missing.count <= 6,
                  unique.count == missing.count,
                  missing.allSatisfy({ Int($0) >= lower && Int($0) <= upper }) else {
                let error = NiuBLEProjectionError.invalidMissingIndices
                fail(error)
                throw error
            }
            guard currentAttempt < configuration.maxRetriesPerGroup else {
                let error = NiuBLEProjectionError.acknowledgementTimeout(attempts: currentAttempt + 1)
                fail(error)
                throw error
            }
            try sendMissingChunks(missing.sorted(),
                                  expectedIndex: expected,
                                  attempt: currentAttempt + 1,
                                  now: now)
            return
        }

        confirmedThroughIndex = acknowledgement.confirmedThroughIndex
        if Int(acknowledgement.confirmedThroughIndex) >= chunkCount - 1 {
            complete(now: now)
            return
        }

        let nextStart = Int(acknowledgement.confirmedThroughIndex) + 1
        let nextEnd = min(nextStart + configuration.chunkGroupSize - 1, chunkCount - 1)
        try sendGroup(start: nextStart,
                      expectedIndex: UInt16(nextEnd),
                      attempt: 0,
                      now: now)
    }

    // A new sender session resets the quality ramp to 0.50.
    public func restart() {
        state = .idle
        jpegQuality = 0.50
        confirmedThroughIndex = nil
        lastTransferDescriptor = nil
        boundSessionToken = nil
        fileData = Data()
        payloadBudget = 0
        chunkCount = 0
        groupStart = 0
        expectedIndex = 0
        groupSentAt = 0
        lastCompletedAt = nil
        lastNow = nil
    }

    #if canImport(UIKit)
    // Renders and encodes with the current quality step. The caller still owns
    // the decision to hand the bytes to an authorized transport.
    public func prepareJPEG(from image: UIImage) -> Data? {
        return NiuBLEProjectionImageRenderer.renderJPEG(image, quality: jpegQuality)
    }
    #endif

    private func sendGroup(start: Int,
                           expectedIndex: UInt16,
                           attempt: Int,
                           now: TimeInterval) throws {
        if let error = currentSessionError() {
            fail(error)
            throw error
        }
        guard chunkCount > 0, start >= 0, start < chunkCount else {
            let error = NiuBLEProjectionError.invalidMetadata
            fail(error)
            throw error
        }
        let end = Int(expectedIndex)
        guard end >= start, end < chunkCount else {
            let error = NiuBLEProjectionError.invalidMetadata
            fail(error)
            throw error
        }
        for index in start...end {
            let lower = index * payloadBudget
            let upper = min(lower + payloadBudget, fileData.count)
            guard lower < upper else {
                let error = NiuBLEProjectionError.invalidMetadata
                fail(error)
                throw error
            }
            try emit(.dataChunk(index: UInt16(index),
                                payload: fileData.subdata(in: lower..<upper)))
        }

        // Enter the waiting state before emitting the confirm. A local peer may
        // deliver its ACK synchronously from inside send(), and that ACK must
        // be accepted without being overwritten when send() returns.
        self.groupStart = start
        self.expectedIndex = expectedIndex
        self.groupSentAt = now
        self.state = .awaitingAcknowledgement(expectedIndex: expectedIndex,
                                              attempt: attempt)
        try emit(.confirmRequest(throughIndex: expectedIndex))
    }

    private func sendMissingChunks(_ indices: [UInt16],
                                   expectedIndex: UInt16,
                                   attempt: Int,
                                   now: TimeInterval) throws {
        if let error = currentSessionError() {
            fail(error)
            throw error
        }
        for index in indices {
            let position = Int(index)
            guard position >= groupStart, position < chunkCount else {
                let error = NiuBLEProjectionError.invalidMissingIndices
                fail(error)
                throw error
            }
            let lower = position * payloadBudget
            let upper = min(lower + payloadBudget, fileData.count)
            guard lower < upper else {
                let error = NiuBLEProjectionError.invalidMetadata
                fail(error)
                throw error
            }
            try emit(.dataChunk(index: index, payload: fileData.subdata(in: lower..<upper)))
        }
        self.groupSentAt = now
        self.expectedIndex = expectedIndex
        self.state = .awaitingAcknowledgement(expectedIndex: expectedIndex, attempt: attempt)
        try emit(.confirmRequest(throughIndex: expectedIndex))
    }

    private func currentSessionError() -> NiuBLEProjectionError? {
        guard transport.isConnected else { return .disconnected }
        guard let boundSessionToken = boundSessionToken else { return .sessionNotBound }
        let current = transport.sessionToken
        guard current == boundSessionToken else {
            return .sessionMismatch(expected: boundSessionToken, received: current)
        }
        return nil
    }

    private func emit(_ message: NiuBLEProjectionMessage) throws {
        if let error = currentSessionError() {
            fail(error)
            throw error
        }
        do {
            try transport.send(message)
        } catch {
            let failure = NiuBLEProjectionError.transportFailure
            fail(failure)
            throw failure
        }
    }

    private func complete(now: TimeInterval) {
        state = .completed
        jpegQuality = 0.70
        lastCompletedAt = now
        boundSessionToken = nil
        fileData = Data()
    }

    private func fail(_ error: NiuBLEProjectionError) {
        state = .failed(error)
        boundSessionToken = nil
        fileData = Data()
    }

    private func record(now: TimeInterval) throws {
        guard now.isFinite else {
            let error = NiuBLEProjectionError.invalidTime
            fail(error)
            throw error
        }
        if let lastNow = lastNow, now < lastNow {
            let error = NiuBLEProjectionError.nonMonotonicTime
            fail(error)
            throw error
        }
        lastNow = now
    }
}

public struct NiuBLEProjectionLoopbackResult: Equatable {
    public let completed: Bool
    public let integrityVerified: Bool
    public let byteCount: Int
    public let chunkCount: Int
    public let ackGroupCount: Int
    public let retransmissionCount: Int
    public let simulatedDropIndex: UInt16?
    public let payloadBudget: Int
    public let error: NiuBLEProjectionError?
    public let fileInfoVerified: Bool
    public let decodedAcknowledgementCount: Int

    public init(completed: Bool,
                integrityVerified: Bool,
                byteCount: Int,
                chunkCount: Int,
                ackGroupCount: Int,
                retransmissionCount: Int,
                simulatedDropIndex: UInt16?,
                payloadBudget: Int,
                error: NiuBLEProjectionError?,
                fileInfoVerified: Bool = false,
                decodedAcknowledgementCount: Int = 0) {
        self.completed = completed
        self.integrityVerified = integrityVerified
        self.byteCount = byteCount
        self.chunkCount = chunkCount
        self.ackGroupCount = ackGroupCount
        self.retransmissionCount = retransmissionCount
        self.simulatedDropIndex = simulatedDropIndex
        self.payloadBudget = payloadBudget
        self.error = error
        self.fileInfoVerified = fileInfoVerified
        self.decodedAcknowledgementCount = decodedAcknowledgementCount
    }
}

/// Independent local receiver. It only consumes semantic messages from the
/// sender in memory and never touches a radio or vehicle.
final class NiuBLEProjectionLoopbackPeer: NiuBLEProjectionTransport {
    var sessionToken: UInt32
    var isConnected = true
    var mtu: Int
    var protocolVersion: Int

    private let expectedData: Data
    private let simulateDropAt: UInt16?
    private var descriptor: NiuBLEProjectionTransferDescriptor?
    private var metadata: NiuBLEProjectionMetadata?
    private var chunks: [UInt16: Data] = [:]
    private var seenIndices: Set<UInt16> = []
    private struct PendingAcknowledgement {
        let data: Data
        let throughIndex: UInt16
        let group: ClosedRange<UInt16>
    }

    private var confirmedThrough: Int?
    private var dropped = false
    private var acknowledgementPackets: [PendingAcknowledgement] = []

    private(set) var ackGroupCount = 0
    private(set) var retransmissionCount = 0
    private(set) var simulatedDropIndex: UInt16?
    private(set) var protocolViolation: String?
    private(set) var navigationFileInfo: NiuBLEProjectionFileInfo?
    private(set) var fileInfoVerified = false
    private(set) var decodedAcknowledgementCount = 0

    init(sessionToken: UInt32 = 0x4E49_5501,
         mtu: Int,
         protocolVersion: Int,
         expectedData: Data,
         simulateDropAt: UInt16?) {
        self.sessionToken = sessionToken
        self.mtu = mtu
        self.protocolVersion = protocolVersion
        self.expectedData = expectedData
        self.simulateDropAt = simulateDropAt
    }

    /// The loopback stores encoded INNER ACK bytes, not pre-built semantic ACKs.
    /// Each pop decodes the verified data field before handing it to the sender.
    func popAcknowledgement() -> NiuBLEProjectionAcknowledgement? {
        guard !acknowledgementPackets.isEmpty else { return nil }
        let packet = acknowledgementPackets.removeFirst()
        do {
            let decoded = try NiuBLEProjectionInnerAckCodec.decode(
                packet.data,
                expectedEchoedIndex: UInt32(packet.throughIndex),
                group: packet.group
            )
            decodedAcknowledgementCount += 1
            return decoded.semanticAcknowledgement(
                sessionToken: sessionToken,
                confirmedThroughIndex: packet.throughIndex
            )
        } catch let error as NiuBLEProjectionInnerAckError {
            protocolViolation = "INNER ACK decode failed: \(error)"
            acknowledgementPackets.removeAll()
            return nil
        } catch {
            protocolViolation = "INNER ACK decode failed"
            acknowledgementPackets.removeAll()
            return nil
        }
    }

    var transferDescriptor: NiuBLEProjectionTransferDescriptor? { descriptor }

    func send(_ message: NiuBLEProjectionMessage) throws {
        switch message {
        case .transferStart(let value):
            descriptor = value
            metadata = value.metadata
            chunks.removeAll()
            seenIndices.removeAll()
            confirmedThrough = nil
            dropped = false
            acknowledgementPackets.removeAll()
            ackGroupCount = 0
            retransmissionCount = 0
            simulatedDropIndex = nil
            protocolViolation = nil
            decodedAcknowledgementCount = 0
            navigationFileInfo = NiuBLEProjectionFileInfo(encoded: value.fileInfo.encoded)
            fileInfoVerified = navigationFileInfo == value.fileInfo
            if !fileInfoVerified {
                protocolViolation = "canonical navigation file info did not round-trip"
            }
        case .metadata(let value):
            guard let descriptor else {
                protocolViolation = "metadata before transfer start"
                return
            }
            guard value == descriptor.metadata else {
                protocolViolation = "metadata does not match transfer start"
                return
            }
            guard NiuBLEProjectionFileInfo(metadata: value) == navigationFileInfo else {
                protocolViolation = "metadata does not match navigation file info"
                return
            }
            metadata = value
        case .dataChunk(let index, let payload):
            guard let descriptor, metadata != nil else {
                protocolViolation = "chunk before transfer metadata"
                return
            }
            guard Int(index) < Int(descriptor.chunkCount) else {
                protocolViolation = "chunk \(index) outside descriptor"
                return
            }
            guard !payload.isEmpty, payload.count <= descriptor.payloadBudget else {
                protocolViolation = "chunk \(index) has invalid length \(payload.count)"
                return
            }
            if seenIndices.contains(index) {
                retransmissionCount += 1
            } else {
                seenIndices.insert(index)
            }
            if simulateDropAt == index, !dropped {
                dropped = true
                simulatedDropIndex = index
                return
            }
            chunks[index] = payload
        case .confirmRequest(let throughIndex):
            guard let descriptor, metadata != nil else {
                protocolViolation = "confirm before transfer start"
                return
            }
            let lastIndex = descriptor.chunkCount - 1
            guard throughIndex <= lastIndex else {
                protocolViolation = "confirm \(throughIndex) outside descriptor"
                return
            }
            let start = (confirmedThrough ?? -1) + 1
            guard Int(throughIndex) >= start else {
                protocolViolation = "stale confirm \(throughIndex)"
                return
            }
            var missing: [UInt16] = []
            for index in start...Int(throughIndex) where chunks[UInt16(index)] == nil {
                missing.append(UInt16(index))
            }
            guard missing.count <= 6 else {
                protocolViolation = "missing list exceeds 6"
                return
            }
            if missing.isEmpty {
                ackGroupCount += 1
                confirmedThrough = Int(throughIndex)
            }
            do {
                let packet = try NiuBLEProjectionInnerAckCodec.encode(
                    echoedIndex: UInt32(throughIndex),
                    status: missing.isEmpty ? .success : .missing,
                    missingIndices: missing
                )
                acknowledgementPackets.append(PendingAcknowledgement(
                    data: packet,
                    throughIndex: throughIndex,
                    group: UInt16(start)...throughIndex
                ))
            } catch {
                protocolViolation = "INNER ACK encode failed"
            }
        }
    }

    func reassembledMatchesExpected() -> Bool {
        guard let descriptor, let metadata,
              confirmedThrough == Int(descriptor.chunkCount) - 1,
              metadata.byteLength == UInt32(expectedData.count) else { return false }
        var output = Data()
        for index in 0..<Int(descriptor.chunkCount) {
            guard let chunk = chunks[UInt16(index)] else { return false }
            output.append(chunk)
        }
        return output == expectedData
    }
}

public enum NiuBLEProjectionLoopback {
    public static let maximumFileBytes = 2 * 1024 * 1024
    public static let maximumSteps = Int(UInt16.max) + 8

    public static func run(fileData: Data,
                           width: UInt16,
                           height: UInt16,
                           mtu: Int,
                           protocolVersion: Int,
                           minimumFileBytes: Int,
                           payloadLimit: Int?,
                           chunkGroupSize: Int,
                           busyTimeout: TimeInterval,
                           simulateDropAt: UInt16? = nil) -> NiuBLEProjectionLoopbackResult {
        let peer = NiuBLEProjectionLoopbackPeer(mtu: mtu,
                                                protocolVersion: protocolVersion,
                                                expectedData: fileData,
                                                simulateDropAt: simulateDropAt)
        let configuration = NiuBLEProjectionConfiguration(
            minimumFileBytes: minimumFileBytes,
            maximumFileBytes: maximumFileBytes,
            chunkGroupSize: chunkGroupSize,
            maxRetriesPerGroup: 3,
            acknowledgementTimeout: max(0.1, busyTimeout),
            maxPayloadBudget: payloadLimit.flatMap { $0 > 0 ? $0 : nil }
        )
        return execute(peer: peer,
                       configuration: configuration,
                       fileData: fileData,
                       width: width,
                       height: height,
                       busyTimeout: busyTimeout)
    }

    /// Offline loopback with the adaptive navigation profile: the same prepared JPEG,
    /// the same task-MTU-derived payload budget, 30-chunk groups plus the last
    /// partial group, and the existing ACK/missing-chunk handling.
    public static func run(profile: NiuAdaptiveNavigationImageProfile,
                           image: NiuBLEPreparedNavigationImage,
                           mtuSize: Int,
                           protocolVersion: Int,
                           simulateDropAt: UInt16? = nil) -> NiuBLEProjectionLoopbackResult {
        guard profile.isValid, image.isValid,
              let usable = profile.usableBytes(mtuSize: mtuSize, protocolVersion: protocolVersion),
              let width = UInt16(exactly: image.width),
              let height = UInt16(exactly: image.height) else {
            return NiuBLEProjectionLoopbackResult(
                completed: false, integrityVerified: false, byteCount: image.byteCount,
                chunkCount: 0, ackGroupCount: 0, retransmissionCount: 0,
                simulatedDropIndex: nil, payloadBudget: 0, error: .invalidTransport
            )
        }
        let peer = NiuBLEProjectionLoopbackPeer(mtu: mtuSize,
                                                protocolVersion: protocolVersion,
                                                expectedData: image.jpegData,
                                                simulateDropAt: simulateDropAt)
        let configuration = NiuBLEProjectionConfiguration(
            minimumFileBytes: 0,
            maximumFileBytes: max(maximumFileBytes, image.byteCount),
            chunkGroupSize: profile.chunkGroupSize,
            maxRetriesPerGroup: 3,
            acknowledgementTimeout: 5,
            maxPayloadBudget: nil,
            explicitPayloadBudget: usable
        )
        return execute(peer: peer,
                       configuration: configuration,
                       fileData: image.jpegData,
                       width: width,
                       height: height,
                       busyTimeout: 5)
    }

    private static func execute(peer: NiuBLEProjectionLoopbackPeer,
                                configuration: NiuBLEProjectionConfiguration,
                                fileData: Data,
                                width: UInt16,
                                height: UInt16,
                                busyTimeout: TimeInterval) -> NiuBLEProjectionLoopbackResult {
        var loopbackError: NiuBLEProjectionError?
        let sender: NiuBLEProjectionSender
        do {
            sender = try NiuBLEProjectionSender(transport: peer, configuration: configuration)
        } catch let known as NiuBLEProjectionError {
            return NiuBLEProjectionLoopbackResult(
                completed: false, integrityVerified: false, byteCount: fileData.count,
                chunkCount: 0, ackGroupCount: 0, retransmissionCount: 0,
                simulatedDropIndex: nil, payloadBudget: 0, error: known
            )
        } catch {
            return NiuBLEProjectionLoopbackResult(
                completed: false, integrityVerified: false, byteCount: fileData.count,
                chunkCount: 0, ackGroupCount: 0, retransmissionCount: 0,
                simulatedDropIndex: nil, payloadBudget: 0, error: .invalidConfiguration
            )
        }

        var now: TimeInterval = 0
        var steps = 0
        do {
            try sender.begin(fileData: fileData,
                             width: width,
                             height: height,
                             speedKmh: nil,
                             now: now)
            while sender.isActive, steps < maximumSteps {
                while sender.isActive {
                    guard steps < maximumSteps,
                          let ack = peer.popAcknowledgement() else { break }
                    do {
                        try sender.receive(ack, now: now)
                    } catch let known as NiuBLEProjectionError {
                        loopbackError = known
                        break
                    } catch {
                        loopbackError = .transportFailure
                        break
                    }
                    steps += 1
                }
                if sender.isActive {
                    now += max(0.1, busyTimeout)
                    _ = sender.tick(now: now)
                }
                steps += 1
            }
        } catch let known as NiuBLEProjectionError {
            loopbackError = known
        } catch {
            loopbackError = .transportFailure
        }

        if case .failed(let known) = sender.state {
            loopbackError = known
        }
        let integrity = peer.reassembledMatchesExpected()
        return NiuBLEProjectionLoopbackResult(
            completed: sender.state == .completed,
            integrityVerified: integrity,
            byteCount: fileData.count,
            chunkCount: Int(peer.transferDescriptor?.chunkCount ?? sender.lastTransferDescriptor?.chunkCount ?? 0),
            ackGroupCount: peer.ackGroupCount,
            retransmissionCount: peer.retransmissionCount,
            simulatedDropIndex: peer.simulatedDropIndex,
            payloadBudget: peer.transferDescriptor?.payloadBudget ?? 0,
            error: loopbackError,
            fileInfoVerified: peer.fileInfoVerified,
            decodedAcknowledgementCount: peer.decodedAcknowledgementCount
        )
    }
}

/// Saved adaptive navigation-image transfer profile.
///
/// The payload budget comes from the authorized session's negotiated task MTU,
/// not from `maximumWriteValueLength` and not from the legacy framing estimate:
/// v10/v20 subtract 16, v2.1 subtracts 20. The old notification deduction must
/// not be applied a second time, so a profile-built sender receives the exact
/// budget through `explicitPayloadBudget`.
public struct NiuAdaptiveNavigationImageProfile: Equatable, Sendable {
    public static let defaultWidth = 345
    public static let defaultHeight = 255
    /// First or one-shot image starts here; later images start at .60.
    public static let firstImageQuality = 0.40
    public static let subsequentImageQuality = 0.60
    /// Hard cap for one prepared navigation image.
    public static let maximumImageBytes = 9 * 1024
    public static let minimumImageQuality = 0.01
    public static let maximumQualityIterations = 10
    public static let defaultChunkGroupSize = 30
    public static let defaultMaximumFileBytes = maximumImageBytes
    public static let supportedProtocolVersions = [10, 20, 21]
    /// Task-MTU overhead for the legacy v10/v20 JPEG chunk frame.
    public static let legacyOverhead = 16
    /// Task-MTU overhead for the v2.1 JPEG chunk envelope.
    public static let v21Overhead = 20
    /// Frame-size caps so a user limit can never build an oversized frame.
    public static let legacyMaximumPayload = 504
    public static let v21MaximumPayload = 497
    public static let minimumSide = 32
    public static let maximumSide = 1024

    public var width: Int
    public var height: Int
    public var centerCrop: Bool
    public var chunkGroupSize: Int
    public var maximumFileBytes: Int
    /// 0 keeps the task-MTU budget; a positive value caps it; negative is invalid.
    public var userPayloadLimit: Int

    public init(width: Int = NiuAdaptiveNavigationImageProfile.defaultWidth,
                height: Int = NiuAdaptiveNavigationImageProfile.defaultHeight,
                centerCrop: Bool = true,
                chunkGroupSize: Int = NiuAdaptiveNavigationImageProfile.defaultChunkGroupSize,
                maximumFileBytes: Int = NiuAdaptiveNavigationImageProfile.defaultMaximumFileBytes,
                userPayloadLimit: Int = 0) {
        self.width = width
        self.height = height
        self.centerCrop = centerCrop
        self.chunkGroupSize = chunkGroupSize
        self.maximumFileBytes = maximumFileBytes
        self.userPayloadLimit = userPayloadLimit
    }

    public var isValid: Bool {
        (Self.minimumSide...Self.maximumSide).contains(width)
            && (Self.minimumSide...Self.maximumSide).contains(height)
            && (1...255).contains(chunkGroupSize)
            && maximumFileBytes > 0
            && maximumFileBytes <= Self.maximumImageBytes
            && userPayloadLimit >= 0
    }

    private static let widthKey = "niuAdaptiveNavigation.image.width"
    private static let heightKey = "niuAdaptiveNavigation.image.height"
    private static let centerCropKey = "niuAdaptiveNavigation.image.centerCrop"
    private static let groupSizeKey = "niuAdaptiveNavigation.image.groupSize"
    private static let maximumFileBytesKey = "niuAdaptiveNavigation.image.maximumFileBytes"
    private static let userPayloadLimitKey = "niuAdaptiveNavigation.image.userPayloadLimit"

    public static func load(defaults: UserDefaults = .standard) -> NiuAdaptiveNavigationImageProfile {
        var profile = NiuAdaptiveNavigationImageProfile()
        if let value = (defaults.object(forKey: widthKey) as? NSNumber)?.intValue { profile.width = value }
        if let value = (defaults.object(forKey: heightKey) as? NSNumber)?.intValue { profile.height = value }
        if defaults.object(forKey: centerCropKey) != nil {
            profile.centerCrop = defaults.bool(forKey: centerCropKey)
        }
        if let value = (defaults.object(forKey: groupSizeKey) as? NSNumber)?.intValue { profile.chunkGroupSize = value }
        if let value = (defaults.object(forKey: maximumFileBytesKey) as? NSNumber)?.intValue {
            profile.maximumFileBytes = value
        }
        if let value = (defaults.object(forKey: userPayloadLimitKey) as? NSNumber)?.intValue {
            profile.userPayloadLimit = max(0, value)
        }
        guard profile.isValid else {
            clear(defaults: defaults)
            return NiuAdaptiveNavigationImageProfile()
        }
        return profile
    }

    public func save(defaults: UserDefaults = .standard) {
        defaults.set(width, forKey: Self.widthKey)
        defaults.set(height, forKey: Self.heightKey)
        defaults.set(centerCrop, forKey: Self.centerCropKey)
        defaults.set(chunkGroupSize, forKey: Self.groupSizeKey)
        defaults.set(maximumFileBytes, forKey: Self.maximumFileBytesKey)
        defaults.set(userPayloadLimit, forKey: Self.userPayloadLimitKey)
    }

    public static func clear(defaults: UserDefaults = .standard) {
        for key in [widthKey, heightKey, centerCropKey, groupSizeKey,
                    maximumFileBytesKey, userPayloadLimitKey] {
            defaults.removeObject(forKey: key)
        }
    }

    /// Exact usable JPEG bytes per chunk. Returns nil for a nonpositive budget or
    /// an unsupported protocol, so callers fail closed instead of sending.
    public static func usableBytes(mtuSize: Int,
                                   protocolVersion: Int,
                                   userLimit: Int = 0) -> Int? {
        guard mtuSize > 0, supportedProtocolVersions.contains(protocolVersion) else { return nil }
        let overhead = protocolVersion >= 21 ? v21Overhead : legacyOverhead
        let frameCap = protocolVersion >= 21 ? v21MaximumPayload : legacyMaximumPayload
        let budget = min(mtuSize - overhead, frameCap)
        guard budget > 0 else { return nil }
        if userLimit < 0 { return nil }
        if userLimit > 0 { return min(userLimit, budget) }
        return budget
    }

    public func usableBytes(mtuSize: Int, protocolVersion: Int) -> Int? {
        Self.usableBytes(mtuSize: mtuSize,
                         protocolVersion: protocolVersion,
                         userLimit: userPayloadLimit)
    }

    public func chunkCount(byteLength: Int, mtuSize: Int, protocolVersion: Int) -> Int? {
        guard byteLength > 0,
              let budget = usableBytes(mtuSize: mtuSize, protocolVersion: protocolVersion) else {
            return nil
        }
        return NiuBLEProjectionFraming.chunkCount(byteLength: byteLength, payloadBudget: budget)
    }

    /// 30 chunks per group plus the final partial group.
    public func acknowledgementGroupCount(chunkCount: Int) -> Int {
        guard chunkCount > 0, chunkGroupSize > 0 else { return 0 }
        return (chunkCount + chunkGroupSize - 1) / chunkGroupSize
    }

    public func configuration(mtuSize: Int,
                              protocolVersion: Int,
                              acknowledgementTimeout: TimeInterval = 5) throws -> NiuBLEProjectionConfiguration {
        guard isValid,
              let usable = usableBytes(mtuSize: mtuSize, protocolVersion: protocolVersion) else {
            throw NiuBLEProjectionError.invalidTransport
        }
        return NiuBLEProjectionConfiguration(
            minimumFileBytes: 0,
            maximumFileBytes: max(1, maximumFileBytes),
            chunkGroupSize: chunkGroupSize,
            maxRetriesPerGroup: 3,
            acknowledgementTimeout: max(0.2, acknowledgementTimeout),
            checksum: .sum16,
            maxPayloadBudget: nil,
            explicitPayloadBudget: usable
        )
    }
}

/// Deterministic JPEG quality search for the adaptive navigation profile.
///
/// The encoder is injected so tests can verify the search without a device or
/// UIKit. The highest fitting quality is retained; at most `maximumIterations`
/// attempts are made, then one explicit minimum-quality fallback decides
/// between success and a typed failure. No oversized JPEG is returned.
public enum NiuAdaptiveJPEGEncodeResult: Equatable, Sendable {
    case encoded(Data, quality: Double, iterations: Int)
    case failed(iterations: Int, lastBytes: Int)
}

public enum NiuAdaptiveNavigationJPEG {
    public static func encode(maximumBytes: Int,
                              initialQuality: Double,
                              maximumIterations: Int = NiuAdaptiveNavigationImageProfile.maximumQualityIterations,
                              minimumQuality: Double = NiuAdaptiveNavigationImageProfile.minimumImageQuality,
                              encoder: (Double) -> Data?) -> NiuAdaptiveJPEGEncodeResult {
        guard maximumBytes > 0, maximumIterations > 0 else {
            return .failed(iterations: 0, lastBytes: 0)
        }
        let floor = min(max(minimumQuality, 0.01), 1)
        var high = min(max(initialQuality, floor), 1.0)
        var low = floor
        var best: (data: Data, quality: Double)?
        var lastBytes = 0
        var iterations = 0

        func attempt(_ quality: Double) -> Bool {
            iterations += 1
            guard let data = encoder(quality) else { return false }
            lastBytes = data.count
            guard data.count <= maximumBytes else { return false }
            if best == nil || quality > (best?.quality ?? 0) {
                best = (data, quality)
            }
            return true
        }

        // The initial quality is the preferred "highest" candidate.
        if !attempt(high) {
            while iterations < maximumIterations {
                let gap = high - low
                guard gap > 0.005 else { break }
                let mid = (low + high) / 2
                if attempt(mid) {
                    low = mid
                } else {
                    high = mid
                }
            }
        }

        if best == nil {
            // Explicit final fallback at the documented minimum quality.
            _ = attempt(floor)
        }

        if let best {
            return .encoded(best.data, quality: best.quality, iterations: iterations)
        }
        return .failed(iterations: iterations, lastBytes: lastBytes)
    }
}

/// Typed, already-decoded `db_app_cmd` values for the NIU magic wheel.
///
/// Only a provider that owns the authorized vehicle session may decode the
/// command; this module never parses raw packets, GATT bytes or offsets.
public enum NiuWheelProtocol: String, Equatable, Sendable {
    case dbPngV3 = "DB_PNG_V3"
    case dbPngV4 = "DB_PNG_V4"

    public var title: String { rawValue }
}

public struct NiuWheelDecodedCommand: Equatable, Sendable {
    public let source: NiuWheelProtocol
    /// Semantically decoded `db_app_cmd`: 1 = zoom out (缩小), 2 = zoom in (放大).
    public let appCommand: Int

    public init(source: NiuWheelProtocol, appCommand: Int) {
        self.source = source
        self.appCommand = appCommand
    }
}

public enum NiuWheelRotation: Int, Equatable, Sendable {
    case zoomOut = 1
    case zoomIn = 2

    public var title: String {
        switch self {
        case .zoomOut: return "缩小"
        case .zoomIn: return "放大"
        }
    }
}

/// Neutral navigation direction; the app maps it to CarPlay knobPrevious/knobNext.
public enum NiuWheelDirection: Equatable, Sendable {
    case previous
    case next

    public var title: String {
        switch self {
        case .previous: return "上一项"
        case .next: return "下一项"
        }
    }
}

public enum NiuWheelDispatchSource: Equatable, Sendable {
    case vehicle
    /// Explicitly labelled manual control on this device; never a vehicle event.
    case localTest
}

public enum NiuWheelHandling: Equatable, Sendable {
    case disabled
    case noBusinessSession
    /// Press/hold and every other command value are ignored.
    case ignoredNonRotation
    case rotated(direction: NiuWheelDirection, source: NiuWheelDispatchSource)
}

public struct NiuWheelSettings: Equatable, Sendable {
    /// NIU head-unit output menu id; the wheel switch is stored per output and
    /// shared with the existing handlebar key page.
    public static let niuOutputIdentifier = 63

    /// Keys used by the existing 车把按键（实验） page for the same NIU output.
    public static func enabledKey(output: Int = niuOutputIdentifier) -> String {
        "handlebarBluetooth.\(output).wheel"
    }

    public static func invertKey(output: Int = niuOutputIdentifier) -> String {
        "handlebarBluetooth.\(output).wheelInvert"
    }

    public var enabled: Bool
    public var invert: Bool

    public init(enabled: Bool = false, invert: Bool = false) {
        self.enabled = enabled
        self.invert = invert
    }

    public static func load(defaults: UserDefaults = .standard,
                            output: Int = niuOutputIdentifier) -> NiuWheelSettings {
        var settings = NiuWheelSettings()
        if defaults.object(forKey: enabledKey(output: output)) != nil {
            settings.enabled = defaults.bool(forKey: enabledKey(output: output))
        }
        if defaults.object(forKey: invertKey(output: output)) != nil {
            settings.invert = defaults.bool(forKey: invertKey(output: output))
        }
        return settings
    }

    public func save(defaults: UserDefaults = .standard,
                     output: Int = niuOutputIdentifier) {
        defaults.set(enabled, forKey: Self.enabledKey(output: output))
        defaults.set(invert, forKey: Self.invertKey(output: output))
    }

    /// Custom-row label for the shared single up/down actions; reflects invert.
    public static func upActionTitle(inverted: Bool) -> String {
        inverted ? "音量＋ / 旋钮缩小" : "音量＋ / 旋钮放大"
    }

    public static func downActionTitle(inverted: Bool) -> String {
        inverted ? "音量－ / 旋钮放大" : "音量－ / 旋钮缩小"
    }
}

public enum NiuWheelDecoder {
    public static let zoomOutCommand = 1
    public static let zoomInCommand = 2

    /// Rotation only: 1 shrinks, 2 enlarges; press/hold/anything else is ignored.
    public static func decode(_ command: NiuWheelDecodedCommand) -> NiuWheelRotation? {
        switch command.appCommand {
        case zoomOutCommand: return .zoomOut
        case zoomInCommand: return .zoomIn
        default: return nil
        }
    }
}

public struct NiuWheelCounters: Equatable, Sendable {
    public var zoomInCommands = 0
    public var zoomOutCommands = 0
    public var ignoredCommands = 0
    public var rejectedWhileDisabled = 0
    public var rejectedWithoutSession = 0
    public var localTestDispatches = 0
    public var dispatchedDirections = 0

    public init() {}
}

/// Pure typed wheel router. It distinguishes "feature off", "no bound business
/// session" and "rotating"; it never fabricates presses and never writes GATT.
public final class NiuWheelRouter {
    public private(set) var settings: NiuWheelSettings
    public private(set) var isBusinessSessionBound = false
    public private(set) var counters = NiuWheelCounters()

    public init(settings: NiuWheelSettings = NiuWheelSettings()) {
        self.settings = settings
    }

    public func update(settings: NiuWheelSettings) {
        self.settings = settings
    }

    public func bindBusinessSession() {
        isBusinessSessionBound = true
    }

    public func unbindBusinessSession() {
        isBusinessSessionBound = false
    }

    public func handle(_ command: NiuWheelDecodedCommand) -> NiuWheelHandling {
        guard settings.enabled else {
            counters.rejectedWhileDisabled += 1
            return .disabled
        }
        guard let rotation = NiuWheelDecoder.decode(command) else {
            counters.ignoredCommands += 1
            return .ignoredNonRotation
        }
        guard isBusinessSessionBound else {
            counters.rejectedWithoutSession += 1
            return .noBusinessSession
        }
        switch rotation {
        case .zoomIn: counters.zoomInCommands += 1
        case .zoomOut: counters.zoomOutCommands += 1
        }
        counters.dispatchedDirections += 1
        return .rotated(direction: direction(for: rotation), source: .vehicle)
    }

    /// Manual local test: same direction mapping (including invert), but counted
    /// separately and never treated as a vehicle rotation.
    public func handleLocalTest(_ direction: NiuWheelDirection) -> NiuWheelHandling {
        counters.localTestDispatches += 1
        counters.dispatchedDirections += 1
        return .rotated(direction: settings.invert ? inverted(direction) : direction,
                        source: .localTest)
    }

    private func direction(for rotation: NiuWheelRotation) -> NiuWheelDirection {
        let base: NiuWheelDirection = rotation == .zoomIn ? .next : .previous
        return settings.invert ? inverted(base) : base
    }

    private func inverted(_ direction: NiuWheelDirection) -> NiuWheelDirection {
        direction == .next ? .previous : .next
    }
}

/// A JPEG prepared with the saved profile: bounded decode, center-crop fill and
/// 0.70 quality. The bytes are exactly what the existing file sender transmits.
public struct NiuBLEPreparedNavigationImage: Equatable, Sendable {
    public let jpegData: Data
    public let width: Int
    public let height: Int
    /// Actual quality retained by the adaptive search (0 when caller-supplied).
    public let quality: Double
    public let searchIterations: Int

    public init(jpegData: Data,
                width: Int,
                height: Int,
                quality: Double = 0,
                searchIterations: Int = 0) {
        self.jpegData = jpegData
        self.width = width
        self.height = height
        self.quality = quality
        self.searchIterations = searchIterations
    }

    public var byteCount: Int { jpegData.count }

    public var isValid: Bool {
        !jpegData.isEmpty
            && width >= NiuAdaptiveNavigationImageProfile.minimumSide
            && width <= NiuAdaptiveNavigationImageProfile.maximumSide
            && height >= NiuAdaptiveNavigationImageProfile.minimumSide
            && height <= NiuAdaptiveNavigationImageProfile.maximumSide
            && jpegData.first == 0xFF && jpegData.last == 0xD9
    }
}

public enum NiuBLEIntegrationReadiness: Equatable, Sendable {
    case ready(usableBytes: Int)
    case noAuthorizedSession
    case sessionNotReady
    case unsupportedProtocol(Int)
    case invalidBudget(mtu: Int, protocolVersion: Int)
    case invalidProfile

    public var usableBytes: Int? {
        if case .ready(let bytes) = self { return bytes }
        return nil
    }

    public var detail: String {
        switch self {
        case .ready(let bytes):
            return "已授权通道就绪：每片有效载荷 \(bytes) 字节（来自会话协商 MTU）"
        case .noAuthorizedSession:
            return "未接入已授权导航适配器：不会写入任何特征。"
        case .sessionNotReady:
            return "已授权会话未就绪或已断开：停止发送。"
        case .unsupportedProtocol(let version):
            return "协议 \(version) 不在自适应图片配置支持范围（10/20/21）。"
        case .invalidBudget(let mtu, let version):
            return "会话 MTU \(mtu) 减去协议 \(version) 开销后没有可用载荷，已拒绝发送。"
        case .invalidProfile:
            return "图片传输配置无效，已拒绝发送。"
        }
    }
}

public enum NiuBLEIntegrationError: Error, Equatable, CustomStringConvertible {
    case notReady(NiuBLEIntegrationReadiness)
    case busy
    case invalidImage
    case noActiveTransfer
    case rejectedAcknowledgement
    case projection(NiuBLEProjectionError)

    public var description: String {
        switch self {
        case .notReady(let readiness): return readiness.detail
        case .busy: return "已有图片传输在进行"
        case .invalidImage: return "准备好的导航图片无效"
        case .noActiveTransfer: return "当前没有进行中的图片传输"
        case .rejectedAcknowledgement: return "确认不属于当前会话或分组"
        case .projection(let error): return String(describing: error)
        }
    }
}

public struct NiuBLETransferResult: Equatable, Sendable {
    public let completed: Bool
    public let cancelled: Bool
    public let byteCount: Int
    public let chunkCount: Int
    public let payloadBudget: Int
    public let error: NiuBLEProjectionError?

    public init(completed: Bool,
                cancelled: Bool = false,
                byteCount: Int,
                chunkCount: Int,
                payloadBudget: Int,
                error: NiuBLEProjectionError?) {
        self.completed = completed
        self.cancelled = cancelled
        self.byteCount = byteCount
        self.chunkCount = chunkCount
        self.payloadBudget = payloadBudget
        self.error = error
    }
}

/// Narrowly typed in-process integration for an explicitly injected authorized
/// session. It owns the wheel router and one image transfer at a time, gates
/// readiness from the injected transport, and stops/cancels without touching a
/// radio itself. There is no default provider and no raw GATT write API.
public final class NiuBLEAuthorizedIntegration {
    public let wheelRouter: NiuWheelRouter

    private let transportProvider: () -> NiuBLEProjectionTransport?
    private let directionSink: (NiuWheelDirection) -> Void
    private var activeSender: NiuBLEProjectionSender?
    private var activeTransport: NiuBLEProjectionTransport?
    private var activeByteCount = 0

    public private(set) var lastResult: NiuBLETransferResult?

    public init(wheelRouter: NiuWheelRouter = NiuWheelRouter(),
                transportProvider: @escaping () -> NiuBLEProjectionTransport? = { nil },
                directionSink: @escaping (NiuWheelDirection) -> Void = { _ in }) {
        self.wheelRouter = wheelRouter
        self.transportProvider = transportProvider
        self.directionSink = directionSink
    }

    public var isTransferActive: Bool { activeSender?.isActive ?? false }

    public var activeSenderState: NiuBLEProjectionSenderState? { activeSender?.state }

    public func setBusinessSessionBound(_ bound: Bool) {
        if bound {
            wheelRouter.bindBusinessSession()
        } else {
            wheelRouter.unbindBusinessSession()
        }
    }

    @discardableResult
    public func handleDecodedWheelCommand(source: NiuWheelProtocol,
                                          appCommand: Int) -> NiuWheelHandling {
        deliver(wheelRouter.handle(NiuWheelDecodedCommand(source: source, appCommand: appCommand)))
    }

    @discardableResult
    public func handleLocalWheelTest(_ direction: NiuWheelDirection) -> NiuWheelHandling {
        deliver(wheelRouter.handleLocalTest(direction))
    }

    public static func readiness(profile: NiuAdaptiveNavigationImageProfile,
                                 transport: NiuBLEProjectionTransport?) -> NiuBLEIntegrationReadiness {
        guard let transport else { return .noAuthorizedSession }
        guard transport.isConnected else { return .sessionNotReady }
        guard profile.isValid else { return .invalidProfile }
        guard NiuAdaptiveNavigationImageProfile.supportedProtocolVersions.contains(transport.protocolVersion) else {
            return .unsupportedProtocol(transport.protocolVersion)
        }
        guard let usable = profile.usableBytes(mtuSize: transport.mtu,
                                               protocolVersion: transport.protocolVersion) else {
            return .invalidBudget(mtu: transport.mtu, protocolVersion: transport.protocolVersion)
        }
        return .ready(usableBytes: usable)
    }

    public func imageReadiness(_ profile: NiuAdaptiveNavigationImageProfile) -> NiuBLEIntegrationReadiness {
        Self.readiness(profile: profile, transport: transportProvider())
    }

    public func sendImage(_ image: NiuBLEPreparedNavigationImage,
                          profile: NiuAdaptiveNavigationImageProfile,
                          acknowledgementTimeout: TimeInterval = 5,
                          now: TimeInterval) throws {
        guard activeSender == nil else { throw NiuBLEIntegrationError.busy }
        guard image.isValid, image.width == profile.width, image.height == profile.height,
              image.byteCount <= profile.maximumFileBytes else {
            throw NiuBLEIntegrationError.invalidImage
        }
        guard let transport = transportProvider() else {
            throw NiuBLEIntegrationError.notReady(.noAuthorizedSession)
        }
        let readiness = Self.readiness(profile: profile, transport: transport)
        guard case .ready(let usable) = readiness else {
            throw NiuBLEIntegrationError.notReady(readiness)
        }
        let configuration: NiuBLEProjectionConfiguration
        do {
            configuration = try profile.configuration(mtuSize: transport.mtu,
                                                      protocolVersion: transport.protocolVersion,
                                                      acknowledgementTimeout: acknowledgementTimeout)
        } catch let error as NiuBLEProjectionError {
            throw NiuBLEIntegrationError.projection(error)
        }
        guard configuration.explicitPayloadBudget == usable else {
            throw NiuBLEIntegrationError.projection(.invalidTransport)
        }
        let sender: NiuBLEProjectionSender
        do {
            sender = try NiuBLEProjectionSender(transport: transport, configuration: configuration)
            try sender.begin(fileData: image.jpegData,
                             width: UInt16(image.width),
                             height: UInt16(image.height),
                             speedKmh: nil,
                             now: now)
        } catch let error as NiuBLEProjectionError {
            throw NiuBLEIntegrationError.projection(error)
        }
        activeSender = sender
        activeTransport = transport
        activeByteCount = image.byteCount
        lastResult = nil
    }

    public func receive(_ acknowledgement: NiuBLEProjectionAcknowledgement,
                        now: TimeInterval) throws {
        guard let sender = activeSender, let transport = activeTransport else {
            throw NiuBLEIntegrationError.noActiveTransfer
        }
        guard NiuBLEProjectionAckGate.accepts(
            acknowledgement,
            sessionToken: transport.sessionToken,
            chunkCount: sender.lastTransferDescriptor?.chunkCount ?? 0
        ) else {
            throw NiuBLEIntegrationError.rejectedAcknowledgement
        }
        do {
            try sender.receive(acknowledgement, now: now)
        } catch let error as NiuBLEProjectionError {
            finishIfDone(sender)
            throw NiuBLEIntegrationError.projection(error)
        }
        finishIfDone(sender)
    }

    public func tick(now: TimeInterval) -> NiuBLEProjectionSenderState? {
        guard let sender = activeSender else { return nil }
        let state = sender.tick(now: now)
        finishIfDone(sender)
        return state
    }

    public func stop() {
        guard let sender = activeSender else { return }
        lastResult = NiuBLETransferResult(completed: false,
                                          cancelled: true,
                                          byteCount: activeByteCount,
                                          chunkCount: Int(sender.lastTransferDescriptor?.chunkCount ?? 0),
                                          payloadBudget: sender.lastTransferDescriptor?.payloadBudget ?? 0,
                                          error: nil)
        activeSender = nil
        activeTransport = nil
        activeByteCount = 0
    }

    private func deliver(_ handling: NiuWheelHandling) -> NiuWheelHandling {
        if case .rotated(let direction, _) = handling {
            directionSink(direction)
        }
        return handling
    }

    private func finishIfDone(_ sender: NiuBLEProjectionSender) {
        guard sender === activeSender, !sender.isActive else { return }
        let error: NiuBLEProjectionError?
        if case .failed(let known) = sender.state {
            error = known
        } else if sender.state == .completed {
            error = nil
        } else {
            error = .disconnected
        }
        lastResult = NiuBLETransferResult(
            completed: sender.state == .completed,
            byteCount: activeByteCount,
            chunkCount: Int(sender.lastTransferDescriptor?.chunkCount ?? 0),
            payloadBudget: sender.lastTransferDescriptor?.payloadBudget ?? 0,
            error: error
        )
        activeSender = nil
        activeTransport = nil
        activeByteCount = 0
    }
}

/// NIU navigation field families. Values are semantic fields only; no raw
/// command or packet is built here.
public enum NiuNavigationFamily: String, CaseIterable, Equatable, Sendable {
    case dbPngV3 = "DB_PNG_V3"
    case dbKPngV3 = "DB_K_PNG_V3"
    case ecuPngV4 = "ECU_PNG_V4"

    public var title: String { rawValue }

    public var fieldPrefix: String {
        switch self {
        case .dbPngV3: return "db_navigation_"
        case .dbKPngV3: return "db_k_navigation_"
        case .ecuPngV4: return "ecu_db_navigation_"
        }
    }

    /// K keeps the V3 rate/name keys; V4 keeps the unprefixed name.
    public var rateField: String {
        self == .ecuPngV4 ? "ecu_db_navigation_rate" : "db_navigation_rate"
    }

    public var nameField: String { "db_navigation_name" }

    public var turnField: String { fieldPrefix + "text_turn_information" }
    public var distanceField: String { fieldPrefix + "distance" }
    public var remainingField: String { fieldPrefix + "remain_mileage" }
    public var etaField: String { fieldPrefix + "remain_min" }
}

public enum NiuNavigationCapability: String, CaseIterable, Equatable, Sendable {
    /// Two fields: turn code + step remaining metres.
    case compact
    /// Six fields: compact plus progress, remain mileage, ETA and next road.
    case full

    public var title: String {
        switch self {
        case .compact: return "精简转向"
        case .full: return "完整转向"
        }
    }
}

public struct NiuNavigationStep: Equatable, Sendable {
    /// 1 straight, 2 left, 3 right.
    public let maneuverCode: Int
    public let remainingMetres: Int
    public let tripProgressPercent: Int
    public let remainingDecametres: Int
    public let etaHour: Int
    public let etaMinute: Int
    public let nextRoad: String

    public init(maneuverCode: Int,
                remainingMetres: Int,
                tripProgressPercent: Int = 0,
                remainingDecametres: Int = 0,
                etaHour: Int = 0,
                etaMinute: Int = 0,
                nextRoad: String = "") {
        self.maneuverCode = maneuverCode
        self.remainingMetres = remainingMetres
        self.tripProgressPercent = tripProgressPercent
        self.remainingDecametres = remainingDecametres
        self.etaHour = etaHour
        self.etaMinute = etaMinute
        self.nextRoad = nextRoad
    }

    /// `hour << 8 | minute`.
    public var packedETA: Int { (etaHour << 8) | etaMinute }
}

public enum NiuNavigationAssemblyError: Error, Equatable, CustomStringConvertible {
    case invalidManeuver(Int)
    case invalidDistance(Int)
    case invalidProgress(Int)
    case invalidRemaining(Int)
    case invalidETA(hour: Int, minute: Int)
    case invalidUTF8Bytes(Int)

    public var description: String {
        switch self {
        case .invalidManeuver(let code):
            return "转向码 \(code) 无效（1 直行 / 2 左转 / 3 右转）。"
        case .invalidDistance(let metres):
            return "剩余米数 \(metres) 超出 0–99999。"
        case .invalidProgress(let percent):
            return "行程进度 \(percent) 超出 0–100。"
        case .invalidRemaining(let decametres):
            return "剩余距离 \(decametres) 十米超出 0–999999。"
        case .invalidETA(let hour, let minute):
            return "ETA \(hour):\(minute) 无效（小时 0–23，分钟 0–59）。"
        case .invalidUTF8Bytes(let bytes):
            return "下一道路名 \(bytes) 字节，超过上限 32 字节。"
        }
    }
}

public struct NiuNavigationAssembly: Equatable, Sendable {
    public let family: NiuNavigationFamily
    public let capability: NiuNavigationCapability
    public let fields: [String: String]
    public let roadWasTruncated: Bool

    /// Human-readable local preview; never raw vehicle bytes.
    public var summary: String {
        let maneuver: String
        switch fields[family.turnField] {
        case "1": maneuver = "直行"
        case "2": maneuver = "左转"
        case "3": maneuver = "右转"
        default: maneuver = "未知"
        }
        var text = "\(capability.title) · \(maneuver) · 剩余 \(fields[family.distanceField] ?? "—") 米"
        if capability == .full {
            text += " · 进度 \(fields[family.rateField] ?? "0")% · 全程剩余 \(fields[family.remainingField] ?? "0") 十米 · ETA \(Self.etaText(fields[family.etaField] ?? "0")) · \(fields[family.nameField] ?? "")"
            if roadWasTruncated { text += "（道路名已按 32 字节截断）" }
        }
        return text
    }

    private static func etaText(_ packed: String) -> String {
        guard let value = Int(packed) else { return packed }
        return String(format: "%02d:%02d", (value >> 8) & 0xFF, value & 0xFF)
    }
}

public enum NiuNavigationAssembler {
    public static let maximumRoadBytes = 32

    /// Validates the semantic fields and builds the family's field dictionary.
    /// `compact` sends only turn + distance; `full` sends all six fields.
    public static func assemble(step: NiuNavigationStep,
                                family: NiuNavigationFamily,
                                capability: NiuNavigationCapability) throws -> NiuNavigationAssembly {
        guard (1...3).contains(step.maneuverCode) else {
            throw NiuNavigationAssemblyError.invalidManeuver(step.maneuverCode)
        }
        guard (0...99_999).contains(step.remainingMetres) else {
            throw NiuNavigationAssemblyError.invalidDistance(step.remainingMetres)
        }
        guard (0...100).contains(step.tripProgressPercent) else {
            throw NiuNavigationAssemblyError.invalidProgress(step.tripProgressPercent)
        }
        guard (0...999_999).contains(step.remainingDecametres) else {
            throw NiuNavigationAssemblyError.invalidRemaining(step.remainingDecametres)
        }
        guard (0...23).contains(step.etaHour), (0...59).contains(step.etaMinute) else {
            throw NiuNavigationAssemblyError.invalidETA(hour: step.etaHour, minute: step.etaMinute)
        }
        let road = truncatedRoad(step.nextRoad)
        var fields: [String: String] = [
            family.turnField: String(step.maneuverCode),
            family.distanceField: String(step.remainingMetres)
        ]
        if capability == .full {
            fields[family.rateField] = String(step.tripProgressPercent)
            fields[family.remainingField] = String(step.remainingDecametres)
            fields[family.etaField] = String(step.packedETA)
            fields[family.nameField] = road
        }
        return NiuNavigationAssembly(family: family,
                                     capability: capability,
                                     fields: fields,
                                     roadWasTruncated: road.utf8.count != step.nextRoad.utf8.count)
    }

    /// Cuts on Character boundaries so a multi-byte code point is never split.
    public static func truncatedRoad(_ text: String) -> String {
        guard text.utf8.count > maximumRoadBytes else { return text }
        var result = ""
        for character in text {
            let candidate = result + String(character)
            if candidate.utf8.count > maximumRoadBytes { break }
            result = candidate
        }
        return result
    }
}

#if canImport(UIKit)
public enum NiuBLEProjectionImageRenderer {
    public static let canvasWidth = 345
    public static let canvasHeight = 255

    // Aspect-fit the image onto a 345x255 black matte with renderer scale 1.
    // UIImage.size is already orientation-adjusted; UIImage.draw applies the
    // source orientation exactly once.
    public static func render(_ image: UIImage) -> UIImage? {
        render(image, width: canvasWidth, height: canvasHeight)
    }

    /// Aspect-fit onto a width×height black matte with renderer scale 1.
    public static func render(_ image: UIImage, width: Int, height: Int) -> UIImage? {
        let target = CGSize(width: width, height: height)
        let size = image.size
        guard width > 0, height > 0, size.width > 0, size.height > 0 else { return nil }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: target, format: format)
        return renderer.image { context in
            context.cgContext.setFillColor(UIColor.black.cgColor)
            context.cgContext.fill(CGRect(origin: .zero, size: target))

            let scale = min(target.width / size.width, target.height / size.height)
            let drawSize = CGSize(width: size.width * scale, height: size.height * scale)
            let rect = CGRect(x: (target.width - drawSize.width) / 2,
                              y: (target.height - drawSize.height) / 2,
                              width: drawSize.width,
                              height: drawSize.height)
            image.draw(in: rect)
        }
    }

    public static func renderJPEG(_ image: UIImage, quality: Double) -> Data? {
        guard let rendered = render(image) else { return nil }
        return jpegData(from: rendered, quality: quality)
    }

    /// Center-crop to fill the profile canvas: scale by the larger ratio so the
    /// whole canvas is covered, cropped equally on both overflowing sides.
    public static func renderCenterCropped(_ image: UIImage, width: Int, height: Int) -> UIImage? {
        guard width > 0, height > 0 else { return nil }
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let target = CGSize(width: width, height: height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: target, format: format)
        return renderer.image { context in
            context.cgContext.setFillColor(UIColor.black.cgColor)
            context.cgContext.fill(CGRect(origin: .zero, size: target))
            let scale = max(target.width / size.width, target.height / size.height)
            let drawSize = CGSize(width: size.width * scale, height: size.height * scale)
            let rect = CGRect(x: (target.width - drawSize.width) / 2,
                              y: (target.height - drawSize.height) / 2,
                              width: drawSize.width,
                              height: drawSize.height)
            image.draw(in: rect)
        }
    }

    public static func jpegData(from image: UIImage, quality: Double) -> Data? {
        let clamped = min(max(quality, 0), 1)
        return image.jpegData(compressionQuality: CGFloat(clamped))
    }
}

public enum NiuBLEImagePreparationError: Error, Equatable, CustomStringConvertible {
    case unreadableSource
    case decodeFailed
    case invalidProfile
    case encodeFailed
    case tooLarge(Int)

    public var description: String {
        switch self {
        case .unreadableSource: return "无法读取所选图片"
        case .decodeFailed: return "无法解码所选图片"
        case .invalidProfile: return "图片传输配置无效"
        case .encodeFailed: return "无法生成 JPEG"
        case .tooLarge(let bytes): return "JPEG \(bytes) 字节超过 9216 字节上限；即使最低质量仍过大，请换一张更简单的图片。"
        }
    }
}

/// Bounded decode + center-crop + JPEG for the saved adaptive navigation profile.
/// It only reads image bytes the user picked and never touches a session.
public enum NiuAdaptiveNavigationImagePreparer {
    /// Downsample bound before rendering; keeps memory predictable for photos.
    public static let maximumDecodedPixelSize = 1024

    public static func prepare(data: Data,
                               profile: NiuAdaptiveNavigationImageProfile,
                               initialQuality: Double = NiuAdaptiveNavigationImageProfile.firstImageQuality) throws -> NiuBLEPreparedNavigationImage {
        guard profile.isValid else { throw NiuBLEImagePreparationError.invalidProfile }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            throw NiuBLEImagePreparationError.unreadableSource
        }
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumDecodedPixelSize,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary) else {
            throw NiuBLEImagePreparationError.decodeFailed
        }
        return try prepare(image: UIImage(cgImage: thumbnail),
                           profile: profile,
                           initialQuality: initialQuality)
    }

    public static func prepare(image: UIImage,
                               profile: NiuAdaptiveNavigationImageProfile,
                               initialQuality: Double = NiuAdaptiveNavigationImageProfile.firstImageQuality) throws -> NiuBLEPreparedNavigationImage {
        guard profile.isValid else { throw NiuBLEImagePreparationError.invalidProfile }
        let rendered: UIImage?
        if profile.centerCrop {
            rendered = NiuBLEProjectionImageRenderer.renderCenterCropped(image,
                                                                         width: profile.width,
                                                                         height: profile.height)
        } else {
            rendered = NiuBLEProjectionImageRenderer.render(image,
                                                           width: profile.width,
                                                           height: profile.height)
        }
        guard let rendered else {
            throw NiuBLEImagePreparationError.decodeFailed
        }
        let result = NiuAdaptiveNavigationJPEG.encode(
            maximumBytes: profile.maximumFileBytes,
            initialQuality: initialQuality,
            encoder: { quality in
                NiuBLEProjectionImageRenderer.jpegData(from: rendered, quality: quality)
            }
        )
        switch result {
        case .encoded(let jpeg, let quality, let iterations):
            return NiuBLEPreparedNavigationImage(jpegData: jpeg,
                                                 width: profile.width,
                                                 height: profile.height,
                                                 quality: quality,
                                                 searchIterations: iterations)
        case .failed(_, let lastBytes):
            throw NiuBLEImagePreparationError.tooLarge(lastBytes)
        }
    }
}
#endif

/// Pre-filter for provider-decoded ACKs. Only an ACK bound to the exact live
/// session token and a non-empty, in-range group may be handed to the sender.
public enum NiuBLEProjectionAckGate {
    public static func accepts(_ acknowledgement: NiuBLEProjectionAcknowledgement,
                               sessionToken: UInt32,
                               chunkCount: UInt16) -> Bool {
        guard chunkCount > 0,
              acknowledgement.sessionToken == sessionToken,
              acknowledgement.confirmedThroughIndex < chunkCount,
              acknowledgement.missingIndices.count <= NiuBLEProjectionInnerAck.maximumMissingCount,
              Set(acknowledgement.missingIndices).count == acknowledgement.missingIndices.count else {
            return false
        }
        return true
    }
}

// MARK: - Vehicle authorization lifecycle (offline-first, semantic only)
//
// This lifecycle never opens a radio, builds a packet, handles a credential or
// runs an authentication algorithm. A live result requires an explicitly
// injected adapter that reports itself live and bound to the current connection
// generation. The bundled simulator is offline only and produces a distinct
// success type, so a simulated result cannot be mistaken for live access.

public enum NiuVehicleAuthorizationOrigin: String, Equatable, Sendable {
    case offlineSimulation
    case liveAuthorizedAdapter
}

public enum NiuVehicleAuthorizationLogState: Int, Equatable, Sendable {
    case idle = 0
    case started = 1
    case requesting = 2
    case waitingToRetry = 3
    case completed = 4
    case denied = 5
    case exhausted = 6
    case cancelled = 7
    case disconnected = 8
    case unavailable = 9
}

public enum NiuVehicleAuthorizationLogReason: Int, Equatable, Sendable {
    case started = 1
    case requestDispatched = 2
    case responseAccepted = 3
    case responseDenied = 4
    case responseTransient = 5
    case retryScheduled = 6
    case attemptTimedOut = 7
    case attemptsExhausted = 8
    case disconnected = 9
    case reconnected = 10
    case cancelled = 11
    case staleResponse = 12
    case duplicateResponse = 13
    case providerUnavailable = 14
}

public struct NiuVehicleAuthorizationIdentity: Hashable, Sendable {
    public let runID: UInt64
    public let attempt: Int
    public let connectionGeneration: UInt64

    public init(runID: UInt64, attempt: Int, connectionGeneration: UInt64) {
        self.runID = runID
        self.attempt = attempt
        self.connectionGeneration = connectionGeneration
    }
}

public struct NiuVehicleAuthorizationRequest: Equatable, Sendable {
    public let identity: NiuVehicleAuthorizationIdentity
    public let origin: NiuVehicleAuthorizationOrigin

    public init(identity: NiuVehicleAuthorizationIdentity,
                origin: NiuVehicleAuthorizationOrigin) {
        self.identity = identity
        self.origin = origin
    }
}

public enum NiuVehicleAuthorizationReply: Equatable, Sendable {
    case granted
    case denied
    case transientFailure
}

public struct NiuVehicleAuthorizationResponse: Equatable, Sendable {
    public let identity: NiuVehicleAuthorizationIdentity
    public let reply: NiuVehicleAuthorizationReply

    public init(identity: NiuVehicleAuthorizationIdentity,
                reply: NiuVehicleAuthorizationReply) {
        self.identity = identity
        self.reply = reply
    }
}

/// Semantic provider boundary. It carries no payload, credential or error text.
/// A live implementation must report itself live and bound to the exact current
/// connection generation; the engine still validates every reply identity.
/// Replies must be delivered through the responder passed to `beginAuthorization`.
public protocol NiuVehicleAuthorizationProvider: AnyObject {
    var isLiveAuthorizedAdapter: Bool { get }
    var authorizedConnectionGeneration: UInt64? { get }

    func beginAuthorization(_ request: NiuVehicleAuthorizationRequest,
                            respond: @escaping (NiuVehicleAuthorizationResponse) -> Void)
    func cancelAuthorization(_ identity: NiuVehicleAuthorizationIdentity)
}

public struct NiuVehicleAuthorizationPolicy: Equatable, Sendable {
    public let maximumAttempts: Int
    public let responseTimeout: TimeInterval
    public let initialBackoff: TimeInterval
    public let maximumBackoff: TimeInterval

    public init(maximumAttempts: Int = 3,
                responseTimeout: TimeInterval = 5,
                initialBackoff: TimeInterval = 1,
                maximumBackoff: TimeInterval = 4) {
        self.maximumAttempts = min(max(1, maximumAttempts), 3)
        self.responseTimeout = responseTimeout.isFinite ? max(0.001, responseTimeout) : 5
        let start = initialBackoff.isFinite ? max(0, initialBackoff) : 1
        self.initialBackoff = start
        self.maximumBackoff = maximumBackoff.isFinite ? max(start, maximumBackoff) : 4
    }

    public static let standard = NiuVehicleAuthorizationPolicy()
}

public struct NiuVehicleAuthorizationTraceEvent: Equatable, Sendable {
    public let sequence: Int
    public let virtualTime: TimeInterval
    public let attempt: Int
    public let state: NiuVehicleAuthorizationLogState
    public let reason: NiuVehicleAuthorizationLogReason
    public let offline: Bool

    public init(sequence: Int,
                virtualTime: TimeInterval,
                attempt: Int,
                state: NiuVehicleAuthorizationLogState,
                reason: NiuVehicleAuthorizationLogReason,
                offline: Bool) {
        self.sequence = sequence
        self.virtualTime = virtualTime
        self.attempt = attempt
        self.state = state
        self.reason = reason
        self.offline = offline
    }
}

/// Offline success and adapter acceptance are separate cases on purpose. Only
/// the latter describes a provider that claimed to be a live authorized
/// adapter, and neither calls an existing vehicle integration.
public enum NiuVehicleAuthorizationOutcome: Equatable, Sendable {
    case offlineSimulationSucceeded(attempts: Int)
    case liveAdapterAccepted(attempts: Int)

    public var attempts: Int {
        switch self {
        case .offlineSimulationSucceeded(let attempts): return attempts
        case .liveAdapterAccepted(let attempts): return attempts
        }
    }

    public var isOffline: Bool {
        if case .offlineSimulationSucceeded = self { return true }
        return false
    }
}

public enum NiuVehicleAuthorizationPhase: Equatable, Sendable {
    case idle
    case unavailable
    case requesting(attempt: Int)
    case waitingToRetry(nextAttempt: Int)
    case denied(attempt: Int)
    case exhausted(attempts: Int)
    case cancelled
    case disconnected
    case completed(NiuVehicleAuthorizationOutcome)
}

/// Pure Foundation lifecycle state machine. There are no timers or queues:
/// callers drive time through `tick(now:)`, so tests and the simulator use
/// bounded virtual time and no background work survives cancellation/disconnect.
/// Callers and provider callbacks must stay on one serial queue; the app uses
/// the main queue. The `now` arguments and the injected time source must share
/// one monotonic time domain.
public final class NiuVehicleAuthorizationEngine {
    public enum Mode: Equatable, Sendable {
        case offlineSimulation
        case liveAuthorizedAdapter
    }

    private struct PendingAttempt {
        let identity: NiuVehicleAuthorizationIdentity
        let deadline: TimeInterval
    }

    public let mode: Mode
    public let policy: NiuVehicleAuthorizationPolicy

    public private(set) var phase: NiuVehicleAuthorizationPhase = .idle
    public private(set) var outcome: NiuVehicleAuthorizationOutcome?
    public private(set) var attemptCount = 0
    public private(set) var currentGeneration: UInt64?
    public private(set) var trace: [NiuVehicleAuthorizationTraceEvent] = []

    private let provider: NiuVehicleAuthorizationProvider?
    /// Must use the same monotonic time domain as the `now` passed to the public
    /// methods. It lets provider callbacks observe the current time even when no
    /// tick has run yet.
    private let timeSource: () -> TimeInterval
    private let traceCapacity = 64
    private var currentTime: TimeInterval = 0
    private var nextRunID: UInt64 = 1
    private var activeRunID: UInt64?
    private var pending: PendingAttempt?
    private var retryDeadline: TimeInterval?
    private var wantsFlow = false
    private var awaitingReconnect = false
    private var resolvedIdentities: [NiuVehicleAuthorizationIdentity] = []
    private var expiredIdentities: [NiuVehicleAuthorizationIdentity] = []
    private var nextTraceSequence = 1

    public init(mode: Mode,
                provider: NiuVehicleAuthorizationProvider? = nil,
                policy: NiuVehicleAuthorizationPolicy = .standard,
                timeSource: @escaping () -> TimeInterval = {
                    ProcessInfo.processInfo.systemUptime
                }) {
        self.mode = mode
        self.provider = provider
        self.policy = policy
        self.timeSource = timeSource
    }

    public var isOffline: Bool { mode == .offlineSimulation }

    public var isActive: Bool {
        if case .requesting = phase { return true }
        if case .waitingToRetry = phase { return true }
        return false
    }

    /// Starts a fresh run bound to `generation`. Returns false when an attempt
    /// flow is already active or no matching live adapter is available.
    @discardableResult
    public func begin(generation: UInt64, now: TimeInterval) -> Bool {
        advanceTime(now)
        guard !isActive else { return false }
        if let currentGeneration, generation < currentGeneration {
            return false
        }
        currentGeneration = generation
        awaitingReconnect = false
        wantsFlow = true
        outcome = nil
        guard providerAvailable(for: generation) else {
            phase = .unavailable
            wantsFlow = false
            record(state: .unavailable, reason: .providerUnavailable, attempt: 0)
            return false
        }
        startFreshRun(generation: generation)
        return true
    }

    /// Only the responder created for a specific submitted attempt can reach
    /// this method. The claimed response identity is checked, but acceptance is
    /// bound to `expectedIdentity` captured by that responder.
    private func handleProviderResponse(_ response: NiuVehicleAuthorizationResponse,
                                        expectedIdentity: NiuVehicleAuthorizationIdentity) {
        let receivedAt = monotonicNow()
        guard let pending,
              case .requesting = phase,
              pending.identity == expectedIdentity,
              response.identity == expectedIdentity else {
            recordRejected(expectedIdentity)
            return
        }
        if receivedAt >= pending.deadline {
            expireTimedOutAttempt(pending)
            record(state: currentLogState, reason: .staleResponse, attempt: expectedIdentity.attempt)
            return
        }
        guard let currentGeneration,
              expectedIdentity.connectionGeneration == currentGeneration,
              providerAvailable(for: currentGeneration) else {
            self.pending = nil
            rememberExpired(expectedIdentity)
            wantsFlow = false
            activeRunID = nil
            outcome = nil
            phase = .unavailable
            record(state: .unavailable, reason: .providerUnavailable, attempt: expectedIdentity.attempt)
            provider?.cancelAuthorization(expectedIdentity)
            return
        }
        self.pending = nil
        handleResolvedResponse(response.reply, identity: expectedIdentity)
    }

    private func recordRejected(_ identity: NiuVehicleAuthorizationIdentity) {
        let duplicate = !expiredIdentities.contains(identity)
            && resolvedIdentities.contains(identity)
        record(state: currentLogState,
               reason: duplicate ? .duplicateResponse : .staleResponse,
               attempt: identity.attempt)
    }

    /// Drives timeouts and retries. Time only moves forward.
    public func tick(now: TimeInterval) {
        advanceTime(now)
        switch phase {
        case .requesting:
            guard let pending, currentTime >= pending.deadline else { return }
            expireTimedOutAttempt(pending)
        case .waitingToRetry:
            guard let retryDeadline, currentTime >= retryDeadline else { return }
            self.retryDeadline = nil
            guard let generation = currentGeneration, providerAvailable(for: generation) else {
                phase = .unavailable
                wantsFlow = false
                activeRunID = nil
                record(state: .unavailable, reason: .providerUnavailable, attempt: attemptCount)
                return
            }
            dispatchAttempt(generation: generation)
        default:
            return
        }
    }

    /// Invalidates pending work and any prior result. An active flow is kept so
    /// a later reconnect with a fresh generation can start a fresh request.
    public func disconnect(now: TimeInterval) {
        advanceTime(now)
        let pending = self.pending
        self.pending = nil
        if let pending {
            rememberExpired(pending.identity)
        }
        retryDeadline = nil
        activeRunID = nil
        outcome = nil
        awaitingReconnect = true
        phase = .disconnected
        record(state: .disconnected, reason: .disconnected, attempt: attemptCount)
        if let pending {
            provider?.cancelAuthorization(pending.identity)
        }
    }

    /// Accepts only a newer generation and only after an explicit disconnect.
    /// A still-wanted flow starts over with a fresh run identity; stale replies
    /// from the previous generation are ignored.
    @discardableResult
    public func reconnect(generation: UInt64, now: TimeInterval) -> Bool {
        advanceTime(now)
        guard awaitingReconnect else { return false }
        if let currentGeneration, generation <= currentGeneration {
            return false
        }
        awaitingReconnect = false
        currentGeneration = generation
        outcome = nil
        let pending = self.pending
        self.pending = nil
        if let pending {
            rememberExpired(pending.identity)
        }
        retryDeadline = nil
        record(state: .started, reason: .reconnected, attempt: 0)
        if let pending {
            provider?.cancelAuthorization(pending.identity)
        }
        if wantsFlow, providerAvailable(for: generation) {
            startFreshRun(generation: generation)
            return true
        }
        if wantsFlow {
            phase = .unavailable
            wantsFlow = false
            record(state: .unavailable, reason: .providerUnavailable, attempt: attemptCount)
        } else {
            phase = .idle
        }
        return true
    }

    public func cancel(now: TimeInterval) {
        advanceTime(now)
        let pending = self.pending
        self.pending = nil
        if let pending {
            rememberExpired(pending.identity)
        }
        retryDeadline = nil
        wantsFlow = false
        activeRunID = nil
        outcome = nil
        awaitingReconnect = false
        phase = .cancelled
        record(state: .cancelled, reason: .cancelled, attempt: attemptCount)
        if let pending {
            provider?.cancelAuthorization(pending.identity)
        }
    }

    private func providerAvailable(for generation: UInt64) -> Bool {
        guard let provider else { return false }
        switch mode {
        case .offlineSimulation:
            // The offline engine must never submit to an adapter that claims to
            // be live, even if a caller accidentally injects one.
            return !provider.isLiveAuthorizedAdapter
        case .liveAuthorizedAdapter:
            return provider.isLiveAuthorizedAdapter
                && provider.authorizedConnectionGeneration == generation
        }
    }

    private func startFreshRun(generation: UInt64) {
        let runID = nextRunID
        nextRunID &+= 1
        activeRunID = runID
        attemptCount = 0
        retryDeadline = nil
        phase = .idle
        record(state: .started, reason: .started, attempt: 0)
        dispatchAttempt(generation: generation)
    }

    private func dispatchAttempt(generation: UInt64) {
        guard let provider, let runID = activeRunID, wantsFlow else {
            phase = .unavailable
            wantsFlow = false
            record(state: .unavailable, reason: .providerUnavailable, attempt: attemptCount)
            return
        }
        attemptCount += 1
        let identity = NiuVehicleAuthorizationIdentity(runID: runID,
                                                       attempt: attemptCount,
                                                       connectionGeneration: generation)
        pending = PendingAttempt(identity: identity,
                                 deadline: currentTime + policy.responseTimeout)
        retryDeadline = nil
        phase = .requesting(attempt: attemptCount)
        record(state: .requesting, reason: .requestDispatched, attempt: attemptCount)
        let request = NiuVehicleAuthorizationRequest(identity: identity,
                                                      origin: mode == .offlineSimulation
                                                          ? .offlineSimulation
                                                          : .liveAuthorizedAdapter)
        provider.beginAuthorization(request) { [weak self] response in
            guard let self else { return }
            self.handleProviderResponse(response, expectedIdentity: identity)
        }
    }

    private func handleResolvedResponse(_ reply: NiuVehicleAuthorizationReply,
                                        identity: NiuVehicleAuthorizationIdentity) {
        rememberResolved(identity)
        switch reply {
        case .granted:
            let result: NiuVehicleAuthorizationOutcome = mode == .offlineSimulation
                ? .offlineSimulationSucceeded(attempts: identity.attempt)
                : .liveAdapterAccepted(attempts: identity.attempt)
            outcome = result
            wantsFlow = false
            activeRunID = nil
            phase = .completed(result)
            record(state: .completed, reason: .responseAccepted, attempt: identity.attempt)
        case .denied:
            wantsFlow = false
            activeRunID = nil
            phase = .denied(attempt: identity.attempt)
            record(state: .denied, reason: .responseDenied, attempt: identity.attempt)
        case .transientFailure:
            record(state: .requesting, reason: .responseTransient, attempt: identity.attempt)
            scheduleRetryOrExhaust(after: identity.attempt)
        }
    }

    private func scheduleRetryOrExhaust(after attempt: Int) {
        guard attempt < policy.maximumAttempts else {
            retryDeadline = nil
            wantsFlow = false
            activeRunID = nil
            phase = .exhausted(attempts: attempt)
            record(state: .exhausted, reason: .attemptsExhausted, attempt: attempt)
            return
        }
        var delay = policy.initialBackoff
        for _ in 0..<max(0, attempt - 1) {
            delay = min(policy.maximumBackoff, delay * 2)
        }
        retryDeadline = currentTime + min(policy.maximumBackoff, delay)
        phase = .waitingToRetry(nextAttempt: attempt + 1)
        record(state: .waitingToRetry, reason: .retryScheduled, attempt: attempt + 1)
    }

    private func expireTimedOutAttempt(_ pending: PendingAttempt) {
        self.pending = nil
        rememberExpired(pending.identity)
        record(state: .requesting, reason: .attemptTimedOut, attempt: pending.identity.attempt)
        provider?.cancelAuthorization(pending.identity)
        scheduleRetryOrExhaust(after: pending.identity.attempt)
    }

    private var currentLogState: NiuVehicleAuthorizationLogState {
        switch phase {
        case .idle: return .idle
        case .unavailable: return .unavailable
        case .requesting: return .requesting
        case .waitingToRetry: return .waitingToRetry
        case .denied: return .denied
        case .exhausted: return .exhausted
        case .cancelled: return .cancelled
        case .disconnected: return .disconnected
        case .completed: return .completed
        }
    }

    private func advanceTime(_ now: TimeInterval) {
        guard now.isFinite else { return }
        currentTime = max(currentTime, now)
    }

    private func monotonicNow() -> TimeInterval {
        let value = timeSource()
        guard value.isFinite else { return currentTime }
        currentTime = max(currentTime, value)
        return currentTime
    }

    private func rememberResolved(_ identity: NiuVehicleAuthorizationIdentity) {
        guard !resolvedIdentities.contains(identity) else { return }
        resolvedIdentities.append(identity)
        if resolvedIdentities.count > 32 {
            resolvedIdentities.removeFirst()
        }
    }

    private func rememberExpired(_ identity: NiuVehicleAuthorizationIdentity) {
        guard !expiredIdentities.contains(identity) else { return }
        expiredIdentities.append(identity)
        if expiredIdentities.count > 32 {
            expiredIdentities.removeFirst()
        }
    }

    private func record(state: NiuVehicleAuthorizationLogState,
                        reason: NiuVehicleAuthorizationLogReason,
                        attempt: Int) {
        if trace.count >= traceCapacity {
            trace.removeFirst()
        }
        trace.append(NiuVehicleAuthorizationTraceEvent(sequence: nextTraceSequence,
                                                       virtualTime: currentTime,
                                                       attempt: max(0, attempt),
                                                       state: state,
                                                       reason: reason,
                                                       offline: mode == .offlineSimulation))
        nextTraceSequence += 1
    }
}

public enum NiuVehicleAuthorizationSimulationScenario: Int, CaseIterable, Equatable, Sendable {
    case success = 0
    case rejection = 1
    case transientThenSuccess = 2
    case repeatedTimeout = 3
    case disconnectThenStaleReply = 4

    public var title: String {
        switch self {
        case .success: return "模拟成功（仅离线）"
        case .rejection: return "车辆拒绝（终止）"
        case .transientThenSuccess: return "暂时失败后重试成功"
        case .repeatedTimeout: return "连续超时直至用尽"
        case .disconnectThenStaleReply: return "断开/重连后丢弃过期回复"
        }
    }
}

public struct NiuVehicleAuthorizationSimulationResult: Equatable, Sendable {
    public let scenario: NiuVehicleAuthorizationSimulationScenario
    public let phase: NiuVehicleAuthorizationPhase
    public let outcome: NiuVehicleAuthorizationOutcome?
    public let attempts: Int
    public let trace: [NiuVehicleAuthorizationTraceEvent]
    public let ignoredResponseCount: Int

    public var succeededOffline: Bool {
        outcome?.isOffline == true
    }
}

/// Deterministic, instantaneous playback over the same engine used by a future
/// live adapter. It never touches a radio or an existing integration.
public enum NiuVehicleAuthorizationSimulation {
    public static func run(_ scenario: NiuVehicleAuthorizationSimulationScenario,
                           policy: NiuVehicleAuthorizationPolicy = .standard)
        -> NiuVehicleAuthorizationSimulationResult {
        let provider = NiuVehicleAuthorizationSimulationProvider()
        var now: TimeInterval = 0
        let engine = NiuVehicleAuthorizationEngine(mode: .offlineSimulation,
                                                   provider: provider,
                                                   policy: policy,
                                                   timeSource: { now })
        engine.begin(generation: 1, now: now)

        switch scenario {
        case .success:
            if let request = provider.lastRequest {
                provider.respond(to: request.identity, reply: .granted)
            }
        case .rejection:
            if let request = provider.lastRequest {
                provider.respond(to: request.identity, reply: .denied)
            }
        case .transientThenSuccess:
            if let request = provider.lastRequest {
                provider.respond(to: request.identity, reply: .transientFailure)
            }
            now += policy.initialBackoff
            engine.tick(now: now)
            if let request = provider.lastRequest {
                provider.respond(to: request.identity, reply: .granted)
            }
        case .repeatedTimeout:
            var guardCount = 0
            while guardCount < policy.maximumAttempts * 3 {
                switch engine.phase {
                case .requesting:
                    now += policy.responseTimeout
                    engine.tick(now: now)
                case .waitingToRetry(let nextAttempt):
                    var delay = policy.initialBackoff
                    for _ in 1..<max(1, nextAttempt - 1) {
                        delay = min(policy.maximumBackoff, delay * 2)
                    }
                    now += min(policy.maximumBackoff, delay)
                    engine.tick(now: now)
                default:
                    guardCount = policy.maximumAttempts * 3
                }
                guardCount += 1
            }
        case .disconnectThenStaleReply:
            guard let first = provider.lastRequest else { break }
            now = 1
            engine.disconnect(now: now)
            now = 2
            engine.reconnect(generation: 2, now: now)
            guard let second = provider.lastRequest,
                  second.identity != first.identity else { break }
            provider.respond(to: first.identity, reply: .granted)
            provider.respond(to: second.identity, reply: .granted)
        }

        let ignored = engine.trace.filter {
            $0.reason == .staleResponse || $0.reason == .duplicateResponse
        }.count
        return NiuVehicleAuthorizationSimulationResult(scenario: scenario,
                                                       phase: engine.phase,
                                                       outcome: engine.outcome,
                                                       attempts: engine.attemptCount,
                                                       trace: engine.trace,
                                                       ignoredResponseCount: ignored)
    }
}

/// Offline-only scripted responder for `NiuVehicleAuthorizationSimulation`. It
/// is not a live adapter and is never injected into a live engine.
private final class NiuVehicleAuthorizationSimulationProvider: NiuVehicleAuthorizationProvider {
    var isLiveAuthorizedAdapter: Bool { false }
    var authorizedConnectionGeneration: UInt64? { nil }

    private var responders: [NiuVehicleAuthorizationIdentity:
                                (NiuVehicleAuthorizationResponse) -> Void] = [:]
    private(set) var lastRequest: NiuVehicleAuthorizationRequest?

    func beginAuthorization(_ request: NiuVehicleAuthorizationRequest,
                            respond: @escaping (NiuVehicleAuthorizationResponse) -> Void) {
        lastRequest = request
        responders[request.identity] = respond
    }

    /// Retains old responders so the disconnect scenario can deliberately
    /// deliver a stale reply and prove that the engine discards it.
    func cancelAuthorization(_ identity: NiuVehicleAuthorizationIdentity) {}

    func respond(to identity: NiuVehicleAuthorizationIdentity,
                 reply: NiuVehicleAuthorizationReply) {
        responders[identity]?(NiuVehicleAuthorizationResponse(identity: identity, reply: reply))
    }
}

/// Bounded, in-memory BLE diagnostic log.
///
/// It stores only controlled event codes with numeric metadata and timestamps.
/// There is deliberately no free-text API, so raw bytes, identifiers, names,
/// credentials, user data and device error strings cannot be recorded. RX
/// notifications are aggregated and throttled; totals stay exact.
public struct NiuBLEDiagnosticLog {
    public enum TestKind: Int, Equatable {
        case notificationConfiguration = 1
        case sampleWrite = 2
        case navigationCompact = 3
        case navigationFull = 4
        case navigationImage = 5
    }

    public enum TestState: Int, Equatable {
        case started = 1
        case succeeded = 2
        case failed = 3
        case cancelled = 4
        case unavailable = 5
    }

    public enum Event: Equatable {
        case connected(serviceCount: Int)
        case serviceMatched(protocolVersion: Int,
                            notifyRole: Bool,
                            transmitRole: Bool,
                            acknowledgedWrite: Bool)
        case limits(withResponse: Int, withoutResponse: Int)
        case disconnected(code: Int)
        case notificationRequest(enable: Bool)
        case notificationConfirmed(enable: Bool, elapsedMilliseconds: Int)
        case notificationFailed(enable: Bool, elapsedMilliseconds: Int, errorCode: Int)
        case notificationTimedOut(enable: Bool, elapsedMilliseconds: Int)
        case notifications(count: Int, bytes: Int)
        case transmitStart(bytes: Int)
        case transmitComplete(bytes: Int, elapsedMilliseconds: Int)
        case transmitFailure(bytes: Int, errorCode: Int)
        case acknowledgement(group: Int, missing: Int)
        case test(kind: TestKind, state: TestState, packets: Int, bytes: Int)
        case vehicleAuthorization(offline: Bool,
                                  state: NiuVehicleAuthorizationLogState,
                                  attempt: Int,
                                  reason: NiuVehicleAuthorizationLogReason)
        case navigationStream(NiuNavigationStreamLog)
    }

    public struct Entry: Equatable {
        public let sequence: Int
        public let timestamp: Date
        public let event: Event

        public init(sequence: Int, timestamp: Date, event: Event) {
            self.sequence = sequence
            self.timestamp = timestamp
            self.event = event
        }
    }

    public let capacity: Int
    public let notificationAggregationInterval: TimeInterval

    public private(set) var entries: [Entry] = []
    public private(set) var droppedCount = 0
    public private(set) var startedAt: Date?
    public private(set) var rxPackets = 0
    public private(set) var rxBytes = 0
    public private(set) var txWrites = 0
    public private(set) var txBytes = 0
    public private(set) var txFailures = 0
    public private(set) var acknowledgedGroups = 0

    private var nextSequence = 1
    private var lastNotificationFlush: Date?
    private var pendingNotificationCount = 0
    private var pendingNotificationBytes = 0
    private var pendingNotificationStartedAt: Date?

    public init(capacity: Int = 256, notificationAggregationInterval: TimeInterval = 1) {
        self.capacity = max(1, capacity)
        let interval = notificationAggregationInterval.isFinite ? notificationAggregationInterval : 1
        self.notificationAggregationInterval = max(0, interval)
    }

    public var entryCount: Int { entries.count }

    public func elapsed(at date: Date) -> TimeInterval {
        guard let startedAt else { return 0 }
        return max(0, date.timeIntervalSince(startedAt))
    }

    public func recentEntries(limit: Int) -> ArraySlice<Entry> {
        guard limit > 0 else { return entries.suffix(0) }
        return entries.suffix(limit)
    }

    public mutating func record(_ event: Event, at date: Date) {
        if startedAt == nil {
            startedAt = date
        }
        switch event {
        case .notifications(let count, let bytes):
            rxPackets += max(0, count)
            rxBytes += max(0, bytes)
            pendingNotificationCount += max(0, count)
            pendingNotificationBytes += max(0, bytes)
            if pendingNotificationStartedAt == nil {
                pendingNotificationStartedAt = date
            }
            if let last = lastNotificationFlush,
               date.timeIntervalSince(last) < notificationAggregationInterval {
                return
            }
            flushPendingNotification(at: date)
        case .transmitStart(let bytes):
            flushPendingNotification(at: date)
            txWrites += 1
            txBytes += max(0, bytes)
            append(event, at: date)
        case .transmitFailure:
            flushPendingNotification(at: date)
            txFailures += 1
            append(event, at: date)
        case .acknowledgement:
            flushPendingNotification(at: date)
            acknowledgedGroups += 1
            append(event, at: date)
        default:
            flushPendingNotification(at: date)
            append(event, at: date)
        }
    }

    public mutating func flush(at date: Date) {
        flushPendingNotification(at: date)
    }

    public mutating func clear(at date: Date? = nil) {
        entries.removeAll()
        droppedCount = 0
        startedAt = date
        rxPackets = 0
        rxBytes = 0
        txWrites = 0
        txBytes = 0
        txFailures = 0
        acknowledgedGroups = 0
        nextSequence = 1
        lastNotificationFlush = nil
        pendingNotificationCount = 0
        pendingNotificationBytes = 0
        pendingNotificationStartedAt = nil
    }

    /// Emits a pending RX aggregate with its original timestamp, so a later
    /// non-notification event never appears before an earlier RX burst.
    private mutating func flushPendingNotification(at date: Date) {
        guard pendingNotificationCount > 0 || pendingNotificationBytes > 0 else { return }
        let timestamp = pendingNotificationStartedAt ?? date
        pendingNotificationStartedAt = nil
        lastNotificationFlush = date
        let aggregated = Event.notifications(count: pendingNotificationCount,
                                             bytes: pendingNotificationBytes)
        pendingNotificationCount = 0
        pendingNotificationBytes = 0
        append(aggregated, at: timestamp)
    }

    private mutating func append(_ event: Event, at date: Date) {
        if entries.count >= capacity {
            entries.removeFirst()
            droppedCount += 1
        }
        entries.append(Entry(sequence: nextSequence, timestamp: date, event: event))
        nextSequence += 1
    }
}

private extension Data {
    mutating func appendBigEndian(_ value: UInt16) {
        append(UInt8(truncatingIfNeeded: value >> 8))
        append(UInt8(truncatingIfNeeded: value))
    }

    mutating func appendBigEndian(_ value: UInt32) {
        append(UInt8(truncatingIfNeeded: value >> 24))
        append(UInt8(truncatingIfNeeded: value >> 16))
        append(UInt8(truncatingIfNeeded: value >> 8))
        append(UInt8(truncatingIfNeeded: value))
    }

    /// These readers require a zero-based normalized Data instance.
    func readBigEndianUInt16(at offset: Int) -> UInt16 {
        UInt16(self[offset]) << 8 | UInt16(self[offset + 1])
    }

    func readBigEndianUInt32(at offset: Int) -> UInt32 {
        UInt32(self[offset]) << 24
            | UInt32(self[offset + 1]) << 16
            | UInt32(self[offset + 2]) << 8
            | UInt32(self[offset + 3])
    }
}

// MARK: - Continuous navigation image stream (Foundation only)
//
// Transport-free state for the repeated local image test. An independently
// authorized provider may later inject capability and rate-sync evidence, but
// nothing here writes a radio. A local loopback success is never vehicle ACK.

public enum NiuNavigationImageSource: String, CaseIterable, Equatable, Sendable {
    case sample
    case currentProjection

    public var title: String {
        switch self {
        case .sample: return "动态样图"
        case .currentProjection: return "当前投屏画面"
        }
    }
}

public enum NiuNavigationFrameCadence: Int, CaseIterable, Equatable, Sendable {
    case one = 1
    case two = 2
    case five = 5

    public var interval: TimeInterval { 1 / Double(rawValue) }
    public var title: String { "\(rawValue) FPS" }
}

public enum NiuNavigationAuthorizationState: Equatable, Sendable {
    case noSession
    case staleGeneration(current: Int, expected: Int)
    case unsupported
    case navigationUnavailable
    case busy
    case disconnected
    case transportNotReady
    case rateNotReady
    case ready(generation: Int)

    public var isReady: Bool {
        if case .ready = self { return true }
        return false
    }

    public var detail: String {
        switch self {
        case .noSession:
            return "未接入已授权适配器：真实通道不可用，连续图片只能在本地回环中验证。"
        case .staleGeneration(let current, let expected):
            return "连接代已变更（适配器 \(current)，当前 \(expected)）：旧证据作废，需要重新同步。"
        case .unsupported:
            return "当前会话未提供导航图片能力，或能力未知。"
        case .navigationUnavailable:
            return "当前会话导航不可用。"
        case .busy:
            return "导航通道忙，请稍后重试。"
        case .disconnected:
            return "蓝牙已断开。"
        case .transportNotReady:
            return "传输通道尚未就绪。"
        case .rateNotReady:
            return "速率同步尚未确认。"
        case .ready:
            return "已授权且速率同步完成。"
        }
    }
}

/// Typed evidence that only a separately authorized provider may produce.
/// `navigationSupported == nil` means unknown and is never treated as ready.
public struct NiuNavigationAuthorizationEvidence: Equatable, Sendable {
    public var generation: Int
    public var hasSession: Bool
    public var connected: Bool
    public var navigationSupported: Bool?
    public var navigationAvailable: Bool
    public var busy: Bool
    public var transportReady: Bool
    public var rateReady: Bool

    public init(generation: Int,
                hasSession: Bool = true,
                connected: Bool = true,
                navigationSupported: Bool? = nil,
                navigationAvailable: Bool = true,
                busy: Bool = false,
                transportReady: Bool = true,
                rateReady: Bool = false) {
        self.generation = generation
        self.hasSession = hasSession
        self.connected = connected
        self.navigationSupported = navigationSupported
        self.navigationAvailable = navigationAvailable
        self.busy = busy
        self.transportReady = transportReady
        self.rateReady = rateReady
    }

    public func state(expectedGeneration: Int) -> NiuNavigationAuthorizationState {
        guard hasSession else { return .noSession }
        guard generation == expectedGeneration else {
            return .staleGeneration(current: generation, expected: expectedGeneration)
        }
        guard connected else { return .disconnected }
        guard navigationSupported == true else { return .unsupported }
        guard navigationAvailable else { return .navigationUnavailable }
        guard !busy else { return .busy }
        guard transportReady else { return .transportNotReady }
        guard rateReady else { return .rateNotReady }
        return .ready(generation: generation)
    }
}

public enum NiuNavigationSyncFailure: Int, Equatable, Sendable {
    case denied = 1
    case busy = 2
    case unsupported = 3
    case timeout = 4
    case disconnected = 5
    case revoked = 6
    case generationChanged = 7
    case transportLost = 8
    case capabilityLost = 9
    case cancelled = 10

    public var detail: String {
        switch self {
        case .denied: return "已授权适配器拒绝了速率同步。"
        case .busy: return "已授权适配器忙。"
        case .unsupported: return "已授权适配器不支持速率同步。"
        case .timeout: return "速率同步超时（5 秒）。"
        case .disconnected: return "速率同步期间连接断开。"
        case .revoked: return "授权已撤销或会话已失效。"
        case .generationChanged: return "连接代已变更，旧同步结果作废。"
        case .transportLost: return "传输通道已失去就绪状态。"
        case .capabilityLost: return "导航能力或可用性已失效。"
        case .cancelled: return "本地页面已离开，速率同步已取消。"
        }
    }
}

public enum NiuNavigationSyncPhase: Equatable, Sendable {
    case idle
    case unavailable(NiuNavigationAuthorizationState)
    case pending(generation: Int, attempt: Int, elapsedMilliseconds: Int)
    case confirmed(generation: Int, attempt: Int, elapsedMilliseconds: Int)
    case failed(generation: Int?, attempt: Int, reason: NiuNavigationSyncFailure)

    public var isPending: Bool {
        if case .pending = self { return true }
        return false
    }

    public var isConfirmed: Bool {
        if case .confirmed = self { return true }
        return false
    }
}

public enum NiuNavigationSyncReply: Equatable, Sendable {
    case confirmed
    case failed(NiuNavigationSyncFailure)
}

/// Small semantic coordinator for rate sync. It accepts only typed replies with
/// the current generation and current attempt, so stale or duplicate replies are
/// rejected even after a user-requested retry. Five-second timeout is checked
/// against caller-supplied monotonic time; no timer or sleep lives here.
public final class NiuNavigationSyncCoordinator {
    public static let timeoutInterval: TimeInterval = 5

    public private(set) var phase: NiuNavigationSyncPhase = .idle
    public private(set) var evidence: NiuNavigationAuthorizationEvidence?
    public private(set) var expectedGeneration = 0

    private var attempts = 0
    private var pendingStartedAt: TimeInterval?

    public init() {}

    @discardableResult
    public func update(evidence: NiuNavigationAuthorizationEvidence?,
                       expectedGeneration: Int) -> NiuNavigationSyncPhase {
        let previous = self.evidence
        let previousGeneration = self.expectedGeneration
        self.evidence = evidence
        self.expectedGeneration = expectedGeneration
        if phase.isPending || phase.isConfirmed {
            if evidence == nil || evidence?.hasSession == false {
                invalidate(.revoked)
            } else if previousGeneration != expectedGeneration
                        || previous?.generation != evidence?.generation {
                invalidate(.generationChanged)
            } else if evidence?.connected == false {
                invalidate(.disconnected)
            } else if evidence?.navigationSupported != true
                        || evidence?.navigationAvailable == false
                        || evidence?.busy == true {
                invalidate(.capabilityLost)
            } else if evidence?.transportReady == false {
                invalidate(.transportLost)
            }
        }
        return phase
    }

    @discardableResult
    public func start(now: TimeInterval) -> NiuNavigationSyncPhase {
        if phase.isPending || phase.isConfirmed { return phase }
        guard let evidence else {
            phase = .unavailable(.noSession)
            return phase
        }
        let state = evidence.state(expectedGeneration: expectedGeneration)
        switch state {
        case .rateNotReady:
            break
        case .ready:
            phase = .confirmed(generation: evidence.generation,
                               attempt: attempts,
                               elapsedMilliseconds: 0)
            return phase
        default:
            phase = .unavailable(state)
            return phase
        }
        attempts += 1
        pendingStartedAt = now
        phase = .pending(generation: evidence.generation, attempt: attempts, elapsedMilliseconds: 0)
        return phase
    }

    @discardableResult
    public func retry(now: TimeInterval) -> NiuNavigationSyncPhase {
        guard case .failed = phase else { return phase }
        phase = .idle
        return start(now: now)
    }

    @discardableResult
    public func expireIfNeeded(now: TimeInterval) -> Bool {
        guard case .pending(let generation, let attempt, _) = phase,
              let startedAt = pendingStartedAt else { return false }
        let elapsed = max(0, now - startedAt)
        if elapsed >= Self.timeoutInterval {
            pendingStartedAt = nil
            phase = .failed(generation: generation, attempt: attempt, reason: .timeout)
            return true
        }
        phase = .pending(generation: generation,
                         attempt: attempt,
                         elapsedMilliseconds: Int((elapsed * 1000).rounded()))
        return false
    }

    /// Returns true only when the reply is a valid answer to the current attempt.
    @discardableResult
    public func receive(_ reply: NiuNavigationSyncReply,
                        attempt: Int,
                        generation: Int,
                        now: TimeInterval) -> Bool {
        _ = expireIfNeeded(now: now)
        guard case .pending(let expectedGeneration, let currentAttempt, let elapsedMilliseconds) = phase,
              attempt == currentAttempt,
              generation == expectedGeneration,
              evidence?.generation == generation,
              evidence?.hasSession == true,
              evidence?.connected == true else { return false }
        pendingStartedAt = nil
        switch reply {
        case .confirmed:
            phase = .confirmed(generation: generation,
                               attempt: attempt,
                               elapsedMilliseconds: elapsedMilliseconds)
        case .failed(let reason):
            phase = .failed(generation: generation, attempt: attempt, reason: reason)
        }
        return true
    }

    public func invalidate(_ reason: NiuNavigationSyncFailure) {
        switch phase {
        case .pending(let generation, let attempt, _),
             .confirmed(let generation, let attempt, _):
            pendingStartedAt = nil
            phase = .failed(generation: generation, attempt: attempt, reason: reason)
        default:
            break
        }
    }

    public func detach() {
        evidence = nil
        pendingStartedAt = nil
        phase = .idle
    }
}

/// Fresh live snapshot supplied by the parent. `expectedGeneration` is the
/// current connection generation; `evidence` is nil when no live adapter exists.
public struct NiuNavigationCapabilitySnapshot: Equatable, Sendable {
    public let evidence: NiuNavigationAuthorizationEvidence?
    public let expectedGeneration: Int

    public init(evidence: NiuNavigationAuthorizationEvidence?, expectedGeneration: Int) {
        self.evidence = evidence
        self.expectedGeneration = expectedGeneration
    }
}

public struct NiuNavigationRateSyncReply: Equatable, Sendable {
    public let attempt: Int
    public let generation: Int
    public let outcome: NiuNavigationSyncReply

    public init(attempt: Int, generation: Int, outcome: NiuNavigationSyncReply) {
        self.attempt = attempt
        self.generation = generation
        self.outcome = outcome
    }
}

/// Optional capability+rate-sync interface implemented only by a separately
/// authorized navigation provider. It carries semantic evidence and typed
/// replies; it must never expose raw writes or grant readiness by itself.
public protocol NiuNavigationAuthorizedCapabilitySyncAdapter: AnyObject {
    var navigationCapabilityEvidence: NiuNavigationAuthorizationEvidence? { get }
    func requestNavigationRateSync(attempt: Int,
                                   generation: Int,
                                   completion: @escaping (NiuNavigationRateSyncReply) -> Void)
}

public enum NiuNavigationLocalScenario: Int, CaseIterable, Equatable, Sendable {
    case success
    case timeout

    public var title: String {
        switch self {
        case .success: return "成功"
        case .timeout: return "超时"
        }
    }
}

public enum NiuNavigationLocalSyncPhase: Equatable, Sendable {
    case idle
    case running(scenario: NiuNavigationLocalScenario, elapsedMilliseconds: Int)
    case succeeded(elapsedMilliseconds: Int)
    case timedOut(elapsedMilliseconds: Int)
}

/// Local-only rate-sync rehearsal. It uses real monotonic elapsed time and never
/// produces commands or live evidence.
public struct NiuNavigationLocalSyncSimulation {
    public static let successInterval: TimeInterval = 0.5
    public static let timeoutInterval: TimeInterval = 5

    public private(set) var phase: NiuNavigationLocalSyncPhase = .idle
    private var startedAt: TimeInterval?

    public init() {}

    @discardableResult
    public mutating func start(_ scenario: NiuNavigationLocalScenario,
                               now: TimeInterval) -> NiuNavigationLocalSyncPhase {
        startedAt = now
        phase = .running(scenario: scenario, elapsedMilliseconds: 0)
        return phase
    }

    @discardableResult
    public mutating func tick(now: TimeInterval) -> NiuNavigationLocalSyncPhase {
        guard case .running(let scenario, _) = phase, let startedAt else { return phase }
        let elapsed = max(0, now - startedAt)
        let limit = scenario == .success ? Self.successInterval : Self.timeoutInterval
        let milliseconds = Int((elapsed * 1000).rounded())
        if elapsed >= limit {
            self.startedAt = nil
            phase = scenario == .success
                ? .succeeded(elapsedMilliseconds: milliseconds)
                : .timedOut(elapsedMilliseconds: milliseconds)
        } else {
            phase = .running(scenario: scenario, elapsedMilliseconds: milliseconds)
        }
        return phase
    }

    public mutating func reset() {
        startedAt = nil
        phase = .idle
    }
}

public struct NiuNavigationStreamMetrics: Equatable, Sendable {
    public private(set) var capturedFrames = 0
    public private(set) var acceptedFrames = 0
    public private(set) var failedFrames = 0
    public private(set) var droppedFrames = 0
    public private(set) var completedFrames = 0
    public private(set) var successfulFrames = 0
    public private(set) var latencyTotalMilliseconds = 0.0
    public private(set) var startedAt: TimeInterval?
    public private(set) var endedAt: TimeInterval?

    public init() {}

    public mutating func begin(at now: TimeInterval) {
        self = NiuNavigationStreamMetrics()
        startedAt = now
    }

    public mutating func end(at now: TimeInterval) {
        guard let startedAt else { return }
        endedAt = max(startedAt, now)
    }

    public mutating func recordCaptured() { capturedFrames += 1 }
    public mutating func recordAccepted() { acceptedFrames += 1 }
    public mutating func recordDropped() { droppedFrames += 1 }

    public mutating func recordCompleted(success: Bool, latencyMilliseconds: Double) {
        completedFrames += 1
        if success { successfulFrames += 1 } else { failedFrames += 1 }
        latencyTotalMilliseconds += max(0, latencyMilliseconds)
    }

    public mutating func reset() { self = NiuNavigationStreamMetrics() }

    public func elapsed(at now: TimeInterval) -> TimeInterval {
        guard let startedAt else { return 0 }
        return max(0, (endedAt ?? now) - startedAt)
    }

    /// Successful share of completed transfers, not of captured frames.
    public var successPercent: Double? {
        guard completedFrames > 0 else { return nil }
        return Double(successfulFrames) / Double(completedFrames) * 100
    }

    public var meanLatencyMilliseconds: Double? {
        guard completedFrames > 0 else { return nil }
        return latencyTotalMilliseconds / Double(completedFrames)
    }

    public func successfulFPS(at now: TimeInterval) -> Double? {
        let elapsed = elapsed(at: now)
        guard elapsed > 0, successfulFrames > 0 else { return nil }
        return Double(successfulFrames) / elapsed
    }
}

public struct NiuNavigationFrame: Equatable, Sendable {
    public let id: Int
    public let generation: Int
    public let cadence: NiuNavigationFrameCadence

    public init(id: Int, generation: Int, cadence: NiuNavigationFrameCadence) {
        self.id = id
        self.generation = generation
        self.cadence = cadence
    }
}

public enum NiuNavigationFrameRejection: Int, Equatable, Sendable {
    case notRunning = 1
    case staleGeneration = 2
}

/// Bounded latest-only stream engine: one frame in flight and at most one
/// pending frame. New frames replace the pending one and count as dropped.
/// Completions carry a generation and frame ID, so late work after stop or
/// restart is ignored. The typed return values are the submission/result hooks
/// an authorized provider can reuse later; only local loopback is wired now.
public final class NiuNavigationFrameStreamEngine {
    public enum Submission: Equatable {
        case started(NiuNavigationFrame)
        case queued(NiuNavigationFrame, replaced: NiuNavigationFrame?)
        case rejected(NiuNavigationFrame, reason: NiuNavigationFrameRejection)
    }

    public enum Completion: Equatable {
        case startNext(NiuNavigationFrame)
        case finished(NiuNavigationFrame)
        case ignored(NiuNavigationFrame)
    }

    public private(set) var isRunning = false
    public private(set) var generation = 0
    public private(set) var inFlight: NiuNavigationFrame?
    public private(set) var pending: NiuNavigationFrame?
    public private(set) var metrics = NiuNavigationStreamMetrics()

    private var captureTimes: [Int: TimeInterval] = [:]

    public init() {}

    @discardableResult
    public func start(now: TimeInterval) -> Int {
        generation += 1
        isRunning = true
        inFlight = nil
        pending = nil
        captureTimes.removeAll()
        metrics.begin(at: now)
        return generation
    }

    public func stop(now: TimeInterval) {
        guard isRunning else { return }
        if inFlight != nil { metrics.recordDropped() }
        if pending != nil { metrics.recordDropped() }
        isRunning = false
        inFlight = nil
        pending = nil
        captureTimes.removeAll()
        metrics.end(at: now)
    }

    public func resetMetrics() {
        guard !isRunning else { return }
        metrics.reset()
    }

    @discardableResult
    public func submit(_ frame: NiuNavigationFrame, now: TimeInterval) -> Submission {
        guard isRunning, frame.generation == generation else {
            return .rejected(frame, reason: isRunning ? .staleGeneration : .notRunning)
        }
        metrics.recordCaptured()
        captureTimes[frame.id] = now
        if inFlight == nil {
            inFlight = frame
            metrics.recordAccepted()
            return .started(frame)
        }
        let replaced = pending
        if let replaced {
            captureTimes.removeValue(forKey: replaced.id)
            metrics.recordDropped()
        }
        pending = frame
        return .queued(frame, replaced: replaced)
    }

    @discardableResult
    public func complete(_ frame: NiuNavigationFrame,
                         success: Bool,
                         now: TimeInterval) -> Completion {
        guard isRunning,
              frame.generation == generation,
              inFlight?.id == frame.id else {
            return .ignored(frame)
        }
        let capturedAt = captureTimes.removeValue(forKey: frame.id) ?? now
        let latency = max(0, (now - capturedAt) * 1000)
        metrics.recordCompleted(success: success, latencyMilliseconds: latency)
        inFlight = nil
        if let next = pending {
            pending = nil
            inFlight = next
            metrics.recordAccepted()
            return .startNext(next)
        }
        return .finished(frame)
    }
}

public enum NiuNavigationStreamLogPhase: Int, Equatable, Sendable {
    case started = 1
    case stopped = 2
    case failed = 3
    case timedOut = 4
    case syncConfirmed = 5
}

/// Sanitized low-frequency summary. It deliberately carries no bytes, frame
/// IDs, device data or free text.
public struct NiuNavigationStreamLog: Equatable, Sendable {
    public let local: Bool
    public let phase: NiuNavigationStreamLogPhase
    public let completedFrames: Int
    public let failureCode: Int

    public init(local: Bool,
                phase: NiuNavigationStreamLogPhase,
                completedFrames: Int = 0,
                failureCode: Int = 0) {
        self.local = local
        self.phase = phase
        self.completedFrames = completedFrames
        self.failureCode = failureCode
    }
}
