package com.example.carwithin

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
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
