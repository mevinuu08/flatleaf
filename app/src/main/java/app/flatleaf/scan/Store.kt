package app.flatleaf.scan

import androidx.compose.runtime.mutableIntStateOf
import android.app.Application
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.pdf.PdfRenderer
import android.graphics.ColorSpace
import android.graphics.ImageDecoder
import android.media.ExifInterface
import android.os.Build
import android.net.Uri
import android.util.AtomicFile
import android.util.Log
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.UUID
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlin.math.max
import kotlin.math.min

/** One page: the untouched photo plus a list of edits. The finished picture is always redrawn from the photo. */
data class Page(
    val id: String,
    val quad: Quad = Quad.FULL,
    val filter: Filter = Filter.CLEAN,
    val bright: Float = 0f,
    val contrast: Float = 0f,
    val turn: Int = 0,
    val erase: List<Stroke> = emptyList(),
    val ink: List<Stroke> = emptyList(),
    val w: Int = 3,
    val h: Int = 4,
    val rev: Int = 0,
    val ready: Boolean = false,
    val failed: Boolean = false,
    /** Recognised text; null until it has been read. */
    val text: String? = null,
    /** Reading failed this time; it is tried again when the app next starts. */
    val unread: Boolean = false,
) {
    fun edits() = copy(w = 0, h = 0, rev = 0, ready = false, failed = false, text = null, unread = false)
}

data class Doc(val id: String, val title: String, val autoTitle: Boolean, val created: Long, val modified: Long, val pages: List<Page>)

class App : Application() {
    override fun onCreate() { super.onCreate(); Store.start(this) }
}

/** All documents. State is changed on the main thread only; pictures are made one at a time in the background. */
object Store {
    const val SRC_SIDE = 3200
    val docs = mutableStateListOf<Doc>()
    var signatures by mutableStateOf<List<List<Stroke>>>(emptyList()); private set
    var filter by mutableStateOf(Filter.CLEAN); private set
    var nameFromHeading by mutableStateOf(true); private set
    var lock by mutableStateOf(false); private set
    var auto by mutableStateOf(false); private set
    var importing by mutableIntStateOf(0); private set
    /** False until the saved scans have been read from disk. */
    var loaded by mutableStateOf(false); private set
    var message by mutableStateOf<String?>(null)
    /** How pages were last sent or saved, offered first the next time. */
    var format by mutableStateOf(Format.PDF); private set
    /** The hint about holding and dragging pages is shown until it has been done once. */
    var knowsDrag by mutableStateOf(false); private set

    /** Something just deleted, which can still be brought back. Its files are kept until `end` runs. */
    class Undo(val text: String, val restore: () -> Unit, val end: () -> Unit)
    var undo by mutableStateOf<Undo?>(null); private set
    private val hidden = mutableSetOf<String>()
    /** Pages still arriving for a scan that was just deleted, kept in case it is brought back. */
    private val late = mutableMapOf<String, List<Page>>()

    private lateinit var app: Application
    private lateinit var root: File
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val work = Mutex()
    private val disk = Mutex()
    private val prefs by lazy { app.getSharedPreferences("settings", Context.MODE_PRIVATE) }
    private val reader by lazy { TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS) }

    fun start(a: Application) {
        app = a; root = File(a.filesDir, "docs").apply { mkdirs() }
        filter = runCatching { Filter.valueOf(prefs.getString("filter", "")!!) }.getOrDefault(Filter.CLEAN)
        nameFromHeading = prefs.getBoolean("heading", true); lock = prefs.getBoolean("lock", false); auto = prefs.getBoolean("auto", false); knowsDrag = prefs.getBoolean("drag", false)
        format = runCatching { Format.valueOf(prefs.getString("format", "")!!) }.getOrDefault(Format.PDF)
        signatures = runCatching { JSONArray(prefs.getString("signatures", "[]")).let { a -> (0 until a.length()).map { strokes(a.getJSONArray(it)) } } }.getOrDefault(emptyList())
        scope.launch {
            val saved = withContext(Dispatchers.IO) {
                // Exports stay for a day in case another app is still sending them.
                File(a.cacheDir, "out").listFiles().orEmpty().filter { System.currentTimeMillis() - it.lastModified() > 86_400_000 }.forEach { it.deleteRecursively() }
                a.cacheDir.listFiles().orEmpty().filter { it.isFile && (it.name.startsWith("import") || it.name.startsWith("shot")) }.forEach { it.delete() }
                root.listFiles().orEmpty().mapNotNull { d ->
                    // Photos whose scan was never saved, or was deleted. An unreadable scan is left alone.
                    if (File(d, GONE).exists() || d.list().orEmpty().none { it.startsWith("doc.json") }) { d.deleteRecursively(); return@mapNotNull null }
                    runCatching { readDoc(JSONObject(AtomicFile(File(d, "doc.json")).readFully().decodeToString())) }
                        .onFailure { Log.w("Flatleaf", "cannot read ${d.name}", it) }.getOrNull()
                        // Files of deleted pages, if the app was closed before they were removed.
                        ?.also { doc -> val keep = doc.pages.map { it.id }.toSet(); d.listFiles().orEmpty().filter { !it.name.startsWith("doc.json") && it.name.substringBefore('.') !in keep }.forEach { it.delete() } }
                }.sortedByDescending { it.modified }
            }
            docs.addAll(saved); loaded = true
            saved.forEach { d -> d.pages.forEach { p -> if (!p.ready || p.text == null) make(d.id, p.id) } }
        }
    }

    fun doc(id: String) = docs.find { it.id == id }
    fun page(doc: String, id: String) = doc(doc)?.pages?.find { it.id == id }
    private fun dir(doc: String) = File(root, doc)
    fun srcFile(doc: String, p: String) = File(dir(doc), "$p.src.jpg")
    fun outFile(doc: String, p: Page) = File(dir(doc), "${p.id}.${p.rev}.jpg")
    fun thumbFile(doc: String, p: Page) = File(dir(doc), "${p.id}.${p.rev}.t.jpg")
    private fun wordFile(doc: String, p: String) = File(dir(doc), "$p.words.json")
    private fun newId() = UUID.randomUUID().toString().take(13)

    // Settings
    fun chooseFilter(f: Filter) { filter = f; prefs.edit().putString("filter", f.name).apply() }
    fun chooseHeading(v: Boolean) { nameFromHeading = v; prefs.edit().putBoolean("heading", v).apply() }
    fun chooseLock(v: Boolean) { lock = v; prefs.edit().putBoolean("lock", v).apply() }
    fun chooseAuto(v: Boolean) { auto = v; prefs.edit().putBoolean("auto", v).apply() }
    fun chooseFormat(f: Format) { format = f; prefs.edit().putString("format", f.name).apply() }
    fun learnedDrag() { if (!knowsDrag) { knowsDrag = true; prefs.edit().putBoolean("drag", true).apply() } }
    fun keepSignatures(s: List<List<Stroke>>) { signatures = s; prefs.edit().putString("signatures", JSONArray(s.map { json(it) }).toString()).apply() }

    // Changes to documents
    private fun put(d: Doc) {
        val i = docs.indexOfFirst { it.id == d.id }
        if (i >= 0) docs[i] = d else docs.add(0, d)
        scope.launch(Dispatchers.IO) { disk.withLock {
            // Always write the newest state, whatever order the writes run in.
            val now = withContext(Dispatchers.Main) { doc(d.id) } ?: return@withLock
            runCatching {
                dir(d.id).mkdirs()
                val f = AtomicFile(File(dir(d.id), "doc.json")); val o = f.startWrite()
                try { o.write(json(now).toString().toByteArray()); f.finishWrite(o) } catch (e: Exception) { f.failWrite(o); throw e }
            }.onFailure { Log.e("Flatleaf", "save failed", it); withContext(Dispatchers.Main) { message = "Could not save. Is the phone's storage full?" } }
        } }
    }

    fun newDoc(title: String? = null): String {
        val now = System.currentTimeMillis()
        val t = title ?: ("Scan " + SimpleDateFormat("d MMM yyyy, HH:mm", Locale.getDefault()).format(Date(now)))
        return newId().also { put(Doc(it, t, title == null, now, now, emptyList())) }
    }

    fun rename(id: String, t: String) { doc(id)?.let { if (t.isNotBlank()) put(it.copy(title = t.trim().take(120), autoTitle = false, modified = System.currentTimeMillis())) } }

    private const val GONE = "gone"

    /** Shows "Undo" for a while. Only the latest deletion can be undone. */
    private fun offer(u: Undo) {
        settle(); undo = u
        val wait = if (Build.VERSION.SDK_INT >= 29) app.getSystemService(android.view.accessibility.AccessibilityManager::class.java).getRecommendedTimeoutMillis(7000, android.view.accessibility.AccessibilityManager.FLAG_CONTENT_CONTROLS or android.view.accessibility.AccessibilityManager.FLAG_CONTENT_TEXT) else 7000
        scope.launch { kotlinx.coroutines.delay(wait.toLong()); if (undo === u) settle() }
    }
    /** Makes the last deletion final. */
    fun settle() { val u = undo; undo = null; u?.end?.invoke() }
    fun takeBack() { val u = undo; undo = null; u?.restore?.invoke() }

    fun delete(ids: Collection<String>) {
        settle()
        val old = docs.filter { it.id in ids }; if (old.isEmpty()) return
        val keys = old.map { it.id }
        hidden += keys; docs.removeAll { it.id in keys }
        // Marked on disk, so that a deleted scan stays deleted if the app is closed before "Undo" runs out.
        fun mark() = scope.launch(Dispatchers.IO) { disk.withLock { for (k in keys) { val back = withContext(Dispatchers.Main) { doc(k) != null }; val f = File(dir(k), GONE); runCatching { if (back) f.delete() else f.createNewFile() } } } }
        mark()
        offer(Undo(if (old.size == 1) "Scan deleted" else "${old.size} scans deleted", {
            hidden -= keys.toSet()
            val back = old.map { it.copy(pages = it.pages + late.remove(it.id).orEmpty()) }
            back.forEach { put(it) }; mark()
            back.forEach { d -> d.pages.filter { !it.ready || it.text == null }.forEach { make(d.id, it.id) } }
            // Deleted before its first page came in, and none of the files could be opened.
            if (importing == 0) drop(back.filter { it.pages.isEmpty() }.map { it.id })
        }) { hidden -= keys.toSet(); late -= keys.toSet(); drop(keys) })
    }

    /** Removes documents for good. */
    private fun drop(ids: Collection<String>) {
        docs.removeAll { it.id in ids }
        scope.launch(Dispatchers.IO) { disk.withLock { ids.forEach { dir(it).deleteRecursively() } } }
    }

    /** Puts the pages of the later documents after those of the first. */
    fun merge(ids: List<String>) = scope.launch {
        if (importing > 0) { message = "Wait until the import has finished."; return@launch }
        settle()
        val all = ids.mapNotNull { doc(it) }
        val first = all.firstOrNull() ?: return@launch
        val ok = work.withLock { withContext(Dispatchers.IO) { disk.withLock { runCatching {
            for (d in all.drop(1)) for (f in dir(d.id).listFiles().orEmpty()) if (!f.name.startsWith("doc.json")) f.copyTo(File(dir(first.id), f.name), true)
        }.isSuccess } } }
        if (!ok) { message = "Could not merge. Nothing was changed."; return@launch }
        val now = doc(first.id) ?: return@launch
        val rest = all.drop(1).mapNotNull { doc(it.id) }
        put(now.copy(pages = now.pages + rest.flatMap { it.pages }, modified = System.currentTimeMillis()))
        rest.flatMap { it.pages }.filter { !it.ready || it.text == null }.forEach { make(first.id, it.id) }
        drop(rest.map { it.id }); message = "Combined into “${first.title}”."
    }

    fun deletePages(doc: String, ids: Collection<String>) {
        settle()
        val d = doc(doc) ?: return
        val old = d.pages.withIndex().filter { it.value.id in ids }; if (old.isEmpty()) return
        if (old.size == d.pages.size) { delete(listOf(doc)); return }
        val keys = old.map { it.value.id }.toSet()
        hidden += keys
        put(d.copy(pages = d.pages.filter { it.id !in keys }, modified = System.currentTimeMillis()))
        offer(Undo(if (old.size == 1) "Page deleted" else "${old.size} pages deleted", {
            hidden -= keys
            doc(doc)?.let { now ->
                val l = now.pages.toMutableList(); old.forEach { (i, p) -> l.add(min(i, l.size), p) }; put(now.copy(pages = l))
                old.forEach { (_, p) -> if (!p.ready || p.text == null) make(doc, p.id) }
            }
        }) {
            hidden -= keys
            scope.launch(Dispatchers.IO) { disk.withLock { dir(doc).listFiles().orEmpty().filter { it.name.substringBefore('.') in keys }.forEach { it.delete() } } }
        })
    }

    /** Puts pages in the given order. Pages that arrived meanwhile stay at the end. */
    fun reorder(doc: String, ids: List<String>) {
        val d = doc(doc) ?: return
        val l = ids.mapNotNull { id -> d.pages.find { it.id == id } }
        val all = l + d.pages.filter { it.id !in ids }
        if (all.map { it.id } != d.pages.map { it.id }) put(d.copy(pages = all, modified = System.currentTimeMillis()))
    }

    fun move(doc: String, id: String, by: Int) {
        val l = doc(doc)?.pages?.map { it.id }?.toMutableList() ?: return
        val i = l.indexOf(id); if (i < 0 || i + by !in l.indices) return
        l.add(i + by, l.removeAt(i)); reorder(doc, l)
    }

    private fun set(doc: String, id: String, touch: Boolean = true, f: (Page) -> Page) {
        val d = doc(doc) ?: return
        put(d.copy(pages = d.pages.map { if (it.id == id) f(it) else it }, modified = if (touch) System.currentTimeMillis() else d.modified))
    }

    /** Changes how a page looks and redraws it. `reread` is for edits that change what the page says or where. */
    fun edit(doc: String, id: String, reread: Boolean, f: (Page) -> Page) {
        set(doc, id) { f(it).copy(ready = false, failed = false, unread = false, text = if (reread) null else it.text) }
        make(doc, id)
    }

    fun turn(doc: String, id: String) = edit(doc, id, true) { p -> p.copy(turn = (p.turn + 1) % 4, erase = p.erase.map { it.turned() }, ink = p.ink.map { it.turned() }) }

    // Adding pages
    /** Adds a page from an upright picture. When `find` is set, looks for the page in it. */
    private suspend fun add(doc: String, bmp: Bitmap, find: Boolean, look: Filter) {
        val p = Page(newId(), filter = look)
        val q = withContext(Dispatchers.Default) {
            dir(doc).mkdirs(); save(bmp, srcFile(doc, p.id), 92)
            if (find) EdgeFinder.find(img(Bitmap.createScaledBitmap(bmp, max(1, (bmp.width * small(bmp)).toInt()), max(1, (bmp.height * small(bmp)).toInt()), true)))?.trimmed() else null
        }
        val d = doc(doc)
        if (d == null) {
            if (doc in hidden) late[doc] = late[doc].orEmpty() + p.copy(quad = q ?: Quad.FULL)
            else withContext(Dispatchers.IO) { dir(doc).deleteRecursively() }
            return
        }
        put(d.copy(pages = d.pages + p.copy(quad = q ?: Quad.FULL), modified = System.currentTimeMillis()))
        make(doc, p.id)
    }
    private fun small(b: Bitmap) = min(1f, 840f / max(b.width, b.height))

    suspend fun addPhoto(doc: String, f: File) {
        val b = withContext(Dispatchers.IO) { runCatching { upright(f) }.getOrNull().also { f.delete() } }
        if (b == null) { message = "That photo could not be read."; return }
        runCatching { add(doc, b, true, filter) }.onFailure { Log.e("Flatleaf", "add", it); message = "The photo could not be saved. Is the phone's storage full?" }
    }

    /** Imports pictures and PDFs into one document. Returns its id at once; pages arrive as they are read. */
    fun import(uris: List<Uri>, into: String? = null): String {
        val name = uris.singleOrNull()?.let { u -> runCatching { app.contentResolver.query(u, arrayOf(android.provider.OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c -> if (c.moveToFirst()) c.getString(0) else null } }.getOrNull() }
        val pdfName = name?.takeIf { it.endsWith(".pdf", true) }?.dropLast(4)?.trim()?.take(120)?.ifBlank { null }
        val id = into ?: newDoc(pdfName)
        importing++
        scope.launch {
            var bad = 0
            for (u in uris) try {
                val tmp = File.createTempFile("import", null, app.cacheDir)
                try {
                    withContext(Dispatchers.IO) { app.contentResolver.openInputStream(u)!!.use { i -> tmp.outputStream().use { i.copyTo(it) } } }
                    val pdf = withContext(Dispatchers.IO) { tmp.inputStream().use { s -> val b = ByteArray(5); s.read(b); b.decodeToString() == "%PDF-" } }
                    if (pdf) importPdf(id, tmp) else add(id, withContext(Dispatchers.IO) { upright(tmp) }, true, filter)
                } finally { tmp.delete() }
            } catch (e: Throwable) { Log.w("Flatleaf", "import", e); bad++ }
            importing--
            if (bad > 0) message = if (bad == 1) "One file could not be opened. A PDF with a password has to be unlocked first." else "$bad files could not be opened."
            if (doc(id)?.pages?.isEmpty() == true) drop(listOf(id))
        }
        return id
    }

    private suspend fun importPdf(doc: String, f: File) {
        android.os.ParcelFileDescriptor.open(f, android.os.ParcelFileDescriptor.MODE_READ_ONLY).use { fd -> PdfRenderer(fd).use { r ->
            for (i in 0 until r.pageCount) {
                val b = withContext(Dispatchers.IO) { r.openPage(i).use { p ->
                    val k = 2200f / max(p.width, p.height)
                    Bitmap.createBitmap(max(1, (p.width * k).toInt()), max(1, (p.height * k).toInt()), Bitmap.Config.ARGB_8888).also { it.eraseColor(Color.WHITE); p.render(it, null, null, PdfRenderer.Page.RENDER_MODE_FOR_PRINT) }
                } }
                add(doc, b, false, Filter.ORIGINAL)
            }
        } }
    }

    /** Lays two pages on one A4 sheet. Cards come out at their real size. */
    fun sheet(doc: String, ids: List<String>) = scope.launch {
        val d = doc(doc) ?: return@launch
        val ps = d.pages.filter { it.id in ids && it.ready }.take(2)
        if (ps.size < 2) { message = "Wait until both pages are ready."; return@launch }
        val b = runCatching { withContext(Dispatchers.Default) {
            val s = Bitmap.createBitmap(1654, 2339, Bitmap.Config.ARGB_8888); s.eraseColor(Color.WHITE)
            val c = Canvas(s); val mm = 1654 / 210f
            ps.forEachIndexed { i, p ->
                val pic = BitmapFactory.decodeFile(outFile(doc, p).path)
                val r = pic.width.toFloat() / pic.height
                val card = max(r, 1 / r) in 1.5f..1.68f
                val k = if (card) (if (r > 1) 85.6f * mm / pic.width else 85.6f * mm / pic.height) else min(170 * mm / pic.width, 125 * mm / pic.height)
                val cx = 827f; val cy = 2339 * (if (i == 0) 0.27f else 0.73f)
                c.drawBitmap(pic, null, RectF(cx - pic.width * k / 2, cy - pic.height * k / 2, cx + pic.width * k / 2, cy + pic.height * k / 2), Paint(Paint.FILTER_BITMAP_FLAG))
            }
            s
        } }
        b.mapCatching { add(doc, it, false, Filter.ORIGINAL) }.onSuccess { message = "Added as the last page." }
            .onFailure { Log.e("Flatleaf", "sheet", it); message = "The sheet could not be made." }
    }

    // Making pictures and reading text
    private fun make(doc: String, id: String) = scope.launch {
        work.withLock {
            val p = page(doc, id) ?: return@launch
            if (!p.ready && !p.failed) {
                val r = runCatching { withContext(Dispatchers.Default) { render(doc, p) } }
                    .onFailure { Log.e("Flatleaf", "render", it) }.getOrNull()
                val now = page(doc, id)
                if (now == null) {
                    // Deleted while it was being drawn: do not leave its picture behind.
                    if (doc(doc) != null && id !in hidden) withContext(Dispatchers.IO) { dir(doc).listFiles().orEmpty().filter { it.name.startsWith("$id.") }.forEach { it.delete() } }
                    return@launch
                }
                if (r == null) { set(doc, id, false) { it.copy(failed = true) }; message = "A page could not be processed. Its photo is still saved." }
                else if (now.edits() == p.edits()) {
                    set(doc, id, false) { r.copy(text = it.text) }
                    withContext(Dispatchers.IO) { dir(doc).listFiles().orEmpty().filter { it.name.startsWith("$id.") && it.name != "$id.src.jpg" && it.name != "$id.words.json" && !it.name.startsWith("$id.${r.rev}.") }.forEach { it.delete() } }
                }
            }
        }
        work.withLock { read(doc, id) }
    }

    private fun render(doc: String, p: Page): Page {
        var i = base(BitmapFactory.decodeFile(srcFile(doc, p.id).path) ?: error("no photo"), p, 3000)
        i = Filters.apply(i, p.filter, p.bright, p.contrast)
        val b = bitmap(i)
        Canvas(b).ink(p.ink, b.width, b.height)
        val n = p.copy(w = b.width, h = b.height, rev = p.rev + 1, ready = true)
        save(b, outFile(doc, n), 88)
        val k = min(1f, 520f / max(b.width, b.height))
        save(Bitmap.createScaledBitmap(b, max(1, (b.width * k).toInt()), max(1, (b.height * k).toInt()), true), thumbFile(doc, n), 85)
        return n
    }

    /** The page flattened, turned and erased, before its look is applied. */
    fun base(src: Bitmap, p: Page, side: Int): Img = Filters.erase(Geometry.rotate(Geometry.warp(img(src), p.quad, side), p.turn), p.erase)

    suspend fun preview(doc: String, p: Page, side: Int): Img = withContext(Dispatchers.Default) {
        base(decode(srcFile(doc, p.id), side * 2)!!, p, side)
    }

    private suspend fun read(doc: String, id: String) {
        val p = page(doc, id) ?: return
        if (!p.ready || p.text != null) return
        val words = runCatching {
            val b = withContext(Dispatchers.IO) { BitmapFactory.decodeFile(outFile(doc, p).path) }
            val t = suspendCancellableCoroutine { c -> reader.process(InputImage.fromBitmap(b, 0)).addOnSuccessListener { c.resume(it) }.addOnFailureListener { c.resumeWithException(it) } }
            var line = -1
            t.textBlocks.flatMap { it.lines }.flatMap { l -> line++
                l.elements.mapNotNull { e -> e.boundingBox?.let { r -> Word(e.text, r.left / b.width.toFloat(), r.top / b.height.toFloat(), r.width() / b.width.toFloat(), r.height() / b.height.toFloat(), line) } } }
        }.onFailure { Log.e("Flatleaf", "read", it) }.getOrNull()
        val now = page(doc, id) ?: return
        if (now.edits() != p.edits()) return
        if (words == null) { set(doc, id, false) { it.copy(unread = true) }; return }
        withContext(Dispatchers.IO) { runCatching { wordFile(doc, id).writeText(JSONArray(words.map { JSONArray(listOf(it.text, it.x.toDouble(), it.y.toDouble(), it.w.toDouble(), it.h.toDouble(), it.line)) }).toString()) } }
        set(doc, id, false) { it.copy(text = words.groupBy { w -> w.line }.values.joinToString("\n") { l -> l.joinToString(" ") { w -> w.text } }) }
        val d = doc(doc) ?: return
        if (nameFromHeading && d.autoTitle && d.pages.first().id == id) suggestTitle(words, p.w.toFloat() / p.h)?.let { put(d.copy(title = it, autoTitle = false)) }
    }

    fun words(doc: String, p: Page): List<Word> = if (p.text.isNullOrEmpty()) emptyList() else runCatching {
        val a = JSONArray(wordFile(doc, p.id).readText())
        (0 until a.length()).map { a.getJSONArray(it) }.map { Word(it.getString(0), it.getDouble(1).toFloat(), it.getDouble(2).toFloat(), it.getDouble(3).toFloat(), it.getDouble(4).toFloat(), it.getInt(5)) }
    }.getOrDefault(emptyList())

    // Saving and loading
    private fun json(l: List<Stroke>) = JSONArray(l.map { s -> JSONObject().put("w", s.width.toDouble()).put("c", s.color).put("g", s.group).put("p", JSONArray(s.pts.flatMap { listOf(it.x.toDouble(), it.y.toDouble()) })) })
    private fun strokes(a: JSONArray) = (0 until a.length()).map { a.getJSONObject(it) }.map { o ->
        val p = o.getJSONArray("p")
        Stroke((0 until p.length() / 2).map { Pt(p.getDouble(it * 2).toFloat(), p.getDouble(it * 2 + 1).toFloat()) }, o.getDouble("w").toFloat(), o.getInt("c"), o.getInt("g"))
    }

    private fun json(d: Doc) = JSONObject().put("id", d.id).put("title", d.title).put("auto", d.autoTitle).put("created", d.created).put("modified", d.modified)
        .put("pages", JSONArray(d.pages.map { p -> JSONObject().put("id", p.id).put("quad", JSONArray(p.quad.list.flatMap { listOf(it.x.toDouble(), it.y.toDouble()) }))
            .put("filter", p.filter.name).put("bright", p.bright.toDouble()).put("contrast", p.contrast.toDouble()).put("turn", p.turn)
            .put("erase", json(p.erase)).put("ink", json(p.ink)).put("w", p.w).put("h", p.h).put("rev", p.rev).put("ready", p.ready).put("text", p.text ?: JSONObject.NULL) }))

    private fun readDoc(o: JSONObject): Doc {
        val a = o.getJSONArray("pages")
        return Doc(o.getString("id"), o.getString("title"), o.getBoolean("auto"), o.getLong("created"), o.getLong("modified"), (0 until a.length()).map { a.getJSONObject(it) }.map { p ->
            val q = p.getJSONArray("quad").let { q -> (0..3).map { Pt(q.getDouble(it * 2).toFloat(), q.getDouble(it * 2 + 1).toFloat()) } }
            Page(p.getString("id"), Quad(q[0], q[1], q[2], q[3]), Filter.valueOf(p.getString("filter")), p.getDouble("bright").toFloat(), p.getDouble("contrast").toFloat(), p.getInt("turn"),
                strokes(p.getJSONArray("erase")), strokes(p.getJSONArray("ink")), p.getInt("w"), p.getInt("h"), p.getInt("rev"), p.getBoolean("ready"), false, if (p.isNull("text")) null else p.getString("text"))
        })
    }

    // Bitmaps
    fun img(b: Bitmap): Img { val i = Img(b.width, b.height); b.getPixels(i.px, 0, b.width, 0, 0, b.width, b.height); return i }
    fun bitmap(i: Img): Bitmap = Bitmap.createBitmap(i.w, i.h, Bitmap.Config.ARGB_8888).also { it.setPixels(i.px, 0, i.w, 0, 0, i.w, i.h) }
    private fun save(b: Bitmap, f: File, q: Int) { f.outputStream().use { check(b.compress(Bitmap.CompressFormat.JPEG, q, it)) { "cannot write picture" } } }

    /** Loads a picture no larger than needed: its longer side ends up at most `side`. */
    fun decode(f: File, side: Int): Bitmap? {
        val o = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(f.path, o)
        val big = max(o.outWidth, o.outHeight); if (big <= 0) return null
        o.inJustDecodeBounds = false; o.inSampleSize = 1
        while (big / (o.inSampleSize * 2) >= side) o.inSampleSize *= 2
        val b = BitmapFactory.decodeFile(f.path, o) ?: return null
        val k = side.toFloat() / max(b.width, b.height)
        return if (k >= 1f) b else Bitmap.createScaledBitmap(b, max(1, (b.width * k).toInt()), max(1, (b.height * k).toInt()), true)
    }

    /** Loads a photo the right way up, on white if it is see-through. */
    private fun upright(f: File): Bitmap {
        val b = if (Build.VERSION.SDK_INT >= 28) ImageDecoder.decodeBitmap(ImageDecoder.createSource(f)) { d, info, _ ->
            // This also turns HEIC photos correctly, which reading the rotation tag by hand does not.
            d.allocator = ImageDecoder.ALLOCATOR_SOFTWARE; d.setTargetColorSpace(ColorSpace.get(ColorSpace.Named.SRGB))
            val k = SRC_SIDE.toFloat() / max(info.size.width, info.size.height)
            if (k < 1) d.setTargetSize(max(1, (info.size.width * k).toInt()), max(1, (info.size.height * k).toInt()))
        } else {
            val deg = runCatching { when (ExifInterface(f.path).getAttributeInt(ExifInterface.TAG_ORIENTATION, 1)) { 3 -> 180f; 6 -> 90f; 8 -> 270f; else -> 0f } }.getOrDefault(0f)
            val b = decode(f, SRC_SIDE) ?: error("not a picture")
            if (deg == 0f) b else Bitmap.createBitmap(b, 0, 0, b.width, b.height, Matrix().apply { postRotate(deg) }, true)
        }
        if (!b.hasAlpha()) return b
        return Bitmap.createBitmap(b.width, b.height, Bitmap.Config.ARGB_8888).also { it.eraseColor(Color.WHITE); Canvas(it).drawBitmap(b, 0f, 0f, null) }
    }
}

fun Canvas.ink(l: List<Stroke>, w: Int, h: Int) {
    if (w <= 0 || h <= 0) return
    val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE; strokeCap = Paint.Cap.ROUND; strokeJoin = Paint.Join.ROUND }
    for (s in l) if (s.pts.isNotEmpty()) {
        paint.color = s.color; paint.strokeWidth = s.width * min(w, h)
        val p = android.graphics.Path()
        s.pts.forEachIndexed { i, a ->
            if (i == 0) p.moveTo(a.x * w, a.y * h)
            else { val b = s.pts[i - 1]; p.quadTo(b.x * w, b.y * h, (a.x + b.x) / 2 * w, (a.y + b.y) / 2 * h) }
        }
        s.pts.last().let { p.lineTo(it.x * w + 0.1f, it.y * h) }
        drawPath(p, paint)
    }
}
