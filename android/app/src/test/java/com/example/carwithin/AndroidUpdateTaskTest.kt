package com.example.carwithin

import kotlinx.coroutines.*
import org.junit.Assert.*
import org.junit.Test
import java.net.SocketTimeoutException
import java.util.concurrent.CountDownLatch

class AndroidUpdateTaskTest {
    @Test fun stalledCheckStopsAtDeadline() {
        val error = assertThrows(SocketTimeoutException::class.java) {
            runBlocking { withUpdateTimeout(50) { awaitCancellation() } }
        }
        assertEquals("检查更新超时", error.message)
        assertEquals("ok", runBlocking { withUpdateTimeout(1000) { "ok" } })
        assertNull(runBlocking { withUpdateTimeout(1000) { null as String? } })
    }

    @Test fun cancelledStalledWorkerDoesNotDelayNextCheck() = runBlocking {
        val gate = CountDownLatch(1)
        val started = CompletableDeferred<Unit>()
        try {
            val stuck = launch(Dispatchers.Default) {
                updateIo { active ->
                    started.complete(Unit)
                    while (gate.count != 0L) {
                        try { gate.await() } catch (_: InterruptedException) { /* simulate stuck DNS */ }
                    }
                    active()
                    null
                }
            }
            started.await()
            withTimeout(1000) { stuck.cancelAndJoin() }
            assertEquals(42, withUpdateTimeout(2000) { updateIo { active -> active(); 42 } })
        } finally {
            gate.countDown()
        }
    }
}
