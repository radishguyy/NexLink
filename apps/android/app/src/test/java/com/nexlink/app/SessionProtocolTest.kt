package com.nexlink.app

import com.nexlink.security.PairingCrypto
import com.nexlink.transport.SessionFrameCodec
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.nio.ByteBuffer
import java.nio.charset.StandardCharsets
import java.security.KeyPairGenerator
import java.security.MessageDigest
import java.security.Signature
import java.security.spec.ECGenParameterSpec
import java.util.Base64

class SessionProtocolTest {
    @Test
    fun sasCodeIsSymmetricAndMatchesMacOSCrossPlatformVector() {
        val fpA = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
        val fpB = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"

        val codeAB = PairingCrypto.computeSasCode(fpA, fpB)
        val codeBA = PairingCrypto.computeSasCode(fpB, fpA)
        val codeUpper = PairingCrypto.computeSasCode(fpA.uppercase(), fpB)

        assertEquals(6, codeAB.length)
        assertEquals(codeAB, codeBA)
        assertEquals(codeAB, codeUpper)

        val digest = MessageDigest.getInstance("SHA-256")
            .digest("nexlink-sas-v1:$fpA:$fpB".toByteArray(StandardCharsets.UTF_8))
        val raw = ByteBuffer.wrap(digest, 0, 4).int.toLong() and 0xFFFFFFFFL
        val expected = "%06d".format(raw % 1_000_000L)
        assertEquals(expected, codeAB)
    }

    @Test
    fun frameCodecRoundTripsMultipleFramesAndRejectsOversizedHeader() {
        val p1 = """{"type":"session.ping","version":1}""".toByteArray(StandardCharsets.UTF_8)
        val p2 = """{"type":"session.pong","version":1}""".toByteArray(StandardCharsets.UTF_8)

        val out = ByteArrayOutputStream()
        SessionFrameCodec.writeFrame(out, p1)
        SessionFrameCodec.writeFrame(out, p2)

        val input = ByteArrayInputStream(out.toByteArray())
        assertArrayEquals(p1, SessionFrameCodec.readFrame(input))
        assertArrayEquals(p2, SessionFrameCodec.readFrame(input))
        assertNull(SessionFrameCodec.readFrame(input))

        val badHeader = ByteBuffer.allocate(4).putInt(SessionFrameCodec.MAX_PAYLOAD_BYTES + 1).array()
        var threw = false
        try {
            SessionFrameCodec.readFrame(ByteArrayInputStream(badHeader))
        } catch (_: IOException) {
            threw = true
        }
        assertTrue("Expected IOException on oversized frame header", threw)
    }

    @Test
    fun ecdsaP256ChallengeSignatureVerificationWorksAndRejectsTampering() {
        val generator = KeyPairGenerator.getInstance("EC")
        generator.initialize(ECGenParameterSpec("secp256r1"))
        val keyPair = generator.generateKeyPair()

        val pubDer = keyPair.public.encoded
        val pubDerBase64 = Base64.getEncoder().encodeToString(pubDer)
        val clientFP = PairingCrypto.sha256Hex(pubDer)
        val serverFP = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
        val nonceBase64 = "dGVzdC1ub25jZQ=="

        val payload = PairingCrypto.authSignaturePayload(serverFP, nonceBase64)
        val signer = Signature.getInstance("SHA256withECDSA")
        signer.initSign(keyPair.private)
        signer.update(payload)
        val sigBase64 = Base64.getEncoder().encodeToString(signer.sign())

        assertTrue(
            PairingCrypto.verifyClientSignature(
                publicKeyDerBase64 = pubDerBase64,
                expectedFingerprint = clientFP,
                serverCertFingerprint = serverFP,
                nonceBase64 = nonceBase64,
                signatureDerBase64 = sigBase64
            )
        )

        // Tampered server cert fingerprint must fail channel binding.
        assertFalse(
            PairingCrypto.verifyClientSignature(
                publicKeyDerBase64 = pubDerBase64,
                expectedFingerprint = clientFP,
                serverCertFingerprint = "ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff",
                nonceBase64 = nonceBase64,
                signatureDerBase64 = sigBase64
            )
        )
    }
}
