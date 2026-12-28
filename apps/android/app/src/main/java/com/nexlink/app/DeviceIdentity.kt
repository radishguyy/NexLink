package com.nexlink.app

import android.os.Build

/**
 * Shared conceptual identity exposed during local `_nexlink._tcp` discovery.
 * Contains only minimal non-sensitive metadata — never IMEI, serials, pairing codes, or ADB ports.
 */
data class DeviceIdentity(
    val id: String,
    val displayName: String,
    val manufacturer: String,
    val model: String,
    val osVersion: String,
    val sdkInt: Int,
    val platform: String = "android",
    val protocolVersion: String = PROTOCOL_VERSION
) {
    fun toTxtRecords(): Map<String, String> = buildMap {
        put("v", protocolVersion)
        put("id", id.take(64))
        put("name", displayName.take(63))
        put("plat", platform)
        if (manufacturer.isNotBlank()) put("mfr", manufacturer.take(48))
        if (model.isNotBlank()) put("model", model.take(48))
        if (osVersion.isNotBlank()) put("os", osVersion.take(24))
    }

    companion object {
        const val SERVICE_TYPE = "_nexlink._tcp."
        const val PROTOCOL_VERSION = "1"
        val DISALLOWED_KEYS = setOf("pairingcode", "secret", "token", "adbport", "serial", "imei")

        fun fromBuild(ephemeralId: String): DeviceIdentity {
            val manufacturer = Build.MANUFACTURER?.trim().orEmpty().ifEmpty { "Unknown" }
            val model = Build.MODEL?.trim().orEmpty().ifEmpty { "Unknown" }
            val displayName = if (model.startsWith(manufacturer, ignoreCase = true)) {
                model
            } else {
                "$manufacturer $model"
            }
            return DeviceIdentity(
                id = ephemeralId,
                displayName = displayName,
                manufacturer = manufacturer,
                model = model,
                osVersion = Build.VERSION.RELEASE ?: "Unknown",
                sdkInt = Build.VERSION.SDK_INT
            )
        }
    }
}
