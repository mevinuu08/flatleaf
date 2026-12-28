package app.flatleaf.scan

import org.junit.Assert.*
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.util.Random

/** Odd input that must never crash or hang. */
class RobustnessTest {
    private fun noise(w: Int, h: Int, seed: Long = 1) = Random(seed).let { r -> Img(w, h, IntArray(w * h) { (255 shl 24) or r.nextInt(1 shl 24) }) }
    private fun plain(w: Int, h: Int, c: Int) = Img(w, h, IntArray(w * h) { c })

    @Test fun everyLookHandlesTinyLongAndPlainPictures() {
        for ((w, h) in listOf(1 to 1, 2 to 3, 7 to 1, 1 to 900, 2500 to 3, 63 to 64, 300 to 200))
            for (i in listOf(noise(w, h), plain(w, h, 0xFF000000.toInt()), plain(w, h, -1), plain(w, h, 0xFFFF0000.toInt())))
                for (f in Filter.entries) for (v in listOf(-1f, 0f, 1f)) { val o = Filters.apply(i, f, v, v); assertEquals(w * h, o.px.size); assertTrue(o.px.all { it ushr 24 == 255 }) }
    }

    @Test fun eraseHandlesEdgesDotsAndEmptyStrokes() {
        for ((w, h) in listOf(1 to 1, 3 to 2, 101 to 77)) {
            val s = listOf(Stroke(emptyList(), .1f), Stroke(listOf(Pt(0f, 0f)), .1f), Stroke(listOf(Pt(-.5f, 2f), Pt(1.5f, -1f)), .2f), Stroke(listOf(Pt(1f, 1f)), 0f))
            assertEquals(w * h, Filters.erase(noise(w, h), s).px.size)
        }
        // Everything erased: nothing left to copy from, so the page turns white.
        assertTrue(Filters.erase(plain(40, 40, 0xFF000000.toInt()), listOf(Stroke(listOf(Pt(0f, .5f), Pt(1f, .5f)), 3f))).px.all { it == -1 })
    }

    @Test fun detectionHandlesPlainNoisyAndTinyPictures() {
        for (i in listOf(plain(400, 300, -1), plain(400, 300, 0xFF000000.toInt()), noise(1, 1), noise(39, 500), noise(3000, 41))) EdgeFinder.find(i)
        for (s in 1L..6) assertNull("noise $s", EdgeFinder.find(noise(420, 560, s)))
    }

    @Test fun flatteningAcceptsAnyCropTheEditorAllows() {
        val r = Random(5); val src = noise(300, 400); var n = 0
        while (n < 300) {
            val q = Quad(Pt(r.nextFloat(), r.nextFloat()), Pt(r.nextFloat(), r.nextFloat()), Pt(r.nextFloat(), r.nextFloat()), Pt(r.nextFloat(), r.nextFloat()))
            if (!q.convex() || q.area() <= 0.004f) continue
            val o = Geometry.warp(src, q, 500); n++
            assertTrue("$q -> ${o.w}x${o.h}", o.w in 16..500 && o.h in 16..500)
        }
    }

    @Test fun fileNamesFitAndAreSafe() {
        assertEquals("a-b-c", fileName("a/b:c")); assertEquals("Scan", fileName(" ... ")); assertEquals("Scan", fileName(""))
        for (t in listOf("පාඩම් සටහන් ".repeat(12), "😀".repeat(90), "x".repeat(400))) {
            val f = fileName(t); assertTrue(f.toByteArray().size in 100..180); assertFalse(f.contains('\uFFFD')); assertEquals(f, String(f.toByteArray()))
        }
    }

    @Test fun pdfOffsetsPointAtTheirObjects() {
        val o = ByteArrayOutputStream()
        Pdf(o).apply { repeat(12) { page(ByteArray(500) { 7 }, 100 + it, 200, Paper.entries[it % 3], listOf(Word("a(b)\\", .1f, .1f, .2f, 0f, 0))) }; finish("සටහන (1)") }
        val s = o.toString("ISO-8859-1"); val at = s.substringAfterLast("startxref\n").substringBefore("\n").toInt()
        val rows = s.substring(at).lines().drop(3).takeWhile { it.endsWith(" n ") }
        assertEquals(7 + 36, rows.size)
        rows.forEachIndexed { i, r -> assertTrue("object ${i + 1}", s.startsWith("${i + 1} 0 obj", r.take(10).toInt())) }
    }
}
