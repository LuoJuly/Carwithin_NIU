package com.example.carwithin

import org.junit.Assert.*
import org.junit.Test
import javax.crypto.Cipher
import javax.crypto.spec.SecretKeySpec

class NiuHotspot20Test {
    private val profile = NiuJoinProfile("测试", "abcdefgh")
    private val key = "00".repeat(16)
    private val idle = byteArrayOf(78,87,0,2,0,3,0).copyOf(40)
    private val ready = byteArrayOf(78,87,0,1,10,1,1,7,2,2,3,3).copyOf(40)
    private fun packet(type: Int, index: Int, body: ByteArray = ByteArray(16)): ByteArray {
        val head = byteArrayOf(1, type.toByte(), index.toByte()) + body
        return head + head.sum().toByte()
    }
    private fun crypt(data: ByteArray) = Cipher.getInstance("AES/ECB/NoPadding").run {
        init(Cipher.ENCRYPT_MODE, SecretKeySpec(ByteArray(16), "AES"))
        doFinal(data)
    }
    private fun replies(bytes: ByteArray): List<ByteArray> {
        val cipher = crypt(bytes.copyOf(48))
        return (0..2).map { packet(if (it == 0) 0xa1 else 0x81, 2-it, cipher.copyOfRange(it*16, it*16+16)) }
    }

    private fun hex(s: String) = NiuKqiCrypto.hexToBytes(s)

    @Test fun protocol21WireExamplesAndIsolation() {
        val setup = NiuHotspot20.configure(profile, 21)
        assertArrayEquals(hex("5aa50023133c333334343f333334343d33333919e8be1be2c83e33333b9495969798999a9b4796"), setup.frame)
        assertFalse(setup.isQuery)
        val ok = hex("5aa500049333c996")
        assertNull(setup.receive(packet(0xb3, 0)))
        assertNull(setup.receive(hex("5aa5002b81818a33343d34343a35353636333333333333333333333333333333333333333333333333333333336696")))
        assertArrayEquals(byteArrayOf(1), setup.receive(ok))
        assertNull(setup.receive(ok))
        for (bad in listOf(hex("5aa500049334ca96"), hex("5aa50004d3330996"), ok + ok, ok.copyOf(6),
            ok.clone().also { it[3]++ }, ok.clone().also { it[6]++ }, ok.clone().also { it[7]++ })) {
            val write = NiuHotspot20.configure(profile, 21)
            assertArrayEquals(byteArrayOf(), write.receive(bad))
            assertNull(write.receive(ok))
        }
        val read = NiuHotspot20.query(key, 21)
        assertTrue(read.isQuery)
        assertArrayEquals(hex("5aa50006014333890596"), read.frame)
        assertArrayEquals(hex("5aa5000601383362d396"), NiuHotspot20.query(key, 21, true).frame)
        assertNull(read.receive(ok))
        val response = hex("5aa5002b81818a33343d34343a35353636333333333333333333333333333333333333333333333333333333336696")
        assertArrayEquals(ready, read.receive(response))
        val wrongHeader = response.clone().also { it[5]++; it[6]-- }
        for (bad in listOf(hex("5aa50004c133f796"), wrongHeader, response + ok, response.copyOf(10),
            response.clone().also { it[7]++ })) {
            assertArrayEquals(byteArrayOf(), NiuHotspot20.query(key, 21).receive(bad))
        }
        assertNull(NiuHotspot20.query(key).receive(response))
    }

    @Test fun protocol21RequiresCurrentIdleSessionAndNeverWritesTwice() {
        var active = true
        var writes = 0
        var polls = 0
        val link = NiuPhoneHotspot20("test", 7, { if (active) key else null }, { true }, 21) { op, _ ->
            if (op.isQuery) {
                polls++
                op.receive(hex(if (polls == 1) "5aa5002b81818a33353336333333333333333333333333333333333333333333333333333333333333333333334d96" else "5aa5002b81818a33343d34343a35353636333333333333333333333333333333333333333333333333333333336696"))
            } else {
                writes++
                op.receive(hex("5aa500049333c996"))
            }
        }
        assertSame(NiuNetworkReply.Rejected, link.startHotConfig(profile, 1, 8, 5000))
        assertSame(NiuNetworkReply.Accepted, link.startHotConfig(profile, 1, 7, 5000))
        assertSame(NiuNetworkReply.Reusing, link.startHotConfig(profile, 1, 7, 5000))
        active = false
        assertNull(link.readTcpStatus(1, 7, 1000))
        assertEquals(2, polls)
        assertEquals(1, writes)
    }

    @Test fun dashboardHasNoCredentialsAndDoesNotInterruptAnActiveNetwork() {
        for (version in listOf(20, 21)) {
            var current = ready
            var count = 0
            val link = NiuPhoneHotspot20("test", 7, { key }, { true }, version) { op, _ ->
                if (op.isQuery) current else {
                    count++
                    val fields = if (version == 20) op.frame.copyOfRange(7, op.frame.size - 1)
                        else ByteArray(op.frame.size - 7) { (op.frame[it + 5] - 0x33).toByte() }
                    assertArrayEquals(hex("09000001000c00000101"), fields)
                    op.receive(if (version == 20) packet(0xb3, 0) else hex("5aa500049333c996"))
                }
            }
            val adapter = NiuHotspotAdapter(link)
            fun submit() = adapter.submitNetwork(NiuNetworkRequest.PrepareDashboard, 7, 5000)
            assertSame(NiuNetworkReply.Rejected, submit())
            current = idle
            assertSame(NiuNetworkReply.DashboardRequested, submit())
            assertFalse(adapter.dashboardTcpReady(500))
            current = idle.clone().also { it[4] = 2 }
            assertTrue(adapter.dashboardTcpReady(500))
            current = current.clone().also { it[39] = 2 }
            assertFalse(adapter.dashboardTcpReady(500))
            assertEquals(1, count)
        }
    }

    @Test fun configuredNetworkUsesOnlyModeFourAndChecksStatusAgain() {
        for (version in listOf(20, 21)) {
            var current = idle
            var writes = 0
            val link = NiuPhoneHotspot20("test", 7, { key }, { true }, version, supportsVehicleNetwork = true) { op, _ ->
                if (op.isQuery) current else {
                    writes++
                    if (version == 20) assertEquals(4, op.frame[11].toInt())
                    else assertArrayEquals(hex("5aa50023133c333334373f333334343d33333919e8be1be2c83e33333b9495969798999a9b4a96"), op.frame)
                    op.receive(if (version == 20) packet(0xb3, 0) else hex("5aa500049333c996"))
                }
            }
            val adapter = NiuHotspotAdapter(link)
            val request = NiuNetworkRequest.JoinConfiguredNetwork(profile)
            assertSame(NiuNetworkWaitRoute.HOTSPOT, adapter.networkWaitRoute)
            assertSame(NiuNetworkReply.Rejected, link.startHotConfig(profile, 1, 7, 5000))
            assertSame(NiuNetworkReply.Rejected, adapter.submitNetwork(request, 8, 5000))
            assertSame(NiuNetworkReply.Accepted, adapter.submitNetwork(request, 7, 5000))
            current = idle.clone().also { it[6] = 1 }
            assertSame(NiuNetworkReply.Observing, adapter.submitNetwork(request, 7, 5000))
            current = ready
            assertSame(NiuNetworkReply.Reusing, adapter.submitNetwork(NiuNetworkRequest.JoinPhoneHotspot(profile), 7, 5000))
            assertArrayEquals(ready, adapter.requestProjectionStatus(1000)?.data)
            assertEquals(1, writes)
        }
    }

    @Test fun channelBusyRequiresAnIntactMatchingNegativeReply() {
        for (version in listOf(20, 21)) {
            val busy = if (version == 21) hex("5aa50004d33c1296") else packet(0xf0, 0, byteArrayOf(9).copyOf(16))
            val link = NiuPhoneHotspot20("test", 7, { key }, { true }, version) { op, _ ->
                if (op.isQuery) idle else op.receive(busy)
            }
            assertSame(NiuNetworkReply.ChannelOccupied, link.startHotConfig(profile, 1, 7, 5000))
            busy[busy.lastIndex - 1]++
            assertSame(NiuNetworkReply.Rejected, link.startHotConfig(profile, 1, 7, 5000))
        }
    }

    @Test fun utf8LengthAndAcknowledgement() {
        val op = NiuHotspot20.configure(profile)
        assertEquals(40, op.frame.size)
        assertEquals("0133000000002009000001010c000001010a000006e6b58be8af950b0000086162636465666768",
            NiuKqiCrypto.bytesToHex(op.frame.dropLast(1).toByteArray()).lowercase())
        assertEquals(op.frame.dropLast(1).sum().toByte(), op.frame.last())
        assertNull(op.receive(packet(0xa1, 2)))
        assertArrayEquals(byteArrayOf(1), op.receive(packet(0xb3, 0)))
        assertNull(op.receive(packet(0xb3, 0)))
        for (bad in listOf(packet(0xf0, 0), packet(0xb3, 1),
            packet(0xb3, 0, byteArrayOf(1).copyOf(16)), packet(0xb3, 0).take(5).toByteArray(),
            packet(0xb3, 0).also { it[19]++ })) {
            assertArrayEquals(byteArrayOf(), NiuHotspot20.configure(profile).receive(bad))
        }
    }

    @Test fun encryptedReadChecksOrderChecksumAndHeader() {
        val op = NiuHotspot20.query(key)
        assertArrayEquals(packet(0x21, 0, crypt(byteArrayOf(16,0,86).copyOf(16))), op.frame)
        val (a,b,c) = replies(ready)
        assertNull(op.receive(a))
        assertArrayEquals(ready, op.receive(b+c))
        assertNull(op.receive(c))
        for (bad in listOf(a+a+c, a+c+b, a+b+c+c, packet(0xe1, 0),
            (a+b+c).also { it[21]++ }, replies(ByteArray(40)).reduce { x,y -> x+y })) {
            assertArrayEquals(byteArrayOf(), NiuHotspot20.query(key).receive(bad))
        }
    }

    @Test fun noPasswordBeforeIdleAndNoRepeatForConnected() {
        for (state in listOf(ready, idle, idle.clone().also { it[6] = 1 }, idle.clone().also { it[7] = 99 },
            idle.clone().also { it[4] = 2 }, ByteArray(40))) {
            var writes = 0
            val link = NiuPhoneHotspot20("FX", 7, { key }, { true }) { op, _ ->
                if (op.frame.size == 20) op.receive(replies(state).reduce { x,y -> x+y })
                else { writes++; op.receive(packet(0xb3, 0)) }
            }
            assertSame(NiuNetworkReply.Rejected, link.startHotConfig(profile, 1, 8, 5000))
            assertSame(NiuNetworkReply.Rejected, link.startHotConfig(profile, 4, 7, 5000))
            val expected = when {
                state === idle -> NiuNetworkReply.Accepted
                state === ready -> NiuNetworkReply.Reusing
                state[6].toInt() == 1 -> NiuNetworkReply.Observing
                else -> NiuNetworkReply.Rejected
            }
            assertSame(expected, link.startHotConfig(profile, 1, 7, 5000))
            assertEquals(if (state === idle) 1 else 0, writes)
        }
    }

    @Test fun joiningAndPartialStatusOnlyPollUntilFreshAddress() {
        for (state in listOf(idle.clone().also { it[6] = 3 }, ready.clone().also { it[9] = 1 },
            byteArrayOf(78,87,0,3,1).copyOf(40), ready.clone().also { it.fill(0, 4, 8) })) {
            var reads = 0
            val link = NiuPhoneHotspot20("FX", 7, { key }, { true }) { op, _ ->
                assertEquals(20, op.frame.size)
                if (reads++ == 0) state else ready
            }
            val adapter = NiuHotspotAdapter(link)
            assertSame(NiuNetworkReply.Observing, adapter.submitNetwork(NiuNetworkRequest.JoinPhoneHotspot(profile), 7, 5000))
            assertArrayEquals(ready, adapter.requestProjectionStatus(1000)!!.data)
            assertEquals(2, reads)
        }
    }

    @Test fun staleAndMissingRepliesNeverSucceed() {
        var active = true
        var count = 0
        val link = NiuPhoneHotspot20("FX", 7, { if (active) key else null }, { true }) { _, _ ->
            count++
            if (count == 1) idle else null
        }
        assertSame(NiuNetworkReply.Rejected, link.startHotConfig(profile, 1, 7, 5000))
        assertEquals(2, count)
        active = false
        assertNull(link.readTcpStatus(1, 7, 1500))
        assertEquals(2, count)
    }
}
