package com.example.carwithin

import java.util.ArrayDeque
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit

/**
 * Provider boundary for one already-authorized legacy navigation transfer. The provider
 * owns authentication, target selection and protected start/info control frames; this file
 * only builds validated JPEG data chunks and never invents a control payload or wire ACK.
 */
internal interface NiuBleMixedWriteProvider {
    val navigationModule: NiuBleNavigationModule? get() = null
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
    ackTimeoutMillis: Long? = null,
    private val clockMillis: () -> Long = { System.nanoTime() / 1_000_000L },
    private val unixSeconds: () -> Long = { System.currentTimeMillis() / 1_000L },
    private val localHourMinute: () -> Pair<Int, Int> = {
        val calendar = java.util.Calendar.getInstance()
        calendar.get(java.util.Calendar.HOUR_OF_DAY) to calendar.get(java.util.Calendar.MINUTE)
    },
    private val compatClockEnabled: Boolean = true,
) : NiuBleAuthorizedFileSession {
    private enum class State { IDLE, ACTIVE, FAILED, CANCELLED }

    private data class PendingWrite(
        val index: Int,
        val frame: ByteArray,
        val mode: NiuBleWriteMode,
        val isTail: Boolean,
        val isTargetedRetry: Boolean = false,
    ) {
        fun navigationWrite() = NiuBleNavigationWrite(frame.copyOf(), mode)
    }

    private enum class CompatKind { INIT, OVERLAY, PHOTO_START, PHOTO_INFO, PHOTO_CHUNK }

    private data class CompatInFlight(
        val kind: CompatKind,
        val requestedMode: NiuBleWriteMode,
        val stage: String,
        val initIndex: Int = -1,
        val overlayFrame: Int = -1,
        val chunkIndex: Int = -1,
        val startedAt: Long = 0L,
    )

    private data class CompatPhotoJob(
        val id: Long,
        val file: ByteArray,
        val settings: NiuBleSettings,
        val startEvent: NiuBleFileEvent.TransferStart,
        val startFrame: ByteArray,
        val infoFrame: ByteArray,
        val chunkFrames: List<ByteArray>,
        val chunkCount: Int,
        val payloadBudget: Int,
        val persistent: Boolean,
        val userIntervalMs: Long,
        val submittedAt: Long,
    )

    private data class CompatOverlayBatch(val hour: Int, val minute: Int, val dueAt: Long)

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
    private var retryExpectedIndex = -1
    private var retryExpectedCommand = 0
    private var retryInFlight = false
    private var retryCompleted = false
    private var retryDeadline = -1L
    private var retryEarlyAck: NiuBleFileAck? = null
    private var retryDeliveredAck: NiuBleFileAck? = null
    private var lastError: String? = null

    override val connectionId: Long get() = provider.connectionId
    override val mtu: Int get() = provider.mtu
    override val protocolVersion: Int get() = provider.protocolVersion
    private val module = provider.navigationModule
    private val boundId = provider.connectionId
    private val boundMtu = provider.mtu
    private val boundTarget = provider.target
    private val boundVersion = provider.protocolVersion
    private val v21Photo = boundVersion == 21 && module?.supportsV21 == true
    private val ackTimeoutMillis = ackTimeoutMillis ?: if (v21Photo)
        NiuBleFileTransfer.V21_ACK_TIMEOUT_MILLIS else NiuBleFileTransfer.ACK_TIMEOUT_MILLIS
    override val checksumCapability = module?.checksum
    override val navigationTaskMtu = module?.taskMtu
    override val supportsGroupTailBusinessAcks get() = protocolVersion == 21 && module?.supportsV21 == true
    override val supportsMixedLegacyWrites get() = protocolVersion in setOf(10, 20)
    private val startup = NiuPhotoStartup(boundId, clockMillis)
    private var lastBaudNote: String? = null
    private var control = 0
    private var controlWritten = false
    private var controlAccepted = false
    private var unmatchedReply = false
    private var photoLog: NiuBleDiagnosticLog? = null
    private var navigationPrepared = false
    private var preparation: NiuWindPhotoChannel.Preparation? = null
    private fun controlLabel(child: Int) = preparation?.label ?: if (child == 1) "开始传输" else "图片信息"
    private var starting = false
    internal val hasControlModule get() = module != null
    internal val usesWindChannel get() = module is NiuWindPhotoChannel
    internal val synchronizingBaudRate get() = module?.synchronizingBaudRate == true

    // Called only on the file worker. Never hold the BLE lock while invoking the adapter.
    internal fun awaitPhotoPreparation(cancelled: () -> Boolean, report: (String) -> Unit): String? {
        val codec = module ?: return null
        fun stop(reason: String): String {
            startup.cancelBaud()
            return reason
        }
        val deadline = System.nanoTime() + minOf(writeCompletionTimeoutMillis, 4000L) * 1_000_000L
        var last: String? = null
        while (true) {
            if (cancelled() || Thread.currentThread().isInterrupted) return stop("图片准备已取消")
            if (!ready) return stop("车辆授权会话已变化")
            if (last != null && System.nanoTime() >= deadline) return stop("$last 超时，未发送图片")
            val reason = try {
                startup.blocked(codec, request = true) ?: run {
                    if (!ready) return stop("车辆授权会话已变化")
                    if (lastBaudNote != startup.baudNote) {
                        lastBaudNote = startup.baudNote
                        report(startup.baudNote)
                    }
                    return null
                }
            } catch (_: RuntimeException) { return stop("导航准备失败，请重新连接") }
            if (reason != last) report(reason)
            last = reason
            if (!startup.waiting) return stop(reason)
            try { Thread.sleep(40) } catch (_: InterruptedException) {
                Thread.currentThread().interrupt()
                return stop("图片准备已取消")
            }
        }
    }
    // Only live handoffs install a recorder. Loopback and previews never write device evidence.
    internal var onFirstPhotoConfirmed: (() -> Unit)? = null
    internal fun photoRefusal(): String = synchronized(lock) {
        when {
            photoReserved || starting -> NiuBlePhotoPolicy.BUSY
            lastError != null -> lastError!!
            module is NiuWindPhotoChannel -> {
                val current = NiuKqiCredentialVault.current()
                val detail = NiuBlePhotoPolicy.diagnostic(current, module.boundContext)
                    ?: NiuBlePhotoPolicy.DIAGNOSTIC_CHANNEL_NOT_READY
                NiuBleDiagnosticLog.shared().record(detail)
                NiuBlePhotoPolicy.blocked(current, module.boundContext)
                    ?: NiuBlePhotoPolicy.AUTH_CHANGED
            }
            else -> "图片通道未就绪，请检查连接和授权。"
        }
    }
    private var photoReserved = false
    private var photoTimedOut = false
    private var photoStartedAt: Long? = null
    // Reserve one extra reply window per v21 image, never per chunk/group.
    private var photoBudgetMillis = 4_000L

    // Explicit NXT2 Citi/Sport 2026 v21 only: phone-side pacing handed in by the worker.
    private var nxt2Pacing: NiuBleNxt2PhotoPacing? = null
    private var nxt2Cancelled: () -> Boolean = { false }
    private var nxt2FirstPhotoPending = true

    // Session-scoped NXT Play BLE20 compatibility state. Only explicit selected model
    // PLAY + authorized protocol 20 enters this path; the normal state machine above is
    // left untouched for every other model and protocol.
    private var compatModel: NiuPhotoModel? = null
    private var compatActive = false
    private var compatStartedAt = -1L
    private var compatInitSpecs: List<NiuBlePlayCompat.FrameSpec>? = null
    private var compatInitNext = 0
    private var compatNextOverlayAt = -1L
    private val compatOverlayQueue = ArrayDeque<CompatOverlayBatch>()
    private var compatOverlayActive: CompatOverlayBatch? = null
    private var compatOverlayFrame = 0
    private var compatPhoto: CompatPhotoJob? = null
    private var compatPhotoStartedAt = -1L
    private var compatPhotoFrame = 0
    private var compatLastChunkAt = -1L
    private var compatLastPhotoStartedAt = -1L
    private var compatLastPhotoChunkCount = 0
    private var compatLastPhotoUserIntervalMs = 0L
    private var compatSentChunks = 0
    private var compatLastConfirmedThrough = -1
    private var compatAckGroups = 0
    private var compatInFlight: CompatInFlight? = null
    private var compatWriteDeadline = -1L
    private var compatFailed = false
    private var compatResultId = -1L
    private var compatResult: NiuPlayCompatResult? = null
    private var compatJobSequence = 0L
    private var compatWakeFuture: ScheduledFuture<*>? = null

    private fun compatShouldUse(model: NiuPhotoModel?): Boolean =
        NiuBlePlayCompat.supports(model, protocolVersion) && usesWindChannel && module != null

    internal fun configurePlayCompatModel(model: NiuPhotoModel?) {
        var wake = false
        synchronized(lock) {
            if (compatModel != null && compatModel != model) {
                val job = compatPhoto
                if (job != null) {
                    compatResultId = job.id
                    compatResult = NiuPlayCompatResult(
                        success = false,
                        cancelled = true,
                        byteCount = job.file.size,
                        chunks = job.chunkCount,
                        writtenChunks = compatSentChunks,
                        ackGroups = compatAckGroups,
                        businessConfirmed = false,
                        stage = "车型切换",
                        reason = "车型配置已变化，已取消兼容发送",
                    )
                }
                endCompatTimelineLocked()
                wake = true
            }
            compatModel = model
            if (!compatShouldUse(model) && (compatActive || compatPhoto != null || compatInFlight != null)) {
                val job = compatPhoto
                if (job != null) {
                    compatResultId = job.id
                    compatResult = NiuPlayCompatResult(
                        success = false,
                        cancelled = true,
                        byteCount = job.file.size,
                        chunks = job.chunkCount,
                        writtenChunks = compatSentChunks,
                        ackGroups = compatAckGroups,
                        businessConfirmed = false,
                        stage = "车型切换",
                        reason = "车型配置已变化，已取消兼容发送",
                    )
                }
                endCompatTimelineLocked()
                wake = true
            }
        }
        if (wake) runCatching { provider.wake() }
    }

    internal fun endPlayCompatSession(reason: String = "投屏会话结束") {
        synchronized(lock) {
            nxt2FirstPhotoPending = true
            if (compatActive || compatPhoto != null || compatInFlight != null || compatOverlayActive != null ||
                compatOverlayQueue.isNotEmpty()
            ) {
                val job = compatPhoto
                if (job != null) {
                    compatResultId = job.id
                    compatResult = NiuPlayCompatResult(
                        success = false,
                        cancelled = true,
                        byteCount = job.file.size,
                        chunks = job.chunkCount,
                        writtenChunks = compatSentChunks,
                        ackGroups = compatAckGroups,
                        businessConfirmed = false,
                        stage = "停止",
                        reason = reason,
                    )
                }
                endCompatTimelineLocked()
                lock.notifyAll()
            }
        }
    }

    private fun endCompatTimelineLocked() {
        compatActive = false
        compatInitSpecs = null
        compatInitNext = 0
        compatNextOverlayAt = -1L
        compatOverlayQueue.clear()
        compatOverlayActive = null
        compatOverlayFrame = 0
        compatPhoto = null
        compatPhotoStartedAt = -1L
        compatPhotoFrame = 0
        compatLastChunkAt = -1L
        compatLastPhotoStartedAt = -1L
        compatLastPhotoChunkCount = 0
        compatLastPhotoUserIntervalMs = 0L
        compatSentChunks = 0
        compatLastConfirmedThrough = -1
        compatAckGroups = 0
        compatInFlight = null
        compatWriteDeadline = -1L
        compatWakeFuture?.cancel(false)
        compatWakeFuture = null
        if (state == State.ACTIVE) state = State.IDLE
        lock.notifyAll()
    }

    private fun rescheduleCompatWakeLocked() {
        if (!compatClockEnabled) return
        compatWakeFuture?.cancel(false)
        compatWakeFuture = null
        if (!compatActive || compatFailed) return
        val now = clockMillis()
        var next = Long.MAX_VALUE
        val flight = compatInFlight
        if (flight != null) {
            if (compatWriteDeadline >= 0L) next = minOf(next, compatWriteDeadline)
        } else {
            if (compatNextOverlayAt >= 0L && compatOverlayQueue.isEmpty() && compatOverlayActive == null) {
                next = minOf(next, compatNextOverlayAt)
            }
            val photoActive = compatPhoto != null && compatPhotoStartedAt >= 0L
            if (photoActive) {
                val due = compatPhotoNextDueLocked(now)
                if (due != null) next = minOf(next, due)
            } else if (compatOverlayActive == null && compatOverlayQueue.isEmpty()) {
                val specs = compatInitSpecs
                if (specs != null && compatInitNext < specs.size && compatStartedAt >= 0L) {
                    next = minOf(next, compatStartedAt + specs[compatInitNext].offsetMs)
                }
                val photo = compatPhoto
                if (photo != null && compatPhotoAllowedAtLocked(photo) != Long.MAX_VALUE) {
                    val due = compatPhotoNextDueLocked(now)
                    if (due != null) next = minOf(next, due)
                }
            }
        }
        if (next == Long.MAX_VALUE) return
        val delay = (next - now).coerceAtLeast(1L)
        compatWakeFuture = NiuPlayCompatScheduler.schedule(delay) { onPlayCompatTimer() }
    }

    private fun onPlayCompatTimer() {
        var wake = false
        var abort: String? = null
        synchronized(lock) {
            if (!compatActive || compatFailed) return
            val now = clockMillis()
            val flight = compatInFlight
            if (flight != null && compatWriteDeadline >= 0L && now >= compatWriteDeadline) {
                abort = "系统写入超时"
                failPlayCompatLocked("系统写入超时", "系统写入超时（$writeCompletionTimeoutMillis ms）")
            } else if (flight == null) {
                prepareCompatOverlaysLocked(now)
                wake = true
            }
            rescheduleCompatWakeLocked()
        }
        if (wake) runCatching { provider.wake() }
        if (abort != null) abortOnce(abort)
    }

    private fun prepareCompatOverlaysLocked(now: Long) {
        if (!compatActive || compatNextOverlayAt < 0L) return
        if (now >= compatNextOverlayAt) {
            val due = compatNextOverlayAt
            val (hour, minute) = localHourMinute()
            compatOverlayQueue.addLast(
                CompatOverlayBatch(hour.coerceIn(0, 23), minute.coerceIn(0, 59), due),
            )
            do { compatNextOverlayAt += NiuBlePlayCompat.OVERLAY_INTERVAL_MS } while (compatNextOverlayAt <= now)
            photoLog?.record("兼容调度 · 导航覆盖层清理排队 · 4 帧")
        }
    }

    private fun moduleProtect(plaintext: ByteArray): ByteArray? =
        try {
            module?.protect(plaintext.copyOf())
        } catch (_: RuntimeException) {
            null
        }

    private fun compatProtectedFrame(header: ByteArray, plaintext: ByteArray): ByteArray? =
        NiuBlePlayCompat.encodeProtected(header, plaintext, ::moduleProtect)

    private fun compatPhotoAllowedAtLocked(job: CompatPhotoJob): Long {
        if (!compatActive || compatStartedAt < 0L) return Long.MAX_VALUE
        val specs = compatInitSpecs
        if (specs != null && compatInitNext < specs.size) return Long.MAX_VALUE
        val first = maxOf(job.submittedAt, compatStartedAt + NiuBlePlayCompat.FIRST_IMAGE_DELAY_MS)
        if (compatLastPhotoStartedAt < 0L) return first
        val previousChunks = compatLastPhotoChunkCount.coerceAtLeast(1)
        val userInterval = maxOf(compatLastPhotoUserIntervalMs, job.userIntervalMs)
        val interval = NiuBlePlayCompat.startIntervalMs(previousChunks, userInterval, 0)
        return maxOf(job.submittedAt, compatLastPhotoStartedAt + interval)
    }

    private fun compatPhotoNextDueLocked(now: Long): Long? {
        val job = compatPhoto ?: return null
        if (compatPhotoStartedAt < 0L) return compatPhotoAllowedAtLocked(job)
        return when (compatPhotoFrame) {
            0 -> compatPhotoAllowedAtLocked(job)
            1 -> compatPhotoStartedAt + NiuBlePlayCompat.INFO_OFFSET_MS
            2 -> compatPhotoStartedAt + NiuBlePlayCompat.FIRST_CHUNK_OFFSET_MS
            else -> compatLastChunkAt + NiuBlePlayCompat.CHUNK_SPACING_MS
        }
    }

    internal fun supportsPlayCompatTransfer(): Boolean =
        protocolVersion == NiuBlePlayCompat.PROTOCOL_VERSION && usesWindChannel && module != null

    internal fun playCompatAllowsNoResponse(requested: NiuBleWriteMode): Boolean =
        synchronized(lock) {
            requested == NiuBleWriteMode.NO_RESPONSE && compatActive && !compatFailed &&
                boundVersion == NiuBlePlayCompat.PROTOCOL_VERSION && compatInFlight != null
        }

    internal fun submitPlayCompatTransfer(
        file: ByteArray,
        settings: NiuBleSettings,
        persistent: Boolean,
    ): NiuPlayCompatStartResult {
        val model = settings.photoOptions?.model
        if (!compatShouldUse(model) || !supportsPlayCompatTransfer()) {
            return NiuPlayCompatStartResult.Rejected("当前车型或协议不适用兼容调度")
        }
        val module = module ?: return NiuPlayCompatStartResult.Rejected("缺少已授权导航模块")
        if (!provider.hasNavigationProfile()) return NiuPlayCompatStartResult.Rejected("导航能力未就绪")
        if (provider.target !in 0..0xFF || provider.mtu !in 23..517) {
            return NiuPlayCompatStartResult.Rejected("蓝牙会话目标或 MTU 无效")
        }
        if (file.size > 9 * 1024) return NiuPlayCompatStartResult.Rejected("图片超过 9 KiB 上限")
        val checksum = module.checksum.resolve(boundVersion, file)
            ?: return NiuPlayCompatStartResult.Rejected("缺少明确校验能力")
        if (checksum.target != module.checksum.target || checksum.kind != module.checksum.kind) {
            return NiuPlayCompatStartResult.Rejected("校验目标或算法不一致")
        }
        val calculated = niuBlePayloadBudget(provider.mtu, boundVersion)
        val taskMtu = module.taskMtu
        val budget = if (taskMtu != null) {
            when (val limits = niuBleNavigationBudget(taskMtu, boundVersion, provider.mtu - 3, settings.payloadLimit)) {
                is NiuBleNavigationBudgetResult.Usable -> minOf(calculated, limits.budget)
                is NiuBleNavigationBudgetResult.Rejected -> return NiuPlayCompatStartResult.Rejected(limits.reason)
            }
        } else if (settings.payloadLimit > 0) {
            minOf(settings.payloadLimit, calculated)
        } else calculated
        if (budget <= 0 || budget > NiuBleLegacyMaxPayload) {
            return NiuPlayCompatStartResult.Rejected("有效载荷预算无效")
        }
        if (settings.ackGroupSize <= 0 || settings.ackGroupSize > NiuBleImageFrame.MAX_CHUNKS_PER_GROUP) {
            return NiuPlayCompatStartResult.Rejected("分组大小无效")
        }
        val chunks = niuBleChunkCount(file.size, budget)
        if (chunks <= 0 || chunks > 0xFFFF) return NiuPlayCompatStartResult.Rejected("分片数无效")
        val metadata = niuBleMetadata(settings.imageWidth, settings.imageHeight, file.size)
        if (metadata.size != 12 || niuBleNavigationFileInfo(metadata, file.size) == null) {
            return NiuPlayCompatStartResult.Rejected("图片元数据无效")
        }
        val startEvent = NiuBleFileEvent.TransferStart(
            metadata = metadata,
            totalBytes = file.size,
            chunkCount = chunks,
            payloadBudget = budget,
            groupSize = settings.ackGroupSize,
            fileChecksum = checksum,
            writeMode = NiuBleWriteMode.ACKNOWLEDGED,
        )
        val startFrame = try { module.controlFrame(startEvent, 1) } catch (_: RuntimeException) { null }
            ?: return NiuPlayCompatStartResult.Rejected("开始传输帧编码失败")
        val infoFrame = try { module.controlFrame(startEvent, 2) } catch (_: RuntimeException) { null }
            ?: return NiuPlayCompatStartResult.Rejected("图片信息帧编码失败")
        if (startFrame.size > provider.mtu - 3 || infoFrame.size > provider.mtu - 3) {
            return NiuPlayCompatStartResult.Rejected("控制帧超过当前 MTU")
        }
        val chunkFrames = ArrayList<ByteArray>(chunks)
        for (index in 0 until chunks) {
            val from = index * budget
            val to = minOf(from + budget, file.size)
            val payload = file.copyOfRange(from, to)
            val frame = NiuBleImageFrame.chunk(boundVersion, provider.target, index, false, payload)
                ?: return NiuPlayCompatStartResult.Rejected("分片帧编码失败")
            if (!niuBleIsValidatedLegacyJpegChunk(frame) || frame.size > provider.mtu - 3) {
                return NiuPlayCompatStartResult.Rejected("分片校验失败")
            }
            chunkFrames += frame
        }
        val userInterval = settings.photoOptions?.intervalMs(chunks) ?: 300L
        var wake = false
        var abort: String? = null
        val rejected = synchronized(lock) {
            if (!compatShouldUse(model) || compatFailed && state == State.FAILED) return@synchronized "当前会话已停止，请重新连接"
            if (compatPhoto != null || compatResultId >= 0L && compatResult != null) return@synchronized "已有兼容图片发送在进行"
            if (!ready) return@synchronized (lastError ?: "会话未就绪")
            val now = clockMillis()
            if (!compatActive) {
                val seconds = unixSeconds()
                val specs = NiuBlePlayCompat.initializationSpecs(seconds)
                    ?: return@synchronized "当前时间戳无效"
                compatStartedAt = now
                compatInitSpecs = specs
                compatInitNext = 0
                compatNextOverlayAt = now + NiuBlePlayCompat.OVERLAY_FIRST_MS
                compatLastPhotoStartedAt = -1L
                compatLastPhotoChunkCount = 0
                compatLastPhotoUserIntervalMs = 0L
                compatOverlayQueue.clear()
                compatOverlayActive = null
                compatOverlayFrame = 0
                compatFailed = false
                compatAckGroups = 0
                compatLastConfirmedThrough = -1
                compatActive = true
                playCompatModel = model
            } else if (compatModel != model) {
                endCompatTimelineLocked()
                return@synchronized "车型配置已变化，已取消旧兼容任务"
            }
            compatModel = model
            compatJobSequence += 1L
            val id = compatJobSequence
            compatPhoto = CompatPhotoJob(
                id = id,
                file = file.copyOf(),
                settings = settings,
                startEvent = startEvent,
                startFrame = startFrame,
                infoFrame = infoFrame,
                chunkFrames = chunkFrames,
                chunkCount = chunks,
                payloadBudget = budget,
                persistent = persistent,
                userIntervalMs = userInterval,
                submittedAt = now,
            )
            compatPhotoStartedAt = -1L
            compatPhotoFrame = 0
            compatLastChunkAt = -1L
            compatSentChunks = 0
            compatLastConfirmedThrough = -1
            compatAckGroups = 0
            compatResult = null
            compatResultId = id
            photoTimedOut = false
            photoStartedAt = now
            state = State.ACTIVE
            lastError = null
            wake = true
            rescheduleCompatWakeLocked()
            null
        }
        if (rejected != null) return NiuPlayCompatStartResult.Rejected(rejected)
        if (wake) runCatching { provider.wake() }
        val id = synchronized(lock) { compatPhoto?.id ?: -1L }
        if (id < 0L) return NiuPlayCompatStartResult.Rejected(lastAckError ?: "兼容发送未启动")
        return NiuPlayCompatStartResult.Started(id)
    }

    private var playCompatModel: NiuPhotoModel? = null

    private fun compatPhotoPayloadFrameLocked(job: CompatPhotoJob, index: Int): ByteArray? =
        when (index) {
            0 -> job.startFrame
            1 -> job.infoFrame
            else -> job.chunkFrames.getOrNull(index - 2)
        }

    private fun nextPlayCompatWriteLocked(): NiuBleNavigationWrite? {
        if (!compatActive || compatFailed) return null
        if (compatInFlight != null) return null
        val now = clockMillis()
        prepareCompatOverlaysLocked(now)
        if (!providerReadyLocked()) {
            if (compatPhoto != null) {
                failPlayCompatLocked("会话失效", lastError ?: "车辆授权会话已变化")
            } else {
                endCompatTimelineLocked()
            }
            return null
        }
        // An active photo owns the link as one atomic batch; periodic overlay work is
        // queued and runs only between photo batches.
        val activePhoto = compatPhoto
        if (activePhoto != null && compatPhotoStartedAt >= 0L) {
            return nextPlayCompatPhotoFrameLocked(activePhoto, now)
        }
        // Overlay cleanup is queued as a whole batch and never interleaves with photo frames.
        val specs = compatInitSpecs
        val nextInitDue = if (specs != null && compatInitNext < specs.size) {
            compatStartedAt + specs[compatInitNext].offsetMs
        } else Long.MAX_VALUE
        val overlayHeadDue = compatOverlayQueue.peekFirst()?.dueAt ?: Long.MAX_VALUE
        val initReadyNow = nextInitDue <= now
        val overlayReadyNow = compatOverlayActive != null || overlayHeadDue <= now
        if (compatOverlayActive == null && compatOverlayQueue.isNotEmpty() &&
            (!initReadyNow || overlayHeadDue <= nextInitDue)
        ) {
            compatOverlayActive = compatOverlayQueue.removeFirst()
            compatOverlayFrame = 0
        }
        compatOverlayActive?.let { batch ->
            val batchSpecs = NiuBlePlayCompat.overlaySpecs(batch.hour, batch.minute)
            val spec = batchSpecs.getOrNull(compatOverlayFrame) ?: run {
                compatOverlayActive = null
                compatOverlayFrame = 0
                null
            }
            if (spec != null) {
                val frame = compatProtectedFrame(spec.first, spec.second) ?: run {
                    failPlayCompatLocked("覆盖层清理", "导航覆盖层清理保护失败")
                    return null
                }
                val flight = CompatInFlight(
                    kind = CompatKind.OVERLAY,
                    requestedMode = NiuBleWriteMode.NO_RESPONSE,
                    stage = "导航覆盖层清理",
                    overlayFrame = compatOverlayFrame,
                    startedAt = now,
                )
                compatInFlight = flight
                compatWriteDeadline = now + writeCompletionTimeoutMillis
                rescheduleCompatWakeLocked()
                return NiuBleNavigationWrite(frame, flight.requestedMode)
            }
        }
        if (!initReadyNow && overlayReadyNow) {
            rescheduleCompatWakeLocked()
            return null
        }
        if (specs != null && compatInitNext < specs.size) {
            if (now >= nextInitDue) {
                val spec = specs[compatInitNext]
                val frame = compatProtectedFrame(spec.header, spec.plaintext) ?: run {
                    failPlayCompatLocked("初始化", "初始化帧保护失败 · ${spec.label}")
                    return null
                }
                val flight = CompatInFlight(
                    kind = CompatKind.INIT,
                    requestedMode = NiuBleWriteMode.NO_RESPONSE,
                    stage = "初始化 · ${spec.label}",
                    initIndex = compatInitNext,
                    startedAt = now,
                )
                compatInFlight = flight
                compatWriteDeadline = now + writeCompletionTimeoutMillis
                rescheduleCompatWakeLocked()
                return NiuBleNavigationWrite(frame, flight.requestedMode)
            }
            rescheduleCompatWakeLocked()
            return null
        }
        val photo = compatPhoto ?: run {
            rescheduleCompatWakeLocked()
            return null
        }
        if (compatPhotoStartedAt < 0L) {
            val allowed = compatPhotoAllowedAtLocked(photo)
            if (now < allowed) {
                rescheduleCompatWakeLocked()
                return null
            }
            compatPhotoStartedAt = now
            compatLastPhotoStartedAt = now
            compatPhotoFrame = 1 // frame 0 is being handed off now; next frame is info
            val frame = compatPhotoPayloadFrameLocked(photo, 0) ?: run {
                failPlayCompatLocked("开始传输", "开始传输帧缺失")
                return null
            }
            val flight = CompatInFlight(
                kind = CompatKind.PHOTO_START,
                requestedMode = NiuBleWriteMode.NO_RESPONSE,
                stage = "开始传输",
                startedAt = now,
            )
            compatInFlight = flight
            compatWriteDeadline = now + writeCompletionTimeoutMillis
            rescheduleCompatWakeLocked()
            return NiuBleNavigationWrite(frame, flight.requestedMode)
        }
        return nextPlayCompatPhotoFrameLocked(photo, now)
    }

    private fun nextPlayCompatPhotoFrameLocked(photo: CompatPhotoJob, now: Long): NiuBleNavigationWrite? {
        val due = when (compatPhotoFrame) {
            1 -> compatPhotoStartedAt + NiuBlePlayCompat.INFO_OFFSET_MS
            2 -> compatPhotoStartedAt + NiuBlePlayCompat.FIRST_CHUNK_OFFSET_MS
            else -> compatLastChunkAt + NiuBlePlayCompat.CHUNK_SPACING_MS
        }
        if (now < due) {
            rescheduleCompatWakeLocked()
            return null
        }
        val frame = compatPhotoPayloadFrameLocked(photo, compatPhotoFrame) ?: run {
            failPlayCompatLocked("分片发送", "图片帧缺失 · 索引 ${compatPhotoFrame}")
            return null
        }
        val kind = when (compatPhotoFrame) {
            1 -> CompatKind.PHOTO_INFO
            else -> CompatKind.PHOTO_CHUNK
        }
        val stage = when (kind) {
            CompatKind.PHOTO_INFO -> "图片信息"
            else -> "分片 ${compatPhotoFrame - 2}/${photo.chunkCount}"
        }
        val flight = CompatInFlight(
            kind = kind,
            requestedMode = NiuBleWriteMode.NO_RESPONSE,
            stage = stage,
            chunkIndex = if (kind == CompatKind.PHOTO_CHUNK) compatPhotoFrame - 2 else -1,
            startedAt = now,
        )
        compatInFlight = flight
        compatWriteDeadline = now + writeCompletionTimeoutMillis
        rescheduleCompatWakeLocked()
        return NiuBleNavigationWrite(frame, flight.requestedMode)
    }

    private fun completeCompatPhotoLocked(success: Boolean, cancelled: Boolean, stage: String?, reason: String?) {
        val job = compatPhoto ?: return
        val previousChunks = compatSentChunks
        val result = NiuPlayCompatResult(
            success = success,
            cancelled = cancelled,
            byteCount = job.file.size,
            chunks = job.chunkCount,
            writtenChunks = compatSentChunks,
            ackGroups = compatAckGroups,
            businessConfirmed = success && compatLastConfirmedThrough >= job.chunkCount - 1,
            stage = stage,
            reason = reason,
        )
        compatResultId = job.id
        compatResult = result
        compatPhoto = null
        compatPhotoStartedAt = -1L
        compatPhotoFrame = 0
        compatLastChunkAt = -1L
        compatInFlight = null
        compatWriteDeadline = -1L
        if (!job.persistent) {
            endCompatTimelineLocked()
            compatResultId = job.id
            compatResult = result
        } else {
            compatLastPhotoChunkCount = previousChunks.coerceAtLeast(1)
            compatLastPhotoUserIntervalMs = job.userIntervalMs
            rescheduleCompatWakeLocked()
        }
        lock.notifyAll()
    }

    private fun failPlayCompatLocked(stage: String, reason: String) {
        val job = compatPhoto
        if (job != null) {
            compatResultId = job.id
            compatResult = NiuPlayCompatResult(
                success = false,
                cancelled = false,
                byteCount = job.file.size,
                chunks = job.chunkCount,
                writtenChunks = compatSentChunks,
                ackGroups = compatAckGroups,
                businessConfirmed = false,
                stage = stage,
                reason = reason,
            )
        }
        lastError = reason
        compatFailed = true
        state = State.FAILED
        compatActive = false
        compatInitSpecs = null
        compatOverlayQueue.clear()
        compatOverlayActive = null
        compatPhoto = null
        compatInFlight = null
        compatWriteDeadline = -1L
        compatLastPhotoChunkCount = 0
        compatLastPhotoUserIntervalMs = 0L
        compatWakeFuture?.cancel(false)
        compatWakeFuture = null
        photoLog?.record("兼容调度失败 · 阶段：$stage · 原因：$reason · 已写 $compatSentChunks 片")
        abortOnce(reason)
        lock.notifyAll()
    }

    private fun handlePlayCompatNotificationLocked(payload: ByteArray, generation: Long): Boolean {
        if (generation != connectionId || !compatActive && compatPhoto == null) return false
        if (compatFailed) return false
        val module = module ?: return false
        val bytes = payload
        // Explicit refusal on the init/status family: 01 C1/E1/C2/E2 00 ... checksum.
        if (bytes.size == 20 && bytes[0].toInt() == 1 && bytes[2].toInt() == 0 &&
            (bytes[19].toInt() and 0xFF) == (NiuBlePlayCompat.checksum(bytes, 19).toInt() and 0xFF)
        ) {
            val command = bytes[1].toInt() and 0xFF
            if (command in setOf(0xC1, 0xE1, 0xC2, 0xE2)) {
                failPlayCompatLocked("初始化", "仪表明确拒绝或异常（0x%02X）".format(command))
                return true
            }
        }
        if (bytes.size == 20 && bytes[0].toInt() == 1 && bytes[2].toInt() == 0) {
            val command = bytes[1].toInt() and 0xFF
            if (command == 0xCD || command == 0x8D) {
                for (child in 1..2) {
                    val body = NiuBleImageFrame.legacyControlBody(
                        boundVersion, boundTarget, child, bytes, command, module::unprotect,
                    ) ?: continue
                    val stage = if (child == 1) "开始传输" else "图片信息"
                    val status = if (command == 0x8D) module.controlStatus(child, body) else null
                    if (command == 0xCD || (status != null && status != 0)) {
                        failPlayCompatLocked(
                            stage,
                            if (command == 0xCD) "仪表异常回执 CD" else "仪表返回异常（状态 $status）",
                        )
                        return true
                    }
                    return true
                }
            }
        }
        // Chunk ACK is optional and recorded independently from write completion.
        // Only a verified .success status may confirm; missing is incomplete and an
        // explicit error status fails closed. Early/stale/duplicate replies never confirm.
        if (bytes.size == 20 && bytes[0].toInt() == 0x04 &&
            (bytes[19].toInt() and 0xFF) == (NiuBlePlayCompat.checksum(bytes, 19).toInt() and 0xFF)
        ) {
            val echoed = ((bytes[1].toLong() and 0xFF) shl 24) or
                ((bytes[2].toLong() and 0xFF) shl 16) or
                ((bytes[3].toLong() and 0xFF) shl 8) or
                (bytes[4].toLong() and 0xFF)
            val job = compatPhoto
            if (job != null && echoed in 0L until job.chunkCount.toLong()) {
                val inFlightChunk = compatInFlight
                    ?.takeIf { it.kind == CompatKind.PHOTO_CHUNK }
                    ?.chunkIndex ?: -1
                val writtenOrInFlight = compatSentChunks.toLong() > echoed ||
                    echoed.toInt() == inFlightChunk
                if (!writtenOrInFlight) return false
                val groupStart = (echoed / job.settings.ackGroupSize * job.settings.ackGroupSize).toInt()
                when (val decoded = niuBleDecodeLegacyChunkAck(
                    frame = bytes,
                    connectionId = connectionId,
                    expectedThroughIndex = echoed.toInt(),
                    groupStart = groupStart,
                )) {
                    is NiuBleInnerAckResult.Accepted -> {
                        if (decoded.status == NiuBleAckStatusSuccess &&
                            decoded.ack.throughIndex > compatLastConfirmedThrough
                        ) {
                            compatLastConfirmedThrough = decoded.ack.throughIndex
                            compatAckGroups++
                        }
                        return true
                    }
                    is NiuBleInnerAckResult.Rejected -> {
                        failPlayCompatLocked("业务回执", decoded.reason)
                        return true
                    }
                }
            }
        }
        return false
    }

    internal fun playCompatResultReady(id: Long): Boolean = synchronized(lock) {
        (compatResultId == id && compatResult != null) || (compatFailed && compatPhoto == null)
    }

    internal fun playCompatHasPendingWork(): Boolean = synchronized(lock) {
        compatActive || compatPhoto != null || compatInFlight != null ||
            compatOverlayActive != null || compatOverlayQueue.isNotEmpty() ||
            compatWakeFuture?.isCancelled == false
    }

    internal fun awaitPlayCompatResult(
        id: Long,
        cancelled: () -> Boolean,
    ): NiuPlayCompatResult? {
        synchronized(lock) {
            while (true) {
                if (compatResultId == id && compatResult != null) {
                    val result = compatResult
                    compatResult = null
                    compatResultId = -1L
                    return result
                }
                if (compatFailed && compatPhoto == null) {
                    return NiuPlayCompatResult(
                        success = false,
                        cancelled = false,
                        byteCount = 0,
                        chunks = 0,
                        writtenChunks = 0,
                        ackGroups = 0,
                        businessConfirmed = false,
                        stage = "兼容调度",
                        reason = lastError ?: "兼容调度失败",
                    )
                }
                if (cancelled()) {
                    endCompatTimelineLocked()
                    if (state != State.FAILED) state = State.CANCELLED
                    lastError = "传输已取消"
                    lock.notifyAll()
                    return NiuPlayCompatResult(
                        success = false,
                        cancelled = true,
                        byteCount = 0,
                        chunks = 0,
                        writtenChunks = 0,
                        ackGroups = 0,
                        businessConfirmed = false,
                        stage = "已取消",
                        reason = "传输已取消",
                    )
                }
                if (!providerReadyLocked()) {
                    failPlayCompatLocked("会话失效", lastError ?: "车辆授权会话已断开")
                    continue
                }
                try {
                    lock.wait(50)
                } catch (_: InterruptedException) {
                    Thread.currentThread().interrupt()
                    lastError = "等待被中断"
                    return NiuPlayCompatResult(
                        success = false,
                        cancelled = false,
                        byteCount = 0,
                        chunks = 0,
                        writtenChunks = 0,
                        ackGroups = 0,
                        businessConfirmed = false,
                        stage = "等待",
                        reason = lastError,
                    )
                }
            }
        }
    }

    internal fun reservePhoto(log: NiuBleDiagnosticLog? = null): Boolean = synchronized(lock) {
        if (photoReserved || starting || !ready) return false
        photoReserved = true
        photoLog = log
        photoTimedOut = false
        true
    }

    internal fun resetNxt2PhotoStream() {
        synchronized(lock) { nxt2FirstPhotoPending = true }
    }

    internal fun nxt2FirstPhotoPending(): Boolean = synchronized(lock) { nxt2FirstPhotoPending }

    internal fun markNxt2FirstPhotoStarted() {
        synchronized(lock) { nxt2FirstPhotoPending = false }
    }

    internal fun configureNxt2Pacing(
        pacing: NiuBleNxt2PhotoPacing?,
        isCancelled: () -> Boolean = { false },
    ) {
        synchronized(lock) {
            nxt2Pacing = pacing
            nxt2Cancelled = isCancelled
        }
    }

    internal fun finishPhoto(
        success: Boolean,
        businessConfirmed: Boolean = success,
        failureReason: String? = null,
    ) {
        var record: (() -> Unit)? = null
        val abort = synchronized(lock) {
            if (success && businessConfirmed && photoReserved && ready) {
                record = onFirstPhotoConfirmed
                onFirstPhotoConfirmed = null
            }
            val cancel = !success && photoStartedAt != null && state == State.ACTIVE
            if (cancel) failLocked(failureReason ?: "图片任务未完成")
            photoStartedAt = null
            photoReserved = false
            photoLog = null
            nxt2Pacing = null
            nxt2Cancelled = { false }
            cancel || photoTimedOut
        }
        if (abort) abortOnce(lastAckError ?: "图片任务未完成")
        // Outside the BLE lock. Persistence is advisory and cannot fail a completed transfer.
        runCatching { record?.invoke() }
    }

    // One monotonic budget covers both controls, the payload and all retries.
    private fun remainingPhotoMillis(): Long =
        photoStartedAt?.let { photoBudgetMillis - (clockMillis() - it) } ?: Long.MAX_VALUE

    private fun expiredLocked(): Boolean {
        if (remainingPhotoMillis() > 0L) return false
        if (compatActive || compatPhoto != null || compatInFlight != null) {
            photoTimedOut = true
            if (compatPhoto != null) {
                failPlayCompatLocked("图片任务超过 4 秒", "兼容调度图片任务超过 4 秒 · 响应超时")
            } else {
                endCompatTimelineLocked()
            }
            return true
        }
        if (state == State.ACTIVE) {
            photoTimedOut = true
            val stage = when {
                !starting || control == 0 -> "图片分片或补发确认"
                !controlWritten -> controlLabel(control) + " · 等待系统写入完成"
                unmatchedReply -> controlLabel(control) + " · 收到回包但未通过校验"
                else -> controlLabel(control) + " · 系统写入完成，未收到仪表业务确认"
            }
            failLocked("$stage（图片任务超过 ${photoBudgetMillis / 1000} 秒）· 响应超时")
        }
        return true
    }
    override val supportsMixedLegacyRetransmitAcks: Boolean
        get() = protocolVersion in setOf(10, 20)

    override val ready: Boolean
        get() = synchronized(lock) {
            // IDLE is the attachable state before the first TransferStart; FAILED and
            // CANCELLED stay unavailable until the provider replaces the session.
            (state == State.IDLE || state == State.ACTIVE) && providerReadyLocked()
        }

    /** Last local reject reason; kept for focused tests only. */
    val lastAckError: String?
        get() = synchronized(lock) { lastError }

    val terminalPhotoReason: String?
        get() = synchronized(lock) { lastError.takeIf { state == State.CANCELLED || state == State.FAILED } }

    /** Bounded queue depth used to prove backpressure without exposing frames. */
    val queuedWrites: Int
        get() = synchronized(lock) { queue.size }

    /** True only while a matching ACK arrived before the tail write callback. */
    internal val hasBufferedEarlyAck: Boolean
        get() = synchronized(lock) { earlyAck != null }

    /** True only after the acknowledged tail write callback succeeded. */
    internal val isTailCompleted: Boolean
        get() = synchronized(lock) { tailCompleted }

    /** True only while a matching command-05 reply arrived before its write callback. */
    internal val hasBufferedEarlyRetryAck: Boolean
        get() = synchronized(lock) { retryEarlyAck != null }

    /** True only after the acknowledged targeted retry write callback succeeded. */
    internal val isRetryCompleted: Boolean
        get() = synchronized(lock) { retryCompleted }

    /** One already-authorized legacy transfer at a time; a completed transfer may restart. */
    override fun send(event: NiuBleFileEvent): Boolean = when (event) {
        is NiuBleFileEvent.TransferStart -> begin(event)
        is NiuBleFileEvent.DataChunk -> enqueue(event)
        // The mixed path never sends a synthetic legacy confirmation write.
        is NiuBleFileEvent.ConfirmRequest -> false
    }

    private fun begin(start: NiuBleFileEvent.TransferStart): Boolean {
        if (!provider.hasNavigationProfile()) return false
        if (module != null && (start.fileChecksum?.target != provider.target ||
            start.fileChecksum.protocolVersion != protocolVersion ||
            start.fileChecksum.kind != checksumCapability?.kind ||
            start.totalBytes > 9 * 1024 || start.groupSize > NiuBleImageFrame.MAX_CHUNKS_PER_GROUP ||
            start.payloadBudget > mtu - 3 - (if (protocolVersion == 21) 15 else 8) ||
            // Actual v21 send path applies the measured 494-byte JPEG payload ceiling.
            (protocolVersion == 21 && start.payloadBudget > NiuBleV21MaxPayload))) return false
        if (provider.target !in 0..0xFF) return false
        if (provider.mtu !in 23..517) return false
        if (start.chunkCount <= 0 || start.payloadBudget <= 0 || start.groupSize <= 0) return false
        if (start.payloadBudget > NiuBleLegacyMaxPayload) return false
        if (start.totalBytes <= 0) return false
        if (start.chunkCount != niuBleChunkCount(start.totalBytes, start.payloadBudget)) return false
        if (niuBleNavigationFileInfo(start.metadata, start.totalBytes) == null) return false
        synchronized(lock) {
            if (starting || !ready || synchronizingBaudRate || inFlight != null || queue.isNotEmpty()) return false
            starting = true
            abortNotified = false
            photoBudgetMillis = 4_000L
            if (photoReserved) photoStartedAt = clockMillis()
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
            clearRetryLocked()
            lastError = null
        }
        val blocker = try { module?.let { startup.blocked(it, request = true) } }
            catch (_: RuntimeException) { "导航准备失败，请重新连接" }
        if (blocker != null) {
            synchronized(lock) {
                starting = false
                if (state == State.ACTIVE) {
                    state = State.IDLE
                    photoStartedAt = null
                    lastError = blocker
                }
            }
            return false
        }
        val accepted = try {
            if (module == null) provider.beginTransfer(start)
            else prepareNavigation(module) && exchange(start, module, 1) &&
                awaitNxt2InfoWindow(module) && exchange(start, module, 2)
        } catch (_: RuntimeException) {
            false
        }
        synchronized(lock) {
            if (accepted && state == State.ACTIVE && providerReadyLocked()) {
                starting = false
                return true
            }
        }
        val failure = lastAckError ?: (controlLabel(control) + "未确认或已断线")
        fail(failure)
        abortOnce(failure)
        return false
    }

    private fun awaitNxt2InfoWindow(codec: NiuBleNavigationModule): Boolean {
        val pacing = synchronized(lock) { nxt2Pacing } ?: return true
        if (boundVersion != 21 || !codec.supportsV21) return true
        val cancelled = synchronized(lock) { nxt2Cancelled }
        val completed = pacing.awaitImageInfo(
            isCancelled = { cancelled() || Thread.currentThread().isInterrupted },
            valid = { synchronized(lock) { state == State.ACTIVE && providerReadyLocked() } },
        )
        if (completed) return true
        val reason = when {
            cancelled() || Thread.currentThread().isInterrupted -> "传输已取消"
            else -> synchronized(lock) { lastError } ?: "文件会话已断开或身份变化"
        }
        synchronized(lock) {
            if (state == State.ACTIVE) failLocked(reason)
            else if (lastError == null) lastError = reason
        }
        return false
    }

    private fun prepareNavigation(codec: NiuBleNavigationModule): Boolean {
        if (navigationPrepared || codec !is NiuWindPhotoChannel || boundVersion != 20) return true
        for (stage in NiuWindPhotoChannel.Preparation.entries) {
            val frame = codec.prepareFrame(stage) ?: return false
            if (!exchangeFrame(frame, 3 + stage.ordinal, stage)) return false
        }
        navigationPrepared = true
        return true
    }

    private fun exchange(start: NiuBleFileEvent.TransferStart, codec: NiuBleNavigationModule, child: Int): Boolean {
        return exchangeFrame(codec.controlFrame(start, child) ?: return false, child, null)
    }

    private fun exchangeFrame(frame: ByteArray, child: Int, stage: NiuWindPhotoChannel.Preparation?): Boolean {
        val exchangeStarted = clockMillis()
        synchronized(lock) {
            if (!ready || state != State.ACTIVE || frame.size > mtu - 3) return false
            preparation = stage
            control = child
            unmatchedReply = false
            photoLog?.record(controlLabel(child) + " · 等待写入和仪表确认")
            controlWritten = false
            controlAccepted = false
            queue.addLast(PendingWrite(-child, frame, NiuBleWriteMode.ACKNOWLEDGED, false))
        }
        val deadline = clockMillis() + writeCompletionTimeoutMillis
        provider.wake()
        synchronized(lock) {
            while (state == State.ACTIVE && providerReadyLocked()) {
                val remaining = deadline - clockMillis()
                if (remaining <= 0) {
                    failLocked(controlLabel(child) + if (controlWritten) " · 仪表响应超时" else " · 系统写入超时")
                    return false
                }
                if (controlWritten && controlAccepted) {
                    photoLog?.record(
                        controlLabel(child) + " · 业务回执匹配 · 耗时 " +
                            (clockMillis() - exchangeStarted).coerceAtLeast(0L) + " ms",
                    )
                    control = 0
                    preparation = null
                    return true
                }
                waitLocked(remaining)
            }
            return false
        }
    }

    private fun enqueue(chunk: NiuBleFileEvent.DataChunk): Boolean {
        val targetedRetry = synchronized(lock) {
            if (starting) return false
            chunk.index in sentIndexes
        }
        if (targetedRetry) return enqueueTargetedRetry(chunk)
        var isTail = false
        var enqueued = false
        var failure: String? = null
        synchronized(lock) {
            if (state != State.ACTIVE || !providerReadyLocked()) return false
            if (retryExpectedIndex >= 0 || retryInFlight || retryCompleted) return false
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
                clearRetryLocked()
            }
            val retransmit = !sentIndexes.add(chunk.index)
            val frame = NiuBleImageFrame.chunk(
                version = protocolVersion,
                target = provider.target,
                index = chunk.index,
                retransmit = retransmit,
                payload = chunk.payload,
            ) ?: return false
            if (protocolVersion != 21 && !niuBleIsValidatedLegacyChunk(frame)) return false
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
            failure?.let { abortOnce(it) }
            return false
        }
        runCatching { provider.wake() }
        if (!isTail) return synchronized(lock) { state == State.ACTIVE }
        // The acknowledged tail write must complete first; only then may the caller start
        // the business-ACK deadline. A notification that arrived earlier stays buffered.
        val completed = awaitTailCompletion()
        if (!completed) {
            val reason = synchronized(lock) { lastError } ?: "组尾写入失败"
            abortOnce(reason)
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

    /**
     * Serializes one receiver-reported missing JPEG chunk: emit exactly one acknowledged
     * command-05 frame, wait for its link completion, then leave the matching 05 reply
     * expected until [receiveAck] consumes and resets it.
     */
    private fun enqueueTargetedRetry(chunk: NiuBleFileEvent.DataChunk): Boolean {
        synchronized(lock) {
            if (state != State.ACTIVE || !providerReadyLocked()) return false
            if (!supportsGroupTailBusinessAcks && !supportsMixedLegacyRetransmitAcks) return false
            if (chunk.index !in 0 until totalChunks) return false
            if (chunk.payload.isEmpty() || chunk.payload.size > payloadBudget) return false
            if (chunk.payload.size > NiuBleLegacyMaxPayload) return false
            if (chunk.index !in sentIndexes) return false
            if (retryExpectedIndex >= 0 || retryInFlight || retryCompleted ||
                retryEarlyAck != null || retryDeliveredAck != null
            ) {
                return false
            }
            if (inFlight != null || queue.isNotEmpty()) return false
            val frame = NiuBleImageFrame.chunk(
                version = protocolVersion,
                target = provider.target,
                index = chunk.index,
                retransmit = true,
                payload = chunk.payload,
            ) ?: return false
            if (protocolVersion != 21 && !niuBleIsValidatedLegacyChunk(frame)) return false
            if (niuBleIsValidatedLegacyJpegChunk(frame)) return false
            if (protocolVersion != 21 && (frame[0].toInt() and 0xFF) != NiuBleLegacyRetransmitAckCommand) return false
            val mode = niuBleAuthorizedWriteMode(
                requested = NiuBleWriteMode.ACKNOWLEDGED,
                protocolVersion = protocolVersion,
                supportsNoResponse = true,
                frame = frame,
            )
            if (mode != NiuBleWriteMode.ACKNOWLEDGED) return false
            // A retry reply must never be confused with the normal 04 tail expectation.
            expectedTailIndex = -1
            tailInFlight = false
            tailCompleted = false
            ackDeadline = -1L
            earlyAck = null
            deliveredAck = null
            retryExpectedIndex = chunk.index
            retryExpectedCommand = NiuBleLegacyRetransmitAckCommand
            retryInFlight = false
            retryCompleted = false
            retryDeadline = clockMillis() + writeCompletionTimeoutMillis
            retryEarlyAck = null
            retryDeliveredAck = null
            queue.addLast(
                PendingWrite(
                    index = chunk.index,
                    frame = frame,
                    mode = mode,
                    isTail = false,
                    isTargetedRetry = true,
                ),
            )
        }
        runCatching { provider.wake() }
        val completed = awaitRetryWriteCompletion()
        if (!completed) {
            val reason = synchronized(lock) { lastError } ?: "重传写入失败"
            abortOnce(reason)
        }
        return completed
    }

    private fun awaitRetryWriteCompletion(): Boolean {
        synchronized(lock) {
            val deadline = clockMillis() + writeCompletionTimeoutMillis
            while (state == State.ACTIVE && !retryCompleted) {
                val remaining = deadline - clockMillis()
                if (remaining <= 0L) {
                    failLocked("重传写入超时")
                    return false
                }
                waitLocked(remaining)
            }
            return state == State.ACTIVE && retryCompleted
        }
    }

    override fun nextWrite(): NiuBleNavigationWrite? = synchronized(lock) {
        if (compatActive || compatFailed && compatResultId >= 0L) return nextPlayCompatWriteLocked()
        if (state != State.ACTIVE || !providerReadyLocked() || inFlight != null) return null
        if (queue.isEmpty()) return null
        val blocker = try { module?.let { startup.blocked(it, request = false) } }
            catch (_: RuntimeException) { "导航状态读取失败" }
        if (blocker != null) {
            failLocked(blocker)
            return null
        }
        val next = queue.pollFirst() ?: return null
        inFlight = next
        if (next.isTargetedRetry) {
            if (next.index != retryExpectedIndex ||
                retryExpectedCommand != NiuBleLegacyRetransmitAckCommand
            ) {
                failLocked("重传状态不一致")
                return null
            }
            retryInFlight = true
            retryCompleted = false
            retryDeadline = clockMillis() + writeCompletionTimeoutMillis
        } else if (next.isTail) {
            tailInFlight = true
            tailCompleted = false
            ackDeadline = -1L
        }
        next.navigationWrite()
    }

    override fun nextEncodedFrame(): ByteArray? = nextWrite()?.frame

    private fun handlePlayCompatWriteCompleted(mode: NiuBleWriteMode, success: Boolean) {
        var wake = false
        synchronized(lock) {
            val flight = compatInFlight ?: return
            if (!compatActive || compatFailed) return
            val sameWrite = flight.requestedMode == mode ||
                (flight.requestedMode == NiuBleWriteMode.NO_RESPONSE && mode == NiuBleWriteMode.ACKNOWLEDGED)
            if (!sameWrite) return
            compatInFlight = null
            compatWriteDeadline = -1L
            val now = clockMillis()
            if (!success) {
                failPlayCompatLocked(flight.stage, "系统写入失败 · ${flight.stage}")
                return
            }
            when (flight.kind) {
                CompatKind.INIT -> {
                    compatInitNext = flight.initIndex + 1
                    photoLog?.record("兼容调度初始化 · ${flight.stage} · 系统写入完成")
                }
                CompatKind.OVERLAY -> {
                    compatOverlayFrame++
                    if (compatOverlayFrame >= NiuBlePlayCompat.overlayHeaders.size) {
                        compatOverlayActive = null
                        compatOverlayFrame = 0
                        photoLog?.record("兼容调度 · 导航覆盖层清理完成 · 4 帧")
                    }
                }
                CompatKind.PHOTO_START -> Unit
                CompatKind.PHOTO_INFO -> compatPhotoFrame = 2
                CompatKind.PHOTO_CHUNK -> {
                    compatSentChunks++
                    compatLastChunkAt = now
                    compatPhotoFrame++
                    val job = compatPhoto
                    if (job != null && compatPhotoFrame >= job.chunkCount + 2) {
                        completeCompatPhotoLocked(true, false, null, null)
                    }
                }
            }
            if (compatActive && !compatFailed) {
                rescheduleCompatWakeLocked()
                wake = true
            }
            lock.notifyAll()
        }
        if (wake) runCatching { provider.wake() }
    }

    override fun onWriteCompleted(mode: NiuBleWriteMode, success: Boolean) {
        if (compatActive) {
            handlePlayCompatWriteCompleted(mode, success)
            return
        }
        var failure: String? = null
        synchronized(lock) {
            if (expiredLocked()) return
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
            } else if (current.index < 0) {
                controlWritten = current.index == -control
            } else if (current.isTargetedRetry) {
                if (current.index != retryExpectedIndex) {
                    failure = "重传状态不一致"
                    failLocked(failure)
                } else {
                    retryInFlight = false
                    retryCompleted = true
                    retryDeadline = clockMillis() + ackTimeoutMillis
                    retryEarlyAck?.let {
                        retryEarlyAck = null
                        retryDeliveredAck = it
                    }
                }
            } else if (current.isTail) {
                tailInFlight = false
                tailCompleted = true
                if (v21Photo) photoBudgetMillis = 4_000L + NiuBleFileTransfer.V21_ACK_TIMEOUT_MILLIS
                ackDeadline = clockMillis() + ackTimeoutMillis
                earlyAck?.let {
                    earlyAck = null
                    deliveredAck = it
                }
            }
            lock.notifyAll()
        }
        if (failure != null) {
            abortOnce(failure)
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
     * after completion they are delivered within the armed deadline. While a targeted
     * missing-chunk retry is active, only its strict 20-byte command-05 reply is accepted.
     */
    internal fun onNotificationForGeneration(payload: ByteArray, generation: Long): Boolean {
        synchronized(lock) {
            if (generation != connectionId) return false
            if (compatActive || compatPhoto != null) return handlePlayCompatNotificationLocked(payload, generation)
            if (state != State.ACTIVE) return false
            if (!providerReadyLocked()) return false
            if (starting) {
                if (control == 0 || controlAccepted || (!controlWritten && inFlight?.index != -control)) return false
                val expected = control
                val valid = try {
                    val codec = module ?: return false
                    val stage = preparation
                    if (stage != null) {
                        when (stage.reply(payload)) {
                            true -> true
                            false -> {
                                failLocked(stage.label + " · 仪表返回异常，未发送图片")
                                return false
                            }
                            null -> return false
                        }
                    } else if (boundVersion == 21) {
                        NiuBleImageFrame.controlFailure21(payload, boundTarget, expected)?.let {
                            failLocked(it)
                            return false
                        }
                        codec.accepts(boundVersion, boundTarget, expected, payload)
                    } else {
                        val command = payload.getOrNull(1)?.toInt()?.and(255) ?: return false
                        val body = NiuBleImageFrame.legacyControlBody(
                            boundVersion, boundTarget, expected, payload, command, codec::unprotect
                        ) ?: run {
                            if (command == 0x8D || command == 0xCD) unmatchedReply = true
                            return false
                        }
                        val status = if (command == 0x8D) codec.controlStatus(expected, body) else null
                        if (command == 0xCD || (status != null && status != 0)) {
                            val stage = if (expected == 1) "开始传输" else "图片信息"
                            failLocked("$stage · 仪表返回异常" + (status?.let { "（状态 $it）" } ?: "（CD 回执）"))
                            return false
                        }
                        true
                    }
                } catch (_: RuntimeException) {
                    failLocked("图片业务回执解析失败")
                    return false
                }
                if (!valid || !providerReadyLocked() || state != State.ACTIVE || control != expected) return false
                controlAccepted = true
                lock.notifyAll()
                return controlAccepted
            }
            if (retryExpectedIndex >= 0) return onRetryNotificationLocked(payload)
            val expected = expectedTailIndex
            if (expected < 0 || groupSize <= 0) return false
            if (!tailInFlight && !tailCompleted) return false
            if (tailCompleted && ackDeadline >= 0L && replyExpired(clockMillis(), ackDeadline)) return false
            if (tailCompleted && deliveredAck != null) return false
            val groupStart = (expected / groupSize) * groupSize
            val ack = if (protocolVersion == 21) {
                val reply = NiuBleImageFrame.reply(21, provider.target, payload, 3, expected)
                    as? NiuBleImageFrame.Reply.Chunk ?: return false
                niuBleDecodeInnerAck(reply.field, connectionId, expected.toLong(), groupStart, expected)
            } else niuBleDecodeLegacyChunkAck(
                frame = payload,
                connectionId = connectionId,
                expectedThroughIndex = expected,
                groupStart = groupStart,
            )
            return when (val decoded = ack) {
                is NiuBleInnerAckResult.Rejected -> {
                    lastError = decoded.reason
                    false
                }
                is NiuBleInnerAckResult.Accepted -> {
                    if (tailCompleted) {
                        recordDelayedAck("组尾", expected, ackDeadline)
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

    private fun onRetryNotificationLocked(payload: ByteArray): Boolean {
        val expected = retryExpectedIndex
        if (expected < 0 || expected !in 0 until totalChunks) return false
        if (retryExpectedCommand != NiuBleLegacyRetransmitAckCommand) return false
        if (!retryInFlight && !retryCompleted) {
            lastError = "重传写入尚未在途"
            return false
        }
        val now = clockMillis()
        if (retryDeadline < 0L || replyExpired(now, retryDeadline)) {
            lastError = "重传确认超时"
            return false
        }
        if (retryInFlight && retryEarlyAck != null) return false
        if (retryCompleted && retryDeliveredAck != null) return false
        val ack = if (protocolVersion == 21) {
            if (NiuBleImageFrame.reply(21, provider.target, payload, 4, expected)
                !is NiuBleImageFrame.Reply.Retransmit) return false
            NiuBleInnerAckResult.Accepted(NiuBleFileAck(connectionId, expected, emptyList()), 0)
        } else niuBleDecodeLegacyRetransmitAck(
            frame = payload,
            connectionId = connectionId,
            expectedIndex = expected,
        )
        return when (val decoded = ack) {
            is NiuBleInnerAckResult.Rejected -> {
                lastError = decoded.reason
                false
            }
            is NiuBleInnerAckResult.Accepted -> {
                if (retryCompleted) {
                    recordDelayedAck("补发", expected, retryDeadline)
                    retryDeliveredAck = decoded.ack
                } else {
                    retryEarlyAck = decoded.ack
                }
                lock.notifyAll()
                true
            }
        }
    }

    private fun replyExpired(now: Long, deadline: Long) =
        now > deadline || (v21Photo && now == deadline)

    private fun recordDelayedAck(stage: String, index: Int, deadline: Long) {
        if (boundVersion != 21) return
        val wait = clockMillis() - (deadline - ackTimeoutMillis)
        if (wait >= NiuBleFileTransfer.ACK_TIMEOUT_MILLIS) {
            photoLog?.record("协议 21 · $stage $index 延迟回执已匹配 · 等待 $wait ms")
        }
    }

    override fun receiveAck(timeoutMillis: Long): NiuBleFileAck? {
        synchronized(lock) {
            if (expiredLocked()) return null
            retryDeliveredAck?.let {
                retryDeliveredAck = null
                clearRetryLocked()
                return it
            }
            deliveredAck?.let {
                deliveredAck = null
                return it
            }
            if (state != State.ACTIVE) return null
            if (retryExpectedIndex >= 0) return receiveRetryAckLocked(timeoutMillis)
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

    private fun receiveRetryAckLocked(timeoutMillis: Long): NiuBleFileAck? {
        if (!retryCompleted) {
            val deadline = clockMillis() + writeCompletionTimeoutMillis
            while (state == State.ACTIVE && !retryCompleted) {
                val remaining = deadline - clockMillis()
                if (remaining <= 0L) {
                    failLocked("重传写入超时")
                    return null
                }
                waitLocked(remaining)
            }
        }
        if (state != State.ACTIVE || !retryCompleted) return null
        retryDeliveredAck?.let {
            clearRetryLocked()
            return it
        }
        val start = clockMillis()
        val completionDeadline = start + timeoutMillis.coerceAtLeast(0L)
        val armedDeadline = if (retryDeadline >= 0L) retryDeadline else completionDeadline
        val deadline = minOf(completionDeadline, armedDeadline)
        while (state == State.ACTIVE) {
            retryDeliveredAck?.let {
                clearRetryLocked()
                return it
            }
            val remaining = deadline - clockMillis()
            if (remaining <= 0L) break
            waitLocked(remaining)
        }
        val stillActive = state == State.ACTIVE
        clearRetryLocked()
        if (stillActive) lastError = "确认超时"
        return null
    }

    private fun clearRetryLocked() {
        retryExpectedIndex = -1
        retryExpectedCommand = 0
        retryInFlight = false
        retryCompleted = false
        retryDeadline = -1L
        retryEarlyAck = null
        retryDeliveredAck = null
    }

    override fun isBoundTo(connectionGeneration: Long): Boolean =
        connectionGeneration == connectionId && ready

    override fun isReady(): Boolean = ready

    /** Explicit local cancellation from the host or a disconnected provider. */
    fun cancel(reason: String = "已取消") {
        synchronized(lock) {
            val compatWork = compatActive || compatPhoto != null || compatInFlight != null ||
                compatOverlayActive != null || compatOverlayQueue.isNotEmpty()
            if (compatWork) {
                val job = compatPhoto
                if (job != null && !(compatResultId == job.id && compatResult != null)) {
                    compatResultId = job.id
                    compatResult = NiuPlayCompatResult(
                        success = false,
                        cancelled = true,
                        byteCount = job.file.size,
                        chunks = job.chunkCount,
                        writtenChunks = compatSentChunks,
                        ackGroups = compatAckGroups,
                        businessConfirmed = false,
                        stage = "已取消",
                        reason = reason,
                    )
                }
                endCompatTimelineLocked()
                state = State.CANCELLED
                lastError = reason
                photoLog?.record("兼容调度取消 · $reason")
                lock.notifyAll()
            } else {
                if (state == State.CANCELLED || state == State.FAILED) return
                state = State.CANCELLED
                starting = false
                queue.clear()
                inFlight = null
                control = 0
                controlWritten = false
                controlAccepted = false
                unmatchedReply = false
                preparation = null
                expectedTailIndex = -1
                tailInFlight = false
                tailCompleted = false
                ackDeadline = -1L
                earlyAck = null
                deliveredAck = null
                clearRetryLocked()
                lastError = reason
                photoLog?.record("图片任务取消 · $reason")
                lock.notifyAll()
            }
        }
        abortOnce(reason)
    }

    private var abortNotified = false
    private fun abortOnce(reason: String) {
        synchronized(lock) {
            if (abortNotified) return
            abortNotified = true
        }
        runCatching { provider.abortTransfer(reason) }
    }

    private fun fail(reason: String) {
        synchronized(lock) {
            if (state != State.ACTIVE) return
            failLocked(reason)
        }
        abortOnce(reason)
    }

    private fun failLocked(reason: String) {
        if (control != 0) photoLog?.record("图片初始化 · " + reason)
        if (state == State.ACTIVE) state = State.FAILED
        lastError = reason
        starting = false
        queue.clear()
        inFlight = null
        control = 0
        controlWritten = false
        controlAccepted = false
        unmatchedReply = false
        preparation = null
        expectedTailIndex = -1
        tailInFlight = false
        tailCompleted = false
        ackDeadline = -1L
        earlyAck = null
        deliveredAck = null
        clearRetryLocked()
        lock.notifyAll()
    }

    private fun providerReadyLocked(): Boolean = try {
        !expiredLocked() && provider.isReady() && provider.navigationModule === module &&
            module?.checksum == checksumCapability && module?.taskMtu == navigationTaskMtu &&
            boundId == provider.connectionId && boundMtu == provider.mtu &&
            boundTarget == provider.target && boundVersion == provider.protocolVersion &&
            provider.hasNavigationProfile()
    } catch (_: RuntimeException) {
        false
    }

    private fun waitLocked(millis: Long) {
        try {
            val remaining = minOf(millis, remainingPhotoMillis())
            if (remaining > 0L) lock.wait(remaining)
            expiredLocked()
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
