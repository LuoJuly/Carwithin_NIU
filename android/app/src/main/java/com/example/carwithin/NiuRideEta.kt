package com.example.carwithin

internal const val NIU_ETA_FALLBACK_SPEED_KMH = 25.0
internal const val NIU_ETA_WARMUP_MS = 10_000L
internal const val NIU_ETA_MAX_GAP_MS = 15_000L

/** Distance-based fallback duration; never mutates the raw route duration field. */
internal fun niuDurationSecondsForDistance(
    meters: Double,
    speedKmh: Double = NIU_ETA_FALLBACK_SPEED_KMH,
): Int? {
    if (!meters.isFinite() || meters < 0.0) return null
    if (!speedKmh.isFinite() || speedKmh <= 0.0) return null
    val seconds = meters * 3.6 / speedKmh
    if (!seconds.isFinite()) return null
    return kotlin.math.ceil(seconds).coerceAtMost(Int.MAX_VALUE.toDouble()).toInt()
}

/**
 * Display duration for route cards and HUD. A valid AMap duration is respected and scaled by
 * remaining fraction while navigating. Missing raw duration stays nil on [NiuRoute] and is
 * estimated from total/remaining distance at 25 km/h or, after warm-up, this navigation's
 * time-weighted moving speed.
 */
internal fun niuEffectiveDurationSeconds(
    route: NiuRoute?,
    navigationActive: Boolean = false,
    follow: NiuRouteFollow? = null,
    movingAverageSpeedKmh: Double? = null,
): Int? {
    if (route == null) return null
    // Zero or negative raw values are unusable for a positive-length route and must fall back.
    val raw = route.durationSeconds?.takeIf { it > 0 }
    if (raw != null) {
        if (!navigationActive) return raw
        if (follow == null) return raw
        val fraction = if (follow.totalMeters > 1e-6) {
            (follow.remainingMeters / follow.totalMeters).coerceIn(0.0, 1.0)
        } else 0.0
        return (raw * fraction).toInt().coerceAtLeast(0)
    }
    // Offline GPX routes (vehicleMode == null) never synthesize an online ETA estimate.
    if (route.vehicleMode == null) return null
    val meters = if (navigationActive && follow != null) follow.remainingMeters else route.totalMeters
    val speed = if (navigationActive) {
        movingAverageSpeedKmh?.takeIf { it.isFinite() && it >= NIU_MOVING_SPEED_KMH }
            ?: NIU_ETA_FALLBACK_SPEED_KMH
    } else NIU_ETA_FALLBACK_SPEED_KMH
    return niuDurationSecondsForDistance(meters, speed)
}

internal data class NiuRideEtaSample(
    val elapsedMs: Long,
    val hasRecentFix: Boolean,
    val position: NiuGeoPoint?,
    val accuracyMeters: Float?,
)

/**
 * One navigation's time-weighted moving average speed from distinct, reliable, recent GPS
 * samples. Duplicates, invalid/out-of-order fixes, large gaps and stationary movement are
 * ignored; no average is exposed until roughly 10 seconds of valid movement accumulated.
 */
internal class NiuRideMovingSpeedTracker(
    private val warmupMs: Long = NIU_ETA_WARMUP_MS,
    private val maxGapMs: Long = NIU_ETA_MAX_GAP_MS,
    private val minMovingSpeedKmh: Double = NIU_MOVING_SPEED_KMH,
    private val maxAccuracyMeters: Float = NIU_FIX_MAX_ACCURACY_M,
) {
    private data class Anchor(val elapsedMs: Long, val position: NiuGeoPoint)
    private var anchor: Anchor? = null
    private var weightedSpeedMpsMs = 0.0
    private var validMovingMs = 0L

    @Synchronized
    fun reset() {
        anchor = null
        weightedSpeedMpsMs = 0.0
        validMovingMs = 0L
    }

    @Synchronized
    fun averageSpeedKmh(): Double? {
        if (validMovingMs < warmupMs || validMovingMs <= 0L) return null
        val average = weightedSpeedMpsMs / validMovingMs * 3.6
        return average.takeIf { it.isFinite() && it >= minMovingSpeedKmh }
    }

    @Synchronized
    fun offer(sample: NiuRideEtaSample): Double? {
        if (!sample.hasRecentFix) return averageSpeedKmh()
        val position = sample.position?.takeIf { it.isValid } ?: return averageSpeedKmh()
        val accuracy = sample.accuracyMeters
        if (accuracy == null || !accuracy.isFinite() || accuracy <= 0f || accuracy > maxAccuracyMeters) {
            return averageSpeedKmh()
        }
        val elapsed = sample.elapsedMs
        if (elapsed < 0L) return averageSpeedKmh()
        val previous = anchor
        if (previous != null && elapsed <= previous.elapsedMs) return averageSpeedKmh()
        if (previous == null) {
            anchor = Anchor(elapsed, position)
            return averageSpeedKmh()
        }
        val dtMs = elapsed - previous.elapsedMs
        if (dtMs > maxGapMs) {
            anchor = Anchor(elapsed, position)
            return averageSpeedKmh()
        }
        val distance = niuDistanceMeters(previous.position, position)
        anchor = Anchor(elapsed, position)
        val speedMps = distance * 1000.0 / dtMs.toDouble()
        if (!speedMps.isFinite() || speedMps < 0.0 || speedMps > NIU_MAX_IMPLIED_SPEED_MPS) {
            return averageSpeedKmh()
        }
        if (speedMps * 3.6 < minMovingSpeedKmh) return averageSpeedKmh()
        weightedSpeedMpsMs += speedMps * dtMs.toDouble()
        validMovingMs += dtMs
        return averageSpeedKmh()
    }
}
