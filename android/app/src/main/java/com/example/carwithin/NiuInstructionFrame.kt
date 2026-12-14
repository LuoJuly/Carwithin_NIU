package com.example.carwithin

/**
 * `InstructionsRequestPayload` wire layout, recovered from NiuBLELib 5.19.0.
 *
 * `payloadConfig.order` (static array at __DATA 0xBFA90) is `[0, 1, 2, 3]`.
 * `generateParts` maps:
 *   key 0 -> offset 0x08 (arc4random)
 *   key 1 -> offset 0x0C (now)
 *   key 2 -> offset 0x10 (now - 5s)
 *   key 3 -> offset 0x14 (InstructionsCode.ids)
 * Every value is byte-reversed, i.e. a big-endian UInt32.
 *
 * Frame family: header(2) index(1) payload(16) checksum(1) = 20 bytes.
 * The `0x0122` write header is the same family KQi tooling uses for
 * acknowledged writes. It is NOT yet confirmed against this dashboard, so the
 * sender must treat an unexpected reply as failure instead of retrying blindly.
 */
internal data class NiuInstructionFrame(
    val id: Long,
    val random: Long,
    val nowSeconds: Long,
) {
    val payload: ByteArray
        get() {
            val out = ByteArray(16)
            writeBE(out, 0, random)
            writeBE(out, 4, nowSeconds)
            writeBE(out, 8, (nowSeconds - 5).coerceAtLeast(0))
            writeBE(out, 12, id)
            return out
        }

    fun encoded(): ByteArray {
        val body = byteArrayOf(0x01, 0x22, 0x00) + payload
        var sum = 0
        for (byte in body) sum = (sum + (byte.toInt() and 0xFF)) and 0xFF
        return body + sum.toByte()
    }

    fun hex(): String = NiuKqiCrypto.bytesToHex(encoded())

    companion object {
        fun create(id: Long, nowSeconds: Long = System.currentTimeMillis() / 1000L): NiuInstructionFrame {
            val random = java.security.SecureRandom().nextInt().toLong() and 0xFFFFFFFFL
            return NiuInstructionFrame(id, random, nowSeconds)
        }

        fun isAck(frame: ByteArray): Boolean =
            frame.size >= 4 && frame[0] == 0x01.toByte() &&
                (frame[1] == 0xA2.toByte() || frame[1] == 0x82.toByte())

        fun isError(frame: ByteArray): Boolean =
            frame.size >= 4 && frame[0] == 0x01.toByte() &&
                (frame[1] == 0xE2.toByte() || frame[1] == 0xC2.toByte())

        private fun writeBE(target: ByteArray, offset: Int, value: Long) {
            target[offset] = ((value ushr 24) and 0xFF).toByte()
            target[offset + 1] = ((value ushr 16) and 0xFF).toByte()
            target[offset + 2] = ((value ushr 8) and 0xFF).toByte()
            target[offset + 3] = (value and 0xFF).toByte()
        }
    }
}
