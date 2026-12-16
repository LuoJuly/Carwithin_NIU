package com.example.carwithin

/** Legacy manual phone tethering only. Keep the variable-length frame out of diagnostics. */
internal class NiuHotspot20 private constructor(
    val frame: ByteArray,
    private val key: String?,
) {
    companion object {
        private fun checked(body: ByteArray) = body + body.sum().toByte()

        fun configure(profile: NiuJoinProfile): NiuHotspot20 {
            require(profile.valid() && profile.password.isNotEmpty())
            fun field(tag: Int, bytes: ByteArray) =
                byteArrayOf(tag.toByte(), 0, 0, bytes.size.toByte()) + bytes
            val body = field(9, byteArrayOf(1)) + field(12, byteArrayOf(1)) +
                field(10, profile.name.toByteArray()) + field(11, profile.password.toByteArray())
            return NiuHotspot20(checked(byteArrayOf(1, 0x33, 0, 0, 0, 0, body.size.toByte()) + body), null)
        }

        fun query(key: String): NiuHotspot20 {
            val cipher = NiuKqiCrypto.aesEncryptHex("100056".padEnd(32, '0'), key)
            return NiuHotspot20(checked(byteArrayOf(1, 0x21, 0) + NiuKqiCrypto.hexToBytes(cipher)), key)
        }
    }

    private var received = byteArrayOf()
    private var terminal = false

    // null means still waiting, empty means rejected. Ignore unrelated publications.
    fun receive(bytes: ByteArray): ByteArray? {
        if (terminal || bytes.size < 2 || bytes[0].toInt() != 1) return null
        val code = bytes[1].toInt() and 255
        if (key == null && code != 0xb3 && code != 0xf0) return null
        if (key != null && code !in setOf(0xa1, 0x81, 0xe1, 0xc1)) return null
        terminal = true
        if (bytes.size !in 20..60 || bytes.size % 20 != 0) return byteArrayOf()
        for (i in bytes.indices step 20) {
            val part = bytes.copyOfRange(i, i + 20)
            if (part[0].toInt() != 1 || !NiuKqiCrypto.checksumOk(NiuKqiCrypto.bytesToHex(part))) return byteArrayOf()
            val kind = part[1].toInt() and 255
            if (key == null) return if (bytes.size == 20 && kind == 0xb3 &&
                part[2].toInt() == 0 && part[3].toInt() == 0) byteArrayOf(1) else byteArrayOf()
            val index = received.size / 16
            if (index > 2 || kind != (if (index == 0) 0xa1 else 0x81) ||
                part[2].toInt() != 2 - index) return byteArrayOf()
            val encrypted = NiuKqiCrypto.bytesToHex(part.copyOfRange(3, 19))
            received += NiuKqiCrypto.hexToBytes(NiuKqiCrypto.aesDecryptHex(encrypted, key))
        }
        if (received.size == 48) return received.copyOf(40).takeIf {
            it[0].toInt() == 0x4e && it[1].toInt() == 0x57
        } ?: byteArrayOf()
        terminal = false
        return null
    }
}

internal class NiuPhoneHotspot20(
    override val vehicleName: String,
    override val generation: Long,
    private val sessionKey: () -> String?,
    private val idle: () -> Boolean,
    private val exchange: (NiuHotspot20, Long) -> ByteArray?,
) : NiuHotspotBusiness {
    override val supportsVehicleNetwork = false
    override fun authorized() = sessionKey() != null
    override fun navigationIdle() = idle()
    private fun current(id: Long) = generation == id && authorized() && navigationIdle()

    override fun startHotConfig(profile: NiuJoinProfile, type: Int, generation: Long, timeoutMs: Long): NiuNetworkReply {
        val rejected = NiuNetworkReply.Rejected
        if (type != 1 || timeoutMs <= 0 || !current(generation) || !profile.valid() || profile.password.isEmpty()) return rejected
        val start = System.nanoTime()
        val prior = readTcpStatus(type, generation, minOf(2000L, timeoutMs)) ?: return rejected
        var idle = false
        var joining = false
        val state = niuDecodeProjectionStatus(prior.data, onIdle = { idle = true }, onJoining = { joining = true })
        val left = timeoutMs - (System.nanoTime() - start) / 1_000_000
        if (left <= 0 || !current(generation)) return rejected
        if (state is NiuProjectionStatusDecode.Decoded && state.snapshot.reportsTcpReady) {
            val ip = state.snapshot.serverAddress.value
            val first = ip ushr 24
            if (first in 1..223 && first != 127 && ip ushr 16 != 0xa9fe) return NiuNetworkReply.Reusing
        }
        if (joining) return NiuNetworkReply.Observing
        if (!idle) return rejected
        val operation = NiuHotspot20.configure(profile)
        return try {
            if (exchange(operation, left)?.singleOrNull() == 1.toByte() && current(generation))
                NiuNetworkReply.Accepted else rejected
        } finally { operation.frame.fill(0) }
    }

    override fun readTcpStatus(type: Int, generation: Long, timeoutMs: Long): NiuAuthorizedProjectionStatusReply? {
        if (type != 1 || timeoutMs <= 0 || !current(generation)) return null
        val query = NiuHotspot20.query(sessionKey() ?: return null)
        val data = exchange(query, timeoutMs) ?: return null
        if (!current(generation) || data.size != 40) return null
        return NiuAuthorizedProjectionStatusReply(generation, NiuProjectionNavigationReply.ALLOWED_IDLE, data)
    }

    override fun startVehicleNetwork(profile: NiuJoinProfile, generation: Long, timeoutMs: Long) = false
    override fun readHotspotStatus(generation: Long, timeoutMs: Long): NiuAuthorizedProjectionStatusReply? = null
}
