package app.flatleaf.scan

import java.io.OutputStream
import java.util.Locale
import kotlin.math.max
import kotlin.math.min

/** A recognised word. The box is in fractions of the page. */
data class Word(val text: String, val x: Float, val y: Float, val w: Float, val h: Float, val line: Int)

enum class Paper(val label: String, val w: Float, val h: Float) {
    AUTO("Fit to scan", 0f, 0f), A4("A4", 595.28f, 841.89f), LETTER("US Letter", 612f, 792f)
}

/** Writes a PDF of JPEG pages with recognised words laid invisibly on top, so it can be searched and copied from. */
class Pdf(out: OutputStream, private val lock: Locked? = null) {
    private val o = out.buffered()
    private var pos = 0L
    private val offsets = ArrayList<Long>()
    private val pages = ArrayList<Int>()

    private fun put(b: ByteArray) { o.write(b); pos += b.size }
    private fun put(s: String) = put(s.toByteArray(Charsets.ISO_8859_1))
    private fun reserve(): Int { offsets.add(-1); return offsets.size }
    private fun obj(id: Int, body: String) { offsets[id - 1] = pos; put("$id 0 obj\n$body\nendobj\n") }
    /** Text inside the file's own notes. In a locked file it has to be locked as well. */
    private fun text(b: ByteArray) = "<" + Locked.hex(lock?.lock(b) ?: b) + ">"
    private fun stream(id: Int, dict: String, plain: ByteArray) {
        val data = lock?.lock(plain) ?: plain
        offsets[id - 1] = pos
        put("$id 0 obj\n<<$dict/Length ${data.size}>>\nstream\n"); put(data); put("\nendstream\nendobj\n")
    }

    private val catalog: Int; private val tree: Int; private val font: Int; private val info: Int

    init {
        put("%PDF-1.${if (lock == null) 5 else 7}\n%\u00e2\u00e3\u00cf\u00d3\n")
        catalog = reserve(); tree = reserve(); font = reserve(); info = reserve()
        val cid = reserve(); val uni = reserve(); val desc = reserve()
        obj(font, "<</Type/Font/Subtype/Type0/BaseFont/Hidden/Encoding/Identity-H/DescendantFonts[$cid 0 R]/ToUnicode $uni 0 R>>")
        obj(cid, "<</Type/Font/Subtype/CIDFontType2/BaseFont/Hidden/CIDSystemInfo<</Registry ${text("Adobe".toByteArray())}/Ordering ${text("Identity".toByteArray())}/Supplement 0>>/DW 500/FontDescriptor $desc 0 R>>")
        obj(desc, "<</Type/FontDescriptor/FontName/Hidden/Flags 4/FontBBox[0 0 500 1000]/ItalicAngle 0/Ascent 800/Descent -200/CapHeight 700/StemV 80>>")
        // Character codes are UTF-16 units, mapped to themselves 256 at a time (a range may not cross a high byte).
        val map = StringBuilder("/CIDInit/ProcSet findresource begin\n12 dict begin\nbegincmap\n/CMapName/Hidden def\n/CMapType 2 def\n1 begincodespacerange\n<0000><FFFF>\nendcodespacerange\n")
        for (block in (0..255).chunked(100)) {
            map.append("${block.size} beginbfrange\n")
            for (hi in block) { val s = "%02X".format(hi); map.append("<${s}00><${s}FF><${s}00>\n") }
            map.append("endbfrange\n")
        }
        map.append("endcmap\nCMapName currentdict/CMap defineresource pop\nend\nend")
        stream(uni, "", map.toString().toByteArray())
    }

    fun page(jpeg: ByteArray, w: Int, h: Int, paper: Paper, words: List<Word>) {
        val pw: Float; val ph: Float
        if (paper == Paper.AUTO) {
            // Same paper area as A4, in the scan's own shape.
            val k = kotlin.math.sqrt(Paper.A4.w * Paper.A4.h / (w.toFloat() * h)); pw = w * k; ph = h * k
        } else if (w > h) { pw = paper.h; ph = paper.w } else { pw = paper.w; ph = paper.h }
        val k = min(pw / w, ph / h)
        val iw = w * k; val ih = h * k; val x0 = (pw - iw) / 2; val y0 = (ph - ih) / 2
        val c = StringBuilder("q ${n(iw)} 0 0 ${n(ih)} ${n(x0)} ${n(y0)} cm /I Do Q\n")
        if (words.isNotEmpty()) {
            c.append("BT 3 Tr\n")
            words.forEachIndexed { i, wd ->
                val size = max(1f, wd.h * ih)
                val last = words.getOrNull(i + 1)?.line != wd.line
                val hex = Locked.hex((if (last) wd.text else wd.text + " ").toByteArray(Charsets.UTF_16BE))
                val scale = wd.w * iw / (wd.text.length * 0.5f * size) * 100
                c.append("/F ${n(size)} Tf ${n(scale)} Tz 1 0 0 1 ${n(x0 + wd.x * iw)} ${n(y0 + (1 - wd.y - wd.h * 0.8f) * ih)} Tm <$hex> Tj\n")
            }
            c.append("ET")
        }
        val img = reserve(); val body = reserve(); val page = reserve()
        stream(img, "/Type/XObject/Subtype/Image/Width $w/Height $h/ColorSpace/DeviceRGB/BitsPerComponent 8/Filter/DCTDecode", jpeg)
        stream(body, "", c.toString().toByteArray(Charsets.ISO_8859_1))
        obj(page, "<</Type/Page/Parent $tree 0 R/MediaBox[0 0 ${n(pw)} ${n(ph)}]/Resources<</XObject<</I $img 0 R>>/Font<</F $font 0 R>>>>/Contents $body 0 R>>")
        pages += page
    }

    fun finish(title: String) {
        obj(tree, "<</Type/Pages/Count ${pages.size}/Kids[${pages.joinToString(" ") { "$it 0 R" }}]>>")
        obj(catalog, "<</Type/Catalog/Pages $tree 0 R${if (lock == null) "" else "/Extensions<</ADBE<</BaseVersion/1.7/ExtensionLevel 8>>>>"}>>")
        obj(info, "<</Title ${text(byteArrayOf(-2, -1) + title.toByteArray(Charsets.UTF_16BE))}/Producer ${text("Flatleaf".toByteArray())}>>")
        val encrypt = lock?.let { l -> reserve().also { obj(it, l.entry) } }
        val xref = pos
        put("xref\n0 ${offsets.size + 1}\n0000000000 65535 f \n")
        for (off in offsets) put("%010d 00000 n \n".format(Locale.ROOT, off))
        put("trailer\n<</Size ${offsets.size + 1}/Root $catalog 0 R/Info $info 0 R${if (lock == null) "" else "/Encrypt $encrypt 0 R/ID[<${Locked.hex(lock.id)}><${Locked.hex(lock.id)}>]"}>>\nstartxref\n$xref\n%%EOF\n")
        o.flush()
    }

    private fun n(v: Float) = "%.3f".format(Locale.ROOT, v)
}

/**
 * Picks a likely title: the tallest line of real words in the top part of the page. `shape` is the page's width / height.
 * Gives none for a sideways page, where every line would look tall.
 */
fun suggestTitle(words: List<Word>, shape: Float): String? {
    val long = words.filter { it.text.length >= 4 }
    if (long.count { it.w * shape < it.h } * 2 > long.size) return null
    return words.groupBy { it.line }.values
        .map { l -> l.joinToString(" ") { it.text } to l }
        .filter { (t, l) -> l.first().y < 0.45f && t.count { it.isLetter() } >= 3 && t.count { it.isLetter() } * 2 > t.length }
        .maxByOrNull { (_, l) -> l.map { it.h }.average() - l.first().y * 0.01 }
        ?.first?.replace(Regex("[\\\\/:*?\"<>|\\n]+"), " ")?.trim()?.take(60)?.ifBlank { null }
}

/** A title turned into a file name every phone accepts. Names are limited to 255 bytes, and many scripts use 3 per letter. */
fun fileName(title: String): String {
    val s = title.replace(Regex("[\\\\/:*?\"<>|\\p{Cntrl}]"), "-").trim('.', ' ')
    val out = StringBuilder(); var bytes = 0; var i = 0
    while (i < s.length) {
        val c = s.codePointAt(i); val part = String(Character.toChars(c)); bytes += part.toByteArray().size
        if (bytes > 180) break
        out.append(part); i += part.length
    }
    return out.toString().trim('.', ' ').ifBlank { "Scan" }
}
