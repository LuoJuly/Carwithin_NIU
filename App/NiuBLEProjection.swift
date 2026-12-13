import Foundation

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
// Only the navigation-image metadata bytes and the zero-indexed JPEG chunk
// payload bytes are asserted by the static analysis. The other enum cases are
// semantic messages for a future authorized transport; they are not invented
// wire commands.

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

    public init(completed: Bool,
                integrityVerified: Bool,
                byteCount: Int,
                chunkCount: Int,
                ackGroupCount: Int,
                retransmissionCount: Int,
                simulatedDropIndex: UInt16?,
                payloadBudget: Int,
                error: NiuBLEProjectionError?) {
        self.completed = completed
        self.integrityVerified = integrityVerified
        self.byteCount = byteCount
        self.chunkCount = chunkCount
        self.ackGroupCount = ackGroupCount
        self.retransmissionCount = retransmissionCount
        self.simulatedDropIndex = simulatedDropIndex
        self.payloadBudget = payloadBudget
        self.error = error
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
    private var confirmedThrough: Int?
    private var dropped = false
    private var acknowledgements: [NiuBLEProjectionAcknowledgement] = []

    private(set) var ackGroupCount = 0
    private(set) var retransmissionCount = 0
    private(set) var simulatedDropIndex: UInt16?
    private(set) var protocolViolation: String?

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

    func popAcknowledgement() -> NiuBLEProjectionAcknowledgement? {
        acknowledgements.isEmpty ? nil : acknowledgements.removeFirst()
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
            acknowledgements.removeAll()
            ackGroupCount = 0
            retransmissionCount = 0
            simulatedDropIndex = nil
            protocolViolation = nil
        case .metadata(let value):
            guard let descriptor else {
                protocolViolation = "metadata before transfer start"
                return
            }
            guard value == descriptor.metadata else {
                protocolViolation = "metadata does not match transfer start"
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
            acknowledgements.append(NiuBLEProjectionAcknowledgement(
                sessionToken: sessionToken,
                confirmedThroughIndex: throughIndex,
                missingIndices: missing
            ))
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
            error: loopbackError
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
}
