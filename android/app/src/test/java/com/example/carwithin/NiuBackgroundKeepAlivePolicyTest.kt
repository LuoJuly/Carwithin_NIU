package com.example.carwithin

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class NiuBackgroundKeepAlivePolicyTest {
    @Test fun keepAliveRequiresEnabledPermissionAndSessionGlobally() {
        assertTrue(niuBackgroundKeepAliveAllowed(
            enabled = true, hasPermission = true, sessionActive = true,
        ))
        // Global setting: model identity and P2P mode are not prerequisites.
        assertTrue(niuBackgroundKeepAliveAllowed(true, true, true, false))
        // Default off, no implicit permission, no session.
        assertFalse(niuBackgroundKeepAliveAllowed(true, true, false))
        assertFalse(niuBackgroundKeepAliveAllowed(true, false, true))
        assertFalse(niuBackgroundKeepAliveAllowed(false, true, true))
        assertFalse(niuBackgroundKeepAliveAllowed(false, false, false))
        assertFalse(niuBackgroundKeepAliveAllowed(true, true, false, false))
        assertFalse(NIU_BACKGROUND_KEEPALIVE_DEFAULT)
        assertTrue(NIU_BACKGROUND_KEEPALIVE_RATIONALE.contains("默认关闭"))
    }
}
