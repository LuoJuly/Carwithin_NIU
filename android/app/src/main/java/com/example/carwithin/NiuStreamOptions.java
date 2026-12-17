package com.example.carwithin;

/**
 * Optional NIU Wi-Fi tuning shared by the settings UI and the encoder/transport core.
 *
 * <p>The UI constructs this record positionally and passes it as the final
 * {@code InstrumentOutput} constructor argument. Every field is independent: the
 * checksum, fragment pacing, refresh policy, declared SPS level, strict navigation
 * confirmation, heartbeats, reply logging and dynamic cadence never imply one another.
 *
 * <p>The seven-argument constructor is retained for older callers and keeps the legacy
 * behavior: CRC16, single write, no injected refresh, 1 s GOP, auto SPS, lenient start,
 * a 2 s heartbeat and no reply logging.
 */
public record NiuStreamOptions(
    boolean checksum,
    boolean fragmentedWrite,
    int fragmentDelayMs,
    int autoRefreshMs,
    boolean refreshAfterMotion,
    int keyframeSeconds,
    int spsLevel,
    boolean strictNavigation,
    boolean heartbeatEnabled,
    int heartbeatIntervalSeconds,
    int heartbeatTimeoutSeconds,
    boolean replyLogging,
    boolean dynamicFps,
    int sourceFps,
    boolean separateParameterSets,
    boolean sendParameterSetsOnChange,
    boolean idleHeartbeatEnabled,
    boolean keyframeMergeEnabled,
    /** NX direct compatible launch: 05/09 then 05/07 without waiting 06/07, 2s/10s idle policy. */
    boolean nxCompatibleStartup
) {
    /** H.264 levels offered by the settings UI; 0 keeps the encoder's original SPS. */
    public static final int SPS_AUTO = 0;

    public NiuStreamOptions {
        fragmentDelayMs = Math.max(0, Math.min(100, fragmentDelayMs));
        autoRefreshMs = Math.max(0, autoRefreshMs);
        keyframeSeconds = Math.max(1, Math.min(2, keyframeSeconds));
        if (spsLevel != 22 && spsLevel != 30 && spsLevel != 31 && spsLevel != 32
            && spsLevel != 40 && spsLevel != 42) spsLevel = SPS_AUTO;
        if (heartbeatIntervalSeconds != 1 && heartbeatIntervalSeconds != 2
            && heartbeatIntervalSeconds != 3 && heartbeatIntervalSeconds != 5) {
            heartbeatIntervalSeconds = 2;
        }
        if (heartbeatTimeoutSeconds != 10 && heartbeatTimeoutSeconds != 15
            && heartbeatTimeoutSeconds != 30) {
            heartbeatTimeoutSeconds = 0;
        }
        sourceFps = sourceFps > 0 ? Math.min(60, sourceFps) : 0;
    }

    /** Previous 18-argument canonical constructor retained; NX compatible launch defaults off. */
    public NiuStreamOptions(boolean checksum, boolean fragmentedWrite, int fragmentDelayMs,
                            int autoRefreshMs, boolean refreshAfterMotion, int keyframeSeconds,
                            int spsLevel, boolean strictNavigation, boolean heartbeatEnabled,
                            int heartbeatIntervalSeconds, int heartbeatTimeoutSeconds,
                            boolean replyLogging, boolean dynamicFps, int sourceFps,
                            boolean separateParameterSets, boolean sendParameterSetsOnChange,
                            boolean idleHeartbeatEnabled, boolean keyframeMergeEnabled) {
        this(checksum, fragmentedWrite, fragmentDelayMs, autoRefreshMs, refreshAfterMotion,
            keyframeSeconds, spsLevel, strictNavigation, heartbeatEnabled, heartbeatIntervalSeconds,
            heartbeatTimeoutSeconds, replyLogging, dynamicFps, sourceFps, separateParameterSets,
            sendParameterSetsOnChange, idleHeartbeatEnabled, keyframeMergeEnabled, false);
    }

    /** Previous 17-argument canonical constructor retained; experimental keyframe merge defaults off. */
    public NiuStreamOptions(boolean checksum, boolean fragmentedWrite, int fragmentDelayMs,
                            int autoRefreshMs, boolean refreshAfterMotion, int keyframeSeconds,
                            int spsLevel, boolean strictNavigation, boolean heartbeatEnabled,
                            int heartbeatIntervalSeconds, int heartbeatTimeoutSeconds,
                            boolean replyLogging, boolean dynamicFps, int sourceFps,
                            boolean separateParameterSets, boolean sendParameterSetsOnChange,
                            boolean idleHeartbeatEnabled) {
        this(checksum, fragmentedWrite, fragmentDelayMs, autoRefreshMs, refreshAfterMotion,
            keyframeSeconds, spsLevel, strictNavigation, heartbeatEnabled, heartbeatIntervalSeconds,
            heartbeatTimeoutSeconds, replyLogging, dynamicFps, sourceFps, separateParameterSets,
            sendParameterSetsOnChange, idleHeartbeatEnabled, false);
    }

    /** Old canonical constructor retained for existing callers; idle compatibility defaults off. */
    public NiuStreamOptions(boolean checksum, boolean fragmentedWrite, int fragmentDelayMs,
                            int autoRefreshMs, boolean refreshAfterMotion, int keyframeSeconds,
                            int spsLevel, boolean strictNavigation, boolean heartbeatEnabled,
                            int heartbeatIntervalSeconds, int heartbeatTimeoutSeconds,
                            boolean replyLogging, boolean dynamicFps, int sourceFps,
                            boolean separateParameterSets, boolean sendParameterSetsOnChange) {
        this(checksum, fragmentedWrite, fragmentDelayMs, autoRefreshMs, refreshAfterMotion,
            keyframeSeconds, spsLevel, strictNavigation, heartbeatEnabled, heartbeatIntervalSeconds,
            heartbeatTimeoutSeconds, replyLogging, dynamicFps, sourceFps, separateParameterSets,
            sendParameterSetsOnChange, false);
    }

    public NiuStreamOptions(boolean checksum, boolean fragmentedWrite, int fragmentDelayMs,
                            int autoRefreshMs, boolean refreshAfterMotion, int keyframeSeconds,
                            int spsLevel, boolean strictNavigation, boolean heartbeatEnabled,
                            int heartbeatIntervalSeconds, int heartbeatTimeoutSeconds,
                            boolean replyLogging, boolean dynamicFps, int sourceFps) {
        this(checksum, fragmentedWrite, fragmentDelayMs, autoRefreshMs, refreshAfterMotion,
            keyframeSeconds, spsLevel, strictNavigation, heartbeatEnabled, heartbeatIntervalSeconds,
            heartbeatTimeoutSeconds, replyLogging, dynamicFps, sourceFps, false);
    }

    public NiuStreamOptions(boolean checksum, boolean fragmentedWrite, int fragmentDelayMs,
                            int autoRefreshMs, boolean refreshAfterMotion, int keyframeSeconds,
                            int spsLevel, boolean strictNavigation, boolean heartbeatEnabled,
                            int heartbeatIntervalSeconds, int heartbeatTimeoutSeconds,
                            boolean replyLogging, boolean dynamicFps, int sourceFps,
                            boolean separateParameterSets) {
        this(checksum, fragmentedWrite, fragmentDelayMs, autoRefreshMs, refreshAfterMotion,
            keyframeSeconds, spsLevel, strictNavigation, heartbeatEnabled, heartbeatIntervalSeconds,
            heartbeatTimeoutSeconds, replyLogging, dynamicFps, sourceFps, separateParameterSets, false);
    }

    /** Retained positional contract for older callers and tests. */
    public NiuStreamOptions(boolean checksum, boolean fragmentedWrite, int fragmentDelayMs,
                            int autoRefreshMs, boolean refreshAfterMotion, int keyframeSeconds,
                            int spsLevel) {
        this(checksum, fragmentedWrite, fragmentDelayMs, autoRefreshMs, refreshAfterMotion,
            keyframeSeconds, spsLevel, false, true, 2, 0, false, false, 0);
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

    public long heartbeatIntervalMillis() {
        return heartbeatIntervalSeconds * 1000L;
    }

    /** Zero disables configured heartbeat-timeout detection (idle compatibility has its own 10 s rule). */
    public long heartbeatTimeoutMillis() {
        return heartbeatTimeoutSeconds * 1000L;
    }

    public static final long IDLE_HEARTBEAT_WRITE_MS = 3_000L;
    public static final long IDLE_HEARTBEAT_READ_MS = 10_000L;
    public static final long NX_COMPATIBLE_WRITE_IDLE_MS = 2_000L;
    public static final long NX_COMPATIBLE_READ_IDLE_MS = 10_000L;
}
