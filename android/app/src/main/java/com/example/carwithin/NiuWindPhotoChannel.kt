package com.example.carwithin

internal enum class NiuWindPace(val label: String, val maxBytes: Int) {
    COMPATIBLE("兼容", 3500), FAST("快速", 2000);

    fun intervalMs(chunks: Int): Long = when {
        this == FAST -> 300
        chunks <= 6 -> 450
        chunks <= 8 -> 550
        else -> 650
    }

    fun applyTo(base: NiuBleSettings) = base.copy(
        imageProfile = NiuBleImageProfile.ADAPTIVE_NAVIGATION,
        imageWidth = 345, imageHeight = 255, protocolVersion = 0,
        payloadLimit = 501, ackGroupSize = NiuBleImageFrame.MAX_CHUNKS_PER_GROUP,
        windPace = this,
    )
}

// Only the authorized session owns the control key. Never log or save it.
internal class NiuWindPhotoChannel(
    override val boundContext: NiuLiveConnectionContext,
    override val mtu: Int,
    private val currentKey: () -> String?,
) : NiuKqiBoundMixedWriteProvider, NiuBleNavigationModule {
    override val connectionId = boundContext.generation
    override val protocolVersion = boundContext.protocolVersion
    override val checksum = NiuNavigationChecksumCapability(v3 = true, v4 = false)
    override val target = requireNotNull(checksum.target)
    override val navigationModule get() = this
    @Volatile private var stopped = false

    private fun key(): String? {
        if (stopped || (protocolVersion != 10 && protocolVersion != 20) ||
            connectionId <= 0 || mtu !in 23..517) return null
        val key = currentKey() ?: return null
        return key.takeIf { runCatching { NiuKqiCrypto.keyBytes(it).size == 16 }.getOrDefault(false) }
    }
    override fun isReady() = key() != null
    private fun transform(block: ByteArray, decrypt: Boolean): ByteArray? {
        if (block.size != 16) return null
        val secret = key() ?: return null
        val hex = NiuKqiCrypto.bytesToHex(block)
        return NiuKqiCrypto.hexToBytes(if (decrypt) NiuKqiCrypto.aesDecryptHex(hex, secret)
            else NiuKqiCrypto.aesEncryptHex(hex, secret))
    }
    override fun protect(block: ByteArray) = transform(block, false)
    override fun unprotect(block: ByteArray) = transform(block, true)
    override fun beginTransfer(start: NiuBleFileEvent.TransferStart) = false // two control replies required
    override fun abortTransfer(reason: String) { stopped = true }
    override fun wake() = Unit // routed by NiuKqiImageHandoff
}

internal fun niuWindPhotoValid(bytes: ByteArray, settings: NiuBleSettings): Boolean {
    val limit = settings.windPace?.maxBytes ?: return false
    return settings.imageWidth == 345 && settings.imageHeight == 255 &&
        bytes.size in 4..limit && bytes[bytes.size - 2] == 0xff.toByte() && bytes.last() == 0xd9.toByte() &&
        niuBleJpegPreflight(niuBleInspectJpeg(bytes), 345, 255, bytes.size, limit).sendable
}
