package com.example.carwithin

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class NiuBleAdaptiveTransferTest {
    private fun transfer(upper: Int = 60) = NiuBleAdaptiveTransfer(
        upperQuality = upper,
        latencyHighMs = 900,
        latencyHealthyMs = 500,
        healthyFramesToRecover = 3,
        qualityDegradeStep = 8,
        qualityRecoverStep = 4,
        initialBackoffMs = 100,
        maxBackoffMs = 1500,
        backoffRecoverStepMs = 100,
    )

    @Test fun lowLatencyKeepsQualityAndManualShortestInterval() {
        val adaptive = transfer()
        assertFalse(adaptive.record(durationMs = 200, retransmits = 0))
        assertEquals(60, adaptive.quality)
        assertEquals(0L, adaptive.backoffMs)
        assertEquals(300L, adaptive.intervalMs(baseIntervalMs = 300))
        assertEquals(100L, adaptive.remainingDelayMs(300, elapsedMs = 200))
        assertEquals(0L, adaptive.remainingDelayMs(0, elapsedMs = 0))
        assertEquals(0L, adaptive.remainingDelayMs(0, elapsedMs = 500))
    }

    @Test fun highLatencyDegradesQualityAndBacksOffIntervalThenDeductsElapsed() {
        val adaptive = transfer()
        assertTrue(adaptive.record(durationMs = 1200, retransmits = 0))
        assertEquals(52, adaptive.quality)
        assertEquals(100L, adaptive.backoffMs)
        assertEquals(400L, adaptive.intervalMs(baseIntervalMs = 300))
        assertEquals(150L, adaptive.remainingDelayMs(300, elapsedMs = 250))
        assertEquals(0L, adaptive.remainingDelayMs(300, elapsedMs = 500))
        assertTrue(adaptive.record(durationMs = 1300, retransmits = 0))
        assertEquals(44, adaptive.quality)
        assertEquals(200L, adaptive.backoffMs)
        assertEquals(500L, adaptive.intervalMs(baseIntervalMs = 300))
    }

    @Test fun retransmitsCountAsStressEvenWhenConfirmationWasFast() {
        val adaptive = transfer()
        assertTrue(adaptive.record(durationMs = 100, retransmits = 1))
        assertEquals(52, adaptive.quality)
        assertEquals(100L, adaptive.backoffMs)
        assertEquals(100L, adaptive.intervalMs(baseIntervalMs = 0))
    }

    @Test fun consecutiveHealthyFramesRecoverQualityAndIntervalGradually() {
        val adaptive = transfer()
        adaptive.record(1500, 0)
        adaptive.record(1500, 0)
        assertEquals(44, adaptive.quality)
        assertEquals(200L, adaptive.backoffMs)

        adaptive.record(300, 0)
        adaptive.record(300, 0)
        assertEquals(44, adaptive.quality)
        assertEquals(200L, adaptive.backoffMs)
        adaptive.record(300, 0)
        assertEquals(48, adaptive.quality)
        assertEquals(100L, adaptive.backoffMs)
        adaptive.record(300, 0)
        assertEquals(52, adaptive.quality)
        assertEquals(0L, adaptive.backoffMs)
        repeat(20) { adaptive.record(300, 0) }
        assertEquals(60, adaptive.quality)
        assertEquals(0L, adaptive.backoffMs)
    }

    @Test fun mediumLatencyBreaksRecoveryStreakWithoutChangingState() {
        val adaptive = transfer()
        adaptive.record(1500, 0)
        adaptive.record(300, 0)
        adaptive.record(300, 0)
        adaptive.record(700, 0)
        assertEquals(0, adaptive.healthyStreak)
        assertEquals(52, adaptive.quality)
        assertEquals(100L, adaptive.backoffMs)
    }

    @Test fun userQualityIsCeilingAndBoundsNeverAccumulatePermanently() {
        val adaptive = transfer(upper = 30)
        assertEquals(30, adaptive.upperQuality)
        assertEquals(30, adaptive.quality)
        repeat(100) { adaptive.record(2000, 2) }
        assertEquals(1, adaptive.quality)
        assertEquals(1500L, adaptive.backoffMs)
        assertEquals(1800L, adaptive.intervalMs(baseIntervalMs = 300))
        repeat(500) { adaptive.record(100, 0) }
        assertEquals(30, adaptive.quality)
        assertEquals(0L, adaptive.backoffMs)
        assertEquals(30L, adaptive.intervalMs(baseIntervalMs = 30))

        adaptive.updateUpperQuality(12)
        assertEquals(12, adaptive.upperQuality)
        assertTrue(adaptive.quality <= 12)
        adaptive.updateUpperQuality(5)
        assertEquals(5, adaptive.quality)
        assertEquals(5, adaptive.qualityForNextFrame(forceFull = true))
    }

    @Test fun forcedFullFramesUseConfiguredQualityAndBaseIntervalWithoutReset() {
        val adaptive = transfer()
        adaptive.record(1500, 0)
        adaptive.record(1500, 0)
        assertEquals(44, adaptive.quality)
        assertEquals(60, adaptive.qualityForNextFrame(forceFull = true))
        assertEquals(44, adaptive.qualityForNextFrame())
        assertEquals(300L, adaptive.intervalMs(300, forceFull = true))
        assertEquals(500L, adaptive.intervalMs(300, forceFull = false))
        assertEquals(44, adaptive.quality)
        assertEquals(200L, adaptive.backoffMs)
    }

    @Test fun resetClearsDegradationForNewSessionAndManualSpeedIsNotClampedTo300() {
        val adaptive = transfer()
        adaptive.record(2000, 3)
        adaptive.reset(25)
        assertEquals(25, adaptive.quality)
        assertEquals(0L, adaptive.backoffMs)
        assertEquals(0, adaptive.healthyStreak)
        val manual = NiuPhotoOptions(values = mapOf(NiuPhotoField.INTERVAL to 0))
        assertEquals(0L, manual.intervalMs(10))
        assertFalse(manual.adaptiveTransfer)
        assertFalse(manual.autoReconnect)
    }

    @Test fun reconnectRequiresExplicitOptInAndUsesBoundIdentity() {
        val reconnect = NiuBleAutoReconnect(backoffMs = listOf(500L, 1500L, 3000L))
        assertFalse(reconnect.arm(""))
        assertTrue(reconnect.arm("AA:BB"))
        assertFalse(reconnect.onUnexpectedDisconnect(enabled = false, nowMs = 0))
        assertEquals(NiuBleAutoReconnectPhase.READY, reconnect.phase)
        assertTrue(reconnect.onUnexpectedDisconnect(enabled = true, nowMs = 100))
        assertEquals(NiuBleAutoReconnectPhase.WAITING, reconnect.phase)
        assertEquals(500L, reconnect.waitingRemainingMs(100))
        assertNull(reconnect.nextAttempt(599))
        val first = reconnect.nextAttempt(600)
        assertNotNull(first)
        assertEquals(1, first!!.attempt)
        assertEquals("AA:BB", first.identity)
        assertEquals(1, reconnect.attemptCount)
    }

    @Test fun reconnectExhaustsAfterBoundedBackoffAttempts() {
        val reconnect = NiuBleAutoReconnect(maxAttempts = 3, backoffMs = listOf(10L, 20L, 30L))
        assertTrue(reconnect.arm("dev"))
        assertTrue(reconnect.onUnexpectedDisconnect(true, 0))
        val first = reconnect.nextAttempt(10)!!
        assertTrue(reconnect.onAttemptFailed(first.token, 10, "connect"))
        assertEquals(20L, reconnect.waitingRemainingMs(10))
        val second = reconnect.nextAttempt(30)!!
        assertEquals(2, second.attempt)
        assertTrue(reconnect.onAttemptFailed(second.token, 30, "connect"))
        assertEquals(30L, reconnect.waitingRemainingMs(30))
        val third = reconnect.nextAttempt(60)!!
        assertEquals(3, third.attempt)
        assertFalse(reconnect.onAttemptFailed(third.token, 60, "connect"))
        assertEquals(NiuBleAutoReconnectPhase.EXHAUSTED, reconnect.phase)
        assertNull(reconnect.nextAttempt(10_000))
        assertFalse(reconnect.onUnexpectedDisconnect(true, 10_000))
        assertFalse(reconnect.onConnected(third.token))
    }

    @Test fun reconnectWaitsForFreshAuthorizationBeforeResume() {
        val reconnect = NiuBleAutoReconnect(backoffMs = listOf(10L, 20L, 30L))
        assertTrue(reconnect.arm("dev"))
        assertTrue(reconnect.onUnexpectedDisconnect(true, 0))
        val attempt = reconnect.nextAttempt(10)!!
        assertFalse(reconnect.onAuthorizationAvailable(attempt.token))
        assertTrue(reconnect.onConnected(attempt.token))
        assertEquals(NiuBleAutoReconnectPhase.WAITING_AUTHORIZATION, reconnect.phase)
        assertFalse(reconnect.onAuthorizationAvailable(attempt.token + 99))
        assertTrue(reconnect.onAuthorizationAvailable(attempt.token))
        assertEquals(NiuBleAutoReconnectPhase.RESUMED, reconnect.phase)
        assertTrue(reconnect.onUnexpectedDisconnect(true, 1000))
        assertEquals(NiuBleAutoReconnectPhase.WAITING, reconnect.phase)
        assertEquals(0, reconnect.attemptCount)
    }

    @Test fun reconnectCancelRejectsOldCallbacksAndAllowsFreshArm() {
        val reconnect = NiuBleAutoReconnect(backoffMs = listOf(10L, 20L, 30L))
        assertTrue(reconnect.arm("dev"))
        assertTrue(reconnect.onUnexpectedDisconnect(true, 0))
        val attempt = reconnect.nextAttempt(10)!!
        reconnect.cancel("user")
        assertEquals(NiuBleAutoReconnectPhase.CANCELLED, reconnect.phase)
        assertFalse(reconnect.onConnected(attempt.token))
        assertFalse(reconnect.onAuthorizationAvailable(attempt.token))
        assertFalse(reconnect.onAttemptFailed(attempt.token, 20, "late"))
        assertTrue(reconnect.nextAttempt(100) == null)
        assertTrue(reconnect.arm("dev"))
        assertTrue(reconnect.onUnexpectedDisconnect(true, 100))
        val fresh = reconnect.nextAttempt(110)!!
        assertTrue(fresh.token != attempt.token)
        assertTrue(reconnect.onConnected(fresh.token))
    }

    @Test fun authorizationRejectionStopsRestartUntilManualArm() {
        val reconnect = NiuBleAutoReconnect(backoffMs = listOf(10L, 20L, 30L))
        assertTrue(reconnect.arm("dev"))
        assertTrue(reconnect.onUnexpectedDisconnect(true, 0))
        val attempt = reconnect.nextAttempt(10)!!
        assertTrue(reconnect.onConnected(attempt.token))
        assertTrue(reconnect.rejectAuthorization(attempt.token, "denied"))
        assertEquals(NiuBleAutoReconnectPhase.MANUAL_RETRY, reconnect.phase)
        assertNull(reconnect.nextAttempt(1000))
        assertFalse(reconnect.onUnexpectedDisconnect(true, 1000))
        assertFalse(reconnect.onAttemptFailed(attempt.token, 1000, "late"))
        assertFalse(reconnect.onAuthorizationAvailable(attempt.token))
    }

    @Test fun reconnectWaitDecisionTerminatesInvalidResumedSessionAndUnexpectedStates() {
        assertEquals(
            NiuBleReconnectWaitDecision.Continue(120L),
            niuBleReconnectWaitDecision(
                status = NiuBleReconnectStatus.Waiting(1, 3, 500L),
                nowMs = 1_000L,
                startedAtMs = 0L,
                resumedAtMs = null,
                freshSessionReady = false,
            ),
        )
        assertEquals(
            NiuBleReconnectWaitDecision.Resume,
            niuBleReconnectWaitDecision(
                status = NiuBleReconnectStatus.Resumed,
                nowMs = 1_000L,
                startedAtMs = 0L,
                resumedAtMs = null,
                freshSessionReady = true,
            ),
        )
        assertEquals(
            NiuBleReconnectWaitDecision.Continue(100L),
            niuBleReconnectWaitDecision(
                status = NiuBleReconnectStatus.Resumed,
                nowMs = 1_500L,
                startedAtMs = 0L,
                resumedAtMs = 1_000L,
                freshSessionReady = false,
                resumeGraceMs = 3_000L,
            ),
        )
        val invalidResumed = niuBleReconnectWaitDecision(
            status = NiuBleReconnectStatus.Resumed,
            nowMs = 4_000L,
            startedAtMs = 0L,
            resumedAtMs = 1_000L,
            freshSessionReady = false,
            resumeGraceMs = 3_000L,
        )
        assertTrue(invalidResumed is NiuBleReconnectWaitDecision.Stop)
        assertTrue((invalidResumed as NiuBleReconnectWaitDecision.Stop).message.contains("手动重试"))

        val failed = niuBleReconnectWaitDecision(
            status = NiuBleReconnectStatus.Failed("车辆重新授权未通过"),
            nowMs = 1_000L,
            startedAtMs = 0L,
            resumedAtMs = null,
            freshSessionReady = false,
        )
        assertEquals(NiuBleReconnectWaitDecision.Stop("车辆重新授权未通过"), failed)
        assertEquals(
            NiuBleReconnectWaitDecision.Stop("用户停止"),
            niuBleReconnectWaitDecision(
                status = NiuBleReconnectStatus.Cancelled("用户停止"),
                nowMs = 1_000L,
                startedAtMs = 0L,
                resumedAtMs = null,
                freshSessionReady = false,
            ),
        )
        val idle = niuBleReconnectWaitDecision(
            status = NiuBleReconnectStatus.Idle,
            nowMs = 1_000L,
            startedAtMs = 0L,
            resumedAtMs = null,
            freshSessionReady = false,
        )
        assertTrue(idle is NiuBleReconnectWaitDecision.Stop)
        assertTrue((idle as NiuBleReconnectWaitDecision.Stop).message.contains("手动重试"))

        val timeout = niuBleReconnectWaitDecision(
            status = NiuBleReconnectStatus.WaitingAuthorization(1, 3),
            nowMs = NiuBleReconnectWaitLimitMs,
            startedAtMs = 0L,
            resumedAtMs = null,
            freshSessionReady = false,
        )
        assertTrue(timeout is NiuBleReconnectWaitDecision.Stop)
        assertTrue((timeout as NiuBleReconnectWaitDecision.Stop).message.contains("手动重试"))
    }

    @Test fun reconnectAfterResumedCanRecoverAgainWithFreshToken() {
        val reconnect = NiuBleAutoReconnect(backoffMs = listOf(10L, 20L, 30L))
        assertTrue(reconnect.arm("dev"))
        assertTrue(reconnect.onUnexpectedDisconnect(true, 0))
        val first = reconnect.nextAttempt(10)!!
        assertTrue(reconnect.onConnected(first.token))
        assertTrue(reconnect.onAuthorizationAvailable(first.token))
        assertEquals(NiuBleAutoReconnectPhase.RESUMED, reconnect.phase)
        assertTrue(reconnect.onUnexpectedDisconnect(true, 1000))
        assertEquals(NiuBleAutoReconnectPhase.WAITING, reconnect.phase)
        val second = reconnect.nextAttempt(1010)!!
        assertEquals(1, second.attempt)
        assertTrue(second.token != first.token)
        assertTrue(reconnect.onConnected(second.token))
        assertTrue(reconnect.onAuthorizationAvailable(second.token))
        assertEquals(NiuBleAutoReconnectPhase.RESUMED, reconnect.phase)
    }
}
