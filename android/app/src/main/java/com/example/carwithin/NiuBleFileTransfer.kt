package com.example.carwithin

/**
 * Semantic file events. No raw radio framing, credentials or vehicle commands are
 * defined here; an authorized transport would map these to its own verified protocol.
 */
internal sealed interface NiuBleFileEvent {
    data class TransferStart(
        val metadata: ByteArray,
        val totalBytes: Int,
        val chunkCount: Int,
        val payloadBudget: Int,
        val groupSize: Int,
    ) : NiuBleFileEvent

    data class DataChunk(val index: Int, val payload: ByteArray) : NiuBleFileEvent

    data class ConfirmRequest(val throughIndex: Int) : NiuBleFileEvent
}

internal data class NiuBleFileAck(
    val connectionId: Long,
    val throughIndex: Int,
    val missing: List<Int>,
)

/**
 * Optional explicitly supplied ready session. The engine only accepts semantic events;
 * this repository has no physical implementation of this interface.
 */
internal interface NiuBleFileSession {
    val connectionId: Long
    val ready: Boolean
    val mtu: Int
    val protocolVersion: Int
    fun send(event: NiuBleFileEvent): Boolean

    /**
     * Must return null after a bounded wait of at most [timeoutMillis]; implementations
     * must never block indefinitely. Tests may return immediately.
     */
    fun receiveAck(timeoutMillis: Long): NiuBleFileAck?
}

internal data class NiuBleTransferResult(
    val success: Boolean,
    val bytes: Int,
    val chunks: Int,
    val ackGroups: Int,
    val retransmits: Int,
    val integrity: Boolean,
    val reason: String? = null,
    val skipped: Boolean = false,
)

/**
 * Bounded semantic sender. It checks readiness/identity before every step, validates
 * every ACK, resends only the receiver-reported missing list (up to six indices), and
 * requires an independent reassembly check before success.
 */
internal object NiuBleFileTransfer {
    const val MAX_CHUNKS = 0xFFFF
    const val MAX_MISSING = 6
    const val MAX_RETRANSMIT_ROUNDS = 3
    const val ACK_ATTEMPTS = 3
    const val ACK_TIMEOUT_MILLIS = 1_000L

    fun transfer(
        file: ByteArray,
        settings: NiuBleSettings,
        session: NiuBleFileSession,
        isCancelled: () -> Boolean = { false },
        verifyReassembled: (() -> Boolean)? = null,
    ): NiuBleTransferResult {
        if (file.isEmpty()) return failure("图片为空")
        if (isCancelled()) return failure("传输已取消")
        settings.validationMessage()?.let { return failure("设置无效：$it") }
        val sessionMtu = session.mtu
        val sessionVersion = session.protocolVersion
        if (sessionMtu !in 23..517) return failure("会话 MTU 无效")
        if (sessionVersion !in setOf(10, 20, 21)) return failure("会话协议版本无效")
        if (file.size < settings.minImageBytes) {
            return failure("低于最小图片长度 ${settings.minImageBytes} 字节，已跳过", skipped = true)
        }
        if (!session.ready) return failure("文件会话未就绪")
        val connectionId = session.connectionId
        val mtu = sessionMtu
        val version = sessionVersion
        val calculated = niuBlePayloadBudget(mtu, version)
        val budget = if (settings.payloadLimit > 0) {
            minOf(settings.payloadLimit, calculated)
        } else {
            calculated
        }
        if (budget <= 0) return failure("有效载荷预算无效")
        if (settings.ackGroupSize <= 0) return failure("确认组大小无效")
        val chunks = niuBleChunkCount(file.size, budget)
        if (chunks <= 0 || chunks > MAX_CHUNKS) return failure("分片数超出上限")

        fun valid() = session.ready &&
            session.connectionId == connectionId &&
            session.mtu == mtu &&
            session.protocolVersion == version

        fun payload(index: Int): ByteArray {
            val start = index * budget
            val end = minOf(start + budget, file.size)
            return file.copyOfRange(start, end)
        }

        fun requestAck(through: Int): NiuBleFileAck? {
            repeat(ACK_ATTEMPTS) {
                if (isCancelled()) return null
                if (!valid()) return null
                if (!session.send(NiuBleFileEvent.ConfirmRequest(through))) return null
                val ack = session.receiveAck(ACK_TIMEOUT_MILLIS) ?: return@repeat
                return ack
            }
            return null
        }

        val metadata = niuBleMetadata(
            width = settings.imageWidth,
            height = settings.imageHeight,
            length = file.size,
        )
        if (!session.send(
                NiuBleFileEvent.TransferStart(
                    metadata = metadata,
                    totalBytes = file.size,
                    chunkCount = chunks,
                    payloadBudget = budget,
                    groupSize = settings.ackGroupSize,
                ),
            )
        ) return failure("发送传输开始失败")

        var ackGroups = 0
        var retransmits = 0
        var index = 0
        while (index < chunks) {
            if (isCancelled()) return failure("传输已取消")
            if (!valid()) return failure("文件会话已断开或身份变化")
            val groupStart = index
            val groupEnd = minOf(index + settings.ackGroupSize - 1, chunks - 1)
            for (part in groupStart..groupEnd) {
                if (isCancelled()) return failure("传输已取消")
                if (!valid()) return failure("文件会话已断开或身份变化")
                if (!session.send(NiuBleFileEvent.DataChunk(part, payload(part)))) {
                    return failure("发送分片失败")
                }
            }

            if (isCancelled()) return failure("传输已取消")
            var ack = requestAck(groupEnd) ?: return failure("等待确认超时")
            if (!valid()) return failure("文件会话已断开或身份变化")
            ackGroups++
            ackError(ack, connectionId, groupEnd, groupStart, groupEnd)?.let { return failure(it) }
            var missing = ack.missing
            var rounds = 0
            while (missing.isNotEmpty()) {
                if (rounds++ >= MAX_RETRANSMIT_ROUNDS) return failure("重传后仍有缺片")
                for (part in missing) {
                    if (isCancelled()) return failure("传输已取消")
                    if (!valid()) return failure("文件会话已断开或身份变化")
                    if (!session.send(NiuBleFileEvent.DataChunk(part, payload(part)))) {
                        return failure("重传分片失败")
                    }
                    retransmits++
                }
                if (isCancelled()) return failure("传输已取消")
                ack = requestAck(groupEnd) ?: return failure("重传确认超时")
                if (!valid()) return failure("文件会话已断开或身份变化")
                ackError(ack, connectionId, groupEnd, groupStart, groupEnd)?.let { return failure(it) }
                missing = ack.missing
            }
            if (!valid()) return failure("文件会话已断开或身份变化")
            index = groupEnd + 1
        }

        if (isCancelled()) return failure("传输已取消")
        if (!valid()) return failure("文件会话已断开或身份变化")
        val checkedIntegrity = verifyReassembled?.invoke()
        if (checkedIntegrity == false) return failure("独立重组与原始 JPEG 不一致")
        if (!valid()) return failure("文件会话已断开或身份变化")
        val integrity = checkedIntegrity == true
        return NiuBleTransferResult(
            success = true,
            bytes = file.size,
            chunks = chunks,
            ackGroups = ackGroups,
            retransmits = retransmits,
            integrity = integrity,
        )
    }

    private fun ackError(
        ack: NiuBleFileAck,
        connectionId: Long,
        through: Int,
        groupStart: Int,
        groupEnd: Int,
    ): String? {
        if (ack.connectionId != connectionId) return "确认来自其他连接"
        if (ack.throughIndex != through) return "确认索引越界"
        if (ack.missing.size > MAX_MISSING) return "缺片列表超过 $MAX_MISSING 片"
        if (ack.missing.distinct().size != ack.missing.size) return "缺片列表重复"
        if (ack.missing.any { it !in groupStart..groupEnd }) return "缺片索引越界"
        return null
    }

    private fun failure(reason: String, skipped: Boolean = false) = NiuBleTransferResult(
        success = false,
        bytes = 0,
        chunks = 0,
        ackGroups = 0,
        retransmits = 0,
        integrity = false,
        reason = reason,
        skipped = skipped,
    )
}

/**
 * Independent in-process receiver used only for the offline test button. It consolidates
 * fragments separately from the sender and can drop exactly one chunk once to exercise
 * bounded selective retransmission. It never touches Bluetooth or the network.
 */
internal class NiuBleLocalLoopbackSession(
    override val mtu: Int,
    override val protocolVersion: Int,
    override val connectionId: Long = 1L,
    private val dropOneChunk: Boolean = false,
) : NiuBleFileSession {
    override var ready: Boolean = true
        private set
    private var totalBytes = 0
    private var chunkCount = 0
    private var payloadBudget = 0
    private var groupSize = 0
    private var metadata: ByteArray? = null
    private var pendingAck: NiuBleFileAck? = null
    private var dropPending = dropOneChunk
    private val chunks = linkedMapOf<Int, ByteArray>()
    var simulatedLosses: Int = 0
        private set

    val transferMetadata: ByteArray? get() = metadata?.copyOf()

    override fun send(event: NiuBleFileEvent): Boolean {
        if (!ready) return false
        when (event) {
            is NiuBleFileEvent.TransferStart -> {
                metadata = event.metadata.copyOf()
                totalBytes = event.totalBytes
                chunkCount = event.chunkCount
                payloadBudget = event.payloadBudget
                groupSize = event.groupSize
                chunks.clear()
                pendingAck = null
            }
            is NiuBleFileEvent.DataChunk -> {
                if (dropPending) {
                    dropPending = false
                    simulatedLosses++
                } else if (event.index in 0 until chunkCount &&
                    event.payload.isNotEmpty() &&
                    event.payload.size <= payloadBudget
                ) {
                    chunks[event.index] = event.payload.copyOf()
                }
            }
            is NiuBleFileEvent.ConfirmRequest -> {
                pendingAck = if (event.throughIndex in 0 until chunkCount) {
                    NiuBleFileAck(
                        connectionId = connectionId,
                        throughIndex = event.throughIndex,
                        missing = (0..event.throughIndex).filter { !chunks.containsKey(it) },
                    )
                } else {
                    null
                }
            }
        }
        return ready
    }

    override fun receiveAck(timeoutMillis: Long): NiuBleFileAck? =
        pendingAck.also { pendingAck = null }

    fun disconnect() {
        ready = false
    }

    /** Reassembles independently from the stored fragments, or returns null if incomplete. */
    fun assembledBytes(): ByteArray? {
        if (totalBytes <= 0 || chunkCount <= 0 || groupSize <= 0) return null
        if (chunks.size != chunkCount) return null
        val output = ByteArray(totalBytes)
        var offset = 0
        for (index in 0 until chunkCount) {
            val part = chunks[index] ?: return null
            if (offset + part.size > output.size) return null
            part.copyInto(output, offset)
            offset += part.size
        }
        return if (offset == totalBytes) output else null
    }
}
