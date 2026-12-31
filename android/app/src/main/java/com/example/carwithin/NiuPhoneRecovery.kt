package com.example.carwithin

/** Only a previously authorized, successfully streaming session can request a new BLE lease. */
internal object NiuPhoneRecovery {
    const val MAX_ATTEMPTS = 5
    const val AUTH_WINDOW_MS = 15_000L

    fun eligible(
        sentWithSetup: Boolean, attempts: Int, launchDigest: String?, currentDigest: String?,
        sameOwner: Boolean, linkFree: Boolean, manualTarget: String,
    ): Boolean = sentWithSetup && attempts in 0 until MAX_ATTEMPTS &&
        !launchDigest.isNullOrBlank() && launchDigest == currentDigest &&
        sameOwner && linkFree && manualTarget.isBlank()

    /** Read the currently authorized vehicle only. No credential write, search or IP fallback. */
    fun readStatus(session: NiuProjectionSessionCoordinator, digest: String): NiuVehicleProjectionInfo? {
        val adapter = session.networkSetup as? NiuHotspotAdapter ?: return null
        if (adapter.setupDeviceDigest != digest || !session.isReady()) return null
        if (!adapter.fxPhoneHotspotCapable) return session.queryProjectionInfo(2000L)
        val token = adapter.beginFxPhoneAttempt()
        if (token <= 0) return null
        return try {
            session.queryFxProjectionInfo(token, 2000L)
        } finally {
            adapter.endFxPhoneAttempt(token)
        }
    }
}
