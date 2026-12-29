package app.flatleaf.scan

import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.net.Uri
import android.os.Bundle
import android.os.CancellationSignal
import android.os.ParcelFileDescriptor
import android.print.PageRange
import android.print.PrintAttributes
import android.print.PrintDocumentAdapter
import android.print.PrintDocumentInfo
import android.print.PrintManager
import android.provider.MediaStore
import androidx.core.content.FileProvider
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.ByteArrayOutputStream
import java.io.File
import kotlin.math.max
import kotlin.math.min

enum class Format(val label: String, val note: String, val ext: String, val mime: String) {
    PDF("PDF", "One file with every page. The words in it can be searched and copied.", "pdf", "application/pdf"),
    IMAGES("Images", "A separate picture (JPG) of each page.", "jpg", "image/jpeg"),
    LONG("Long image", "One tall picture, handy for chats.", "jpg", "image/jpeg"),
    TEXT("Text", "Just the words, without the pages.", "txt", "text/plain"),
}

object Export {
    /** Makes the files to share or save, in the app's cache. */
    suspend fun make(ctx: Context, d: Doc, pages: List<Page>, f: Format, paper: Paper, small: Boolean, password: String? = null): List<File> = withContext(Dispatchers.IO) {
        // Each export gets its own folder: the app that received the last one may still be reading it.
        val out = File(ctx.cacheDir, "out/${System.currentTimeMillis()}").apply { check(mkdirs()) { "no space" } }
        fun file(p: Page) = Store.outFile(d.id, p)
        fun jpeg(p: Page): ByteArray {
            if (!small) return file(p).readBytes()
            return ByteArrayOutputStream().also { Store.decode(file(p), 1600)!!.compress(Bitmap.CompressFormat.JPEG, 62, it) }.toByteArray()
        }
        val base = fileName(d.title)
        when (f) {
            Format.PDF -> listOf(File(out, "$base.pdf").also { t -> t.outputStream().use { o ->
                val pdf = Pdf(o, password?.let { Locked(it) })
                for (p in pages) {
                    val j = jpeg(p); val b = BitmapFactory.Options().apply { inJustDecodeBounds = true }; BitmapFactory.decodeByteArray(j, 0, j.size, b)
                    pdf.page(j, b.outWidth, b.outHeight, paper, Store.words(d.id, p))
                }
                pdf.finish(d.title)
            } })
            Format.IMAGES -> pages.mapIndexed { i, p -> File(out, if (pages.size == 1) "$base.jpg" else "$base ${i + 1}.jpg").also { it.writeBytes(jpeg(p)) } }
            Format.TEXT -> listOf(File(out, "$base.txt").also { it.writeText(text(pages)) })
            Format.LONG -> {
                val tall = pages.sumOf { it.h.toDouble() / it.w }
                val w = min(if (small) 900.0 else 1240.0, 20000 / tall).toInt().coerceAtLeast(200)
                val b = Bitmap.createBitmap(w, max(1, (tall * w).toInt()), Bitmap.Config.RGB_565); b.eraseColor(Color.WHITE)
                val c = Canvas(b); var y = 0f
                for (p in pages) { val h = p.h.toFloat() / p.w * w; c.drawBitmap(Store.decode(file(p), max(w, h.toInt()))!!, null, RectF(0f, y, w.toFloat(), y + h), Paint(Paint.FILTER_BITMAP_FLAG)); y += h }
                listOf(File(out, "$base.jpg").also { t -> t.outputStream().use { b.compress(Bitmap.CompressFormat.JPEG, if (small) 65 else 86, it) } })
            }
        }
    }

    fun text(pages: List<Page>) = pages.mapNotNull { it.text?.ifBlank { null } }.joinToString("\n\n")

    fun share(ctx: Context, files: List<File>, f: Format) {
        val uris = ArrayList(files.map { FileProvider.getUriForFile(ctx, ctx.packageName + ".files", it) })
        val i = if (uris.size == 1) Intent(Intent.ACTION_SEND).putExtra(Intent.EXTRA_STREAM, uris[0]) else Intent(Intent.ACTION_SEND_MULTIPLE).putParcelableArrayListExtra(Intent.EXTRA_STREAM, uris)
        i.type = f.mime; i.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        i.clipData = android.content.ClipData.newRawUri("", uris[0]).apply { uris.drop(1).forEach { addItem(android.content.ClipData.Item(it)) } }
        ctx.startActivity(Intent.createChooser(i, null))
    }

    /** Hands a PDF to Android's print window. */
    fun print(ctx: Context, pdf: File, pages: Int) = (ctx.getSystemService(Context.PRINT_SERVICE) as PrintManager).print(pdf.nameWithoutExtension, object : PrintDocumentAdapter() {
        override fun onLayout(old: PrintAttributes?, new: PrintAttributes, stop: CancellationSignal, done: LayoutResultCallback, extras: Bundle?) {
            if (stop.isCanceled) done.onLayoutCancelled()
            else done.onLayoutFinished(PrintDocumentInfo.Builder(pdf.name).setContentType(PrintDocumentInfo.CONTENT_TYPE_DOCUMENT).setPageCount(pages).build(), old != new)
        }
        override fun onWrite(ranges: Array<PageRange>, to: ParcelFileDescriptor, stop: CancellationSignal, done: WriteResultCallback) {
            Store.scope.launch(Dispatchers.IO) {
                runCatching { java.io.FileOutputStream(to.fileDescriptor).use { o -> pdf.inputStream().use { it.copyTo(o) } } }
                    .onSuccess { done.onWriteFinished(arrayOf(PageRange.ALL_PAGES)) }.onFailure { done.onWriteFailed(null) }
            }
        }
    }, null)

    suspend fun write(ctx: Context, file: File, to: Uri) = withContext(Dispatchers.IO) { ctx.contentResolver.openOutputStream(to, "wt")!!.use { o -> file.inputStream().use { it.copyTo(o) } } }

    /** Android 10 and later: puts pictures in the gallery without needing a permission. */
    @androidx.annotation.RequiresApi(29)
    suspend fun gallery(ctx: Context, files: List<File>) = withContext(Dispatchers.IO) {
        for (f in files) {
            val v = ContentValues().apply { put(MediaStore.Images.Media.DISPLAY_NAME, f.name); put(MediaStore.Images.Media.MIME_TYPE, "image/jpeg"); put(MediaStore.Images.Media.RELATIVE_PATH, "Pictures/Flatleaf") }
            write(ctx, f, ctx.contentResolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, v)!!)
        }
    }
}
