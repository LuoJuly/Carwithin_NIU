package com.example.carwithin

import java.util.concurrent.atomic.AtomicReference
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class NiuBleMixedWriteTest {
    private class FakeProvider(
        override val connectionId: Long = 7L,
        override val mtu: Int = 517,
        override val protocolVersion: Int = 20,
        override val target: Int = 0x12,
        @Volatile var ready: Boolean = true,
    ) : NiuBleMixedWriteProvider {
        var begins = 0
        var aborts = 0
        var wakes = 0
        var lastStart: NiuBleFileEvent.TransferStart? = null

        override fun isReady(): Boolean = ready
        override fun beginTransfer(start: NiuBleFileEvent.TransferStart): Boolean {
            begins++
            lastStart = start
            return ready
        }
        override fun abortTransfer(reason: String) { aborts++ }
        override fun wake() { wakes++ }
    }

    private fun settings(groupSize: Int = 30) = NiuBleSettings(
        imageWidth = 345,
        imageHeight = 255,
        minImageBytes = 0,
        mtu = 517,
        protocolVersion = 20,
        ackGroupSize = groupSize,
    )

    private fun newSession(
        provider: FakeProvider,
        ackTimeoutMillis: Long = 200L,
        queueCapacity: Int = 32,
        writeTimeoutMillis: Long = 200L,
    ) = NiuBleMixedWriteSession(
        provider = provider,
        queueCapacity = queueCapacity,
        writeCompletionTimeoutMillis = writeTimeoutMillis,
        ackTimeoutMillis = ackTimeoutMillis,
    )

    private fun frameIndex(frame: ByteArray): Int =
        ((frame[1].toInt() and 0xFF) shl 24) or
            ((frame[2].toInt() and 0xFF) shl 16) or
            ((frame[3].toInt() and 0xFF) shl 8) or
            (frame[4].toInt() and 0xFF)

    private fun isTail(index: Int, groupSize: Int, chunks: Int): Boolean {
        val groupStart = (index / groupSize) * groupSize
        return index == minOf(groupStart + groupSize - 1, chunks - 1)
    }

    private fun runTransfer(
        provider: FakeProvider,
        file: ByteArray,
        settings: NiuBleSettings,
        session: NiuBleMixedWriteSession,
        onWrite: (
            NiuBleMixedWriteSession,
            NiuBleNavigationWrite,
            Int,
            Boolean,
            Int,
        ) -> Unit = { current, write, index, tail, _ ->
            if (tail) current.onNotification(niuBleEncodeLegacyChunkAck(index))
            current.onWriteCompleted(write.mode, true)
        },
    ): NiuBleTransferResult? {
        val result = AtomicReference<NiuBleTransferResult?>()
        val worker = Thread {
            result.set(NiuBleFileTransfer.transfer(file, settings, session))
        }
        worker.start()
        val deadline = System.currentTimeMillis() + 5_000L
        var writes = 0
        while (worker.isAlive && System.currentTimeMillis() < deadline) {
            val write = session.nextWrite()
            if (write == null) {
                Thread.sleep(1L)
                continue
            }
            val index = frameIndex(write.frame)
            val tail = isTail(index, settings.ackGroupSize, sessionChunkCount(file, settings))
            onWrite(session, write, index, tail, writes)
            writes++
        }
        if (worker.isAlive) session.cancel("测试超时")
        worker.join(2_000L)
        assertFalse("transfer worker did not finish", worker.isAlive)
        return result.get()
    }

    private fun sessionChunkCount(file: ByteArray, settings: NiuBleSettings): Int {
        val budget = settings.payloadBudgetFor(517, 20)
        return niuBleChunkCount(file.size, budget)
    }

    @Test fun earlyTailAckIsBufferedAndCannotCompleteBeforeTailCallback() {
        val provider = FakeProvider()
        val session = newSession(provider)
        val file = ByteArray(6_468) { (it * 3).toByte() }
        var sawEarly = false
        val result = runTransfer(provider, file, settings(), session) { current, write, index, tail, _ ->
            if (tail) {
                assertTrue(
                    current.onNotificationForGeneration(
                        niuBleEncodeLegacyChunkAck(index),
                        provider.connectionId,
                    ),
                )
                assertTrue(current.hasBufferedEarlyAck)
                assertFalse(current.isTailCompleted)
                sawEarly = true
            }
            current.onWriteCompleted(write.mode, true)
        }
        assertTrue(result?.reason ?: "success", result?.success == true)
        assertTrue(sawEarly)
        assertEquals(1, result!!.ackGroups)
        assertEquals(1, provider.begins)
        assertEquals(0, provider.aborts)
    }

    @Test fun tailCompletionWithoutAckFailsAndDropsPending() {
        val provider = FakeProvider()
        val session = newSession(provider, ackTimeoutMillis = 50L)
        val file = ByteArray(6_468) { it.toByte() }
        val result = runTransfer(provider, file, settings(), session) { current, write, _, _, _ ->
            current.onWriteCompleted(write.mode, true)
        }
        assertNotNull(result)
        assertFalse(result!!.success)
        assertTrue(result.reason!!.contains("超时"))
        assertEquals(0, result.ackGroups)
        assertTrue(session.lastAckError!!.contains("超时"))
        assertFalse(session.hasBufferedEarlyAck)
    }

    @Test fun wrongIndexMalformedOrStaleGenerationCannotBeAccepted() {
        val provider = FakeProvider()
        val session = newSession(provider)
        val file = ByteArray(100) { it.toByte() }
        var tested = false
        val result = runTransfer(provider, file, settings(), session) { current, write, index, tail, _ ->
            if (tail) {
                assertFalse(
                    current.onNotificationForGeneration(
                        niuBleEncodeLegacyChunkAck(index),
                        provider.connectionId + 1L,
                    ),
                )
                assertFalse(
                    current.onNotificationForGeneration(
                        niuBleEncodeLegacyChunkAck(index + 1),
                        provider.connectionId,
                    ),
                )
                assertTrue(current.lastAckError!!.contains("索引"))
                assertFalse(
                    current.onNotificationForGeneration(
                        niuBleEncodeLegacyChunkAck(index).copyOf(19),
                        provider.connectionId,
                    ),
                )
                assertTrue(current.lastAckError!!.contains("长度"))
                assertTrue(
                    current.onNotificationForGeneration(
                        niuBleEncodeLegacyChunkAck(index),
                        provider.connectionId,
                    ),
                )
                tested = true
            }
            current.onWriteCompleted(write.mode, true)
        }
        assertTrue(result?.reason ?: "success", result?.success == true)
        assertTrue(tested)
    }

    @Test fun cancellationDuringAckWaitDropsPendingAndFailsClosed() {
        val provider = FakeProvider()
        val session = newSession(provider, ackTimeoutMillis = 1_000L)
        val file = ByteArray(6_468) { it.toByte() }
        val result = runTransfer(provider, file, settings(), session) { current, write, _, tail, _ ->
            current.onWriteCompleted(write.mode, true)
            if (tail) current.cancel("测试取消")
        }
        assertNotNull(result)
        assertFalse(result!!.success)
        assertFalse(session.ready)
        assertTrue(provider.aborts >= 1)
    }

    @Test fun backpressureIsBoundedAndWriteErrorStopsAdvancing() {
        val provider = FakeProvider()
        val session = newSession(provider, queueCapacity = 2, writeTimeoutMillis = 50L)
        val start = NiuBleFileEvent.TransferStart(
            metadata = niuBleMetadata(length = 400),
            totalBytes = 400,
            chunkCount = 4,
            payloadBudget = 100,
            groupSize = 30,
        )
        assertTrue(session.send(start))
        assertTrue(session.send(NiuBleFileEvent.DataChunk(0, ByteArray(100))))
        assertTrue(session.send(NiuBleFileEvent.DataChunk(1, ByteArray(100))))
        val began = System.currentTimeMillis()
        assertFalse(session.send(NiuBleFileEvent.DataChunk(2, ByteArray(100))))
        assertTrue(System.currentTimeMillis() - began >= 30L)
        assertFalse(session.ready)
        assertNull(session.nextWrite())
        session.cancel("test")
        assertTrue(provider.aborts >= 1)
    }

    @Test fun writeErrorAbortsTransferWithoutSyntheticConfirmation() {
        val provider = FakeProvider()
        val session = newSession(provider)
        val file = ByteArray(1_500) { it.toByte() }
        val result = runTransfer(provider, file, settings(), session) { current, write, _, _, writes ->
            current.onWriteCompleted(write.mode, writes != 0)
        }
        assertNotNull(result)
        assertFalse(result!!.success)
        assertTrue(provider.aborts >= 1)
        assertFalse(session.ready)
    }

    @Test fun sizeCapRejectsOversizedPayloadAndFrame() {
        val provider = FakeProvider()
        val session = newSession(provider)
        assertFalse(
            session.send(
                NiuBleFileEvent.TransferStart(
                    metadata = niuBleMetadata(length = 600),
                    totalBytes = 600,
                    chunkCount = 2,
                    payloadBudget = NiuBleLegacyMaxPayload + 1,
                    groupSize = 30,
                ),
            ),
        )
        assertTrue(
            session.send(
                NiuBleFileEvent.TransferStart(
                    metadata = niuBleMetadata(length = 1_002),
                    totalBytes = 1_002,
                    chunkCount = 2,
                    payloadBudget = NiuBleLegacyMaxPayload,
                    groupSize = 30,
                ),
            ),
        )
        assertFalse(session.send(NiuBleFileEvent.DataChunk(0, ByteArray(502))))
        assertTrue(session.send(NiuBleFileEvent.DataChunk(0, ByteArray(501))))
        val write = session.nextWrite()!!
        assertEquals(509, write.frame.size)
        assertEquals(0x04, write.frame[0].toInt() and 0xFF)
        session.cancel("test")
    }

    @Test fun invalidLegacyFramesAreRejectedBeforeAnyWriteModeDecision() {
        val valid = NiuBleImageFrame.chunk(20, 0x12, 0, false, ByteArray(3))!!
        assertTrue(niuBleIsValidatedLegacyJpegChunk(valid))
        assertFalse(niuBleIsValidatedLegacyJpegChunk(valid.copyOf(19)))
        assertFalse(
            niuBleIsValidatedLegacyJpegChunk(
                valid.copyOf().also { it[it.size - 1] = (it[it.size - 1] + 1).toByte() },
            ),
        )
        val retransmit = NiuBleImageFrame.chunk(20, 0x12, 0, true, ByteArray(3))!!
        assertTrue(niuBleIsValidatedLegacyChunk(retransmit))
        assertFalse(niuBleIsValidatedLegacyJpegChunk(retransmit))
        assertEquals(
            NiuBleWriteMode.ACKNOWLEDGED,
            niuBleAuthorizedWriteMode(NiuBleWriteMode.NO_RESPONSE, 20, true, retransmit),
        )
    }

    @Test fun providerControlsRemainAcknowledgedAndVersion21KeepsOldPath() {
        val provider = FakeProvider(protocolVersion = 21)
        val session = newSession(provider)
        val result = NiuBleFileTransfer.transfer(
            ByteArray(100),
            settings().copy(protocolVersion = 21),
            session,
        )
        assertFalse(result.success)
        // The bridge intentionally refuses 21 before any protected control write.
        assertEquals(0, provider.begins)
        assertEquals(0, provider.aborts)
    }
}
