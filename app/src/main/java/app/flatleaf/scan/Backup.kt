package app.flatleaf.scan

import java.io.ByteArrayOutputStream
import java.io.File
import java.io.InputStream
import java.io.OutputStream
import java.util.zip.CRC32
import java.util.zip.ZipEntry
import java.util.zip.ZipInputStream
import java.util.zip.ZipOutputStream

/**
 * Every scan in one ZIP file, which Flatleaf on Android and on iPhone can both read. Each scan has a folder with its photos
 * and recognised words, and then `doc.json`: a scan only counts once that has been read. Finished pages are left out, because
 * they are drawn again from the photos.
 */
object Backup {
    const val MARK = "flatleaf.json"
    private val NAME = Regex("([A-Za-z0-9-]{1,64})/(?:(doc\\.json)|([A-Za-z0-9-]{1,64})\\.(src\\.jpg|words\\.json))")
    class NotOurs : Exception()

    /** Writes the scans. `files` gives a page's photo and words; `text` gives the scan itself, for the pages whose photo is there. */
    fun write(to: OutputStream, docs: List<Doc>, files: (String, Page) -> List<Pair<File, String>>, text: (Doc) -> String, step: (Int) -> Unit = {}) {
        val z = ZipOutputStream(to.buffered(1 shl 16))
        // Kept as they are: photos do not get any smaller, and the iPhone app can read it without a ZIP library.
        fun put(name: String, size: Long, open: () -> InputStream) {
            val sum = CRC32(); val b = ByteArray(1 shl 16)
            open().use { i -> while (true) { val n = i.read(b); if (n < 0) break; sum.update(b, 0, n) } }
            z.putNextEntry(ZipEntry(name).apply { method = ZipEntry.STORED; this.size = size; compressedSize = size; crc = sum.value })
            open().use { it.copyTo(z, 1 shl 16) }; z.closeEntry()
        }
        fun put(name: String, s: String) = s.toByteArray().let { b -> put(name, b.size.toLong()) { b.inputStream() } }
        put(MARK, """{"app":"Flatleaf","format":1}""")
        docs.forEachIndexed { i, d ->
            step(i)
            val pages = d.pages.filter { p -> val l = files(d.id, p); if (l.none { it.second.endsWith(".src.jpg") }) false else { for ((f, n) in l) put("${d.id}/$n", f.length()) { f.inputStream() }; true } }
            if (pages.isNotEmpty()) put("${d.id}/doc.json", text(d.copy(pages = pages)))
        }
        z.finish(); z.flush()
    }

    /** Reads a backup. `want` says whether a scan should be brought in, `file` where a photo or its words go, and `doc` is told when a scan is complete. */
    fun read(from: InputStream, want: (String) -> Boolean, file: (String, String) -> File, doc: (String, String) -> Unit) {
        val z = ZipInputStream(from.buffered(1 shl 16)); var ours = false; val asked = HashMap<String, Boolean>()
        while (true) {
            val e = z.nextEntry ?: break
            if (e.name == MARK) { ours = true; continue }
            // The first thing in the file says what it is. Names are checked, so nothing can be written outside a scan's own folder.
            if (!ours) throw NotOurs()
            val m = NAME.matchEntire(e.name) ?: continue; val id = m.groupValues[1]
            if (!asked.getOrPut(id) { want(id) }) continue
            if (m.groupValues[2].isNotEmpty()) doc(id, ByteArrayOutputStream().also { z.copyTo(it) }.toString("UTF-8"))
            else file(id, e.name.substringAfter('/')).outputStream().use { z.copyTo(it, 1 shl 16) }
        }
        if (!ours) throw NotOurs()
    }
}
