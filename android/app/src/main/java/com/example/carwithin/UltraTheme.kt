package com.example.carwithin

import android.content.Context
import android.graphics.Bitmap
import android.os.SystemClock
import androidx.annotation.Keep
import java.io.File
import java.io.InputStream
import java.net.URL
import java.security.MessageDigest
import java.util.zip.ZipFile
import java.util.zip.ZipInputStream
import javax.net.ssl.HttpsURLConnection
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive

@Keep
internal object UltraBridge {
    external fun create(): Long
    external fun destroy(handle: Long)
    external fun add(handle: Long, path: String, data: ByteArray): Boolean
    external fun start(handle: Long, layout: String, palette: String, scale: Int, power: Boolean = false): Boolean
    external fun render(handle: Long, elapsed: Double, kmh: Int, soc: Int, range: Int, rearC: Double = -273.15): ByteArray?
}

internal data class UltraArchive(
    val name: String, val size: Int, val sha: String, val url: String, val includesSingle: Boolean = false,
) {
    val styles get() = UltraStyle.entries.filter { includesSingle || !it.single }
    fun file(context: Context) = File(context.noBackupFilesDir, "ultra-$sha.zip")
}

internal object UltraThemes {
    // Same pinned catalogue as UltraTheme.swift. No arbitrary script imports.
    val supported = listOf(
        UltraArchive("标准版 · 985", 50870863,
            "3b3e9bd67245c48a05f280adbd70851e9ef5ef5bfdb78c7e3b15e3df0cffe78f",
            "https://updates.cdn-apple.com/MobileAssets2026/mobileassets/142-80075/E2CE6966-E7DD-4A7F-BCF8-6E79A0F7C961/com_apple_MobileAsset_CarDDPAssets/f4fc62e99c26e2f6d77fcb95d5020a369d863bcb.zip"),
        UltraArchive("标准版 · 986", 55326685,
            "88c71460b95efae30076f7df10a1d822c0c9afd18a2ce565d2906e2b7b460168",
            "https://updates.cdn-apple.com/MobileAssets2026/mobileassets/142-80075/E2CE6966-E7DD-4A7F-BCF8-6E79A0F7C961/com_apple_MobileAsset_CarDDPAssets/815205c945181c7a51af2b60126561bdf0ce8b7b.zip"),
        UltraArchive("中国版 · 985", 50870841,
            "1a8cde71883f0f0ec16d9acbff970597d286d698d6cb6dddd90329efb62891ad",
            "https://updates.cdn-apple.com/MobileAssets2026/mobileassets/142-80075/E2CE6966-E7DD-4A7F-BCF8-6E79A0F7C961/com_apple_MobileAsset_CarDDPAssets/9c21446508c54a40d0ad79ee843ee132cd3c07a8.zip"),
        UltraArchive("单表盘版 · 547", 46351909,
            "04818644c0c36a0d38d995f7d1a6d75ed979ce06f6dddd27ebe48c4b3f59ba76",
            "https://updates.cdn-apple.com/MobileAssets2026/mobileassets/142-80075/E2CE6966-E7DD-4A7F-BCF8-6E79A0F7C961/com_apple_MobileAsset_CarDDPAssets/5326cd56baa97a5c01bddd3c478988985f33cf3a.zip", includesSingle = true),
        UltraArchive("中国单表盘版 · 547", 46348453,
            "a2f48ecc5281c264b0a5557e78d485f417cb82cbceccf4fb9da0a1026328fa15",
            "https://updates.cdn-apple.com/MobileAssets2026/mobileassets/142-80075/E2CE6966-E7DD-4A7F-BCF8-6E79A0F7C961/com_apple_MobileAsset_CarDDPAssets/6a85ea2ec4ea353c8cd5d61ed319283e503789fa.zip", includesSingle = true),
    )

    val downloadable get() = supported.first { it.includesSingle }

    suspend fun download(context: Context, entry: UltraArchive, progress: (Float) -> Unit): UltraArchive {
        require(entry == downloadable)
        val client = URL(entry.url).openConnection() as HttpsURLConnection
        client.connectTimeout = 15000
        client.readTimeout = 30000
        client.instanceFollowRedirects = false
        try {
            check(client.responseCode == 200)
            return client.inputStream.use { install(context, it, entry, progress) }
        } finally {
            client.disconnect()
        }
    }

    suspend fun install(context: Context, source: InputStream, expected: UltraArchive? = null,
                        progress: (Float) -> Unit = {}): UltraArchive {
        val temp = File.createTempFile("ultra-", ".part", context.noBackupFilesDir)
        try {
            temp.outputStream().use { output ->
                val buffer = ByteArray(65536)
                var bytes = 0
                val limit = supported.maxOf { it.size }
                while (true) {
                    currentCoroutineContext().ensureActive()
                    val n = source.read(buffer)
                    if (n < 0) break
                    bytes += n
                    require(bytes <= limit)
                    output.write(buffer, 0, n)
                    if (expected != null) progress((bytes.toFloat() / expected.size).coerceAtMost(1f))
                }
            }
            val verified = verify(temp)
            require(expected == null || expected == verified)
            currentCoroutineContext().ensureActive()
            synchronized(this) { check(temp.renameTo(verified.file(context))) }
            return verified
        } finally {
            temp.delete()
        }
    }

    fun verify(file: File): UltraArchive {
        val size = file.length()
        require(supported.any { it.size.toLong() == size })
        val digest = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { input ->
            val buffer = ByteArray(65536)
            while (true) {
                val n = input.read(buffer)
                if (n < 0) break
                digest.update(buffer, 0, n)
            }
        }
        val sha = digest.digest().joinToString("") { "%02x".format(it.toInt() and 255) }
        return supported.single { it.sha == sha && it.size.toLong() == size }
    }

    suspend fun populate(file: File, add: (String, ByteArray) -> Boolean) {
        val zip = synchronized(this) {
            verify(file)
            ZipFile(file)
        }
        zip.use {
            val inner = checkNotNull(zip.getEntry("AssetData/CarPlayAccessory.assets.zip"))
            ZipInputStream(zip.getInputStream(inner).buffered()).use { assets ->
                while (true) {
                    currentCoroutineContext().ensureActive()
                    val item = assets.nextEntry ?: break
                    val path = item.name
                    if (!item.isDirectory && (path.endsWith(".lua") || path.endsWith(".png") || path.endsWith(".plist"))) {
                        val bytes = assets.readBytes()
                        if (bytes.isNotEmpty()) check(add(path, bytes))
                    }
                }
            }
        }
    }
}

/** One VM, one ordered caller, one image dictionary. Android draws the factory artwork off the encoder thread. */
internal class UltraFactory private constructor(private val handle: Long, private val options: UltraOptions) : AutoCloseable {
    private val style = options.style
    private val backend = UltraCanvas()
    private val start = SystemClock.elapsedRealtime()
    private var ticks = 0
    private var lastValid = start

    fun tick(values: UltraReadings): Bitmap? {
        val now = SystemClock.elapsedRealtime()
        val elapsed = maxOf(ticks++ / 30.0, (now - start) / 1000.0)
        val bytes = checkNotNull(UltraBridge.render(handle, elapsed, values.dialValue(options) ?: if (options.showsPower) 0 else -1,
            values.charge ?: -1, values.range ?: -1, values.rearC?.toDouble() ?: -273.15))
        if (bytes.isNotEmpty()) {
            val frame = backend.draw(bytes)
            val visible = when {
                style.single -> covered(frame, 330)
                style == UltraStyle.MEDIA -> covered(frame, 330, 258, 359)
                else -> covered(frame, 15) && covered(frame, 645)
            }
            if (visible) {
                lastValid = now
                return frame
            }
        }
        check(now - lastValid < 3000)
        return null
    }

    private fun covered(frame: Bitmap, left: Int, top: Int = 18, bottom: Int = 311): Boolean {
        var hits = 0
        for (y in top..bottom step 8) for (x in left until left + 300 step 8) {
            val pixel = frame.getPixel(x, y)
            if (pixel ushr 24 > 16 && pixel and 0xffffff != 0 && ++hits >= 12) return true
        }
        return false
    }

    override fun close() = UltraBridge.destroy(handle)

    companion object {
        suspend fun load(file: File, options: UltraOptions): UltraFactory {
            System.loadLibrary("ultraluau")
            val handle = UltraBridge.create()
            check(handle != 0L)
            try {
                UltraThemes.populate(file) { path, bytes -> UltraBridge.add(handle, path, bytes) }
                check(UltraBridge.start(handle, options.style.layoutId, options.palette, options.dialScale, options.showsPower))
                return UltraFactory(handle, options)
            } catch (failure: Throwable) {
                UltraBridge.destroy(handle)
                throw failure
            }
        }
    }
}
