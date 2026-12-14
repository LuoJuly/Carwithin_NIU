package com.example.carwithin

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Field codes recovered from the iOS 5.20.10 `manager` binary.
 *
 * Verification points in the binary (each is `mov w9, #imm; mov x1, x9;
 * bl 0x102d72d18`):
 *
 * ```
 * V1 projectionInfo 0x101ECB9C0  0x2F
 * V2 projectionInfo 0x100524AB4  0x56
 * V1 dbCommand      0x101ECC0C0  0x70
 * V2 dbCommand      0x100524854  0x52
 * V1 appCommand     0x101ECBDD4  0x38
 * V2 appCommand     0x10052586C  0x7F
 * ```
 */
class NiuDbFieldTest {
    @Test
    fun projectionInfoUsesV2CodeFromProtocol20() {
        assertEquals(0x56L, NiuDbField.PROJECTION_INFO.code(20))
        assertEquals(0x56L, NiuDbField.PROJECTION_INFO.code(21))
    }

    @Test
    fun projectionInfoFallsBackToV1CodeForLegacyProtocol() {
        assertEquals(0x2FL, NiuDbField.PROJECTION_INFO.code(10))
        assertEquals(0x2FL, NiuDbField.PROJECTION_INFO.code(19))
    }

    @Test
    fun dbCommandMatchesBothTables() {
        assertEquals(0x70L, NiuDbField.DB_COMMAND.code(10))
        assertEquals(0x52L, NiuDbField.DB_COMMAND.code(20))
    }

    @Test
    fun appCommandMatchesBothTables() {
        assertEquals(0x38L, NiuDbField.APP_COMMAND.code(10))
        assertEquals(0x7FL, NiuDbField.APP_COMMAND.code(20))
    }

    @Test
    fun describeIncludesVersionAndHexCode() {
        val v1 = NiuDbField.PROJECTION_INFO.describe(10)
        val v2 = NiuDbField.PROJECTION_INFO.describe(21)
        assertTrue(v1.contains("V1"))
        assertTrue(v1.contains("2F"))
        assertTrue(v2.contains("V2"))
        assertTrue(v2.contains("56"))
    }

    @Test
    fun frameStillCarriesSixteenBytePayload() {
        val frame = NiuInstructionFrame.create(
            NiuDbField.PROJECTION_INFO.code(20),
        ).encoded()
        assertEquals(20, frame.size)
        assertEquals(0x01.toByte(), frame[0])
        assertEquals(0x22.toByte(), frame[1])
        assertEquals(0x00.toByte(), frame[2])
    }

    @Test
    fun v2FrameMatchesRecoveredLayout() {
        val payload = ByteArray(16) { it.toByte() }
        val frame = NiuV2Frame(0x56, payload).encoded()
        assertEquals(24, frame.size)
        assertEquals(0xA5.toByte(), frame[0])
        assertEquals(0x5A.toByte(), frame[1])
        assertEquals(0x13.toByte(), frame[2]) // len = 16 + 3
        assertEquals(0x00.toByte(), frame[3])
        assertEquals(0x56.toByte(), frame[4])
        assertEquals(0x01.toByte(), frame[5])
        assertEquals(0x05.toByte(), frame[6])
        assertEquals(0x0F.toByte(), frame[22])
        assertEquals(0x96.toByte(), frame[23])
    }

    @Test
    fun v2FrameLengthUsesLittleEndian() {
        val payload = ByteArray(300) { it.toByte() }
        val frame = NiuV2Frame(0x7F, payload).encoded()
        // len = 303 = 0x012F
        assertEquals(0x2F.toByte(), frame[2])
        assertEquals(0x01.toByte(), frame[3])
        assertEquals(0x96.toByte(), frame.last())
    }
}
