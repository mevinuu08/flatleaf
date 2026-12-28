package app.flatleaf.scan

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.awt.image.BufferedImage
import java.io.ByteArrayOutputStream
import java.io.File
import javax.imageio.ImageIO
import kotlin.math.abs

class ImagingTest {
    private val outDir = File("build/imaging").apply { mkdirs() }
    private fun res(n: String) = javaClass.getResourceAsStream("/$n")!!
    private fun load(n: String): Img { val b = ImageIO.read(res("$n.jpg")); return Img(b.width, b.height, b.getRGB(0, 0, b.width, b.height, null, 0, b.width)) }
    private fun image(i: Img) = BufferedImage(i.w, i.h, BufferedImage.TYPE_INT_RGB).also { it.setRGB(0, 0, i.w, i.h, i.px, 0, i.w) }
    private fun save(i: Img, n: String) { ImageIO.write(image(i), "jpg", File(outDir, "$n.jpg")) }
    private fun truth(n: String): Quad {
        val a = JSONObject(res("truth.json").reader().readText()).getJSONArray(n)
        val p = (0..3).map { Pt(a.getJSONArray(it).getDouble(0).toFloat(), a.getJSONArray(it).getDouble(1).toFloat()) }
        return Quad(p[0], p[1], p[2], p[3])
    }

    @Test fun recoversTheTruePageShape() {
        // Project an A4 sheet through a pinhole camera at several tilts and check the shape comes back.
        for ((ax, ay) in listOf(0.0 to 0.0, 0.5 to 0.0, 0.0 to 0.5, 0.5 to 0.35, -0.6 to 0.3)) {
            fun p(x: Double, y: Double): Pt {
                val x1 = x * Math.cos(ay); val z1 = -x * Math.sin(ay)
                val y2 = y * Math.cos(ax) - z1 * Math.sin(ax); val z2 = y * Math.sin(ax) + z1 * Math.cos(ax) + 900
                return Pt(((x1 / z2 * 1600 + 750) / 1500).toFloat(), ((y2 / z2 * 1600 + 1000) / 2000).toFloat())
            }
            val q = Quad(p(-105.0, -148.5), p(105.0, -148.5), p(105.0, 148.5), p(-105.0, 148.5))
            val r = Geometry.aspect(q, 1500, 2000)
            println("tilt $ax,$ay -> $r"); assertEquals(210.0 / 297, r, 0.025)
        }
    }

    @Test fun flattensAndCleans() {
        for (n in listOf("wood", "pale", "dark")) {
            val flat = Geometry.warp(load(n), truth(n)); save(flat, "$n-flat")
            for (f in Filter.entries) { val t0 = System.nanoTime(); save(Filters.apply(flat, f), "$n-${f.name.lowercase()}"); if (n == "wood") println("$f ${(System.nanoTime() - t0) / 1_000_000} ms") }
            val c = Filters.apply(flat, Filter.CLEAN)
            // Blank margins on the lit and the shaded side both end up white.
            for ((x, y) in listOf(.04f to .05f, .5f to .985f, .96f to .95f)) {
                var s = 0; var k = 0
                for (dy in -6..6) for (dx in -6..6) { s += c.px[((y * c.h).toInt() + dy) * c.w + (x * c.w).toInt() + dx] shr 8 and 255; k++ }
                assertTrue("$n margin $x,$y = ${s / k}", s / k > 240)
            }
        }
    }

    @Test fun eraseFillsWithPaper() {
        val flat = Geometry.warp(load("wood"), truth("wood"))
        val title = Stroke(listOf(Pt(.07f, .082f), Pt(.72f, .082f)), .085f)
        val e = Filters.erase(flat, listOf(title)); save(e, "wood-erased")
        val c = Filters.apply(e, Filter.GRAY); save(c, "wood-erased-gray")
        val y = (.082f * c.h).toInt()
        val low = ((.1f * c.w).toInt() until (.7f * c.w).toInt()).minOf { c.px[y * c.w + it] and 255 }
        assertTrue("darkest pixel left $low", low > 215)
    }

    @Test fun fourQuarterTurnsChangeNothing() {
        val a = Img(3, 2, intArrayOf(1, 2, 3, 4, 5, 6)); val r = Geometry.rotate(a, 1)
        assertArrayEquals(intArrayOf(4, 1, 5, 2, 6, 3), r.px); assertEquals(2, r.w)
        assertArrayEquals(a.px, Geometry.rotate(r, 3).px)
        assertArrayEquals(Geometry.rotate(r, 1).px, Geometry.rotate(a, 2).px)
    }

    @Test fun writesASearchablePdf() {
        val flat = Geometry.warp(load("wood"), truth("wood"), 1200)
        val jpg = ByteArrayOutputStream().also { ImageIO.write(image(flat), "jpg", it) }.toByteArray()
        val words = listOf(Word("Garden", .09f, .06f, .2f, .04f, 0), Word("Łódź", .31f, .06f, .12f, .04f, 0), Word("meeting", .09f, .2f, .2f, .02f, 1))
        File(outDir, "test.pdf").outputStream().use { o -> Pdf(o).apply { page(jpg, flat.w, flat.h, Paper.A4, words); page(jpg, flat.w, flat.h, Paper.AUTO, emptyList()); finish("Héllo") } }
    }

    @Test fun titleIsTheTallestLineNearTheTop() {
        val w = listOf(Word("12/04", .1f, .02f, .1f, .05f, 0), Word("Garden", .1f, .1f, .2f, .04f, 1), Word("Club", .3f, .1f, .2f, .04f, 1), Word("small", .1f, .2f, .1f, .02f, 2), Word("FOOTER", .1f, .9f, .1f, .09f, 3))
        assertEquals("Garden Club", suggestTitle(w, .7f))
        // The same page lying on its side: boxes swap width and height, and no title should be guessed.
        assertNull(suggestTitle(w.map { Word(it.text, 1 - it.y - it.h, it.x, it.h, it.w, it.line) }, 1 / .7f))
        assertNull(suggestTitle(emptyList(), .7f))
    }
}
