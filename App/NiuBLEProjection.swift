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
    case transportFailure
    case nonMonotonicTime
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
        case .transportFailure: return "transport send failed"
        case .nonMonotonicTime: return "monotonic clock moved backwards"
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
        return (byteLength + payloadBudget - 1) / payloadBudget
    }
}

public enum NiuBLEProjectionPacing {
    // 2 s below 30 km/h, 3 s at or above 30 km/h, safe 3 s fallback.
    public static func interval(speedKmh: Double?) -> TimeInterval {
        guard let speedKmh = speedKmh else { return 3 }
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

    public init(sessionToken: UInt32, confirmedThroughIndex: UInt16) {
        self.sessionToken = sessionToken
        self.confirmedThroughIndex = confirmedThroughIndex
    }
}

// An explicitly supplied, already-authorized transport. Implementations are
// responsible for the actual radio/wire behavior and for reporting truthful
// connection and session state.
public protocol NiuBLEProjectionTransport: AnyObject {
    var sessionToken: UInt32 { get }
    var isConnected: Bool { get }
    var mtu: Int { get }
    var protocolVersion: Int { get }
    func send(_ message: NiuBLEProjectionMessage) throws
}

public struct NiuBLEProjectionConfiguration {
    public var minimumFileBytes: Int
    public var maximumFileBytes: Int
    public var chunkGroupSize: Int
    public var maxRetriesPerGroup: Int
    public var acknowledgementTimeout: TimeInterval
    public var checksum: NiuBLEProjectionChecksum

    public init(minimumFileBytes: Int = 2048,
                maximumFileBytes: Int = 256 * 1024,
                chunkGroupSize: Int = 30,
                maxRetriesPerGroup: Int = 3,
                acknowledgementTimeout: TimeInterval = 5,
                checksum: NiuBLEProjectionChecksum = .sum16) {
        self.minimumFileBytes = minimumFileBytes
        self.maximumFileBytes = maximumFileBytes
        self.chunkGroupSize = chunkGroupSize
        self.maxRetriesPerGroup = maxRetriesPerGroup
        self.acknowledgementTimeout = acknowledgementTimeout
        self.checksum = checksum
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
        guard configuration.minimumFileBytes > 0,
              configuration.maximumFileBytes >= configuration.minimumFileBytes,
              configuration.chunkGroupSize > 0,
              configuration.chunkGroupSize <= Int(UInt16.max),
              configuration.maxRetriesPerGroup >= 0,
              configuration.acknowledgementTimeout > 0 else {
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
        guard fileData.count >= configuration.minimumFileBytes else {
            throw NiuBLEProjectionError.fileTooSmall(fileData.count)
        }
        guard fileData.count <= configuration.maximumFileBytes else {
            throw NiuBLEProjectionError.fileTooLarge(fileData.count)
        }
        guard fileData.count <= Int(UInt32.max) else {
            throw NiuBLEProjectionError.fileTooLarge(fileData.count)
        }

        let metadata = try NiuBLEProjectionMetadata(width: width,
                                                    height: height,
                                                    byteLength: UInt32(fileData.count))
        let budget = NiuBLEProjectionFraming.payloadBudget(mtu: transport.mtu,
                                                           protocolVersion: transport.protocolVersion)
        guard budget > 0 else {
            throw NiuBLEProjectionError.invalidTransport
        }
        let count = NiuBLEProjectionFraming.chunkCount(byteLength: fileData.count,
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
            checksumValue: checksum.value(for: fileData)
        )

        self.fileData = fileData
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
        do {
            try record(now: now)
        } catch {
            return state
        }
        guard transport.isConnected else {
            fail(.disconnected)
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
        guard transport.isConnected else {
            let error = NiuBLEProjectionError.disconnected
            fail(error)
            throw error
        }
        try record(now: now)

        guard case .awaitingAcknowledgement(let expected, _) = state else {
            let error = NiuBLEProjectionError.unexpectedAcknowledgement(
                expected: expectedIndex,
                received: acknowledgement.confirmedThroughIndex
            )
            fail(error)
            throw error
        }
        guard acknowledgement.sessionToken == transport.sessionToken else {
            let error = NiuBLEProjectionError.sessionMismatch(
                expected: transport.sessionToken,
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
        try emit(.confirmRequest(throughIndex: expectedIndex))

        self.groupStart = start
        self.expectedIndex = expectedIndex
        self.groupSentAt = now
        self.state = .awaitingAcknowledgement(expectedIndex: expectedIndex,
                                              attempt: attempt)
    }

    private func emit(_ message: NiuBLEProjectionMessage) throws {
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
        fileData = Data()
    }

    private func fail(_ error: NiuBLEProjectionError) {
        state = .failed(error)
        fileData = Data()
    }

    private func record(now: TimeInterval) throws {
        if let lastNow = lastNow, now < lastNow {
            let error = NiuBLEProjectionError.nonMonotonicTime
            fail(error)
            throw error
        }
        lastNow = now
    }
}

#if canImport(UIKit)
public enum NiuBLEProjectionImageRenderer {
    public static let canvasWidth = 345
    public static let canvasHeight = 255

    // Aspect-fit the image onto a 345x255 black matte with renderer scale 1.
    // UIImage.draw applies the source orientation, and the aspect calculation
    // uses the orientation-adjusted display size.
    public static func render(_ image: UIImage) -> UIImage? {
        let target = CGSize(width: canvasWidth, height: canvasHeight)
        let size = displaySize(of: image)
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

    private static func displaySize(of image: UIImage) -> CGSize {
        switch image.imageOrientation {
        case .left, .leftMirrored, .right, .rightMirrored:
            return CGSize(width: image.size.height, height: image.size.width)
        default:
            return image.size
        }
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
