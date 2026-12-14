package com.example.carwithin

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class NiuKqiAuthorizedSdkTest {
    private class FakeHost : NiuKqiAuthHost {
        private class Attempt(val callback: (NiuKqiAuthResult) -> Unit)

        val attempts = mutableListOf<Attempt>()
        var accept = true

        override fun authenticate(
            credentials: NiuKqiCredentials,
            generation: Long,
            callback: (NiuKqiAuthResult) -> Unit,
        ): Boolean {
            attempts += Attempt(callback)
            return accept
        }

        fun authorize(index: Int) {
            attempts[index].callback(NiuKqiAuthResult.Authorized("00"))
        }

        fun reject(index: Int) {
            attempts[index].callback(NiuKqiAuthResult.Rejected(1, "synthetic"))
        }

        fun fail(index: Int) {
            attempts[index].callback(NiuKqiAuthResult.Failed("synthetic"))
        }
    }

    private val context = NiuLiveConnectionContext("AA:BB:CC:DD:EE:FF", 5L, 20)
    private val credentials = NiuKqiCredentials(
        bleMac = "AA:BB:CC:DD:EE:FF",
        blePassword = "synthetic-secret",
        protocolVersion = 20,
    )

    private fun session(host: NiuKqiAuthHost) =
        NiuKqiAuthorizedSdkSession(context, credentials, host)

    private fun request(runId: Long, attemptId: Long) = NiuVehicleAuthRequest(
        runId = runId,
        attemptId = attemptId,
        generation = context.generation,
        attempt = 1,
        maxAttempts = NIU_VEHICLE_AUTH_MAX_ATTEMPTS,
        timeoutMillis = NIU_VEHICLE_AUTH_TIMEOUT_MILLIS,
        origin = NiuVehicleAuthOrigin.AUTHORIZED_ADAPTER,
    )

    @Test
    fun lateOrDuplicateResultFromCancelledAttemptNeverDisturbsTheActiveRetry() {
        val host = FakeHost()
        val session = session(host)
        val responsesA = mutableListOf<NiuVehicleAuthResponse>()
        val responsesB = mutableListOf<NiuVehicleAuthResponse>()

        val first = request(runId = 1L, attemptId = 1L)
        assertTrue(session.submit(first) { responsesA += it })
        session.cancel(first)

        val retry = request(runId = 1L, attemptId = 2L)
        assertTrue(session.submit(retry) { responsesB += it })

        host.authorize(0)
        assertFalse(session.isAuthorized())
        assertTrue(responsesA.isEmpty())
        assertTrue(responsesB.isEmpty())

        // Cancelling the old attempt again must not clear the active retry.
        session.cancel(first)
        host.authorize(1)
        assertTrue(session.isAuthorized())
        assertEquals(1, responsesB.size)
        assertTrue(responsesB.single() is NiuVehicleAuthResponse.Accepted)
        assertTrue(responsesA.isEmpty())

        // The same completion delivered twice is consumed only once.
        host.authorize(1)
        assertEquals(1, responsesB.size)
        assertTrue(responsesA.isEmpty())

        session.close()
        assertFalse(session.isAuthorized())
        assertEquals(0L, session.generation())
        host.authorize(1)
        assertEquals(1, responsesB.size)
    }

    @Test
    fun failedDispatchAndCloseMakeLateCallbacksInert() {
        val host = FakeHost()
        host.accept = false
        val session = session(host)
        val responses = mutableListOf<NiuVehicleAuthResponse>()

        assertFalse(session.submit(request(2L, 3L)) { responses += it })
        host.authorize(0)
        assertFalse(session.isAuthorized())
        assertTrue(responses.isEmpty())

        host.accept = true
        val pending = request(2L, 4L)
        assertTrue(session.submit(pending) { responses += it })
        session.close()
        host.authorize(1)
        assertFalse(session.isAuthorized())
        assertTrue(responses.isEmpty())
    }

    @Test
    fun rejectionAndTransientFailureStayInertAfterCancellation() {
        val host = FakeHost()
        val session = session(host)
        val responses = mutableListOf<NiuVehicleAuthResponse>()

        val rejected = request(3L, 5L)
        assertTrue(session.submit(rejected) { responses += it })
        session.cancel(rejected)
        host.reject(0)
        assertFalse(session.isAuthorized())
        assertTrue(responses.isEmpty())

        val transient = request(3L, 6L)
        assertTrue(session.submit(transient) { responses += it })
        session.cancel(transient)
        host.fail(1)
        assertFalse(session.isAuthorized())
        assertTrue(responses.isEmpty())
    }
}
