package com.example.carwithin

/** Network setup. Never log the wire bytes, including the reversible v21 payload. */
internal class NiuHotspot20 private constructor(
    val frame: ByteArray,
    private val key: String?,
    val protocolVersion: Int = 20,
    val isQuery: Boolean = key != null,
) {
    companion object {
        private fun checked(body: ByteArray) = body + body.sum().toByte()

        private fun bigFrame(command: Int, payload: ByteArray): NiuHotspot20 {
            val length = payload.size + 3
            val frame = ByteArray(length + 4)
            frame[0] = 0x5a
            frame[1] = 0xa5.toByte()
            frame[2] = (length ushr 8).toByte()
            frame[3] = length.toByte()
            frame[4] = command.toByte()
            payload.forEachIndexed { i, b -> frame[5 + i] = (b + 0x33).toByte() }
            payload.fill(0)
            frame[frame.lastIndex - 1] = frame.sum().toByte()
            frame[frame.lastIndex] = 0x96.toByte()
            return NiuHotspot20(frame, null, 21, command == 1)
        }

        fun configure(profile: NiuJoinProfile, protocolVersion: Int = 20, vehicleNetwork: Boolean = false): NiuHotspot20 {
            require(protocolVersion == 20 || protocolVersion == 21)
            require(profile.valid() && profile.password.isNotEmpty())
            fun field(tag: Int, bytes: ByteArray) =
                byteArrayOf(tag.toByte(), 0, 0, bytes.size.toByte()) + bytes
            val body = field(9, byteArrayOf(if (vehicleNetwork) 4 else 1)) + field(12, byteArrayOf(1)) +
                field(10, profile.name.toByteArray()) + field(11, profile.password.toByteArray())
            return writeFrame(body, protocolVersion)
        }

        // startScreenNavi(type: 0) uses the dashboard as AP. No SSID or password fields.
        fun prepareDashboard(protocolVersion: Int): NiuHotspot20 =
            writeFrame(byteArrayOf(9, 0, 0, 1, 0, 12, 0, 0, 1, 1), protocolVersion)

        private fun writeFrame(body: ByteArray, protocolVersion: Int): NiuHotspot20 {
            if (protocolVersion == 21) return bigFrame(0x13, body)
            require(protocolVersion == 20)
            return NiuHotspot20(checked(byteArrayOf(1, 0x33, 0, 0, 0, 0, body.size.toByte()) + body), null)
        }

        fun query(key: String, protocolVersion: Int = 20, canBus: Boolean = false): NiuHotspot20 {
            require(protocolVersion == 20 || protocolVersion == 21)
            if (protocolVersion == 21) return bigFrame(1,
                if (canBus) byteArrayOf(5, 0, 0x2f) else byteArrayOf(0x10, 0, 0x56))
            val cipher = NiuKqiCrypto.aesEncryptHex("100056".padEnd(32, '0'), key)
            return NiuHotspot20(checked(byteArrayOf(1, 0x21, 0) + NiuKqiCrypto.hexToBytes(cipher)), key)
        }
    }

    private var received = byteArrayOf()
    private var terminal = false
    var channelOccupied = false
        private set

    private fun receive21(bytes: ByteArray): ByteArray? {
        if (bytes.size < 5 || bytes[0] != 0x5a.toByte() || bytes[1] != 0xa5.toByte()) return null
        val code = bytes[4].toInt() and 255
        val expected = if (isQuery) 0x81 else 0x93
        if (code != expected && code != (expected or 0x40)) return null
        terminal = true
        val size = if (isQuery && code == expected) 40 else 1
        if (bytes.size != size + 7 || bytes[2].toInt() != 0 ||
            bytes[3].toInt() != size + 3 || bytes.last() != 0x96.toByte()) return byteArrayOf()
        var sum = 0
        for (i in 0 until bytes.size - 2) sum += bytes[i]
        if (sum.toByte() != bytes[bytes.lastIndex - 1]) return byteArrayOf()
        val data = ByteArray(size) { (bytes[it + 5] - 0x33).toByte() }
        if (code != expected) {
            channelOccupied = !isQuery && data[0].toInt() == 9
            return byteArrayOf()
        }
        if (!isQuery) return if (data[0].toInt() == 0) byteArrayOf(1) else byteArrayOf()
        return if (data[0].toInt() == 0x4e && data[1].toInt() == 0x57) data else byteArrayOf()
    }

    // null means still waiting, empty means rejected. Ignore unrelated publications.
    fun receive(bytes: ByteArray): ByteArray? {
        if (!terminal && protocolVersion == 21) return receive21(bytes)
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
            if (key == null) {
                if (bytes.size != 20 || part[2].toInt() != 0) return byteArrayOf()
                channelOccupied = kind == 0xf0 && part[3].toInt() == 9
                return if (kind == 0xb3 && part[3].toInt() == 0) byteArrayOf(1) else byteArrayOf()
            }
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
    private val protocolVersion: Int = 20,
    private val canBus: Boolean = false,
    override val supportsVehicleNetwork: Boolean = false,
    private val exchange: (NiuHotspot20, Long) -> ByteArray?,
) : NiuHotspotBusiness {
    override fun authorized() = sessionKey() != null
    override fun navigationIdle() = idle()
    private fun current(id: Long) = generation == id && authorized() && navigationIdle()

    override fun startHotConfig(profile: NiuJoinProfile, type: Int, generation: Long, timeoutMs: Long) =
        if (type == 1 && !supportsVehicleNetwork) submit(profile, generation, timeoutMs) else NiuNetworkReply.Rejected

    override fun startVehicleNetwork(profile: NiuJoinProfile, generation: Long, timeoutMs: Long) =
        if (supportsVehicleNetwork) submit(profile, generation, timeoutMs) else NiuNetworkReply.Rejected

    override val canPrepareDashboard = true

    override fun prepareDashboard(generation: Long, timeoutMs: Long) = submit(null, generation, timeoutMs)

    private fun submit(profile: NiuJoinProfile?, generation: Long, timeoutMs: Long): NiuNetworkReply {
        val rejected = NiuNetworkReply.Rejected
        if (timeoutMs <= 0 || !current(generation)) return rejected
        if (profile != null && (!profile.valid() || profile.password.isEmpty())) return rejected
        val start = System.nanoTime()
        val prior = readTcpStatus(1, generation, minOf(2000L, timeoutMs)) ?: return rejected
        var idle = false
        var joining = false
        val state = niuDecodeProjectionStatus(prior.data, onIdle = { idle = true }, onJoining = { joining = true })
        val left = timeoutMs - (System.nanoTime() - start) / 1_000_000
        if (left <= 0 || !current(generation)) return rejected
        // Never switch away from an active connection or a pending join.
        if (profile == null && !idle) return rejected
        if (state is NiuProjectionStatusDecode.Decoded && state.snapshot.reportsTcpReady) {
            val ip = state.snapshot.serverAddress.value
            val first = ip ushr 24
            if (first in 1..223 && first != 127 && ip ushr 16 != 0xa9fe) return NiuNetworkReply.Reusing
        }
        if (joining) return NiuNetworkReply.Observing
        if (!idle) return rejected
        val operation = if (profile == null) NiuHotspot20.prepareDashboard(protocolVersion)
            else NiuHotspot20.configure(profile, protocolVersion, supportsVehicleNetwork)
        return try {
            val reply = exchange(operation, left)
            when {
                reply == null || !current(generation) -> rejected
                operation.channelOccupied -> NiuNetworkReply.ChannelOccupied
                profile == null && reply.singleOrNull() == 1.toByte() -> NiuNetworkReply.DashboardRequested
                reply.singleOrNull() == 1.toByte() -> NiuNetworkReply.Accepted
                else -> rejected
            }
        } finally { operation.frame.fill(0) }
    }

    override fun readTcpStatus(type: Int, generation: Long, timeoutMs: Long): NiuAuthorizedProjectionStatusReply? {
        if (type != 1 || timeoutMs <= 0 || !current(generation)) return null
        val query = NiuHotspot20.query(sessionKey() ?: return null, protocolVersion, canBus)
        val data = exchange(query, timeoutMs) ?: return null
        if (!current(generation) || data.size != 40) return null
        return NiuAuthorizedProjectionStatusReply(generation, NiuProjectionNavigationReply.ALLOWED_IDLE, data)
    }

    override fun readHotspotStatus(generation: Long, timeoutMs: Long) =
        if (supportsVehicleNetwork) readTcpStatus(1, generation, timeoutMs) else null
}
