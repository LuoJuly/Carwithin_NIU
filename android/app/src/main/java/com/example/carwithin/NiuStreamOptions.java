package com.example.carwithin;

/**
 * Optional NIU Wi-Fi tuning shared by the settings UI and the encoder/transport core.
 *
 * <p>The UI constructs this record positionally and passes it as the final
 * {@code InstrumentOutput} constructor argument. Every field is independent: the
 * checksum, fragment pacing, refresh policy and declared SPS level never imply one
 * another.
 */
public record NiuStreamOptions(
    boolean checksum,
    boolean fragmentedWrite,
    int fragmentDelayMs,
    int autoRefreshMs,
    boolean refreshAfterMotion,
    int keyframeSeconds,
    int spsLevel
) {
    /** H.264 levels offered by the settings UI; 0 keeps the encoder's original SPS. */
    public static final int SPS_AUTO = 0;

    public NiuStreamOptions {
        fragmentDelayMs = Math.max(0, Math.min(100, fragmentDelayMs));
        autoRefreshMs = Math.max(0, autoRefreshMs);
        keyframeSeconds = Math.max(1, Math.min(2, keyframeSeconds));
        if (spsLevel != 22 && spsLevel != 30 && spsLevel != 31 && spsLevel != 32
            && spsLevel != 40 && spsLevel != 42) spsLevel = SPS_AUTO;
    }

    /** Existing NIU behavior: CRC16, one batch write, no injected refresh, 1 s GOP, auto SPS. */
    public static NiuStreamOptions defaults() {
        return new NiuStreamOptions(true, false, 0, 0, false, 1, SPS_AUTO);
    }

    public long keyframeMillis() {
        return keyframeSeconds * 1000L;
    }

    /** Static pictures still receive an IDR keepalive at the configured GOP. */
    public long keepAliveMillis() {
        return keyframeMillis();
    }
}
