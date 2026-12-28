package com.nexlink.security

import java.nio.ByteBuffer
import java.nio.charset.StandardCharsets
import java.security.KeyFactory
import java.security.MessageDigest
import java.security.Signature
import java.security.spec.X509EncodedKeySpec
import java.util.Base64

/**
 * Pure cryptographic helpers shared identically with macOS `PairingSAS`.
 */
object PairingCrypto {
    fun sha256Hex(data: ByteArray): String {
        val digest = MessageDigest.getInstance("SHA-256").digest(data)
        return digest.joinToString(separator = "") { byte -> "%02x".format(byte) }
    }

    /**
     * Deterministic, symmetric 6-digit Short Authentication String (SAS) matching macOS `PairingSAS.computeCode`.
     */
    fun computeSasCode(fingerprintA: String, fingerprintB: String): String {
        val a = fingerprintA.trim().lowercase()
        val b = fingerprintB.trim().lowercase()
        val first = if (a <= b) a else b
        val second = if (a <= b) b else a
        val input = "nexlink-sas-v1:$first:$second".toByteArray(StandardCharsets.UTF_8)
        val digest = MessageDigest.getInstance("SHA-256").digest(input)
        val raw = ByteBuffer.wrap(digest, 0, 4).int.toLong() and 0xFFFFFFFFL
        return "%06d".format(raw % 1_000_000L)
    }

    fun authSignaturePayload(serverCertFingerprint: String, nonceBase64: String): ByteArray {
        val normalized = serverCertFingerprint.trim().lowercase()
        return "nexlink-auth-v1:$normalized:$nonceBase64".toByteArray(StandardCharsets.UTF_8)
    }

    /**
     * Verifies a macOS CryptoKit P-256 ECDSA ASN.1 DER signature against an X.509 SubjectPublicKeyInfo DER key.
     */
    fun verifyClientSignature(
        publicKeyDerBase64: String,
        expectedFingerprint: String,
        serverCertFingerprint: String,
        nonceBase64: String,
        signatureDerBase64: String
    ): Boolean {
        return try {
            val publicKeyDer = Base64.getDecoder().decode(publicKeyDerBase64)
            val actualFingerprint = sha256Hex(publicKeyDer)
            if (!actualFingerprint.equals(expectedFingerprint.trim(), ignoreCase = true)) {
                return false
            }
            val keyFactory = KeyFactory.getInstance("EC")
            val publicKey = keyFactory.generatePublic(X509EncodedKeySpec(publicKeyDer))
            val signatureBytes = Base64.getDecoder().decode(signatureDerBase64)
            val payload = authSignaturePayload(serverCertFingerprint, nonceBase64)

            val verifier = Signature.getInstance("SHA256withECDSA")
            verifier.initVerify(publicKey)
            verifier.update(payload)
            verifier.verify(signatureBytes)
        } catch (_: Exception) {
            false
        }
    }
}
