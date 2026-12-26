package io.easylinklabs.easylink

import android.content.Context
import android.content.SharedPreferences
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.os.ParcelFileDescriptor
import android.system.Os
import android.system.OsConstants
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileDescriptor

private const val EDGE = 192
private const val RECEIVED = "/.easylink-received/"
private val handle = Regex("[0-9a-f]{32}")

// Only the transfer journal's opaque handle may resolve a provider URI.
// Local inputs must belong to this app's inbox, an active pick or a conversion.
internal fun thumbnailHandle(path: String, name: String): String? {
    require(path.startsWith('/') && !path.startsWith("//") && File(path).name == name)
    require(name.isNotBlank() && name != "." && name != ".." && '\\' !in name && '\u0000' !in path)
    if (!path.startsWith(RECEIVED)) return null
    val id = path.removePrefix(RECEIVED).substringBefore('/')
    require(handle.matches(id) && path == "$RECEIVED$id/$name")
    return id
}

private fun openSource(
    context: Context, prefs: SharedPreferences, shares: ShareBridge?, path: String, name: String,
): ParcelFileDescriptor {
    val id = thumbnailHandle(path, name)
    val source = if (id != null) {
        require(prefs.getString("name:$id", null) == name)
        prefs.getString("saved:$id", null)?.let {
            val uri = Uri.parse(it)
            require(uri.scheme == "content")
            return requireNotNull(context.contentResolver.openFileDescriptor(uri, "r"))
        }
        receivedFile(context, name)
    } else {
        val file = File(path)
        val parent = file.parentFile
        shares?.thumbnailSource(path) ?: if (parent?.parentFile == context.cacheDir &&
            parent.name.startsWith("EasyLinkMotion-")) {
            checkedInboxFile(parent, file)
        } else checkedInboxFile(inboxDirectory(context), file)
    }
    return ParcelFileDescriptor.open(source, ParcelFileDescriptor.MODE_READ_ONLY)
}

internal fun fileThumbnail(
    context: Context, prefs: SharedPreferences, shares: ShareBridge?, args: Map<*, *>?,
): ByteArray? {
    val path = args?.get("path") as? String ?: return null
    val name = args["name"] as? String ?: return null
    val video = args["video"] as? Boolean ?: return null
    val expected = (args["size"] as? Number)?.toLong()
    val bitmap = openSource(context, prefs, shares, path, name).use { source ->
        val fd = source.fileDescriptor
        val stat = Os.fstat(fd)
        require(OsConstants.S_ISREG(stat.st_mode) && stat.st_size > 0)
        require(expected == null || expected == stat.st_size)
        if (path.startsWith("/proc/self/fd/")) {
            // A pick may have been released and its descriptor number reused.
            val number = path.removePrefix("/proc/self/fd/").substringBefore('/')
            require(path == "/proc/self/fd/$number/${stat.st_dev}/${stat.st_ino}/${stat.st_size}/$name")
        }
        if (video) firstFrame(fd) else stillImage(fd)
    } ?: return null
    return try {
        val out = ByteArrayOutputStream()
        val format = if (bitmap.hasAlpha()) Bitmap.CompressFormat.PNG else Bitmap.CompressFormat.JPEG
        if (bitmap.compress(format, 88, out)) out.toByteArray() else null
    } finally {
        bitmap.recycle()
    }
}

private fun firstFrame(fd: FileDescriptor): Bitmap? {
    val reader = MediaMetadataRetriever()
    try {
        reader.setDataSource(fd)
        val width = reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)
            ?.toIntOrNull() ?: return null
        val height = reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)
            ?.toIntOrNull() ?: return null
        if (width <= 0 || height <= 0) return null
        val rotation = reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)
            ?.toIntOrNull() ?: 0
        val frame = if (Build.VERSION.SDK_INT >= 27) {
            reader.getScaledFrameAtTime(0L, MediaMetadataRetriever.OPTION_CLOSEST, EDGE, EDGE)
        } else {
            // Older decoders only expose full-size frames.
            if (width.toLong() * height > 4096L * 2160) return null
            reader.getFrameAtTime(0L, MediaMetadataRetriever.OPTION_CLOSEST)
        } ?: return null
        // Most devices already rotate the decoded frame. Correct only a
        // portrait/landscape mismatch on codecs returning the coded orientation.
        val unrotated = (rotation == 90 || rotation == 270) && width != height &&
            frame.width != frame.height && (width > height) == (frame.width > frame.height)
        return resized(frame, Matrix().apply { if (unrotated) setRotate(rotation.toFloat()) })
    } finally {
        reader.release()
    }
}

private fun stillImage(fd: FileDescriptor): Bitmap? {
    val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeFileDescriptor(fd, null, options)
    if (options.outWidth <= 0 || options.outHeight <= 0) return null
    options.inJustDecodeBounds = false
    options.inSampleSize = Integer.highestOneBit(maxOf(options.outWidth, options.outHeight) / EDGE)
        .coerceAtLeast(1)
    val orientation = runCatching {
        ExifInterface(fd).getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)
    }.getOrNull()
    Os.lseek(fd, 0, OsConstants.SEEK_SET)
    val image = BitmapFactory.decodeFileDescriptor(fd, null, options) ?: return null
    return resized(image, Matrix().apply {
        when (orientation) {
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> setScale(-1f, 1f)
            ExifInterface.ORIENTATION_ROTATE_180 -> setRotate(180f)
            ExifInterface.ORIENTATION_FLIP_VERTICAL -> setScale(1f, -1f)
            ExifInterface.ORIENTATION_TRANSPOSE -> { setRotate(90f); postScale(-1f, 1f) }
            ExifInterface.ORIENTATION_ROTATE_90 -> setRotate(90f)
            ExifInterface.ORIENTATION_TRANSVERSE -> { setRotate(270f); postScale(-1f, 1f) }
            ExifInterface.ORIENTATION_ROTATE_270 -> setRotate(270f)
        }
    })
}

private fun resized(source: Bitmap, transform: Matrix): Bitmap {
    val scale = (EDGE.toFloat() / maxOf(source.width, source.height)).coerceAtMost(1f)
    transform.postScale(scale, scale)
    if (transform.isIdentity) return source
    val output = Bitmap.createBitmap(source, 0, 0, source.width, source.height, transform, true)
    if (output !== source) source.recycle()
    return output
}
