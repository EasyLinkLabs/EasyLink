package io.easylinklabs.easylink

import android.content.Context
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.os.Build
import java.io.File

// Release builds have one signer. Compare the current certificate, not any
// historical signing key that might appear in a rotation lineage.
internal data class ApkIdentity(
    val packageName: String,
    val versionName: String?,
    val versionCode: Long,
    val signer: String?,
)

internal fun apkRejection(installed: ApkIdentity, candidate: ApkIdentity, version: String): String? {
    if (!version.matches(Regex("""\d{1,9}\.\d{1,9}\.\d{1,9}""")) ||
        candidate.packageName != installed.packageName || candidate.versionName != version ||
        candidate.versionCode <= installed.versionCode || candidate.signer.isNullOrEmpty() ||
        installed.signer.isNullOrEmpty()) return "invalid"
    if (installed.signer != candidate.signer) return "signerMismatch"
    return null
}

internal fun checkedUpdateFile(cache: File, source: File): File {
    require(source.isAbsolute && source.extension == "apk" && source == source.normalize())
    val root = cache.canonicalFile
    val resolved = source.canonicalFile
    require(resolved.startsWith(root) && resolved.isFile)
    // The app-data root may have an Android-specific alias. Reject path
    // traversal and links below the cache even when pointing back into it.
    val relative = if (source.startsWith(cache)) source.relativeTo(cache) else source.relativeTo(root)
    require(relative.path.isNotEmpty() && root.resolve(relative) == resolved)
    return resolved
}

@Suppress("DEPRECATION")
private fun PackageInfo.identity(): ApkIdentity {
    val modern = Build.VERSION.SDK_INT >= Build.VERSION_CODES.P
    val signers = if (modern) signingInfo?.apkContentsSigners else signatures
    return ApkIdentity(packageName, versionName,
        if (modern) longVersionCode else versionCode.toLong(),
        signers?.singleOrNull()?.toCharsString())
}

// Only a private cache file is eligible. The Dart caller verifies the release
// digest before invoking this method and retains launched packages for the system installer.
@Suppress("DEPRECATION")
internal fun verifyApk(context: Context, source: File, version: String): String? = try {
    val file = checkedUpdateFile(context.cacheDir, source)
    val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P)
        PackageManager.GET_SIGNING_CERTIFICATES else PackageManager.GET_SIGNATURES
    val manager = context.packageManager
    val installed = manager.getPackageInfo(context.packageName, flags)
    val candidate = requireNotNull(manager.getPackageArchiveInfo(file.path, flags))
    apkRejection(installed.identity(), candidate.identity(), version)
} catch (_: Exception) {
    "invalid"
}
