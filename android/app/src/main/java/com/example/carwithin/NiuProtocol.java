package com.example.carwithin;

import java.io.ByteArrayOutputStream;
import java.io.EOFException;
import java.io.IOException;
import java.io.InputStream;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;

/**
 * NIU NXT Hyper Wi-Fi dashboard wire format, port 11119.
 *
 * <p>Control frames are copied from the captured official App traffic. The dashboard
 * answers with {@code 06 xx}; {@code 06 09} is its roughly two-second heartbeat.
 * The {@code 05 09} frame doubles as handshake and client heartbeat.
 *
 * <p>Video access units are Annex-B H.264 split into at most 4096-byte fragments.
 * The 16-bit length covers the 13-byte video header, the fragment, the CRC and the
 * trailing {@code 0x96}. The CRC-16 is calculated over every byte from {@code 5A A5}
 * through the fragment bytes. The fragment counter counts down so the last fragment
 * is zero.
 *
 * <p>The separate 2025 NX experimental dialect uses the same control frames and port
 * but a 4-byte timestamp, a marker byte and byte offsets instead of a countdown.
 * This class is deliberately free of Android types so the packet layout can be
 * checked by a plain JVM test or a loopback peer.
 */
final class NiuProtocol {
    static final int PORT = 11119;
    static final int MAX_FRAGMENT = 4096;
    static final int MAX_FRAME_LENGTH = 4096;
    static final int HEADER_BYTES = 13;
    static final int NX2025_HEADER_BYTES = 16;

    static final byte[] HANDSHAKE = {
        0x5a, (byte) 0xa5, 0x00, 0x0a, 0x05, 0x09,
        0x00, 0x00, 0x00, 0x00, 0x01, 0x1c, (byte) 0xd3, (byte) 0x96
    };
    static final byte[] START = {
        0x5a, (byte) 0xa5, 0x00, 0x06, 0x05, 0x07,
        0x00, 0x34, 0x68, (byte) 0x96
    };
    static final byte[] STOP = {
        0x5a, (byte) 0xa5, 0x00, 0x06, 0x05, 0x08,
        0x00, 0x60, (byte) 0xb2, (byte) 0x96
    };

    private NiuProtocol() {}

    static byte[] handshake() { return HANDSHAKE.clone(); }

    static byte[] start() { return START.clone(); }

    /** {@code 05 09} is also the heartbeat observed on the captured control channel. */
    static byte[] heartbeat() { return HANDSHAKE.clone(); }

    static byte[] stop() { return STOP.clone(); }

    /** Standard NIU framing with the official CRC-16 trailer by default. */
    static List<byte[]> videoPackets(byte[] accessUnit) {
        return videoPackets(accessUnit, true);
    }

    /**
     * Standard NIU framing. {@code checksum=true} writes the official CRC-16;
     * {@code false} writes {@code 00 00} in the same two trailer bytes. Header,
     * fragmentation and countdown stay identical.
     */
    static List<byte[]> videoPackets(byte[] accessUnit, boolean checksum) {
        if (accessUnit == null || accessUnit.length == 0) return Collections.emptyList();
        if (accessUnit.length > 0xffffff) throw new IllegalArgumentException("NIU access unit too large");
        int count = (accessUnit.length + MAX_FRAGMENT - 1) / MAX_FRAGMENT;
        List<byte[]> packets = new ArrayList<>(count);
        for (int index = 0; index < count; index++) {
            int start = index * MAX_FRAGMENT;
            int end = Math.min(start + MAX_FRAGMENT, accessUnit.length);
            int chunk = end - start;
            int payloadLength = HEADER_BYTES + chunk + 3;
            ByteArrayOutputStream checked = new ByteArrayOutputStream(4 + HEADER_BYTES + chunk);
            checked.write(0x5a);
            checked.write(0xa5);
            checked.write((payloadLength >>> 8) & 0xff);
            checked.write(payloadLength & 0xff);
            checked.write(0x03);
            checked.write(0x05);
            for (int zero = 0; zero < 6; zero++) checked.write(0);
            checked.write((accessUnit.length >>> 16) & 0xff);
            checked.write((accessUnit.length >>> 8) & 0xff);
            checked.write(accessUnit.length & 0xff);
            int remaining = count - 1 - index;
            checked.write((remaining >>> 8) & 0xff);
            checked.write(remaining & 0xff);
            checked.write(accessUnit, start, chunk);
            byte[] body = checked.toByteArray();
            int crc = checksum ? crc16(body) : 0;
            ByteArrayOutputStream packet = new ByteArrayOutputStream(body.length + 3);
            packet.write(body, 0, body.length);
            packet.write((crc >>> 8) & 0xff);
            packet.write(crc & 0xff);
            packet.write(0x96);
            packets.add(packet.toByteArray());
        }
        return packets;
    }

    /**
     * Patches only the {@code level_idc} byte of SPS NAL units. The input is never
     * mutated and is returned by reference when no change is needed. Clone-on-change
     * preserves the original 3/4-byte Annex-B prefixes, trailing zeros and every other
     * byte. Level 0 means automatic and leaves the encoder SPS untouched.
     */
    static byte[] patchSpsLevel(byte[] accessUnit, int level) {
        if (level == 0 || accessUnit == null || accessUnit.length < 5) return accessUnit;
        byte[] patched = null;
        int at = 0;
        while (true) {
            int start = findStartCode(accessUnit, at);
            if (start < 0) break;
            int prefix = Avc.startLength(accessUnit, start);
            int payload = start + prefix;
            int next = findStartCode(accessUnit, payload);
            int end = next < 0 ? accessUnit.length : next;
            if (payload + 4 <= end && (accessUnit[payload] & 31) == 7
                && (accessUnit[payload + 3] & 0xff) != level) {
                if (patched == null) patched = accessUnit.clone();
                patched[payload + 3] = (byte) level;
            }
            if (next < 0) break;
            at = next;
        }
        return patched != null ? patched : accessUnit;
    }

    private static int findStartCode(byte[] data, int from) {
        for (int index = Math.max(0, from); index + 2 < data.length; index++) {
            if (data[index] == 0 && data[index + 1] == 0 && data[index + 2] == 1) return index;
        }
        return -1;
    }

    /**
     * 2025 NX experimental framing: {@code 5A A5 | u16BE(chunk + 16) | 03 05 |
     * u32BE(timestamp) | 4C | u32BE(full length) | u32BE(offset) | chunk | 96}.
     * There is no CRC and no countdown. The caller supplies the timestamp so all
     * fragments of one access unit share exactly the same low 32 bits.
     */
    static List<byte[]> nx2025Packets(byte[] accessUnit, long unixEpochMillis) {
        if (accessUnit == null || accessUnit.length == 0) return Collections.emptyList();
        int count = (accessUnit.length + MAX_FRAGMENT - 1) / MAX_FRAGMENT;
        int timestamp = (int) (unixEpochMillis & 0xffffffffL);
        List<byte[]> packets = new ArrayList<>(count);
        for (int index = 0; index < count; index++) {
            int offset = index * MAX_FRAGMENT;
            int end = Math.min(offset + MAX_FRAGMENT, accessUnit.length);
            int chunk = end - offset;
            int payloadLength = NX2025_HEADER_BYTES + chunk;
            ByteArrayOutputStream packet = new ByteArrayOutputStream(4 + payloadLength);
            packet.write(0x5a);
            packet.write(0xa5);
            packet.write((payloadLength >>> 8) & 0xff);
            packet.write(payloadLength & 0xff);
            packet.write(0x03);
            packet.write(0x05);
            writeInt(packet, timestamp);
            packet.write(0x4c);
            writeInt(packet, accessUnit.length);
            writeInt(packet, offset);
            packet.write(accessUnit, offset, chunk);
            packet.write(0x96);
            packets.add(packet.toByteArray());
        }
        return packets;
    }

    /** CRC-16/... from the official App: init 0xFFFF, reflected poly 0xE32A, no final XOR. */
    static int crc16(byte[] data) {
        int crc = 0xffff;
        for (byte value : data) {
            crc ^= value & 0xff;
            for (int bit = 0; bit < 8; bit++) {
                crc = (crc & 1) != 0 ? (crc >>> 1) ^ 0xe32a : crc >>> 1;
            }
        }
        return crc & 0xffff;
    }

    private static void writeInt(ByteArrayOutputStream out, int value) {
        out.write((value >>> 24) & 0xff);
        out.write((value >>> 16) & 0xff);
        out.write((value >>> 8) & 0xff);
        out.write(value & 0xff);
    }

    /** Reads one whole {@code 5A A5} reply and returns its payload without the trailing 0x96. */
    static byte[] readReply(InputStream in) throws IOException {
        byte[] header = new byte[4];
        readFully(in, header);
        if ((header[0] & 0xff) != 0x5a || (header[1] & 0xff) != 0xa5)
            throw new IOException("NIU dashboard reply header is invalid");
        int length = ((header[2] & 0xff) << 8) | (header[3] & 0xff);
        if (length <= 0 || length > MAX_FRAME_LENGTH)
            throw new IOException("NIU dashboard reply length is invalid: " + length);
        byte[] payload = new byte[length];
        readFully(in, payload);
        return payload;
    }

    private static void readFully(InputStream in, byte[] target) throws IOException {
        int offset = 0;
        while (offset < target.length) {
            int read = in.read(target, offset, target.length - offset);
            if (read < 0) throw new EOFException("NIU dashboard closed the connection");
            offset += read;
        }
    }
}
