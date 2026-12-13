package com.example.carwithin;

import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.util.List;

/**
 * TCP 11119 client for the NIU Wi-Fi dashboard. The socket is bound to the route's
 * Network first so Android keeps the traffic on the manually joined dashboard AP and
 * never falls back to a P2P group or mobile data.
 */
final class NiuConnection implements AutoCloseable {
    private static final int CONNECT_TIMEOUT_MS = 4_000;
    private static final int READ_TIMEOUT_MS = 5_000;
    private static final long HANDSHAKE_GAP_MS = 350;

    private final Socket socket = new Socket();
    private final P2pController.Route route;
    private final boolean nx2025;
    private final boolean checksum;
    private final int spsLevel;
    private final boolean fragmentedWrite;
    private final int fragmentDelayMs;
    private final Object writeLock = new Object();
    private final java.util.concurrent.atomic.AtomicBoolean closing = new java.util.concurrent.atomic.AtomicBoolean();
    private volatile OutputStream out;
    private volatile boolean closed;
    private volatile boolean cancelled;
    private volatile IOException failure;
    private volatile int replies;
    private Thread reader;

    NiuConnection(P2pController.Route route, boolean nx2025) {
        this(route, nx2025, null);
    }

    NiuConnection(P2pController.Route route, boolean nx2025, NiuStreamOptions options) {
        NiuStreamOptions settings = options != null ? options : NiuStreamOptions.defaults();
        this.route = route;
        this.nx2025 = nx2025;
        this.checksum = !nx2025 && settings.checksum();
        this.spsLevel = settings.spsLevel();
        this.fragmentedWrite = settings.fragmentedWrite();
        this.fragmentDelayMs = settings.fragmentDelayMs();
    }

    void start() throws IOException {
        try {
            if (route == null) throw new IOException("小牛仪表路由不可用");
            if (route.network() != null) route.network().bindSocket(socket);
            socket.bind(new InetSocketAddress(route.local(), 0));
            socket.connect(new InetSocketAddress(route.remote(), NiuProtocol.PORT), CONNECT_TIMEOUT_MS);
            socket.setTcpNoDelay(true);
            socket.setKeepAlive(true);
            socket.setSoTimeout(READ_TIMEOUT_MS);
            socket.setSendBufferSize(256 * 1024);
            out = socket.getOutputStream();
            write(NiuProtocol.handshake());
            pause(HANDSHAKE_GAP_MS);
            write(NiuProtocol.start());
            reader = new Thread(this::readLoop, "NIU dashboard replies");
            reader.setDaemon(true);
            reader.start();
        } catch (IOException | RuntimeException error) {
            closeSocket();
            throw error;
        }
    }

    void heartbeat() throws IOException {
        checkHealth();
        write(NiuProtocol.heartbeat());
    }

    void send(byte[] accessUnit) throws IOException {
        checkHealth();
        byte[] framed = NiuProtocol.patchSpsLevel(accessUnit, spsLevel);
        List<byte[]> packets = nx2025
            ? NiuProtocol.nx2025Packets(framed, System.currentTimeMillis())
            : NiuProtocol.videoPackets(framed, checksum);
        if (packets.isEmpty()) return;
        synchronized (writeLock) {
            if (closed || cancelled) throw new IOException("小牛投屏会话已停止");
            if (out == null) throw new IOException("小牛仪表连接尚未建立");
            NiuPacketWriter.write(out, packets, fragmentedWrite, fragmentDelayMs, () -> closed || cancelled);
        }
    }

    int replies() {
        return replies;
    }

    void checkHealth() throws IOException {
        if (failure != null) throw failure;
        if (closed || cancelled) throw new IOException("小牛投屏会话已停止");
    }

    private void write(byte[] frame) throws IOException {
        synchronized (writeLock) {
            if (closed || cancelled) throw new IOException("小牛投屏会话已停止");
            if (out == null) throw new IOException("小牛仪表连接尚未建立");
            out.write(frame);
        }
    }

    private void pause(long milliseconds) throws IOException {
        long deadline = System.nanoTime() + milliseconds * 1_000_000L;
        while (!cancelled && !closed) {
            long remaining = deadline - System.nanoTime();
            if (remaining <= 0) return;
            try {
                Thread.sleep(Math.min(20, Math.max(1, remaining / 1_000_000L)));
            } catch (InterruptedException interrupted) {
                Thread.currentThread().interrupt();
                throw new IOException("小牛投屏启动被中断", interrupted);
            }
        }
        throw new IOException("小牛投屏会话已停止");
    }

    private void readLoop() {
        try (InputStream in = socket.getInputStream()) {
            while (!closed && !cancelled) {
                NiuProtocol.readReply(in);
                replies++;
            }
        } catch (IOException error) {
            if (!closed && !cancelled) fail(error);
        }
    }

    private void fail(IOException error) {
        if (failure == null) failure = new IOException("小牛仪表连接中断：" + message(error), error);
        closeSocket();
    }

    private static String message(IOException error) {
        String text = error.getMessage();
        return text == null || text.isEmpty() ? error.getClass().getSimpleName() : text;
    }

    /** Immediate stop path: never blocks the caller while a STOP frame is attempted. */
    void cancel() {
        if (closed || closing.get()) return;
        cancelled = true;
        Thread end = new Thread(this::stopAndClose, "NIU dashboard stop");
        end.setDaemon(true);
        end.start();
    }

    @Override
    public void close() {
        if (closed) return;
        stopAndClose();
    }

    private void stopAndClose() {
        if (!closing.compareAndSet(false, true)) return;
        Thread end = new Thread(() -> {
            try {
                writeStop();
            } catch (IOException ignored) {
                // The socket is about to close; the dashboard simply leaves the mirror screen.
            }
        }, "NIU dashboard stop");
        end.setDaemon(true);
        end.start();
        try {
            end.join(250);
        } catch (InterruptedException interrupted) {
            Thread.currentThread().interrupt();
        }
        closeSocket();
    }

    private void writeStop() throws IOException {
        synchronized (writeLock) {
            if (out == null || socket.isClosed()) return;
            out.write(NiuProtocol.stop());
        }
    }

    private void closeSocket() {
        closed = true;
        try { socket.close(); } catch (IOException ignored) { }
        Thread active = reader;
        if (active != null && active != Thread.currentThread()) {
            try { active.join(250); } catch (InterruptedException interrupted) {
                Thread.currentThread().interrupt();
            }
        }
    }
}
