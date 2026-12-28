package app.flatleaf.scan

import java.util.stream.IntStream
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sqrt

/** An ARGB picture. Everything in this file and in EdgeFinder/Filters is plain Kotlin, so it is tested on the JVM. */
class Img(val w: Int, val h: Int, val px: IntArray = IntArray(w * h))

data class Pt(val x: Float, val y: Float)

/** Page corners as fractions of the photo, clockwise from the top left. */
data class Quad(val tl: Pt, val tr: Pt, val br: Pt, val bl: Pt) {
    val list get() = listOf(tl, tr, br, bl)

    fun with(i: Int, p: Pt) = when (i) {
        0 -> copy(tl = p); 1 -> copy(tr = p); 2 -> copy(br = p); else -> copy(bl = p)
    }

    fun area(): Float {
        val c = list
        return abs(c.indices.sumOf { i ->
            val a = c[i]; val b = c[(i + 1) % 4]
            (a.x * b.y - b.x * a.y).toDouble()
        }).toFloat() / 2
    }

    /** True when the corners go round clockwise without crossing or folding in. */
    fun convex(): Boolean {
        val c = list
        return c.indices.all { i ->
            val a = c[i]; val b = c[(i + 1) % 4]; val d = c[(i + 2) % 4]
            (b.x - a.x) * (d.y - b.y) - (b.y - a.y) * (d.x - b.x) > 1e-5f
        }
    }

    fun distance(o: Quad) = list.zip(o.list).maxOf { (a, b) -> hypot(a.x - b.x, a.y - b.y) }

    /** Pulls every corner a little towards the middle, so no sliver of table shows along the rim. */
    fun trimmed(by: Float = 0.006f): Quad {
        val mx = list.map { it.x }.average().toFloat(); val my = list.map { it.y }.average().toFloat()
        fun t(p: Pt) = Pt(p.x + (mx - p.x) * by, p.y + (my - p.y) * by)
        return Quad(t(tl), t(tr), t(br), t(bl))
    }

    companion object {
        val FULL = Quad(Pt(0f, 0f), Pt(1f, 0f), Pt(1f, 1f), Pt(0f, 1f))
    }
}

internal inline fun rows(n: Int, crossinline body: (Int) -> Unit) {
    IntStream.range(0, n).parallel().forEach { body(it) }
}

object Geometry {
    /** Solves the 8 numbers of the projective map that takes each `from` point to its `to` point. */
    fun homography(from: List<Pt>, to: List<Pt>): DoubleArray {
        val m = Array(8) { DoubleArray(9) }
        for (i in 0 until 4) {
            val x = from[i].x.toDouble(); val y = from[i].y.toDouble()
            val u = to[i].x.toDouble(); val v = to[i].y.toDouble()
            m[2 * i] = doubleArrayOf(x, y, 1.0, 0.0, 0.0, 0.0, -u * x, -u * y, u)
            m[2 * i + 1] = doubleArrayOf(0.0, 0.0, 0.0, x, y, 1.0, -v * x, -v * y, v)
        }
        for (c in 0 until 8) {
            val p = (c until 8).maxBy { abs(m[it][c]) }
            val t = m[c]; m[c] = m[p]; m[p] = t
            val d = m[c][c]
            require(abs(d) > 1e-12) { "corners are in a line" }
            for (k in c..8) m[c][k] /= d
            for (r in 0 until 8) if (r != c) {
                val f = m[r][c]
                if (f != 0.0) for (k in c..8) m[r][k] -= f * m[c][k]
            }
        }
        return DoubleArray(8) { m[it][8] }
    }

    /**
     * True width/height of a flat rectangle seen in perspective (Zhang and He's whiteboard method).
     * The camera's focal length is worked out from the corners when the tilt allows, else a typical phone value is used.
     */
    fun aspect(q: Quad, w: Int, h: Int): Double {
        fun v(p: Pt) = doubleArrayOf(p.x * w - w / 2.0, p.y * h - h / 2.0, 1.0)
        fun cross(a: DoubleArray, b: DoubleArray) =
            doubleArrayOf(a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0])
        fun dot(a: DoubleArray, b: DoubleArray) = a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
        val m1 = v(q.tl); val m2 = v(q.tr); val m3 = v(q.bl); val m4 = v(q.br)
        val c14 = cross(m1, m4)
        val k2 = dot(c14, m3) / dot(cross(m2, m4), m3)
        val k3 = dot(c14, m2) / dot(cross(m3, m4), m2)
        val n2 = DoubleArray(3) { k2 * m2[it] - m1[it] }
        val n3 = DoubleArray(3) { k3 * m3[it] - m1[it] }
        val diag = hypot(w.toDouble(), h.toDouble())
        var f2 = 0.0
        if (abs(n2[2]) > 0.05 && abs(n3[2]) > 0.05) f2 = -(n2[0] * n3[0] + n2[1] * n3[1]) / (n2[2] * n3[2])
        if (f2 < (0.45 * diag) * (0.45 * diag) || f2 > (2 * diag) * (2 * diag)) f2 = (0.65 * diag) * (0.65 * diag)
        fun len(n: DoubleArray) = sqrt((n[0] * n[0] + n[1] * n[1]) / f2 + n[2] * n[2])
        val r = len(n2) / len(n3)
        return if (r.isFinite() && r in 0.05..20.0) r else 1.0
    }

    /** Cuts the page out and flattens it. */
    fun warp(src: Img, q: Quad, maxSide: Int = 3000): Img {
        val c = q.list.map { Pt(it.x * src.w, it.y * src.h) }
        fun d(a: Pt, b: Pt) = hypot(a.x - b.x, a.y - b.y).toDouble()
        val full = q.distance(Quad.FULL) < 0.004f
        if (full && max(src.w, src.h) <= maxSide) return src
        val ratio = if (full) src.w.toDouble() / src.h else aspect(q, src.w, src.h)
        var oh = max(max(d(c[0], c[3]), d(c[1], c[2])), max(d(c[0], c[1]), d(c[3], c[2])) / ratio)
        var ow = oh * ratio
        val s = min(1.0, maxSide / max(ow, oh))
        ow *= s; oh *= s
        val w = max(16, ow.roundToInt()); val h = max(16, oh.roundToInt())
        val m = homography(listOf(Pt(0f, 0f), Pt(w.toFloat(), 0f), Pt(w.toFloat(), h.toFloat()), Pt(0f, h.toFloat())), c)
        val out = Img(w, h)
        rows(h) { y ->
            val yy = y + 0.5
            for (x in 0 until w) {
                val xx = x + 0.5
                val z = m[6] * xx + m[7] * yy + 1
                out.px[y * w + x] = sample(src, (m[0] * xx + m[1] * yy + m[2]) / z - 0.5, (m[3] * xx + m[4] * yy + m[5]) / z - 0.5)
            }
        }
        return out
    }

    private fun sample(s: Img, x: Double, y: Double): Int {
        val cx = x.coerceIn(0.0, s.w - 1.0); val cy = y.coerceIn(0.0, s.h - 1.0)
        val x0 = cx.toInt(); val y0 = cy.toInt()
        val x1 = min(x0 + 1, s.w - 1); val y1 = min(y0 + 1, s.h - 1)
        val fx = ((cx - x0) * 256).toInt(); val fy = ((cy - y0) * 256).toInt()
        val a = s.px[y0 * s.w + x0]; val b = s.px[y0 * s.w + x1]
        val c = s.px[y1 * s.w + x0]; val d = s.px[y1 * s.w + x1]
        val wa = (256 - fx) * (256 - fy); val wb = fx * (256 - fy); val wc = (256 - fx) * fy; val wd = fx * fy
        fun ch(sh: Int) = ((a shr sh and 255) * wa + (b shr sh and 255) * wb + (c shr sh and 255) * wc + (d shr sh and 255) * wd + 32768) shr 16
        return (255 shl 24) or (ch(16) shl 16) or (ch(8) shl 8) or ch(0)
    }

    /** Turns the picture clockwise by a number of quarter turns. */
    fun rotate(s: Img, quarter: Int): Img {
        val q = ((quarter % 4) + 4) % 4
        if (q == 0) return s
        val out = if (q == 2) Img(s.w, s.h) else Img(s.h, s.w)
        rows(s.h) { y ->
            for (x in 0 until s.w) {
                val i = when (q) {
                    1 -> x * out.w + (s.h - 1 - y)
                    2 -> (s.h - 1 - y) * out.w + (s.w - 1 - x)
                    else -> (s.w - 1 - x) * out.w + y
                }
                out.px[i] = s.px[y * s.w + x]
            }
        }
        return out
    }

    /** Shrinks by averaging whole blocks of pixels. Returns the picture itself if it is already small enough. */
    fun shrink(s: Img, maxSide: Int): Img {
        val big = max(s.w, s.h)
        if (big <= maxSide) return s
        val k = big.toDouble() / maxSide
        val w = max(1, (s.w / k).toInt()); val h = max(1, (s.h / k).toInt())
        val out = Img(w, h)
        rows(h) { y ->
            val y0 = (y * k).toInt(); val y1 = min(s.h, max(y0 + 1, ((y + 1) * k).toInt()))
            for (x in 0 until w) {
                val x0 = (x * k).toInt(); val x1 = min(s.w, max(x0 + 1, ((x + 1) * k).toInt()))
                var r = 0; var g = 0; var b = 0
                for (yy in y0 until y1) for (xx in x0 until x1) {
                    val p = s.px[yy * s.w + xx]
                    r += p shr 16 and 255; g += p shr 8 and 255; b += p and 255
                }
                val n = (y1 - y0) * (x1 - x0)
                out.px[y * w + x] = (255 shl 24) or (r / n shl 16) or (g / n shl 8) or (b / n)
            }
        }
        return out
    }
}
