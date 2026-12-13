package com.example.carwithin;

import org.junit.Test;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.DataInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.ServerSocket;
import java.net.Socket;
import java.util.Arrays;
import java.util.List;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicReference;

import static org.junit.Assert.assertArrayEquals;
import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertSame;
import static org.junit.Assert.assertTrue;
import static org.junit.Assert.fail;

public class NiuProtocolTest {
    @Test public void controlFramesMatchCapturedOfficialTraffic() {
        assertArrayEquals(new byte[]{
            0x5a, (byte) 0xa5, 0x00, 0x0a, 0x05, 0x09,
            0x00, 0x00, 0x00, 0x00, 0x01, 0x1c, (byte) 0xd3, (byte) 0x96
        }, NiuProtocol.handshake());
        assertArrayEquals(new byte[]{
            0x5a, (byte) 0xa5, 0x00, 0x06, 0x05, 0x07, 0x00, 0x34, 0x68, (byte) 0x96
        }, NiuProtocol.start());
        assertArrayEquals(new byte[]{
            0x5a, (byte) 0xa5, 0x00, 0x06, 0x05, 0x08, 0x00, 0x60, (byte) 0xb2, (byte) 0x96
        }, NiuProtocol.stop());
        assertArrayEquals(NiuProtocol.handshake(), NiuProtocol.heartbeat());
    }

    @Test public void standardCrcMatchesKnownOfficialVectors() {
        assertEquals(0x3468, NiuProtocol.crc16(hex("5aa50006050700")));
        assertEquals(0x60b2, NiuProtocol.crc16(hex("5aa50006050800")));
        assertEquals(0x1cd3, NiuProtocol.crc16(hex("5aa5000a05090000000001")));
        assertEquals(0xc651, NiuProtocol.crc16(hex("5aa50015030500000000000000000500000000000165")));
    }

    @Test public void oneFragmentCarriesWholeAccessUnitLengthAndZeroCountdown() {
        byte[] accessUnit = new byte[32];
        Arrays.fill(accessUnit, (byte) 0x11);
        List<byte[]> packets = NiuProtocol.videoPackets(accessUnit);
        assertEquals(1, packets.size());
        byte[] packet = packets.get(0);
        assertEquals(4 + 13 + accessUnit.length + 3, packet.length);
        assertEquals(13 + accessUnit.length + 3, ((packet[2] & 0xff) << 8) | (packet[3] & 0xff));
        assertEquals(0x03, packet[4] & 0xff);
        assertEquals(0x05, packet[5] & 0xff);
        for (int index = 6; index < 12; index++) assertEquals(0, packet[index]);
        assertEquals(accessUnit.length, ((packet[12] & 0xff) << 16) | ((packet[13] & 0xff) << 8) | (packet[14] & 0xff));
        assertEquals(0, ((packet[15] & 0xff) << 8) | (packet[16] & 0xff));
        assertArrayEquals(accessUnit, Arrays.copyOfRange(packet, 17, 17 + accessUnit.length));
        int crc = ((packet[packet.length - 3] & 0xff) << 8) | (packet[packet.length - 2] & 0xff);
        assertEquals(NiuProtocol.crc16(Arrays.copyOfRange(packet, 0, packet.length - 3)), crc);
        assertEquals(0x96, packet[packet.length - 1] & 0xff);
    }

    @Test public void largeAccessUnitFragmentsWithDescendingCounter() {
        byte[] accessUnit = new byte[5000];
        for (int index = 0; index < accessUnit.length; index++) accessUnit[index] = (byte) index;
        List<byte[]> packets = NiuProtocol.videoPackets(accessUnit);
        assertEquals(2, packets.size());
        int firstChunk = 4096;
        int secondChunk = 904;
        assertEquals(13 + firstChunk + 3, ((packets.get(0)[2] & 0xff) << 8) | (packets.get(0)[3] & 0xff));
        assertEquals(13 + secondChunk + 3, ((packets.get(1)[2] & 0xff) << 8) | (packets.get(1)[3] & 0xff));
        assertEquals(1, ((packets.get(0)[15] & 0xff) << 8) | (packets.get(0)[16] & 0xff));
        assertEquals(0, ((packets.get(1)[15] & 0xff) << 8) | (packets.get(1)[16] & 0xff));
        ByteArrayOutputStream rebuilt = new ByteArrayOutputStream();
        for (byte[] packet : packets) {
            int chunk = packet.length - 4 - 13 - 3;
            assertTrue(chunk <= NiuProtocol.MAX_FRAGMENT);
            int crc = ((packet[packet.length - 3] & 0xff) << 8) | (packet[packet.length - 2] & 0xff);
            assertEquals(NiuProtocol.crc16(Arrays.copyOfRange(packet, 0, packet.length - 3)), crc);
            rebuilt.write(packet, 17, chunk);
        }
        assertArrayEquals(accessUnit, rebuilt.toByteArray());
    }

    @Test public void nx2025UsesTimestampOffsetFramingWithoutCrc() {
        long timestamp = 0x1_0000_1234L;
        for (int length : new int[]{4096, 4097}) {
            byte[] accessUnit = new byte[length];
            for (int index = 0; index < length; index++) accessUnit[index] = (byte) index;
            List<byte[]> packets = NiuProtocol.nx2025Packets(accessUnit, timestamp);
            assertEquals(length == 4096 ? 1 : 2, packets.size());
            ByteArrayOutputStream rebuilt = new ByteArrayOutputStream();
            int expectedOffset = 0;
            for (byte[] packet : packets) {
                int chunk = packet.length - 4 - 16;
                assertEquals(16 + chunk, ((packet[2] & 0xff) << 8) | (packet[3] & 0xff));
                assertEquals(0x03, packet[4] & 0xff);
                assertEquals(0x05, packet[5] & 0xff);
                assertEquals(0x1234, ((packet[6] & 0xff) << 24) | ((packet[7] & 0xff) << 16)
                    | ((packet[8] & 0xff) << 8) | (packet[9] & 0xff));
                assertEquals(0x4c, packet[10] & 0xff);
                assertEquals(length, intAt(packet, 11));
                assertEquals(expectedOffset, intAt(packet, 15));
                assertEquals(0x96, packet[packet.length - 1] & 0xff);
                rebuilt.write(packet, 19, chunk);
                expectedOffset += chunk;
            }
            assertArrayEquals(accessUnit, rebuilt.toByteArray());
        }
    }

    @Test public void emptyAccessUnitProducesNoPacket() {
        assertTrue(NiuProtocol.videoPackets(new byte[0]).isEmpty());
        assertTrue(NiuProtocol.videoPackets(new byte[0], false).isEmpty());
    }

    @Test public void zeroChecksumVariantKeepsHeaderAndPayloadButWritesTwoZeroes() {
        byte[] accessUnit = new byte[5000];
        for (int index = 0; index < accessUnit.length; index++) accessUnit[index] = (byte) (index * 3);
        List<byte[]> crc = NiuProtocol.videoPackets(accessUnit, true);
        List<byte[]> zero = NiuProtocol.videoPackets(accessUnit, false);
        assertEquals(crc.size(), zero.size());
        ByteArrayOutputStream rebuilt = new ByteArrayOutputStream();
        for (int index = 0; index < zero.size(); index++) {
            byte[] packet = zero.get(index);
            assertArrayEquals(Arrays.copyOf(crc.get(index), 17),
                Arrays.copyOf(packet, 17));
            assertEquals(0, packet[packet.length - 3] & 0xff);
            assertEquals(0, packet[packet.length - 2] & 0xff);
            assertEquals(0x96, packet[packet.length - 1] & 0xff);
            int chunk = packet.length - 4 - 13 - 3;
            assertTrue(chunk <= NiuProtocol.MAX_FRAGMENT);
            rebuilt.write(packet, 17, chunk);
        }
        assertArrayEquals(accessUnit, rebuilt.toByteArray());
    }

    @Test public void manualSpsLevelPatchesOnlyLevelByteAndPreservesAnnexBPrefixes() {
        byte[] accessUnit = {
            0, 0, 1, 0x67, 0x64, 0x00, 0x1f, 0x11, 0x00, 0x00,
            0, 0, 0, 1, 0x68, (byte) 0xee, 0x3c, (byte) 0x80,
            0, 0, 1, 0x65, (byte) 0x88, (byte) 0x84, 0x00
        };
        byte[] untouched = accessUnit.clone();
        byte[] patched = NiuProtocol.patchSpsLevel(accessUnit, 22);
        assertArrayEquals(untouched, accessUnit);
        assertEquals(accessUnit.length, patched.length);
        assertEquals(22, patched[6] & 0xff);
        for (int index = 0; index < patched.length; index++) {
            if (index != 6) assertEquals("byte " + index, accessUnit[index], patched[index]);
        }
        assertEquals(42, NiuProtocol.patchSpsLevel(accessUnit, 42)[6] & 0xff);
        assertSame(accessUnit, NiuProtocol.patchSpsLevel(accessUnit, 0));
    }

    @Test public void manualSpsLevelAlsoHandlesFourBytePrefixes() {
        byte[] accessUnit = {0, 0, 0, 1, 0x67, 0x64, 0x00, 0x1f, 0x11, 0x00};
        byte[] patched = NiuProtocol.patchSpsLevel(accessUnit, 30);
        assertEquals(30, patched[7] & 0xff);
        assertEquals(0x00, patched[9] & 0xff);
        assertEquals(accessUnit.length, patched.length);
        assertArrayEquals(accessUnit, NiuProtocol.patchSpsLevel(accessUnit, 0));
    }

    @Test public void loopbackPeerExchangesControlFramesAndReply() throws Exception {
        try (ServerSocket server = new ServerSocket(0)) {
            CountDownLatch done = new CountDownLatch(1);
            AtomicReference<Throwable> problem = new AtomicReference<>();
            Thread peer = new Thread(() -> {
                try (Socket socket = server.accept()) {
                    DataInputStream in = new DataInputStream(socket.getInputStream());
                    OutputStream out = socket.getOutputStream();
                    assertFrame(in, NiuProtocol.handshake());
                    assertFrame(in, NiuProtocol.start());
                    byte[] reply = {0x5a, (byte) 0xa5, 0x00, 0x02, 0x06, 0x09};
                    out.write(reply);
                    out.flush();
                    assertFrame(in, NiuProtocol.stop());
                } catch (Throwable error) {
                    problem.set(error);
                } finally {
                    done.countDown();
                }
            }, "NIU loopback dashboard");
            peer.setDaemon(true);
            peer.start();

            try (Socket client = new Socket("127.0.0.1", server.getLocalPort())) {
                client.setSoTimeout(4000);
                client.getOutputStream().write(NiuProtocol.handshake());
                client.getOutputStream().write(NiuProtocol.start());
                client.getOutputStream().flush();
                assertArrayEquals(new byte[]{0x06, 0x09}, NiuProtocol.readReply(client.getInputStream()));
                client.getOutputStream().write(NiuProtocol.stop());
                client.getOutputStream().flush();
            }
            assertTrue("loopback peer did not finish", done.await(4, TimeUnit.SECONDS));
            if (problem.get() != null) throw new AssertionError(problem.get());
        }
    }

    @Test public void replyLengthIsBoundedBeforeAllocation() {
        try {
            NiuProtocol.readReply(new ByteArrayInputStream(new byte[]{
                0x5a, (byte) 0xa5, 0x10, 0x01
            }));
            fail("oversize reply must be rejected");
        } catch (IOException expected) {
            assertTrue(expected.getMessage().contains("length"));
        }
    }

    private static void assertFrame(DataInputStream in, byte[] expected) throws IOException {
        byte[] actual = new byte[expected.length];
        in.readFully(actual);
        assertArrayEquals(expected, actual);
    }

    private static byte[] hex(String text) {
        byte[] value = new byte[text.length() / 2];
        for (int index = 0; index < value.length; index++) {
            value[index] = (byte) Integer.parseInt(text.substring(index * 2, index * 2 + 2), 16);
        }
        return value;
    }

    private static int intAt(byte[] value, int offset) {
        return ((value[offset] & 0xff) << 24) | ((value[offset + 1] & 0xff) << 16)
            | ((value[offset + 2] & 0xff) << 8) | (value[offset + 3] & 0xff);
    }
}
