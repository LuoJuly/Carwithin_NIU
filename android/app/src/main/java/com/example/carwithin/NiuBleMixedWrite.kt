package com.example.carwithin

import java.util.ArrayDeque

/**
 * Provider boundary for one already-authorized legacy navigation transfer. The provider
 * owns authentication, target selection and protected start/info control frames; this file
 * only builds validated JPEG data chunks and never invents a control payload or wire ACK.
 */
internal interface NiuBleMixedWriteProvider {
    /** Positive live BLE generation captured at authorization time. */
    val connectionId: Long
    /** Observed ATT MTU, never an estimate. */
    val mtu: Int
    /** 10 or 20. Version 21 stays on the existing acknowledged-only path. */
    val protocolVersion: Int
    /** Authorized one-byte navigation target. */
    val target: Int

    fun isReady(): Boolean

    /**
     * Handles protected legacy start/info controls through the provider's own authorized
     * writer. Returning false aborts the transfer before any JPEG data is queued.
     */
    fun beginTransfer(start: NiuBleFileEvent.TransferStart): Boolean

    /** Local abort only; must not write or manufacture a confirmation. */
    fun abortTransfer(reason: String)

    /** Ask the host to schedule [NiuBleController.requestAuthorizedNavigationWrite]. */
    fun wake()
}

/**
 * Reusable bridge between the semantic [NiuBleFileTransfer] and the controller's
 * single-flight GATT path.
 *
 * Worker thread: [send] queues validated legacy chunks and, for an acknowledged group tail,
 * waits only for the local write callback before returning so the caller can start the
 * business-ACK timeout afterwards. [receiveAck] then waits for the validated 20-byte legacy
 * notification.
 *
 * Main thread: [nextWrite] hands one frame to the controller and [onWriteCompleted] consumes
 * the local GATT callback. Neither method blocks. A notification that arrives while the
 * acknowledged tail is still in flight is buffered; it can never complete the tail by
 * itself. Wrong indexes, malformed frames, stale generations, timeout, cancellation and
 * write errors all fail closed and discard pending work.
 */
internal class NiuBleMixedWriteSession(
    private val provider: NiuBleMixedWriteProvider,
    private val queueCapacity: Int = 32,
    private val writeCompletionTimeoutMillis: Long = 4_000L,
    private val ackTimeoutMillis: Long = 1_000L,
    private val clockMillis: () -> Long = { System.nanoTime() / 1_000_000L },
) : NiuBleAuthorizedFileSession {
    private enum class State { IDLE, ACTIVE, FAILED, CANCELLED }

    private data class PendingWrite(
        val index: Int,
        val frame: ByteArray,
        val mode: NiuBleWriteMode,
        val isTail: Boolean,
    ) {
        fun navigationWrite() = NiuBleNavigationWrite(frame.copyOf(), mode)
    }

    private val lock = java.lang.Object()
    private val queue = ArrayDeque<PendingWrite>()
    private val sentIndexes = mutableSetOf<Int>()

    private var state = State.IDLE
    private var totalChunks = 0
    private var payloadBudget = 0
    private var groupSize = 0
    private var expectedTailIndex = -1
    private var inFlight: PendingWrite? = null
    private var tailInFlight = false
    private var tailCompleted = false
    private var ackDeadline = -1L
    private var earlyAck: NiuBleFileAck? = null
    private var deliveredAck: NiuBleFileAck? = null
    private var lastError: String? = null

    override val connectionId: Long get() = provider.connectionId
    override val mtu: Int get() = provider.mtu
    override val protocolVersion: Int get() = provider.protocolVersion
    override val supportsMixedLegacyWrites: Boolean get() = true

    override val ready: Boolean
        get() = synchronized(lock) {
            // IDLE is the attachable state before the first TransferStart; FAILED and
            // CANCELLED stay unavailable until the provider replaces the session.
            (state == State.IDLE || state == State.ACTIVE) && providerReadyLocked()
        }

    /** Last local reject reason; kept for focused tests only. */
    val lastAckError: String?
        get() = synchronized(lock) { lastError }

    /** Bounded queue depth used to prove backpressure without exposing frames. */
    val queuedWrites: Int
        get() = synchronized(lock) { queue.size }

    /** True only while a matching ACK arrived before the tail write callback. */
    internal val hasBufferedEarlyAck: Boolean
        get() = synchronized(lock) { earlyAck != null }

    /** True only after the acknowledged tail write callback succeeded. */
    internal val isTailCompleted: Boolean
        get() = synchronized(lock) { tailCompleted }

    /** One already-authorized legacy transfer at a time; a completed transfer may restart. */
    override fun send(event: NiuBleFileEvent): Boolean = when (event) {
        is NiuBleFileEvent.TransferStart -> begin(event)
        is NiuBleFileEvent.DataChunk -> enqueue(event)
        // The mixed path never sends a synthetic legacy confirmation write.
        is NiuBleFileEvent.ConfirmRequest -> false
    }

    private fun begin(start: NiuBleFileEvent.TransferStart): Boolean {
        if (provider.protocolVersion !in setOf(10, 20)) return false
        if (provider.target !in 0..0xFF) return false
        if (provider.mtu !in 23..517) return false
        if (start.chunkCount <= 0 || start.payloadBudget <= 0 || start.groupSize <= 0) return false
        if (start.payloadBudget > NiuBleLegacyMaxPayload) return false
        if (start.totalBytes <= 0) return false
        if (start.chunkCount != niuBleChunkCount(start.totalBytes, start.payloadBudget)) return false
        if (niuBleNavigationFileInfo(start.metadata, start.totalBytes) == null) return false
        synchronized(lock) {
            if (inFlight != null || queue.isNotEmpty()) return false
            state = State.ACTIVE
            totalChunks = start.chunkCount
            payloadBudget = start.payloadBudget
            groupSize = start.groupSize
            sentIndexes.clear()
            expectedTailIndex = -1
            tailInFlight = false
            tailCompleted = false
            ackDeadline = -1L
            earlyAck = null
            deliveredAck = null
            lastError = null
        }
        val accepted = try {
            provider.beginTransfer(start)
        } catch (_: RuntimeException) {
            false
        }
        if (!accepted) {
            fail("受保护的控制帧启动失败")
            return false
        }
        return true
    }

    private fun enqueue(chunk: NiuBleFileEvent.DataChunk): Boolean {
        var isTail = false
        var enqueued = false
        var failure: String? = null
        synchronized(lock) {
            if (state != State.ACTIVE || !providerReadyLocked()) return false
            if (chunk.index !in 0 until totalChunks) return false
            if (chunk.payload.isEmpty() || chunk.payload.size > payloadBudget) return false
            if (chunk.payload.size > NiuBleLegacyMaxPayload) return false
            val groupStart = (chunk.index / groupSize) * groupSize
            val groupEnd = minOf(groupStart + groupSize - 1, totalChunks - 1)
            isTail = chunk.index == groupEnd
            if (chunk.index == groupStart) {
                // Drop any stale notification from the previous group before the new tail
                // is even on the wire.
                expectedTailIndex = -1
                tailInFlight = false
                tailCompleted = false
                ackDeadline = -1L
                earlyAck = null
                deliveredAck = null
            }
            val retransmit = !sentIndexes.add(chunk.index)
            val frame = NiuBleImageFrame.chunk(
                version = protocolVersion,
                target = provider.target,
                index = chunk.index,
                retransmit = retransmit,
                payload = chunk.payload,
            ) ?: return false
            if (!niuBleIsValidatedLegacyChunk(frame)) return false
            val requestedMode = if (isTail) NiuBleWriteMode.ACKNOWLEDGED else chunk.writeMode
            val mode = niuBleAuthorizedWriteMode(
                requested = requestedMode,
                protocolVersion = protocolVersion,
                supportsNoResponse = true,
                frame = frame,
            )
            val deadline = clockMillis() + writeCompletionTimeoutMillis
            while (queue.size >= queueCapacity && state == State.ACTIVE) {
                val remaining = deadline - clockMillis()
                if (remaining <= 0L) {
                    failLocked("写入队列已满")
                    break
                }
                waitLocked(remaining)
            }
            if (state == State.ACTIVE) {
                queue.addLast(PendingWrite(chunk.index, frame, mode, isTail))
                if (isTail) expectedTailIndex = chunk.index
                enqueued = true
            } else {
                failure = lastError
            }
        }
        if (!enqueued) {
            failure?.let { runCatching { provider.abortTransfer(it) } }
            return false
        }
        runCatching { provider.wake() }
        if (!isTail) return synchronized(lock) { state == State.ACTIVE }
        // The acknowledged tail write must complete first; only then may the caller start
        // the business-ACK deadline. A notification that arrived earlier stays buffered.
        val completed = awaitTailCompletion()
        if (!completed) {
            val reason = synchronized(lock) { lastError } ?: "组尾写入失败"
            runCatching { provider.abortTransfer(reason) }
        }
        return completed
    }

    private fun awaitTailCompletion(): Boolean {
        synchronized(lock) {
            val deadline = clockMillis() + writeCompletionTimeoutMillis
            while (state == State.ACTIVE && !tailCompleted) {
                val remaining = deadline - clockMillis()
                if (remaining <= 0L) {
                    failLocked("组尾写入超时")
                    return false
                }
                waitLocked(remaining)
            }
            return state == State.ACTIVE && tailCompleted
        }
    }

    override fun nextWrite(): NiuBleNavigationWrite? = synchronized(lock) {
        if (state != State.ACTIVE || !providerReadyLocked() || inFlight != null) return null
        val next = queue.pollFirst() ?: return null
        inFlight = next
        if (next.isTail) {
            tailInFlight = true
            tailCompleted = false
            ackDeadline = -1L
        }
        next.navigationWrite()
    }

    override fun nextEncodedFrame(): ByteArray? = nextWrite()?.frame

    override fun onWriteCompleted(mode: NiuBleWriteMode, success: Boolean) {
        var failure: String? = null
        synchronized(lock) {
            val current = inFlight ?: return
            // A late or foreign callback must not complete the current write. An
            // acknowledged callback for a requested no-response frame is the safe fallback
            // and still belongs to this write; the reverse is never accepted.
            val sameWrite = current.mode == mode ||
                (current.mode == NiuBleWriteMode.NO_RESPONSE &&
                    mode == NiuBleWriteMode.ACKNOWLEDGED)
            if (!sameWrite) return
            inFlight = null
            if (!success) {
                failure = "写入失败"
                failLocked("写入失败")
            } else if (current.isTail) {
                tailInFlight = false
                tailCompleted = true
                ackDeadline = clockMillis() + ackTimeoutMillis
                earlyAck?.let {
                    earlyAck = null
                    deliveredAck = it
                }
            }
            lock.notifyAll()
        }
        if (failure != null) {
            runCatching { provider.abortTransfer(failure) }
        } else {
            runCatching { provider.wake() }
        }
    }

    override fun onNotification(payload: ByteArray) {
        onNotificationForGeneration(payload, provider.connectionId)
    }

    /**
     * Returns true only for a structurally valid, matching legacy chunk ACK from the live
     * generation. Early notifications are buffered only while the tail write is in flight;
     * after completion they are delivered within the armed deadline.
     */
    internal fun onNotificationForGeneration(payload: ByteArray, generation: Long): Boolean {
        synchronized(lock) {
            if (generation != connectionId || state != State.ACTIVE) return false
            if (!providerReadyLocked()) return false
            val expected = expectedTailIndex
            if (expected < 0 || groupSize <= 0) return false
            if (!tailInFlight && !tailCompleted) return false
            if (tailCompleted && ackDeadline >= 0L && clockMillis() > ackDeadline) return false
            if (tailCompleted && deliveredAck != null) return false
            val groupStart = (expected / groupSize) * groupSize
            return when (val decoded = niuBleDecodeLegacyChunkAck(
                frame = payload,
                connectionId = connectionId,
                expectedThroughIndex = expected,
                groupStart = groupStart,
            )) {
                is NiuBleInnerAckResult.Rejected -> {
                    lastError = decoded.reason
                    false
                }
                is NiuBleInnerAckResult.Accepted -> {
                    if (tailCompleted) {
                        deliveredAck = decoded.ack
                    } else if (earlyAck == null) {
                        earlyAck = decoded.ack
                    }
                    lock.notifyAll()
                    true
                }
            }
        }
    }

    override fun receiveAck(timeoutMillis: Long): NiuBleFileAck? {
        synchronized(lock) {
            deliveredAck?.let {
                deliveredAck = null
                return it
            }
            if (state != State.ACTIVE) return null
            if (!tailCompleted) {
                val deadline = clockMillis() + writeCompletionTimeoutMillis
                while (state == State.ACTIVE && !tailCompleted) {
                    val remaining = deadline - clockMillis()
                    if (remaining <= 0L) return null
                    waitLocked(remaining)
                }
            }
            if (state != State.ACTIVE || !tailCompleted) return null
            deliveredAck?.let {
                deliveredAck = null
                return it
            }
            val start = clockMillis()
            val completionDeadline = start + timeoutMillis.coerceAtLeast(0L)
            val armedDeadline = if (ackDeadline >= 0L) ackDeadline else completionDeadline
            val deadline = minOf(completionDeadline, armedDeadline)
            while (state == State.ACTIVE) {
                deliveredAck?.let {
                    deliveredAck = null
                    return it
                }
                val remaining = deadline - clockMillis()
                if (remaining <= 0L) break
                waitLocked(remaining)
            }
            // Timeout or cancellation drops any buffered early ACK.
            earlyAck = null
            if (state == State.ACTIVE) lastError = "确认超时"
            return null
        }
    }

    override fun isBoundTo(connectionGeneration: Long): Boolean =
        connectionGeneration == connectionId && ready

    override fun isReady(): Boolean = ready

    /** Explicit local cancellation from the host or a disconnected provider. */
    fun cancel(reason: String = "已取消") {
        synchronized(lock) {
            if (state == State.ACTIVE) state = State.CANCELLED
            queue.clear()
            inFlight = null
            expectedTailIndex = -1
            tailInFlight = false
            tailCompleted = false
            ackDeadline = -1L
            earlyAck = null
            deliveredAck = null
            lastError = reason
            lock.notifyAll()
        }
        runCatching { provider.abortTransfer(reason) }
    }

    private fun fail(reason: String) {
        synchronized(lock) { failLocked(reason) }
        runCatching { provider.abortTransfer(reason) }
    }

    private fun failLocked(reason: String) {
        if (state == State.ACTIVE) state = State.FAILED
        lastError = reason
        queue.clear()
        inFlight = null
        expectedTailIndex = -1
        tailInFlight = false
        tailCompleted = false
        ackDeadline = -1L
        earlyAck = null
        deliveredAck = null
        lock.notifyAll()
    }

    private fun providerReadyLocked(): Boolean = try {
        provider.isReady()
    } catch (_: RuntimeException) {
        false
    }

    private fun waitLocked(millis: Long) {
        try {
            lock.wait(millis)
        } catch (_: InterruptedException) {
            Thread.currentThread().interrupt()
            failLocked("等待被中断")
        }
    }
}

/**
 * Structural validation for one legacy 10/20 normal JPEG chunk (command 04). Retransmit
 * chunks (05) are deliberately rejected here so they can never become no-response writes.
 */
internal fun niuBleIsValidatedLegacyJpegChunk(frame: ByteArray): Boolean =
    niuBleIsValidatedLegacyChunk(frame) && (frame[0].toInt() and 0xFF) == 0x04

/** Shared framing check for legacy JPEG chunks used before any authorized write. */
internal fun niuBleIsValidatedLegacyChunk(frame: ByteArray): Boolean {
    if (frame.size < 9 || frame.size > NiuBleImageFrame.MAX_FRAME_BYTES) return false
    val command = frame[0].toInt() and 0xFF
    if (command != 0x04 && command != 0x05) return false
    val index = ((frame[1].toLong() and 0xFF) shl 24) or
        ((frame[2].toLong() and 0xFF) shl 16) or
        ((frame[3].toLong() and 0xFF) shl 8) or
        (frame[4].toLong() and 0xFF)
    if (index !in 0L..NiuBleImageFrame.MAX_INDEX.toLong()) return false
    val length = ((frame[5].toInt() and 0xFF) shl 8) or (frame[6].toInt() and 0xFF)
    if (length !in 1..NiuBleLegacyMaxPayload) return false
    if (frame.size != 8 + length) return false
    val actual = niuBleAdditiveChecksum(frame, frame.size - 1)
    return actual == frame[frame.size - 1]
}
