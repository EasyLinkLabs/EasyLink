package io.easylinklabs.easylink

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** One private store, with no migration, biometric prompt or automatic reset.
 * Only opaque authenticated ciphertext is committed to the app preferences.
 * No activity or file picker owns this key. The key never leaves AndroidKeyStore.
 */
internal class DeviceVault(context: Context, messenger: BinaryMessenger) {
    private val preferences = context.getSharedPreferences("el_identity_v1", Context.MODE_PRIVATE)
    private val channel = MethodChannel(
        messenger, "io.easylinklabs.easylink/deviceVault",
        StandardMethodCodec.INSTANCE, messenger.makeBackgroundTaskQueue()
    )

    init {
        channel.setMethodCallHandler { call, reply ->
            try {
                val key = requireNotNull(call.argument<String>("key"))
                require(key == IDENTITY || pins.matches(key))
                synchronized(guard) {
                    when (call.method) {
                        "read" -> reply.success(read(key))
                        "write" -> {
                            write(key, requireNotNull(call.argument<String>("value")))
                            reply.success(null)
                        }
                        else -> reply.notImplemented()
                    }
                }
            } catch (_: Exception) {
                // A locked vault, invalid tag or failed write cannot silently
                // cause a new permanent fingerprint or expose any key material.
                reply.error("unavailable", "Device storage unavailable", null)
            }
        }
    }

    fun close() = channel.setMethodCallHandler(null)

    private fun secret(create: Boolean): SecretKey {
        val store = KeyStore.getInstance(PROVIDER).apply { load(null) }
        val current = store.getKey(ALIAS, null)
        if (current != null) return current as SecretKey
        check(create && preferences.all.isEmpty())
        val policy = KeyGenParameterSpec.Builder(
            ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
        ).setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .setRandomizedEncryptionRequired(true)
            .build()
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, PROVIDER)
            .apply { init(policy) }.generateKey()
    }

    private fun read(key: String): String? {
        val encoded = preferences.getString(key, null) ?: return null
        val bytes = Base64.decode(encoded, Base64.NO_WRAP)
        require(bytes.size >= NONCE_SIZE + 16)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, secret(false), GCMParameterSpec(128, bytes, 0, NONCE_SIZE))
        cipher.updateAAD(key.toByteArray(Charsets.UTF_8))
        val plaintext = cipher.doFinal(bytes, NONCE_SIZE, bytes.size - NONCE_SIZE)
        return try {
            String(plaintext, Charsets.UTF_8)
        } finally {
            plaintext.fill(0)
        }
    }

    private fun write(key: String, value: String) {
        if (key == IDENTITY) check(!preferences.contains(key))
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, secret(key == IDENTITY))
        cipher.updateAAD(key.toByteArray(Charsets.UTF_8))
        val iv = cipher.iv
        check(iv.size == NONCE_SIZE)
        val plaintext = value.toByteArray(Charsets.UTF_8)
        val ciphertext = try {
            cipher.doFinal(plaintext)
        } finally {
            plaintext.fill(0)
        }
        val encoded = Base64.encodeToString(iv + ciphertext, Base64.NO_WRAP)
        check(preferences.edit().putString(key, encoded).commit())
    }

    companion object {
        private const val PROVIDER = "AndroidKeyStore"
        private const val ALIAS = "io.easylinklabs.easylink.files.wrap.v1"
        private const val IDENTITY = "io.easylinklabs.easylink.files.identity.v1"
        private const val NONCE_SIZE = 12
        private val pins = Regex("""io[.]easylinklabs[.]easylink[.]files[.]pins[.]v1[.][0-9A-F]{64}""")
        private val guard = Any()
    }
}
