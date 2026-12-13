package com.example.carwithin;

import org.junit.Test;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

public class NiuStreamOptionsTest {
    @Test public void positionalConstructorKeepsUiContract() {
        NiuStreamOptions options = new NiuStreamOptions(true, true, 5, 3000, true, 1, 42);
        assertTrue(options.checksum());
        assertTrue(options.fragmentedWrite());
        assertEquals(5, options.fragmentDelayMs());
        assertEquals(3000, options.autoRefreshMs());
        assertTrue(options.refreshAfterMotion());
        assertEquals(1, options.keyframeSeconds());
        assertEquals(42, options.spsLevel());
        assertEquals(1000L, options.keyframeMillis());
    }

    @Test public void everyOptionIsIndependent() {
        NiuStreamOptions noChecksum = new NiuStreamOptions(false, false, 0, 0, false, 1, 0);
        NiuStreamOptions noFragment = new NiuStreamOptions(true, false, 100, 0, false, 1, 0);
        assertFalse(noChecksum.checksum());
        assertTrue(noFragment.checksum());
        assertFalse(noFragment.fragmentedWrite());
        assertEquals(100, noFragment.fragmentDelayMs());
        assertEquals(NiuStreamOptions.SPS_AUTO, noChecksum.spsLevel());
    }

    @Test public void existingNiuBehaviorIsTheNullableDefaults() {
        NiuStreamOptions options = NiuStreamOptions.defaults();
        assertTrue(options.checksum());
        assertFalse(options.fragmentedWrite());
        assertEquals(0, options.fragmentDelayMs());
        assertEquals(0, options.autoRefreshMs());
        assertFalse(options.refreshAfterMotion());
        assertEquals(1, options.keyframeSeconds());
        assertEquals(NiuStreamOptions.SPS_AUTO, options.spsLevel());
    }

    @Test public void unsafeFragmentAndGopValuesAreBounded() {
        NiuStreamOptions options = new NiuStreamOptions(false, true, 250, -1, false, 10, 99);
        assertEquals(100, options.fragmentDelayMs());
        assertEquals(0, options.autoRefreshMs());
        assertEquals(2, options.keyframeSeconds());
        assertEquals(NiuStreamOptions.SPS_AUTO, options.spsLevel());
        assertEquals(0, new NiuStreamOptions(false, true, -5, 10, false, 0, 22).fragmentDelayMs());
        assertEquals(1, new NiuStreamOptions(false, true, -5, 10, false, 0, 22).keyframeSeconds());
    }

    @Test public void allOfferedSpsLevelsSurviveConstruction() {
        for (int level : new int[]{0, 22, 30, 31, 32, 40, 42}) {
            assertEquals(level, new NiuStreamOptions(true, false, 0, 0, false, 1, level).spsLevel());
        }
    }
}
