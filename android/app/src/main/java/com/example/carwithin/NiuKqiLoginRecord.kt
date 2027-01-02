package com.example.carwithin

import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.DataInputStream
import java.io.DataOutputStream

/** Decrypted keep-login fields. Never contains a plaintext account password. */
internal data class NiuKqiStoredLogin(
    val mac: String,
    val sn: String,
    val region: NiuKqiRegion,
    val appId: String,
    val token: String,
    val expiresAt: Long,
    val refreshToken: String? = null,
    val fallbackAccount: String? = null,
    val fallbackPasswordHash: String? = null,
    val refreshExpiresAt: Long? = null,
    val accessReceivedAt: Long? = null,
) {
    override fun toString() = "NiuKqiStoredLogin(region=$region)"
}

/** Compact backward-compatible encoding of the encrypted keep-login file. */
internal object NiuKqiLoginRecordCodec {
    // Optional suffix. The old encoding ends after the fallback fields.
    private const val REFRESH_EXPIRY = 1
    private const val ACCESS_RECEIVED = 2

    fun encode(record: NiuKqiStoredLogin): ByteArray {
        val buffer = ByteArrayOutputStream()
        DataOutputStream(buffer).use { stream ->
            stream.writeUTF(record.mac)
            stream.writeUTF(record.sn)
            stream.writeUTF(record.region.name)
            stream.writeUTF(record.appId)
            stream.writeUTF(record.token)
            stream.writeLong(record.expiresAt)
            val refresh = record.refreshToken?.takeIf { it.isNotBlank() }
            stream.writeBoolean(refresh != null)
            if (refresh != null) stream.writeUTF(refresh)
            val account = record.fallbackAccount?.takeIf { it.isNotBlank() }
            val hash = record.fallbackPasswordHash?.takeIf { it.isNotBlank() }
            val hasFallback = account != null && hash != null
            stream.writeBoolean(hasFallback)
            if (hasFallback) {
                stream.writeUTF(account)
                stream.writeUTF(hash)
            }
            val refreshExpiry = record.refreshExpiresAt.takeIf { refresh != null }
            val received = record.accessReceivedAt
            val flags = (if (refreshExpiry != null) REFRESH_EXPIRY else 0) or
                (if (received != null) ACCESS_RECEIVED else 0)
            if (flags != 0) {
                stream.writeByte(flags)
                if (refreshExpiry != null) stream.writeLong(refreshExpiry)
                if (received != null) stream.writeLong(received)
            }
        }
        return buffer.toByteArray()
    }

    fun decode(bytes: ByteArray): NiuKqiStoredLogin? {
        if (bytes.isEmpty()) return null
        return try {
            DataInputStream(ByteArrayInputStream(bytes)).use { stream ->
                val mac = stream.readUTF()
                val sn = stream.readUTF()
                val region = NiuKqiRegion.valueOf(stream.readUTF())
                val appId = stream.readUTF()
                val token = stream.readUTF()
                val expiresAt = stream.readLong()
                var refresh: String? = null
                var account: String? = null
                var hash: String? = null
                if (stream.available() > 0) {
                    if (stream.readBoolean()) refresh = stream.readUTF().takeIf { it.isNotBlank() }
                }
                if (stream.available() > 0) {
                    if (stream.readBoolean()) {
                        account = stream.readUTF()
                        hash = stream.readUTF()
                    }
                }
                val flags = if (stream.available() > 0) {
                    stream.readUnsignedByte().also { if (it !in 1..(REFRESH_EXPIRY or ACCESS_RECEIVED)) return null }
                } else 0
                val refreshExpiresAt = if (flags and REFRESH_EXPIRY != 0) {
                    if (refresh == null) return null
                    stream.readLong()
                } else null
                val received = if (flags and ACCESS_RECEIVED != 0) stream.readLong() else null
                if (stream.available() != 0) return null
                NiuKqiStoredLogin(
                    mac = mac,
                    sn = sn,
                    region = region,
                    appId = appId,
                    token = token,
                    expiresAt = expiresAt,
                    refreshToken = refresh,
                    fallbackAccount = account,
                    fallbackPasswordHash = hash,
                    refreshExpiresAt = refreshExpiresAt,
                    accessReceivedAt = received,
                )
            }
        } catch (_: Exception) {
            null
        }
    }
}
