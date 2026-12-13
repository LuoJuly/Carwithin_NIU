package com.example.carwithin

import android.Manifest
import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.bluetooth.le.BluetoothLeScanner
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow

internal data class NiuBleUiState(
    val devices: List<NiuBleDevice> = emptyList(),
    val scanning: Boolean = false,
    val status: String = "尚未扫描附近蓝牙设备。",
    val phase: NiuBleConnectionPhase = NiuBleConnectionPhase.IDLE,
    val connectingAddress: String? = null,
    val connectedAddress: String? = null,
    val connectedName: String? = null,
    val services: List<NiuBleService> = emptyList(),
    val protocolMatches: List<NiuBleServiceMatch> = emptyList(),
    val detectedProtocolVersion: Int? = null,
) {
    val connected: Boolean get() = connectedAddress != null
}

/**
 * Foreground-only scanner and GATT service viewer. It never pairs, authenticates, reads,
 * writes, subscribes or talks to the network; it also never persists or logs an address.
 * All Android callbacks are posted to the main looper and checked against the current
 * generation so a cancelled scan/connect cannot overwrite newer state.
 */
@SuppressLint("MissingPermission")
internal class NiuBleController(context: Context) {
    private val context = context.applicationContext
    private val main = Handler(Looper.getMainLooper())
    private val mutableState = MutableStateFlow(NiuBleUiState())
    val state = mutableState.asStateFlow()

    private val generation = NiuBleGeneration()
    private var scanner: BluetoothLeScanner? = null
    private var scanCallback: ScanCallback? = null
    private var gatt: BluetoothGatt? = null
    private var scanDeviceLimit = NiuBleMaxDevices

    private val scanTimeout = Runnable {
        finishScanOnMain(
            if (mutableState.value.devices.isEmpty()) "未发现蓝牙设备，可重试扫描"
            else "扫描结束，请选择自己的蓝牙设备"
        )
    }
    private val connectTimeout = Runnable {
        if (mutableState.value.connectingAddress != null) {
            closeGattOnMain()
            setStatus("蓝牙连接超时，请重试", NiuBleConnectionPhase.ERROR)
        }
    }
    private val discoveryTimeout = Runnable {
        val current = mutableState.value
        if (current.connectedAddress != null && current.services.isEmpty()) {
            closeGattOnMain()
            setStatus("GATT 服务发现超时，请重试", NiuBleConnectionPhase.ERROR)
        }
    }

    fun startScan() = main.post { startScanOnMain() }

    fun connect(address: String) = main.post { connectOnMain(address) }

    fun stopScan() = main.post {
        finishScanOnMain("扫描已停止，请选择自己的蓝牙设备")
    }

    fun disconnect() = main.post {
        finishScanOnMain(null)
        closeGattOnMain()
        setStatus("已断开蓝牙连接", NiuBleConnectionPhase.DISCONNECTED)
    }

    fun onScreenExit() = main.post {
        val active = mutableState.value.scanning || mutableState.value.connected ||
            mutableState.value.connectingAddress != null
        finishScanOnMain(null)
        closeGattOnMain()
        if (active) setStatus("已停止蓝牙扫描并断开连接", NiuBleConnectionPhase.DISCONNECTED)
    }

    fun onBackground() = main.post {
        val active = mutableState.value.scanning || mutableState.value.connected ||
            mutableState.value.connectingAddress != null
        finishScanOnMain(null)
        closeGattOnMain()
        if (active) setStatus("应用进入后台，已停止蓝牙扫描并断开连接", NiuBleConnectionPhase.DISCONNECTED)
    }

    fun release() = main.post {
        finishScanOnMain(null)
        closeGattOnMain()
        main.removeCallbacksAndMessages(null)
    }

    fun permissionDenied(kind: String) = main.post {
        mutableState.value = mutableState.value.copy(
            scanning = false,
            status = "未授予蓝牙${kind}权限，无法继续。",
        )
    }

    fun showMessage(message: String) = main.post { setStatus(message) }

    private fun startScanOnMain() {
        finishScanOnMain(null)
        val settings = NiuBleSettingsStore.load(context)
        scanDeviceLimit = settings.maxDevices
        if (!hasPermissions(context, scanPermissions())) {
            setStatus("请允许蓝牙扫描权限后重试")
            return
        }
        val adapter = try { bluetoothAdapter() } catch (_: SecurityException) { null }
        if (adapter == null) {
            setStatus("此设备不支持蓝牙")
            return
        }
        if (!try { adapter.isEnabled } catch (_: SecurityException) { false }) {
            setStatus("请先在系统设置中开启蓝牙")
            return
        }
        try {
            val bleScanner = adapter.bluetoothLeScanner
            if (bleScanner == null) {
                setStatus("蓝牙扫描不可用，请确认蓝牙已开启")
                return
            }
            val candidate = object : ScanCallback() {
                override fun onScanResult(callbackType: Int, result: ScanResult) =
                    acceptScan(this, result)

                override fun onBatchScanResults(results: MutableList<ScanResult>) {
                    for (result in results) acceptScan(this, result)
                }

                override fun onScanFailed(errorCode: Int) {
                    main.post {
                        if (this !== scanCallback) return@post
                        finishScanOnMain("蓝牙扫描失败（$errorCode），请重试")
                    }
                }
            }
            scanner = bleScanner
            scanCallback = candidate
            mutableState.value = mutableState.value.copy(
                scanning = true,
                status = "正在扫描附近蓝牙设备…",
            )
            bleScanner.startScan(
                null,
                ScanSettings.Builder().setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY).build(),
                candidate,
            )
            main.postDelayed(scanTimeout, settings.scanSeconds * 1000L)
        } catch (_: SecurityException) {
            finishScanOnMain("未授予蓝牙扫描权限，无法扫描")
        } catch (_: IllegalStateException) {
            finishScanOnMain("蓝牙当前不可用，请关闭后重新开启")
        } catch (_: RuntimeException) {
            finishScanOnMain("蓝牙扫描失败，请重试")
        }
    }

    private fun acceptScan(callback: ScanCallback, result: ScanResult) {
        main.post {
            if (callback !== scanCallback) return@post
            val address = runCatching { result.device.address }.getOrNull()
            if (address.isNullOrBlank()) return@post
            val name = result.scanRecord?.deviceName
                ?: runCatching { result.device.name }.getOrNull()
            val current = mutableState.value
            val devices = niuBleMergeDevice(
                current.devices,
                NiuBleDevice(address = address, name = name, rssi = result.rssi),
                max = scanDeviceLimit,
            )
            if (devices !== current.devices) mutableState.value = current.copy(devices = devices)
        }
    }

    private fun connectOnMain(address: String) {
        finishScanOnMain("已停止扫描，正在连接…")
        val settings = NiuBleSettingsStore.load(context)
        if (!hasPermissions(context, connectPermissions())) {
            setStatus("请允许蓝牙连接权限后重试", NiuBleConnectionPhase.ERROR)
            return
        }
        val adapter = try { bluetoothAdapter() } catch (_: SecurityException) { null }
        if (adapter == null) {
            setStatus("此设备不支持蓝牙", NiuBleConnectionPhase.ERROR)
            return
        }
        if (!try { adapter.isEnabled } catch (_: SecurityException) { false }) {
            setStatus("请先在系统设置中开启蓝牙", NiuBleConnectionPhase.ERROR)
            return
        }
        closeGattOnMain()
        val device = try { adapter.getRemoteDevice(address) } catch (_: RuntimeException) {
            setStatus("无法连接该蓝牙设备，请重新扫描", NiuBleConnectionPhase.ERROR)
            return
        }
        val token = generation.next()
        val displayName = mutableState.value.devices
            .firstOrNull { it.address.equals(address, ignoreCase = true) }?.displayName
            ?: "蓝牙设备"
        mutableState.value = mutableState.value.copy(
            connectingAddress = address,
            connectedAddress = null,
            connectedName = null,
            services = emptyList(),
            protocolMatches = emptyList(),
            detectedProtocolVersion = null,
            phase = NiuBleConnectionPhase.CONNECTING,
            status = "正在连接 $displayName…",
        )
        val callback = object : BluetoothGattCallback() {
            override fun onConnectionStateChange(gatt: BluetoothGatt, status: Int, newState: Int) {
                main.post {
                    if (!generation.isCurrent(token) || gatt !== this@NiuBleController.gatt) return@post
                    if (status != BluetoothGatt.GATT_SUCCESS ||
                        newState == BluetoothProfile.STATE_DISCONNECTED
                    ) {
                        val wasConnected = mutableState.value.connectedAddress != null
                        closeGattOnMain()
                        setStatus(
                            if (wasConnected) "蓝牙连接已断开（$status）" else "蓝牙连接失败（$status）",
                            if (wasConnected) NiuBleConnectionPhase.DISCONNECTED
                            else NiuBleConnectionPhase.ERROR,
                        )
                        return@post
                    }
                    if (newState == BluetoothProfile.STATE_CONNECTED) {
                        main.removeCallbacks(connectTimeout)
                        mutableState.value = mutableState.value.copy(
                            connectingAddress = null,
                            connectedAddress = address,
                            connectedName = displayName,
                            services = emptyList(),
                            protocolMatches = emptyList(),
                            detectedProtocolVersion = null,
                            phase = NiuBleConnectionPhase.CONNECTED,
                            status = "仅 GATT 已连接，正在发现服务…",
                        )
                        val started = try { gatt.discoverServices() } catch (_: SecurityException) { false }
                        if (!started) {
                            closeGattOnMain()
                            setStatus("无法发现 GATT 服务，请重试", NiuBleConnectionPhase.ERROR)
                        } else {
                            main.postDelayed(discoveryTimeout, settings.discoveryTimeoutSeconds * 1000L)
                        }
                    }
                }
            }

            override fun onServicesDiscovered(gatt: BluetoothGatt, status: Int) {
                main.post {
                    if (!generation.isCurrent(token) || gatt !== this@NiuBleController.gatt) return@post
                    main.removeCallbacks(discoveryTimeout)
                    if (status != BluetoothGatt.GATT_SUCCESS) {
                        closeGattOnMain()
                        setStatus("GATT 服务发现失败（$status）", NiuBleConnectionPhase.ERROR)
                        return@post
                    }
                    val allServices = try {
                        gatt.services.orEmpty()
                    } catch (_: SecurityException) {
                        emptyList()
                    }
                    val mapped = try {
                        allServices.map { service ->
                            NiuBleService(
                                uuid = service.uuid.toString(),
                                characteristics = service.characteristics.orEmpty().map { characteristic ->
                                    NiuBleCharacteristic(
                                        uuid = characteristic.uuid.toString(),
                                        properties = characteristic.properties,
                                    )
                                },
                            )
                        }
                    } catch (_: SecurityException) {
                        emptyList()
                    }
                    if (mapped.isEmpty()) {
                        closeGattOnMain()
                        setStatus("未发现 GATT 服务，请重试", NiuBleConnectionPhase.ERROR)
                        return@post
                    }
                    val matches = niuBleDetectServices(mapped)
                    val matchedOrder = matches.map { it.serviceUuid.lowercase() }
                    fun matchPriority(uuid: String): Int =
                        matchedOrder.indexOf(uuid.lowercase()).let {
                            if (it < 0) Int.MAX_VALUE else it
                        }
                    val ordered = mapped.sortedBy { matchPriority(it.uuid) }
                    val truncated = ordered.size > NiuBleMaxServices ||
                        ordered.any { it.characteristics.size > NiuBleMaxCharacteristics }
                    val services = ordered.take(NiuBleMaxServices).map { service ->
                        val required = matches.firstOrNull {
                            it.serviceUuid.equals(service.uuid, ignoreCase = true)
                        }?.requiredCharacteristicUuids.orEmpty().map { it.lowercase() }
                        val characteristics = (if (required.isEmpty()) {
                            service.characteristics
                        } else {
                            val (paired, rest) = service.characteristics.partition {
                                required.contains(it.uuid.lowercase())
                            }
                            paired + rest
                        }).take(NiuBleMaxCharacteristics)
                        service.copy(characteristics = characteristics)
                    }
                    val detectedVersion = niuBleDetectedProtocolVersion(matches)
                    val phase = if (detectedVersion != null) {
                        NiuBleConnectionPhase.SERVICE_DETECTED
                    } else {
                        NiuBleConnectionPhase.CONNECTED
                    }
                    mutableState.value = mutableState.value.copy(
                        services = services,
                        protocolMatches = matches,
                        detectedProtocolVersion = detectedVersion,
                        phase = phase,
                        status = niuBleConnectionPhaseText(phase, detectedVersion) +
                            " 已发现 ${allServices.size} 个 GATT 服务" +
                            (if (truncated) "（列表已截断）" else ""),
                    )
                }
            }
        }
        val link = try {
            device.connectGatt(context, false, callback, BluetoothDevice.TRANSPORT_LE)
        } catch (_: SecurityException) {
            closeGattOnMain()
            setStatus("未授予蓝牙连接权限，无法连接", NiuBleConnectionPhase.ERROR)
            return
        } catch (_: RuntimeException) {
            closeGattOnMain()
            setStatus("蓝牙连接失败，请重新扫描", NiuBleConnectionPhase.ERROR)
            return
        }
        if (link == null) {
            closeGattOnMain()
            setStatus("蓝牙连接失败，请重新扫描", NiuBleConnectionPhase.ERROR)
            return
        }
        gatt = link
        main.postDelayed(connectTimeout, settings.connectTimeoutSeconds * 1000L)
    }

    private fun finishScanOnMain(status: String?) {
        main.removeCallbacks(scanTimeout)
        val callback = scanCallback
        val activeScanner = scanner
        scanCallback = null
        scanner = null
        if (callback != null) runCatching { activeScanner?.stopScan(callback) }
        val current = mutableState.value
        if (status != null || current.scanning) {
            mutableState.value = current.copy(
                scanning = false,
                status = status ?: if (current.devices.isEmpty()) {
                    "未发现蓝牙设备，可重试扫描"
                } else {
                    "扫描已停止，请选择自己的蓝牙设备"
                },
            )
        }
    }

    private fun closeGattOnMain() {
        generation.invalidate()
        main.removeCallbacks(connectTimeout)
        main.removeCallbacks(discoveryTimeout)
        val link = gatt
        gatt = null
        if (link != null) {
            runCatching { link.disconnect() }
            runCatching { link.close() }
        }
        val current = mutableState.value
        if (current.connectingAddress != null || current.connectedAddress != null ||
            current.services.isNotEmpty() || current.protocolMatches.isNotEmpty()
        ) {
            mutableState.value = current.copy(
                connectingAddress = null,
                connectedAddress = null,
                connectedName = null,
                services = emptyList(),
                protocolMatches = emptyList(),
                detectedProtocolVersion = null,
            )
        }
    }

    private fun setStatus(
        message: String,
        phase: NiuBleConnectionPhase = mutableState.value.phase,
    ) {
        mutableState.value = mutableState.value.copy(
            scanning = false,
            phase = phase,
            status = message,
        )
    }

    private fun bluetoothAdapter(): BluetoothAdapter? =
        context.getSystemService(BluetoothManager::class.java)?.adapter

    companion object {
        fun scanPermissions(): Array<String> = when {
            Build.VERSION.SDK_INT >= 31 -> arrayOf(
                Manifest.permission.BLUETOOTH_SCAN,
                Manifest.permission.BLUETOOTH_CONNECT,
            )
            else -> arrayOf(Manifest.permission.ACCESS_FINE_LOCATION)
        }

        fun connectPermissions(): Array<String> = when {
            Build.VERSION.SDK_INT >= 31 -> arrayOf(Manifest.permission.BLUETOOTH_CONNECT)
            else -> emptyArray()
        }

        fun hasPermissions(context: Context, permissions: Array<String>): Boolean =
            permissions.all {
                context.checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED
            }
    }
}
