package com.example.carwithin;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.OutputStream;
import java.util.List;
import java.util.function.BooleanSupplier;

/**
 * Writes already-framed NIU video packets. Fragmented mode performs one write per
 * packet and only pauses between packets; batch mode concatenates the exact same bytes
 * into a single write. Neither mode changes the wire format.
 */
final class NiuPacketWriter {
    private NiuPacketWriter() {}

    static void write(OutputStream out, List<byte[]> packets, boolean fragmented,
                      int delayMs, BooleanSupplier cancelled) throws IOException {
        if (packets == null || packets.isEmpty()) return;
        if (cancelled.getAsBoolean()) throw stopped();
        if (!fragmented) {
            ByteArrayOutputStream batch = new ByteArrayOutputStream();
            for (byte[] packet : packets) batch.write(packet, 0, packet.length);
            out.write(batch.toByteArray());
            return;
        }
        int delay = Math.max(0, Math.min(100, delayMs));
        for (int index = 0; index < packets.size(); index++) {
            if (cancelled.getAsBoolean()) throw stopped();
            out.write(packets.get(index));
            if (index + 1 < packets.size() && delay > 0) pause(delay, cancelled);
        }
    }

    private static void pause(int delayMs, BooleanSupplier cancelled) throws IOException {
        long deadline = System.nanoTime() + delayMs * 1_000_000L;
        while (true) {
            if (cancelled.getAsBoolean()) throw stopped();
            long remaining = deadline - System.nanoTime();
            if (remaining <= 0) return;
            try {
                Thread.sleep(Math.min(5, Math.max(1, remaining / 1_000_000L)));
            } catch (InterruptedException interrupted) {
                Thread.currentThread().interrupt();
                throw new IOException("小牛投屏分片发送被中断", interrupted);
            }
        }
    }

    private static IOException stopped() {
        return new IOException("小牛投屏会话已停止");
    }
}
