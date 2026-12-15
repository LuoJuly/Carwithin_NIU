package com.example.carwithin

import javax.crypto.KeyGenerator
import org.junit.Assert.*
import org.junit.Test

class NiuVehicleEnvelopeTest {
    private val value = NiuKqiCredentials("00:11:22:33:44:55", "synthetic-only", "sample",
        null, "试验车辆", 20)
    private fun key() = KeyGenerator.getInstance("AES").apply { init(256) }.generateKey()

    @Test fun domesticVehiclesUseSerialAndModelFromItems() {
        val cars = NiuKqiCloud.parseBoundVehicles(org.json.JSONObject("""{"data":{"items":[
            {"sn_id":" TEST0001 ","scooter_name":"A","sku_name":"NX","product_type":"B"},
            {"sn_id":"TEST0002","sku_name":"","product_type":"NXT"},{"sn":"TEST0001"}
        ]}}"""))
        assertEquals(listOf("TEST0001", "TEST0002"), cars.map { it.sn })
        assertEquals("A · NX · SN …0001", cars.first().selectionLabel)
        assertEquals("NXT", cars.last().model)
    }

    @Test fun vehicleListSupportsDirectAndNestedArrays() {
        fun parse(json: String) = NiuKqiCloud.parseBoundVehicles(org.json.JSONObject(json))
        val cars = parse("""{"data":[{"sn":" TEST0001 ","name":"A","skuName":"NX"},{"sn":"TEST0002","model":"NXT"},{"sn":"TEST0001"}]}""")
        assertEquals(listOf("TEST0001", "TEST0002"), cars.map { it.sn })
        assertEquals("A · NX · SN …0001", cars.first().selectionLabel)
        assertEquals("NXT", cars.last().model)
        assertEquals(1, parse("""{"data":{"list":[{"sn":"TEST0001"}]}}""").size)
        assertTrue(parse("""{"data":[]}""").isEmpty())
        assertTrue(runCatching { parse("""{"data":[{"sn":null}]}""") }.isFailure)
    }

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
