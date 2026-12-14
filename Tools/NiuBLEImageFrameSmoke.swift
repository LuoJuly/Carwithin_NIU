import Foundation

private struct LegacyProviderFailure: Error {}

// Local smoke harness for App/NiuBLEImageFrame.swift.
//
// Build with Swift on a machine that has it, for example:
//   swiftc -parse-as-library -swift-version 5 \
//     App/NiuBLEImageFrame.swift Tools/NiuBLEImageFrameSmoke.swift -o niu-ble-image-frame-smoke
//
// It uses only synthetic bytes. No radio, network, credentials or vehicle is involved.
@main
struct NiuBLEImageFrameSmoke {
    static func main() {
        goldenEncoders()
        goldenReplies()
        legacyReplies()
        legacyControls()
        malformedReplies()
        slicedInputs()
        invalidInputs()
        print("NIU BLE image frame smoke passed: v21 start/info/chunk/replies, legacy chunks/controls/replies, malformed and sliced inputs")
    }

    private static func goldenEncoders() {
        expectEqual(
            NiuBLEImageFrame.start(version: 21, target: 0x12, chunkCount: 2,
                                   fileChecksum: 0x1234_5678),
            bytes("5A A5 00 0D 0D 12 01 01 01 00 02 12 34 56 78 44 96"),
            "v21 start"
        )
        expectEqual(
            NiuBLEImageFrame.info(version: 21, target: 0x12, width: 345, height: 255,
                                  jpegLength: 12_345),
            bytes("5A A5 00 13 0D 12 02 01 01 01 59 00 FF 00 00 30 39 00 01 00 00 F8 96"),
            "v21 info"
        )

        let payload = bytes("11 22 33")
        expectEqual(
            NiuBLEImageFrame.chunk(version: 21, target: 0x12, index: 1,
                                   retransmit: false, payload: payload),
            bytes("5A A5 00 0E 0D 12 03 00 00 00 01 00 03 11 22 33 99 96"),
            "v21 chunk"
        )
        expectEqual(
            NiuBLEImageFrame.chunk(version: 21, target: 0x12, index: 1,
                                   retransmit: true, payload: payload),
            bytes("5A A5 00 0E 0D 12 04 00 00 00 01 00 03 11 22 33 9A 96"),
            "v21 retransmit chunk"
        )
        expectEqual(
            NiuBLEImageFrame.chunk(version: 20, target: 0x12, index: 1,
                                   retransmit: false, payload: payload),
            bytes("04 00 00 00 01 00 03 11 22 33 6E"),
            "v20 chunk"
        )
        expectEqual(
            NiuBLEImageFrame.chunk(version: 10, target: 0x12, index: 1,
                                   retransmit: false, payload: payload),
            bytes("04 00 00 00 01 00 03 11 22 33 6E"),
            "v10 chunk"
        )
        expectEqual(
            NiuBLEImageFrame.chunk(version: 20, target: 0x12, index: 1,
                                   retransmit: true, payload: payload),
            bytes("05 00 00 00 01 00 03 11 22 33 6F"),
            "v20 retransmit chunk"
        )
    }

    private static func goldenReplies() {
        let acknowledged = NiuBLEImageFrame.reply(
            version: 21,
            target: 0x12,
            frame: bytes("5A A5 00 17 8D 12 03 00 00 00 1D 01 02 00 00 00 17 00 00 00 00 00 00 00 00 EF 96"),
            expectedSubtype: 0x03,
            expectedIndex: 29
        )
        expectChunk(acknowledged, index: 29,
                    field: bytes("01 02 00 00 00 17 00 00 00 00 00 00 00 00"),
                    label: "v21 normal chunk reply")

        expectRetransmit(
            NiuBLEImageFrame.reply(
                version: 21,
                target: 0x12,
                frame: bytes("5A A5 00 0A 8D 12 04 00 00 00 17 00 C3 96"),
                expectedSubtype: 0x04,
                expectedIndex: 23
            ),
            index: 23,
            label: "v21 resend reply"
        )

        expectAccepted(
            NiuBLEImageFrame.reply(
                version: 21,
                target: 0x12,
                frame: bytes("5A A5 00 05 8D 12 01 A4 96"),
                expectedSubtype: 0x01,
                expectedIndex: nil
            ),
            label: "v21 start reply"
        )
        expectAccepted(
            NiuBLEImageFrame.reply(
                version: 21,
                target: 0x12,
                frame: bytes("5A A5 00 05 8D 12 02 A5 96"),
                expectedSubtype: 0x02,
                expectedIndex: nil
            ),
            label: "v21 info reply"
        )
    }

    private static func legacyReplies() {
        let field = bytes("01 02 00 00 00 17 00 00 00 00 00 00 00 00")
        let normal = legacyReply(header: 0x04, index: 23, field: field)
        expectEqual(
            normal,
            bytes("04 00 00 00 17 01 02 00 00 00 17 00 00 00 00 00 00 00 00 35"),
            "legacy normal reply bytes"
        )
        expectChunk(
            NiuBLEImageFrame.reply(version: 20, target: 0x12, frame: normal,
                                   expectedSubtype: 0x04, expectedIndex: 23),
            index: 23,
            field: field,
            label: "v20 normal chunk reply"
        )
        let resendField = bytes("00 00 00 00 00 00 00 00 00 00 00 00 00 00")
        let resend = legacyReply(header: 0x05, index: 23, field: resendField)
        expectEqual(
            resend,
            bytes("05 00 00 00 17 00 00 00 00 00 00 00 00 00 00 00 00 00 00 1C"),
            "legacy resend reply bytes"
        )
        expectRetransmit(
            NiuBLEImageFrame.reply(version: 10, target: 0x12,
                                   frame: resend,
                                   expectedSubtype: 0x05, expectedIndex: 23),
            index: 23,
            label: "v10 resend reply"
        )
        expectRetransmit(
            NiuBLEImageFrame.reply(version: 20, target: 0x12,
                                   frame: resend,
                                   expectedSubtype: 0x05, expectedIndex: 23),
            index: 23,
            label: "v20 resend reply"
        )
        expectNil(NiuBLEImageFrame.reply(version: 20, target: 0x12,
                                        frame: legacyReply(header: 0x05, index: 23,
                                                           field: bytes("01 00 00 00 00 00 00 00 00 00 00 00 00 00")),
                                        expectedSubtype: 0x05, expectedIndex: 23),
                  "legacy resend nonzero status")
        expectNil(NiuBLEImageFrame.reply(version: 10, target: 0x12,
                                        frame: legacyReply(header: 0x05, index: 23,
                                                           field: bytes("FF 00 00 00 00 00 00 00 00 00 00 00 00 00")),
                                        expectedSubtype: 0x05, expectedIndex: 23),
                  "legacy resend error status")
        expectNil(NiuBLEImageFrame.reply(version: 20, target: 0x12,
                                        frame: legacyReply(header: 0x05, index: 23,
                                                           field: bytes("00 01 00 00 00 00 00 00 00 00 00 00 00 00")),
                                        expectedSubtype: 0x05, expectedIndex: 23),
                  "legacy resend nonzero count")
        expectNil(NiuBLEImageFrame.reply(version: 20, target: 0x12,
                                        frame: legacyReply(header: 0x05, index: 23,
                                                           field: bytes("00 00 00 00 00 00 00 17 00 00 00 00 00 00")),
                                        expectedSubtype: 0x05, expectedIndex: 23),
                  "legacy resend nonzero padding byte")
        expectNil(NiuBLEImageFrame.reply(version: 20, target: 0x12,
                                        frame: legacyReply(header: 0x05, index: 23,
                                                           field: bytes("00 00 00 00 00 00 00 00 00 00 00 00 00 01")),
                                        expectedSubtype: 0x05, expectedIndex: 23),
                  "legacy resend nonzero final byte")
        expectNil(NiuBLEImageFrame.reply(version: 20, target: 0x12,
                                        frame: mutated(resend, at: 19, to: 0x00),
                                        expectedSubtype: 0x05, expectedIndex: 23),
                  "legacy resend bad checksum")
        let wrongIndex = legacyReply(header: 0x05, index: 22, field: resendField)
        expectNil(NiuBLEImageFrame.reply(version: 20, target: 0x12, frame: wrongIndex,
                                        expectedSubtype: 0x05, expectedIndex: 23),
                  "legacy resend unexpected index")
        expectNil(NiuBLEImageFrame.reply(version: 20, target: 0x12, frame: resend,
                                        expectedSubtype: 0x04, expectedIndex: 23),
                  "legacy 05 reply is never accepted as normal 04 reply")
        expectNil(NiuBLEImageFrame.reply(version: 20, target: 0x12,
                                        frame: Data([UInt8](wrongIndex).dropLast()),
                                        expectedSubtype: 0x05, expectedIndex: 23),
                  "legacy resend truncated")
        expectNil(NiuBLEImageFrame.reply(version: 20, target: 0x12,
                                        frame: resend + Data([0x00]),
                                        expectedSubtype: 0x05, expectedIndex: 23),
                  "legacy resend oversized")
    }

    private static func legacyControls() {
        expectEqual(
            NiuBLEImageFrame.legacyStart(version: 20, target: 0x12, chunkCount: 2,
                                         checksum: 0x3456, protect: toyProtect),
            bytes("01 0D 00 48 5B 5B 5B 5A 58 6E 0C 5A 5A 5A 5A 5A 5A 5A 5A 63"),
            "legacy start"
        )
        var reservedPayload: Data?
        let reserved = NiuBLEImageFrame.legacyStart(
            version: 20, target: 0x12, chunkCount: 2, checksum: 0x3456,
            md5Low32: 0x89AB_CDEF, protect: { payload in
                reservedPayload = payload
                return toyProtect(payload)
            }
        )
        expectEqual(reservedPayload, bytes("12 01 01 01 00 02 34 56 89 AB CD EF 00 00 00 00"),
                    "legacy start md5 low32 payload")
        expectEqual(reserved?.prefix(3), Data([0x01, 0x0D, 0x00]),
                    "legacy start default header")
        expectEqual(
            NiuBLEImageFrame.legacyStart(version: 20, target: 0x12, chunkCount: 2,
                                         checksum: 0x3456,
                                         controlHeader: [0x01, 0x0E, 0x00],
                                         protect: toyProtect)?.prefix(3),
            Data([0x01, 0x0E, 0x00]),
            "legacy start custom header"
        )
        expectNil(NiuBLEImageFrame.legacyStart(version: 20, target: 0x12, chunkCount: 2,
                                               checksum: 0x3456,
                                               controlHeader: [0x01, 0x0E],
                                               protect: toyProtect),
                  "legacy start short header")
        expectNil(NiuBLEImageFrame.legacyInfo(version: 20, target: 0x12, width: 345, height: 255,
                                              jpegLength: 12_345,
                                              controlHeader: [0x01, 0x0E, 0x00, 0x00],
                                              protect: toyProtect),
                  "legacy info long header")
        expectEqual(
            NiuBLEImageFrame.legacyStart(version: 10, target: 0x12, chunkCount: 2,
                                         checksum: 0x3456, protect: toyProtect),
            bytes("01 0D 00 48 5B 5B 5B 5A 58 6E 0C 5A 5A 5A 5A 5A 5A 5A 5A 63"),
            "legacy start v10"
        )
        expectEqual(
            NiuBLEImageFrame.legacyInfo(version: 10, target: 0x12, width: 345, height: 255,
                                        jpegLength: 12_345, protect: toyProtect),
            bytes("01 0D 00 48 58 5B 5B 5B 03 5A A5 5A 5A 6A 63 5A 5B 5A 5A AB"),
            "legacy info"
        )
        expectEqual(
            NiuBLEImageFrame.legacyInfo(version: 20, target: 0x12, width: 345, height: 255,
                                        jpegLength: 12_345, protect: toyProtect),
            bytes("01 0D 00 48 58 5B 5B 5B 03 5A A5 5A 5A 6A 63 5A 5B 5A 5A AB"),
            "legacy info v20"
        )

        let startFrame = bytes("01 8D 00 48 5B 5A 5A 5A 5A 5A 5A 5A 5A 5A 5A 5A 5A 5A 5A 1D")
        expectEqual(legacyControlFrame(target: 0x12, child: 0x01),
                    startFrame, "legacy control frame bytes")
        expectAccepted(
            NiuBLEImageFrame.legacyControlReply(version: 20, target: 0x12, expectedChild: 0x01,
                                                frame: startFrame, unprotect: toyProtect),
            label: "legacy start control reply"
        )
        expectAccepted(
            NiuBLEImageFrame.legacyControlReply(version: 10, target: 0x12, expectedChild: 0x02,
                                                frame: bytes("01 8D 00 48 58 5A 5A 5A 5A 5A 5A 5A 5A 5A 5A 5A 5A 5A 5A 1A"),
                                                unprotect: toyProtect),
            label: "legacy info control reply"
        )

        expectNil(NiuBLEImageFrame.legacyStart(version: 21, target: 0x12, chunkCount: 2,
                                               checksum: 0x3456, protect: toyProtect),
                  "legacy start v21")
        expectNil(NiuBLEImageFrame.legacyStart(version: 20, target: 0x100, chunkCount: 2,
                                               checksum: 0x3456, protect: toyProtect),
                  "legacy start target")
        expectNil(NiuBLEImageFrame.legacyStart(version: 20, target: 0x12, chunkCount: 0,
                                               checksum: 0x3456, protect: toyProtect),
                  "legacy start zero count")
        expectNil(NiuBLEImageFrame.legacyStart(version: 20, target: 0x12, chunkCount: 65_536,
                                               checksum: 0x3456, protect: toyProtect),
                  "legacy start oversized count")
        expectNil(NiuBLEImageFrame.legacyStart(version: 20, target: 0x12, chunkCount: 2,
                                               checksum: 0x3456, protect: { _ in nil }),
                  "legacy start nil protect")
        expectNil(NiuBLEImageFrame.legacyStart(version: 20, target: 0x12, chunkCount: 2,
                                               checksum: 0x3456, protect: { _ in Data(repeating: 0, count: 15) }),
                  "legacy start short protect")
        expectNil(NiuBLEImageFrame.legacyStart(version: 20, target: 0x12, chunkCount: 2,
                                               checksum: 0x3456, protect: { _ in throw LegacyProviderFailure() }),
                  "legacy start throwing protect")

        expectNil(NiuBLEImageFrame.legacyInfo(version: 21, target: 0x12, width: 345, height: 255,
                                              jpegLength: 12_345, protect: toyProtect),
                  "legacy info v21")
        expectNil(NiuBLEImageFrame.legacyInfo(version: 20, target: 0x12, width: 0, height: 255,
                                              jpegLength: 12_345, protect: toyProtect),
                  "legacy info zero width")
        expectNil(NiuBLEImageFrame.legacyInfo(version: 20, target: 0x12, width: 345, height: 0,
                                              jpegLength: 12_345, protect: toyProtect),
                  "legacy info zero height")
        expectNil(NiuBLEImageFrame.legacyInfo(version: 20, target: 0x12, width: 345, height: 255,
                                              jpegLength: 0, protect: toyProtect),
                  "legacy info zero length")
        expectNil(NiuBLEImageFrame.legacyInfo(version: 20, target: 0x12, width: 345, height: 255,
                                              jpegLength: 12_345, protect: { _ in nil }),
                  "legacy info nil protect")
        expectNil(NiuBLEImageFrame.legacyInfo(version: 20, target: 0x12, width: 345, height: 255,
                                              jpegLength: 12_345, protect: { _ in Data(repeating: 0, count: 17) }),
                  "legacy info long protect")

        expectNil(NiuBLEImageFrame.legacyControlReply(version: 21, target: 0x12, expectedChild: 0x01,
                                                      frame: startFrame, unprotect: toyProtect),
                  "legacy control v21")
        expectNil(NiuBLEImageFrame.legacyControlReply(version: 20, target: 0x100, expectedChild: 0x01,
                                                      frame: startFrame, unprotect: toyProtect),
                  "legacy control target")
        expectNil(NiuBLEImageFrame.legacyControlReply(version: 20, target: 0x12, expectedChild: 0x03,
                                                      frame: startFrame, unprotect: toyProtect),
                  "legacy control child")
        expectNil(NiuBLEImageFrame.legacyControlReply(version: 20, target: 0x12, expectedChild: 0x01,
                                                      frame: mutated(startFrame, at: 19, to: 0x00),
                                                      unprotect: toyProtect),
                  "legacy control bad checksum")
        expectNil(NiuBLEImageFrame.legacyControlReply(version: 20, target: 0x12, expectedChild: 0x01,
                                                      frame: withLegacyChecksum(mutated(startFrame, at: 2, to: 0x01)),
                                                      unprotect: toyProtect),
                  "legacy control status")
        expectNil(NiuBLEImageFrame.legacyControlReply(version: 20, target: 0x12, expectedChild: 0x01,
                                                      frame: withLegacyChecksum(mutated(startFrame, at: 0, to: 0x02)),
                                                      unprotect: toyProtect),
                  "legacy control header")
        expectNil(NiuBLEImageFrame.legacyControlReply(version: 20, target: 0x12, expectedChild: 0x01,
                                                      frame: withLegacyChecksum(mutated(startFrame, at: 1, to: 0x8C)),
                                                      unprotect: toyProtect),
                  "legacy control command")
        expectNil(NiuBLEImageFrame.legacyControlReply(version: 20, target: 0x12, expectedChild: 0x01,
                                                      frame: Data([UInt8](startFrame).dropLast()),
                                                      unprotect: toyProtect),
                  "legacy control short")
        expectNil(NiuBLEImageFrame.legacyControlReply(version: 20, target: 0x12, expectedChild: 0x01,
                                                      frame: startFrame + Data([0]),
                                                      unprotect: toyProtect),
                  "legacy control long")
        expectNil(NiuBLEImageFrame.legacyControlReply(version: 20, target: 0x12, expectedChild: 0x01,
                                                      frame: startFrame, unprotect: { _ in nil }),
                  "legacy control nil unprotect")
        expectNil(NiuBLEImageFrame.legacyControlReply(version: 20, target: 0x12, expectedChild: 0x01,
                                                      frame: startFrame,
                                                      unprotect: { _ in Data(repeating: 0, count: 15) }),
                  "legacy control short unprotect")
        expectNil(NiuBLEImageFrame.legacyControlReply(version: 20, target: 0x12, expectedChild: 0x01,
                                                      frame: startFrame,
                                                      unprotect: { _ in throw LegacyProviderFailure() }),
                  "legacy control throwing unprotect")
        expectNil(NiuBLEImageFrame.legacyControlReply(version: 20, target: 0x13, expectedChild: 0x01,
                                                      frame: startFrame, unprotect: toyProtect),
                  "legacy control decoded target")
        expectNil(NiuBLEImageFrame.legacyControlReply(version: 20, target: 0x12, expectedChild: 0x02,
                                                      frame: startFrame, unprotect: toyProtect),
                  "legacy control decoded child")
        expectNil(NiuBLEImageFrame.legacyControlReply(version: 20, target: 0x12, expectedChild: 0x01,
                                                      frame: legacyControlFrame(target: 0x13, child: 0x01),
                                                      unprotect: toyProtect),
                  "legacy control payload target")
        expectNil(NiuBLEImageFrame.legacyControlReply(version: 20, target: 0x12, expectedChild: 0x01,
                                                      frame: legacyControlFrame(target: 0x12, child: 0x02),
                                                      unprotect: toyProtect),
                  "legacy control payload child")
    }

    private static func malformedReplies() {
        let ack = bytes("5A A5 00 17 8D 12 03 00 00 00 1D 01 02 00 00 00 17 00 00 00 00 00 00 00 00 EF 96")
        expectNil(NiuBLEImageFrame.reply(version: 21, target: 0x12,
                                        frame: mutated(ack, at: 25, to: 0x00),
                                        expectedSubtype: 0x03, expectedIndex: 29),
                  "bad checksum")
        expectNil(NiuBLEImageFrame.reply(version: 21, target: 0x12,
                                        frame: withV21Checksum(mutated(ack, at: 3, to: 0x18)),
                                        expectedSubtype: 0x03, expectedIndex: 29),
                  "bad length")
        expectNil(NiuBLEImageFrame.reply(version: 21, target: 0x12,
                                        frame: withV21Checksum(mutated(ack, at: 5, to: 0x13)),
                                        expectedSubtype: 0x03, expectedIndex: 29),
                  "wrong target")
        expectNil(NiuBLEImageFrame.reply(version: 21, target: 0x12,
                                        frame: withV21Checksum(withUInt32(ack, at: 7, value: 30)),
                                        expectedSubtype: 0x03, expectedIndex: 29),
                  "unexpected echoed index")
        expectNil(NiuBLEImageFrame.reply(version: 21, target: 0x12, frame: ack,
                                        expectedSubtype: 0x03, expectedIndex: 23),
                  "unexpected expected index")
        expectNil(NiuBLEImageFrame.reply(version: 21, target: 0x12, frame: ack,
                                        expectedSubtype: 0x03, expectedIndex: nil),
                  "missing expected index")
        expectNil(NiuBLEImageFrame.reply(version: 21, target: 0x12,
                                        frame: withV21Checksum(mutated(ack, at: 4, to: 0xCD)),
                                        expectedSubtype: 0x03, expectedIndex: 29),
                  "CD command")
        expectNil(NiuBLEImageFrame.reply(version: 21, target: 0x12,
                                        frame: withV21Checksum(mutated(ack, at: 6, to: 0x04)),
                                        expectedSubtype: 0x03, expectedIndex: 29),
                  "unexpected subtype")
        expectNil(NiuBLEImageFrame.reply(version: 21, target: 0x12,
                                        frame: withV21Checksum(mutated(ack, at: 26, to: 0x97)),
                                        expectedSubtype: 0x03, expectedIndex: 29),
                  "wrong tail")
        expectNil(NiuBLEImageFrame.reply(version: 21, target: 0x12,
                                        frame: Data([UInt8](ack).dropLast()),
                                        expectedSubtype: 0x03, expectedIndex: 29),
                  "truncated reply")
        expectNil(NiuBLEImageFrame.reply(version: 21, target: 0x12,
                                        frame: ack + Data([0]),
                                        expectedSubtype: 0x03, expectedIndex: 29),
                  "oversized reply")

        let startAck = bytes("5A A5 00 05 8D 12 01 A4 96")
        expectNil(NiuBLEImageFrame.reply(version: 21, target: 0x12,
                                        frame: withV21Checksum(mutated(startAck, at: 3, to: 0x06)),
                                        expectedSubtype: 0x01, expectedIndex: nil),
                  "start reply bad length")
        expectNil(NiuBLEImageFrame.reply(version: 21, target: 0x12, frame: startAck,
                                        expectedSubtype: 0x01, expectedIndex: 0),
                  "start reply unexpected index")
        expectNil(NiuBLEImageFrame.reply(version: 21, target: 0x12, frame: startAck,
                                        expectedSubtype: 0x02, expectedIndex: nil),
                  "start reply wrong subtype")
        expectNil(NiuBLEImageFrame.reply(version: 21, target: 0x13, frame: startAck,
                                        expectedSubtype: 0x01, expectedIndex: nil),
                  "start reply wrong target")
        expectNil(NiuBLEImageFrame.reply(version: 11, target: 0x12, frame: startAck,
                                        expectedSubtype: 0x01, expectedIndex: nil),
                  "unsupported reply version")

        let field = bytes("01 02 00 00 00 17 00 00 00 00 00 00 00 00")
        let normal = legacyReply(header: 0x04, index: 23, field: field)
        expectNil(NiuBLEImageFrame.reply(version: 20, target: 0x12,
                                        frame: mutated(normal, at: 19, to: 0x00),
                                        expectedSubtype: 0x04, expectedIndex: 23),
                  "legacy bad checksum")
        expectNil(NiuBLEImageFrame.reply(version: 20, target: 0x12,
                                        frame: withLegacyChecksum(mutated(normal, at: 0, to: 0x06)),
                                        expectedSubtype: 0x04, expectedIndex: 23),
                  "legacy wrong header")
        expectNil(NiuBLEImageFrame.reply(version: 20, target: 0x12,
                                        frame: legacyReply(header: 0x04, index: 22, field: field),
                                        expectedSubtype: 0x04, expectedIndex: 23),
                  "legacy unexpected index")
        expectNil(NiuBLEImageFrame.reply(version: 20, target: 0x12,
                                        frame: Data([UInt8](normal).dropLast()),
                                        expectedSubtype: 0x04, expectedIndex: 23),
                  "legacy truncated reply")
        expectNil(NiuBLEImageFrame.reply(version: 20, target: 0x12,
                                        frame: normal + Data([0]),
                                        expectedSubtype: 0x04, expectedIndex: 23),
                  "legacy oversized reply")
        expectNil(NiuBLEImageFrame.reply(version: 20, target: 0x12, frame: normal,
                                        expectedSubtype: 0x05, expectedIndex: 23),
                  "legacy wrong expected subtype")
        expectNil(NiuBLEImageFrame.reply(version: 20, target: 0x12, frame: normal,
                                        expectedSubtype: 0x04, expectedIndex: nil),
                  "legacy missing expected index")
    }

    private static func slicedInputs() {
        let payload = bytes("11 22 33")
        var paddedPayload = Data([0xAA, 0xBB])
        paddedPayload.append(payload)
        let payloadSlice = paddedPayload.dropFirst(2)
        expectEqual(
            NiuBLEImageFrame.chunk(version: 21, target: 0x12, index: 1,
                                   retransmit: false, payload: payloadSlice),
            bytes("5A A5 00 0E 0D 12 03 00 00 00 01 00 03 11 22 33 99 96"),
            "sliced payload"
        )

        let ack = bytes("5A A5 00 17 8D 12 03 00 00 00 1D 01 02 00 00 00 17 00 00 00 00 00 00 00 00 EF 96")
        var paddedAck = Data([0xEE, 0xEE, 0xEE])
        paddedAck.append(ack)
        let ackSlice = paddedAck.dropFirst(3)
        expectChunk(
            NiuBLEImageFrame.reply(version: 21, target: 0x12, frame: ackSlice,
                                   expectedSubtype: 0x03, expectedIndex: 29),
            index: 29,
            field: bytes("01 02 00 00 00 17 00 00 00 00 00 00 00 00"),
            label: "sliced reply"
        )
    }

    private static func invalidInputs() {
        precondition(NiuBLEImageFrame.start(version: 20, target: 0x12, chunkCount: 2,
                                            fileChecksum: 1) == nil, "legacy start must be nil")
        precondition(NiuBLEImageFrame.start(version: 10, target: 0x12, chunkCount: 2,
                                            fileChecksum: 1) == nil, "legacy start must be nil")
        precondition(NiuBLEImageFrame.info(version: 20, target: 0x12, width: 345, height: 255,
                                           jpegLength: 12_345) == nil, "legacy info must be nil")
        precondition(NiuBLEImageFrame.info(version: 10, target: 0x12, width: 345, height: 255,
                                           jpegLength: 12_345) == nil, "legacy info must be nil")

        precondition(NiuBLEImageFrame.start(version: 21, target: 0x12, chunkCount: 0,
                                            fileChecksum: 1) == nil, "zero chunk count")
        precondition(NiuBLEImageFrame.start(version: 21, target: 0x12, chunkCount: 65_536,
                                            fileChecksum: 1) == nil, "oversized chunk count")
        precondition(NiuBLEImageFrame.start(version: 21, target: 0x100, chunkCount: 1,
                                            fileChecksum: 1) == nil, "target out of range")
        precondition(NiuBLEImageFrame.start(version: 21, target: 0x12, chunkCount: 65_535,
                                            fileChecksum: UInt32.max) != nil, "max start")

        precondition(NiuBLEImageFrame.info(version: 21, target: 0x12, width: 0, height: 255,
                                           jpegLength: 1) == nil, "zero width")
        precondition(NiuBLEImageFrame.info(version: 21, target: 0x12, width: 345, height: 0,
                                           jpegLength: 1) == nil, "zero height")
        precondition(NiuBLEImageFrame.info(version: 21, target: 0x12, width: 345, height: 255,
                                           jpegLength: 0) == nil, "zero jpeg length")
        precondition(NiuBLEImageFrame.info(version: 21, target: 0x12, width: 345, height: 255,
                                           jpegLength: -1) == nil, "negative jpeg length")
        precondition(NiuBLEImageFrame.info(version: 21, target: 0x12, width: 65_536, height: 255,
                                           jpegLength: 1) == nil, "oversized width")

        precondition(NiuBLEImageFrame.chunk(version: 21, target: 0x12, index: 0,
                                            retransmit: false, payload: Data()) == nil,
                     "empty payload")
        precondition(NiuBLEImageFrame.chunk(version: 21, target: 0x12, index: 65_535,
                                            retransmit: false, payload: Data([1])) == nil,
                     "index out of range")
        precondition(NiuBLEImageFrame.chunk(version: 21, target: 0x12, index: -1,
                                            retransmit: false, payload: Data([1])) == nil,
                     "negative index")
        precondition(NiuBLEImageFrame.chunk(version: 11, target: 0x12, index: 0,
                                            retransmit: false, payload: Data([1])) == nil,
                     "unsupported chunk version")
        precondition(NiuBLEImageFrame.chunk(version: 21, target: 0x100, index: 0,
                                            retransmit: false, payload: Data([1])) == nil,
                     "chunk target out of range")
        precondition(NiuBLEImageFrame.chunk(version: 21, target: 0x12, index: 0,
                                            retransmit: false,
                                            payload: Data(repeating: 0, count: 498)) == nil,
                     "v21 frame over 512")
        precondition(NiuBLEImageFrame.chunk(version: 21, target: 0x12, index: 0,
                                            retransmit: false,
                                            payload: Data(repeating: 0, count: 497))?.count == 512,
                     "v21 frame at 512")
        precondition(NiuBLEImageFrame.chunk(version: 20, target: 0x12, index: 0,
                                            retransmit: false,
                                            payload: Data(repeating: 0, count: 505)) == nil,
                     "legacy frame over 512")
        precondition(NiuBLEImageFrame.chunk(version: 20, target: 0x12, index: 0,
                                            retransmit: false,
                                            payload: Data(repeating: 0, count: 504))?.count == 512,
                     "legacy frame at 512")
        precondition(NiuBLEImageFrame.chunk(version: 21, target: 0x12, index: 65_534,
                                            retransmit: true, payload: Data([1])) != nil,
                     "max index")
    }

    private static func expectEqual(_ actual: Data?, _ expected: Data, _ label: String) {
        guard let actual = actual else { preconditionFailure("\(label): nil") }
        precondition(actual == expected,
                     "\(label): \(hexString(actual)) != \(hexString(expected))")
    }

    private static func expectAccepted(_ reply: NiuBLEImageFrame.Reply?, label: String) {
        guard let reply = reply else { preconditionFailure("\(label): nil") }
        precondition(reply == .accepted, "\(label): unexpected reply")
    }

    private static func expectChunk(_ reply: NiuBLEImageFrame.Reply?,
                                    index: Int,
                                    field: Data,
                                    label: String) {
        guard let reply = reply else { preconditionFailure("\(label): nil") }
        guard case .chunk(let actualIndex, let actualField) = reply else {
            preconditionFailure("\(label): not a chunk reply")
        }
        precondition(actualIndex == index && actualField == field,
                     "\(label): index/field mismatch")
    }

    private static func expectRetransmit(_ reply: NiuBLEImageFrame.Reply?,
                                         index: Int,
                                         label: String) {
        guard let reply = reply else { preconditionFailure("\(label): nil") }
        guard case .retransmit(let actualIndex) = reply else {
            preconditionFailure("\(label): not a retransmit reply")
        }
        precondition(actualIndex == index, "\(label): index mismatch")
    }

    private static func expectNil(_ data: Data?, _ label: String) {
        precondition(data == nil, "\(label): expected nil")
    }

    private static func expectNil(_ reply: NiuBLEImageFrame.Reply?, _ label: String) {
        precondition(reply == nil, "\(label): expected nil")
    }

    // Test-only reversible 16-byte transform. Production code never contains this.
    private static func toyProtect(_ payload: Data) -> Data? {
        guard payload.count == 16 else { return nil }
        return Data(payload.map { $0 ^ 0x5A })
    }

    private static func legacyControlFrame(target: Int, child: Int) -> Data {
        var payload = Data(repeating: 0, count: 16)
        payload[0] = UInt8(truncatingIfNeeded: target)
        payload[1] = UInt8(truncatingIfNeeded: child)
        var frame = Data()
        frame.append(0x01)
        frame.append(0x8D)
        frame.append(0x00)
        if let protected = toyProtect(payload) {
            frame.append(protected)
        }
        frame.append(checksum([UInt8](frame), count: frame.count))
        return frame
    }

    private static func bytes(_ text: String) -> Data {
        var data = Data()
        for token in text.split(whereSeparator: { $0.isWhitespace }) {
            guard let value = UInt8(String(token), radix: 16) else {
                preconditionFailure("invalid hex token \(token)")
            }
            data.append(value)
        }
        return data
    }

    private static func hexString(_ data: Data) -> String {
        data.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    private static func checksum(_ bytes: [UInt8], count: Int) -> UInt8 {
        var sum = 0
        for index in 0..<count {
            sum = (sum + Int(bytes[index])) & 0xFF
        }
        return UInt8(sum)
    }

    private static func mutated(_ frame: Data, at index: Int, to value: UInt8) -> Data {
        var bytes = [UInt8](frame)
        bytes[index] = value
        return Data(bytes)
    }

    private static func withV21Checksum(_ frame: Data) -> Data {
        var bytes = [UInt8](frame)
        bytes[bytes.count - 2] = checksum(bytes, count: bytes.count - 2)
        return Data(bytes)
    }

    private static func withLegacyChecksum(_ frame: Data) -> Data {
        var bytes = [UInt8](frame)
        bytes[bytes.count - 1] = checksum(bytes, count: bytes.count - 1)
        return Data(bytes)
    }

    private static func withUInt32(_ frame: Data, at offset: Int, value: UInt32) -> Data {
        var bytes = [UInt8](frame)
        bytes[offset] = UInt8(truncatingIfNeeded: value >> 24)
        bytes[offset + 1] = UInt8(truncatingIfNeeded: value >> 16)
        bytes[offset + 2] = UInt8(truncatingIfNeeded: value >> 8)
        bytes[offset + 3] = UInt8(truncatingIfNeeded: value)
        return Data(bytes)
    }

    private static func legacyReply(header: UInt8, index: Int, field: Data) -> Data {
        var bytes: [UInt8] = [header]
        appendUInt32(UInt32(index), to: &bytes)
        bytes.append(contentsOf: [UInt8](field))
        bytes.append(checksum(bytes, count: bytes.count))
        return Data(bytes)
    }

    private static func appendUInt32(_ value: UInt32, to bytes: inout [UInt8]) {
        bytes.append(UInt8(truncatingIfNeeded: value >> 24))
        bytes.append(UInt8(truncatingIfNeeded: value >> 16))
        bytes.append(UInt8(truncatingIfNeeded: value >> 8))
        bytes.append(UInt8(truncatingIfNeeded: value))
    }
}
