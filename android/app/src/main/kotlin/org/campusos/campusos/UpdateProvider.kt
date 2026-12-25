package org.campusos.campusos

import android.content.*
import android.database.MatrixCursor
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.provider.OpenableColumns.*
import java.io.File

// Non-exported. Only the installer receives a temporary read grant for one digest.
class UpdateProvider : ContentProvider() {
    override fun onCreate() = true
    override fun getType(uri: Uri) = "application/vnd.android.package-archive"

    private fun file(uri: Uri): File {
        val name = uri.pathSegments.single()
        require(name.matches(Regex("[a-f0-9]{64}[.]apk")))
        return File(requireNotNull(context).cacheDir, "updates/$name")
    }

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        require(mode == "r")
        return ParcelFileDescriptor.open(file(uri), ParcelFileDescriptor.MODE_READ_ONLY)
    }

    override fun query(uri: Uri, projection: Array<out String>?, selection: String?,
                       selectionArgs: Array<out String>?, sortOrder: String?): MatrixCursor {
        val f = file(uri)
        val keys = projection ?: arrayOf(DISPLAY_NAME, SIZE)
        return MatrixCursor(keys).apply {
            addRow(keys.map { when (it) { DISPLAY_NAME -> f.name; SIZE -> f.length(); else -> null } })
        }
    }

    override fun insert(uri: Uri, values: ContentValues?) = null
    override fun update(uri: Uri, values: ContentValues?, s: String?, args: Array<out String>?) = 0
    override fun delete(uri: Uri, s: String?, args: Array<out String>?) = 0
}
