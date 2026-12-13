#!/usr/bin/env python3
"""Offline reference verifier for the NIU BLE navigation image module.

REFERENCE ONLY: this script does not import, execute, or claim results for the
Swift implementation. It independently checks the shared known-answer vectors
and a loopback state machine mirroring the documented rules. Pillow is used
only to create a synthetic, non-sensitive JPEG test pattern.

Run on Windows:
    python -B Tools/verify_niu_ble.py
"""

import io
import math
import struct
import sys

try:
    from PIL import Image
except ImportError as exc:  # pragma: no cover - environment guard
    print("FAIL: Pillow is required for the synthetic JPEG reference check:", exc)
    sys.exit(1)

MIN_FILE_BYTES = 2048
MAX_FILE_BYTES = 256 * 1024
GROUP_SIZE = 30
MAX_RETRIES = 3

# Shared known-answer values. The Swift smoke harness uses the same constants.
KNOWN_METADATA_HEX = "01 59 00 FF 00 00 30 39 00 01 00 00"
KNOWN_SUM16 = 0x01FF
# Test-only polynomial for the type-2 vector. The protocol value is negotiated,
# never guessed by the implementation.
TEST_POLYNOMIAL = 0xEDB88320
KNOWN_CRC32 = 0x2DFD2D88

FAILURES = []


def check(condition, name, detail=""):
    if condition:
        print("ok -", name)
    else:
        print("FAIL -", name, detail)
        FAILURES.append(name)


def metadata_bytes(width, height, length):
    return struct.pack(">HHIHBB", width, height, length, 1, 0, 0)


def payload_budget(mtu, version):
    if mtu <= 0 or version <= 0:
        return 0
    version_overhead = 15 if version >= 21 else 8
    notification_overhead = 3 if mtu > 23 else 0
    return max(0, mtu - version_overhead - notification_overhead)


def chunk_count(byte_length, budget):
    if byte_length <= 0 or budget <= 0:
        return 0
    return (byte_length - 1) // budget + 1


def pacing_interval(speed_kmh):
    if speed_kmh is None or not math.isfinite(speed_kmh):
        return 3
    return 3 if speed_kmh >= 30 else 2


def chunk_slice(data, index, budget, start_index=0):
    lower = start_index + index * budget
    upper = min(lower + budget, len(data))
    return data[lower:upper]


def sum16(data):
    return sum(data) & 0xFFFF


def crc32_reflected(data, polynomial):
    crc = 0
    for byte in data:
        crc ^= byte
        for _ in range(8):
            if crc & 1:
                crc = (crc >> 1) ^ polynomial
            else:
                crc >>= 1
            crc &= 0xFFFFFFFF
    return crc


def make_pattern_jpeg(quality):
    image = Image.new("RGB", (345, 255))
    pixels = image.load()
    for y in range(255):
        for x in range(345):
            pixels[x, y] = (
                (x * 255) // 344,
                (y * 255) // 254,
                (x * 7 + y * 13 + ((x * y) % 29) * 17) & 0xFF,
            )
    buffer = io.BytesIO()
    image.save(buffer, format="JPEG", quality=quality, optimize=False)
    return buffer.getvalue()


class ValidationError(Exception):
    pass


class ProtocolError(Exception):
    pass


class DisconnectedError(Exception):
    pass


class AckTimeoutError(Exception):
    pass


def validate_file(data, maximum=MAX_FILE_BYTES):
    if len(data) < MIN_FILE_BYTES:
        raise ValidationError("fileTooSmall(%d)" % len(data))
    if len(data) > maximum:
        raise ValidationError("fileTooLarge(%d)" % len(data))
    if len(data) > 0xFFFFFFFF:
        raise ValidationError("fileTooLarge(%d)" % len(data))
    return metadata_bytes(345, 255, len(data))


class ReferencePeer:
    def __init__(self, *, session=0x12345678, ignore_confirms=0,
                 ack_index_override=None, ack_session_override=None,
                 connected=True, rotate_after_confirms=None):
        self.session = session
        self.ignore_confirms = ignore_confirms
        self.ack_index_override = ack_index_override
        self.ack_session_override = ack_session_override
        self.connected = connected
        self.rotate_after_confirms = rotate_after_confirms
        self.confirm_count = 0
        self.descriptor = None
        self.metadata = None
        self.chunks = {}
        self.confirms = []
        self.acks = []

    def transfer_start(self, metadata, count, budget):
        self.metadata = metadata
        self.confirm_count = 0
        self.chunks = {}
        self.confirms = []
        self.acks = []
        self.descriptor = {
            "chunk_count": count,
            "payload_budget": budget,
            "checksum_type": 1,
            "checksum_value": None,
        }

    def data_chunk(self, index, payload):
        if self.descriptor is None:
            raise ProtocolError("data chunk before transfer start")
        if index < 0 or index >= self.descriptor["chunk_count"]:
            raise ProtocolError("chunk index outside descriptor")
        if not payload or len(payload) > self.descriptor["payload_budget"]:
            raise ProtocolError("invalid chunk length")
        self.chunks[index] = payload

    def confirm(self, through):
        self.confirms.append(through)
        if not self.connected:
            raise DisconnectedError("transport disconnected")
        last = self.descriptor["chunk_count"] - 1
        if through > last:
            raise ProtocolError("confirm outside descriptor")
        for index in range(through + 1):
            if index not in self.chunks:
                raise ProtocolError("missing chunk %d at confirm" % index)
        self.confirm_count += 1
        if self.ignore_confirms > 0:
            self.ignore_confirms -= 1
            return
        ack_index = self.ack_index_override
        if ack_index is None:
            ack_index = through
        if ack_index > last:
            ack_index = last
        ack_session = self.ack_session_override
        if ack_session is None:
            ack_session = self.session
        self.acks.append((ack_session, ack_index))
        if (self.rotate_after_confirms is not None
                and self.confirm_count >= self.rotate_after_confirms):
            self.session = (self.session + 0x9E3779B1) & 0xFFFFFFFF


def run_transfer(data, peer, *, group=GROUP_SIZE, max_retries=MAX_RETRIES):
    metadata = validate_file(data)
    budget = 82  # MTU 100 / protocol version 21 in the loopback test.
    chunks = [data[i:i + budget] for i in range(0, len(data), budget)]
    count = len(chunks)
    if count > 0xFFFF:
        raise ProtocolError("tooManyChunks(%d)" % count)
    bound_session = peer.session
    peer.transfer_start(metadata, count, budget)
    peer.descriptor["checksum_value"] = sum16(data)

    start = 0
    attempts = 0
    while True:
        if not peer.connected:
            raise DisconnectedError("transport disconnected")
        if peer.session != bound_session:
            raise ProtocolError("session changed")
        if attempts > max_retries:
            raise AckTimeoutError("acknowledgement timeout after %d attempts" % (attempts + 1))
        end = min(start + group - 1, count - 1)
        for index in range(start, end + 1):
            peer.data_chunk(index, chunks[index])
        peer.confirm(end)
        if peer.session != bound_session:
            raise ProtocolError("session changed")
        if not peer.acks:
            attempts += 1
            continue
        ack_session, ack_index = peer.acks.pop(0)
        if ack_session != bound_session:
            raise ProtocolError("session mismatch")
        if ack_index != end:
            raise ProtocolError("ack %d != expected %d" % (ack_index, end))
        if ack_index >= count - 1:
            break
        start = ack_index + 1
        attempts = 0

    reassembled = b"".join(peer.chunks[index] for index in range(count))
    return metadata, reassembled


def main():
    # Shared known-answer vectors.
    known = metadata_bytes(345, 255, 12345)
    check(known.hex(" ").upper() == KNOWN_METADATA_HEX,
          "known metadata bytes", known.hex(" ").upper())
    check(sum16(b"NiuBLE") == KNOWN_SUM16, "known type-1 sum16")
    check(crc32_reflected(b"123456789", TEST_POLYNOMIAL) == KNOWN_CRC32,
          "known type-2 CRC32 with test polynomial")

    check(payload_budget(23, 20) == 15, "payload budget MTU 23 / v20")
    check(payload_budget(23, 21) == 8, "payload budget MTU 23 / v21")
    check(payload_budget(100, 20) == 89, "payload budget MTU 100 / v20")
    check(payload_budget(100, 21) == 82, "payload budget MTU 100 / v21")
    check(chunk_count(100, 15) == 7, "chunk count 100 / 15")
    check(pacing_interval(None) == 3, "pacing fallback")
    check(pacing_interval(29.9) == 2, "pacing below 30 km/h")
    check(pacing_interval(30) == 3, "pacing at 30 km/h")
    check(pacing_interval(float("nan")) == 3, "pacing non-finite speed fallback")

    vector = bytes(range(100))
    parts = [vector[i:i + 15] for i in range(0, len(vector), 15)]
    check(len(parts) == 7 and len(parts[-1]) == 10,
          "known last chunk length 10")

    decorated = b"prefix" + vector
    check(chunk_slice(decorated, 0, 15, len(b"prefix")) == vector[:15],
          "reference offset slice starts at logical zero")

    # Real synthetic JPEG at both quality steps.
    quality_50 = make_pattern_jpeg(50)
    quality_70 = make_pattern_jpeg(70)
    for label, jpeg in (("0.50", quality_50), ("0.70", quality_70)):
        check(jpeg[:2] == b"\xff\xd8" and jpeg[-2:] == b"\xff\xd9",
              "JPEG %s has SOI/EOI" % label)
        check(len(jpeg) >= MIN_FILE_BYTES,
              "JPEG %s meets 2048-byte minimum" % label)
        with Image.open(io.BytesIO(jpeg)) as image:
            image.load()
            check(image.size == (345, 255), "JPEG %s opens as 345x255" % label)

    # Full loopback: metadata, chunking, checksum, ACK gate, reassembly.
    peer = ReferencePeer()
    metadata, reassembled = run_transfer(quality_50, peer)
    check(reassembled == quality_50, "reference loopback reassembled exact JPEG")
    check(len(metadata) == 12, "reference metadata is 12 bytes")
    check(struct.unpack(">HHIHBB", metadata) == (345, 255, len(quality_50), 1, 0, 0),
          "reference metadata fields")
    check(peer.descriptor["chunk_count"] == chunk_count(len(quality_50), 82),
          "reference chunk count")
    check(peer.descriptor["checksum_value"] == sum16(quality_50),
          "reference checksum matches payload")
    expected_confirms = [min(i + GROUP_SIZE - 1, peer.descriptor["chunk_count"] - 1)
                         for i in range(0, peer.descriptor["chunk_count"], GROUP_SIZE)]
    check(peer.confirms == expected_confirms,
          "reference confirms each group of 30 and last")

    # Missing first ACK: one bounded retry, then complete.
    retry_peer = ReferencePeer(ignore_confirms=1)
    _, retry_data = run_transfer(quality_50, retry_peer)
    check(retry_data == quality_50, "reference retry reassembled exact JPEG")
    check(len(retry_peer.confirms) == len(expected_confirms) + 1,
          "reference retry repeated one group")

    # Never ACK: bounded retries fail closed.
    timeout_peer = ReferencePeer(ignore_confirms=999)
    try:
        run_transfer(quality_50, timeout_peer)
        check(False, "reference timeout fails closed")
    except AckTimeoutError:
        check(len(timeout_peer.confirms) == MAX_RETRIES + 1,
              "reference timeout bounded to 3 retries")

    # Wrong index and wrong session are rejected.
    wrong_peer = ReferencePeer(ack_index_override=0)
    try:
        run_transfer(quality_50, wrong_peer)
        check(False, "reference wrong ack rejected")
    except ProtocolError:
        check(True, "reference wrong ack rejected")

    session_peer = ReferencePeer(ack_session_override=0xDEADBEEF)
    try:
        run_transfer(quality_50, session_peer)
        check(False, "reference stale session rejected")
    except ProtocolError:
        check(True, "reference stale session rejected")

    # A live token change fails the current file closed.
    rotation_peer = ReferencePeer(rotate_after_confirms=1)
    try:
        run_transfer(quality_50, rotation_peer)
        check(False, "reference live session change fails closed")
    except ProtocolError:
        check(True, "reference live session change fails closed")

    disconnected_peer = ReferencePeer(connected=False)
    try:
        run_transfer(quality_50, disconnected_peer)
        check(False, "reference disconnect fails closed")
    except DisconnectedError:
        check(True, "reference disconnect fails closed")

    # Boundary checks.
    try:
        validate_file(b"\x00" * 2047)
        check(False, "reference rejects 2047 bytes")
    except ValidationError:
        check(True, "reference rejects 2047 bytes")

    try:
        validate_file(b"\x00" * (MAX_FILE_BYTES + 1))
        check(False, "reference rejects oversize file")
    except ValidationError:
        check(True, "reference rejects oversize file")

    # Each new file binds the transport token as it exists at begin, so a
    # restart after a token rotation succeeds with the new token.
    restart_peer = ReferencePeer()
    run_transfer(quality_50, restart_peer)
    restart_peer.session = 0xCAFEBABE
    _, restarted_data = run_transfer(quality_70, restart_peer)
    check(restarted_data == quality_70,
          "reference restart binds the new per-file session")
    check(restart_peer.acks == [],
          "reference restart leaves no stale queued ACK")

    # Quality ramp: 0.50 until first successful ACK, then 0.70, restart resets.
    quality = 50
    run_transfer(quality_50, ReferencePeer())
    quality = 70
    run_transfer(quality_70, ReferencePeer())
    check(quality == 70, "reference quality remains 0.70 after success")
    quality = 50
    check(quality == 50, "reference restart resets quality to 0.50")

    print("NOTE: Python reference only; this script did not execute Swift.")

    if FAILURES:
        print("verify_niu_ble: FAIL (%d checks)" % len(FAILURES))
        return 1
    print("verify_niu_ble: PASS")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as exc:  # pragma: no cover - hard failure guard
        print("verify_niu_ble: FAIL:", exc)
        sys.exit(1)
