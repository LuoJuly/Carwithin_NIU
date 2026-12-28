package com.example.carwithin

import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class NiuBleNxtSportV20Test {
    private val key = "0123456789abcdef"
    private val peer = "AA:BB:CC:DD:EE:FF"

    private class Provider(
        override val connectionId: Long = 7L,
        override val mtu: Int = 517,
        override val protocolVersion: Int = 20,
        override val target: Int = 0x12,
        override val navigationModule: NiuWindPhotoChannel,
        @Volatile var ready: Boolean = true,
    ) : NiuBleMixedWriteProvider {
        var aborts = 0
        override fun isReady(): Boolean = ready
        override fun beginTransfer(start: NiuBleFileEvent.TransferStart): Boolean = ready
        override fun abortTransfer(reason: String) { aborts++ }
        override fun wake() = Unit
    }

    private data class Record(
        val at: Long,
        val frame: ByteArray,
        val mode: NiuBleWriteMode,
    )

    private fun channel(protocol: Int = 20, mtu: Int = 517): NiuWindPhotoChannel =
        NiuWindPhotoChannel(NiuLiveConnectionContext(peer, 7L, protocol), mtu, false) { key }

    private fun provider(protocol: Int = 20, mtu: Int = 517): Pair<Provider, NiuWindPhotoChannel> {
        val module = channel(protocol, mtu)
        return Provider(
            mtu = mtu,
            protocolVersion = protocol,
            target = module.target,
            navigationModule = module,
        ) to module
    }

    private fun session(
        provider: Provider,
        clock: AtomicLong,
        writeTimeout: Long = 80L,
        ackTimeout: Long = 80L,
    ): NiuBleMixedWriteSession = NiuBleMixedWriteSession(
        provider = provider,
        writeCompletionTimeoutMillis = writeTimeout,
        ackTimeoutMillis = ackTimeout,
        clockMillis = { clock.get() },
        unixSeconds = { 1_700_000_000L },
        localHourMinute = { 9 to 41 },
        compatClockEnabled = false,
    )

    private fun settings(
        model: NiuPhotoModel = NiuPhotoModel.NXT_SPORT,
        protocol: Int = 20,
        mtu: Int = 517,
        config: NiuBleTransferConfig = niuBleDefaultTransferConfig(model, protocol),
        values: Map<NiuPhotoField, Int> = emptyMap(),
    ): NiuBleSettings = NiuPhotoOptions(model, values, skipSame = model.skipSameByDefault)
        .applyTo(NiuBleSettings(mtu = mtu))
        .copy(transferPolicy = config)

    private fun legacyControlReply(module: NiuWindPhotoChannel, child: Int, command: Int = 0x8D): ByteArray {
        val body = ByteArray(16)
        body[0] = module.target.toByte()
        body[1] = child.toByte()
        val protected = module.protect(body)!!
        val frame = ByteArray(20)
        frame[0] = 0x01
        frame[1] = command.toByte()
        frame[2] = 0x00
        protected.copyInto(frame, 3)
        frame[19] = niuBleAdditiveChecksum(frame, 19)
        return frame
    }

    private fun legacyPrepareReply(module: NiuWindPhotoChannel, command: Int): ByteArray {
        val protected = module.protect(ByteArray(16))!!
        val frame = ByteArray(20)
        frame[0] = 0x01
        frame[1] = (command + 0x80).toByte()
        frame[2] = 0x00
        protected.copyInto(frame, 3)
        frame[19] = niuBleAdditiveChecksum(frame, 19)
        return frame
    }

    private fun controlChild(module: NiuWindPhotoChannel, frame: ByteArray): Int? {
        if (frame.size != 20 || (frame[0].toInt() and 0xFF) != 0x01 ||
            (frame[1].toInt() and 0xFF) != 0x0D
        ) return null
        val body = module.unprotect(frame.copyOfRange(3, 19)) ?: return null
        return body.getOrNull(1)?.toInt()?.and(0xFF)
    }

    private fun chunkIndex(frame: ByteArray): Int? =
        if (frame.size >= 8 && (frame[0].toInt() and 0xFF) == 0x04) {
            ((frame[1].toInt() and 0xFF) shl 24) or
                ((frame[2].toInt() and 0xFF) shl 16) or
                ((frame[3].toInt() and 0xFF) shl 8) or
                (frame[4].toInt() and 0xFF)
        } else null

    private fun chunkCount(file: ByteArray, settings: NiuBleSettings): Int =
        niuBleChunkCount(file.size, niuBlePayloadBudget(settings.mtu, 20))

    private fun standardHandler(
        session: NiuBleMixedWriteSession,
        module: NiuWindPhotoChannel,
        file: ByteArray,
        settings: NiuBleSettings,
        missingPrepare: Boolean = false,
        missingControlChild: Int? = null,
        missingTail: Boolean = false,
        tailMissingList: List<Int> = emptyList(),
        rejectControlChild: Int? = null,
        malformedTail: Boolean = false,
        failWrite: ((NiuBleNavigationWrite) -> Boolean)? = null,
    ): (Int, NiuBleNavigationWrite, MutableList<Record>) -> Boolean {
        val tail = chunkCount(file, settings) - 1
        return { _, write, _ ->
            val frame = write.frame
            if (failWrite?.invoke(write) == true) {
                false
            } else {
                val command = frame[0].toInt() and 0xFF
                if (command == 0x01 && frame.size == 20) {
                    val sub = frame[1].toInt() and 0xFF
                    if (sub == 0x22 || sub == 0x21) {
                        if (!missingPrepare) {
                            assertTrue(
                                session.onNotificationForGeneration(
                                    legacyPrepareReply(module, sub),
                                    session.connectionId,
                                ),
                            )
                        }
                    } else if (sub == 0x0D) {
                        val child = controlChild(module, frame)
                        if (child != null && child != missingControlChild) {
                            val reply = legacyControlReply(
                                module,
                                child,
                                command = if (child == rejectControlChild) 0xCD else 0x8D,
                            )
                            val handled = session.onNotificationForGeneration(reply, session.connectionId)
                            if (child != rejectControlChild) assertTrue(handled)
                        }
                    }
                } else if (command == 0x04) {
                    val index = chunkIndex(frame)
                    if (index == tail) {
                        if (!missingTail) {
                            val reply = if (malformedTail) {
                                niuBleEncodeLegacyChunkAck(index).also { it[10] = (it[10] + 1).toByte() }
                            } else {
                                niuBleEncodeLegacyChunkAck(index, tailMissingList)
                            }
                            if (malformedTail) {
                                assertFalse(session.onNotificationForGeneration(reply, session.connectionId))
                            } else {
                                assertTrue(session.onNotificationForGeneration(reply, session.connectionId))
                            }
                        }
                    }
                }
                true
            }
        }
    }

    private fun driveTransfer(
        session: NiuBleMixedWriteSession,
        clock: AtomicLong,
        settings: NiuBleSettings,
        file: ByteArray,
        persistent: Boolean = true,
        builtInPhotoPreset: Boolean? = true,
        realTime: Boolean = true,
        limitMs: Long = 10_000L,
        breakOnWriteFailure: Boolean = true,
        afterWrite: ((NiuBleNavigationWrite) -> Unit)? = null,
        onWrite: (Int, NiuBleNavigationWrite, MutableList<Record>) -> Boolean,
    ): Pair<NiuBleTransferResult, List<Record>> {
        val result = AtomicReference<NiuBleTransferResult?>()
        val started = System.nanoTime()
        val worker = Thread {
            val outcome = if (builtInPhotoPreset == null) {
                NiuBleFileTransfer.transfer(
                    file = file,
                    settings = settings,
                    session = session,
                    persistentCompatibilitySession = persistent,
                )
            } else {
                NiuBleFileTransfer.transfer(
                    file = file,
                    settings = settings,
                    session = session,
                    persistentCompatibilitySession = persistent,
                    builtInPhotoPreset = builtInPhotoPreset,
                )
            }
            result.set(outcome)
        }
        worker.start()
        val records = mutableListOf<Record>()
        while (worker.isAlive && (System.nanoTime() - started) / 1_000_000L <= limitMs) {
            if (realTime) {
                clock.set((System.nanoTime() - started) / 1_000_000L)
            } else {
                val delay = session.nextNavigationWriteDelayMillis()
                if (delay > 0L) {
                    clock.addAndGet(delay)
                    continue
                }
            }
            val write = session.nextWrite()
            if (write == null) {
                if (!realTime) clock.incrementAndGet()
                Thread.sleep(1L)
                continue
            }
            records += Record(clock.get(), write.frame.copyOf(), write.mode)
            val ok = onWrite(records.size - 1, write, records)
            session.onWriteCompleted(write.mode, ok)
            if (ok) afterWrite?.invoke(write)
            if (!ok && breakOnWriteFailure) break
        }
        if (worker.isAlive) session.cancel("测试超时")
        worker.join(2_000L)
        assertFalse("transfer worker did not finish", worker.isAlive)
        val outcome = result.get()
        assertNotNull("transfer returned no result", outcome)
        return outcome!! to records
    }

    @Test fun policyMatchesOnlyBuiltInNxtSportLiveProtocol20Standard() {
        assertTrue(NiuBleNxtSportV20Policy.matches(NiuPhotoModel.NXT_SPORT, 20, true, true))
        assertFalse(NiuBleNxtSportV20Policy.matches(NiuPhotoModel.NXT_SPORT, 21, true, true))
        assertFalse(NiuBleNxtSportV20Policy.matches(NiuPhotoModel.NXT2_SPORT_2026, 20, true, true))
        assertFalse(NiuBleNxtSportV20Policy.matches(NiuPhotoModel.FXT_SPORT, 20, true, true))
        assertFalse(NiuBleNxtSportV20Policy.matches(NiuPhotoModel.NXT_SPORT, 20, false, true))
        assertFalse(NiuBleNxtSportV20Policy.matches(NiuPhotoModel.NXT_SPORT, 20, true, false))
        assertFalse(NiuBleNxtSportV20Policy.matches(null, 20, true, true))
        assertEquals(300L, NiuBleNxtSportV20Policy.effectiveFrameIntervalMs(300L))
        assertEquals(300L, NiuBleNxtSportV20Policy.effectiveFrameIntervalMs(50L))
        assertEquals(5_000L, NiuBleNxtSportV20Policy.effectiveFrameIntervalMs(5_000L))
    }

    @Test fun frameSpacingCountsFromFrameStartAndRecoveryWaitsCooldownAndInterval() {
        // The enforced floor is 300ms from the previous frame START, not after completion.
        assertEquals(200L, NiuBleNxtSportV20Policy.nextFrameDelayMs(1000L, 1100L, 300L))
        assertEquals(200L, NiuBleNxtSportV20Policy.nextFrameDelayMs(1000L, 1100L, 50L))
        // A longer saved interval is respected from the previous START, not added after completion.
        assertEquals(3_500L, NiuBleNxtSportV20Policy.nextFrameDelayMs(1000L, 2500L, 5_000L))
        assertEquals(0L, NiuBleNxtSportV20Policy.nextFrameDelayMs(1000L, 1_300L, 300L))
        assertEquals(0L, NiuBleNxtSportV20Policy.nextFrameDelayMs(null, 2500L, 5_000L))
        // Recovery waits at least 500 ms after failure and still respects the frame interval.
        assertEquals(
            500L,
            NiuBleNxtSportV20Policy.recoveryDelayMs(1_000L, 5_000L, 300L, failedAtMs = 5_000L),
        )
        assertEquals(
            100L,
            NiuBleNxtSportV20Policy.recoveryDelayMs(1_000L, 5_400L, 300L, failedAtMs = 5_000L),
        )
        assertEquals(
            500L,
            NiuBleNxtSportV20Policy.recoveryDelayMs(4_500L, 5_000L, 300L, failedAtMs = 5_000L),
        )
        assertEquals(
            4_500L,
            NiuBleNxtSportV20Policy.recoveryDelayMs(4_500L, 5_000L, 5_000L, failedAtMs = 5_000L),
        )
    }

    @Test fun dataWritesPaceAt22MsIncludingTailWithNoFirstChunkDelay() {
        val clock = AtomicLong(0L)
        val (p, module) = provider(20)
        val s = session(p, clock, writeTimeout = 1_000L, ackTimeout = 1_000L)
        val file = jpeg(entropy = ByteArray(1_400) { 1 })
        val settings = settings()
        val (result, records) = driveTransfer(
            s, clock, settings, file, realTime = false,
            onWrite = standardHandler(s, module, file, settings),
        )
        assertTrue(result.reason ?: "success", result.success)
        assertTrue(s.isNxtSportV20Path())
        val data = records.filter { chunkIndex(it.frame) != null }
        val expectedChunks = chunkCount(file, settings)
        assertTrue(expectedChunks >= 2)
        assertEquals(expectedChunks, data.size)
        // The first chunk is not held by the 22 ms pacing interval after the info write.
        val info = records.last { controlChild(module, it.frame) == 2 }
        assertTrue("first chunk delayed ${data.first().at - info.at} ms", data.first().at - info.at < 22L)
        // Every consecutive chunk including the group tail is at least 22 ms after the last.
        for (i in 1 until data.size) {
            assertTrue(
                "chunk $i spaced ${data[i].at - data[i - 1].at} ms",
                data[i].at - data[i - 1].at >= 22L,
            )
        }
        val tail = data.last()
        val tailBefore = data[data.size - 2]
        assertTrue(tail.at - tailBefore.at >= 22L)
        assertNull(result.receiptRecovery)
        assertEquals(0, p.aborts)
    }

    @Test fun transferDefaultsBuiltInPresetOffForUnknownCallers() {
        val clock = AtomicLong(0L)
        val (p, module) = provider(20)
        val s = session(p, clock, writeTimeout = 80L, ackTimeout = 80L)
        val file = jpeg(entropy = ByteArray(500) { 1 })
        val config = niuBleDefaultTransferConfig(NiuPhotoModel.NXT_SPORT, 20)
            .copy(mode = NiuBleTransferMode.STANDARD)
        val settings = settings(config = config)
        val (result, _) = driveTransfer(
            s, clock, settings, file, builtInPhotoPreset = null,
            onWrite = standardHandler(s, module, file, settings, missingTail = true),
        )
        assertFalse(result.success)
        assertNull(result.receiptRecovery)
        assertFalse(s.isNxtSportV20Path())
        assertTrue(p.aborts >= 1)
    }

    @Test fun customPresetOtherModelAndCompatibilityIsolation() {
        // Explicit custom preset is excluded even on NXT Sport v20 standard: no pacing and
        // no receipt recovery (manual STANDARD prevents unrelated auto compatibility fallback).
        val clock = AtomicLong(0L)
        val (p, module) = provider(20)
        val s = session(p, clock, writeTimeout = 80L, ackTimeout = 80L)
        val file = jpeg(entropy = ByteArray(500) { 1 })
        val config = niuBleDefaultTransferConfig(NiuPhotoModel.NXT_SPORT, 20)
            .copy(mode = NiuBleTransferMode.STANDARD)
        val settings = settings(config = config)
        val (result, _) = driveTransfer(
            s, clock, settings, file, builtInPhotoPreset = false,
            onWrite = standardHandler(s, module, file, settings, missingTail = true),
        )
        assertFalse(result.success)
        assertNull(result.receiptRecovery)
        assertFalse(s.isNxtSportV20Path())
        assertTrue(p.aborts >= 1)

        // Other models (NXT2/FXT) and explicit compatible strategy never enter this path.
        val (p2, module2) = provider(20)
        val s2 = session(p2, clock, writeTimeout = 80L, ackTimeout = 80L)
        val otherModel = NiuPhotoModel.FXT_SPORT
        val otherConfig = niuBleDefaultTransferConfig(otherModel, 20)
            .copy(mode = NiuBleTransferMode.STANDARD)
        val otherSettings = settings(model = otherModel, config = otherConfig)
        val (otherResult, _) = driveTransfer(
            s2, clock, otherSettings, file,
            onWrite = standardHandler(s2, module2, file, otherSettings, missingTail = true),
        )
        assertFalse(otherResult.success)
        assertNull(otherResult.receiptRecovery)
        assertFalse(s2.isNxtSportV20Path())

        val (p3, _) = provider(20)
        val s3 = session(p3, clock, writeTimeout = 80L, ackTimeout = 80L)
        val compatConfig = niuBleDefaultTransferConfig(NiuPhotoModel.NXT_SPORT, 20)
            .copy(mode = NiuBleTransferMode.COMPATIBLE)
        val compatSettings = settings(config = compatConfig)
        val (compatResult, _) = driveTransfer(
            s3, clock, compatSettings, file,
            onWrite = standardHandler(s3, channel(), file, compatSettings),
        )
        assertTrue(compatResult.success)
        assertTrue(compatResult.compatibility)
        assertFalse(s3.isNxtSportV20Path())
        assertEquals(0, s3.autoSwitchCount())
    }

    @Test fun startInfoAndTailReceiptTimeoutsPreserveSessionThenRecoverFreshStandard() {
        for (missing in listOf("start", "info", "tail")) {
            val clock = AtomicLong(0L)
            val (p, module) = provider(20)
            val s = session(p, clock, writeTimeout = 80L, ackTimeout = 80L)
            val file = jpeg(entropy = ByteArray(500) { 1 })
            val settings = settings()
            val expectedStage = when (missing) {
                "start" -> "开始传输"
                "info" -> "图片信息"
                else -> "组尾"
            }
            val (first, firstRecords) = driveTransfer(
                s, clock, settings, file,
                onWrite = standardHandler(
                    s, module, file, settings,
                    missingControlChild = when (missing) {
                        "start" -> 1
                        "info" -> 2
                        else -> null
                    },
                    missingTail = missing == "tail",
                ),
            )
            assertFalse("$missing first must fail", first.success)
            val recovery = first.receiptRecovery
            assertNotNull("$missing must expose typed recovery", recovery)
            assertEquals(expectedStage, recovery!!.stage)
            assertEquals(1, recovery.attempt)
            assertEquals(2, recovery.maxAttempts)
            assertTrue("$missing reason=${recovery.reason}", recovery.reason.contains("超时"))
            assertEquals("$missing must preserve provider", 0, p.aborts)
            assertTrue("$missing session must remain ready", s.ready)
            assertNull("$missing must not fake success", first.lastAckThrough)

            // Any old tail reply after the timeout is ignored while the session is cleared.
            val stale = niuBleEncodeLegacyChunkAck(chunkCount(file, settings) - 1)
            assertFalse(s.onNotificationForGeneration(stale, s.connectionId))

            val (second, secondRecords) = driveTransfer(
                s, clock, settings, file,
                onWrite = standardHandler(s, module, file, settings),
            )
            assertTrue("$missing recovery failed: ${second.reason}", second.success)
            assertFalse(second.compatibility)
            assertNull(second.receiptRecovery)
            assertEquals(0, p.aborts)
            assertEquals(0, s.autoSwitchCount())
            // Fresh standard start/info controls and a full fresh chunk set must be sent.
            val freshControls = secondRecords.mapNotNull { controlChild(module, it.frame) }.toSet()
            assertEquals(setOf(1, 2), freshControls)
            assertEquals(chunkCount(file, settings), secondRecords.count { chunkIndex(it.frame) != null })
            if (missing == "tail") {
                assertEquals(chunkCount(file, settings), firstRecords.count { chunkIndex(it.frame) != null })
            } else {
                assertTrue(firstRecords.none { chunkIndex(it.frame) != null })
            }
        }
    }

    @Test fun recoveryIsBoundedByConsecutiveFailureAndTwoPerProjectionStart() {
        val clock = AtomicLong(0L)
        val (p, module) = provider(20)
        val s = session(p, clock, writeTimeout = 80L, ackTimeout = 80L)
        val file = jpeg(entropy = ByteArray(500) { 1 })
        val settings = settings()

        // First failure gets one fresh attempt; a second consecutive failure must not loop.
        val (first, _) = driveTransfer(
            s, clock, settings, file,
            onWrite = standardHandler(s, module, file, settings, missingTail = true),
        )
        assertEquals(1, first.receiptRecovery?.attempt)
        val (second, _) = driveTransfer(
            s, clock, settings, file,
            onWrite = standardHandler(s, module, file, settings, missingTail = true),
        )
        assertFalse(second.success)
        assertNull(second.receiptRecovery)
        assertTrue(second.reason.orEmpty().contains("超时"))
        assertTrue(p.aborts >= 1)
        assertFalse(s.ready)

        // Success resets only the consecutive-failure allowance, not the total budget.
        run {
            val clock2 = AtomicLong(0L)
            val (p2, module2) = provider(20)
            val s2 = session(p2, clock2, writeTimeout = 80L, ackTimeout = 80L)
            val recoveries = mutableListOf<Int>()
            val (fail1, _) = driveTransfer(
                s2, clock2, settings, file,
                onWrite = standardHandler(s2, module2, file, settings, missingTail = true),
            )
            recoveries += fail1.receiptRecovery!!.attempt
            val (ok1, _) = driveTransfer(
                s2, clock2, settings, file,
                onWrite = standardHandler(s2, module2, file, settings),
            )
            assertTrue(ok1.reason ?: "success", ok1.success)
            val (fail2, _) = driveTransfer(
                s2, clock2, settings, file,
                onWrite = standardHandler(s2, module2, file, settings, missingTail = true),
            )
            recoveries += fail2.receiptRecovery!!.attempt
            val (ok2, _) = driveTransfer(
                s2, clock2, settings, file,
                onWrite = standardHandler(s2, module2, file, settings),
            )
            assertTrue(ok2.reason ?: "success", ok2.success)
            val (fail3, _) = driveTransfer(
                s2, clock2, settings, file,
                onWrite = standardHandler(s2, module2, file, settings, missingTail = true),
            )
            assertFalse(fail3.success)
            assertNull(fail3.receiptRecovery)
            assertFalse(fail3.compatibility)
            assertTrue(p2.aborts >= 1)
            assertEquals(0, s2.autoSwitchCount())
            assertEquals(listOf(1, 2), recoveries)
        }
        // A new projection start resets the bounded recovery budget.
        run {
            val clock3 = AtomicLong(0L)
            val (p3, module3) = provider(20)
            val s3 = session(p3, clock3, writeTimeout = 80L, ackTimeout = 80L)
            val (fail1, _) = driveTransfer(
                s3, clock3, settings, file,
                onWrite = standardHandler(s3, module3, file, settings, missingTail = true),
            )
            assertEquals(1, fail1.receiptRecovery?.attempt)
            val (ok1, _) = driveTransfer(
                s3, clock3, settings, file,
                onWrite = standardHandler(s3, module3, file, settings),
            )
            assertTrue(ok1.success)
            s3.resetAutoFallbackForNewStart()
            val (fail2, _) = driveTransfer(
                s3, clock3, settings, file,
                onWrite = standardHandler(s3, module3, file, settings, missingTail = true),
            )
            assertEquals(1, fail2.receiptRecovery?.attempt)
        }
    }

    @Test fun fourSecondPhotoBudgetExpiryStillPreservesTypedTailRecovery() {
        val clock = AtomicLong(0L)
        val (p, module) = provider(20)
        val s = session(p, clock, writeTimeout = 5_000L, ackTimeout = 5_000L)
        val file = jpeg(entropy = ByteArray(500) { 1 })
        val settings = settings()
        val (first, _) = driveTransfer(
            s, clock, settings, file,
            onWrite = standardHandler(s, module, file, settings, missingTail = true),
        )
        assertFalse(first.success)
        val recovery = first.receiptRecovery
        assertNotNull(recovery)
        assertEquals("组尾", recovery!!.stage)
        assertEquals(1, recovery.attempt)
        assertTrue(recovery.reason.contains("超时"))
        assertEquals(0, p.aborts)
        assertTrue(s.ready)
        val (second, _) = driveTransfer(
            s, clock, settings, file,
            onWrite = standardHandler(s, module, file, settings),
        )
        assertTrue(second.reason ?: "success", second.success)
        assertEquals(0, p.aborts)
    }

    @Test fun disconnectOrCancelAfterTimeoutInvalidatesPendingRecovery() {
        val file = jpeg(entropy = ByteArray(500) { 1 })
        val settings = settings()
        for (cancel in listOf(true, false)) {
            val clock = AtomicLong(0L)
            val (p, module) = provider(20)
            val s = session(p, clock, writeTimeout = 80L, ackTimeout = 80L)
            val (first, _) = driveTransfer(
                s, clock, settings, file,
                onWrite = standardHandler(s, module, file, settings, missingTail = true),
            )
            assertNotNull(first.receiptRecovery)
            if (cancel) s.cancel("手动停止") else p.ready = false
            val (retry, records) = driveTransfer(
                s, clock, settings, file,
                onWrite = standardHandler(s, module, file, settings),
            )
            assertFalse(retry.success)
            assertNull(retry.receiptRecovery)
            assertTrue("no recovery writes after invalidation", records.isEmpty())
        }
    }

    @Test fun nonRecoverableFailuresRejectDisconnectCancelAndWriteErrors() {
        val file = jpeg(entropy = ByteArray(500) { 1 })
        val settings = settings()

        // Explicit rejection, malformed tail, write failure, and cancellation never recover.
        run {
            val clock = AtomicLong(0L)
            val (p, module) = provider(20)
            val s = session(p, clock, writeTimeout = 80L, ackTimeout = 80L)
            val (result, _) = driveTransfer(
                s, clock, settings, file,
                onWrite = standardHandler(s, module, file, settings, rejectControlChild = 1),
            )
            assertFalse(result.success)
            assertNull(result.receiptRecovery)
            assertTrue(p.aborts >= 1)
            assertFalse(s.ready)
        }
        for (mode in listOf("malformed", "retransmit", "write", "cancel", "disconnect")) {
            val clock = AtomicLong(0L)
            val (p, module) = provider(20)
            val s = session(p, clock, writeTimeout = 80L, ackTimeout = 80L)
            val tail = chunkCount(file, settings) - 1
            var cancelled = false
            val handler = standardHandler(
                s, module, file, settings,
                malformedTail = mode == "malformed",
                missingTail = mode == "write" || mode == "cancel" || mode == "disconnect",
                tailMissingList = if (mode == "retransmit") listOf(0) else emptyList(),
                failWrite = { write -> mode == "write" && chunkIndex(write.frame) == tail },
            )
            val (result, _) = driveTransfer(
                s, clock, settings, file,
                afterWrite = { write ->
                    if (chunkIndex(write.frame) == tail) {
                        if (mode == "cancel" && !cancelled) {
                            cancelled = true
                            s.cancel("手动停止")
                        } else if (mode == "disconnect") {
                            p.ready = false
                            s.cancel("连接已断开")
                        }
                    }
                },
                onWrite = handler,
            )
            assertFalse("$mode must fail", result.success)
            assertNull("$mode must not recover", result.receiptRecovery)
            assertTrue("$mode reason=${result.reason}", !result.reason.isNullOrBlank())
            assertFalse("$mode session must be closed", s.ready)
            assertTrue("$mode must teardown", p.aborts >= 1)
        }
    }
}
