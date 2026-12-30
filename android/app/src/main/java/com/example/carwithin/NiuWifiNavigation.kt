package com.example.carwithin

import android.content.Context
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

// The BLE link remains owned by the existing authorized Wi-Fi connection.
// No scan, pairing, credential submission or guessing a bus when unavailable.
internal class NiuWifiNavigationLink private constructor(
    val digest: String,
    private val owner: NiuLiveConnectionContext,
    private val controller: NiuBleController,
    private val canBus: Boolean,
    private val current: () -> Boolean,
) {
    companion object {
        fun create(controller: NiuBleController, host: NiuLiveAuthorizationHost,
                   attached: () -> Boolean): NiuWifiNavigationLink? {
            val owner = controller.liveConnectionContext()?.takeIf { it.protocolVersion == 21 } ?: return null
            val credentials = NiuKqiCredentialVault.current() ?: return null
            val bus = credentials.projectionFeatures[NiuKqiCloud.CAN_BUS] ?: return null
            fun valid() = attached() && host.state.authorized && host.state.context?.sameAs(owner) == true &&
                host.state.projection == NiuLiveCapabilityState.BOUND &&
                controller.liveConnectionContext()?.sameAs(owner) == true &&
                credentials === NiuKqiCredentialVault.current() && credentials.matchesPeer(owner.peer)
            if (!valid() || !controller.hotspotIdle(owner)) return null
            return NiuWifiNavigationLink(niuBleDeviceDigest(owner.peer), owner, controller, bus, ::valid)
        }
    }

    suspend fun send(action: NiuPhotoEntryAction, stillSelected: () -> Boolean): Boolean {
        fun valid() = stillSelected() && current()
        if (!valid()) return false
        val accepted = withContext(Dispatchers.IO) {
            try {
                controller.exchangeWifiNavigation(owner, canBus, action, ::valid)
            } catch (_: SecurityException) { false }
            catch (_: InterruptedException) { false }
        }
        return accepted && valid()
    }
}

internal fun NiuBleTransferConfig.wifiExitActions(entered: Boolean, projected: Boolean) =
    if (!projected || (autoNavigationEntry && !entered)) emptyList()
    else buildList {
        if (autoNavigationEnd) add(NiuPhotoEntryAction.END)
        if (autoNavigationExit) add(NiuPhotoEntryAction.STOP)
    }

// All lifecycle updates, including the controller's final dispatch checks, run on main.
internal class NiuWifiNavigation(private val context: Context) {
    private class Run(val session: Any, val link: NiuWifiNavigationLink, val config: NiuBleTransferConfig) {
        var entered = false
        var projected = false
        var stopping = false
    }
    private var run: Run? = null
    val started get() = run != null
    private val scope = CoroutineScope(Dispatchers.Main.immediate)

    private fun valid(item: Run) = run === item &&
        NiuBlePresets.selected(context)?.digest == item.link.digest

    fun connected(session: Any, projected: Boolean, resolve: () -> NiuWifiNavigationLink?) {
        val previous = run
        if (previous != null && previous.session === session) {
            if (projected) previous.projected = true
            return
        }
        run = null
        val link = resolve() ?: return
        if (NiuBlePresets.selected(context)?.digest != link.digest) return
        val name = context.getSharedPreferences("niu_photo", Context.MODE_PRIVATE).getString("model", null)
        val model = NiuPhotoModel.entries.find { it.name == name } ?: NiuPhotoModel.WIND
        val config = NiuBleTransferConfigStore.load(context, link.digest, model, 21)
        val item = Run(session, link, config)
        item.projected = projected
        run = item
        if (config.autoNavigationEntry) scope.launch {
            item.entered = link.send(NiuPhotoEntryAction.START) { valid(item) && !item.stopping }
        }
    }

    fun cancel() { run = null }

    fun manualStop(session: Any?, finish: () -> Unit) {
        val item = run
        if (item == null || item.session !== session || !valid(item)) {
            cancel()
            finish()
            return
        }
        if (item.stopping) return
        item.stopping = true
        scope.launch {
            try {
                for (action in item.config.wifiExitActions(item.entered, item.projected)) {
                    if (!item.link.send(action) { valid(item) }) break
                }
            } finally {
                if (run === item) {
                    cancel()
                    finish()
                }
            }
        }
    }
}
