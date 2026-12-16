package com.example.carwithin;

import org.junit.Test;

import java.io.DataInputStream;
import java.io.EOFException;
import java.io.IOException;
import java.io.OutputStream;
import java.net.Inet4Address;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicReference;

import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;
import static org.junit.Assert.fail;

public class NiuConnectionTest {
    private static final NiuStreamOptions STRICT = new NiuStreamOptions(
        true, false, 0, 0, false, 1, 0,
        true, false, 2, 0, false, false, 30);

    @Test public void ackBeforeStartCannotGrantStrictAck() {
        NiuConnection connection = new NiuConnection(null, NiuProtocol.FORMAT_TIMESTAMP_COUNTDOWN, STRICT);
        NiuProtocol.Reply ack = new NiuProtocol.Reply(
            0x06, 0x07, 0x00, new byte[]{0x00}, true, true, 11);
        connection.handleReplyForTest(ack);
        assertFalse("pre-start ACK must not complete the strict start", connection.ackReceivedForTest());
    }

    @Test public void ackAfterStrictDeadlineCannotGrantOrRefresh() {
        NiuConnection connection = new NiuConnection(null, NiuProtocol.FORMAT_TIMESTAMP_COUNTDOWN, STRICT);
        NiuProtocol.Reply ack = new NiuProtocol.Reply(
            0x06, 0x07, 0x00, new byte[]{0x00}, true, true, 11);
        connection.handleStrictAckForTest(ack, System.nanoTime() - 1);
        assertFalse("ACK beyond the deadline must not latch", connection.ackReceivedForTest());
    }

    @Test public void initialStrictAckStaysLatchedAgainstLateRefusal() {
        NiuConnection connection = new NiuConnection(null, NiuProtocol.FORMAT_TIMESTAMP_COUNTDOWN, STRICT);
        NiuProtocol.Reply ack = new NiuProtocol.Reply(
            0x06, 0x07, 0x00, new byte[]{0x00}, true, true, 11);
        connection.handleStrictAckForTest(ack, System.nanoTime() + 1_000_000_000L);
        assertTrue(connection.ackReceivedForTest());
        connection.handleReplyForTest(new NiuProtocol.Reply(
            0x06, 0x07, 0x00, new byte[]{0x02}, true, true, 11));
        assertTrue("late refusal must not clear the accepted ACK", connection.ackReceivedForTest());
    }

    @Test public void strictStartSendsOnlyStartAndAcceptsStatusZeroAck() throws Exception {
        runPeer((socket, in, out) -> {
            assertFrame(in, NiuProtocol.START);
            out.write(reply(0x06, 0x07, 0x00, new byte[]{0x00}, true));
            out.flush();
            sleep(400);
        }, (route, port) -> {
            try (NiuConnection connection = new NiuConnection(
                route, NiuProtocol.FORMAT_TIMESTAMP_COUNTDOWN, STRICT, port, 2_000)) {
                connection.start();
                assertTrue(connection.replies() >= 0);
            }
        });
    }

    @Test public void noStartUntilParameterSetsAndIdrThenFirstFrameAndStop() throws Exception {
        byte[] picture = new byte[]{0,0,0,1,0x67,1,0,0,0,1,0x68,2,0,0,0,1,0x65,3};
        runPeer((socket, in, out) -> {
            socket.setSoTimeout(3000);
            assertFrame(in, NiuProtocol.START);
            out.write(reply(0x06, 0x07, 0, new byte[]{0}, true));
            out.flush();
            for (byte[] packet : NiuProtocol.videoPackets(picture, true)) assertFrame(in, packet);
            assertFrame(in, NiuProtocol.stop());
        }, (route, port) -> {
            try (NiuConnection connection = new NiuConnection(
                route, NiuProtocol.FORMAT_COUNTDOWN, STRICT, port, 2_000)) {
                assertFalse(connection.startWithFirstFrame(new byte[]{0,0,1,0x41,1}));
                assertFalse(connection.startWithFirstFrame(new byte[]{0,0,1,0x65,1}));
                assertFalse(connection.navigationRequested());
                assertTrue(connection.startWithFirstFrame(picture));
                assertTrue(connection.navigationRequested());
            }
        });
    }

    @Test public void fxSendsConfigurationOnFirstIdrAndChangePerConnection() throws Exception {
        byte[] config = {0,0,0,1,0x67,1,0,0,0,1,0x68,2};
        byte[] changed = config.clone();
        changed[5] = 9;
        byte[] idr = {0,0,0,1,0x65,3};
        NiuStreamOptions options = new NiuStreamOptions(true, false, 0, 0, false, 1, 0,
            true, false, 2, 0, true, false, 30, true, true);
        for (int session = 0; session < 2; session++) {
            runPeer((socket, in, out) -> {
                socket.setSoTimeout(3000);
                assertFrame(in, NiuProtocol.START);
                out.write(reply(0x06, 0x07, 0, new byte[]{0}, true));
                out.flush();
                for (byte[] unit : new byte[][]{config, idr, idr, changed, idr}) {
                    byte[] packet = new byte[NiuProtocol.timestampCountdownPackets(unit, 0).get(0).length];
                    in.readFully(packet);
                    int time = java.nio.ByteBuffer.wrap(packet).getInt(7);
                    org.junit.Assert.assertArrayEquals(NiuProtocol.timestampCountdownPackets(unit, time).get(0), packet);
                }
                assertFrame(in, NiuProtocol.stop());
            }, (route, port) -> {
                try (NiuConnection connection = new NiuConnection(
                    route, NiuProtocol.FORMAT_TIMESTAMP_COUNTDOWN, options, port, 2_000)) {
                    assertTrue(connection.startWithFirstFrame(Avc.join(config, idr)));
                    connection.send(Avc.join(config, idr));
                    connection.send(Avc.join(changed, idr));
                }
            });
        }
    }

    @Test public void strictStartTimesOutWithoutAck() throws Exception {
        runPeer((socket, in, out) -> {
            assertFrame(in, NiuProtocol.START);
            socket.setSoTimeout(2000);
            assertFrame(in, NiuProtocol.stop());
        }, (route, port) -> {
            try (NiuConnection connection = new NiuConnection(
                route, NiuProtocol.FORMAT_TIMESTAMP_COUNTDOWN, STRICT, port, 200)) {
                try {
                    connection.start();
                    fail("strict start must time out without an ACK");
                } catch (IOException expected) {
                    assertTrue(expected.getMessage().contains("超时"));
                }
            }
        });
    }

    @Test public void strictStartRejectsNonZeroAckStatus() throws Exception {
        runPeer((socket, in, out) -> {
            assertFrame(in, NiuProtocol.START);
            out.write(reply(0x06, 0x07, 0x00, new byte[]{0x02}, true));
            out.flush();
            sleep(400);
        }, (route, port) -> {
            try (NiuConnection connection = new NiuConnection(
                route, NiuProtocol.FORMAT_TIMESTAMP_COUNTDOWN, STRICT, port, 2_000)) {
                try {
                    connection.start();
                    fail("strict start must reject a non-zero ACK status");
                } catch (IOException expected) {
                    assertTrue(expected.getMessage().contains("拒绝"));
                }
            }
        });
    }

    @Test public void strictStartRejectsAckWithBadCrc() throws Exception {
        runPeer((socket, in, out) -> {
            assertFrame(in, NiuProtocol.START);
            out.write(reply(0x06, 0x07, 0x00, new byte[]{0x00}, false));
            out.flush();
            assertFrame(in, NiuProtocol.stop());
        }, (route, port) -> {
            try (NiuConnection connection = new NiuConnection(
                route, NiuProtocol.FORMAT_TIMESTAMP_COUNTDOWN, STRICT, port, 2_000)) {
                try {
                    connection.start();
                    fail("strict start must reject an invalid ACK CRC");
                } catch (IOException expected) {
                    assertTrue(expected.getMessage().contains("CRC"));
                }
            }
        });
    }

    @Test public void duplicateAckOrRefusalAfterSuccessDoesNotChangeDecision() throws Exception {
        runPeer((socket, in, out) -> {
            assertFrame(in, NiuProtocol.START);
            out.write(reply(0x06, 0x07, 0x00, new byte[]{0x00}, true));
            out.write(reply(0x06, 0x07, 0x00, new byte[]{0x02}, true));
            out.flush();
            sleep(400);
        }, (route, port) -> {
            try (NiuConnection connection = new NiuConnection(
                route, NiuProtocol.FORMAT_TIMESTAMP_COUNTDOWN, STRICT, port, 2_000)) {
                connection.start();
                sleep(200);
                connection.checkHealth();
            }
        });
    }

    @Test public void heartbeatTimeoutDetectsSilentDashboardWithoutFrames() throws Exception {
        NiuStreamOptions options = new NiuStreamOptions(
            true, false, 0, 0, false, 1, 0,
            false, true, 2, 10, false, false, 0);
        runPeer((socket, in, out) -> {
            assertFrame(in, NiuProtocol.HANDSHAKE);
            assertFrame(in, NiuProtocol.START);
            assertFrame(in, NiuProtocol.stop());
            assertTrue("only one stop before EOF", in.read() == -1);
        }, (route, port) -> {
            try (NiuConnection connection = new NiuConnection(
                route, NiuProtocol.FORMAT_COUNTDOWN, options, port, 2_000, 200)) {
                connection.start();
                sleep(1_200);
                try {
                    connection.checkHealth();
                    fail("silent dashboard must trip heartbeat timeout");
                } catch (IOException expected) {
                    assertTrue(expected.getMessage().contains("心跳超时"));
                }
            }
        });
    }

    @Test public void optionalAckStillHonorsVerifiedRefusalAndSendsStopOnce() throws Exception {
        NiuStreamOptions lenient = new NiuStreamOptions(
            true, false, 0, 0, false, 1, 0,
            false, false, 2, 0, false, false, 30);
        runPeer((socket, in, out) -> {
            assertFrame(in, NiuProtocol.HANDSHAKE);
            assertFrame(in, NiuProtocol.START);
            out.write(reply(0x06, 0x07, 0, new byte[]{2}, true));
            out.flush();
            assertFrame(in, NiuProtocol.stop());
            assertTrue(in.read() == -1);
        }, (route, port) -> {
            try (NiuConnection link = new NiuConnection(route, NiuProtocol.FORMAT_COUNTDOWN, lenient, port, 2000)) {
                link.start();
                long deadline = System.nanoTime() + 2_000_000_000L;
                try {
                    while (System.nanoTime() < deadline) { link.checkHealth(); sleep(10); }
                    fail("valid refusal was ignored");
                } catch (IOException expected) {
                    assertTrue(link.startRejected());
                    assertTrue(expected.getMessage().contains("拒绝导航启动"));
                }
            }
        });
    }

    @Test public void lenientStartKeepsHandshakeThenStart() throws Exception {
        NiuStreamOptions lenient = new NiuStreamOptions(
            true, false, 0, 0, false, 1, 0,
            false, false, 2, 0, false, false, 30);
        runPeer((socket, in, out) -> {
            assertFrame(in, NiuProtocol.HANDSHAKE);
            assertFrame(in, NiuProtocol.START);
            out.write(reply(0x06, 0x09, 0x00, new byte[]{0, 0, 0, 0}, false));
            out.flush();
            sleep(400);
        }, (route, port) -> {
            try (NiuConnection connection = new NiuConnection(
                route, NiuProtocol.FORMAT_COUNTDOWN, lenient, port, 2_000)) {
                connection.start();
            }
        });
    }

    private interface Handler {
        void handle(Socket socket, DataInputStream in, OutputStream out) throws Exception;
    }

    private interface Client {
        void run(P2pController.Route route, int port) throws Exception;
    }

    private static void runPeer(Handler handler, Client client) throws Exception {
        Inet4Address loopback = (Inet4Address) InetAddress.getByName("127.0.0.1");
        try (ServerSocket server = new ServerSocket(0, 1, loopback)) {
            AtomicReference<Throwable> problem = new AtomicReference<>();
            CountDownLatch done = new CountDownLatch(1);
            Thread peer = new Thread(() -> {
                try (Socket socket = server.accept()) {
                    DataInputStream in = new DataInputStream(socket.getInputStream());
                    handler.handle(socket, in, socket.getOutputStream());
                } catch (Throwable error) {
                    problem.set(error);
                } finally {
                    done.countDown();
                }
            }, "NIU connection test peer");
            peer.setDaemon(true);
            peer.start();
            P2pController.Route route = new P2pController.Route(null, null, loopback, loopback, null);
            client.run(route, server.getLocalPort());
            assertTrue("peer did not finish", done.await(4, TimeUnit.SECONDS));
            if (problem.get() != null) throw new AssertionError(problem.get());
        }
    }

    private static void assertFrame(DataInputStream in, byte[] expected) throws IOException {
        byte[] actual = new byte[expected.length];
        try {
            in.readFully(actual);
        } catch (EOFException error) {
            throw new AssertionError("peer closed before expected frame", error);
        }
        if (!java.util.Arrays.equals(expected, actual)) {
            throw new AssertionError("unexpected frame: " + java.util.Arrays.toString(actual));
        }
    }

    private static byte[] reply(int type, int subtype, int sequence, byte[] payload, boolean validCrc) {
        byte[] body = new byte[3 + payload.length + 3];
        body[0] = (byte) type;
        body[1] = (byte) subtype;
        body[2] = (byte) sequence;
        System.arraycopy(payload, 0, body, 3, payload.length);
        int length = body.length;
        byte[] checked = new byte[4 + length - 3];
        checked[0] = 0x5a;
        checked[1] = (byte) 0xa5;
        checked[2] = (byte) ((length >>> 8) & 0xff);
        checked[3] = (byte) (length & 0xff);
        System.arraycopy(body, 0, checked, 4, length - 3);
        int crc = validCrc ? NiuProtocol.crc16(checked) : 0x1234;
        body[length - 3] = (byte) ((crc >>> 8) & 0xff);
        body[length - 2] = (byte) (crc & 0xff);
        body[length - 1] = (byte) 0x96;
        byte[] packet = new byte[4 + length];
        System.arraycopy(checked, 0, packet, 0, 4);
        System.arraycopy(body, 0, packet, 4, length);
        return packet;
    }

    private static void sleep(long millis) {
        try {
            Thread.sleep(millis);
        } catch (InterruptedException interrupted) {
            Thread.currentThread().interrupt();
        }
    }
}
