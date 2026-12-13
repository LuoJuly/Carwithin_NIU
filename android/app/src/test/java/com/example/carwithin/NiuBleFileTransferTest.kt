package com.example.carwithin

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class NiuBleFileTransferTest {
    private fun settings(
        minImageBytes: Int = 0,
        groupSize: Int = 30,
        payloadLimit: Int = 0,
    ) = NiuBleSettings(
        imageWidth = 345,
        imageHeight = 255,
        minImageBytes = minImageBytes,
        mtu = 100,
        payloadLimit = payloadLimit,
        ackGroupSize = groupSize,
    )

    @Test fun normalTransferIncludesTailAckAndReassembles() {
        val file = ByteArray(31 * 82) { (it * 7).toByte() }
        val loopback = NiuBleLocalLoopbackSession(
            mtu = 100,
            protocolVersion = 21,
            dropOneChunk = false,
        )
        val result = NiuBleFileTransfer.transfer(file, settings(), loopback) {
            loopback.assembledBytes()?.contentEquals(file) == true
        }
        assertTrue(result.reason ?: "success", result.success)
        assertEquals(31, result.chunks)
        assertEquals(2, result.ackGroups)
        assertEquals(0, result.retransmits)
        assertTrue(result.integrity)
        assertNotNull(loopback.transferMetadata)
        assertEquals(12, loopback.transferMetadata!!.size)
    }

    @Test fun deliberateMissingFragmentIsRetransmittedAndVerified() {
        val file = ByteArray(500) { it.toByte() }
        val loopback = NiuBleLocalLoopbackSession(
            mtu = 100,
            protocolVersion = 21,
            dropOneChunk = true,
        )
        val result = NiuBleFileTransfer.transfer(file, settings(), loopback) {
            loopback.assembledBytes()?.contentEquals(file) == true
        }
        assertTrue(result.reason ?: "success", result.success)
        assertEquals(1, result.retransmits)
        assertEquals(1, loopback.simulatedLosses)
        assertTrue(result.integrity)
        assertTrue(loopback.assembledBytes()!!.contentEquals(file))
    }

    @Test fun skipMinimumSendsNothingAndDoesNotSucceed() {
        val session = FakeSession { through -> NiuBleFileAck(9, through, emptyList()) }
        val result = NiuBleFileTransfer.transfer(
            ByteArray(100),
            settings(minImageBytes = 101),
            session,
        )
        assertFalse(result.success)
        assertTrue(result.skipped)
        assertEquals(0, session.sends)
        assertTrue(result.reason!!.contains("最小图片长度"))
    }

    @Test fun invalidMissingIndexFailsWithoutSuccess() {
        val session = FakeSession { through ->
            NiuBleFileAck(connectionId = 9, throughIndex = through, missing = listOf(999))
        }
        val result = NiuBleFileTransfer.transfer(ByteArray(500), settings(), session)
        assertFalse(result.success)
        assertTrue(result.reason!!.contains("越界"))
    }

    @Test fun wrongThroughIndexAndTooManyMissingIndicesAreRejected() {
        val wrongThrough = FakeSession { through ->
            NiuBleFileAck(9, through + 1, emptyList())
        }
        val wrongThroughResult = NiuBleFileTransfer.transfer(ByteArray(500), settings(), wrongThrough)
        assertFalse(wrongThroughResult.success)
        assertTrue(wrongThroughResult.reason!!.contains("索引越界"))

        val tooMany = FakeSession { through ->
            NiuBleFileAck(9, through, (0..6).toList())
        }
        val result = NiuBleFileTransfer.transfer(ByteArray(500), settings(), tooMany)
        assertFalse(result.success)
        assertTrue(result.reason!!.contains("超过 6"))
    }

    @Test fun timeoutAndWrongSessionAndDisconnectFailClosed() {
        val timeout = FakeSession { null }
        val timeoutResult = NiuBleFileTransfer.transfer(ByteArray(500), settings(), timeout)
        assertFalse(timeoutResult.success)
        assertTrue(timeoutResult.reason!!.contains("超时"))

        val wrongSession = FakeSession { through ->
            NiuBleFileAck(connectionId = 999, throughIndex = through, missing = emptyList())
        }
        val wrongResult = NiuBleFileTransfer.transfer(ByteArray(500), settings(), wrongSession)
        assertFalse(wrongResult.success)
        assertTrue(wrongResult.reason!!.contains("其他连接"))

        val disconnected = FakeSession(
            ack = { through -> NiuBleFileAck(9, through, emptyList()) },
            disconnectAtSend = 1,
        )
        val disconnectResult = NiuBleFileTransfer.transfer(ByteArray(500), settings(), disconnected)
        assertFalse(disconnectResult.success)
    }

    @Test fun cancelledTransferFailsWithoutSuccess() {
        val session = FakeSession { through -> NiuBleFileAck(9, through, emptyList()) }
        val result = NiuBleFileTransfer.transfer(
            file = ByteArray(500),
            settings = settings(),
            session = session,
            isCancelled = { true },
        )
        assertFalse(result.success)
        assertTrue(result.reason!!.contains("取消"))
    }

    @Test fun invalidGroupSizeIsRejectedBeforeAnySend() {
        val session = FakeSession { through -> NiuBleFileAck(9, through, emptyList()) }
        val result = NiuBleFileTransfer.transfer(
            ByteArray(500),
            settings(groupSize = 0),
            session,
        )
        assertFalse(result.success)
        assertTrue(result.reason!!.contains("设置无效"))
        assertEquals(0, session.sends)
    }

    @Test fun finalAckDisconnectOrConnectionChangeCannotSucceed() {
        val disconnected = FakeSession(
            disconnectOnAck = true,
        ) { through -> NiuBleFileAck(9, through, emptyList()) }
        val disconnects = NiuBleFileTransfer.transfer(ByteArray(100), settings(), disconnected)
        assertFalse(disconnects.success)
        assertTrue(disconnects.reason!!.contains("断开"))

        val changed = FakeSession(
            changeConnectionOnAck = true,
        ) { through -> NiuBleFileAck(9, through, emptyList()) }
        val generation = NiuBleFileTransfer.transfer(ByteArray(100), settings(), changed)
        assertFalse(generation.success)
        assertTrue(generation.reason!!.contains("身份变化"))
    }

    @Test fun successWithoutVerifierDoesNotClaimIntegrity() {
        val loopback = NiuBleLocalLoopbackSession(
            mtu = 100,
            protocolVersion = 21,
            dropOneChunk = false,
        )
        val result = NiuBleFileTransfer.transfer(ByteArray(500), settings(), loopback)
        assertTrue(result.success)
        assertFalse(result.integrity)
    }

    @Test fun sharedIosRegression12345BytesReports151ChunksAnd6Groups() {
        val file = ByteArray(12_345) { (it * 11).toByte() }
        val loopback = NiuBleLocalLoopbackSession(
            mtu = 100,
            protocolVersion = 21,
            dropOneChunk = true,
        )
        val result = NiuBleFileTransfer.transfer(
            file = file,
            settings = settings(minImageBytes = 2048),
            session = loopback,
        ) {
            loopback.assembledBytes()?.contentEquals(file) == true
        }
        assertTrue(result.reason ?: "success", result.success)
        assertEquals(151, result.chunks)
        assertEquals(6, result.ackGroups)
        assertEquals(1, result.retransmits)
        assertTrue(result.integrity)
        assertEquals(
            "01 59 00 FF 00 00 30 39 00 01 00 00",
            niuBleHex(loopback.transferMetadata!!),
        )
    }

    @Test fun controllerPhaseWordingNeverClaimsAuthorization() {
        val service = niuBleConnectionPhaseText(NiuBleConnectionPhase.SERVICE_DETECTED, 21)
        assertTrue(service.contains("仅 GATT"))
        assertTrue(service.contains("等待授权车辆会话"))
        assertFalse(service.contains("已授权"))
        assertTrue(
            niuBleConnectionPhaseText(NiuBleConnectionPhase.SERVICE_DETECTED, null)
                .contains("未识别到小牛服务"),
        )
    }

    @Test fun navigationFileInfoIsTheCanonicalThirteenByteVector() {
        assertEquals(
            "01 01 59 00 FF 00 00 30 39 00 01 00 00",
            niuBleHex(niuBleNavigationFileInfo(345, 255, 12_345)),
        )
        assertEquals(13, niuBleNavigationFileInfo(345, 255, 12_345).size)
        assertNull(niuBleNavigationFileInfo(ByteArray(11), 12_345))
        assertNull(niuBleNavigationFileInfo(niuBleMetadata(width = 0, length = 100), 100))
        assertNull(niuBleNavigationFileInfo(niuBleMetadata(length = 100), 101))
        assertNull(niuBleNavigationFileInfo(niuBleMetadata(length = 100), 0))
        assertEquals(
            "01 01 59 00 FF 00 00 30 39 00 01 00 00",
            niuBleHex(niuBleNavigationFileInfo(niuBleMetadata(length = 12_345), 12_345)!!),
        )
    }

    @Test fun loopbackValidatesAndExposesTheThirteenByteFileInfo() {
        val file = ByteArray(500) { it.toByte() }
        val loopback = NiuBleLocalLoopbackSession(mtu = 100, protocolVersion = 21)
        val result = NiuBleFileTransfer.transfer(file, settings(), loopback)
        assertTrue(result.reason ?: "success", result.success)
        val metadata = loopback.transferMetadata!!
        val info = loopback.transferFileInfo!!
        assertEquals(13, info.size)
        assertEquals(0x01, info[0].toInt())
        assertEquals(niuBleHex(metadata), niuBleHex(info.copyOfRange(1, 13)))
        assertNull(loopback.lastAckError)
    }

    @Test fun loopbackRejectsInconsistentTransferStartMetadata() {
        val loopback = NiuBleLocalLoopbackSession(mtu = 100, protocolVersion = 21)
        val rejected = loopback.send(
            NiuBleFileEvent.TransferStart(
                metadata = ByteArray(11),
                totalBytes = 100,
                chunkCount = 2,
                payloadBudget = 82,
                groupSize = 30,
            ),
        )
        assertFalse(rejected)
        assertNull(loopback.transferFileInfo)

        val mismatch = NiuBleLocalLoopbackSession(mtu = 100, protocolVersion = 21)
        assertFalse(
            mismatch.send(
                NiuBleFileEvent.TransferStart(
                    metadata = niuBleMetadata(length = 99),
                    totalBytes = 100,
                    chunkCount = 2,
                    payloadBudget = 82,
                    groupSize = 30,
                ),
            ),
        )
        assertNull(mismatch.transferFileInfo)
    }

    @Test fun innerAckDecodesSuccessAndMissingIndexesInWindow() {
        val success = niuBleDecodeInnerAck(
            data = ByteArray(14),
            connectionId = 9,
            expectedThroughIndex = 29,
            groupStart = 0,
            groupEnd = 29,
        )
        assertTrue(success is NiuBleInnerAckResult.Accepted)
        val acceptedSuccess = success as NiuBleInnerAckResult.Accepted
        assertEquals(9L, acceptedSuccess.ack.connectionId)
        assertEquals(29, acceptedSuccess.ack.throughIndex)
        assertTrue(acceptedSuccess.ack.missing.isEmpty())
        assertEquals(NiuBleAckStatusSuccess, acceptedSuccess.status)

        val missingData = ByteArray(14).also {
            it[0] = 1
            it[1] = 2
            it[2] = 0; it[3] = 12
            it[4] = 0; it[5] = 14
        }
        val missing = niuBleDecodeInnerAck(missingData, 9, 15, 10, 15)
        assertTrue(missing is NiuBleInnerAckResult.Accepted)
        assertEquals(listOf(12, 14), (missing as NiuBleInnerAckResult.Accepted).ack.missing)

        val encoded = niuBleEncodeInnerAck(15, listOf(10, 15))
        assertEquals(14, encoded.size)
        assertEquals(
            listOf(10, 15),
            (niuBleDecodeInnerAck(encoded, 9, 15, 10, 15) as NiuBleInnerAckResult.Accepted)
                .ack.missing,
        )
    }

    @Test fun innerAckRejectsInvalidLengthsCountsAndWindows() {
        assertRejected("长度", niuBleDecodeInnerAck(ByteArray(13), 9, 15, 10, 15))
        assertRejected("窗口", niuBleDecodeInnerAck(ByteArray(14), 9, 15, 16, 15))
        assertRejected("窗口", niuBleDecodeInnerAck(ByteArray(14), 9, 14, 10, 15))

        val successWithCount = ByteArray(14).also { it[1] = 1 }
        assertRejected("计数非零", niuBleDecodeInnerAck(successWithCount, 9, 15, 10, 15))

        val missingWithZero = ByteArray(14).also { it[0] = 1 }
        assertRejected("缺片数量无效", niuBleDecodeInnerAck(missingWithZero, 9, 15, 10, 15))

        val missingWithSeven = ByteArray(14).also {
            it[0] = 1
            it[1] = 7
        }
        assertRejected("缺片数量无效", niuBleDecodeInnerAck(missingWithSeven, 9, 15, 10, 15))

        val duplicate = ByteArray(14).also {
            it[0] = 1
            it[1] = 2
            it[3] = 12
            it[5] = 12
        }
        assertRejected("重复", niuBleDecodeInnerAck(duplicate, 9, 15, 10, 15))

        val outOfWindow = ByteArray(14).also {
            it[0] = 1
            it[1] = 2
            it[3] = 9
            it[5] = 16
        }
        assertRejected("越界", niuBleDecodeInnerAck(outOfWindow, 9, 15, 10, 15))
    }

    @Test fun innerAckRejectsFailureStatusesAndUnknownValues() {
        fun status(value: Int) = ByteArray(14).also { it[0] = value.toByte() }
        assertRejected("CRC", niuBleDecodeInnerAck(status(2), 9, 15, 10, 15))
        assertRejected("不稳定", niuBleDecodeInnerAck(status(3), 9, 15, 10, 15))
        assertRejected("序号", niuBleDecodeInnerAck(status(4), 9, 15, 10, 15))
        assertRejected("未知", niuBleDecodeInnerAck(status(9), 9, 15, 10, 15))
    }

    @Test fun echoedUInt32IndexMustMatchTheExpectedWindow() {
        val group = ByteArray(14)
        val echoed = ByteArray(18).also {
            it[0] = 0; it[1] = 0; it[2] = 0; it[3] = 15
            group.copyInto(it, 4)
        }
        val accepted = niuBleDecodeInnerAck(echoed, 9, 15, 10, 15)
        assertTrue(accepted is NiuBleInnerAckResult.Accepted)
        assertEquals(15, (accepted as NiuBleInnerAckResult.Accepted).ack.throughIndex)

        val stale = echoed.copyOf().also {
            it[0] = 0; it[1] = 0; it[2] = 0; it[3] = 14
        }
        assertRejected("索引不匹配", niuBleDecodeInnerAck(stale, 9, 15, 10, 15))
    }

    private fun assertRejected(expected: String, result: NiuBleInnerAckResult) {
        assertTrue(result is NiuBleInnerAckResult.Rejected)
        assertTrue(
            (result as NiuBleInnerAckResult.Rejected).reason,
            result.reason.contains(expected),
        )
    }

    private class FakeSession(
        private val disconnectAtSend: Int? = null,
        val sessionId: Long = 9,
        private val disconnectOnAck: Boolean = false,
        private val changeConnectionOnAck: Boolean = false,
        private val ack: (Int) -> NiuBleFileAck?,
    ) : NiuBleFileSession {
        override var connectionId: Long = sessionId
            private set
        override var ready: Boolean = true
            private set
        override val mtu: Int = 100
        override val protocolVersion: Int = 21
        var sends: Int = 0
            private set
        private var lastThrough: Int? = null

        override fun send(event: NiuBleFileEvent): Boolean {
            sends++
            if (disconnectAtSend != null && sends >= disconnectAtSend) ready = false
            if (!ready) return false
            if (event is NiuBleFileEvent.ConfirmRequest) lastThrough = event.throughIndex
            return true
        }

        override fun receiveAck(timeoutMillis: Long): NiuBleFileAck? {
            val through = lastThrough ?: return null
            lastThrough = null
            val result = ack(through)
            if (result != null) {
                if (disconnectOnAck) ready = false
                if (changeConnectionOnAck) connectionId += 1
            }
            return result
        }
    }
}
