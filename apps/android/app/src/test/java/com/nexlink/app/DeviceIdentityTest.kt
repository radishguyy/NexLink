package com.nexlink.app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class DeviceIdentityTest {
    @Test
    fun txtRecordsContainRequiredKeysAndExcludeSecrets() {
        val identity = DeviceIdentity(
            id = "ephemeral-id-1234",
            displayName = "Redmi Note 17 Pro 5G",
            manufacturer = "Xiaomi",
            model = "25090RA98G",
            osVersion = "15",
            sdkInt = 35
        )

        val txt = identity.toTxtRecords()
        assertEquals("1", txt["v"])
        assertEquals("ephemeral-id-1234", txt["id"])
        assertEquals("android", txt["plat"])
        assertEquals("Redmi Note 17 Pro 5G", txt["name"])
        assertEquals("Xiaomi", txt["mfr"])
        assertEquals("25090RA98G", txt["model"])
        assertEquals("15", txt["os"])

        for (forbidden in DeviceIdentity.DISALLOWED_KEYS) {
            assertFalse("TXT must not contain '$forbidden'", txt.keys.any { it.equals(forbidden, ignoreCase = true) })
        }
    }

    @Test
    fun txtRecordsRespectLengthLimits() {
        val identity = DeviceIdentity(
            id = "a".repeat(120),
            displayName = "b".repeat(120),
            manufacturer = "c".repeat(120),
            model = "d".repeat(120),
            osVersion = "e".repeat(120),
            sdkInt = 35
        )

        val txt = identity.toTxtRecords()
        assertTrue(txt.getValue("id").length <= 64)
        assertTrue(txt.getValue("name").length <= 63)
        assertTrue(txt.getValue("mfr").length <= 48)
        assertTrue(txt.getValue("model").length <= 48)
        assertTrue(txt.getValue("os").length <= 24)
    }
}
