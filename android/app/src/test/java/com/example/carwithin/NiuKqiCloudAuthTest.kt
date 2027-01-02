package com.example.carwithin

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.io.DataOutputStream
import java.io.IOException
import java.util.Collections
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong

class NiuKqiCloudAuthTest {
    @Test fun myDevicesOnlyRecognisesTopLevelScooters() {
        fun read(body: String) = NiuKqiCloud.parseDeviceVehicles(JSONObject(body))
        val mixed = """[
            {"sn_id":"CAR123","scooter_name":"A","sku_name":"NXT",
             "devices_array":[{"device_id":"BATTERY","sn_id":"BATTERY","scooter_name":"X","sku_name":"Y"}]},
            {"sn_id":"CAR123","scooter_name":"A","sku_name":"NXT"},
            {"sn_id":"CAR456","product_type":"NX","index_scooter_img":"https://img.niu.com/sample.png"},
            {"device_id":"ACCESSORY","sn_id":"OTHER1","scooter_name":"A","sku_name":"X"},
            {"device_type":"battery","sn_id":"OTHER2","scooter_name":"A","sku_name":"X"},
            {"sn_id":"OTHER3","belong_sn":"CAR123","sku_name":"X","scooter_name":"X"},
            {"sn_id":"OTHER4","is_attach_device":true,"sku_name":"X","scooter_name":"X"},
            {"sn_id":"OTHER5","is_attach_device":1,"sku_name":"X","scooter_name":"X"},
            {"sn_id":"../reject","scooter_name":"A","sku_name":"X"},
            {"sn_id":123456,"sku_name":"X","scooter_name":"X"},
            {"sn_id":"OTHER6","sku_name":"X"},
            {"device_id":"ACCESSORY"}, null
        ]"""
        for (array in listOf(mixed, """{"items":$mixed}""", """{"list":$mixed}""")) {
            val vehicles = read("""{"status":0,"data":$array}""")
            assertEquals(listOf("CAR123", "CAR456"), vehicles.map { it.sn })
            assertEquals("NXT", vehicles[0].model)
            assertEquals("NX", vehicles[1].name)
        }
        assertTrue(read("""{"status":0,"data":[{"device_id":"A","device_type":"battery"}]}""").isEmpty())
        assertTrue(read("""{"status":0,"data":[]}""").isEmpty())
        assertTrue(read("""{"status":0,"data":{"devices_array":$mixed}}""").isEmpty())
    }

    @Test fun bothRegionsReadMyDevicesFirstAndNeverMixVehicleSources() = kotlinx.coroutines.runBlocking {
        for (region in NiuKqiRegion.entries) {
            val session = NiuKqiCloudSession("fixture", region, "test")
            val preferred = FakeTransport {
                assertEquals("GET", it.method)
                assertEquals("fixture", it.token)
                assertTrue(it.isMyDevices && it.isVehicleList && it.keepEnvelope && it.strictEnvelopeStatus)
                assertEquals(region.apiHost + "v5/user/devices/list", it.url.substringBefore('?'))
                assertNotNull(it.url.substringAfter("?_=").toIntOrNull())
                JSONObject("""{"status":0,"data":[{"sn_id":"CAR123","scooter_name":"A","sku_name":"NX"}]}""")
            }
            val selected = NiuKqiCloud.fetchBoundVehicles(session, preferred, onFallback = { fail() }).single()
            assertTrue(selected.fromMyDevices)
            assertEquals("CAR123", selected.sn)
            assertEquals(1, preferred.requests.size)
            for (code in listOf(0, 200, 404, 405, 410, 500, 503)) {
                val fallback = FakeTransport {
                    if (it.isMyDevices) {
                        if (code != 0) throw NiuKqiCloudError("private-data", code)
                        JSONObject("""{"status":0,"data":[{"device_id":"battery"}]}""")
                    } else {
                        assertEquals("GET", it.method)
                        assertEquals(region.apiHost + "v5/scooter/list", it.url)
                        assertEquals("fixture", it.token)
                        JSONObject("""{"status":0,"data":[{"sn_id":"ALT123"}]}""")
                    }
                }
                val events = mutableListOf<String>()
                val alt = NiuKqiCloud.fetchBoundVehicles(session, fallback, onFallback = { events.add(it) })
                assertEquals("ALT123", alt.single().sn)
                assertFalse(alt.single().fromMyDevices)
                assertEquals(listOf(true, false), fallback.requests.map { it.isMyDevices })
                assertFalse(events.single().contains("private-data"))
            }
            for ((http, status) in listOf(302 to null, 401 to null, 403 to null, 429 to null, 200 to 20014, 200 to 1131)) {
                val failure = FakeTransport { throw NiuKqiCloudError("private-data", http, status) }
                val error = runCatching { NiuKqiCloud.fetchBoundVehicles(session, failure) }.exceptionOrNull()
                assertTrue(error is NiuKqiCloudError)
                assertTrue(failure.requests.single().isMyDevices)
            }
        }
    }

    @Test fun secondaryNetworkRetryDoesNotReopenMyDevicesOrResubmitLogin() = kotlinx.coroutines.runBlocking {
        val session = NiuKqiCloudSession("fixture", NiuKqiRegion.DOMESTIC, "test")
        var count = 0
        val transport = FakeTransport {
            when (++count) {
                1 -> throw NiuKqiCloudError("service", 500)
                2 -> throw java.net.SocketTimeoutException()
                else -> JSONObject("""{"status":0,"data":[{"sn_id":"ALT555"}]}""")
            }
        }
        val list = NiuKqiCloud.fetchBoundVehicles(session, transport)
        assertEquals("ALT555", list.single().sn)
        assertEquals(listOf(true, false, false), transport.requests.map { it.isMyDevices })
        assertTrue(transport.requests.all { it.method == "GET" && it.form == null })
    }

    @Test fun manualLoginClassifiesFailuresWithoutDisplayingServerText() {
        val untrusted = "untrusted-detail"
        val cases = listOf(
            java.net.SocketTimeoutException(untrusted) to NiuSignInIssue.TIMEOUT,
            java.net.UnknownHostException(untrusted) to NiuSignInIssue.NETWORK,
            NiuKqiCloudError(untrusted, 302) to NiuSignInIssue.REDIRECT,
            NiuKqiCloudError(untrusted, 403) to NiuSignInIssue.REJECTED,
            NiuKqiCloudError(untrusted, 200, 20024) to NiuSignInIssue.REJECTED,
            NiuKqiCloudError(untrusted, 200, 200) to NiuSignInIssue.REJECTED,
            NiuKqiCloudError(untrusted, 503) to NiuSignInIssue.SERVICE,
            NiuKqiCloudError(untrusted, 200) to NiuSignInIssue.RESPONSE,
            NiuKqiCloudError(untrusted, signInIssue = NiuSignInIssue.INCOMPLETE) to NiuSignInIssue.INCOMPLETE,
        )
        for ((error, expected) in cases) {
            val issue = NiuSignInIssue.from(error)
            assertEquals(expected, issue)
            assertFalse(issue.text.contains(untrusted))
            assertFalse(NiuSignInIssue.diagnostic(error).contains(untrusted))
            assertFalse(NiuSignInIssue.diagnostic(error).contains("20024"))
        }
        val invalid = NiuKqiCloud.login(" ", "", NiuKqiRegion.DOMESTIC)
        assertEquals(NiuSignInIssue.INPUT, NiuSignInIssue.from(invalid.exceptionOrNull()!!))
    }

    @Test fun retryOnlyTheListOnceAndPreserveFirstFailure() = kotlinx.coroutines.runBlocking {
        val attempts = mutableListOf<NiuSignInIssue>()
        var calls = 0
        val list = NiuKqiCloud.readVehicleList(onRetry = { attempts.add(it) }) {
            if (++calls == 1) throw java.net.SocketTimeoutException()
            emptyList()
        }
        assertTrue(list.isEmpty())
        assertEquals(2, calls)
        assertEquals(listOf(NiuSignInIssue.TIMEOUT), attempts)
        try {
            NiuKqiCloud.readVehicleList(onRetry = { fail("must not retry a rejection") }) {
                throw NiuKqiCloudError("test", 403)
            }
            fail("expected rejection")
        } catch (_: NiuKqiCloudError) { }
    }

    @Test fun listFailuresKeepTheSessionForOneManualReadWithoutSigningInAgain() {
        for (region in NiuKqiRegion.entries) {
            for (code in listOf(429, 500, 503, 599)) {
                val session = NiuKqiCloudSession(
                    "fixture", region, "test", expiresAt = nowBase + 3_600_000L,
                    refreshToken = "refresh", fallbackAccount = "fixture", fallbackPasswordHash = hash,
                )
                val read = readRequest(session)
                assertTrue(read.isVehicleList)
                assertFalse(read.copy(method = "POST").isVehicleList)
                assertFalse(read.copy(form = emptyMap()).isVehicleList)
                assertFalse(read.copy(url = region.apiHost + "v5/scooter/detail/test").isVehicleList)
                assertFalse(read.copy(url = "https://unrelated.test/v5/scooter/list").isVehicleList)
                val hooks = RecordingHooks()
                var calls = 0
                val transport = FakeTransport {
                    assertTrue(it.isVehicleList)
                    assertEquals("fixture", it.token)
                    if (++calls == 1) throw NiuKqiCloudError("private-data", httpCode = code)
                    JSONObject("""{"data":[{"sn":"TEST-1"}]}""")
                }
                fun get() = NiuKqiCloudAuth.authenticatedRead(
                    session, read, transport, { nowBase }, hooks = hooks,
                )
                val outage = failure { get() }
                assertEquals(1, calls)
                assertFalse(NiuKqiCloudAuth.isAuthLoss(outage))
                assertEquals(
                    if (code == 429) "账户已登录，车辆列表请求过于频繁。请稍后点「重新获取车辆」。"
                    else "账户已登录，车辆列表服务暂时不可用。请稍后点「重新获取车辆」。",
                    NiuKqiCloud.listFailureMessage(outage),
                )
                assertEquals("service · HTTP=${code / 100}xx · status=unknown · code=$code",
                    NiuSignInIssue.listDiagnostic(outage))
                assertFalse(NiuSignInIssue.diagnostic(outage).contains("code="))
                assertTrue(session.hasRenewalMaterial)
                assertEquals("TEST-1", NiuKqiCloud.parseBoundVehicles(get()).single().sn)
                assertEquals(2, calls)
                assertTrue(hooks.manual.isEmpty() && hooks.rejected.isEmpty() && hooks.renewed.isEmpty())
            }
        }
    }

    @Test fun accountAndVehicleChangesInvalidateAnUnfinishedSelection() {
        val vault = NiuKqiCredentialVault
        val previous = NiuKqiCredentials("00:11:22:33:44:55", "fixture")
        val replacement = previous.copy(bleMac = "00:11:22:33:44:66")
        val session = NiuKqiCloudSession("fixture", NiuKqiRegion.DOMESTIC, "test")
        try {
            assertTrue(vault.store(previous))
            val pending = vault.selectionEpoch()
            vault.resetLogin()
            assertEquals(NiuKqiCredentialVault.SelectionResult.CHANGED,
                vault.storeSelection(replacement, session, "TEST", null, pending))
            assertTrue(vault.current() === previous)
            val another = vault.selectionEpoch()
            assertTrue(vault.store(previous.copy()))
            assertEquals(NiuKqiCredentialVault.SelectionResult.CHANGED,
                vault.storeSelection(replacement, session, "TEST", null, another))
            assertEquals(previous, vault.current())
            // This JVM fixture has no persistent store. Report the failure and retain A.
            assertEquals(NiuKqiCredentialVault.SelectionResult.FAILED,
                vault.storeSelection(replacement, session, "TEST", null, vault.selectionEpoch()))
            assertEquals(previous, vault.current())
        } finally {
            vault.clear()
        }
    }

    @Test fun vehicleReadContainsIoFailureButPropagatesCancellation() {
        val offline = IOException("test")
        assertTrue(niuCloudResult<Unit> { throw offline }.exceptionOrNull() === offline)
        try {
            niuCloudResult<Unit> { throw java.util.concurrent.CancellationException() }
            fail("Cancellation was treated as a network failure")
        } catch (_: java.util.concurrent.CancellationException) { }
    }


    private val nowBase = 1_700_000_000_000L
    private val hash = NiuKqiCloud.passwordHash("synthetic-password")

    private class FakeTransport(
        private val handler: (NiuKqiCloudRequest) -> JSONObject,
    ) : NiuKqiCloudTransport {
        val requests: MutableList<NiuKqiCloudRequest> =
            Collections.synchronizedList(mutableListOf())
        override fun execute(request: NiuKqiCloudRequest): JSONObject {
            requests += request
            return handler(request)
        }
    }

    private class RecordingHooks : NiuKqiCloudAuthHooks {
        val renewed = CopyOnWriteArrayList<String>()
        val rejected = CopyOnWriteArrayList<String>()
        val manual = CopyOnWriteArrayList<String>()
        override fun sessionRenewed(session: NiuKqiCloudSession) {
            renewed += session.token
        }
        override fun passwordRejected(session: NiuKqiCloudSession) {
            rejected += session.token
        }
        override fun manualLoginRequired(session: NiuKqiCloudSession) {
            manual += session.token
        }
    }

    private fun tokenData(
        access: String,
        refresh: String? = null,
        expiresIn: Any? = null,
    ): JSONObject {
        val info = JSONObject().put("access_token", access)
        if (refresh != null) info.put("refresh_token", refresh)
        if (expiresIn != null) info.put("expires_in", expiresIn)
        return JSONObject().put("token", info)
    }

    private fun readRequest(session: NiuKqiCloudSession) = NiuKqiCloudRequest(
        method = "GET",
        url = session.region.apiHost + "v5/scooter/list",
        token = session.token,
    )

    private fun assertManual(t: Throwable) {
        val error = t as? NiuKqiCloudError
        assertNotNull("expected NiuKqiCloudError", error)
        assertTrue("expected authRequired", error!!.authRequired)
        assertFalse(error.message.orEmpty().contains(hash))
        assertFalse(error.message.orEmpty().contains("private-body"))
    }

    private fun failure(block: () -> Unit): Throwable {
        try {
            block()
        } catch (t: Throwable) {
            return t
        }
        fail("expected failure")
        throw AssertionError("unreachable")
    }

    @Test
    fun niuLoginReadsIndependentDeadlinesInBothRegionsAndKeepsLegacyAliases() {
        for (region in NiuKqiRegion.entries) {
            fun login(data: JSONObject) = NiuKqiCloud.parseLoginSession(data, region, "test", nowBase)!!
            val data = tokenData("access", "refresh").put("refresh_token_expires_in", " 7200 ")
            data.getJSONObject("token").put("token_expires_in", 3600)
            val session = login(data)
            assertEquals(nowBase + 3_600_000L, session.expiresAt)
            val deadline = nowBase + 7_200_000L
            assertEquals(deadline, session.authState.snapshot().refreshExpiresAt)
            assertEquals(deadline, session.copyForNewBinding().authState.snapshot().refreshExpiresAt)
            assertTrue(session.isUsable(deadline - 1))
            assertFalse(session.isUsable(deadline))
            assertFalse(NiuKqiCloudAuth.needsProactiveRefresh(session, nowBase + 3_539_999L, 60_000L))
            assertTrue(NiuKqiCloudAuth.needsProactiveRefresh(session, nowBase + 3_540_000L, 60_000L))

            val flat = JSONObject().put("access_token", "access").put("refreshToken", "refresh")
                .put("tokenExpiresIn", "1800").put("refreshTokenExpiresIn", 7200)
            assertEquals(nowBase + 1_800_000L, login(flat).expiresAt)
            assertEquals(deadline, login(flat).authState.snapshot().refreshExpiresAt)
            for (key in listOf("expires_in", "expiresIn", "expire_in")) {
                val legacy = tokenData("access", "refresh")
                legacy.getJSONObject("token").put(key, 3600).put("token_expires_in", 10)
                assertEquals(session.expiresAt, login(legacy).expiresAt)
            }
            for (bad in listOf(0, -1, true, "NaN", "Infinity", "", JSONObject.NULL)) {
                val malformed = tokenData("access", "refresh")
                malformed.getJSONObject("token").put("token_expires_in", bad).put("refresh_token_expires_in", bad)
                assertEquals(Long.MAX_VALUE, login(malformed).expiresAt)
                assertNull(login(malformed).authState.snapshot().refreshExpiresAt)
                assertEquals(session.expiresAt, login(malformed.put("token_expires_in", 3600)).expiresAt)
            }
            val refreshOnly = login(tokenData("access", "refresh").put("refresh_token_expires_in", 10))
            assertEquals(Long.MAX_VALUE, refreshOnly.expiresAt)
            assertTrue(refreshOnly.isUsable(nowBase + 11_000L))
            assertFalse(refreshOnly.canRenew(nowBase + 11_000L))
            assertNull(login(tokenData("access").put("refresh_token_expires_in", 7200)).authState.snapshot().refreshExpiresAt)
        }
    }

    @Test
    fun renewalDoesNotResetAnUnchangedRefreshDeadlineOrCarryItOverToANewToken() {
        val session = NiuKqiCloudSession(
            "old", NiuKqiRegion.DOMESTIC, "test", nowBase, refreshToken = "first",
            refreshExpiresAt = nowBase + 7_200_000L,
        )
        val hooks = RecordingHooks()
        var step = 0
        var clock = nowBase
        val transport = FakeTransport { req ->
            if (req.method == "GET") return@FakeTransport JSONObject().put("ok", true)
            assertEquals("refresh_token", req.form?.get("grant_type"))
            val response = when (++step) {
                1 -> tokenData("access-1")
                2 -> tokenData("access-2", "second")
                3 -> tokenData("access-3", "third").put("refresh_token_expires_in", 7200)
                else -> error("unexpected renewal")
            }
            response.getJSONObject("token").put("token_expires_in", "600")
            response
        }
        for (expected in listOf(nowBase + 7_200_000L, null, nowBase + 8_400_000L)) {
            NiuKqiCloudAuth.authenticatedRead(session, readRequest(session), transport, { clock }, hooks = hooks)
            assertEquals(clock + 600_000L, session.expiresAt)
            assertEquals(expected, session.authState.snapshot().refreshExpiresAt)
            clock += 600_000L
        }
        assertEquals(3, hooks.renewed.size)
        session.clearRenewalMaterial()
        assertNull(session.authState.snapshot().refreshExpiresAt)
    }

    @Test
    fun absoluteNiuDeadlinesUseUnixTimeOnBothLoginAndRenewal() {
        for (region in NiuKqiRegion.entries) {
            val nowSeconds = nowBase / 1000L
            fun login(access: Any, refresh: Any): NiuKqiCloudSession {
                val data = tokenData("first", "refresh").put("refresh_token_expires_in", refresh)
                data.getJSONObject("token").put("token_expires_in", access)
                return NiuKqiCloud.parseLoginSession(data, region, "test", nowBase)!!
            }
            val seconds = login(nowSeconds + 3600L, (nowSeconds + 7200L).toString())
            val millis = login((nowBase + 3_600_000L).toString(), nowBase + 7_200_000L)
            for (session in listOf(seconds, millis)) {
                assertEquals(nowBase + 3_600_000L, session.expiresAt)
                assertEquals(nowBase + 7_200_000L, session.authState.snapshot().refreshExpiresAt)
                assertFalse(session.isUsable(nowBase + 7_200_000L))
            }
            for (outlier in listOf("1e100", 99_999_999L, 99_999_999_999L)) {
                val unknown = login(outlier, outlier)
                assertEquals(Long.MAX_VALUE, unknown.expiresAt)
                assertNull(unknown.authState.snapshot().refreshExpiresAt)
            }
            assertFalse(login(nowSeconds, nowSeconds - 1).isUsable(nowBase))
            val stale = login(nowSeconds - 1, nowSeconds + 7200L)
            val requests = FakeTransport { req ->
                if (req.method == "GET") JSONObject().put("ok", true)
                else tokenData("next", "rotated")
                    .put("token_expires_in", (nowSeconds + 1200L).toString())
                    .put("refresh_token_expires_in", nowSeconds + 86400L)
            }
            val hooks = RecordingHooks()
            repeat(2) {
                NiuKqiCloudAuth.authenticatedRead(stale, readRequest(stale), requests, { nowBase }, hooks = hooks)
            }
            assertEquals(listOf("POST", "GET", "GET"), requests.requests.map { it.method })
            assertEquals(nowBase + 1_200_000L, stale.expiresAt)
            assertEquals(nowBase + 86_400_000L, stale.authState.snapshot().refreshExpiresAt)
        }
    }

    @Test
    fun shortLifetimesDoNotRenewOnEveryReadButStillHonorRejectionAndExpiry() {
        val data = tokenData("initial", "refresh").put("token_expires_in", 60)
        val session = NiuKqiCloud.parseLoginSession(data, NiuKqiRegion.DOMESTIC, "test", nowBase)!!
            .copyForNewBinding()
        val hooks = RecordingHooks()
        val transport = FakeTransport { req ->
            if (req.method == "POST") {
                assertEquals("refresh_token", req.form?.get("grant_type"))
                tokenData("renewed-${hooks.renewed.size}", expiresIn = 30)
            } else {
                if (req.token == "renewed-0") throw NiuKqiCloudError("unauthorized", httpCode = 401)
                JSONObject().put("ok", true)
            }
        }
        fun read(seconds: Long) = NiuKqiCloudAuth.authenticatedRead(
            session, readRequest(session), transport, { nowBase + seconds * 1000L }, hooks = hooks,
        )
        for (offset in listOf(0L, 1L, 59L)) assertTrue(read(offset).getBoolean("ok"))
        assertTrue(hooks.renewed.isEmpty())
        // The first token expires at 60s. Reject the first renewed token on a later read.
        val expireOnly = FakeTransport { req ->
            if (req.method == "GET") JSONObject().put("ok", true)
            else tokenData("renewed-0", expiresIn = 30)
        }
        NiuKqiCloudAuth.authenticatedRead(
            session, readRequest(session), expireOnly, { nowBase + 60_000L }, hooks = hooks,
        )
        assertEquals(listOf("POST", "GET"), expireOnly.requests.map { it.method })
        assertTrue(read(61).getBoolean("ok"))
        assertEquals(listOf("GET", "POST", "GET"), transport.requests.takeLast(3).map { it.method })
        assertTrue(read(62).getBoolean("ok"))
        assertEquals(2, hooks.renewed.size)
    }

    @Test
    fun explicitAuthLossWithAnExpiredRefreshRequiresManualLoginWithoutAnotherPost() {
        val session = NiuKqiCloudSession(
            "access", NiuKqiRegion.DOMESTIC, "test", refreshToken = "expired", refreshExpiresAt = nowBase,
        )
        val hooks = RecordingHooks()
        val transport = FakeTransport { throw NiuKqiCloudError("unauthorized", cloudStatus = 1131) }
        assertManual(failure {
            NiuKqiCloudAuth.authenticatedRead(session, readRequest(session), transport, { nowBase }, hooks = hooks)
        })
        assertEquals(listOf("GET"), transport.requests.map { it.method })
        assertEquals(1, hooks.manual.size)
    }

    @Test
    fun expiredRefreshIsNotSubmittedAndDoesNotShortenAccessOrTriggerEarlyPasswordLogin() {
        for (fallback in listOf(false, true)) {
            val session = NiuKqiCloudSession(
                "access", NiuKqiRegion.OVERSEAS, "test", nowBase + 10_000L, refreshToken = "expired",
                fallbackAccount = "owner@example.test".takeIf { fallback },
                fallbackPasswordHash = hash.takeIf { fallback }, refreshExpiresAt = nowBase,
            )
            val hooks = RecordingHooks()
            val transport = FakeTransport { req ->
                if (req.method == "GET") JSONObject().put("ok", true)
                else {
                    assertEquals("password", req.form?.get("grant_type"))
                    tokenData("new", "new-refresh").put("refresh_token_expires_in", 7200)
                }
            }
            fun readAt(now: Long) = NiuKqiCloudAuth.authenticatedRead(
                session, readRequest(session), transport, { now }, hooks = hooks,
            )
            assertTrue(readAt(nowBase).getBoolean("ok"))
            assertEquals(listOf("GET"), transport.requests.map { it.method })
            if (fallback) {
                assertTrue(readAt(nowBase + 10_000L).getBoolean("ok"))
                assertEquals(listOf("GET", "POST", "GET"), transport.requests.map { it.method })
                assertEquals(nowBase + 7_210_000L, session.authState.snapshot().refreshExpiresAt)
            } else {
                assertManual(failure { readAt(nowBase + 10_000L) })
                assertEquals(1, transport.requests.size)
                assertEquals(1, hooks.manual.size)
            }
        }
    }

    @Test
    fun loginParsingKeepsRefreshAndMissingOrZeroExpiryDoesNotExpireImmediately() {
        val zero = NiuKqiCloud.parseLoginSession(
            tokenData("access", "refresh", expiresIn = 0),
            NiuKqiRegion.DOMESTIC,
            "app",
            nowBase,
        )
        assertNotNull(zero)
        assertEquals("refresh", zero!!.refreshToken)
        assertEquals(Long.MAX_VALUE, zero.expiresAt)
        assertTrue(zero.isUsable(nowBase + 10L * 365L * 86400_000L))

        val missing = NiuKqiCloud.parseLoginSession(
            tokenData("access", null, expiresIn = null),
            NiuKqiRegion.OVERSEAS,
            "app",
            nowBase,
        )
        assertNotNull(missing)
        assertNull(missing!!.refreshToken)
        assertEquals(Long.MAX_VALUE, missing.expiresAt)

        val positive = NiuKqiCloud.parseLoginSession(
            tokenData("access", "refresh", expiresIn = "3600"),
            NiuKqiRegion.DOMESTIC,
            "app",
            nowBase,
        )
        assertEquals(nowBase + 3_600_000L, positive!!.expiresAt)

        val invalid = NiuKqiCloud.parseLoginSession(
            JSONObject().put("token", JSONObject()),
            NiuKqiRegion.DOMESTIC,
            "app",
            nowBase,
        )
        assertNull(invalid)
    }

    @Test
    fun sessionToStringAndFormatHideTokenAndDigestAndExpiredSessionNeedsRenewal() {
        val session = NiuKqiCloudSession(
            "secret-access-token",
            NiuKqiRegion.DOMESTIC,
            "app",
            nowBase - 1L,
            refreshToken = "secret-refresh-token",
            fallbackAccount = "owner@example.test",
            fallbackPasswordHash = hash,
        )
        val text = session.toString()
        assertFalse(text.contains("secret-access-token"))
        assertFalse(text.contains("secret-refresh-token"))
        assertFalse(text.contains("owner@example.test"))
        assertFalse(text.contains(hash))
        assertTrue(session.isExpired(nowBase))
        assertTrue(session.isUsable(nowBase))
        assertTrue(session.hasPasswordFallback)
        assertEquals(hash, session.passwordFallbackHash)

        val noRenewal = NiuKqiCloudSession("t", NiuKqiRegion.DOMESTIC, "app", nowBase - 1L)
        assertFalse(noRenewal.isUsable(nowBase))
        val invalidFallback = NiuKqiCloudSession(
            "t", NiuKqiRegion.DOMESTIC, "app", nowBase,
            fallbackAccount = "owner", fallbackPasswordHash = "not-a-digest",
        )
        assertFalse(invalidFallback.hasPasswordFallback)
    }

    @Test
    fun reactiveUnauthorizedRefreshesRetainsOrRotatesRefreshAndRetriesOnce() {
        var refreshCalls = 0
        var getCalls = 0
        val transport = FakeTransport { request ->
            if (request.form?.get("grant_type") == "refresh_token") {
                refreshCalls++
                assertEquals("POST", request.method)
                assertEquals("https://account.niu.com/v3/api/oauth2/token", request.url)
                assertEquals("refresh_token", request.form?.get("grant_type"))
                assertEquals("base", request.form?.get("scope"))
                assertEquals("old-refresh", request.form?.get("refresh_token"))
                assertEquals("test-app", request.form?.get("app_id"))
                assertNull(request.token)
                assertTrue(request.strictEnvelopeStatus)
                tokenData("new-access", "rotated-refresh", expiresIn = 3600)
            } else {
                getCalls++
                if (request.token == "new-access") {
                    JSONObject().put("data", JSONObject().put("ok", true))
                } else {
                    throw NiuKqiCloudError("unauthorized", httpCode = 401, cloudStatus = 1131)
                }
            }
        }
        val session = NiuKqiCloudSession(
            "old-access", NiuKqiRegion.DOMESTIC, "test-app", nowBase + 3_600_000L,
            refreshToken = "old-refresh",
        )
        val hooks = RecordingHooks()
        val result = NiuKqiCloudAuth.authenticatedRead(
            session = session,
            request = readRequest(session),
            transport = transport,
            now = { nowBase },
            hooks = hooks,
        )
        assertTrue(result.getJSONObject("data").getBoolean("ok"))
        assertEquals(1, refreshCalls)
        assertEquals(2, getCalls)
        assertEquals("new-access", session.token)
        assertEquals("rotated-refresh", session.refreshToken)
        assertEquals(nowBase + 3_600_000L, session.expiresAt)
        assertEquals(listOf("new-access"), hooks.renewed)
        assertTrue(hooks.rejected.isEmpty() && hooks.manual.isEmpty())
    }

    @Test
    fun refreshResponseWithoutRotatedTokenRetainsOldRefreshAndMissingExpiryStaysOpen() {
        var refreshCalls = 0
        var getCalls = 0
        val transport = FakeTransport { request ->
            if (request.form?.get("grant_type") == "refresh_token") {
                refreshCalls++
                tokenData("new-access", refresh = null, expiresIn = 0)
            } else {
                getCalls++
                if (request.token == "old-access" && getCalls == 1) {
                    throw NiuKqiCloudError("unauthorized", httpCode = 1131, cloudStatus = 1131)
                }
                JSONObject().put("ok", true)
            }
        }
        val session = NiuKqiCloudSession(
            "old-access", NiuKqiRegion.OVERSEAS, "test-app", nowBase + 100_000L,
            refreshToken = "keep-refresh",
        )
        val hooks = RecordingHooks()
        NiuKqiCloudAuth.authenticatedRead(
            session, readRequest(session), transport, { nowBase }, hooks = hooks,
        )
        assertEquals(1, refreshCalls)
        assertEquals(2, getCalls)
        assertEquals("new-access", session.token)
        assertEquals("keep-refresh", session.refreshToken)
        assertEquals(Long.MAX_VALUE, session.expiresAt)
        assertEquals(1, hooks.renewed.size)
    }

    @Test
    fun definitiveRefreshRejectionUsesPasswordFallbackOnce() {
        var refreshCalls = 0
        var passwordCalls = 0
        var getCalls = 0
        val transport = FakeTransport { request ->
            when (request.form?.get("grant_type")) {
                "refresh_token" -> {
                    refreshCalls++
                    throw NiuKqiCloudError("expired refresh body private-body",
                        httpCode = 200, cloudStatus = 1131)
                }
                "password" -> {
                    passwordCalls++
                    assertEquals("owner@example.test", request.form?.get("account"))
                    assertEquals(hash, request.form?.get("password"))
                    assertEquals("base", request.form?.get("scope"))
                    assertEquals("test-app", request.form?.get("app_id"))
                    assertNull(request.token)
                    tokenData("password-access", "password-refresh", expiresIn = 3600)
                }
                else -> {
                    getCalls++
                    if (request.token == "password-access") {
                        JSONObject().put("ok", true)
                    } else {
                        throw NiuKqiCloudError("unauthorized", httpCode = 401)
                    }
                }
            }
        }
        val session = NiuKqiCloudSession(
            "old-access", NiuKqiRegion.OVERSEAS, "test-app", nowBase + 3_600_000L,
            refreshToken = "bad-refresh",
            fallbackAccount = "owner@example.test",
            fallbackPasswordHash = hash,
        )
        val hooks = RecordingHooks()
        val result = NiuKqiCloudAuth.authenticatedRead(
            session, readRequest(session), transport, { nowBase }, hooks = hooks,
        )
        assertTrue(result.getBoolean("ok"))
        assertEquals(1, refreshCalls)
        assertEquals(1, passwordCalls)
        assertEquals(2, getCalls)
        assertEquals("password-access", session.token)
        assertEquals("password-refresh", session.refreshToken)
        assertTrue(session.hasPasswordFallback)
        assertEquals(listOf("password-access"), hooks.renewed)
        assertTrue(hooks.rejected.isEmpty() && hooks.manual.isEmpty())
    }

    @Test
    fun passwordRejectionClearsMaterialAndDoesNotRepeatAutomatically() {
        var refreshCalls = 0
        var passwordCalls = 0
        var getCalls = 0
        val transport = FakeTransport { request ->
            when (request.form?.get("grant_type")) {
                "refresh_token" -> {
                    refreshCalls++
                    throw NiuKqiCloudError("revoked private-body", httpCode = 401, cloudStatus = 1131)
                }
                "password" -> {
                    passwordCalls++
                    throw NiuKqiCloudError("bad password private-body", cloudStatus = 20014)
                }
                else -> {
                    getCalls++
                    throw NiuKqiCloudError("unauthorized", httpCode = 401, cloudStatus = 1131)
                }
            }
        }
        val session = NiuKqiCloudSession(
            "old-access", NiuKqiRegion.DOMESTIC, "test-app", nowBase + 3_600_000L,
            refreshToken = "revoked-refresh",
            fallbackAccount = "owner@example.test",
            fallbackPasswordHash = hash,
        )
        val hooks = RecordingHooks()
        val error = failure {
            NiuKqiCloudAuth.authenticatedRead(
                session, readRequest(session), transport, { nowBase }, hooks = hooks,
            )
        }
        assertManual(error)
        assertEquals(1, refreshCalls)
        assertEquals(1, passwordCalls)
        assertEquals(1, getCalls)
        assertEquals(1, hooks.rejected.size)
        assertTrue(hooks.renewed.isEmpty())
        assertFalse(session.hasPasswordFallback)
        assertFalse(session.hasRenewalMaterial)

        val second = failure {
            NiuKqiCloudAuth.authenticatedRead(
                session, readRequest(session), transport, { nowBase }, hooks = hooks,
            )
        }
        assertManual(second)
        assertEquals("password must not repeat or refresh after definitive failure", 0, passwordCalls - 1)
        assertTrue("definitive failure must not repeat refresh either", refreshCalls == 1)
    }

    @Test
    fun transientRefreshErrorsRetainSessionAndNeverUsePasswordFallback() {
        val failures: List<() -> Throwable> = listOf(
            { IOException("private-body") },
            { NiuKqiCloudError("rate limited private-body", httpCode = 200, cloudStatus = 20021) },
            { NiuKqiCloudError("server private-body", httpCode = 503) },
        )
        for (makeFailure in failures) {
            var passwordCalls = 0
            var getCalls = 0
            val transport = FakeTransport { request ->
                when (request.form?.get("grant_type")) {
                    "refresh_token" -> throw makeFailure()
                    "password" -> {
                        passwordCalls++
                        tokenData("should-not-happen")
                    }
                    else -> {
                        getCalls++
                        throw NiuKqiCloudError("unauthorized", httpCode = 401, cloudStatus = 1131)
                    }
                }
            }
            val session = NiuKqiCloudSession(
                "old-access", NiuKqiRegion.DOMESTIC, "test-app", nowBase + 3_600_000L,
                refreshToken = "old-refresh",
                fallbackAccount = "owner@example.test",
                fallbackPasswordHash = hash,
            )
            val hooks = RecordingHooks()
            val error = failure {
                NiuKqiCloudAuth.authenticatedRead(
                    session, readRequest(session), transport, { nowBase }, hooks = hooks,
                )
            }
            val cloud = error as NiuKqiCloudError
            assertFalse(cloud.authRequired)
            assertFalse(cloud.message.orEmpty().contains("private-body"))
            assertEquals(0, passwordCalls)
            assertEquals(1, getCalls)
            assertEquals("old-access", session.token)
            assertEquals("old-refresh", session.refreshToken)
            assertTrue(session.hasPasswordFallback)
            assertTrue(hooks.renewed.isEmpty() && hooks.rejected.isEmpty() && hooks.manual.isEmpty())
        }
    }

    @Test
    fun transientProactiveRefreshPreservesValidTokenAndExpiredTokenOutage() {
        var now = nowBase
        var refreshCalls = 0
        val transport = FakeTransport { request ->
            if (request.form?.get("grant_type") == "refresh_token") {
                refreshCalls++
                throw IOException("offline private-body")
            }
            if (request.token == "old-access") JSONObject().put("ok", true)
            else throw NiuKqiCloudError("unexpected")
        }
        val session = NiuKqiCloudSession(
            "old-access", NiuKqiRegion.DOMESTIC, "test-app", now + 10_000L,
            refreshToken = "old-refresh",
        )
        val hooks = RecordingHooks()
        val result = NiuKqiCloudAuth.authenticatedRead(
            session, readRequest(session), transport, { now }, hooks = hooks,
        )
        assertTrue(result.getBoolean("ok"))
        assertEquals(1, refreshCalls)
        assertEquals("old-access", session.token)
        assertEquals("old-refresh", session.refreshToken)
        assertTrue(hooks.renewed.isEmpty() && hooks.manual.isEmpty())

        now += 20_000L
        val expiredError = failure {
            NiuKqiCloudAuth.authenticatedRead(
                session, readRequest(session), transport, { now }, hooks = hooks,
            )
        }
        val expiredCloud = expiredError as NiuKqiCloudError
        assertFalse(expiredCloud.authRequired)
        assertFalse(expiredCloud.message.orEmpty().contains("private-body"))
        assertTrue(session.hasRenewalMaterial)
        assertTrue(hooks.manual.isEmpty())
    }

    @Test
    fun expiredAccessWithoutRefreshUsesPasswordFallbackOnceAndWithoutMaterialRequiresManual() {
        var passwordCalls = 0
        var getCalls = 0
        val transport = FakeTransport { request ->
            when (request.form?.get("grant_type")) {
                "password" -> {
                    passwordCalls++
                    tokenData("password-access", null, expiresIn = null)
                }
                null -> {
                    getCalls++
                    if (request.token == "password-access") JSONObject().put("ok", true)
                    else throw NiuKqiCloudError("unauthorized", httpCode = 401)
                }
                else -> throw AssertionError("unexpected refresh")
            }
        }
        val session = NiuKqiCloudSession(
            "expired-access", NiuKqiRegion.DOMESTIC, "test-app", nowBase - 1L,
            refreshToken = null,
            fallbackAccount = "owner@example.test",
            fallbackPasswordHash = hash,
        )
        val hooks = RecordingHooks()
        val result = NiuKqiCloudAuth.authenticatedRead(
            session, readRequest(session), transport, { nowBase }, hooks = hooks,
        )
        assertTrue(result.getBoolean("ok"))
        assertEquals(1, passwordCalls)
        assertEquals(1, getCalls)
        assertEquals("password-access", session.token)
        assertNull(session.refreshToken)
        assertEquals(Long.MAX_VALUE, session.expiresAt)
        assertTrue(session.hasPasswordFallback)
        assertEquals(1, hooks.renewed.size)

        val noRenewalTransport = FakeTransport { throw AssertionError("network must not run") }
        val manualHooks = RecordingHooks()
        val expired = NiuKqiCloudSession(
            "expired", NiuKqiRegion.OVERSEAS, "test-app", nowBase - 1L,
        )
        val error = failure {
            NiuKqiCloudAuth.authenticatedRead(
                expired, readRequest(expired), noRenewalTransport, { nowBase }, hooks = manualHooks,
            )
        }
        assertManual(error)
        assertTrue(noRenewalTransport.requests.isEmpty())
        assertEquals(1, manualHooks.manual.size)
        assertFalse(expired.hasRenewalMaterial)
    }

    @Test
    fun concurrentProactiveRequestsCoalesceOneRefresh() {
        val refreshCalls = AtomicInteger(0)
        val getCalls = AtomicInteger(0)
        val refreshStarted = CountDownLatch(1)
        val allowRefresh = CountDownLatch(1)
        val transport = FakeTransport { request ->
            if (request.form?.get("grant_type") == "refresh_token") {
                if (refreshCalls.incrementAndGet() == 1) {
                    refreshStarted.countDown()
                    assertTrue(allowRefresh.await(5, TimeUnit.SECONDS))
                }
                tokenData("new-access", "new-refresh", expiresIn = 3600)
            } else {
                getCalls.incrementAndGet()
                if (request.token == "new-access") JSONObject().put("ok", true)
                else throw NiuKqiCloudError("unauthorized", httpCode = 401)
            }
        }
        val session = NiuKqiCloudSession(
            "old-access", NiuKqiRegion.DOMESTIC, "test-app", nowBase + 10_000L,
            refreshToken = "old-refresh",
        )
        val hooks = RecordingHooks()
        val errors = CopyOnWriteArrayList<Throwable>()
        val results = AtomicInteger(0)
        val threads = List(2) {
            Thread {
                try {
                    val result = NiuKqiCloudAuth.authenticatedRead(
                        session, readRequest(session), transport, { nowBase }, hooks = hooks,
                    )
                    if (result.getBoolean("ok")) results.incrementAndGet()
                } catch (t: Throwable) {
                    errors += t
                }
            }.also { it.start() }
        }
        assertTrue(refreshStarted.await(5, TimeUnit.SECONDS))
        Thread.sleep(150)
        allowRefresh.countDown()
        threads.forEach { it.join(5_000) }
        assertTrue(errors.toString(), errors.isEmpty())
        assertEquals(2, results.get())
        assertEquals(1, refreshCalls.get())
        assertEquals(2, getCalls.get())
        assertEquals(1, hooks.renewed.size)
        assertEquals("new-access", session.token)
    }

    @Test
    fun concurrentUnauthorizedResponsesCoalesceOneRefreshAndRetry() {
        val refreshCalls = AtomicInteger(0)
        val oldGetArrivals = CountDownLatch(2)
        val newGetCalls = AtomicInteger(0)
        val transport = FakeTransport { request ->
            if (request.form?.get("grant_type") == "refresh_token") {
                refreshCalls.incrementAndGet()
                tokenData("new-access", "new-refresh", expiresIn = 3600)
            } else if (request.token == "old-access") {
                oldGetArrivals.countDown()
                assertTrue(oldGetArrivals.await(5, TimeUnit.SECONDS))
                throw NiuKqiCloudError("unauthorized", httpCode = 401)
            } else {
                newGetCalls.incrementAndGet()
                JSONObject().put("ok", true)
            }
        }
        val session = NiuKqiCloudSession(
            "old-access", NiuKqiRegion.DOMESTIC, "test-app", nowBase + 3_600_000L,
            refreshToken = "old-refresh",
        )
        val hooks = RecordingHooks()
        val errors = CopyOnWriteArrayList<Throwable>()
        val results = AtomicInteger(0)
        val threads = List(2) {
            Thread {
                try {
                    val result = NiuKqiCloudAuth.authenticatedRead(
                        session, readRequest(session), transport, { nowBase }, hooks = hooks,
                    )
                    if (result.getBoolean("ok")) results.incrementAndGet()
                } catch (t: Throwable) {
                    errors += t
                }
            }.also { it.start() }
        }
        threads.forEach { it.join(5_000) }
        assertTrue(errors.toString(), errors.isEmpty())
        assertEquals(2, results.get())
        assertEquals(1, refreshCalls.get())
        assertEquals(2, newGetCalls.get())
        assertEquals(1, hooks.renewed.size)
    }

    @Test
    fun staleTokenResponsesDoNotOverwriteCurrentCredentialsOrIdentity() {
        val session = NiuKqiCloudSession(
            "current-access", NiuKqiRegion.DOMESTIC, "test-app", nowBase + 3_600_000L,
            refreshToken = "refresh",
        )
        val state = session.authState
        assertFalse(
            state.applyRenewal(
                expectedToken = "stale-access",
                token = "stale-response",
                refreshToken = "stale-refresh",
                replaceRefreshToken = false,
                expiresAt = nowBase,
            ),
        )
        assertEquals("current-access", session.token)
        assertEquals("refresh", session.refreshToken)
    }

    @Test
    fun baseRequestTokenIsIgnoredAndCurrentTokenUsedWithoutRefresh() {
        val session = NiuKqiCloudSession(
            "new-access", NiuKqiRegion.DOMESTIC, "test-app", nowBase + 3_600_000L,
            refreshToken = "refresh",
        )
        val transport = FakeTransport { request ->
            assertEquals("new-access", request.token)
            JSONObject().put("ok", true)
        }
        val hooks = RecordingHooks()
        val outcome = NiuKqiCloudAuth.authenticatedRead(
            session,
            readRequest(session).copy(token = "old-access"),
            transport,
            { nowBase },
            hooks = hooks,
        )
        assertTrue(outcome.getBoolean("ok"))
        assertEquals(1, transport.requests.size)
        assertEquals("new-access", transport.requests.single().token)
        assertTrue(hooks.renewed.isEmpty())
    }

    @Test
    fun activeSessionIdentityIsStableAcrossRenewalAndUniquePerLogin() {
        val first = NiuKqiCloudSession("a", NiuKqiRegion.DOMESTIC, "app", nowBase + 10_000L)
        val second = NiuKqiCloudSession("a", NiuKqiRegion.DOMESTIC, "app", nowBase + 10_000L)
        assertNotEquals(first, second)
        assertNotEquals(first.sessionID, second.sessionID)
        assertTrue(
            first.authState.applyRenewal(
                expectedToken = "a",
                token = "b",
                refreshToken = null,
                replaceRefreshToken = false,
                expiresAt = Long.MAX_VALUE,
            ),
        )
        assertEquals(first, first)
        assertNotEquals(first, second)
        assertEquals("b", first.token)
        val rebound = first.copyForNewBinding()
        assertNotEquals(first, rebound)
        assertEquals("b", rebound.token)
        assertTrue(
            first.authState.applyRenewal(
                expectedToken = "b",
                token = "c",
                refreshToken = "new-refresh",
                replaceRefreshToken = true,
                expiresAt = Long.MAX_VALUE,
            ),
        )
        assertEquals("c", first.token)
        assertEquals("b", rebound.token)
    }

    @Test
    fun internalAuthDataClassesRedactSensitiveFieldsInToString() {
        val request = NiuKqiCloudRequest(
            method = "POST",
            url = "https://account.niu.com/v3/api/oauth2/token?sn=TEST0001",
            token = "secret-access-token",
            form = linkedMapOf(
                "refresh_token" to "secret-refresh-token",
                "password" to hash,
                "account" to "owner@example.test",
            ),
        )
        val credentials = NiuKqiCloudSessionCredentials(
            token = "secret-access-token",
            refreshToken = "secret-refresh-token",
            expiresAt = nowBase,
            fallbackAccount = "owner@example.test",
            fallbackPasswordHash = hash,
        )
        val oauth = NiuKqiCloudOAuthToken(
            token = "secret-access-token",
            refreshToken = "secret-refresh-token",
            expiresAt = nowBase,
        )
        val stored = NiuKqiStoredLogin(
            mac = "aabbccddeeff",
            sn = "PRIVATE-SN",
            region = NiuKqiRegion.DOMESTIC,
            appId = "test-app",
            token = "secret-access-token",
            expiresAt = nowBase,
            refreshToken = "secret-refresh-token",
            fallbackAccount = "owner@example.test",
            fallbackPasswordHash = hash,
        )
        val texts = listOf(request, credentials, oauth, stored).map { it.toString() }
        val secrets = listOf(
            "secret-access-token", "secret-refresh-token", hash,
            "owner@example.test", "aabbccddeeff", "PRIVATE-SN", "TEST0001",
        )
        for (text in texts) {
            for (secret in secrets) {
                assertFalse("$text leaked $secret", text.contains(secret))
            }
        }
        assertTrue(texts[0].startsWith("NiuKqiCloudRequest("))
        assertTrue(texts[1].startsWith("NiuKqiCloudSessionCredentials("))
        assertTrue(texts[2].startsWith("NiuKqiCloudOAuthToken("))
        assertTrue(texts[3].startsWith("NiuKqiStoredLogin("))
    }

    @Test
    fun nonGetRequestIsNeverReplayedOrRenewed() {
        val transport = FakeTransport { request ->
            assertEquals("POST", request.method)
            JSONObject().put("ok", true)
        }
        val session = NiuKqiCloudSession(
            "old-access", NiuKqiRegion.DOMESTIC, "test-app", nowBase - 1L,
            refreshToken = "refresh",
        )
        val hooks = RecordingHooks()
        val result = NiuKqiCloudAuth.authenticatedRead(
            session,
            NiuKqiCloudRequest(method = "POST", url = "https://app-api.niu.com/v5/write"),
            transport,
            { nowBase },
            hooks = hooks,
        )
        assertTrue(result.getBoolean("ok"))
        assertEquals(1, transport.requests.size)
        assertEquals("old-access", transport.requests.single().token)
        assertEquals("old-access", session.token)
        assertTrue(hooks.renewed.isEmpty())
    }

    @Test
    fun loginRecordCodecReadsLegacyAndRoundTripsOptionalRenewalMaterial() {
        val legacy = ByteArrayOutputStream()
        DataOutputStream(legacy).use { stream ->
            stream.writeUTF("aabbccddeeff")
            stream.writeUTF("TEST0001")
            stream.writeUTF("DOMESTIC")
            stream.writeUTF("test-app")
            stream.writeUTF("legacy-token")
            stream.writeLong(nowBase + 60_000L)
        }
        val old = NiuKqiLoginRecordCodec.decode(legacy.toByteArray())
        assertNotNull(old)
        assertEquals("legacy-token", old!!.token)
        assertNull(old.refreshToken)
        assertNull(old.fallbackAccount)
        assertNull(old.fallbackPasswordHash)

        val record = NiuKqiStoredLogin(
            mac = "aabbccddeeff",
            sn = "TEST0001",
            region = NiuKqiRegion.OVERSEAS,
            appId = "test-app",
            token = "access",
            expiresAt = Long.MAX_VALUE,
            refreshToken = "refresh",
            fallbackAccount = "owner@example.test",
            fallbackPasswordHash = hash,
        )
        assertEquals(record, NiuKqiLoginRecordCodec.decode(NiuKqiLoginRecordCodec.encode(record)))
        val timed = record.copy(refreshExpiresAt = nowBase + 7_200_000L)
        val encoded = NiuKqiLoginRecordCodec.encode(timed)
        assertEquals(timed, NiuKqiLoginRecordCodec.decode(encoded))
        for (variant in listOf(record, timed)) {
            val short = variant.copy(expiresAt = nowBase + 60_000L, accessReceivedAt = nowBase)
            assertEquals(short, NiuKqiLoginRecordCodec.decode(NiuKqiLoginRecordCodec.encode(short)))
        }
        assertNull(NiuKqiLoginRecordCodec.decode(encoded.copyOf(encoded.size - 1)))
        assertNull(NiuKqiLoginRecordCodec.decode(encoded + 0.toByte()))
        assertNull(NiuKqiLoginRecordCodec.decode(NiuKqiLoginRecordCodec.encode(record) + 9.toByte()))
        val withoutFallback = record.copy(fallbackAccount = null, fallbackPasswordHash = null)
        val decoded = NiuKqiLoginRecordCodec.decode(NiuKqiLoginRecordCodec.encode(withoutFallback))
        assertEquals(withoutFallback, decoded)
        assertNull(decoded!!.fallbackAccount)
        assertNull(NiuKqiLoginRecordCodec.decode(ByteArray(0)))
        assertNull(NiuKqiLoginRecordCodec.decode(byteArrayOf(1, 2, 3)))
    }
}
