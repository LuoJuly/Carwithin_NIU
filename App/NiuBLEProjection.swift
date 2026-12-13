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
// the static analysis. The other enum cases are semantic messages for a future
// authorized transport; they are not invented wire commands.

public enum NiuBLEProjectionError: Error, Equatable, CustomStringConvertible {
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

    public init(minimumFileBytes: Int = 2048,
                maximumFileBytes: Int = 256 * 1024,
                chunkGroupSize: Int = 30,
                maxRetriesPerGroup: Int = 3,
                acknowledgementTimeout: TimeInterval = 5,
                checksum: NiuBLEProjectionChecksum = .sum16,
                maxPayloadBudget: Int? = nil) {
        self.minimumFileBytes = minimumFileBytes
        self.maximumFileBytes = maximumFileBytes
        self.chunkGroupSize = chunkGroupSize
        self.maxRetriesPerGroup = maxRetriesPerGroup
        self.acknowledgementTimeout = acknowledgementTimeout
        self.checksum = checksum
        self.maxPayloadBudget = maxPayloadBudget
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
              (configuration.maxPayloadBudget ?? 1) > 0 else {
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
        let transportBudget = NiuBLEProjectionFraming.payloadBudget(mtu: transport.mtu,
                                                                    protocolVersion: transport.protocolVersion)
        let budget = configuration.maxPayloadBudget.map { min($0, transportBudget) } ?? transportBudget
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

#if canImport(UIKit)
public enum NiuBLEProjectionImageRenderer {
    public static let canvasWidth = 345
    public static let canvasHeight = 255

    // Aspect-fit the image onto a 345x255 black matte with renderer scale 1.
    // UIImage.size is already orientation-adjusted; UIImage.draw applies the
    // source orientation exactly once.
    public static func render(_ image: UIImage) -> UIImage? {
        let target = CGSize(width: canvasWidth, height: canvasHeight)
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: target, format: format)
        return renderer.image { context in
            context.cgContext.setFillColor(UIColor.black.cgColor)
            context.cgContext.fill(CGRect(origin: .zero, size: target))

            let scale = min(CGFloat(canvasWidth) / size.width,
                            CGFloat(canvasHeight) / size.height)
            let drawSize = CGSize(width: size.width * scale, height: size.height * scale)
            let rect = CGRect(x: (CGFloat(canvasWidth) - drawSize.width) / 2,
                              y: (CGFloat(canvasHeight) - drawSize.height) / 2,
                              width: drawSize.width,
                              height: drawSize.height)
            image.draw(in: rect)
        }
    }

    public static func renderJPEG(_ image: UIImage, quality: Double) -> Data? {
        guard let rendered = render(image) else { return nil }
        return jpegData(from: rendered, quality: quality)
    }

    public static func jpegData(from image: UIImage, quality: Double) -> Data? {
        let clamped = min(max(quality, 0), 1)
        return image.jpegData(compressionQuality: CGFloat(clamped))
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
