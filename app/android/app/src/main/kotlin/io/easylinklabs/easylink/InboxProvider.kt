package io.easylinklabs.easylink

import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.provider.OpenableColumns
import io.flutter.util.PathUtils
import java.io.File
import java.io.FileNotFoundException
import java.net.URLConnection

// Dart and external viewers must both pass the same sandbox check. No directory
// listing, symlink following, incomplete transfers or access to share imports.
private fun inboxDirectory(context: Context) =
    File(File(PathUtils.getDataDirectory(context)).canonicalFile, "EasyLink")

internal fun receivedFile(context: Context, path: String): File =
    checkedInboxFile(inboxDirectory(context), File(path))

internal fun checkedInboxFile(inbox: File, file: File): File {
    if (file.parentFile != inbox || file.name.startsWith(".easylink-part-") ||
        file.canonicalFile != file || !file.isFile) throw FileNotFoundException()
    return file
}

internal fun receivedMime(file: File): String =
    URLConnection.guessContentTypeFromName(file.name) ?: "application/octet-stream"

// An ACTION_VIEW grants one URI for the lifetime of the viewer's task.
// The URI contains a basename only and never exposes a private absolute path.
class InboxProvider : ContentProvider() {
    override fun onCreate() = true

    private fun fileName(uri: Uri): String {
        val app = requireNotNull(context)
        val name = uri.pathSegments.singleOrNull() ?: throw FileNotFoundException()
        if (uri.authority != "${app.packageName}.inbox" || '/' in name || '\\' in name) {
            throw FileNotFoundException()
        }
        return name
    }

    private fun source(uri: Uri): File {
        val inbox = inboxDirectory(requireNotNull(context))
        return checkedInboxFile(inbox, File(inbox, fileName(uri)))
    }

    // Type queries may arrive before a grant. Never reveal file existence.
    override fun getType(uri: Uri): String = receivedMime(File(fileName(uri)))

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        if (mode != "r") throw FileNotFoundException()
        return ParcelFileDescriptor.open(source(uri), ParcelFileDescriptor.MODE_READ_ONLY)
    }

    override fun query(uri: Uri, projection: Array<out String>?, selection: String?,
        selectionArgs: Array<out String>?, sortOrder: String?): Cursor {
        val file = source(uri)
        val values = mapOf(OpenableColumns.DISPLAY_NAME to file.name, OpenableColumns.SIZE to file.length())
        val keys = projection?.filter { it in values } ?: values.keys.toList()
        return MatrixCursor(keys.toTypedArray(), 1).apply {
            addRow(keys.map { values[it] })
        }
    }

    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int =
        throw UnsupportedOperationException()
    override fun update(uri: Uri, values: ContentValues?, selection: String?,
        selectionArgs: Array<out String>?): Int = throw UnsupportedOperationException()
    override fun insert(uri: Uri, values: ContentValues?): Uri = throw UnsupportedOperationException()
}
