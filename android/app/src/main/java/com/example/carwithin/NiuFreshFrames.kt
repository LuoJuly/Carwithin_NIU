package com.example.carwithin

/** One encoder, one stream. Only discard complete access units before packetization. */
class NiuFreshFrames(private val enabled: Boolean) {
    var needsIdr = false
        private set
    var skipped = 0L
        private set
    private var waitingSince = 0L
    private var lastReport = -1L
    private var maxSource = -1L
    private var maxInput = 0L
    private var maxEncode = 0L
    private var maxWrite = 0L
    private var maxQueue = -1L

    fun accept(nowMs: Long, queuedMs: Long, completeIdr: Boolean): Boolean {
        if (!enabled) return true
        val stale = queuedMs >= 0 && nowMs - queuedMs > 350
        // An overloaded encoder must still be allowed to resync with a complete IDR.
        if (completeIdr && (!stale || (needsIdr && nowMs - waitingSince >= 1000))) {
            needsIdr = false
            return true
        }
        if (!needsIdr && !stale) return true
        if (!needsIdr) waitingSince = nowMs
        needsIdr = true
        skipped++
        return false
    }

    fun sourceReady(captureMs: Long) {
        maxSource = maxOf(maxSource, captureMs)
    }

    fun encoded(inputMs: Long, encodeMs: Long) {
        maxInput = maxOf(maxInput, inputMs)
        maxEncode = maxOf(maxEncode, encodeMs)
    }

    fun report(nowMs: Long, writeMs: Long, queue: Long, replyAge: Long): String? {
        maxWrite = maxOf(maxWrite, writeMs)
        maxQueue = maxOf(maxQueue, queue)
        if (lastReport < 0) lastReport = nowMs
        if (nowMs - lastReport < 10000) return null
        lastReport = nowMs
        val result = "NIU video maxInputMs=$maxInput maxEncodeMs=$maxEncode maxWriteMs=$maxWrite" +
            " maxCaptureMs=$maxSource maxQueuedBytes=$maxQueue skippedTotal=$skipped replyAgeMs=$replyAge"
        maxSource = -1
        maxInput = 0
        maxEncode = 0
        maxWrite = 0
        maxQueue = -1
        return result
    }
}
