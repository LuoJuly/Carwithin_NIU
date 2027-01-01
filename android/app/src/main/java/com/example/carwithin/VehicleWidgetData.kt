package com.example.carwithin

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.util.AtomicFile
import org.json.JSONObject
import java.io.File
import java.io.DataInputStream
import java.security.MessageDigest
import java.net.URI
import java.net.URL
import java.util.concurrent.Executors
import javax.net.ssl.HttpsURLConnection

internal data class NiuWidgetArt(
    val day: List<String> = emptyList(), val night: List<String> = emptyList(),
    val angled: List<String> = emptyList(), val angledNight: List<String> = emptyList(),
) {
    // Home keeps one perspective in both themes. Side views remain available to the widget.
    val homeImages: List<String> get() = (angled + angledNight).distinct()

    fun preferred(nightMode: Boolean): List<String> =
        (if (nightMode) angledNight + angled + night + day else angled + angledNight + day + night).distinct()

    companion object {
        fun parse(data: JSONObject): NiuWidgetArt {
            fun links(suffix: String, keys: List<String> = listOf("index_scooter_img", "list_scooter_img")) = keys.mapNotNull { key ->
                val raw = data.optString(key + suffix).trim()
                runCatching {
                    val uri = URI(if (raw.startsWith("//")) "https:$raw" else raw)
                    val host = uri.host?.lowercase() ?: return@mapNotNull null
                    if (uri.scheme?.lowercase() !in listOf("https", "http") || uri.userInfo != null || uri.port != -1 ||
                        listOf("niu.com", "niucache.com", "niu.net").none { host == it || host.endsWith(".$it") }
                    ) return@mapNotNull null
                    "https:" + uri.rawSchemeSpecificPart
                }.getOrNull()
            }.distinct()
            val angle = listOf("list_scooter_img")
            return NiuWidgetArt(links(""), links("_dark"), links("", angle), links("_dark", angle))
        }
    }
}

internal data class WidgetReading(val info: NiuKqiBatteryInfo, val time: Long) {
    fun fresh(now: Long) = now - time in 0 until LIFETIME
    companion object { const val LIFETIME = 900_000L }
}

// One atomic slot. The tag and the image must always be replaced together.
internal object NiuHomePortrait {
    fun owner(sn: String): ByteArray = MessageDigest.getInstance("SHA-256")
        .digest("niu.home.portrait.v1:$sn".toByteArray(Charsets.UTF_8))

    fun accepts(input: DataInputStream, owner: ByteArray?): Boolean {
        val tag = ByteArray(32)
        input.readFully(tag)
        return owner == null || tag.contentEquals(owner)
    }
}

// Never save raw identifiers, image URLs or video frames. Session generations reject late responses.
internal object VehicleWidgetData {
    private val worker = Executors.newSingleThreadExecutor()
    val artworkRevision = kotlinx.coroutines.flow.MutableStateFlow(0L)
    private var requestedGeneration: Long? = null
    private val downloader = Executors.newSingleThreadExecutor()
    @Volatile private var app: Context? = null
    @Volatile var reading: WidgetReading? = null
        private set
    fun install(context: Context) { app = context }

    private fun file(context: Context, dark: Boolean) =
        AtomicFile(File(context.noBackupFilesDir, if (dark) "vehicle-night-v2.png" else "vehicle-day-v2.png"))

    fun artwork(context: Context, dark: Boolean): Bitmap? {
        fun read(night: Boolean) = runCatching {
            file(context, night).openRead().use { BitmapFactory.decodeStream(it) }
        }.getOrNull()
        return if (dark) read(true) ?: read(false) else read(false)
    }

    private fun portrait(context: Context) = AtomicFile(File(context.cacheDir, "niu-home-selected-v1"))
    private fun legacy(context: Context) = File(context.cacheDir, "niu-home-last.png")

    private fun readPortrait(context: Context, owner: ByteArray?): Bitmap? = runCatching {
        DataInputStream(portrait(context).openRead()).use { input ->
            if (NiuHomePortrait.accepts(input, owner)) BitmapFactory.decodeStream(input) else null
        }
    }.getOrNull()

    suspend fun homeArtwork(context: Context, generation: Long): Bitmap? {
        val result = kotlinx.coroutines.CompletableDeferred<Bitmap?>()
        worker.execute {
            val image = runCatching {
                val owner = NiuDashCloud.portraitOwner(generation)
                if (generation != NiuDashCloud.currentGeneration) null
                else readPortrait(context, owner) ?: if (owner == null) BitmapFactory.decodeFile(legacy(context).path) else null
            }.getOrNull()
            result.complete(image)
        }
        return result.await()
    }

    private fun savePortrait(context: Context, owner: ByteArray, image: Bitmap, generation: Long) {
        val file = portrait(context)
        runCatching {
            val stream = file.startWrite()
            try {
                stream.write(owner)
                if (image.compress(Bitmap.CompressFormat.PNG, 100, stream) && generation == NiuDashCloud.currentGeneration) {
                    file.finishWrite(stream)
                    legacy(context).delete()
                } else file.failWrite(stream)
            } catch (e: Exception) {
                file.failWrite(stream)
                throw e
            }
        }
    }

    fun clear() {
        val context = app ?: return
        reading = null
        worker.execute {
            requestedGeneration = null
            File(context.noBackupFilesDir, "vehicle-night.png").delete()
            File(context.noBackupFilesDir, "vehicle-day.png").delete()
            file(context, false).delete()
            file(context, true).delete()
            artworkRevision.value++
            CarLifeWidget.refresh(context)
        }
    }

    fun battery(value: NiuKqiBatteryInfo, generation: Long) {
        val context = app ?: return
        worker.execute {
            if (generation != NiuDashCloud.currentGeneration) return@execute
            reading = WidgetReading(value, System.currentTimeMillis())
            CarLifeWidget.refresh(context)
        }
    }

    fun refresh(session: NiuKqiCloudSession, sn: String, selected: NiuWidgetArt? = null) {
        val context = app ?: return
        val generation = NiuDashCloud.currentGeneration
        worker.execute {
            if (generation != NiuDashCloud.currentGeneration) return@execute
            if (CarLifeWidget.installed(context) && System.currentTimeMillis() - (reading?.time ?: 0L) >= 300_000)
                NiuDashData.requestCloudRefresh()
            if (requestedGeneration == generation) return@execute
            val owner = NiuHomePortrait.owner(sn)
            if (!owner.contentEquals(NiuDashCloud.portraitOwner(generation))) return@execute
            requestedGeneration = generation
            val needHome = readPortrait(context, owner) == null
            val needWidget = !file(context, false).baseFile.exists()
            if (!needHome && !needWidget) return@execute
            downloader.execute download@{
                try {
                    if (generation != NiuDashCloud.currentGeneration) return@download
                    val links = selected?.takeIf { it.homeImages.isNotEmpty() } ?: NiuKqiCloud.widgetArt(session, sn)
                    val day = links.preferred(false)
                    val night = links.preferred(true)
                    // Reuse the first successful angled download for both surfaces.
                    val candidates = if (needWidget) day else links.homeImages
                    val loaded = fetch(candidates, generation)
                    if (loaded != null) {
                        worker.execute save@{
                            if (generation != NiuDashCloud.currentGeneration) return@save
                            if (needHome && loaded.first in links.homeImages) savePortrait(context, owner, loaded.second, generation)
                            if (needWidget) saveWidget(context, loaded.second, false)
                            artworkRevision.value++
                        }
                    }
                    if (needWidget && night.firstOrNull() != day.firstOrNull()) {
                        val dark = fetch(night, generation)?.second ?: return@download
                        worker.execute {
                            if (generation == NiuDashCloud.currentGeneration) saveWidget(context, dark, true)
                        }
                    }
                } finally {
                    worker.execute {
                        if (requestedGeneration == generation && (needHome && readPortrait(context, owner) == null ||
                                !file(context, false).baseFile.exists())) requestedGeneration = null
                    }
                }
            }
        }
    }

    private fun fetch(links: List<String>, generation: Long): Pair<String, Bitmap>? {
        for (url in links) {
            if (generation != NiuDashCloud.currentGeneration) return null
            val image = runCatching { download(url) }.getOrNull() ?: continue
            return url to image
        }
        return null
    }

    private fun saveWidget(context: Context, image: Bitmap, night: Boolean) {
        val target = file(context, night && file(context, false).baseFile.exists())
        runCatching {
            val stream = target.startWrite()
            if (runCatching { image.compress(Bitmap.CompressFormat.PNG, 100, stream) }.getOrDefault(false))
                target.finishWrite(stream) else target.failWrite(stream)
        }
        CarLifeWidget.refresh(context)
    }

    private fun download(url: String): Bitmap? {
        val conn = URL(url).openConnection() as HttpsURLConnection
        val bytes = try {
            conn.instanceFollowRedirects = false
            conn.connectTimeout = 4500
            conn.readTimeout = 6000
            conn.useCaches = false
            val limit = 6 * 1024 * 1024
            if (conn.responseCode != 200 || conn.contentLength > limit) return null
            conn.inputStream.use { input ->
                val output = java.io.ByteArrayOutputStream()
                val buffer = ByteArray(8192)
                while (true) {
                    val n = input.read(buffer)
                    if (n < 0) break
                    if (n + output.size() > limit) return null
                    output.write(buffer, 0, n)
                }
                output.toByteArray()
            }
        } finally { conn.disconnect() }
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
        if (options.outWidth !in 1..8192 || options.outHeight !in 1..8192) return null
        options.inJustDecodeBounds = false
        options.inSampleSize = 1
        while (maxOf(options.outWidth, options.outHeight) / options.inSampleSize > 800) options.inSampleSize *= 2
        val img = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options) ?: return null
        val row = IntArray(img.width)
        var left = img.width
        var right = -1
        var top = img.height
        var bottom = -1
        for (y in 0 until img.height) {
            img.getPixels(row, 0, img.width, 0, y, img.width, 1)
            for (x in row.indices) if ((row[x] ushr 24) > 12) {
                left = minOf(left, x)
                right = maxOf(right, x)
                top = minOf(top, y)
                bottom = maxOf(bottom, y)
            }
        }
        if (right <= left || bottom <= top) return null
        return Bitmap.createBitmap(img, left, top, right - left + 1, bottom - top + 1)
    }
}
