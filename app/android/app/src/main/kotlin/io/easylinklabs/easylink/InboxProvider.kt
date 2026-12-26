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
internal fun inboxDirectory(context: Context) =
    File(PathUtils.getDataDirectory(context), "EasyLink")

internal fun receivedFile(context: Context, name: String): File {
    if (name.isBlank() || File(name).name != name || '\\' in name)
        throw FileNotFoundException()
    val inbox = inboxDirectory(context)
    return checkedInboxFile(inbox, File(inbox, name))
}

internal fun checkedInboxFile(inbox: File, file: File): File {
    // Android can expose the same app data parent as /data/user/0 or /data/data.
    // Trust those spellings only when derived from our own application context.
    // Never follow links inside EasyLink, including a substituted inbox itself.
    val root = inbox.parentFile ?: throw FileNotFoundException()
    val canonicalInbox = File(root.canonicalFile, inbox.name)
    if ((file.parentFile != inbox && file.parentFile != canonicalInbox) ||
        file.name.startsWith(".easylink-part-") ||
        canonicalInbox.canonicalFile != canonicalInbox) throw FileNotFoundException()
    val source = File(canonicalInbox, file.name)
    if (source.canonicalFile != source || !source.isFile) throw FileNotFoundException()
    return source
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
