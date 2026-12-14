import Foundation

#if canImport(UIKit)
import UIKit
#endif

// Local smoke harness for App/NiuBLEProjection.swift.
//
// Build with Swift on a machine that has it, for example:
//   swiftc -parse-as-library App/NiuBLEProjection.swift Tools/NiuBLEProjectionSmoke.swift -o niu-ble-smoke
//
// It uses the real sender and a mock peer. No radio, network, credentials or
// vehicle connection is involved.

private struct MockPeerFailure: Error {}

private final class MockPeer: NiuBLEProjectionTransport {
    var sessionToken: UInt32
    var isConnected = true
    var mtu: Int
    var protocolVersion: Int

    var failSends = false
    var ignoreConfirms = 0
    var ackIndexOverride: UInt16?
    var ackSessionOverride: UInt32?
    var deliverAcknowledgementsSynchronously = false
    var acknowledgementHandler: ((NiuBLEProjectionAcknowledgement) -> Void)?

    private(set) var messages: [NiuBLEProjectionMessage] = []
    private(set) var descriptor: NiuBLEProjectionTransferDescriptor?
    private(set) var metadata: NiuBLEProjectionMetadata?
    private(set) var chunks: [UInt16: Data] = [:]
    private(set) var confirmRequests: [UInt16] = []
    private(set) var protocolViolation: String?
    var acknowledgements: [NiuBLEProjectionAcknowledgement] = []

    init(sessionToken: UInt32 = 0x1234_5678, mtu: Int, protocolVersion: Int) {
        self.sessionToken = sessionToken
        self.mtu = mtu
        self.protocolVersion = protocolVersion
    }

    func send(_ message: NiuBLEProjectionMessage) throws {
        if failSends {
            throw MockPeerFailure()
        }
        messages.append(message)

        switch message {
        case .transferStart(let value):
            descriptor = value
            metadata = value.metadata
            chunks.removeAll()
            confirmRequests.removeAll()
            acknowledgements.removeAll()
            protocolViolation = nil
        case .metadata(let value):
            metadata = value
        case .dataChunk(let index, let payload):
            guard let descriptor = descriptor else {
                protocolViolation = "data chunk before transfer start"
                return
            }
            guard Int(index) < Int(descriptor.chunkCount) else {
                protocolViolation = "chunk index \(index) outside descriptor"
                return
            }
            guard !payload.isEmpty, payload.count <= descriptor.payloadBudget else {
                protocolViolation = "chunk \(index) has invalid length \(payload.count)"
                return
            }
            chunks[index] = payload
        case .confirmRequest(let throughIndex):
            confirmRequests.append(throughIndex)
            guard let descriptor = descriptor, descriptor.chunkCount > 0 else {
                protocolViolation = "confirm before transfer start"
                return
            }
            let lastIndex = descriptor.chunkCount - 1
            guard throughIndex <= lastIndex else {
                protocolViolation = "confirm \(throughIndex) outside descriptor"
                return
            }
            for index in 0...Int(throughIndex) {
                if chunks[UInt16(index)] == nil {
                    protocolViolation = "missing chunk \(index) at confirm \(throughIndex)"
                    return
                }
            }
            if ignoreConfirms > 0 {
                ignoreConfirms -= 1
                return
            }
            var ackIndex = ackIndexOverride ?? throughIndex
            if ackIndex > lastIndex {
                ackIndex = lastIndex
            }
            let session = ackSessionOverride ?? sessionToken
            let acknowledgement = NiuBLEProjectionAcknowledgement(
                sessionToken: session,
                confirmedThroughIndex: ackIndex
            )
            if deliverAcknowledgementsSynchronously, let handler = acknowledgementHandler {
                handler(acknowledgement)
            } else {
                acknowledgements.append(acknowledgement)
            }
        }
    }

    func reassembledData() -> Data? {
        guard let descriptor = descriptor, let metadata = metadata else { return nil }
        var output = Data()
        for index in 0..<Int(descriptor.chunkCount) {
            guard let chunk = chunks[UInt16(index)] else { return nil }
            output.append(chunk)
        }
        guard output.count == Int(metadata.byteLength) else { return nil }
        return output
    }
}

private final class MockNavigationChannel: NiuBLEProjectionNavigationChannel {
    var connectionGeneration: UInt32 = 0x100
    var isReady = true
    var protocolVersion = 21
    var mtu = 100
    var maximumWriteLength = 32
    var autoComplete = true
    var completeWithFailure = false
    var encode: (NiuBLEProjectionMessage) -> Data = { _ in Data([0x01, 0x02]) }

    private(set) var frames: [Data] = []
    private(set) var completions: [(Result<Void, Error>) -> Void] = []

    func encodeNavigationFrame(_ message: NiuBLEProjectionMessage) throws -> Data {
        encode(message)
    }

    func writeNavigationFrame(_ frame: Data,
                              completion: @escaping (Result<Void, Error>) -> Void) {
        frames.append(frame)
        if autoComplete {
            completion(completeWithFailure ? .failure(MockPeerFailure()) : .success(()))
        } else {
            completions.append(completion)
        }
    }

    func finishNext(_ result: Result<Void, Error>) {
        completions.removeFirst()(result)
    }
}

@main
struct NiuBLEProjectionSmoke {
    static func main() {
        var failures = 0

        func check(_ condition: Bool, _ name: String) {
            if condition {
                print("ok - \(name)")
            } else {
                print("FAIL - \(name)")
                failures += 1
            }
        }

        func expectError(_ name: String,
                         _ expected: NiuBLEProjectionError,
                         _ body: () throws -> Void) {
            do {
                try body()
                check(false, "\(name): expected \(expected)")
            } catch let error as NiuBLEProjectionError {
                check(error == expected, "\(name): got \(error), expected \(expected)")
            } catch {
                check(false, "\(name): unexpected non-module error \(error)")
            }
        }

        func expectAckError(_ name: String,
                            _ expected: NiuBLEProjectionInnerAckError,
                            _ body: () throws -> Void) {
            do {
                try body()
                check(false, "\(name): expected \(expected)")
            } catch let error as NiuBLEProjectionInnerAckError {
                check(error == expected, "\(name): got \(error), expected \(expected)")
            } catch {
                check(false, "\(name): unexpected non-ACK error \(error)")
            }
        }

        func expectNavigationError(_ name: String,
                                   _ expected: NiuNavigationAssemblyError,
                                   _ body: () throws -> Void) {
            do {
                try body()
                check(false, "\(name): expected \(expected)")
            } catch let error as NiuNavigationAssemblyError {
                check(error == expected, "\(name): got \(error), expected \(expected)")
            } catch {
                check(false, "\(name): unexpected non-navigation error \(error)")
            }
        }

        func hex(_ data: Data) -> String {
            return data.map { String(format: "%02X", $0) }.joined(separator: " ")
        }

        func drain(_ peer: MockPeer,
                   _ sender: NiuBLEProjectionSender,
                   now: TimeInterval) throws {
            while !peer.acknowledgements.isEmpty {
                let ack = peer.acknowledgements.removeFirst()
                try sender.receive(ack, now: now)
            }
        }

        // Shared known-answer data; the Python reference uses the same values.
        let knownMetadata = try! NiuBLEProjectionMetadata(width: 345,
                                                          height: 255,
                                                          byteLength: 12345)
        check(hex(knownMetadata.encoded) == "01 59 00 FF 00 00 30 39 00 01 00 00",
              "known metadata bytes")
        check(NiuBLEProjectionChecksum.sum16.value(for: Data("NiuBLE".utf8)) == 0x01FF,
              "known type-1 sum16")
        let testCRC = NiuBLEProjectionChecksum.reflectedCRC32(polynomial: 0xEDB88320)
        check(testCRC.value(for: Data("123456789".utf8)) == 0x2DFD2D88,
              "known type-2 CRC32 with test polynomial")

        // Canonical 13-byte navigation file info: 0x01 + unchanged metadata.
        let knownFileInfo = try! NiuBLEProjectionFileInfo(width: 345,
                                                          height: 255,
                                                          byteLength: 12345)
        check(hex(knownFileInfo.encoded) == "01 01 59 00 FF 00 00 30 39 00 01 00 00",
              "known 13-byte file info")
        check(knownFileInfo.encoded.count == NiuBLEProjectionFileInfo.encodedLength,
              "file info encoded length is 13")
        check(NiuBLEProjectionFileInfo(encoded: knownFileInfo.encoded) == knownFileInfo,
              "file info round trip")
        var wrongKind = knownFileInfo.encoded
        wrongKind[0] = 0x02
        check(NiuBLEProjectionFileInfo(encoded: wrongKind) == nil,
              "file info rejects wrong kind")
        check(NiuBLEProjectionFileInfo(encoded: Data(knownFileInfo.encoded.dropLast())) == nil,
              "file info rejects short length")
        var zeroWidth = knownFileInfo.encoded
        zeroWidth[1] = 0
        zeroWidth[2] = 0
        check(NiuBLEProjectionFileInfo(encoded: zeroWidth) == nil,
              "file info rejects zero width")
        var badFlags = knownFileInfo.encoded
        badFlags[9] = 0
        badFlags[10] = 2
        check(NiuBLEProjectionFileInfo(encoded: badFlags) == nil,
              "file info rejects non-canonical flags")

        // Verified INNER ACK data field: 4-byte echoed UInt32 + 14-byte group.
        check(NiuBLEProjectionInnerAck.groupLength == 14
                && NiuBLEProjectionInnerAck.encodedLength == 18,
              "INNER ACK 14/18-byte lengths")
        let successPacket = try! NiuBLEProjectionInnerAckCodec.encode(echoedIndex: 29,
                                                                      status: .success)
        check(hex(successPacket) == "00 00 00 1D 00 00 00 00 00 00 00 00 00 00 00 00 00 00",
              "known INNER ACK success bytes")
        let successAck = try! NiuBLEProjectionInnerAckCodec.decode(successPacket,
                                                                   expectedEchoedIndex: 29,
                                                                   group: 0...29)
        check(successAck.echoedIndex == 29
                && successAck.status == .success
                && successAck.missingIndices.isEmpty,
              "INNER ACK success decodes")
        let successGroup = successPacket.subdata(in: 4..<18)
        let successGroupDecoded = try! NiuBLEProjectionInnerAckCodec.decodeGroup(successGroup,
                                                                                 group: 0...29)
        check(successGroupDecoded.status == .success
                && successGroupDecoded.missingIndices.isEmpty,
              "INNER ACK 14-byte group decodes")

        let missingPacket = try! NiuBLEProjectionInnerAckCodec.encode(echoedIndex: 29,
                                                                      status: .missing,
                                                                      missingIndices: [0, 5, 29])
        let missingAck = try! NiuBLEProjectionInnerAckCodec.decode(missingPacket,
                                                                   expectedEchoedIndex: 29,
                                                                   group: 0...29)
        check(missingAck.status == .missing
                && missingAck.missingIndices == [0, 5, 29],
              "INNER ACK missing list decodes")
        let semanticAck = missingAck.semanticAcknowledgement(sessionToken: 0xABCD,
                                                             confirmedThroughIndex: 29)
        check(semanticAck.sessionToken == 0xABCD
                && semanticAck.confirmedThroughIndex == 29
                && semanticAck.missingIndices == [0, 5, 29],
              "INNER ACK bridges to semantic acknowledgement")

        expectAckError("INNER ACK short length", .invalidLength(17)) {
            _ = try NiuBLEProjectionInnerAckCodec.decode(Data(successPacket.prefix(17)),
                                                         expectedEchoedIndex: 29,
                                                         group: 0...29)
        }
        expectAckError("INNER ACK stale echo",
                       .staleEchoedIndex(expected: 30, received: 29)) {
            _ = try NiuBLEProjectionInnerAckCodec.decode(successPacket,
                                                         expectedEchoedIndex: 30,
                                                         group: 0...29)
        }
        expectAckError("INNER ACK missing count 0", .invalidMissingCount(0)) {
            _ = try NiuBLEProjectionInnerAckCodec.decode(
                rawInnerAck(echoedIndex: 29, status: 1, count: 0, missing: []),
                expectedEchoedIndex: 29,
                group: 0...29
            )
        }
        expectAckError("INNER ACK missing count 7", .invalidMissingCount(7)) {
            _ = try NiuBLEProjectionInnerAckCodec.decode(
                rawInnerAck(echoedIndex: 29, status: 1, count: 7, missing: []),
                expectedEchoedIndex: 29,
                group: 0...29
            )
        }
        expectAckError("INNER ACK duplicate missing", .duplicateMissingIndex(4)) {
            _ = try NiuBLEProjectionInnerAckCodec.decode(
                rawInnerAck(echoedIndex: 29, status: 1, count: 2, missing: [4, 4]),
                expectedEchoedIndex: 29,
                group: 0...29
            )
        }
        expectAckError("INNER ACK missing out of window", .missingIndexOutOfWindow(30)) {
            _ = try NiuBLEProjectionInnerAckCodec.decode(
                rawInnerAck(echoedIndex: 29, status: 1, count: 1, missing: [30]),
                expectedEchoedIndex: 29,
                group: 0...29
            )
        }
        expectAckError("INNER ACK success with missing", .invalidMissingCount(1)) {
            _ = try NiuBLEProjectionInnerAckCodec.decode(
                rawInnerAck(echoedIndex: 29, status: 0, count: 1, missing: []),
                expectedEchoedIndex: 29,
                group: 0...29
            )
        }
        expectAckError("INNER ACK checksum status", .checksumFailure) {
            _ = try NiuBLEProjectionInnerAckCodec.decode(
                rawInnerAck(echoedIndex: 29, status: 2, count: 0, missing: []),
                expectedEchoedIndex: 29,
                group: 0...29
            )
        }
        expectAckError("INNER ACK unstable status", .unstable) {
            _ = try NiuBLEProjectionInnerAckCodec.decode(
                rawInnerAck(echoedIndex: 29, status: 3, count: 0, missing: []),
                expectedEchoedIndex: 29,
                group: 0...29
            )
        }
        expectAckError("INNER ACK wrong sequence status", .wrongSequence) {
            _ = try NiuBLEProjectionInnerAckCodec.decode(
                rawInnerAck(echoedIndex: 29, status: 4, count: 0, missing: []),
                expectedEchoedIndex: 29,
                group: 0...29
            )
        }
        expectAckError("INNER ACK unknown status", .unknownStatus(0x7F)) {
            _ = try NiuBLEProjectionInnerAckCodec.decode(
                rawInnerAck(echoedIndex: 29, status: 0x7F, count: 0, missing: []),
                expectedEchoedIndex: 29,
                group: 0...29
            )
        }
        expectAckError("INNER ACK encode duplicate", .duplicateMissingIndex(4)) {
            _ = try NiuBLEProjectionInnerAckCodec.encode(echoedIndex: 1,
                                                         status: .missing,
                                                         missingIndices: [4, 4])
        }
        expectAckError("INNER ACK encode checksum", .checksumFailure) {
            _ = try NiuBLEProjectionInnerAckCodec.encode(echoedIndex: 1,
                                                         status: .checksum)
        }

        check(NiuBLEProjectionFraming.payloadBudget(mtu: 23, protocolVersion: 20) == 15,
              "payload budget MTU 23 / v20")
        check(NiuBLEProjectionFraming.payloadBudget(mtu: 23, protocolVersion: 21) == 8,
              "payload budget MTU 23 / v21")
        check(NiuBLEProjectionFraming.payloadBudget(mtu: 100, protocolVersion: 20) == 89,
              "payload budget MTU 100 / v20")
        check(NiuBLEProjectionFraming.payloadBudget(mtu: 100, protocolVersion: 21) == 82,
              "payload budget MTU 100 / v21")
        check(NiuBLEProjectionFraming.chunkCount(byteLength: 100, payloadBudget: 15) == 7,
              "chunk count 100 / 15")
        check(NiuBLEProjectionPacing.interval(speedKmh: nil) == 3,
              "pacing fallback")
        check(NiuBLEProjectionPacing.interval(speedKmh: 29.9) == 2,
              "pacing below 30 km/h")
        check(NiuBLEProjectionPacing.interval(speedKmh: 30) == 3,
              "pacing at 30 km/h")
        check(NiuBLEProjectionPacing.interval(speedKmh: Double.nan) == 3,
              "pacing non-finite speed fallback")

        let vector = Data((0..<100).map { UInt8($0) })
        check(vector.subdata(in: 90..<100).count == 10,
              "known last chunk length 10")

        let configuration = NiuBLEProjectionConfiguration()
        let payload = syntheticPayload(count: 5000)
        let peer = MockPeer(mtu: 100, protocolVersion: 21)
        let sender = try! NiuBLEProjectionSender(transport: peer, configuration: configuration)

        try! sender.begin(fileData: payload,
                          width: 345,
                          height: 255,
                          speedKmh: nil,
                          now: 0)
        try! drain(peer, sender, now: 0)

        check(peer.protocolViolation == nil, "peer saw no protocol violation")
        check(sender.state == .completed, "loopback transfer completed")
        check(peer.reassembledData() == payload, "loopback reassembled exact bytes")
        check(peer.descriptor?.payloadBudget == 82, "descriptor uses budget 82")
        check(peer.descriptor?.chunkCount == 61, "descriptor uses 61 chunks")
        check(peer.confirmRequests == [29, 59, 60], "confirm each group of 30 and last")
        check(peer.descriptor?.checksumValue == UInt32(sum16(payload)),
              "descriptor checksum matches payload")
        check(sender.jpegQuality == 0.70, "quality steps to 0.70 after first ACK")

        // A peer that ACKs synchronously from inside send() must not lose the
        // ACK because the sender entered its waiting state too late.
        let synchronousPeer = MockPeer(mtu: 100, protocolVersion: 21)
        synchronousPeer.deliverAcknowledgementsSynchronously = true
        let synchronousSender = try! NiuBLEProjectionSender(transport: synchronousPeer,
                                                            configuration: configuration)
        synchronousPeer.acknowledgementHandler = { [weak synchronousSender] ack in
            guard let sender = synchronousSender else { return }
            _ = try? sender.receive(ack, now: 0)
        }
        try! synchronousSender.begin(fileData: payload,
                                     width: 345,
                                     height: 255,
                                     speedKmh: nil,
                                     now: 0)
        check(synchronousSender.state == .completed,
              "synchronous ACK completes before begin returns")
        check(synchronousPeer.acknowledgements.isEmpty,
              "synchronous ACK was not queued twice")
        check(synchronousPeer.reassembledData() == payload,
              "synchronous ACK reassembled exact bytes")
        check(synchronousPeer.confirmRequests == [29, 59, 60],
              "synchronous ACK kept group confirms")

        // A Data slice with a non-zero startIndex must be normalized to zero.
        let prefix = Data([0xAA, 0xBB, 0xCC, 0xDD, 0xEE])
        let outer = prefix + payload
        let sliced = outer[prefix.count...]
        let slicePeer = MockPeer(mtu: 100, protocolVersion: 21)
        let sliceSender = try! NiuBLEProjectionSender(transport: slicePeer,
                                                      configuration: configuration)
        try! sliceSender.begin(fileData: sliced,
                               width: 345,
                               height: 255,
                               speedKmh: nil,
                               now: 0)
        try! drain(slicePeer, sliceSender, now: 0)
        check(sliceSender.state == .completed, "Data slice transfer completes")
        check(slicePeer.reassembledData() == Data(sliced),
              "Data slice reassembled exact bytes")
        check(slicePeer.descriptor?.metadata.byteLength == UInt32(payload.count),
              "Data slice metadata length is zero-based")

        expectError("pacing below 3 s fallback",
                    .pacingWait(remaining: 0.5)) {
            try sender.begin(fileData: payload,
                             width: 345,
                             height: 255,
                             speedKmh: nil,
                             now: 2.5)
        }
        check(sender.state == .completed, "pacing rejection leaves completed state")

        sender.restart()
        check(sender.jpegQuality == 0.50, "restart resets quality to 0.50")

        // Missing first ACK: retry the same group, then finish.
        let retryPeer = MockPeer(mtu: 100, protocolVersion: 21)
        retryPeer.ignoreConfirms = 1
        let retrySender = try! NiuBLEProjectionSender(transport: retryPeer,
                                                      configuration: configuration)
        try! retrySender.begin(fileData: payload,
                               width: 345,
                               height: 255,
                               speedKmh: nil,
                               now: 0)
        check(retryPeer.confirmRequests.count == 1, "retry peer ignored first confirm")
        retrySender.tick(now: 5.1)
        check(retryPeer.confirmRequests.count == 2, "timeout retried the group")
        if case .awaitingAcknowledgement(_, let retryAttempt) = retrySender.state {
            check(retryAttempt == 1, "retry attempt count is 1")
        } else {
            check(false, "retry sender still awaiting acknowledgement")
        }
        try! drain(retryPeer, retrySender, now: 5.1)
        check(retrySender.state == .completed, "retry eventually completes")
        check(retryPeer.reassembledData() == payload, "retry reassembled exact bytes")

        // Never ACK: bounded retries must fail closed.
        let timeoutPeer = MockPeer(mtu: 100, protocolVersion: 21)
        timeoutPeer.ignoreConfirms = 10
        let timeoutSender = try! NiuBLEProjectionSender(transport: timeoutPeer,
                                                        configuration: configuration)
        try! timeoutSender.begin(fileData: payload,
                                 width: 345,
                                 height: 255,
                                 speedKmh: nil,
                                 now: 0)
        for instant in [5.1, 10.2, 15.3, 20.4] {
            timeoutSender.tick(now: instant)
        }
        if case .failed(.acknowledgementTimeout(let attempts)) = timeoutSender.state {
            check(attempts == 4, "timeout fails after bounded attempts")
        } else {
            check(false, "timeout sender failed closed, got \(timeoutSender.state)")
        }
        check(timeoutPeer.confirmRequests.count == 4, "timeout sent initial plus 3 retries")

        // Wrong index and wrong session are rejected.
        let wrongPeer = MockPeer(mtu: 100, protocolVersion: 21)
        wrongPeer.ackIndexOverride = 0
        let wrongSender = try! NiuBLEProjectionSender(transport: wrongPeer,
                                                      configuration: configuration)
        try! wrongSender.begin(fileData: payload,
                               width: 345,
                               height: 255,
                               speedKmh: nil,
                               now: 0)
        let wrongAck = wrongPeer.acknowledgements.removeFirst()
        expectError("stale ack index",
                    .staleAcknowledgement(expected: 29, received: 0)) {
            try wrongSender.receive(wrongAck, now: 0)
        }
        check(wrongSender.state == .failed(.staleAcknowledgement(expected: 29, received: 0)),
              "stale ack fails closed")

        let sessionPeer = MockPeer(mtu: 100, protocolVersion: 21)
        sessionPeer.ackSessionOverride = 0xDEAD_BEEF
        let sessionSender = try! NiuBLEProjectionSender(transport: sessionPeer,
                                                        configuration: configuration)
        try! sessionSender.begin(fileData: payload,
                                 width: 345,
                                 height: 255,
                                 speedKmh: nil,
                                 now: 0)
        let sessionAck = sessionPeer.acknowledgements.removeFirst()
        expectError("stale session",
                    .sessionMismatch(expected: sessionPeer.sessionToken,
                                     received: 0xDEAD_BEEF)) {
            try sessionSender.receive(sessionAck, now: 0)
        }

        // A live token change fails the current file closed. restart() binds
        // the transport's new per-file token for a fresh transfer.
        let rotationPeer = MockPeer(sessionToken: 0x1111_2222,
                                    mtu: 100,
                                    protocolVersion: 21)
        let rotationSender = try! NiuBLEProjectionSender(transport: rotationPeer,
                                                         configuration: configuration)
        try! rotationSender.begin(fileData: payload,
                                  width: 345,
                                  height: 255,
                                  speedKmh: nil,
                                  now: 0)
        rotationPeer.sessionToken = 0x3333_4444
        rotationSender.tick(now: 1)
        check(rotationSender.state == .failed(.sessionMismatch(expected: 0x1111_2222,
                                                               received: 0x3333_4444)),
              "live session change fails closed")
        rotationSender.restart()
        try! rotationSender.begin(fileData: payload,
                                  width: 345,
                                  height: 255,
                                  speedKmh: nil,
                                  now: 2)
        try! drain(rotationPeer, rotationSender, now: 2)
        check(rotationSender.state == .completed,
              "restart binds the new session token")
        check(rotationPeer.reassembledData() == payload,
              "post-restart transfer reassembled exact bytes")

        // Disconnect and transport failure fail closed.
        let disconnectPeer = MockPeer(mtu: 100, protocolVersion: 21)
        let disconnectSender = try! NiuBLEProjectionSender(transport: disconnectPeer,
                                                           configuration: configuration)
        try! disconnectSender.begin(fileData: payload,
                                    width: 345,
                                    height: 255,
                                    speedKmh: nil,
                                    now: 0)
        disconnectPeer.isConnected = false
        disconnectSender.tick(now: 1)
        check(disconnectSender.state == .failed(.disconnected),
              "disconnect fails closed")

        let brokenPeer = MockPeer(mtu: 100, protocolVersion: 21)
        brokenPeer.failSends = true
        let brokenSender = try! NiuBLEProjectionSender(transport: brokenPeer,
                                                       configuration: configuration)
        expectError("transport send failure", .transportFailure) {
            try brokenSender.begin(fileData: payload,
                                   width: 345,
                                   height: 255,
                                   speedKmh: nil,
                                   now: 0)
        }

        // Boundary checks.
        let smallPeer = MockPeer(mtu: 100, protocolVersion: 21)
        let smallSender = try! NiuBLEProjectionSender(transport: smallPeer,
                                                      configuration: configuration)
        expectError("file below 2048 bytes", .fileTooSmall(2047)) {
            try smallSender.begin(fileData: Data(count: 2047),
                                  width: 345,
                                  height: 255,
                                  speedKmh: nil,
                                  now: 0)
        }

        let smallLimitConfiguration = NiuBLEProjectionConfiguration(maximumFileBytes: 4096)
        let largePeer = MockPeer(mtu: 100, protocolVersion: 21)
        let largeSender = try! NiuBLEProjectionSender(transport: largePeer,
                                                      configuration: smallLimitConfiguration)
        expectError("file above configured maximum", .fileTooLarge(5000)) {
            try largeSender.begin(fileData: payload,
                                  width: 345,
                                  height: 255,
                                  speedKmh: nil,
                                  now: 0)
        }

        let badMetadataPeer = MockPeer(mtu: 100, protocolVersion: 21)
        let badMetadataSender = try! NiuBLEProjectionSender(transport: badMetadataPeer,
                                                            configuration: configuration)
        expectError("zero width metadata", .invalidMetadata) {
            try badMetadataSender.begin(fileData: Data(count: 2048),
                                        width: 0,
                                        height: 255,
                                        speedKmh: nil,
                                        now: 0)
        }

        let badTransportPeer = MockPeer(mtu: 1, protocolVersion: 20)
        let badTransportSender = try! NiuBLEProjectionSender(transport: badTransportPeer,
                                                             configuration: configuration)
        expectError("MTU leaves no payload budget", .invalidTransport) {
            try badTransportSender.begin(fileData: Data(count: 2048),
                                         width: 345,
                                         height: 255,
                                         speedKmh: nil,
                                         now: 0)
        }

        let hugeConfiguration = NiuBLEProjectionConfiguration(maximumFileBytes: 100000)
        let hugePeer = MockPeer(mtu: 9, protocolVersion: 20)
        let hugeSender = try! NiuBLEProjectionSender(transport: hugePeer,
                                                     configuration: hugeConfiguration)
        expectError("chunk count exceeds UInt16", .tooManyChunks(65536)) {
            try hugeSender.begin(fileData: Data(count: 65536),
                                 width: 345,
                                 height: 255,
                                 speedKmh: nil,
                                 now: 0)
        }

        let busyPeer = MockPeer(mtu: 100, protocolVersion: 21)
        let busySender = try! NiuBLEProjectionSender(transport: busyPeer,
                                                     configuration: configuration)
        try! busySender.begin(fileData: payload,
                              width: 345,
                              height: 255,
                              speedKmh: nil,
                              now: 0)
        expectError("one file at a time", .busy) {
            try busySender.begin(fileData: payload,
                                 width: 345,
                                 height: 255,
                                 speedKmh: nil,
                                 now: 1)
        }

        let clockPeer = MockPeer(mtu: 100, protocolVersion: 21)
        let clockSender = try! NiuBLEProjectionSender(transport: clockPeer,
                                                      configuration: configuration)
        try! clockSender.begin(fileData: payload,
                               width: 345,
                               height: 255,
                               speedKmh: nil,
                               now: 10)
        clockSender.tick(now: 9)
        check(clockSender.state == .failed(.nonMonotonicTime),
              "clock regression fails closed")

        // A stale ACK is rejected before it can advance the monotonic clock.
        let staleClockPeer = MockPeer(mtu: 100, protocolVersion: 21)
        staleClockPeer.ackIndexOverride = 0
        let staleClockSender = try! NiuBLEProjectionSender(transport: staleClockPeer,
                                                           configuration: configuration)
        try! staleClockSender.begin(fileData: payload,
                                    width: 345,
                                    height: 255,
                                    speedKmh: nil,
                                    now: 0)
        let staleClockAck = staleClockPeer.acknowledgements.removeFirst()
        expectError("stale ack before clock update",
                    .staleAcknowledgement(expected: 29, received: 0)) {
            try staleClockSender.receive(staleClockAck, now: -5)
        }
        check(staleClockSender.state == .failed(.staleAcknowledgement(expected: 29,
                                                                      received: 0)),
              "stale ack beats clock regression")

        let nonFinitePeer = MockPeer(mtu: 100, protocolVersion: 21)
        let nonFiniteSender = try! NiuBLEProjectionSender(transport: nonFinitePeer,
                                                          configuration: configuration)
        expectError("non-finite begin time", .invalidTime) {
            try nonFiniteSender.begin(fileData: payload,
                                      width: 345,
                                      height: 255,
                                      speedKmh: nil,
                                      now: .nan)
        }
        check(nonFiniteSender.state == .failed(.invalidTime),
              "non-finite begin time fails closed")

        let nonFiniteTickPeer = MockPeer(mtu: 100, protocolVersion: 21)
        let nonFiniteTickSender = try! NiuBLEProjectionSender(transport: nonFiniteTickPeer,
                                                              configuration: configuration)
        try! nonFiniteTickSender.begin(fileData: payload,
                                       width: 345,
                                       height: 255,
                                       speedKmh: nil,
                                       now: 0)
        nonFiniteTickSender.tick(now: .infinity)
        check(nonFiniteTickSender.state == .failed(.invalidTime),
              "non-finite tick time fails closed")

        let infiniteTimeoutConfiguration = NiuBLEProjectionConfiguration(
            acknowledgementTimeout: .infinity
        )
        do {
            _ = try NiuBLEProjectionSender(transport: nonFinitePeer,
                                           configuration: infiniteTimeoutConfiguration)
            check(false, "non-finite timeout rejected")
        } catch let error as NiuBLEProjectionError {
            check(error == .invalidConfiguration,
                  "non-finite timeout rejected")
        } catch {
            check(false, "non-finite timeout returned unexpected error")
        }

        check(NiuBLEControllerStateMapping.state(for: .systemConnected,
                                                 authorizedSessionReady: true) == .systemConnected,
              "system connected never implies ready")
        check(NiuBLEControllerStateMapping.state(for: .serviceDetected,
                                                 authorizedSessionReady: false) == .serviceDetectedWaitingForAuthorizedSession,
              "service detected waits for authorized session")
        check(NiuBLEControllerStateMapping.state(for: .serviceDetected,
                                                 authorizedSessionReady: true) == .ready,
              "explicit ready session maps ready")
        check(NiuBLEControllerStateMapping.state(for: .disconnected,
                                                 authorizedSessionReady: true) == .disconnected,
              "disconnect wins over stale readiness")

        let loopbackPayload = syntheticPayload(count: 5000)
        let normalLoopback = NiuBLEProjectionLoopback.run(
            fileData: loopbackPayload, width: 345, height: 255,
            mtu: 100, protocolVersion: 21, minimumFileBytes: 1,
            payloadLimit: nil, chunkGroupSize: 30, busyTimeout: 0.2,
            simulateDropAt: nil
        )
        check(normalLoopback.completed && normalLoopback.integrityVerified,
              "loopback normal transfer and integrity")
        check(normalLoopback.chunkCount == 61 && normalLoopback.ackGroupCount == 3,
              "loopback normal 61 chunks / 3 ACK groups including tail")
        check(normalLoopback.retransmissionCount == 0 && normalLoopback.simulatedDropIndex == nil,
              "loopback normal no retransmit")
        check(normalLoopback.fileInfoVerified,
              "loopback consumes canonical 13-byte file info")
        check(normalLoopback.decodedAcknowledgementCount == 3,
              "loopback decodes each INNER ACK byte field")

        let droppedLoopback = NiuBLEProjectionLoopback.run(
            fileData: loopbackPayload, width: 345, height: 255,
            mtu: 100, protocolVersion: 21, minimumFileBytes: 1,
            payloadLimit: nil, chunkGroupSize: 30, busyTimeout: 0.2,
            simulateDropAt: 0
        )
        check(droppedLoopback.completed && droppedLoopback.integrityVerified,
              "loopback one dropped chunk reassembles exactly")
        check(droppedLoopback.simulatedDropIndex == 0 && droppedLoopback.retransmissionCount == 1,
              "loopback deliberate loss retransmitted once")
        check(droppedLoopback.ackGroupCount == 3,
              "loopback selective retransmit does not add an ACK group")

        let regressionLoopback = NiuBLEProjectionLoopback.run(
            fileData: syntheticPayload(count: 12345), width: 345, height: 255,
            mtu: 100, protocolVersion: 21, minimumFileBytes: 1,
            payloadLimit: nil, chunkGroupSize: 30, busyTimeout: 0.2,
            simulateDropAt: 0
        )
        check(regressionLoopback.completed && regressionLoopback.integrityVerified,
              "loopback 12345-byte regression completed with exact bytes")
        check(regressionLoopback.chunkCount == 151 && regressionLoopback.ackGroupCount == 6,
              "loopback 12345-byte regression counts 6 completed ACK groups")
        check(regressionLoopback.retransmissionCount == 1 && regressionLoopback.simulatedDropIndex == 0,
              "loopback 12345-byte regression retransmits dropped index 0 once")

        let oneByteGroupLoopback = NiuBLEProjectionLoopback.run(
            fileData: syntheticPayload(count: 12345), width: 345, height: 255,
            mtu: 100, protocolVersion: 21, minimumFileBytes: 1,
            payloadLimit: 1, chunkGroupSize: 1, busyTimeout: 0.2,
            simulateDropAt: 0
        )
        check(oneByteGroupLoopback.completed && oneByteGroupLoopback.integrityVerified,
              "loopback payload 1 / group 1 completes 12345 chunks")
        check(oneByteGroupLoopback.chunkCount == 12345
                && oneByteGroupLoopback.ackGroupCount == 12345
                && oneByteGroupLoopback.payloadBudget == 1,
              "loopback payload 1 / group 1 counts 12345 completed ACK groups")
        check(oneByteGroupLoopback.retransmissionCount == 1
                && oneByteGroupLoopback.simulatedDropIndex == 0,
              "loopback payload 1 / group 1 retransmits index 0 once")

        let skippedLoopback = NiuBLEProjectionLoopback.run(
            fileData: loopbackPayload, width: 345, height: 255,
            mtu: 100, protocolVersion: 21, minimumFileBytes: 6000,
            payloadLimit: nil, chunkGroupSize: 30, busyTimeout: 0.2,
            simulateDropAt: nil
        )
        check(!skippedLoopback.completed && !skippedLoopback.integrityVerified,
              "loopback minimum skip reports no success")
        check(skippedLoopback.error == .fileTooSmall(5000),
              "loopback minimum skip error")

        let manualCapLoopback = NiuBLEProjectionLoopback.run(
            fileData: syntheticPayload(count: 500), width: 345, height: 255,
            mtu: 100, protocolVersion: 21, minimumFileBytes: 1,
            payloadLimit: 20, chunkGroupSize: 30, busyTimeout: 0.2,
            simulateDropAt: nil
        )
        check(manualCapLoopback.completed && manualCapLoopback.integrityVerified
                && manualCapLoopback.payloadBudget == 20,
              "loopback manual payload cap")
        let zeroMinimumLoopback = NiuBLEProjectionLoopback.run(
            fileData: syntheticPayload(count: 10), width: 64, height: 64,
            mtu: 100, protocolVersion: 21, minimumFileBytes: 0,
            payloadLimit: nil, chunkGroupSize: 30, busyTimeout: 0.2,
            simulateDropAt: nil
        )
        check(zeroMinimumLoopback.completed && zeroMinimumLoopback.integrityVerified,
              "loopback minimum 0 allows non-empty file")

        let invalidMissingPeer = MockPeer(mtu: 100, protocolVersion: 21)
        let invalidMissingSender = try! NiuBLEProjectionSender(transport: invalidMissingPeer,
                                                               configuration: configuration)
        try! invalidMissingSender.begin(fileData: payload,
                                        width: 345, height: 255,
                                        speedKmh: nil, now: 0)
        do {
            try invalidMissingSender.receive(
                NiuBLEProjectionAcknowledgement(sessionToken: invalidMissingPeer.sessionToken,
                                                confirmedThroughIndex: 29,
                                                missingIndices: [30]),
                now: 0
            )
            check(false, "invalid missing index rejected")
        } catch let error as NiuBLEProjectionError {
            check(error == .invalidMissingIndices, "invalid missing index rejected")
        } catch {
            check(false, "invalid missing index unexpected error")
        }
        check(invalidMissingSender.state == .failed(.invalidMissingIndices),
              "invalid missing index fails closed")

        // Internal navigation transport: no UI wiring, but fake-channel tests cover
        // single-flight writes, stale generations, write limits, notification binding
        // and timeout fail-closed behavior.
        let serialChannel = MockNavigationChannel()
        serialChannel.autoComplete = false
        let serialTransport = NiuBLEProjectionNavigationTransport(channel: serialChannel,
                                                                  timeout: 2)
        try! serialTransport.send(.confirmRequest(throughIndex: 1))
        check(serialChannel.frames.count == 1,
              "navigation transport starts one write")
        try! serialTransport.send(.confirmRequest(throughIndex: 2))
        check(serialChannel.frames.count == 1 && serialTransport.pendingWriteCount == 1,
              "navigation transport serializes queued writes")
        serialChannel.finishNext(.success(()))
        check(serialChannel.frames.count == 2,
              "navigation transport starts next after completion")
        serialChannel.finishNext(.success(()))
        check(serialTransport.state == .idle,
              "navigation transport returns idle")
        check(serialTransport.observedMaximumWriteLength == 32,
              "navigation transport records observed write limit")

        let writeErrorChannel = MockNavigationChannel()
        writeErrorChannel.autoComplete = false
        let writeErrorTransport = NiuBLEProjectionNavigationTransport(channel: writeErrorChannel,
                                                                       timeout: 2)
        try! writeErrorTransport.send(.confirmRequest(throughIndex: 0))
        writeErrorChannel.finishNext(.failure(MockPeerFailure()))
        check(writeErrorTransport.state == .failed(.writeFailed),
              "navigation transport write error fails closed")
        check(!writeErrorTransport.isConnected,
              "navigation transport write error disconnects")

        let staleChannel = MockNavigationChannel()
        let staleTransport = NiuBLEProjectionNavigationTransport(channel: staleChannel,
                                                                 timeout: 2)
        let boundGeneration = staleTransport.sessionToken
        staleChannel.connectionGeneration = boundGeneration &+ 1
        check(!staleTransport.isConnected,
              "navigation transport rejects changed generation")
        do {
            try staleTransport.send(.confirmRequest(throughIndex: 0))
            check(false, "navigation transport stale send rejected")
        } catch let error as NiuBLEProjectionNavigationTransportError {
            check(error == .staleConnection,
                  "navigation transport stale send rejected")
        } catch {
            check(false, "navigation transport stale send unexpected error")
        }

        let limitChannel = MockNavigationChannel()
        limitChannel.maximumWriteLength = 1
        limitChannel.encode = { _ in Data([0x01, 0x02]) }
        let limitTransport = NiuBLEProjectionNavigationTransport(channel: limitChannel,
                                                                 timeout: 2)
        do {
            try limitTransport.send(.confirmRequest(throughIndex: 0))
            check(false, "navigation transport write limit rejected")
        } catch let error as NiuBLEProjectionNavigationTransportError {
            check(error == .writeLimitExceeded(limit: 1),
                  "navigation transport write limit rejected")
        } catch {
            check(false, "navigation transport write limit unexpected error")
        }
        check(limitTransport.state == .failed(.writeLimitExceeded(limit: 1)),
              "navigation transport write limit fails closed")

        let notifyChannel = MockNavigationChannel()
        let notifyTransport = NiuBLEProjectionNavigationTransport(channel: notifyChannel,
                                                                  timeout: 2)
        var deliveredNotifications = 0
        notifyTransport.setNotificationObserver { _ in deliveredNotifications += 1 }
        notifyTransport.deliverNotification(Data([0x01]), generation: boundGeneration)
        check(deliveredNotifications == 1,
              "navigation transport delivers bound notification")
        notifyTransport.deliverNotification(Data([0x02]),
                                            generation: boundGeneration &+ 1)
        check(deliveredNotifications == 1,
              "navigation transport drops stale notification")
        notifyChannel.isReady = false
        notifyTransport.deliverNotification(Data([0x03]), generation: boundGeneration)
        check(deliveredNotifications == 1,
              "navigation transport drops notification after disconnect")

        let timeoutChannel = MockNavigationChannel()
        timeoutChannel.autoComplete = false
        let timeoutTransport = NiuBLEProjectionNavigationTransport(channel: timeoutChannel,
                                                                   timeout: 0.05)
        try! timeoutTransport.send(.confirmRequest(throughIndex: 0))
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        check(timeoutTransport.state == .failed(.timedOut),
              "navigation transport timeout fails closed")
        timeoutTransport.invalidate()
        check(timeoutTransport.state == .closed,
              "navigation transport invalidates")

        #if canImport(UIKit)
        let sourceSize = CGSize(width: 640, height: 480)
        let sourceFormat = UIGraphicsImageRendererFormat()
        sourceFormat.scale = 1
        let source = UIGraphicsImageRenderer(size: sourceSize,
                                             format: sourceFormat).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 320, height: 480))
            UIColor.blue.setFill()
            context.fill(CGRect(x: 320, y: 0, width: 320, height: 480))
        }
        check(NiuBLEProjectionImageRenderer.render(source)?.size
                == CGSize(width: 345, height: 255),
              "UIKit render is 345x255")
        if let cgImage = source.cgImage {
            let rotated = UIImage(cgImage: cgImage,
                                  scale: 1,
                                  orientation: .right)
            check(NiuBLEProjectionImageRenderer.render(rotated)?.size
                    == CGSize(width: 345, height: 255),
                  "UIKit oriented render is 345x255")
        }
        check(NiuBLEProjectionImageRenderer.render(source)?.scale == 1,
              "UIKit render scale is 1")
        let jpeg50 = NiuBLEProjectionImageRenderer.renderJPEG(source, quality: 0.50)
        check(jpeg50 != nil && (jpeg50?.count ?? 0) >= 2048,
              "UIKit JPEG at 0.50 meets minimum size")
        check(jpeg50?.first == 0xFF && jpeg50?.last == 0xD9,
              "UIKit JPEG has SOI/EOI markers")
        #endif

        // MARK: Navigation sender over the authorized transport (queued writes + ACKs)

        let queueChannel = MockNavigationChannel()
        queueChannel.mtu = 30
        queueChannel.protocolVersion = 21
        queueChannel.maximumWriteLength = 32
        queueChannel.encode = { _ in Data([0x7A]) }
        let queueTransport = NiuBLEProjectionNavigationTransport(channel: queueChannel, timeout: 1)
        let queueSender = try! NiuBLEProjectionSender(
            transport: queueTransport,
            configuration: NiuBLEProjectionConfiguration(minimumFileBytes: 1,
                                                         maximumFileBytes: 1024,
                                                         chunkGroupSize: 2,
                                                         acknowledgementTimeout: 1)
        )
        let queueData = Data(repeating: 0x41, count: 40)
        try! queueSender.begin(fileData: queueData,
                               width: 4,
                               height: 4,
                               speedKmh: nil,
                               now: 0)
        check(queueSender.state == .awaitingAcknowledgement(expectedIndex: 1, attempt: 0),
              "navigation sender waits for the first group ACK")
        check(queueTransport.pendingWriteCount == 0,
              "navigation transport drains queued writes")
        check(queueChannel.frames.count == 5,
              "navigation sender wrote transfer start, metadata and first group")

        let wrongSessionAck = NiuBLEProjectionAcknowledgement(
            sessionToken: queueTransport.sessionToken &+ 1,
            confirmedThroughIndex: 1
        )
        check(!NiuBLEProjectionAckGate.accepts(wrongSessionAck,
                                               sessionToken: queueTransport.sessionToken,
                                               chunkCount: 4),
              "ACK gate rejects a stale session before the sender sees it")
        let inRangeAck = NiuBLEProjectionAcknowledgement(
            sessionToken: queueTransport.sessionToken,
            confirmedThroughIndex: 1
        )
        check(NiuBLEProjectionAckGate.accepts(inRangeAck,
                                              sessionToken: queueTransport.sessionToken,
                                              chunkCount: 4),
              "ACK gate accepts a bound in-range acknowledgement")
        check(!NiuBLEProjectionAckGate.accepts(
                NiuBLEProjectionAcknowledgement(sessionToken: queueTransport.sessionToken,
                                                confirmedThroughIndex: 4),
                sessionToken: queueTransport.sessionToken,
                chunkCount: 4),
              "ACK gate rejects an out-of-range group")
        check(!NiuBLEProjectionAckGate.accepts(
                NiuBLEProjectionAcknowledgement(sessionToken: queueTransport.sessionToken,
                                                confirmedThroughIndex: 1,
                                                missingIndices: [1, 1]),
                sessionToken: queueTransport.sessionToken,
                chunkCount: 4),
              "ACK gate rejects duplicate missing indices")

        try! queueSender.receive(inRangeAck, now: 1)
        check(queueSender.state == .awaitingAcknowledgement(expectedIndex: 3, attempt: 0),
              "navigation sender advances after a validated ACK")
        try! queueSender.receive(NiuBLEProjectionAcknowledgement(
                                    sessionToken: queueTransport.sessionToken,
                                    confirmedThroughIndex: 3),
                                 now: 2)
        check(queueSender.state == .completed,
              "navigation sender completes after all validated ACKs")

        let deadChannel = MockNavigationChannel()
        deadChannel.isReady = false
        let deadTransport = NiuBLEProjectionNavigationTransport(channel: deadChannel, timeout: 1)
        check(!deadTransport.isConnected,
              "navigation transport reports a missing authorized channel")
        do {
            try deadTransport.send(.confirmRequest(throughIndex: 0))
            check(false, "navigation transport rejects send without a ready channel")
        } catch let error as NiuBLEProjectionNavigationTransportError {
            check(error == .staleConnection,
                  "navigation transport rejects send without a ready channel")
        } catch {
            check(false, "navigation transport unexpected error without a ready channel")
        }

        let failingChannel = MockNavigationChannel()
        failingChannel.encode = { _ in Data([0x01]) }
        failingChannel.completeWithFailure = true
        let failingTransport = NiuBLEProjectionNavigationTransport(channel: failingChannel,
                                                                   timeout: 1)
        let failingSender = try! NiuBLEProjectionSender(
            transport: failingTransport,
            configuration: NiuBLEProjectionConfiguration(minimumFileBytes: 1,
                                                         maximumFileBytes: 1024,
                                                         chunkGroupSize: 2,
                                                         acknowledgementTimeout: 1)
        )
        var beginFailed = false
        do {
            try failingSender.begin(fileData: Data(repeating: 0x42, count: 40),
                                    width: 4,
                                    height: 4,
                                    speedKmh: nil,
                                    now: 0)
        } catch {
            beginFailed = true
        }
        check(beginFailed, "navigation sender fails closed on a GATT write error")
        check(failingSender.state == .failed(.disconnected),
              "navigation sender observes the closed transport after the GATT write error")
        check(failingTransport.state == .failed(.writeFailed),
              "navigation transport records the GATT write error")

        // MARK: Diagnostic log (bounded, throttled, privacy-preserving)

        var diagnosticLog = NiuBLEDiagnosticLog(capacity: 4, notificationAggregationInterval: 1)
        let logStart = Date(timeIntervalSince1970: 1_700_000_000)
        diagnosticLog.record(.connected(serviceCount: 3), at: logStart)
        diagnosticLog.record(.limits(withResponse: 20, withoutResponse: 182), at: logStart)
        check(diagnosticLog.entryCount == 2, "diagnostic log records events")
        diagnosticLog.record(.notifications(count: 2, bytes: 10),
                             at: logStart.addingTimeInterval(0.2))
        diagnosticLog.record(.notifications(count: 3, bytes: 15),
                             at: logStart.addingTimeInterval(0.4))
        check(diagnosticLog.entryCount == 3, "diagnostic log throttles RX notification bursts")
        check(diagnosticLog.rxPackets == 5 && diagnosticLog.rxBytes == 25,
              "diagnostic log keeps exact throttled RX totals")
        diagnosticLog.flush(at: logStart.addingTimeInterval(0.5))
        check(diagnosticLog.entryCount == 4, "diagnostic log flush emits pending RX")
        if case .notifications(let aggregatedCount, let aggregatedBytes)? = diagnosticLog.entries.last?.event {
            check(aggregatedCount == 3 && aggregatedBytes == 15,
                  "diagnostic log aggregates RX counts")
        } else {
            check(false, "diagnostic log aggregates RX counts")
        }

        diagnosticLog.record(.transmitStart(bytes: 20), at: logStart.addingTimeInterval(0.6))
        diagnosticLog.record(.transmitComplete(bytes: 20, elapsedMilliseconds: 7),
                             at: logStart.addingTimeInterval(0.7))
        diagnosticLog.record(.transmitStart(bytes: 20), at: logStart.addingTimeInterval(0.75))
        diagnosticLog.record(.transmitFailure(bytes: 20, errorCode: 6),
                             at: logStart.addingTimeInterval(0.8))
        check(diagnosticLog.txWrites == 2 && diagnosticLog.txBytes == 40,
              "diagnostic log totals TX writes")
        check(diagnosticLog.txFailures == 1, "diagnostic log totals TX failures")
        diagnosticLog.record(.acknowledgement(group: 29, missing: 0),
                             at: logStart.addingTimeInterval(0.9))
        check(diagnosticLog.acknowledgedGroups == 1, "diagnostic log totals confirmed ACKs")
        check(diagnosticLog.elapsed(at: logStart.addingTimeInterval(2)) == 2,
              "diagnostic log reports elapsed time")

        for code in 0..<10 {
            diagnosticLog.record(.disconnected(code: code), at: logStart.addingTimeInterval(3))
        }
        check(diagnosticLog.entryCount == 4, "diagnostic log stays bounded")
        check(diagnosticLog.droppedCount == 15, "diagnostic log counts dropped entries")
        check(diagnosticLog.entries.map { $0.sequence } ==
                diagnosticLog.entries.map { $0.sequence }.sorted(),
              "diagnostic log keeps sequence order")
        check(diagnosticLog.recentEntries(limit: 2).count == 2,
              "diagnostic log exposes recent entries")

        var orderLog = NiuBLEDiagnosticLog(capacity: 8, notificationAggregationInterval: 10)
        let orderStart = Date(timeIntervalSince1970: 1_700_000_100)
        orderLog.record(.connected(serviceCount: 1), at: orderStart)
        orderLog.record(.notifications(count: 2, bytes: 8),
                        at: orderStart.addingTimeInterval(0.1))
        orderLog.record(.notifications(count: 1, bytes: 4),
                        at: orderStart.addingTimeInterval(0.2))
        orderLog.record(.transmitStart(bytes: 12), at: orderStart.addingTimeInterval(0.3))
        check(orderLog.entryCount == 4,
              "diagnostic log flushes pending RX before a TX event")
        if orderLog.entries.count == 4,
           case .notifications(let burstCount, let burstBytes) = orderLog.entries[2].event,
           case .transmitStart(let firstTX) = orderLog.entries[3].event {
            check(burstCount == 1 && burstBytes == 4 && firstTX == 12,
                  "diagnostic log flushes the pending RX aggregate first")
            check(orderLog.entries[2].timestamp < orderLog.entries[3].timestamp,
                  "diagnostic log preserves RX chronology before TX")
        } else {
            check(false, "diagnostic log flushes the pending RX aggregate first")
        }
        diagnosticLog.clear(at: logStart.addingTimeInterval(10))
        check(diagnosticLog.entryCount == 0
                && diagnosticLog.txWrites == 0
                && diagnosticLog.rxPackets == 0
                && diagnosticLog.acknowledgedGroups == 0,
              "diagnostic log clears entries and totals")
        check(diagnosticLog.elapsed(at: logStart.addingTimeInterval(12)) == 2,
              "diagnostic log restarts elapsed time after clear")

        // MARK: Magic wheel typed rotation routing

        let wheelSuite = "CarWithin.NiuWheelSmoke"
        if let wheelDefaults = UserDefaults(suiteName: wheelSuite) {
            wheelDefaults.removePersistentDomain(forName: wheelSuite)
            NiuWheelSettings(enabled: false, invert: false).save(defaults: wheelDefaults, output: 63)
            check(NiuWheelSettings.load(defaults: wheelDefaults, output: 63).enabled == false,
                  "magic wheel is off by default")
            NiuWheelSettings(enabled: true, invert: true).save(defaults: wheelDefaults, output: 63)
            let storedWheel = NiuWheelSettings.load(defaults: wheelDefaults, output: 63)
            check(storedWheel.enabled && storedWheel.invert,
                  "wheel enable/invert persist per output")
            check(NiuWheelSettings.load(defaults: wheelDefaults, output: 64) == NiuWheelSettings(),
                  "wheel settings are per output")
            check(NiuWheelSettings.upActionTitle(inverted: false) != NiuWheelSettings.upActionTitle(inverted: true),
                  "custom up label reflects invert")
            wheelDefaults.removePersistentDomain(forName: wheelSuite)
        } else {
            check(false, "wheel defaults suite")
        }

        let wheel = NiuWheelRouter(settings: NiuWheelSettings(enabled: true))
        check(wheel.handle(NiuWheelDecodedCommand(source: .dbPngV3, appCommand: 2)) == .noBusinessSession,
              "wheel distinguishes a missing business session")
        wheel.bindBusinessSession()
        check(wheel.handle(NiuWheelDecodedCommand(source: .dbPngV4, appCommand: 2))
                == .rotated(direction: .next, source: .vehicle),
              "db_app_cmd 2 rotates up (zoom in)")
        check(wheel.handle(NiuWheelDecodedCommand(source: .dbPngV3, appCommand: 1))
                == .rotated(direction: .previous, source: .vehicle),
              "db_app_cmd 1 rotates down (zoom out)")
        for ignored in [0, 3, 4, 5, 255, -1] {
            check(wheel.handle(NiuWheelDecodedCommand(source: .dbPngV3, appCommand: ignored))
                    == .ignoredNonRotation,
                  "wheel ignores non-rotation value \(ignored)")
        }
        wheel.update(settings: NiuWheelSettings(enabled: true, invert: true))
        check(wheel.handle(NiuWheelDecodedCommand(source: .dbPngV3, appCommand: 2))
                == .rotated(direction: .previous, source: .vehicle),
              "invert swaps the zoom-in direction")
        check(wheel.handleLocalTest(.next) == .rotated(direction: .previous, source: .localTest),
              "local wheel test uses the same inverted mapping")
        wheel.update(settings: NiuWheelSettings(enabled: false, invert: true))
        check(wheel.handle(NiuWheelDecodedCommand(source: .dbPngV3, appCommand: 2)) == .disabled,
              "disabled magic wheel ignores rotation")
        wheel.unbindBusinessSession()
        wheel.update(settings: NiuWheelSettings(enabled: true, invert: false))
        check(wheel.handle(NiuWheelDecodedCommand(source: .dbPngV3, appCommand: 1)) == .noBusinessSession,
              "unbound wheel keeps rejecting rotations")
        check(wheel.counters.rejectedWithoutSession >= 2, "wheel counts unbound rotations")
        check(wheel.counters.localTestDispatches == 1, "wheel counts local test dispatches separately")

        // MARK: Adaptive navigation image profile

        let imageProfile = NiuAdaptiveNavigationImageProfile()
        check(imageProfile.width == 345 && imageProfile.height == 255
                && imageProfile.centerCrop && imageProfile.chunkGroupSize == 30
                && imageProfile.maximumFileBytes == NiuAdaptiveNavigationImageProfile.maximumImageBytes,
              "adaptive navigation image profile defaults")
        check(NiuAdaptiveNavigationImageProfile.maximumImageBytes == 9 * 1024,
              "adaptive navigation image cap is 9 KiB")
        check(NiuAdaptiveNavigationImageProfile.firstImageQuality == 0.40
                && NiuAdaptiveNavigationImageProfile.subsequentImageQuality == 0.60,
              "adaptive navigation image quality starts")
        check(NiuAdaptiveNavigationImageProfile.usableBytes(mtuSize: 247, protocolVersion: 10) == 231,
              "task MTU 247 v10 -> 231 usable bytes")
        check(NiuAdaptiveNavigationImageProfile.usableBytes(mtuSize: 247, protocolVersion: 20) == 231,
              "task MTU 247 v20 -> 231 usable bytes")
        check(NiuAdaptiveNavigationImageProfile.usableBytes(mtuSize: 247, protocolVersion: 21) == 227,
              "task MTU 247 v2.1 -> 227 usable bytes")
        check(NiuAdaptiveNavigationImageProfile.usableBytes(mtuSize: 247, protocolVersion: 21, userLimit: 100) == 100,
              "user payload limit caps the task budget")
        check(NiuAdaptiveNavigationImageProfile.usableBytes(mtuSize: 20, protocolVersion: 21) == nil,
              "nonpositive usable bytes are rejected")
        check(NiuAdaptiveNavigationImageProfile.usableBytes(mtuSize: 247, protocolVersion: 20, userLimit: -1) == nil,
              "negative user limit is rejected")
        check(NiuAdaptiveNavigationImageProfile.usableBytes(mtuSize: 247, protocolVersion: 30) == nil,
              "unsupported protocol is rejected")
        check(NiuAdaptiveNavigationImageProfile.usableBytes(mtuSize: 1000, protocolVersion: 21) == 497,
              "frame cap still applies")
        check(imageProfile.acknowledgementGroupCount(chunkCount: 61) == 3,
              "grouping is 30 chunks plus the last partial group")
        check(imageProfile.acknowledgementGroupCount(chunkCount: 30) == 1
                && imageProfile.acknowledgementGroupCount(chunkCount: 31) == 2,
              "group boundary checks")
        check(imageProfile.chunkCount(byteLength: 5000, mtuSize: 247, protocolVersion: 21) == 23,
              "profile chunk count uses the 227-byte payload")
        check((try? imageProfile.configuration(mtuSize: 247, protocolVersion: 21))?.explicitPayloadBudget == 227,
              "profile configuration passes the exact budget once")
        do {
            _ = try imageProfile.configuration(mtuSize: 10, protocolVersion: 21)
            check(false, "profile configuration rejects a nonpositive budget")
        } catch let error as NiuBLEProjectionError {
            check(error == .invalidTransport, "profile configuration rejects a nonpositive budget")
        } catch {
            check(false, "profile configuration unexpected error")
        }

        let profileSuite = "CarWithin.NiuImageProfileSmoke"
        if let profileDefaults = UserDefaults(suiteName: profileSuite) {
            profileDefaults.removePersistentDomain(forName: profileSuite)
            var customizedProfile = imageProfile
            customizedProfile.userPayloadLimit = 120
            customizedProfile.chunkGroupSize = 12
            customizedProfile.save(defaults: profileDefaults)
            check(NiuAdaptiveNavigationImageProfile.load(defaults: profileDefaults) == customizedProfile,
                  "image profile persists")
            profileDefaults.removePersistentDomain(forName: profileSuite)
        } else {
            check(false, "image profile defaults suite")
        }

        // MARK: Deterministic adaptive JPEG quality search (injected encoder)

        let immediate = NiuAdaptiveNavigationJPEG.encode(maximumBytes: 9 * 1024,
                                                         initialQuality: 0.40) { quality in
            Data(repeating: 0x11, count: Int((quality * 20_000).rounded()))
        }
        if case .encoded(let data, let quality, let iterations) = immediate {
            check(data.count <= 9 * 1024 && abs(quality - 0.40) < 0.0001 && iterations == 1,
                  "adaptive JPEG keeps the initial quality when it fits")
        } else {
            check(false, "adaptive JPEG keeps the initial quality when it fits")
        }

        let searched = NiuAdaptiveNavigationJPEG.encode(maximumBytes: 9 * 1024,
                                                        initialQuality: 0.60) { quality in
            Data(repeating: 0x22, count: Int((quality * 30_000).rounded()))
        }
        if case .encoded(let data, let quality, let iterations) = searched {
            check(data.count <= 9 * 1024,
                  "adaptive JPEG never returns an oversized result")
            check(quality > 0.01 && quality < 0.60,
                  "adaptive JPEG shrinks below the starting quality")
            check(abs(quality - (9.0 * 1024.0 / 30_000.0)) < 0.03,
                  "adaptive JPEG retains the highest fitting quality")
            check(iterations <= NiuAdaptiveNavigationImageProfile.maximumQualityIterations,
                  "adaptive JPEG search respects the iteration cap")
        } else {
            check(false, "adaptive JPEG search succeeds within the cap")
        }

        let fallback = NiuAdaptiveNavigationJPEG.encode(maximumBytes: 300,
                                                        initialQuality: 0.60) { quality in
            Data(repeating: 0x33, count: Int((quality * 30_000).rounded()))
        }
        if case .encoded(let data, let quality, _) = fallback {
            check(data.count <= 300 && abs(quality - 0.01) < 1e-9,
                  "adaptive JPEG uses the minimum-quality final fallback")
        } else {
            check(false, "adaptive JPEG uses the minimum-quality final fallback")
        }

        let impossible = NiuAdaptiveNavigationJPEG.encode(maximumBytes: 50,
                                                          initialQuality: 0.40) { quality in
            Data(repeating: 0x44, count: Int((quality * 30_000).rounded()) + 100)
        }
        if case .failed(let iterations, let lastBytes) = impossible {
            check(iterations <= NiuAdaptiveNavigationImageProfile.maximumQualityIterations + 1,
                  "adaptive JPEG failure respects the iteration cap plus fallback")
            check(lastBytes > 50, "adaptive JPEG failure reports the oversized attempt")
        } else {
            check(false, "adaptive JPEG fails explicitly when even 0.01 is too large")
        }

        let nilEncoder = NiuAdaptiveNavigationJPEG.encode(maximumBytes: 9 * 1024,
                                                          initialQuality: 0.40) { _ in nil }
        if case .failed = nilEncoder {
            check(true, "adaptive JPEG fails explicitly when the encoder returns nil")
        } else {
            check(false, "adaptive JPEG fails explicitly when the encoder returns nil")
        }

        // MARK: Injected mock integration (image + wheel, no vehicle)

        let integrationPeer = MockPeer(mtu: 247, protocolVersion: 21)
        let integration = NiuBLEAuthorizedIntegration(
            wheelRouter: NiuWheelRouter(settings: NiuWheelSettings(enabled: true)),
            transportProvider: { integrationPeer }
        )
        check(integration.imageReadiness(imageProfile) == .ready(usableBytes: 227),
              "mock integration readiness uses the task MTU")
        integration.setBusinessSessionBound(true)
        check(integration.handleDecodedWheelCommand(source: .dbPngV3, appCommand: 2)
                == .rotated(direction: .next, source: .vehicle),
              "mock integration routes a decoded wheel command")
        integration.setBusinessSessionBound(false)
        check(integration.handleDecodedWheelCommand(source: .dbPngV3, appCommand: 2)
                == .noBusinessSession,
              "mock integration gates the wheel on the business session")

        let preparedJPEG = Data([0xFF, 0xD8]) + Data(repeating: 0x22, count: 5000) + Data([0xFF, 0xD9])
        let preparedImage = NiuBLEPreparedNavigationImage(jpegData: preparedJPEG,
                                                          width: 345,
                                                          height: 255)
        check(preparedImage.isValid, "prepared image validates SOI/EOI and bounds")
        try! integration.sendImage(preparedImage,
                                   profile: imageProfile,
                                   acknowledgementTimeout: 1,
                                   now: 0)
        var integrationNow: TimeInterval = 1
        var integrationSteps = 0
        while integration.isTransferActive, integrationSteps < 200 {
            if let ack = integrationPeer.acknowledgements.first {
                integrationPeer.acknowledgements.removeFirst()
                try! integration.receive(ack, now: integrationNow)
            } else {
                integrationNow += 1
                _ = integration.tick(now: integrationNow)
            }
            integrationSteps += 1
        }
        check(integration.lastResult?.completed == true,
              "mock integration completes the image transfer")
        check(integration.lastResult?.payloadBudget == 227,
              "mock integration uses the 227-byte payload")
        check(integration.lastResult?.chunkCount == 23,
              "mock integration reports 23 chunks")
        check(integrationPeer.protocolViolation == nil,
              "mock integration keeps the sender contract")

        let staleAckPeer = MockPeer(mtu: 247, protocolVersion: 21)
        let staleIntegration = NiuBLEAuthorizedIntegration(transportProvider: { staleAckPeer })
        try! staleIntegration.sendImage(preparedImage, profile: imageProfile, now: 0)
        do {
            try staleIntegration.receive(NiuBLEProjectionAcknowledgement(
                sessionToken: staleAckPeer.sessionToken &+ 1,
                confirmedThroughIndex: 0), now: 1)
            check(false, "mock integration rejects a stale session acknowledgement")
        } catch let error as NiuBLEIntegrationError {
            check(error == .rejectedAcknowledgement,
                  "mock integration rejects a stale session acknowledgement")
        } catch {
            check(false, "integration stale ack unexpected error")
        }
        staleIntegration.stop()
        check(staleIntegration.lastResult?.cancelled == true, "mock integration stop cancels")
        check(!staleIntegration.isTransferActive, "mock integration stop clears the active transfer")

        let noProviderIntegration = NiuBLEAuthorizedIntegration()
        check(noProviderIntegration.imageReadiness(imageProfile) == .noAuthorizedSession,
              "mock integration reports the missing authorized session")
        do {
            try noProviderIntegration.sendImage(preparedImage, profile: imageProfile, now: 0)
            check(false, "mock integration refuses an image without a session")
        } catch let error as NiuBLEIntegrationError {
            check(error == .notReady(.noAuthorizedSession),
                  "mock integration refuses an image without a session")
        } catch {
            check(false, "integration no-session unexpected error")
        }

        // MARK: Navigation field assembly (families, 2/6 fields, unicode)

        let navigationStep = NiuNavigationStep(maneuverCode: 2,
                                               remainingMetres: 300,
                                               tripProgressPercent: 42,
                                               remainingDecametres: 1250,
                                               etaHour: 14,
                                               etaMinute: 5,
                                               nextRoad: "人民大道")
        let compactV3 = try! NiuNavigationAssembler.assemble(step: navigationStep,
                                                             family: .dbPngV3,
                                                             capability: .compact)
        check(compactV3.fields.count == 2,
              "compact navigation sends exactly two fields")
        check(compactV3.fields["db_navigation_text_turn_information"] == "2"
                && compactV3.fields["db_navigation_distance"] == "300",
              "compact V3 field keys and values")
        check(compactV3.fields["db_navigation_name"] == nil,
              "compact navigation omits the road name")

        let fullK = try! NiuNavigationAssembler.assemble(step: navigationStep,
                                                         family: .dbKPngV3,
                                                         capability: .full)
        check(fullK.fields.count == 6, "full navigation sends six fields")
        check(fullK.fields["db_k_navigation_text_turn_information"] == "2",
              "K turn field carries the maneuver code")
        check(fullK.fields["db_k_navigation_distance"] == "300",
              "K distance field carries the step metres")
        check(fullK.fields["db_navigation_rate"] == "42", "K keeps the V3 rate key")
        check(fullK.fields["db_k_navigation_remain_mileage"] == "1250",
              "K remaining field carries the trip decametres")
        check(fullK.fields["db_k_navigation_remain_min"] == String(14 << 8 | 5),
              "ETA packs hour<<8|minute")
        check(fullK.fields["db_navigation_name"] == "人民大道", "K keeps the V3 name key")

        let fullV4 = try! NiuNavigationAssembler.assemble(step: navigationStep,
                                                          family: .ecuPngV4,
                                                          capability: .full)
        check(fullV4.fields["ecu_db_navigation_text_turn_information"] == "2",
              "V4 turn field uses the navigation prefix")
        check(fullV4.fields["ecu_db_navigation_distance"] == "300",
              "V4 distance field uses the navigation prefix")
        check(fullV4.fields["ecu_db_navigation_rate"] == "42",
              "V4 rate field uses the navigation prefix")
        check(fullV4.fields["ecu_db_navigation_remain_mileage"] == "1250",
              "V4 remaining field uses the navigation prefix")
        check(fullV4.fields["ecu_db_navigation_remain_min"] == String(14 << 8 | 5),
              "V4 ETA field packs hour<<8|minute")
        check(fullV4.fields["db_navigation_name"] == "人民大道", "V4 keeps the unprefixed name key")

        let longRoad = String(repeating: "路", count: 20)
        let truncatedRoad = NiuNavigationAssembler.truncatedRoad(longRoad)
        check(truncatedRoad.utf8.count == 30 && truncatedRoad.utf8.count <= 32,
              "unicode road truncation stays within 32 bytes without splitting")
        check(longRoad.hasPrefix(truncatedRoad), "unicode truncation keeps a prefix")
        let longASCII = String(repeating: "a", count: 40)
        check(NiuNavigationAssembler.truncatedRoad(longASCII).utf8.count == 32,
              "ASCII road truncation uses the full 32 bytes")
        let truncatedAssembly = try! NiuNavigationAssembler.assemble(
            step: NiuNavigationStep(maneuverCode: 3, remainingMetres: 10, nextRoad: longRoad),
            family: .dbPngV3,
            capability: .full)
        check(truncatedAssembly.roadWasTruncated,
              "assembly reports a truncated road")
        check(truncatedAssembly.fields["db_navigation_name"]?.utf8.count == 30,
              "assembly writes the truncated road")

        expectNavigationError("navigation rejects maneuver 4", .invalidManeuver(4)) {
            _ = try NiuNavigationAssembler.assemble(
                step: NiuNavigationStep(maneuverCode: 4, remainingMetres: 10),
                family: .dbPngV3, capability: .compact)
        }
        expectNavigationError("navigation rejects negative distance", .invalidDistance(-1)) {
            _ = try NiuNavigationAssembler.assemble(
                step: NiuNavigationStep(maneuverCode: 1, remainingMetres: -1),
                family: .dbPngV3, capability: .compact)
        }
        expectNavigationError("navigation rejects progress 101", .invalidProgress(101)) {
            _ = try NiuNavigationAssembler.assemble(
                step: NiuNavigationStep(maneuverCode: 1, remainingMetres: 10, tripProgressPercent: 101),
                family: .dbPngV3, capability: .full)
        }
        expectNavigationError("navigation rejects negative remaining", .invalidRemaining(-1)) {
            _ = try NiuNavigationAssembler.assemble(
                step: NiuNavigationStep(maneuverCode: 1, remainingMetres: 10, remainingDecametres: -1),
                family: .dbPngV3, capability: .full)
        }
        expectNavigationError("navigation rejects ETA 24:00", .invalidETA(hour: 24, minute: 0)) {
            _ = try NiuNavigationAssembler.assemble(
                step: NiuNavigationStep(maneuverCode: 1, remainingMetres: 10, etaHour: 24),
                family: .dbPngV3, capability: .full)
        }
        expectNavigationError("navigation rejects ETA minute 60", .invalidETA(hour: 1, minute: 60)) {
            _ = try NiuNavigationAssembler.assemble(
                step: NiuNavigationStep(maneuverCode: 1, remainingMetres: 10, etaHour: 1, etaMinute: 60),
                family: .dbPngV3, capability: .full)
        }

        if failures == 0 {
            print("NiuBLEProjectionSmoke: PASS")
        } else {
            print("NiuBLEProjectionSmoke: FAIL (\(failures) checks)")
            fatalError("NiuBLEProjectionSmoke failed")
        }
    }

    private static func syntheticPayload(count: Int) -> Data {
        var data = Data(capacity: count)
        var state: UInt32 = 0x1234_5678
        for _ in 0..<count {
            state = state &* 1_664_525 &+ 1_013_904_223
            data.append(UInt8((state >> 24) & 0xFF))
        }
        return data
    }

    private static func rawInnerAck(echoedIndex: UInt32,
                                    status: UInt8,
                                    count: UInt8,
                                    missing: [UInt16]) -> Data {
        var data = Data(capacity: NiuBLEProjectionInnerAck.encodedLength)
        data.append(UInt8(truncatingIfNeeded: echoedIndex >> 24))
        data.append(UInt8(truncatingIfNeeded: echoedIndex >> 16))
        data.append(UInt8(truncatingIfNeeded: echoedIndex >> 8))
        data.append(UInt8(truncatingIfNeeded: echoedIndex))
        data.append(status)
        data.append(count)
        for slot in 0..<NiuBLEProjectionInnerAck.maximumMissingCount {
            let value = slot < missing.count ? missing[slot] : 0
            data.append(UInt8(truncatingIfNeeded: value >> 8))
            data.append(UInt8(truncatingIfNeeded: value))
        }
        return data
    }

    private static func sum16(_ data: Data) -> UInt32 {
        var total: UInt32 = 0
        for byte in data {
            total = (total + UInt32(byte)) & 0xFFFF
        }
        return total
    }
}
