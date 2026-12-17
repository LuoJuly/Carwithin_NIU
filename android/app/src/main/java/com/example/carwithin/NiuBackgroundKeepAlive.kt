package com.example.carwithin

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Looper

internal const val NIU_BACKGROUND_KEEPALIVE_PREFS = "niu_background_keepalive"
internal const val NIU_BACKGROUND_KEEPALIVE_KEY = "enabled"

internal object NiuBackgroundKeepAlivePrefs {
    fun enabled(context: Context): Boolean =
        context.getSharedPreferences(NIU_BACKGROUND_KEEPALIVE_PREFS, Context.MODE_PRIVATE)
            .getBoolean(NIU_BACKGROUND_KEEPALIVE_KEY, false)

    fun setEnabled(context: Context, enabled: Boolean) {
        context.getSharedPreferences(NIU_BACKGROUND_KEEPALIVE_PREFS, Context.MODE_PRIVATE)
            .edit().putBoolean(NIU_BACKGROUND_KEEPALIVE_KEY, enabled).apply()
    }
}

/** Default false; only active for an appropriate NIU projection session with granted permission. */
internal fun niuBackgroundKeepAliveAllowed(
    enabled: Boolean,
    hasPermission: Boolean,
    sessionActive: Boolean,
    modelUsesNiu: Boolean,
): Boolean = enabled && hasPermission && sessionActive && modelUsesNiu

/**
 * Low-power location listener used only as a user-requested keepalive while the existing
 * ProjectionService foreground notification is visible. Coordinates are read and discarded
 * immediately; nothing is persisted or uploaded. It never touches NiuRideTracker or the
 * independent map/dashboard navigation state, and stops on stop/disable/permission loss.
 */
internal class NiuBackgroundKeepAlive(
    context: Context,
    private val onPermissionLost: () -> Unit = {},
) {
    private val app = context.applicationContext
    private var manager: LocationManager? = null
    private var listener: LocationListener? = null

    val running: Boolean get() = listener != null

    fun start(): Boolean {
        if (listener != null) return true
        if (!NiuRideTracker.hasPermission(app)) return false
        val lm = app.getSystemService(LocationManager::class.java) ?: return false
        val next = object : LocationListener {
            override fun onLocationChanged(location: Location) {
                // Intentionally discarded: keepalive only, no coordinate storage or upload.
                if (!NiuRideTracker.hasPermission(app)) {
                    stop()
                    onPermissionLost()
                }
            }
            @Deprecated("Legacy callback")
            override fun onStatusChanged(provider: String?, status: Int, extras: android.os.Bundle?) {}
            override fun onProviderEnabled(provider: String) {}
            override fun onProviderDisabled(provider: String) {}
        }
        val providers = listOf(
            LocationManager.NETWORK_PROVIDER,
            LocationManager.GPS_PROVIDER,
            LocationManager.PASSIVE_PROVIDER,
        )
        for (provider in providers) {
            try {
                if (!lm.isProviderEnabled(provider)) continue
                lm.requestLocationUpdates(provider, 30_000L, 1_000f, next, Looper.getMainLooper())
                manager = lm
                listener = next
                return true
            } catch (_: SecurityException) {
                stop()
                return false
            } catch (_: Exception) {
                // Try the next available provider; if none works, keep only the foreground notification.
            }
        }
        return false
    }

    fun stop() {
        val current = listener
        listener = null
        val lm = manager
        manager = null
        if (current != null && lm != null) {
            runCatching { lm.removeUpdates(current) }
        }
    }
}
