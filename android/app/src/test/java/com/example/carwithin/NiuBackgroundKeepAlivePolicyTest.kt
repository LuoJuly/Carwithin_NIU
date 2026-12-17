package com.example.carwithin

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class NiuBackgroundKeepAlivePolicyTest {
    @Test fun keepAliveRequiresAllFourConditions() {
        assertTrue(niuBackgroundKeepAliveAllowed(
            enabled = true, hasPermission = true, sessionActive = true, modelUsesNiu = true,
        ))
        // Default off, no implicit permission, no session, no NIU model.
        assertFalse(niuBackgroundKeepAliveAllowed(true, true, true, false))
        assertFalse(niuBackgroundKeepAliveAllowed(true, true, false, true))
        assertFalse(niuBackgroundKeepAliveAllowed(true, false, true, true))
        assertFalse(niuBackgroundKeepAliveAllowed(false, true, true, true))
        assertFalse(niuBackgroundKeepAliveAllowed(false, false, false, false))
    }
}
