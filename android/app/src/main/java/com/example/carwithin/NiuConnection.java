package com.example.carwithin;

import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.net.SocketTimeoutException;
import java.util.List;
import java.util.Locale;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.function.Consumer;

/**
 * TCP 11119 client for the NIU Wi-Fi dashboard. The socket is bound to the route's
 * Network first so Android keeps the traffic on the manually joined dashboard AP and
 * never falls back to a P2P group or mobile data.
 *
 * <p>Strict mode sends {@code 05 07} directly and waits for a valid {@code 06 07}
 * status 0 acknowledgement. Lenient mode keeps the captured handshake followed by
 * {@code 05 07}. Both modes use blocking exact framing reads: heartbeat-timeout checks
 * happen on the caller's periodic {@link #checkHealth()} path, so a timeout never splits
 * a partially received TCP frame. Unknown frame types are ignored and only a valid
 * heartbeat, handshake echo or first success acknowledgement refreshes liveness.
 */
final class NiuConnection implements AutoCloseable {
    private static final int CONNECT_TIMEOUT_MS = 4_000;
    private static final long HANDSHAKE_GAP_MS = 350;
    private static final long STOP_WAIT_MS = 250;
    static final long ACK_TIMEOUT_MS = 10_000;

    private final Socket socket = new Socket();
    private final P2pController.Route route;
    private final int format;
    private final boolean strict;
    private final boolean checksum;
    private final int spsLevel;
    private final boolean separateParameterSets;
    private final boolean sendParameterSetsOnChange;
    private final boolean keyframeMergeEnabled;
    // Owned by the video writer for this socket only. A reconnect must send fresh SPS/PPS.
    private byte[] lastConfiguration;
    /** 恢复触发同步帧时允许下一份相同参数集再发送一次；仅对启用去重的车型生效。 */
    private final java.util.concurrent.atomic.AtomicBoolean resendParameterSetsOnNextIdr =
        new java.util.concurrent.atomic.AtomicBoolean();
    private final boolean fragmentedWrite;
    /** Test-only override so loopback tests can force packet-by-packet writes. */
    private volatile Boolean fragmentedWriteForTest;
    /** Test-only wrapper around the connected socket stream (synchronization or failure injection). */
    private volatile OutputStreamWrapper outputStreamWrapperForTest;
    private final int fragmentDelayMs;
    private final boolean replyLogging;
    private final boolean idleHeartbeatEnabled;
    private final long heartbeatTimeoutMillis;
    private final int port;
    private final long ackTimeoutMillis;
    private final Object writeLock = new Object();
    private final java.util.concurrent.atomic.AtomicBoolean closing = new java.util.concurrent.atomic.AtomicBoolean();
    private final CountDownLatch ack = new CountDownLatch(1);
    private volatile OutputStream out;
    private volatile boolean closed;
    private volatile boolean cancelled;
    private volatile boolean startSent;
    /** True only after the complete START control frame has been written; gates STOP. */
    private volatile boolean startCompleted;
    private volatile boolean awaitingAck;
    private volatile boolean ackReceived;
    private volatile boolean startRejected;
    private volatile IOException failure;
    /** A write to the socket threw; the stream may hold a partial frame, so STOP must not be inserted. */
    private volatile boolean writeFailed;
    private volatile boolean stopAttempted;
    private volatile boolean stopCompleted;
    private volatile boolean stopTimedOut;
    private volatile int replies;
    private volatile int validReplies;
    private volatile long lastValidActivityNanos;
    private volatile long lastSuccessfulWriteNanos;
    private volatile long lastValidReplyNanos;
    private volatile long lastValidReplyLatencyMillis = -1;
    private volatile long lastHeartbeatSentNanos;
    private volatile long lastStartSentNanos;
    private volatile long ackDeadlineNanos;
    private volatile Consumer<String> replyLogger;
    private volatile LinkObserver linkObserver;
    private Thread reader;

    NiuConnection(P2pController.Route route, boolean nx2025) {
        this(route, nx2025, null);
    }

    NiuConnection(P2pController.Route route, boolean nx2025, NiuStreamOptions options) {
        this(route, nx2025 ? NiuProtocol.FORMAT_TIMESTAMP_OFFSET : NiuProtocol.FORMAT_COUNTDOWN, options);
    }

    NiuConnection(P2pController.Route route, int format, NiuStreamOptions options) {
        this(route, format, options, NiuProtocol.PORT, ACK_TIMEOUT_MS, -1);
    }

    /** Package-private test seam: allows an ephemeral port and a short ACK deadline. */
    NiuConnection(P2pController.Route route, int format, NiuStreamOptions options,
                  int port, long ackTimeoutMillis) {
        this(route, format, options, port, ackTimeoutMillis, -1);
    }

    /** Package-private test seam: override heartbeat-timeout detection in milliseconds. */
    NiuConnection(P2pController.Route route, int format, NiuStreamOptions options,
                  int port, long ackTimeoutMillis, long heartbeatTimeoutOverrideMillis) {
        NiuStreamOptions settings = options != null ? options : NiuStreamOptions.defaults();
        this.route = route;
        this.format = format;
        this.strict = settings.strictNavigation();
        this.checksum = format == NiuProtocol.FORMAT_COUNTDOWN && settings.checksum();
        this.spsLevel = settings.spsLevel();
        this.separateParameterSets = settings.separateParameterSets();
        this.sendParameterSetsOnChange = settings.sendParameterSetsOnChange();
        this.keyframeMergeEnabled = settings.keyframeMergeEnabled();
        this.fragmentedWrite = settings.fragmentedWrite();
        this.fragmentDelayMs = settings.fragmentDelayMs();
        this.replyLogging = settings.replyLogging();
        this.idleHeartbeatEnabled = NiuIdleHeartbeatPolicy.idleModeActive(
            settings.heartbeatEnabled(), settings.idleHeartbeatEnabled());
        this.heartbeatTimeoutMillis = heartbeatTimeoutOverrideMillis > 0
            ? heartbeatTimeoutOverrideMillis : settings.heartbeatTimeoutMillis();
        this.port = port;
        this.ackTimeoutMillis = Math.max(1, ackTimeoutMillis);
    }

    void setReplyLogger(Consumer<String> logger) {
        replyLogger = logger;
    }

    void setLinkObserver(LinkObserver observer) {
        linkObserver = observer;
    }

    /** Test-only seam: force fragmented packet writes independently of option defaults. */
    void setFragmentedWriteForTest(boolean fragmented) {
        fragmentedWriteForTest = fragmented;
    }

    /** Test-only seam: wrap the connected socket output stream for synchronization or failure injection. */
    void setOutputStreamWrapperForTest(OutputStreamWrapper wrapper) {
        outputStreamWrapperForTest = wrapper;
    }

    interface OutputStreamWrapper {
        OutputStream wrap(OutputStream raw) throws IOException;
    }

    /** Structured, non-payload observations for the active session UI. */
    interface LinkObserver {
        default void tcpConnected() {}
        default void validReply(long latencyMillis) {}
    }

    /** Test-only visibility that the compatibility option reached this connection. */
    boolean idleHeartbeatConfigured() {
        return idleHeartbeatEnabled;
    }

    /** Test-only visibility that the FX Pro 2025 merge strategy reached this connection. */
    boolean keyframeMergeConfigured() {
        return keyframeMergeEnabled;
    }

    // Delay even the TCP handshake until the encoder has produced a self-contained picture.
    boolean startWithFirstFrame(byte[] frame) throws IOException {
        checkHealth();
        if (!Avc.hasNal(frame, 5) || !Avc.hasNal(frame, 7) || !Avc.hasNal(frame, 8)) return false;
        start();
        send(frame);
        if (replyLogger != null && replyLogging) {
            replyLogger.accept("小牛首帧 IDR · 启动确认=" + ackReceived + " · 策略="
                + (keyframeMergeEnabled ? "关键帧合并开启" : "关键帧合并关闭") + " · SPS/PPS "
                + (lastConfiguration == null ? "随帧/合并" : "独立 " + lastConfiguration.length + " B")
                + " · 写入不等于画面，仪表显示待核实");
        }
        return true;
    }

    boolean navigationRequested() { return startSent; }
    boolean startRejected() { return startRejected; }

    void start() throws IOException {
        try {
            if (route == null) throw new IOException("小牛仪表路由不可用");
            if (route.network() != null) route.network().bindSocket(socket);
            socket.bind(new InetSocketAddress(route.local(), 0));
            socket.connect(new InetSocketAddress(route.remote(), port), CONNECT_TIMEOUT_MS);
            socket.setTcpNoDelay(true);
            socket.setKeepAlive(true);
            // Blocking exact reads: timeout checks must never interrupt a partial frame.
            socket.setSoTimeout(0);
            socket.setSendBufferSize(256 * 1024);
            OutputStream rawOut = socket.getOutputStream();
            OutputStreamWrapper wrapper = outputStreamWrapperForTest;
            out = wrapper == null ? rawOut : wrapper.wrap(rawOut);
            Consumer<String> logger = replyLogger;
            if (logger != null) {
                if (replyLogging) logger.accept("小牛 TCP 已连接，等待导航启动与首帧写入");
                // The session strategy is visible in logs; set>=1 write never proves a picture.
                logger.accept("小牛发送策略：关键帧合并发送="
                    + (keyframeMergeEnabled ? "开启（SPS/PPS+IDR 同一访问单元，不拆分/不去重）" : "关闭（原参数集处理）")
                    + "；写入不等于仪表画面已显示");
            }
            long started = System.nanoTime();
            lastValidActivityNanos = started;
            lastSuccessfulWriteNanos = started;
            lastValidReplyNanos = 0;
            lastValidReplyLatencyMillis = -1;
            validReplies = 0;
            LinkObserver observer = linkObserver;
            if (observer != null) observer.tcpConnected();
            if (strict) {
                drainBeforeStart();
                awaitingAck = true;
                lastStartSentNanos = System.nanoTime();
                ackDeadlineNanos = lastStartSentNanos + ackTimeoutMillis * 1_000_000L;
                writeStart();
                startReader();
                awaitNavigationAck();
            } else {
                write(NiuProtocol.handshake());
                pause(HANDSHAKE_GAP_MS);
                lastStartSentNanos = System.nanoTime();
                ackDeadlineNanos = lastStartSentNanos + ackTimeoutMillis * 1_000_000L;
                writeStart();
                startReader();
            }
        } catch (IOException | RuntimeException error) {
            if (startSent && !closed) stopAndClose();
            else closeSocket();
            throw error;
        }
    }

    void heartbeat() throws IOException {
        checkHealth();
        write(NiuProtocol.heartbeat());
        lastHeartbeatSentNanos = System.nanoTime();
    }

    /** Compatibility idle heartbeat: only an explicit switch and >3s write idle trigger it. */
    boolean heartbeatIfIdleDue() throws IOException {
        if (!idleHeartbeatEnabled || !startCompleted || awaitingAck || closed || cancelled) return false;
        if (!NiuIdleHeartbeatPolicy.writeIdleDue(true, lastSuccessfulWriteNanos, System.nanoTime())) return false;
        heartbeat();
        return true;
    }

    /** 下一次带 IDR 的帧允许重发相同的独立参数集一次，随后恢复去重。 */
    void resendParameterSetsOnNextIdr() {
        resendParameterSetsOnNextIdr.set(true);
    }

    void send(byte[] accessUnit) throws IOException {
        checkHealth();
        byte[] configuration = null;
        byte[] framed = NiuProtocol.patchSpsLevel(accessUnit, spsLevel);
        boolean idrFrame = Avc.hasNal(framed, 5);
        boolean mergedIdr = keyframeMergeEnabled && idrFrame;
        if (mergedIdr && (!Avc.hasNal(framed, 7) || !Avc.hasNal(framed, 8))) {
            // Merged IDR must be self-contained; never write picture data without SPS/PPS.
            throw new IOException("关键帧合并发送缺少 SPS/PPS");
        }
        List<byte[]> packets;
        if (format == NiuProtocol.FORMAT_TIMESTAMP_COUNTDOWN) {
            long timestamp = System.currentTimeMillis() / 1000L;
            if (separateParameterSets && !mergedIdr) {
                packets = new java.util.ArrayList<>();
                List<byte[]> units = NiuProtocol.separateParameterSets(framed);
                if (units.size() == 2) configuration = units.get(0);
                boolean idr = configuration != null && Avc.hasNal(framed, 5);
                for (byte[] unit : units) {
                    if (unit == configuration && sendParameterSetsOnChange) {
                        boolean skip;
                        synchronized (writeLock) {
                            skip = java.util.Arrays.equals(configuration, lastConfiguration);
                            if (idr) {
                                if (!skip) {
                                    // 配置已变化并会随帧发出，本次一次性重发机会清除。
                                    resendParameterSetsOnNextIdr.set(false);
                                } else if (resendParameterSetsOnNextIdr.getAndSet(false)) {
                                    skip = false;
                                }
                            }
                        }
                        if (skip) continue;
                    }
                    packets.addAll(NiuProtocol.timestampCountdownPackets(unit, timestamp));
                }
            } else {
                packets = NiuProtocol.timestampCountdownPackets(framed, timestamp);
            }
        } else if (format == NiuProtocol.FORMAT_TIMESTAMP_OFFSET) {
            packets = NiuProtocol.nx2025Packets(framed, System.currentTimeMillis());
        } else {
            packets = NiuProtocol.videoPackets(framed, checksum);
        }
        if (packets.isEmpty()) throw new IOException("视频分片为空，未写入仪表");
        Boolean fragmentedOverride = fragmentedWriteForTest;
        boolean fragmented = fragmentedOverride != null ? fragmentedOverride : fragmentedWrite;
        synchronized (writeLock) {
            // Once cancellation is visible, no new frame may start. A frame already started
            // below finishes as a whole; only a hard socket close can abort it.
            if (closed || cancelled) throw new IOException("小牛投屏会话已停止");
            if (out == null) throw new IOException("小牛仪表连接尚未建立");
            if (!startCompleted) throw new IOException("小牛投屏尚未启动");
            try {
                NiuPacketWriter.write(out, packets, fragmented, fragmentDelayMs, () -> closed);
            } catch (IOException error) {
                // A failed or interrupted write may have left a partial fragment on the wire.
                // STOP must never be appended to that damaged stream.
                writeFailed = true;
                throw error;
            }
            if (configuration != null) lastConfiguration = configuration;
            lastSuccessfulWriteNanos = System.nanoTime();
        }
    }

    int replies() {
        return replies;
    }

    int validReplies() {
        return validReplies;
    }

    long lastValidReplyLatencyMillis() {
        return lastValidReplyLatencyMillis;
    }

    long lastValidReplyAgeMillis() {
        long at = lastValidReplyNanos;
        return at > 0 ? Math.max(0, (System.nanoTime() - at) / 1_000_000L) : -1;
    }

    private void markValidReply(long now, long referenceNanos) {
        lastValidActivityNanos = now;
        lastValidReplyNanos = now;
        validReplies++;
        lastValidReplyLatencyMillis = referenceNanos > 0
            ? Math.max(0, (now - referenceNanos) / 1_000_000L) : -1;
        LinkObserver observer = linkObserver;
        if (observer != null) observer.validReply(lastValidReplyLatencyMillis);
    }

    /** Test-only state probe; no production caller uses these hooks. */
    boolean ackReceivedForTest() {
        return ackReceived;
    }

    /** Test-only reply injection for the pre-start ACK state machine. */
    void handleReplyForTest(NiuProtocol.Reply reply) {
        handleReply(reply);
    }

    /** Test-only strict ACK injection with an explicit absolute deadline. */
    void handleStrictAckForTest(NiuProtocol.Reply reply, long deadlineNanos) {
        lastStartSentNanos = System.nanoTime();
        startSent = true;
        awaitingAck = true;
        ackDeadlineNanos = deadlineNanos;
        handleReply(reply);
    }

    /**
     * Periodic liveness check used by the sender loop even when no video frames flow.
     * An expired heartbeat timeout closes the socket, which also aborts a blocking read.
     */
    void checkHealth() throws IOException {
        if (failure != null) throw failure;
        if (closed || cancelled) throw new IOException("小牛投屏会话已停止");
        if (heartbeatTimeoutExpired()) {
            // Silence is not EOF. Give the existing, bounded stop writer one
            // opportunity before closing a transport that may still work.
            failure = new IOException("小牛仪表连接中断：小牛仪表心跳超时");
            stopAndClose();
            throw failure;
        }
    }

    private boolean heartbeatTimeoutExpired() {
        if (awaitingAck) return false;
        long now = System.nanoTime();
        if (idleHeartbeatEnabled) {
            // Compatibility read idle uses only valid replies; own writes and invalid frames never refresh it.
            return NiuIdleHeartbeatPolicy.readIdleExpired(true, lastValidActivityNanos, now);
        }
        if (heartbeatTimeoutMillis <= 0) return false;
        long last = lastValidActivityNanos;
        return last > 0 && now - last >= heartbeatTimeoutMillis * 1_000_000L;
    }

    private void awaitNavigationAck() throws IOException {
        while (!cancelled && !closed) {
            if (failure != null) throw failure;
            long remainingNanos = ackDeadlineNanos - System.nanoTime();
            if (remainingNanos <= 0) {
                awaitingAck = false;
                throw new IOException("小牛仪表导航确认超时（" + (ackTimeoutMillis / 1000) + " 秒）");
            }
            try {
                if (ack.await(Math.min(50, Math.max(1, remainingNanos / 1_000_000L)), TimeUnit.MILLISECONDS)) {
                    if (failure != null) throw failure;
                    if (ackReceived) {
                        awaitingAck = false;
                        return;
                    }
                }
            } catch (InterruptedException interrupted) {
                Thread.currentThread().interrupt();
                throw new IOException("小牛投屏启动被中断", interrupted);
            }
        }
        if (failure != null) throw failure;
        throw new IOException("小牛投屏会话已停止");
    }

    private void write(byte[] frame) throws IOException {
        synchronized (writeLock) {
            if (closed || cancelled) throw new IOException("小牛投屏会话已停止");
            if (out == null) throw new IOException("小牛仪表连接尚未建立");
            try {
                out.write(frame);
            } catch (IOException error) {
                writeFailed = true;
                throw error;
            }
            lastSuccessfulWriteNanos = System.nanoTime();
        }
    }

    /**
     * Writes START and only then marks the session eligible for STOP, all under writeLock.
     * A concurrent stop therefore either observes an incomplete START (no STOP) or waits
     * until this complete START is on the wire (STOP allowed once).
     */
    private void writeStart() throws IOException {
        synchronized (writeLock) {
            if (closed || cancelled) throw new IOException("小牛投屏会话已停止");
            if (out == null) throw new IOException("小牛仪表连接尚未建立");
            try {
                out.write(NiuProtocol.start());
            } catch (IOException error) {
                writeFailed = true;
                throw error;
            }
            lastSuccessfulWriteNanos = System.nanoTime();
            startSent = true;
            startCompleted = true;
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

    /**
     * Discards anything the dashboard sent before the start command (for example a stale
     * readiness ACK), so only an acknowledgement caused by this session can complete the
     * strict start. The read poll is short and bounded; a quiet socket exits immediately.
     */
    private void drainBeforeStart() {
        try {
            socket.setSoTimeout(50);
            InputStream in = socket.getInputStream();
            byte[] scratch = new byte[512];
            long deadline = System.nanoTime() + 150_000_000L;
            while (!cancelled && !closed && System.nanoTime() < deadline) {
                try {
                    if (in.read(scratch) < 0) return;
                } catch (SocketTimeoutException quiet) {
                    return;
                }
            }
        } catch (IOException ignored) {
            // A failing drain is handled by the normal connection failure path below.
        } finally {
            try { socket.setSoTimeout(0); } catch (IOException ignored) { }
        }
    }

    private void startReader() {
        reader = new Thread(this::readLoop, "NIU dashboard replies");
        reader.setDaemon(true);
        reader.start();
    }

    private void readLoop() {
        // closeSocket owns both streams. Closing the reader on cancellation
        // would race the final stop write on the same socket.
        try {
            InputStream in = socket.getInputStream();
            while (!closed && !cancelled) {
                NiuProtocol.Reply reply = strict
                    ? NiuProtocol.readFrame(in)
                    : NiuProtocol.parseReply(NiuProtocol.readReply(in));
                replies++;
                handleReply(reply);
            }
        } catch (IOException error) {
            if (!closed && !cancelled) {
                Consumer<String> logger = replyLogger;
                if (replyLogging && logger != null) {
                    logger.accept("小牛回包解析失败：" + message(error));
                }
                fail(error);
            }
        }
    }

    private void handleReply(NiuProtocol.Reply reply) {
        if (closed || cancelled) return;
        long now = System.nanoTime();
        if (reply.isAck()) {
            if (!startSent) {
                logReply(reply, "确认早于启动，已忽略", 0);
                return;
            }
            if (ackReceived) {
                logReply(reply, "重复确认，已忽略", lastStartSentNanos);
                return;
            }
            // Compatibility mode tolerates silence, but a valid refusal is still terminal.
            if ((strict && !awaitingAck) || now - ackDeadlineNanos >= 0) {
                logReply(reply, awaitingAck ? "确认已过截止时间，已忽略" : "确认不在等待窗口，已忽略", lastStartSentNanos);
                return;
            }
            if (reply.payload.length != 1) {
                logReply(reply, "确认载荷无效", lastStartSentNanos);
                if (awaitingAck) rejectStrict("小牛仪表导航确认载荷无效");
                return;
            }
            if (!reply.tailValid) {
                logReply(reply, "确认尾部异常", lastStartSentNanos);
                if (awaitingAck) rejectStrict("小牛仪表导航确认尾部异常");
                return;
            }
            if (!reply.checksumValid) {
                logReply(reply, "确认 CRC 异常", lastStartSentNanos);
                if (awaitingAck) rejectStrict("小牛仪表导航确认 CRC 校验失败");
                return;
            }
            int status = reply.payload[0] & 0xff;
            if (status != 0) {
                logReply(reply, "确认拒绝，状态 " + status, lastStartSentNanos);
                startRejected = true;
                failure = new IOException(NiuOccupancyMessages.refusalMessage(status));
                ack.countDown();
                stopAndClose();
                return;
            }
            lastValidActivityNanos = now;
            ackReceived = true;
            markValidReply(now, lastStartSentNanos);
            if (awaitingAck) {
                awaitingAck = false;
                ack.countDown();
            }
            logReply(reply, "确认 状态 " + status, lastStartSentNanos);
            return;
        }
        if (reply.isHeartbeat()) {
            if (reply.totalLength == 14 && reply.tailValid &&
                (reply.checksumValid || reply.isVendorHeartbeatException())) {
                lastValidActivityNanos = now;
                markValidReply(now, lastHeartbeatSentNanos);
                logReply(reply, "心跳" + (reply.checksumValid ? "" : "（厂商校验例外）"), lastHeartbeatSentNanos);
            } else {
                logReply(reply, "心跳 CRC/尾部/长度异常，已忽略", lastHeartbeatSentNanos);
            }
            return;
        }
        if (reply.isHandshakeEcho()) {
            if (reply.tailValid && reply.checksumValid) {
                lastValidActivityNanos = now;
                markValidReply(now, lastStartSentNanos);
                logReply(reply, "握手回显", lastStartSentNanos);
            } else {
                logReply(reply, "握手回显 CRC/尾部异常，已忽略", lastStartSentNanos);
            }
            return;
        }
        // Unknown payloads are intentionally ignored by the lenient and strict readers.
        if (replyLogging) logReply(reply, "未知载荷，已忽略", 0);
    }

    private void rejectStrict(String message) {
        if (strict) {
            fail(new IOException(message));
        }
    }

    private void logReply(NiuProtocol.Reply reply, String status, long referenceNanos) {
        Consumer<String> logger = replyLogger;
        if (!replyLogging || logger == null) return;
        String checksum = reply.checksumValid ? "CRC正常"
            : reply.isVendorHeartbeatException() ? "CRC例外" : "CRC异常";
        String tail = reply.tailValid ? "" : "尾部异常 · ";
        String latency = referenceNanos > 0
            ? " · " + Math.max(0, (System.nanoTime() - referenceNanos) / 1_000_000L) + " ms"
            : "";
        logger.accept(String.format(Locale.US, "小牛回包 %02X/%02X seq=%d · %d B · %s · %s%s%s",
            reply.type, reply.subtype, reply.sequence, reply.totalLength, checksum, tail, status, latency));
    }

    private void fail(IOException error) {
        if (failure == null) failure = new IOException("小牛仪表连接中断：" + message(error), error);
        ack.countDown();
        // A protocol/parser error can leave the write side usable. Never reconnect
        // just to issue STOP, and never send it on a different session.
        if (startSent && !(error instanceof java.io.EOFException) && !(error instanceof java.net.SocketException))
            stopAndClose();
        else closeSocket();
    }

    private static String message(IOException error) {
        String text = error.getMessage();
        return text == null || text.isEmpty() ? error.getClass().getSimpleName() : text;
    }

    /** Immediate stop path: never blocks the caller while a STOP frame is attempted. */
    void cancel() {
        // Publish cancellation first so no new video frame can start, then let a helper
        // wait (bounded) for the frame already inside writeLock to finish.
        cancelled = true;
        ack.countDown();
        if (closed || closing.get()) return;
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
        cancelled = true;
        ack.countDown();
        if (!closing.compareAndSet(false, true)) return;
        Thread end = new Thread(this::writeStop, "NIU dashboard stop");
        end.setDaemon(true);
        end.start();
        boolean finished = false;
        try {
            end.join(STOP_WAIT_MS);
            finished = !end.isAlive();
        } catch (InterruptedException interrupted) {
            Thread.currentThread().interrupt();
        }
        if (!finished) {
            stopTimedOut = true;
            if (!stopCompleted && startCompleted) {
                logStop("小牛 TCP 停止请求等待旧写入超时，已强制关闭仪表连接，未插入结束请求，未确认仪表恢复");
            }
        }
        closeSocket();
    }

    private void writeStop() {
        try {
            writeStopLocked();
        } finally {
            stopCompleted = true;
        }
    }

    /**
     * Runs while holding writeLock, so an already-started video frame either finishes
     * ahead of STOP or the socket is force-closed by stopAndClose. STOP is attempted at
     * most once and is never appended after a failed/partial write or an unfinished START.
     */
    private void writeStopLocked() {
        synchronized (writeLock) {
            if (!startCompleted || stopAttempted) return;
            if (stopTimedOut || closed) return;
            if (writeFailed) {
                logStop("小牛 TCP 视频写入已失败，未发送结束请求，仪表恢复状态未知");
                return;
            }
            if (out == null || !socket.isConnected() || socket.isClosed() || socket.isOutputShutdown()) return;
            stopAttempted = true;
            try {
                out.write(NiuProtocol.stop());
                out.flush();
                logStop("小牛 TCP 停止请求已写入，仪表恢复待核实");
            } catch (IOException error) {
                writeFailed = true;
                logStop("小牛 TCP 停止请求写入失败，仪表恢复状态未知");
            }
        }
    }

    private void logStop(String line) {
        if (!replyLogging) return;
        Consumer<String> logger = replyLogger;
        if (logger != null) logger.accept(line);
    }

    private void closeSocket() {
        closed = true;
        awaitingAck = false;
        ack.countDown();
        try { socket.close(); } catch (IOException ignored) { }
        Thread active = reader;
        if (active != null && active != Thread.currentThread()) {
            try { active.join(250); } catch (InterruptedException interrupted) {
                Thread.currentThread().interrupt();
            }
        }
    }
}
