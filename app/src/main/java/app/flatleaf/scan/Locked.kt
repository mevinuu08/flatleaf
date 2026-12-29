package app.flatleaf.scan

import java.security.MessageDigest
import java.security.SecureRandom
import java.text.Normalizer
import javax.crypto.Cipher
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec

/** Locks a PDF with a password: AES with a 256-bit key, as set down in ISO 32000-2 (security handler revision 6). */
class Locked(password: String) {
    private val random = SecureRandom()
    private fun bytes(n: Int) = ByteArray(n).also { random.nextBytes(it) }
    private val key = bytes(32)
    val id = bytes(16)
    /** The entry that tells a reader how to check the password and find the key. Its own text is never locked. */
    val entry: String

    init {
        val pw = Normalizer.normalize(password, Normalizer.Form.NFKC).toByteArray().let { it.copyOf(minOf(it.size, 127)) }
        val none = ByteArray(0)
        val us = bytes(16); val u = hash(pw, us.copyOfRange(0, 8), none) + us
        val ue = aes("AES/CBC/NoPadding", hash(pw, us.copyOfRange(8, 16), none), ByteArray(16)).doFinal(key)
        // The owner's password is a random one that nobody knows, so the one that was typed is the only way in.
        val own = bytes(32); val os = bytes(16); val o = hash(own, os.copyOfRange(0, 8), u) + os
        val oe = aes("AES/CBC/NoPadding", hash(own, os.copyOfRange(8, 16), u), ByteArray(16)).doFinal(key)
        // Everything is allowed once it is open: -4 sets every permission.
        val perms = byteArrayOf(-4, -1, -1, -1, -1, -1, -1, -1, 'T'.code.toByte(), 'a'.code.toByte(), 'd'.code.toByte(), 'b'.code.toByte()) + bytes(4)
        val pe = Cipher.getInstance("AES/ECB/NoPadding").apply { init(Cipher.ENCRYPT_MODE, SecretKeySpec(key, "AES")) }.doFinal(perms)
        entry = "<</Filter/Standard/V 5/R 6/Length 256/P -4/U<${hex(u)}>/UE<${hex(ue)}>/O<${hex(o)}>/OE<${hex(oe)}>/Perms<${hex(pe)}>" +
            "/CF<</StdCF<</Type/CryptFilter/CFM/AESV3/AuthEvent/DocOpen/Length 32>>>>/StmF/StdCF/StrF/StdCF>>"
    }

    /** One stream or piece of text, locked. The first 16 bytes are its own random start value. */
    fun lock(d: ByteArray): ByteArray { val iv = bytes(16); return iv + aes("AES/CBC/PKCS5Padding", key, iv).doFinal(d) }

    private fun aes(how: String, k: ByteArray, iv: ByteArray) = Cipher.getInstance(how).apply { init(Cipher.ENCRYPT_MODE, SecretKeySpec(k, "AES"), IvParameterSpec(iv)) }

    /** Algorithm 2.B: deliberately slow to work out, which makes guessing passwords slow too. */
    private fun hash(pw: ByteArray, salt: ByteArray, u: ByteArray): ByteArray {
        var k = MessageDigest.getInstance("SHA-256").digest(pw + salt + u)
        var i = 0
        while (true) {
            val part = pw + k + u; val all = ByteArray(part.size * 64) { part[it % part.size] }
            val e = aes("AES/CBC/NoPadding", k.copyOfRange(0, 16), k.copyOfRange(16, 32)).doFinal(all)
            k = MessageDigest.getInstance(arrayOf("SHA-256", "SHA-384", "SHA-512")[(0 until 16).sumOf { e[it].toInt() and 255 } % 3]).digest(e)
            i++
            if (i >= 64 && (e.last().toInt() and 255) <= i - 32) return k.copyOf(32)
        }
    }

    companion object {
        /** iPhones do not open a file whose password has anything but plain letters, numbers and signs in it, although the standard allows it. */
        fun fits(password: String) = password.isNotEmpty() && password.all { it in ' '..'~' }

        private const val DIGITS = "0123456789ABCDEF"
        fun hex(b: ByteArray) = StringBuilder(b.size * 2).apply { for (x in b) { append(DIGITS[x.toInt() shr 4 and 15]); append(DIGITS[x.toInt() and 15]) } }.toString()
    }
}
