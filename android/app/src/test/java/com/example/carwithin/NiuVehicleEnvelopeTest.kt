package com.example.carwithin

import javax.crypto.KeyGenerator
import org.junit.Assert.*
import org.junit.Test

class NiuVehicleEnvelopeTest {
    private val value = NiuKqiCredentials("00:11:22:33:44:55", "synthetic-only", "sample",
        null, "试验车辆", 20)
    private fun key() = KeyGenerator.getInstance("AES").apply { init(256) }.generateKey()

    @Test fun restoresOnlyWithOriginalKey() {
        val key = key()
        val bytes = NiuVehicleEnvelope.seal(value, key)
        assertEquals(value, NiuVehicleEnvelope.open(bytes, key))
        val vehicle = NiuKqiBoundVehicle("TEST0007", "通勤", "NX")
        assertEquals("通勤 · NX · SN …0007", vehicle.selectionLabel)
        val named = value.copy(vehicleLabel = vehicle.selectionLabel)
        assertEquals(named, NiuVehicleEnvelope.open(NiuVehicleEnvelope.seal(named, key), key))
        assertFalse(bytes.contentEquals(NiuVehicleEnvelope.seal(value, key)))
        assertFalse(bytes.decodeToString().contains(value.blePassword))
        assertTrue(runCatching { NiuVehicleEnvelope.open(bytes, this.key()) }.isFailure)
        bytes[bytes.lastIndex] = (bytes.last().toInt() xor 1).toByte()
        assertTrue(runCatching { NiuVehicleEnvelope.open(bytes, key) }.isFailure)
        assertTrue(runCatching { NiuVehicleEnvelope.open(bytes.copyOf(10), key) }.isFailure)
    }

    @Test fun rejectsAnUnrelatedVehicleOrInvalidRecord() {
        assertTrue(value.matchesPeer("00-11-22-33-44-55"))
        assertFalse(value.matchesPeer("00-11-22-33-44-56"))
        assertFalse(value.copy(bleMac = "x").validForStorage())
        assertFalse(value.copy(blePassword = "").validForStorage())
        assertFalse(value.copy(protocolVersion = 0).validForStorage())
        assertFalse(value.toString().contains(value.blePassword))
    }
}
