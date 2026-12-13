package com.example.carwithin

import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Test
import java.net.Inet4Address
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/** A local, synthetic dash. No network traffic leaves loopback. */
class CycloneSessionTest {
    @Test fun dualControlAndRenewal() = exercise(InstrumentModel.ZONGSHEN_RC401)
    @Test fun rt250Negotiation() = exercise(InstrumentModel.ZONGSHEN_RT250)

    private fun exercise(model: InstrumentModel) {
        val local = InetAddress.getByName("127.0.0.1") as Inet4Address
        val profile = checkNotNull(model.profile)
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val connection = TailingConnection(context, P2pController.Route(null, "lo", local, local, null),
            profile, object : MirrorSession.Listener {
                override fun finished() = Unit
                override fun log(message: String) = Unit
                override fun stats(message: String) = Unit
            })
        val executor = Executors.newSingleThreadExecutor()
        val clients = mutableListOf<Socket>()
        fun client(port: Int) = Socket(local, port).apply { soTimeout = 4500; clients.add(this) }
        fun control() = client(10922).apply {
            getOutputStream().write(TailingProtocol.message(0x10010, """{"HUID":"test-dash"}"""))
            val reply = TailingProtocol.read(getInputStream(), true)
            assertEquals(0x10011, reply.command())
            assertTrue(String(reply.payload()).contains(profile.pxcPackage("")))
        }
        fun expect(s: Socket, id: Int) {
            assertEquals(id, TailingProtocol.read(s.getInputStream(), true).command())
        }
        try {
            ServerSocket(10930, 1, local).use { wake ->
                wake.soTimeout = 8000
                val started = executor.submit { connection.start() }
                wake.accept().use { peer ->
                    peer.soTimeout = 3500
                    assertEquals(0x70000010, TailingProtocol.read(peer.getInputStream()).command())
                    peer.getOutputStream().write(TailingProtocol.message(0x70000011, """{"status":true}"""))
                }
                val main = control()
                val other = if (profile.rc401()) control() else null
                client(10920)
                val media = client(10921)
                val size = ByteBuffer.allocate(4).order(ByteOrder.LITTLE_ENDIAN)
                    .putShort(profile.width().toShort()).putShort(profile.height().toShort()).array()
                fun mediaRequest(id: Int, body: ByteArray?) {
                    media.getOutputStream().write(TailingProtocol.auxiliary(id, 42, body))
                    val reply = TailingProtocol.readAuxiliary(media.getInputStream())
                    assertEquals(id + 1, reply.command())
                    assertEquals(42, reply.token())
                }
                mediaRequest(16, size)
                mediaRequest(112, null)
                started.get(4, TimeUnit.SECONDS)
                assertEquals(profile.width(), connection.mediaWidth())
                assertEquals(profile.height(), connection.mediaHeight())
                if (other != null) {
                    repeat(2) { expect(main, 0x201d0); expect(other, 0x201d0) }
                    expect(main, 0x70000000)
                    expect(main, 0x201d0)
                    expect(other, 0x201d0)
                }
                connection.close()
                assertEquals(-1, main.getInputStream().read())
            }
        } finally {
            connection.close()
            clients.forEach { it.close() }
            executor.shutdownNow()
        }
    }
}
