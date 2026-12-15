package com.example.carwithin

/** Supplied by the owner of this authorized connection. No keys cross this boundary. */
internal interface NiuBleNavigationModule {
    /** null when the adapter has no switch to report. Readiness and replies still apply. */
    val synchronizingBaudRate: Boolean? get() = null
    // Only a session owner with a known vehicle profile may request these operations.
    val hidBacklink: Boolean? get() = null
    val baudPreparation: NiuPhotoPreparation get() = NiuPhotoPreparation.UNKNOWN
    val navigationPreparation: NiuPhotoPreparation get() = NiuPhotoPreparation.UNKNOWN
    fun requestBaudSync() {}
    fun requestNavigationStart() {}
    fun controlStatus(child: Int, decoded: ByteArray): Int? = null
    val checksum: NiuNavigationChecksumCapability
    val taskMtu: Int? get() = null
    val supportsV21: Boolean get() = false
    fun protect(block: ByteArray): ByteArray? = null
    fun unprotect(block: ByteArray): ByteArray? = null
}

internal fun NiuBleMixedWriteProvider.hasNavigationProfile(): Boolean {
    val module = navigationModule ?: return protocolVersion in setOf(10, 20)
    if (!module.checksum.known || module.checksum.target != target ||
        module.taskMtu?.let { it !in 23..517 } == true) return false
    return protocolVersion in setOf(10, 20) || (protocolVersion == 21 && module.supportsV21 && mtu >= 26)
}

internal fun NiuBleNavigationModule.controlFrame(start: NiuBleFileEvent.TransferStart, child: Int): ByteArray? {
    val file = start.fileChecksum ?: return null
    val version = file.protocolVersion
    val value = file.valueFor(version) ?: return null
    if (file.target != checksum.target || file.kind != checksum.kind || (version == 21 && !supportsV21)) return null
    if (child == 1) return if (version == 21) {
        NiuBleImageFrame.start(version, file.target, start.chunkCount, value)
    } else {
        NiuBleImageFrame.legacyStart(version, file.target, start.chunkCount, value.toInt(), protect = ::protect)
    }
    if (child != 2 || niuBleNavigationFileInfo(start.metadata, start.totalBytes) == null) return null
    val dims = niuBleBeU32(start.metadata, 0)
    val w = (dims ushr 16).toInt()
    val h = dims.toInt() and 65535
    return if (version == 21) NiuBleImageFrame.info(version, file.target, w, h, start.totalBytes)
    else NiuBleImageFrame.legacyInfo(version, file.target, w, h, start.totalBytes, protect = ::protect)
}

internal fun NiuBleNavigationModule.accepts(version: Int, target: Int, child: Int, frame: ByteArray): Boolean {
    if (version == 21 && frame.size != 9 && !(frame.size == 10 && frame[7].toInt() == 0)) return false
    val reply = if (version == 21 && supportsV21) NiuBleImageFrame.reply(version, target, frame, child, null)
    else NiuBleImageFrame.legacyControlReply(version, target, child, frame, ::unprotect)
    return reply == NiuBleImageFrame.Reply.Accepted
}


internal enum class NiuPhotoPreparation { UNKNOWN, REQUIRED, PENDING, READY, FAILED }

internal class NiuPhotoStartup {
    private var baudRequested = false
    private var navigationRequested = false

    // Never infer readiness from an unrelated read/write reply. Requests are scoped
    // to one grant, with completion reported by the module on the next check.
    @Synchronized fun blocked(module: NiuBleNavigationModule, request: Boolean): String? {
        if (module.synchronizingBaudRate == true) return "蓝牙速率同步中"
        if (module.hidBacklink != true) {
            if (module.baudPreparation == NiuPhotoPreparation.REQUIRED && request && !baudRequested) {
                baudRequested = true
                module.requestBaudSync()
            }
            when (module.baudPreparation) {
                NiuPhotoPreparation.REQUIRED, NiuPhotoPreparation.PENDING -> return "等待蓝牙速率同步，请稍后重试"
                NiuPhotoPreparation.FAILED -> return "蓝牙速率同步失败，请重新连接"
                else -> Unit
            }
        }
        if (module.synchronizingBaudRate == true) return "蓝牙速率同步中"
        if (module.navigationPreparation == NiuPhotoPreparation.REQUIRED && request && !navigationRequested) {
            navigationRequested = true
            module.requestNavigationStart()
        }
        return when (module.navigationPreparation) {
            NiuPhotoPreparation.REQUIRED, NiuPhotoPreparation.PENDING -> "等待仪表确认导航启动，请稍后重试"
            NiuPhotoPreparation.FAILED -> "仪表导航启动失败，请重新连接"
            else -> null
        }
    }
}

internal fun niuNavigationActivity(frame: ByteArray): String? {
    if (frame.size != 20 || frame[0].toInt() != 1 || frame[2].toInt() != 0 ||
        (0..18).sumOf { frame[it].toInt() }.toByte() != frame[19]) return null
    return when (frame[1].toInt() and 255) {
        0xA1, 0x81 -> "导航通道 · 收到读取响应"
        0xA2, 0x82 -> "导航通道 · 收到写入响应"
        else -> null
    }
}
