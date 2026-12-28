package com.nexlink.security

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import org.json.JSONArray
import org.json.JSONObject
import java.math.BigInteger
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.spec.ECGenParameterSpec
import java.util.Date
import javax.net.ssl.KeyManagerFactory
import javax.net.ssl.SSLContext
import javax.security.auth.x500.X500Principal

data class PinnedMacPeer(
    val deviceId: String,
    val deviceName: String,
    val fingerprint: String,
    val publicKeyDerBase64: String,
    val pairedAtMs: Long
)

/**
 * Manages AndroidKeyStore ECDSA P-256 server TLS identity and pinned macOS peer public keys.
 */
class KeystoreIdentity(context: Context) {
    private val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    fun ensureServerIdentity(): ServerTlsIdentity {
        val keyStore = KeyStore.getInstance(ANDROID_KEYSTORE).apply { load(null) }
        if (!keyStore.containsAlias(KEY_ALIAS)) {
            generateServerKeyPair()
            keyStore.load(null)
        }

        val cert = keyStore.getCertificate(KEY_ALIAS)
            ?: throw IllegalStateException("AndroidKeyStore missing NexLink server certificate.")
        val certFingerprint = PairingCrypto.sha256Hex(cert.encoded)

        val kmf = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm())
        kmf.init(keyStore, null)

        val sslContext = try {
            SSLContext.getInstance("TLSv1.3")
        } catch (_: Exception) {
            SSLContext.getInstance("TLS")
        }
        sslContext.init(kmf.keyManagers, null, null)

        return ServerTlsIdentity(
            sslContext = sslContext,
            certificateFingerprint = certFingerprint
        )
    }

    private fun generateServerKeyPair() {
        val now = Date()
        val tenYearsLater = Date(now.time + 10L * 365L * 24L * 60L * 60L * 1000L)
        val spec = KeyGenParameterSpec.Builder(
            KEY_ALIAS,
            KeyProperties.PURPOSE_SIGN or KeyProperties.PURPOSE_VERIFY
        )
            .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
            .setDigests(
                KeyProperties.DIGEST_NONE,
                KeyProperties.DIGEST_SHA256,
                KeyProperties.DIGEST_SHA384,
                KeyProperties.DIGEST_SHA512
            )
            .setCertificateSubject(X500Principal("CN=NexLink Android Companion"))
            .setCertificateSerialNumber(BigInteger.valueOf(System.currentTimeMillis()))
            .setCertificateNotBefore(now)
            .setCertificateNotAfter(tenYearsLater)
            .build()

        val generator = KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, ANDROID_KEYSTORE)
        generator.initialize(spec)
        generator.generateKeyPair()
    }

    fun loadPinnedPeers(): List<PinnedMacPeer> {
        val raw = prefs.getString(KEY_PINNED_PEERS, null) ?: return emptyList()
        return try {
            val array = JSONArray(raw)
            buildList {
                for (i in 0 until array.length()) {
                    val obj = array.getJSONObject(i)
                    add(
                        PinnedMacPeer(
                            deviceId = obj.getString("deviceId"),
                            deviceName = obj.optString("deviceName", "Mac"),
                            fingerprint = obj.getString("fingerprint").lowercase(),
                            publicKeyDerBase64 = obj.getString("publicKeyDerBase64"),
                            pairedAtMs = obj.optLong("pairedAtMs", 0L)
                        )
                    )
                }
            }
        } catch (_: Exception) {
            emptyList()
        }
    }

    fun isPinned(deviceId: String, fingerprint: String): Boolean {
        return loadPinnedPeers().any {
            it.deviceId == deviceId && it.fingerprint.equals(fingerprint, ignoreCase = true)
        }
    }

    fun pinPeer(peer: PinnedMacPeer) {
        val updated = loadPinnedPeers().filterNot { it.deviceId == peer.deviceId } + peer
        savePinnedPeers(updated)
    }

    fun unpair(deviceId: String) {
        val updated = loadPinnedPeers().filterNot { it.deviceId == deviceId }
        savePinnedPeers(updated)
    }

    private fun savePinnedPeers(peers: List<PinnedMacPeer>) {
        val array = JSONArray()
        peers.forEach { peer ->
            array.put(
                JSONObject().apply {
                    put("deviceId", peer.deviceId)
                    put("deviceName", peer.deviceName)
                    put("fingerprint", peer.fingerprint.lowercase())
                    put("publicKeyDerBase64", peer.publicKeyDerBase64)
                    put("pairedAtMs", peer.pairedAtMs)
                }
            )
        }
        prefs.edit().putString(KEY_PINNED_PEERS, array.toString()).apply()
    }

    data class ServerTlsIdentity(
        val sslContext: SSLContext,
        val certificateFingerprint: String
    )

    companion object {
        private const val ANDROID_KEYSTORE = "AndroidKeyStore"
        private const val KEY_ALIAS = "nexlink_tls_server_p256_v2"
        private const val PREFS_NAME = "nexlink_pinned_peers"
        private const val KEY_PINNED_PEERS = "peers_json"
    }
}
