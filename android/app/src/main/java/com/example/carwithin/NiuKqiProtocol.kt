package com.example.carwithin

import java.security.MessageDigest
import javax.crypto.Cipher
import javax.crypto.spec.SecretKeySpec

/**
 * NIU KQi / Link BLE credential + handshake primitives.
 *
 * Ported from the MIT-licensed `BaesTheorem/niu-kqi` project (`niu_proto.py`,
 * `NIUHandshake.swift`). This file is pure data transformation: no I/O, no
 * CoreBluetooth / BluetoothGatt access, no logging of credential material.
 *
 * Frame layout for BLE protocol 10/20:
 *     header(2 bytes) | index(1 byte) | AES-128-ECB(16 bytes) | checksum(1 byte)
 * Checksum is the byte sum modulo 256. Protocol 21 uses a different `5A A5`
 * family and is deliberately not implemented here.
 */
internal data class NiuKqiCredentials(
    val bleMac: String,
    val blePassword: String,
    val bleAes: String? = null,
    val bleSign: String? = null,
    val bleName: String? = null,
    val protocolVersion: Int = 20,
    val vehicleLabel: String? = null,
    val projectionFeatures: Map<String, Boolean> = emptyMap(),
    val panelSize: String? = null,
) {
    val normalizedMac: String
        get() = niuNormalizedMacCompact(bleMac) ?: bleMac.trim().lowercase()

    fun matchesPeer(peer: String): Boolean = validForStorage() &&
        normalizedMac == niuNormalizedMacCompact(peer)

    fun validForStorage(): Boolean = normalizedMac.matches(Regex("[0-9a-f]{12}")) &&
        blePassword.isNotBlank() && protocolVersion in setOf(10, 20, 21)

    /** Never print the secrets; the UI only needs a stable identity. */
    override fun toString(): String =
        "NiuKqiCredentials(name=${bleName ?: "-"}, protocol=$protocolVersion, mac=${maskedMac()})"

    fun maskedMac(): String {
        val mac = normalizedMac
        return when {
            mac.length != 12 -> "****"
            else -> "**:**:**:**:" + mac.substring(8, 10) + ":" + mac.substring(10, 12)
        }
    }
}

/** Canonical 12-char lower-case MAC or null; accepts common separators and surrounding spaces. */
internal fun niuNormalizedMacCompact(raw: String?): String? =
    raw?.trim()?.replace(Regex("[\\s:._-]"), "")?.lowercase()
        ?.takeIf { it.matches(Regex("[0-9a-f]{12}")) }

internal sealed interface NiuKqiHandshakeOutcome {
    /** Send this lowercase hex frame on the writable characteristic. */
    data class Send(val frameHex: String) : NiuKqiHandshakeOutcome

    /** Both verifies passed; [sessionKeyHex] decrypts data frames (protocol 20+). */
    data class Authorized(val sessionKeyHex: String) : NiuKqiHandshakeOutcome

    /** Credential rejected by the vehicle. Do not retry with the same secret. */
    data class Rejected(val step: Int, val detail: String) : NiuKqiHandshakeOutcome

    /** Malformed or unexpected reply. Safe to retry from the start. */
    data class ProtocolError(val detail: String) : NiuKqiHandshakeOutcome
}

/**
 * Two-step verify handshake. Feed each vehicle notification frame to [accept]
 * until an outcome other than [NiuKqiHandshakeOutcome.Send] is returned.
 *
 * Protocol 20+ first key binds the request to a 7-day-shifted timestamp and the
 * vehicle MAC, so a captured frame cannot be replayed later.
 */
internal class NiuKqiHandshake(
    private val password: String,
    private val mac: String?,
    private val protocolVersion: Int,
    private val nowSeconds: Long = System.currentTimeMillis() / 1000L,
    private val randomSource: (Int) -> String = NiuKqiCrypto::randomHex,
) {
    private var step = 0
    private var randomV1: String? = null
    private var randomV2: String? = null
    private var firstKey: String? = null
    var rejectionDiagnostic: NiuKqiRejection? = null
        private set
    private var pendingSessionKey: String? = null

    val isV2: Boolean get() = protocolVersion >= 20

    fun start(): NiuKqiHandshakeOutcome {
        return try {
            if (isV2) startV2() else startV1()
        } catch (error: RuntimeException) {
            NiuKqiHandshakeOutcome.ProtocolError(error.message ?: "start failed")
        }
    }

    fun accept(frameHex: String): NiuKqiHandshakeOutcome {
        val frame = frameHex.lowercase().replace(" ", "")
        if (frame.length < 8) {
            return NiuKqiHandshakeOutcome.ProtocolError("reply too short")
        }
        return try {
            if (isV2) acceptV2(frame) else acceptV1(frame)
        } catch (error: RuntimeException) {
            NiuKqiHandshakeOutcome.ProtocolError(error.message ?: "accept failed")
        }
    }

    // ---------------------------------------------------------------- protocol 10

    private fun startV1(): NiuKqiHandshakeOutcome {
        val rnd = randomSource(16)
        randomV1 = rnd
        step = 1
        val body = "012301" + NiuKqiCrypto.aesEncryptHex(rnd, password)
        return NiuKqiHandshakeOutcome.Send(body + NiuKqiCrypto.checksum(body))
    }

    private fun acceptV1(frame: String): NiuKqiHandshakeOutcome {
        val header = frame.substring(0, 4)
        if (header == "01c3") {
            return NiuKqiHandshakeOutcome.Rejected(
                step,
                "password rejected at step $step (error ${NiuKqiCrypto.errorCode(frame, password)})",
            )
        }
        if (!NiuKqiCrypto.checksumOk(frame)) {
            return NiuKqiHandshakeOutcome.ProtocolError("bad checksum at step $step")
        }
        val payload = frame.substring(6, frame.length - 2)
        return when (step) {
            1 -> {
                if (header != "01a3") {
                    return NiuKqiHandshakeOutcome.ProtocolError("unexpected header $header at step 1")
                }
                val reply = NiuKqiCrypto.aesDecryptHex(payload, password)
                val rnd = randomV1 ?: return NiuKqiHandshakeOutcome.ProtocolError("missing random")
                val digest = NiuKqiCrypto.md5Hex(rnd + reply + NiuKqiCrypto.asciiToHex(password))
                step = 2
                val body = "010300" + NiuKqiCrypto.aesEncryptHex(digest, password)
                NiuKqiHandshakeOutcome.Send(body + NiuKqiCrypto.checksum(body))
            }
            2 -> {
                if (header != "0183") {
                    return NiuKqiHandshakeOutcome.ProtocolError("unexpected header $header at step 2")
                }
                val plain = NiuKqiCrypto.aesDecryptHex(payload, password)
                if (!plain.startsWith("00")) {
                    return NiuKqiHandshakeOutcome.Rejected(2, "password verify failed (flag ${plain.take(2)})")
                }
                NiuKqiHandshakeOutcome.Authorized(password)
            }
            else -> NiuKqiHandshakeOutcome.ProtocolError("unexpected step $step")
        }
    }

    // ---------------------------------------------------------------- protocol 20+

    private fun startV2(): NiuKqiHandshakeOutcome {
        rejectionDiagnostic = null
        pendingSessionKey = null
        step = 0
        val rnd = randomSource(4)
        randomV2 = rnd
        val key = NiuKqiCrypto.firstKey(password, mac, nowSeconds, rnd)
        firstKey = key
        step = 1
        val body = "013401" + key
        return NiuKqiHandshakeOutcome.Send(body + NiuKqiCrypto.checksum(body))
    }

    private fun acceptV2(frame: String): NiuKqiHandshakeOutcome {
        val negotiated = pendingSessionKey
        pendingSessionKey = null
        val header = frame.substring(0, 4)
        if (header == "01d4" || header == "01f4") {
            val valid = frame.length == 40 && frame.all { it in "0123456789abcdef" } &&
                NiuKqiCrypto.checksumOk(frame)
            val diagnostic = NiuKqiRejection(step, header == "01f4", valid) {
                val key = if (step == 1) firstKey else negotiated
                key?.let { NiuKqiCrypto.errorCode(frame, it).takeUnless { code -> code == "--" } }
            }
            rejectionDiagnostic = diagnostic
            return NiuKqiHandshakeOutcome.Rejected(step, diagnostic.localizedText())
        }
        if (!NiuKqiCrypto.checksumOk(frame)) {
            return NiuKqiHandshakeOutcome.ProtocolError("bad checksum at step $step")
        }
        if (frame.length != 40) return NiuKqiHandshakeOutcome.ProtocolError("bad reply length")
        val payload = frame.substring(6, frame.length - 2)
        return when (step) {
            1 -> {
                if (header != "01b4") {
                    return NiuKqiHandshakeOutcome.ProtocolError("unexpected header $header at step 1")
                }
                val key = firstKey ?: return NiuKqiHandshakeOutcome.ProtocolError("missing first key")
                val reply = NiuKqiCrypto.aesDecryptHex(payload, key)
                val rnd = randomV2 ?: return NiuKqiHandshakeOutcome.ProtocolError("missing random")
                step = 2
                val body = reply.substring(8, 16) + rnd + "000000000000"
                val sealed = body + NiuKqiCrypto.crc16Hex(body)
                val encrypted = NiuKqiCrypto.aesEncryptHex(sealed, reply)
                if (protocolVersion == 20) {
                    if (reply.all { it == '0' }) return NiuKqiHandshakeOutcome.Rejected(1, "invalid session")
                    pendingSessionKey = reply
                }
                val next = "011400" + encrypted
                NiuKqiHandshakeOutcome.Send(next + NiuKqiCrypto.checksum(next))
            }
            2 -> {
                if (header != "0194") {
                    return NiuKqiHandshakeOutcome.ProtocolError("unexpected header $header at step 2")
                }
                // V20 confirms the negotiated session here. The confirmation body is not a new key.
                step = 0
                if (protocolVersion == 20) {
                    return NiuKqiHandshakeOutcome.Authorized(
                        negotiated ?: return NiuKqiHandshakeOutcome.ProtocolError("missing negotiated session")
                    )
                }
                val sessionKey = NiuKqiCrypto.aesDecryptHex(payload, firstKey ?: password)
                NiuKqiHandshakeOutcome.Authorized(sessionKey)
            }
            else -> NiuKqiHandshakeOutcome.ProtocolError("unexpected step $step")
        }
    }
}

internal object NiuKqiCrypto {
    private const val CRC_POLY = 0xA1E8
    private const val CRC_INIT = 0xFFFF

    fun checksum(hex: String): String {
        val bytes = hexToBytes(hex)
        var sum = 0
        for (byte in bytes) sum = (sum + (byte.toInt() and 0xFF)) and 0xFF
        return "%02x".format(sum)
    }

    fun checksumOk(frame: String): Boolean {
        val bytes = hexToBytes(frame)
        if (bytes.size < 2) return false
        return (bytes.last().toInt() and 0xFF) == checksum(frame.dropLast(2)).toInt(16)
    }

    fun crc16(hex: String): Int {
        var crc = CRC_INIT
        for (byte in hexToBytes(hex)) {
            crc = crc xor (byte.toInt() and 0xFF)
            repeat(8) {
                crc = if (crc and 1 != 0) (crc ushr 1) xor CRC_POLY else crc ushr 1
            }
        }
        return crc and 0xFFFF
    }

    fun crc16Hex(hex: String): String = "%04x".format(crc16(hex))

    /** Accepts 16 ASCII characters or 32 hex characters. */
    fun keyBytes(key: String): ByteArray {
        return when (key.length) {
            16 -> key.toByteArray(Charsets.UTF_8)
            32 -> hexToBytes(key)
            else -> throw IllegalArgumentException("AES key must be 16 chars or 32 hex chars")
        }
    }

    fun aesEncryptHex(plainHex: String, key: String): String =
        aes(false, plainHex, key)

    fun aesDecryptHex(cipherHex: String, key: String): String =
        aes(true, cipherHex, key)

    private fun aes(decrypt: Boolean, inputHex: String, key: String): String {
        val input = hexToBytes(inputHex)
        require(input.size == 16) { "AES block must be 16 bytes" }
        val cipher = Cipher.getInstance("AES/ECB/NoPadding")
        cipher.init(
            if (decrypt) Cipher.DECRYPT_MODE else Cipher.ENCRYPT_MODE,
            SecretKeySpec(keyBytes(key), "AES"),
        )
        return bytesToHex(cipher.doFinal(input))
    }

    fun md5Hex(hex: String): String {
        val digest = MessageDigest.getInstance("MD5").digest(hexToBytes(hex))
        return bytesToHex(digest)
    }

    fun firstKey(
        password: String,
        mac: String?,
        nowSeconds: Long,
        randomHex: String = randomHex(4),
    ): String {
        val shifted = (nowSeconds + 604_800L) and 0xFFFFFFFFL
        val bare = (mac ?: "").replace(":", "").replace("-", "").lowercase()
        val macPart = if (bare.length == 12) bare else "000000000000"
        val body = randomHex + "%08x".format(shifted) + macPart
        val sealed = body + crc16Hex(body)
        return aesEncryptHex(sealed, password)
    }

    fun errorCode(frame: String, key: String): String {
        val payload = frame.substring(6, frame.length - 2)
        return runCatching { aesDecryptHex(payload, key).take(2) }.getOrDefault("--")
    }

    fun randomHex(byteCount: Int): String {
        val bytes = ByteArray(byteCount)
        java.security.SecureRandom().nextBytes(bytes)
        return bytesToHex(bytes)
    }

    fun asciiToHex(text: String): String = bytesToHex(text.toByteArray(Charsets.UTF_8))

    fun hexToBytes(hex: String): ByteArray {
        val clean = hex.trim()
        require(clean.length % 2 == 0) { "hex length must be even" }
        val out = ByteArray(clean.length / 2)
        for (index in out.indices) {
            val high = Character.digit(clean[index * 2], 16)
            val low = Character.digit(clean[index * 2 + 1], 16)
            require(high >= 0 && low >= 0) { "invalid hex at $index" }
            out[index] = ((high shl 4) or low).toByte()
        }
        return out
    }

    fun bytesToHex(bytes: ByteArray): String {
        val out = StringBuilder(bytes.size * 2)
        for (byte in bytes) out.append("%02x".format(byte.toInt() and 0xFF))
        return out.toString()
    }
}

// Never retain the error payload or an unrecognized byte.
internal class NiuKqiRejection(
    private val step: Int,
    isF4: Boolean,
    validFrame: Boolean,
    status: () -> String?,
) {
    private val reply = if (isF4) "F4" else "D4"
    private val validStage = step == 1 || (step == 2 && !isF4)
    val needsActivation: Boolean
    private val label: String
    init {
        val code = if (validFrame && validStage) status()?.uppercase() else null
        needsActivation = !isF4 && code == "03"
        label = when {
            !validFrame -> "异常回复校验未通过"
            !validStage -> "回复与认证阶段不符"
            needsActivation -> "03 · 车辆蓝牙未激活"
            else -> category(code)
        }
    }

    private fun category(code: String?): String = when (code) {
        "02" -> "02 · 加密校验异常"
        "03" -> "03 · 蓝牙未授权"
        "04" -> "04 · 应答超时"
        "05" -> "05 · 蓝牙密码校验失败"
        "06" -> "06 · 蓝牙数据通道占用"
        "08" -> "08 · 数据包异常"
        "09" -> "09 · 网络通道占用"
        "10" -> "10 · 无数据"
        "20" -> "20 · 未定义指令"
        "40" -> "40 · 读写地址异常"
        "80" -> "80 · 校验和错误"
        "A0" -> "A0 · 不满足升级条件"
        null -> "未取得错误子码"
        else -> "未识别的错误子码"
    }

    fun localizedText(): String = NiuLoc.template(
        "认证第 {1} 阶段 · {2} · {3}", step.toString(), reply, NiuLoc.tr(label),
    )
}
