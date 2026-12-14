package com.example.carwithin

/**
 * Live NIU authorization provider backed by the KQi/Link BLE handshake.
 *
 * It is installed by the host ([NiuBleSection]) only when the user has supplied
 * credentials for their own vehicle. Without credentials [connect] returns null,
 * which keeps the existing "no factory" behaviour.
 *
 * Scope note: this adapter proves the vehicle authorized this phone. It does not
 * invent projection, image or navigation capabilities; those stay optional and
 * absent until a real business protocol implementation provides them.
 */
internal interface NiuKqiAuthHost {
    /**
     * Runs the handshake on the current live GATT link. Returns false when the
     * link, notifications or TX characteristic are not usable.
     */
    fun authenticate(
        credentials: NiuKqiCredentials,
        generation: Long,
        callback: (NiuKqiAuthResult) -> Unit,
    ): Boolean
}

/**
 * Process-memory credential holder. Secrets are intentionally not written to
 * disk in this build: the user re-authenticates after a cold start.
 */
internal object NiuKqiCredentialVault {
    private val lock = Any()
    private var credentials: NiuKqiCredentials? = null

    fun store(value: NiuKqiCredentials) = synchronized(lock) {
        credentials = value
    }

    fun clear() = synchronized(lock) {
        credentials = null
    }

    fun current(): NiuKqiCredentials? = synchronized(lock) { credentials }

    fun describe(): String = synchronized(lock) {
        credentials?.let {
            "已载入 ${it.bleName ?: "车辆"} · ${it.maskedMac()} · 协议 ${it.protocolVersion}"
        } ?: "未载入车辆凭据"
    }
}

internal class NiuKqiAuthorizedSdkFactory(
    private val host: NiuKqiAuthHost,
) : NiuAuthorizedSdkFactory {
    override fun connect(context: NiuLiveConnectionContext): NiuAuthorizedSdkSession? {
        val credentials = NiuKqiCredentialVault.current() ?: return null
        if (context.generation <= 0L) return null
        if (credentials.protocolVersion !in setOf(10, 20, 21)) return null
        return NiuKqiAuthorizedSdkSession(context, credentials, host)
    }
}

internal class NiuKqiAuthorizedSdkSession(
    override val context: NiuLiveConnectionContext,
    private val credentials: NiuKqiCredentials,
    private val host: NiuKqiAuthHost,
) : NiuAuthorizedSdkSession {
    @Volatile private var authorized = false
    @Volatile private var closed = false
    @Volatile private var inFlight = false

    override fun isAuthorized(): Boolean = !closed && authorized

    override fun generation(): Long = if (closed) 0L else context.generation

    override fun capabilities(): NiuAuthorizedSdkCapabilities = NiuAuthorizedSdkCapabilities()

    override fun submit(
        request: NiuVehicleAuthRequest,
        onResponse: (NiuVehicleAuthResponse) -> Unit,
    ): Boolean {
        if (closed || inFlight) return false
        if (request.generation != context.generation) return false
        if (request.simulated) return false
        inFlight = true
        val accepted = runCatching {
            host.authenticate(credentials, context.generation) { result ->
                inFlight = false
                if (closed) return@authenticate
                when (result) {
                    is NiuKqiAuthResult.Authorized -> {
                        authorized = true
                        onResponse(
                            NiuVehicleAuthResponse.Accepted(
                                request.runId,
                                request.attemptId,
                                context.generation,
                            ),
                        )
                    }
                    is NiuKqiAuthResult.Rejected -> {
                        authorized = false
                        onResponse(
                            NiuVehicleAuthResponse.Rejected(
                                request.runId,
                                request.attemptId,
                                context.generation,
                            ),
                        )
                    }
                    is NiuKqiAuthResult.Failed -> {
                        authorized = false
                        onResponse(
                            NiuVehicleAuthResponse.TransientFailure(
                                request.runId,
                                request.attemptId,
                                context.generation,
                            ),
                        )
                    }
                }
            }
        }.getOrDefault(false)
        if (!accepted) inFlight = false
        return accepted
    }

    override fun cancel(request: NiuVehicleAuthRequest) {
        // The BLE write itself cannot be recalled; stop publishing a result.
        inFlight = false
    }

    override fun close() {
        closed = true
        authorized = false
        inFlight = false
    }
}
