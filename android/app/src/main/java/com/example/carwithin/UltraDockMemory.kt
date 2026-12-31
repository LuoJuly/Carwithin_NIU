package com.example.carwithin

import kotlin.math.abs

// Neither a model nor a shared Wi-Fi name identifies a physical dashboard. Use
// the same complete device digest as BLE pairing, scoped to the actual source.
internal fun ultraDockKey(
    host: LocalCarLifeHost?, model: InstrumentModel, preset: String?, deviceDigest: String?,
): String? {
    if (host == null || !model.isNiuProjection || !niuConfirmedVehicleDigestValid(deviceDigest)) return null
    return niuBleDeviceDigest("ultra-dock-v1|${host.name}|${model.name}|${preset.orEmpty()}|$deviceDigest")
}

internal val UltraOptions.canMeasureDock: Boolean
    get() = enabled && !independentMap && mapMode == UltraMapMode.AUTO && menuPercent == 0

// The inner edge is measured in decoded pixels, including the detector's
// one-sample guard. Only the dimensionless short-side ratio is persisted.
@ConsistentCopyVisibility
internal data class UltraDockMeasurement private constructor(val edge: UltraMapMode, val fraction: Float) {
    val bottom get() = edge == UltraMapMode.BOTTOM

    fun matches(options: UltraOptions): Boolean = options.canMeasureDock && when (options.barLayout) {
        UltraBarLayout.AUTO -> true
        UltraBarLayout.SIDE -> !bottom
        UltraBarLayout.BOTTOM -> bottom
    }

    fun encode() = "${edge.name}:$fraction"

    fun stabilised(previous: UltraDockMeasurement?, shortSide: Int): UltraDockMeasurement =
        if (previous != null && abs(previous.fraction - fraction) * shortSide <= 2.001f)
            UltraDockMeasurement(edge, previous.fraction)
        else this

    companion object {
        private fun validated(edge: UltraMapMode, fraction: Float) =
            if (edge.manual && fraction in 0.04f..0.28f) UltraDockMeasurement(edge, fraction) else null

        fun measured(edge: UltraMapMode, boundary: Int, shortSide: Int): UltraDockMeasurement? =
            if (shortSide > 0) validated(edge, boundary.toFloat() / shortSide) else null

        fun decode(value: String?): UltraDockMeasurement? {
            if (value == null) return null
            val edge = UltraMapMode.entries.find { it.name == value.substringBefore(':') } ?: return null
            return validated(edge, value.substringAfter(':').toFloatOrNull() ?: return null)
        }
    }
}

// Created once per CarLife run. Renegotiations, retries and preview refreshes
// in this run must not start consuming measurements from the current stream.
internal class UltraDockMemory(val key: String, saved: String?, private val persist: (String?) -> Unit) {
    // Keep one ratio per axis. The most recent axis comes first for Auto.
    private val initial = saved.orEmpty().split('|').mapNotNull { UltraDockMeasurement.decode(it) }
        .distinctBy { it.bottom }
    private var latest = initial
    private var cleared = false
    val hasRecord get() = latest.isNotEmpty()

    fun measurement(options: UltraOptions): UltraDockMeasurement? =
        if (cleared) null else initial.firstOrNull { it.matches(options) }

    fun record(
        activeKey: String?, options: UltraOptions, measurement: UltraDockMeasurement, shortSide: Int,
    ): Boolean {
        if (cleared || key != activeKey || !options.canMeasureDock || shortSide < 64) return false
        val previous = latest.firstOrNull { it.bottom == measurement.bottom }
        val sample = measurement.stabilised(previous, shortSide)
        if (latest.firstOrNull() == sample) return false
        latest = listOfNotNull(sample, latest.firstOrNull { it.bottom != sample.bottom })
        persist(latest.joinToString("|") { it.encode() })
        return true
    }

    fun clear() {
        // Queued observations from the current decoder cannot undo a reset.
        cleared = true
        latest = emptyList()
        persist(null)
    }
}
