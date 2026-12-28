package app.flatleaf.scan

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.awt.image.BufferedImage
import java.io.ByteArrayOutputStream
import java.io.File
import javax.imageio.ImageIO
import kotlin.math.abs

class DetectionTest {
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

    @Test fun findsPagesOnDifferentTables() {
        val bad = ArrayList<String>()
        for (n in listOf("wood", "pale", "tiles", "dark")) {
            val img = load(n)
            val t0 = System.nanoTime(); val q = EdgeFinder.find(img); val ms = (System.nanoTime() - t0) / 1_000_000
            val err = q?.distance(truth(n))
            println("$n: worst corner error ${err?.times(100)}% in $ms ms")
            if (err == null || err > 0.012f) bad += "$n: $err $q"
        }
        assertTrue(bad.joinToString("\n"), bad.isEmpty())
    }

    @Test fun usesPhotoEdgeWhenPageRunsOut() {
        val q = EdgeFinder.find(load("cutoff")); println("cutoff: $q"); assertNotNull(q)
        assertTrue("$q", abs(q!!.tl.y - .12f) < .02f && abs(q.tl.x - .10f) < .02f && q.br.y > .97f && q.bl.y > .97f)
    }

    @Test fun findsNothingOnAnEmptyTable() = assertNull(EdgeFinder.find(load("nopage")))

    /** What the camera sends: grey frames with padded rows, turned by however the sensor is mounted. */
    @Test fun findsPagesInCameraFrames() {
        for (n in listOf("wood", "pale", "tiles", "dark")) for (rot in listOf(0, 90, 180, 270)) {
            val s = Geometry.rotate(Geometry.shrink(load(n), 1280), (360 - rot) / 90 % 4)
            val row = s.w + 24; val buf = java.nio.ByteBuffer.allocateDirect(row * s.h)
            for (y in 0 until s.h) for (x in 0 until s.w) { val p = s.px[y * s.w + x]; buf.put(y * row + x, (((p shr 16 and 255) * 77 + (p shr 8 and 255) * 150 + (p and 255) * 29) shr 8).toByte()) }
            val t0 = System.nanoTime(); val q = EdgeFinder.find(EdgeFinder.frame(buf, row, 1, 0, 0, s.w, s.h, rot)); val ms = (System.nanoTime() - t0) / 1_000_000
            println("frame $n $rot: ${q?.distance(truth(n))} in $ms ms")
            assertTrue("$n turned $rot: $q", q != null && q.distance(truth(n)) < 0.02f)
        }
    }

    /** Finished scans, and photos where the page fills the frame, hold pictures and tables that must not be taken for the page. */
    @Test fun leavesAlreadyFlatPagesWhole() {
        val bad = ArrayList<String>()
        for (n in listOf("wood", "pale", "tiles", "dark")) {
            val flat = Geometry.warp(load(n), truth(n).trimmed(0.02f))
            for (f in Filter.entries) for (turn in 0..1) {
                val i = Geometry.rotate(Filters.apply(flat, f), turn)
                for ((kind, q) in listOf("colour" to EdgeFinder.find(i), "camera" to EdgeFinder.find(grey(i))))
                    if (q != null && q.area() < 0.9f) bad += "$n $f turn $turn $kind: area ${q.area()}"
            }
        }
        println("flat pages cropped by mistake: ${bad.size}\n" + bad.joinToString("\n"))
        assertTrue(bad.joinToString("\n"), bad.isEmpty())
    }

    @Test fun stillFindsADarkCardOnAWhiteTable() {
        val r = java.util.Random(3)
        val i = Img(1500, 2000, IntArray(3_000_000) { k ->
            val x = k % 1500; val y = k / 1500; val n = r.nextInt(17) - 8
            val card = x in 350..1149 && y in 700..1203; val print = card && y % 60 in 20..32 && x in 420..900 && x / 14 % 3 != 0
            val c = if (print) intArrayOf(230, 230, 235) else if (card) intArrayOf(40, 70, 130) else intArrayOf(238, 238, 234)
            (255 shl 24) or ((c[0] + n) shl 16) or ((c[1] + n) shl 8) or (c[2] + n)
        })
        val want = Quad(Pt(350 / 1500f, .35f), Pt(1150 / 1500f, .35f), Pt(1150 / 1500f, .602f), Pt(350 / 1500f, .602f))
        for (q in listOf(EdgeFinder.find(i), EdgeFinder.find(grey(i)))) assertTrue("$q", q != null && q.distance(want) < .01f)
    }

    private fun grey(s: Img): EdgeFinder.Frame {
        val buf = java.nio.ByteBuffer.allocateDirect(s.w * s.h)
        for (k in s.px.indices) { val p = s.px[k]; buf.put(k, (((p shr 16 and 255) * 77 + (p shr 8 and 255) * 150 + (p and 255) * 29) shr 8).toByte()) }
        return EdgeFinder.frame(buf, s.w, 1, 0, 0, s.w, s.h, 0)
    }
}
