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
