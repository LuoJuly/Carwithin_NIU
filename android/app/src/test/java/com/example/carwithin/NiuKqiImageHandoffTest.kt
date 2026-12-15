package com.example.carwithin

import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class NiuKqiImageHandoffTest {
    private class FakeProvider(
        override val connectionId: Long,
        override val mtu: Int,
        override val protocolVersion: Int,
        override var boundContext: NiuLiveConnectionContext,
        override val target: Int = 0x12,
        @Volatile var ready: Boolean = true,
    ) : NiuKqiBoundMixedWriteProvider {
        private val beginsValue = AtomicInteger()
        private val abortsValue = AtomicInteger()
        private val wakesValue = AtomicInteger()
        val begins: Int get() = beginsValue.get()
        val aborts: Int get() = abortsValue.get()
        val wakes: Int get() = wakesValue.get()

        override fun isReady(): Boolean = ready
        override fun beginTransfer(start: NiuBleFileEvent.TransferStart): Boolean {
            beginsValue.incrementAndGet()
            return ready
        }
        override fun abortTransfer(reason: String) { abortsValue.incrementAndGet() }
        override fun wake() { wakesValue.incrementAndGet() }
    }

    private class FakeHook(
        var provider: NiuKqiBoundMixedWriteProvider? = null,
        var factory: ((NiuLiveConnectionContext, Int) -> NiuKqiBoundMixedWriteProvider?)? = null,
    ) : NiuKqiMixedWriteProviderHook {
        val requests = mutableListOf<Pair<NiuLiveConnectionContext, Int>>()
        override fun providerFor(
            context: NiuLiveConnectionContext,
            observedMtu: Int,
        ): NiuKqiBoundMixedWriteProvider? {
            requests += context to observedMtu
            return factory?.invoke(context, observedMtu) ?: provider
        }
    }

    private class FakeHost(
        var context: NiuLiveConnectionContext?,
        var mtu: Int?,
    ) : NiuKqiImageHandoffHost {
        var attached: NiuBleAuthorizedNavigationSession? = null
        var attachCalls = 0
        var detachCalls = 0
        var staleDetachIgnored = 0
        val wakeRequests = CopyOnWriteArrayList<NiuBleAuthorizedNavigationSession>()

        override fun liveConnectionContext(): NiuLiveConnectionContext? = context
        override fun liveObservedMtu(): Int? = mtu
        override fun attachAuthorizedNavigationSession(session: NiuBleAuthorizedNavigationSession) {
            attached = session
            attachCalls++
        }
        override fun detachAuthorizedNavigationSession(session: NiuBleAuthorizedNavigationSession) {
            if (attached === session) {
                attached = null
                detachCalls++
            } else {
                staleDetachIgnored++
            }
        }
        override fun requestAuthorizedNavigationWrite(session: NiuBleAuthorizedNavigationSession) {
            wakeRequests += session
        }
    }

    private class FakeKqiHost : NiuKqiAuthHost {
        class Attempt(val callback: (NiuKqiAuthResult) -> Unit)
        val attempts = mutableListOf<Attempt>()

        override fun authenticate(
            credentials: NiuKqiCredentials,
            generation: Long,
            callback: (NiuKqiAuthResult) -> Unit,
        ): Boolean {
            attempts += Attempt(callback)
            return true
        }

        fun authorize(index: Int = attempts.lastIndex) {
            attempts[index].callback(NiuKqiAuthResult.Authorized("00"))
        }
    }

    private class FakeForeignFileSession(
        private val context: NiuLiveConnectionContext,
    ) : NiuBleFileSession {
        override val connectionId: Long = context.generation
        override val ready: Boolean = true
        override val mtu: Int = 247
        override val protocolVersion: Int = context.protocolVersion
        override fun send(event: NiuBleFileEvent): Boolean = false
        override fun receiveAck(timeoutMillis: Long): NiuBleFileAck? = null
    }

    private class FakeForeignTransport(
        context: NiuLiveConnectionContext,
    ) : NiuAuthorizedImageTransport {
        val file = FakeForeignFileSession(context)
        var stopped = false
        override fun isReady(): Boolean = true
        override fun session(): NiuBleFileSession = file
        override fun stop() { stopped = true }
    }

    private class Fixture(
        val context: NiuLiveConnectionContext,
        val mtu: Int,
        val fakeHost: FakeHost,
        val handoff: NiuKqiImageHandoff,
        val kqiHost: FakeKqiHost,
        val factory: NiuKqiAuthorizedSdkFactory,
        val liveHost: NiuLiveAuthorizationHost,
    ) {
        fun close() {
            runCatching { liveHost.stop() }
            liveHost.onStateChanged = null
            runCatching { handoff.stop() }
            runCatching { liveHost.dispose() }
            NiuAuthorizedSdkRegistry.uninstall(factory)
            NiuKqiCredentialVault.clear()
        }
    }

    private fun createFixture(
        context: NiuLiveConnectionContext,
        mtu: Int,
        wind: Boolean = false,
        hookLookup: () -> NiuKqiMixedWriteProviderHook?,
    ): Fixture {
        val fakeHost = FakeHost(context, mtu)
        val handoff = NiuKqiImageHandoff(fakeHost, hookLookup)
        val kqiHost = FakeKqiHost()
        val factory = NiuKqiAuthorizedSdkFactory(
            host = kqiHost,
            capabilityProvider = handoff,
            windEnabled = wind,
        )
        NiuKqiCredentialVault.store(
            NiuKqiCredentials(
                bleMac = context.peer,
                blePassword = "synthetic-secret",
                protocolVersion = context.protocolVersion,
            ),
        )
        assertTrue(NiuAuthorizedSdkRegistry.install(factory))
        val liveHost = NiuLiveAuthorizationHost()
        liveHost.onStateChanged = { handoff.onLiveState(it) }
        return Fixture(context, mtu, fakeHost, handoff, kqiHost, factory, liveHost)
    }

    private fun context(
        generation: Long = 5L,
        protocolVersion: Int = 20,
        peer: String = "AA:BB:CC:DD:EE:FF",
    ) = NiuLiveConnectionContext(peer, generation, protocolVersion)

    private fun authorizedState(
        connection: NiuLiveConnectionContext,
    ) = NiuLiveAuthorizationState(
        status = NiuLiveAuthorizationStatus.AUTHORIZED,
        context = connection,
        image = NiuLiveCapabilityState.BOUND,
        reason = "synthetic",
    )

    @Test fun imageDiagnosticSeparatesAuthorizationFromSending() {
        val state = authorizedState(context()).copy(
            image = NiuLiveCapabilityState.MISSING,
            reason = NiuKqiImageControlModuleMissingStatus,
        )
        assertEquals("协议 20 · 协商 MTU 247 · 图片通道 适配器未提供", state.imageChannelSummary(247))
        assertTrue(state.imageChannelSummary(null).contains("MTU 未知"))
        assertTrue(state.imagePreviewNotice(false, "fallback").contains(NiuKqiImageControlModuleMissingStatus))
        assertTrue(authorizedState(context()).imagePreviewNotice(false, "未就绪").contains("未就绪"))
        assertTrue(authorizedState(context()).imagePreviewNotice(true, "").contains("不会自动发送"))
    }

    @Test fun stoppedSessionDoesNotAdvertisePreviousConnection() {
        val state = authorizedState(context()).copy(status = NiuLiveAuthorizationStatus.CANCELLED)
        assertEquals(state.status.text, state.imageChannelSummary(247))
        val notice = state.imagePreviewNotice(false, "")
        assertTrue(notice.contains("仅本地预览"))
        assertTrue(notice.contains("关闭连接页会停止会话"))
    }

    private fun runSingleChunkTransfer(
        mixed: NiuBleMixedWriteSession,
        fakeHost: FakeHost,
        mtu: Int,
        protocolVersion: Int,
    ): NiuBleTransferResult {
        val settings = NiuBleSettings(
            imageWidth = 100,
            imageHeight = 100,
            minImageBytes = 0,
            mtu = mtu,
            protocolVersion = protocolVersion,
            ackGroupSize = 1,
        )
        val file = ByteArray(64) { (it * 5).toByte() }
        val result = AtomicReference<NiuBleTransferResult?>()
        val worker = Thread {
            result.set(NiuBleFileTransfer.transfer(file, settings, mixed))
        }
        worker.start()
        val deadline = System.currentTimeMillis() + 5_000L
        while (worker.isAlive && System.currentTimeMillis() < deadline) {
            val write = mixed.nextWrite()
            if (write == null) {
                Thread.sleep(1L)
                continue
            }
            val index = ((write.frame[1].toInt() and 0xFF) shl 24) or
                ((write.frame[2].toInt() and 0xFF) shl 16) or
                ((write.frame[3].toInt() and 0xFF) shl 8) or
                (write.frame[4].toInt() and 0xFF)
            mixed.onWriteCompleted(write.mode, true)
            val rxSession = fakeHost.attached
            assertSame(mixed, rxSession)
            rxSession!!.onNotification(niuBleEncodeLegacyChunkAck(index))
        }
        if (worker.isAlive) mixed.cancel("test timeout")
        worker.join(2_000L)
        assertFalse("transfer worker did not finish", worker.isAlive)
        val transfer = result.get()
        assertNotNull(transfer)
        return transfer!!
    }

    @Test
    fun defaultFactoryWithoutControlModuleFailsClosedWithChineseStatus() {
        val connection = context()
        val fixture = createFixture(connection, 247) { NiuKqiImageProviderHook.current() }
        try {
            assertNull(NiuKqiImageProviderHook.current())
            assertTrue(fixture.liveHost.start(connection))
            assertEquals(NiuLiveAuthorizationStatus.PENDING, fixture.liveHost.state.status)
            assertNull(fixture.fakeHost.attached)
            assertFalse(NiuAuthorizedIntegration.hasImageTransport())

            fixture.kqiHost.authorize()
            assertEquals(NiuLiveAuthorizationStatus.AUTHORIZED, fixture.liveHost.state.status)
            assertEquals(NiuLiveCapabilityState.MISSING, fixture.liveHost.state.image)
            assertEquals(
                NiuKqiImageControlModuleMissingStatus,
                fixture.liveHost.state.reason,
            )
            assertFalse(NiuAuthorizedIntegration.hasImageTransport())
            assertFalse(NiuAuthorizedIntegration.imageAvailability().available)
            assertNull(fixture.fakeHost.attached)
            assertEquals(0, fixture.fakeHost.attachCalls)
        } finally {
            fixture.close()
        }
    }

    @Test
    fun handoffBindsSameSessionOnlyAfterLiveGrantAndRoutesTxRxWake() {
        val connection = context()
        val provider = FakeProvider(
            connectionId = connection.generation,
            mtu = 247,
            protocolVersion = connection.protocolVersion,
            boundContext = connection,
        )
        val hook = FakeHook(provider = provider)
        val fixture = createFixture(connection, 247) { hook }
        try {
            assertTrue(fixture.liveHost.start(connection))
            assertEquals(NiuLiveAuthorizationStatus.PENDING, fixture.liveHost.state.status)
            assertTrue(hook.requests.isEmpty())
            assertNull(fixture.fakeHost.attached)
            assertEquals(0, provider.begins)
            assertEquals(0, provider.wakes)
            assertFalse(NiuAuthorizedIntegration.hasImageTransport())

            fixture.kqiHost.authorize()
            assertEquals(NiuLiveAuthorizationStatus.AUTHORIZED, fixture.liveHost.state.status)
            assertEquals(NiuLiveCapabilityState.BOUND, fixture.liveHost.state.image)
            assertEquals(1, hook.requests.size)
            assertEquals(connection, hook.requests.single().first)
            assertEquals(247, hook.requests.single().second)
            assertEquals(0, provider.begins)
            assertEquals(0, provider.wakes)

            val transport = NiuAuthorizedIntegration.boundImageTransport()
            assertNotNull(transport)
            val fileSession = transport!!.session()
            assertNotNull(fileSession)
            assertTrue(fileSession is NiuBleMixedWriteSession)
            assertSame(fileSession, fixture.fakeHost.attached)
            assertSame(fileSession, NiuAuthorizedIntegration.imageAvailability().session)
            assertTrue(NiuAuthorizedIntegration.imageAvailability().available)

            val mixed = fileSession as NiuBleMixedWriteSession
            val transfer = runSingleChunkTransfer(mixed, fixture.fakeHost, 247, 20)
            assertTrue(transfer.reason ?: "", transfer.success)
            assertEquals(1, provider.begins)
            assertTrue(provider.wakes >= 1)
            assertTrue(fixture.fakeHost.wakeRequests.isNotEmpty())
            assertTrue(fixture.fakeHost.wakeRequests.all { it === mixed })

            fixture.liveHost.stop()
            assertTrue(provider.aborts > 0)
            assertFalse(mixed.ready)
            assertNull(fixture.fakeHost.attached)
            assertFalse(NiuAuthorizedIntegration.hasImageTransport())
        } finally {
            fixture.close()
        }
    }

    @Test
    fun providerOrContextMismatchFailsClosed() {
        val connection = context()
        val mismatchedProviders = listOf(
            FakeProvider(connection.generation + 1L, 247, 20, connection),
            FakeProvider(connection.generation, 247, 21, connection),
            FakeProvider(connection.generation, 246, 20, connection),
            FakeProvider(connection.generation, 247, 20, connection, ready = false),
        )
        for (provider in mismatchedProviders) {
            val hook = FakeHook(provider = provider)
            val fixture = createFixture(connection, 247) { hook }
            try {
                assertTrue(fixture.liveHost.start(connection))
                fixture.kqiHost.authorize()
                assertEquals(NiuLiveAuthorizationStatus.AUTHORIZED, fixture.liveHost.state.status)
                assertEquals(NiuLiveCapabilityState.MISSING, fixture.liveHost.state.image)
                assertEquals(NiuKqiImageControlModuleMismatchStatus, fixture.liveHost.state.reason)
                assertEquals(1, hook.requests.size)
                assertFalse(NiuAuthorizedIntegration.hasImageTransport())
                assertNull(fixture.fakeHost.attached)
                assertEquals(0, provider.begins)
                assertEquals(0, provider.wakes)
            } finally {
                fixture.close()
            }
        }

        val peerMismatch = context(peer = "11:22:33:44:55:66")
        val hook = FakeHook(provider = FakeProvider(connection.generation, 247, 20, connection))
        val fixture = createFixture(connection, 247) { hook }
        try {
            fixture.fakeHost.context = peerMismatch
            assertTrue(fixture.liveHost.start(connection))
            fixture.kqiHost.authorize()
            assertEquals(NiuLiveAuthorizationStatus.AUTHORIZED, fixture.liveHost.state.status)
            assertEquals(NiuLiveCapabilityState.MISSING, fixture.liveHost.state.image)
            assertEquals(NiuKqiImageConnectionUnavailableStatus, fixture.liveHost.state.reason)
            assertTrue(hook.requests.isEmpty())
            assertFalse(NiuAuthorizedIntegration.hasImageTransport())
            assertNull(fixture.fakeHost.attached)
        } finally {
            fixture.close()
        }

        val generationMismatch = context(generation = connection.generation + 1L)
        val hook2 = FakeHook(provider = FakeProvider(generationMismatch.generation, 247, 20, generationMismatch))
        val fixture2 = createFixture(connection, 247) { hook2 }
        try {
            fixture2.fakeHost.context = generationMismatch
            assertTrue(fixture2.liveHost.start(connection))
            fixture2.kqiHost.authorize()
            assertEquals(NiuLiveCapabilityState.MISSING, fixture2.liveHost.state.image)
            assertTrue(hook2.requests.isEmpty())
            assertFalse(NiuAuthorizedIntegration.hasImageTransport())
            assertNull(fixture2.fakeHost.attached)
        } finally {
            fixture2.close()
        }
    }

    @Test
    fun wrongPeerProviderWithSameGenerationIsRejected() {
        val connection = context()
        val otherPeer = connection.copy(peer = "11:22:33:44:55:66")
        val provider = FakeProvider(
            connectionId = connection.generation,
            mtu = 247,
            protocolVersion = connection.protocolVersion,
            boundContext = otherPeer,
        )
        val hook = FakeHook(provider = provider)
        val fixture = createFixture(connection, 247) { hook }
        try {
            assertTrue(fixture.liveHost.start(connection))
            fixture.kqiHost.authorize()
            assertEquals(NiuLiveAuthorizationStatus.AUTHORIZED, fixture.liveHost.state.status)
            assertEquals(NiuLiveCapabilityState.MISSING, fixture.liveHost.state.image)
            assertEquals(NiuKqiImageControlModuleMismatchStatus, fixture.liveHost.state.reason)
            assertEquals(connection, hook.requests.single().first)
            assertFalse(NiuAuthorizedIntegration.hasImageTransport())
            assertNull(fixture.fakeHost.attached)
            assertEquals(0, provider.begins)
            assertEquals(0, provider.wakes)
        } finally {
            fixture.close()
        }
    }

    @Test
    fun peerChangeAfterBindingMakesWrapperUnreadyAndDetaches() {
        val connection = context()
        val provider = FakeProvider(connection.generation, 247, 20, connection)
        val hook = FakeHook(provider = provider)
        val fixture = createFixture(connection, 247) { hook }
        try {
            assertTrue(fixture.liveHost.start(connection))
            fixture.kqiHost.authorize()
            val transport = NiuAuthorizedIntegration.boundImageTransport()!!
            val session = transport.session()!!
            assertSame(session, fixture.fakeHost.attached)
            assertTrue(transport.isReady())
            assertTrue(NiuAuthorizedIntegration.imageAvailability().available)

            provider.boundContext = connection.copy(peer = "11:22:33:44:55:66")
            assertFalse(transport.isReady())
            assertFalse(NiuAuthorizedIntegration.imageAvailability().available)

            fixture.liveHost.tick(0L)
            assertEquals(NiuLiveAuthorizationStatus.AUTHORIZED, fixture.liveHost.state.status)
            assertEquals(NiuLiveCapabilityState.FAILED, fixture.liveHost.state.image)
            assertFalse(NiuAuthorizedIntegration.hasImageTransport())
            assertNull(fixture.fakeHost.attached)
            assertTrue(provider.aborts > 0)
            assertFalse(session.ready)
        } finally {
            fixture.close()
        }
    }

    @Test
    fun stopReconnectAndStaleCallbacksNeverDetachReplacement() {
        val firstContext = context(generation = 5L)
        val secondContext = context(generation = 6L)
        val firstProvider = FakeProvider(5L, 247, 20, firstContext)
        val secondProvider = FakeProvider(6L, 517, 20, secondContext)
        val hook = FakeHook(
            factory = { candidate, _ ->
                when (candidate.generation) {
                    5L -> firstProvider
                    6L -> secondProvider
                    else -> null
                }
            },
        )
        val fixture = createFixture(firstContext, 247) { hook }
        try {
            assertTrue(fixture.liveHost.start(firstContext))
            fixture.kqiHost.authorize(0)
            val oldState = fixture.liveHost.state
            val oldTransport = NiuAuthorizedIntegration.boundImageTransport()!!
            val oldSession = oldTransport.session()!!
            val oldNavigation = oldSession as NiuBleAuthorizedNavigationSession
            assertSame(oldNavigation, fixture.fakeHost.attached)

            fixture.liveHost.stop()
            assertEquals(NiuLiveAuthorizationStatus.CANCELLED, fixture.liveHost.state.status)
            assertTrue(firstProvider.aborts > 0)
            assertFalse(oldSession.ready)
            assertNull(oldTransport.session())
            assertNull(fixture.fakeHost.attached)
            assertFalse(NiuAuthorizedIntegration.hasImageTransport())

            fixture.fakeHost.context = secondContext
            fixture.fakeHost.mtu = 517
            assertTrue(fixture.liveHost.start(secondContext))
            fixture.kqiHost.authorize(1)
            assertEquals(NiuLiveAuthorizationStatus.AUTHORIZED, fixture.liveHost.state.status)
            assertEquals(NiuLiveCapabilityState.BOUND, fixture.liveHost.state.image)
            val newTransport = NiuAuthorizedIntegration.boundImageTransport()!!
            val newSession = newTransport.session()!!
            val newNavigation = newSession as NiuBleAuthorizedNavigationSession
            assertTrue(newSession !== oldSession)
            assertSame(newNavigation, fixture.fakeHost.attached)
            assertTrue(NiuAuthorizedIntegration.imageAvailability().available)
            assertEquals(0, secondProvider.begins)
            assertEquals(0, secondProvider.wakes)

            val incomingOther = NiuBleMixedWriteSession(
                FakeProvider(secondContext.generation, 517, 20, secondContext),
            )
            val incomingTransport = object : NiuAuthorizedImageTransport {
                override fun isReady(): Boolean = true
                override fun session(): NiuBleFileSession = incomingOther
                override fun stop() = Unit
            }
            val incomingAvailability = NiuImageTransportAvailability(
                available = true,
                session = incomingOther,
                reason = "synthetic",
            )
            // A delayed stale attach cannot replace the live session.
            assertFalse(niuKqiCanAttachAuthorizedSession(
                session = oldNavigation,
                current = newNavigation,
                connectionToken = secondContext.generation,
                live = secondContext,
                observedMtu = 517,
                registryTransport = newTransport,
                registryAvailability = NiuAuthorizedIntegration.imageAvailability(),
            ))
            // Even a fully ready different session must not overwrite a live owner.
            assertFalse(niuKqiCanAttachAuthorizedSession(
                session = incomingOther,
                current = newNavigation,
                connectionToken = secondContext.generation,
                live = secondContext,
                observedMtu = 517,
                registryTransport = incomingTransport,
                registryAvailability = incomingAvailability,
            ))
            assertFalse(niuKqiCanAttachAuthorizedSession(
                session = newNavigation,
                current = newNavigation,
                connectionToken = secondContext.generation,
                live = secondContext,
                observedMtu = 516,
                registryTransport = newTransport,
                registryAvailability = NiuAuthorizedIntegration.imageAvailability(),
            ))
            assertTrue(niuKqiCanAttachAuthorizedSession(
                session = newNavigation,
                current = newNavigation,
                connectionToken = secondContext.generation,
                live = secondContext,
                observedMtu = 517,
                registryTransport = newTransport,
                registryAvailability = NiuAuthorizedIntegration.imageAvailability(),
            ))

            // Stale old transport stop, old state callback and old identity detach are inert.
            oldTransport.stop()
            fixture.handoff.onLiveState(oldState)
            fixture.fakeHost.detachAuthorizedNavigationSession(oldNavigation)
            assertSame(newNavigation, fixture.fakeHost.attached)
            assertSame(newTransport, NiuAuthorizedIntegration.boundImageTransport())
            assertTrue(newSession.ready)
            assertEquals(0, secondProvider.aborts)
            assertEquals(1, fixture.fakeHost.staleDetachIgnored)

            // The replacement provider still works after refusing the stale attach.
            val transfer = runSingleChunkTransfer(
                newSession as NiuBleMixedWriteSession,
                fixture.fakeHost,
                517,
                20,
            )
            assertTrue(transfer.reason ?: "", transfer.success)
            assertEquals(1, secondProvider.begins)
            assertTrue(secondProvider.wakes >= 1)
            assertTrue(fixture.fakeHost.wakeRequests.all { it === newNavigation })
            assertSame(newNavigation, fixture.fakeHost.attached)

            fixture.handoff.stop()
            assertTrue(secondProvider.aborts > 0)
            assertFalse(newSession.ready)
            assertNull(fixture.fakeHost.attached)
            assertFalse(NiuAuthorizedIntegration.hasImageTransport())
        } finally {
            fixture.close()
        }
    }

    @Test
    fun existingImageAdapterIsNeverStolenAndProjectionPreserved() {
        val connection = context()
        val foreign = FakeForeignTransport(connection)
        assertTrue(NiuAuthorizedIntegration.attachImageTransportIfEmpty(foreign))
        val hook = FakeHook(provider = FakeProvider(connection.generation, 247, 20, connection))
        val fixture = createFixture(connection, 247) { hook }
        try {
            assertTrue(fixture.liveHost.start(connection))
            fixture.kqiHost.authorize()
            assertEquals(NiuLiveAuthorizationStatus.AUTHORIZED, fixture.liveHost.state.status)
            assertEquals(NiuLiveCapabilityState.BLOCKED, fixture.liveHost.state.image)
            assertEquals(NiuKqiImageBlockedStatus, fixture.liveHost.state.reason)
            assertTrue(hook.requests.isEmpty())
            assertSame(foreign, NiuAuthorizedIntegration.boundImageTransport())
            assertFalse(foreign.stopped)
            assertNull(fixture.fakeHost.attached)
        } finally {
            fixture.close()
            NiuAuthorizedIntegration.detachImageTransport(foreign)
        }
    }

    @Test
    fun optionalProviderHookHasNoDefaultAndRefusesReplacement() {
        assertNull(NiuKqiImageProviderHook.current())
        val first = NiuKqiMixedWriteProviderHook { _, _ -> null }
        val second = NiuKqiMixedWriteProviderHook { _, _ -> null }
        try {
            assertTrue(NiuKqiImageProviderHook.install(first))
            assertSame(first, NiuKqiImageProviderHook.current())
            assertFalse(NiuKqiImageProviderHook.install(second))
            assertTrue(NiuKqiImageProviderHook.uninstall(first))
            assertNull(NiuKqiImageProviderHook.current())
            assertFalse(NiuKqiImageProviderHook.uninstall(first))
        } finally {
            NiuKqiImageProviderHook.uninstall(first)
            NiuKqiImageProviderHook.uninstall(second)
        }
    }

    @Test fun windRequiresGrantBothControlRepliesAndFreshHeadersForEveryPhoto() {
        val connection = context()
        val fixture = createFixture(connection, 512, wind = true) { null }
        val key = "01".repeat(16)
        try {
            assertTrue(fixture.liveHost.start(connection))
            assertNull(fixture.fakeHost.attached)
            fixture.kqiHost.attempts.single().callback(NiuKqiAuthResult.Authorized(key))
            val session = fixture.fakeHost.attached as NiuBleMixedWriteSession
            assertTrue(session.usesWindChannel)
            assertTrue(session.ready)
            val settings = NiuPhotoOptions().applyTo(NiuBleSettings())
            assertFalse(NiuBleFileTransfer.transfer(jpeg(width = 480), settings, session).success)
            assertNull(session.nextWrite())
            var preparationWrites = 0
            for (length in listOf(650, 900)) {
                val data = jpeg(entropy = ByteArray(length) { 1 })
                val result = AtomicReference<NiuBleTransferResult>()
                val worker = Thread { result.set(NiuBleFileTransfer.transfer(data, settings, session)) }
                worker.start()
                var writes = 0
                val deadline = System.currentTimeMillis() + 5000L
                while (worker.isAlive && System.currentTimeMillis() < deadline) {
                    val write = session.nextWrite()
                    if (write == null) { Thread.sleep(1); continue }
                    if (preparationWrites < 2) {
                        val command = if (preparationWrites++ == 0) 0x22 else 0x21
                        assertEquals(command, write.frame[1].toInt())
                        assertEquals(NiuBleWriteMode.ACKNOWLEDGED, write.mode)
                        val response = byteArrayOf(1, (command + 0x80).toByte(), 0) + ByteArray(16)
                        assertTrue(session.onNotificationForGeneration(response + response.sum().toByte(), connection.generation))
                        assertNull(session.nextWrite())
                        session.onWriteCompleted(write.mode, true)
                        continue
                    }
                    writes++
                    session.onWriteCompleted(write.mode, true)
                    if (writes <= 2) {
                        assertEquals(NiuBleWriteMode.ACKNOWLEDGED, write.mode)
                        val payload = NiuKqiCrypto.hexToBytes(NiuKqiCrypto.aesDecryptHex(
                            NiuKqiCrypto.bytesToHex(write.frame.copyOfRange(3, 19)), key))
                        fun uint16(offset: Int) = java.nio.ByteBuffer.wrap(payload).getShort(offset).toInt() and 65535
                        assertEquals(0x12, payload[0].toInt())
                        assertEquals(writes, payload[1].toInt())
                        if (writes == 1) {
                            assertEquals(2, uint16(4))
                            assertEquals(data.sumOf { it.toInt() and 255 } and 65535, uint16(6))
                        } else {
                            assertEquals(345, uint16(4))
                            assertEquals(255, uint16(6))
                            assertEquals(data.size.toLong(), niuBleBeU32(payload, 8))
                        }
                        assertNull(session.nextWrite())
                        val response = byteArrayOf(1, 0x8d.toByte(), 0) + write.frame.copyOfRange(3, 19)
                        val reply = response + response.sumOf { it.toInt() and 255 }.toByte()
                        assertFalse(session.onNotificationForGeneration(reply, connection.generation + 1))
                        assertTrue(session.onNotificationForGeneration(reply, connection.generation))
                    } else if (writes == 3) {
                        assertEquals(NiuBleWriteMode.NO_RESPONSE, write.mode)
                    } else {
                        assertEquals(NiuBleWriteMode.ACKNOWLEDGED, write.mode)
                        session.onNotification(niuBleEncodeLegacyChunkAck(1))
                    }
                }
                worker.join(500)
                assertEquals(4, writes)
                assertTrue(result.get()?.toString(), result.get()?.success == true)
            }
            fixture.liveHost.stop()
            assertFalse(session.ready)
            assertNull(fixture.fakeHost.attached)
        } finally { fixture.close() }
    }
}
