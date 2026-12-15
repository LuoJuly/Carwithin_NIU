package com.example.carwithin

/** Supplied by the owner of this authorized connection. No keys cross this boundary. */
internal interface NiuBleNavigationModule {
    /** null when the adapter has no switch to report. Readiness and replies still apply. */
    val synchronizingBaudRate: Boolean? get() = null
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
