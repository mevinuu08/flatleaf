package app.flatleaf.scan

import org.apache.pdfbox.Loader
import org.apache.pdfbox.pdmodel.encryption.InvalidPasswordException
import org.apache.pdfbox.text.PDFTextStripper
import org.junit.Assert.*
import org.junit.Test
import java.awt.image.BufferedImage
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.file.Files
import java.util.zip.ZipEntry
import java.util.zip.ZipInputStream
import java.util.zip.ZipOutputStream
import javax.imageio.ImageIO

/** Locked PDFs, backups, and the marks drawn on a page. */
class FeaturesTest {
    private fun jpeg(w: Int, h: Int, rgb: Int): ByteArray { val b = BufferedImage(w, h, BufferedImage.TYPE_INT_RGB); for (y in 0 until h) for (x in 0 until w) b.setRGB(x, y, rgb); return ByteArrayOutputStream().also { ImageIO.write(b, "jpg", it) }.toByteArray() }
    private val words = listOf(Word("Quarterly", .1f, .1f, .3f, .04f, 0), Word("Überschuss", .45f, .1f, .3f, .04f, 0), Word("Ελλάδα", .1f, .2f, .3f, .04f, 1))
    private fun pdf(lock: Locked?, pages: Int = 2) = ByteArrayOutputStream().also { o -> val p = Pdf(o, lock); repeat(pages) { p.page(jpeg(60, 80, 0x3366CC), 60, 80, Paper.A4, words) }; p.finish("Pay slip №7") }.toByteArray()
    private fun read(b: ByteArray, pw: String) = Loader.loadPDF(b, pw).use { d ->
        assertEquals("Pay slip №7", d.documentInformation.title); assertEquals("Flatleaf", d.documentInformation.producer)
        val i = d.getPage(0).resources.let { r -> r.getXObject(r.xObjectNames.first()) as org.apache.pdfbox.pdmodel.graphics.image.PDImageXObject }.image
        assertEquals(60, i.width); assertTrue((i.getRGB(30, 40) and 255) > 180)
        d.numberOfPages to PDFTextStripper().getText(d)
    }

    @Test fun plainPdfOpens() { val (n, t) = read(pdf(null), ""); assertEquals(2, n); for (w in words) assertTrue(w.text in t) }

    @Test fun lockedPdfOpensOnlyWithItsPassword() {
        for (pw in listOf("a", "correct horse battery", "pässwörd ✓ 密码", "x".repeat(200))) {
            val b = pdf(Locked(pw)); val (n, t) = read(b, pw)
            assertEquals(2, n); for (w in words) assertTrue("${w.text} not in $t", w.text in t)
            for (wrong in listOf("", "b", pw.dropLast(1) + "!".takeIf { pw.length < 100 }.orEmpty()).filter { it.take(127) != pw.take(127) }) assertThrows(InvalidPasswordException::class.java) { Loader.loadPDF(b, wrong).close() }
        }
    }

    @Test fun onlyPasswordsEveryReaderTakesAreAccepted() {
        for (p in listOf("a", "Leaf 42", "~!@#")) assertTrue(p, Locked.fits(p))
        for (p in listOf("", "pässwörd", "✓", "මල", "a\nb", "“a”")) assertFalse(p, Locked.fits(p))
    }

    @Test fun lockedPdfGivesNothingAway() {
        val open = pdf(null, 1).toString(Charsets.ISO_8859_1); val shut = pdf(Locked("secret"), 1).toString(Charsets.ISO_8859_1)
        val title = Locked.hex("Pay slip".toByteArray(Charsets.UTF_16BE)); val word = Locked.hex("Quarterly".toByteArray(Charsets.UTF_16BE)); val pic = jpeg(60, 80, 0x3366CC).toString(Charsets.ISO_8859_1).drop(200).take(60)
        for (s in listOf(title, word, pic)) { assertTrue(s in open); assertFalse(s in shut) }
        assertFalse("secret" in shut); assertNotEquals(shut, pdf(Locked("secret"), 1).toString(Charsets.ISO_8859_1))
    }

    private val dir = Files.createTempDirectory("backup").toFile()
    private fun file(d: String, n: String) = File(File(dir, d).apply { mkdirs() }, n)
    private fun doc(id: String, vararg p: String) = Doc(id, "Title $id", false, 1, 2, p.map { Page(it, text = "words") })
    private fun parts(d: String, p: Page) = listOf(file(d, "${p.id}.src.jpg") to "${p.id}.src.jpg", file(d, "${p.id}.words.json") to "${p.id}.words.json").filter { it.first.exists() }
    private fun backup(vararg d: Doc) = ByteArrayOutputStream().also { Backup.write(it, d.toList(), ::parts, { x -> x.id + ":" + x.pages.joinToString(",") { it.id } }) }.toByteArray()
    private fun restore(b: ByteArray, want: (String) -> Boolean = { true }): Pair<File, Map<String, String>> {
        val to = Files.createTempDirectory("restore").toFile(); val got = LinkedHashMap<String, String>()
        Backup.read(ByteArrayInputStream(b), want, { d, n -> File(File(to, d).apply { mkdirs() }, n) }) { i, t ->
            // By the time a scan is announced, all of its files are there.
            for (p in t.substringAfter(':').split(',')) assertTrue(File(to, "$i/$p.src.jpg").exists())
            got[i] = t
        }
        return to to got
    }

    @Test fun backupComesBackWhole() {
        file("one", "a.src.jpg").writeBytes(ByteArray(300_000) { (it * 7).toByte() }); file("one", "a.words.json").writeText("[]"); file("one", "b.src.jpg").writeBytes(ByteArray(0)); file("two", "c.src.jpg").writeText("photo")
        val b = backup(doc("one", "a", "b", "lost"), doc("two", "c"), doc("empty", "gone"))
        val (to, got) = restore(b)
        // A page whose photo is missing is left out, and so is a scan with nothing left.
        assertEquals(mapOf("one" to "one:a,b", "two" to "two:c"), got)
        for (n in listOf("one/a.src.jpg", "one/a.words.json", "one/b.src.jpg", "two/c.src.jpg")) assertArrayEquals(n, File(dir, n).readBytes(), File(to, n).readBytes())
        // Nothing is squeezed: the iPhone app relies on it.
        ZipInputStream(b.inputStream()).use { z -> while (true) { val e = z.nextEntry ?: break; assertEquals(ZipEntry.STORED, e.method) } }
        val (only, some) = restore(b) { it == "two" }; assertEquals(setOf("two"), some.keys); assertFalse(File(only, "one").exists())
    }

    @Test fun backupsFromStrangersCannotDoHarm() {
        fun zip(vararg n: String) = ByteArrayOutputStream().also { o -> ZipOutputStream(o).use { z -> for (x in n) { z.putNextEntry(ZipEntry(x)); z.write("x".toByteArray()); z.closeEntry() } } }.toByteArray()
        val names = arrayOf("../a.src.jpg", "/etc/a.src.jpg", "one/../../b.src.jpg", "one/..src.jpg", "one/two/c.src.jpg", "one\\d.src.jpg", "one/gone", "one/a.1.jpg", "one/", ".src.jpg", "one/a.src.jpg/", "one/a.src.jpg\u0000.png")
        val (to, got) = restore(zip(Backup.MARK, *names)); assertTrue(got.isEmpty()); assertEquals(emptyList<String>(), to.walk().filter { it.isFile }.map { it.path }.toList())
        for (b in listOf(zip("one/a.src.jpg", Backup.MARK), "not a zip".toByteArray(), ByteArray(0), zip("photo.png"))) assertThrows(Backup.NotOurs::class.java) { restore(b) }
    }

    /** The same two files are read by the iPhone app's tests: one was written by each app. */
    @Test fun scansAreWrittenTheSameWayOnBothPhones() {
        for (from in listOf("android", "iphone")) {
            val to = Files.createTempDirectory("restore").toFile(); val got = LinkedHashMap<String, String>()
            Backup.read(File("src/test/resources/backup-$from.zip").inputStream(), { true }, { d, n -> File(File(to, d).apply { mkdirs() }, n) }) { i, t -> got[i] = t }
            val (id, text) = got.entries.single(); val l = File(to, id).list()!!.sorted(); assertEquals(from, 2, l.size); assertTrue(l[0].endsWith(".src.jpg") && l[1].endsWith(".words.json"))
            assertEquals(525, ImageIO.read(File(File(to, id), l[0])).width); assertTrue(File(File(to, id), l[1]).readText().startsWith("[[\"Repair\","))
            // What this app looks for in a scan.
            for (k in listOf("id", "title", "auto", "created", "modified", "pages", "quad", "filter", "bright", "contrast", "turn", "erase", "ink", "w", "h", "rev", "ready", "text")) assertTrue("$from: $k", "\"$k\":" in text)
            assertTrue(from, "Größe № 7 “Lease”" in text && "\"filter\":\"SHADOW\"" in text && "\"c\":${0x80FFE14D.toInt()}" in text && "\"c\":${0xFF14171A.toInt()}" in text && "\"created\":1798521598090" in text)
        }
    }

    @Test fun damagedBackupIsNoticed() {
        file("one", "a.src.jpg").writeBytes(ByteArray(100_000) { (it * 31).toByte() }); file("two", "c.src.jpg").writeBytes(ByteArray(100_000))
        val b = backup(doc("one", "a"), doc("two", "c")); val seen = ArrayList<String>()
        fun go(x: ByteArray) = Backup.read(x.inputStream(), { true }, { d, n -> File(Files.createTempDirectory("r").toFile(), d + n) }) { i, _ -> seen += i }
        assertThrows(java.io.IOException::class.java) { go(b.copyOf(150_000)) }; assertEquals(listOf("one"), seen)
        assertThrows(java.io.IOException::class.java) { go(b.copyOf().also { it[50_000] = (it[50_000] + 1).toByte() }) }
    }

    @Test fun highlighterFollowsTheLineOfPrint() {
        val wavy = Stroke(listOf(Pt(.6f, .30f), Pt(.4f, .31f), Pt(.2f, .305f)), .03f); val s = wavy.level(1.4f)
        assertEquals(2, s.pts.size); assertEquals(.2f, s.pts[0].x); assertEquals(.6f, s.pts[1].x); assertEquals(s.pts[0].y, s.pts[1].y); assertEquals(.305f, s.pts[0].y, .001f)
        val slanted = Stroke(listOf(Pt(.2f, .3f), Pt(.6f, .4f)), .03f); assertSame(slanted, slanted.level(1.4f))
        val dot = Stroke(listOf(Pt(.2f, .3f)), .03f); assertSame(dot, dot.level(1.4f))
    }

    @Test fun boxesTurnWithThePage() {
        var b = Stroke(listOf(Pt(.1f, .2f), Pt(.4f, .3f)), 0f, -1, -1); assertTrue(b.box); repeat(4) { b = b.turned(); assertTrue(b.box) }
        for ((x, y) in b.pts.zip(listOf(Pt(.1f, .2f), Pt(.4f, .3f)))) { assertEquals(y.x, x.x, 1e-5f); assertEquals(y.y, x.y, 1e-5f) }
    }

    @Test fun lookAndSlidersInTwoStepsGiveTheSameAsInOne() {
        val s = Img(300, 400); for (i in s.px.indices) s.px[i] = (255 shl 24) or ((i * 2654435761L).toInt() and 0xFFFFFF)
        for (f in Filter.entries) assertArrayEquals(f.name, Filters.apply(s, f, .3f, -.2f).px, Filters.adjust(Filters.look(s, f), .3f, -.2f).px)
    }

    @Test fun flatteningAWholePhotoKeepsItsColours() {
        // Every channel by itself, so that none can spill into its neighbour.
        for (c in listOf(0xFF0000, 0x00FF00, 0x0000FF, 0xFFFFFF, 0x000000, 0xFE01FF)) {
            val s = Img(400, 500); s.px.fill((255 shl 24) or c)
            assertTrue("%06X".format(c), Geometry.warp(s, Quad(Pt(.1f, .12f), Pt(.9f, .1f), Pt(.95f, .93f), Pt(.04f, .9f)), 3000).px.all { it == (255 shl 24) or c })
        }
    }
}
