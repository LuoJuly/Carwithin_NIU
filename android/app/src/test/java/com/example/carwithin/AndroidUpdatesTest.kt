package com.example.carwithin

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AndroidUpdatesTest {
    @Test fun acceptsForkAndroidReleaseTags() {
        listOf("android-v1.1", "android-v1.1.4", "android-v1.1.4-niu.3").forEach {
            assertTrue("$it should be accepted", AndroidUpdates.isAndroidTag(it))
        }
    }

    @Test fun rejectsOtherPlatformsAndAmbiguousTags() {
        listOf(
            "ios-v1.5.32-niu.3",
            "v1.1.4",
            "android-v1.1.4-niu",
            "android-v1.1.4-niu.",
            "android-v1.1.4-rc.1",
            "android-v1.1.4-niu.3.1",
            "xandroid-v1.1.4",
            "android-v1.1.4 ",
        ).forEach {
            assertFalse("$it should be rejected", AndroidUpdates.isAndroidTag(it))
        }
    }

    @Test fun extractsNumericBaseVersionFromAndroidTag() {
        assertEquals("1.1.4", AndroidUpdates.androidVersion("android-v1.1.4-niu.3"))
        assertEquals("1.1.4", AndroidUpdates.androidVersion("android-v1.1.4"))
        assertNull(AndroidUpdates.androidVersion("ios-v1.5.32-niu.3"))
    }
}
