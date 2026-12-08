package app.folddisplay

import android.content.ContentProvider
import android.content.ContentValues
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.provider.OpenableColumns

/** Serves the Mac app zip stored in the APK assets, so the share sheet can send it. Read only. */
class MacAppProvider : ContentProvider() {
    private val name = "FoldDisplay-mac.zip"
    override fun onCreate() = true
    override fun openFile(uri: Uri, mode: String): android.os.ParcelFileDescriptor? = try {
        val f = java.io.File(context!!.cacheDir, name)
        if (!f.exists() || f.length() == 0L) context!!.assets.open(name).use { i -> f.outputStream().use { o -> i.copyTo(o) } }
        android.os.ParcelFileDescriptor.open(f, android.os.ParcelFileDescriptor.MODE_READ_ONLY)
    } catch (_: Exception) { null }
    override fun getType(uri: Uri) = "application/zip"
    override fun query(uri: Uri, p: Array<out String>?, s: String?, a: Array<out String>?, o: String?): Cursor {
        val size = try { context!!.assets.openFd(name).length } catch (_: Exception) { 0L }
        return MatrixCursor(arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE)).apply { addRow(arrayOf(name, size)) }
    }
    override fun insert(uri: Uri, v: ContentValues?): Uri? = null
    override fun delete(uri: Uri, s: String?, a: Array<out String>?) = 0
    override fun update(uri: Uri, v: ContentValues?, s: String?, a: Array<out String>?) = 0
}
