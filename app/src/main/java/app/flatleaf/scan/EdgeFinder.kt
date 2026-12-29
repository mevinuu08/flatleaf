package app.flatleaf.scan

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * Finds the page in a photo without a trained model:
 * edges -> straight lines (Hough vote) -> every sensible four-line frame -> the frame best backed by real edges.
 */
object EdgeFinder {
    /** x*cos + y*sin = rho. `frame` marks an edge of the photo itself, for pages that run out of shot. */
    private class Line(val cos: Double, val sin: Double, val rho: Double, val frame: Boolean = false)

    fun find(img: Img): Quad? {
        val s = Geometry.shrink(img, 420)
        val n = s.w * s.h
        return find(s.w, s.h, listOf(16, 8, 0).map { sh -> FloatArray(n) { (s.px[it] shr sh and 255).toFloat() } })
    }

    class Frame(val w: Int, val h: Int, val v: FloatArray)

    /** Brightness of a camera frame, shrunk for speed and turned upright (`rot` is the clockwise turn it needs). */
    fun frame(buf: java.nio.ByteBuffer, row: Int, pixel: Int, left: Int, top: Int, cw: Int, ch: Int, rot: Int): Frame {
        val step = max(1, max(cw, ch) / 240)
        val sw = cw / step; val sh = ch / step
        val w = if (rot % 180 == 0) sw else sh; val h = if (rot % 180 == 0) sh else sw
        val out = FloatArray(w * h)
        for (y in 0 until sh) for (x in 0 until sw) {
            // Average four pixels of each block, which is enough to calm sensor noise.
            var s = 0
            for (k in 0..3) s += buf.get((top + y * step + (k shr 1) * (step / 2)) * row + (left + x * step + (k and 1) * (step / 2)) * pixel).toInt() and 255
            val i = when (rot) { 90 -> x * w + (sh - 1 - y); 180 -> (sh - 1 - y) * w + (sw - 1 - x); 270 -> (sw - 1 - x) * w + y; else -> y * w + x }
            out[i] = s / 4f
        }
        return Frame(w, h, out)
    }

    fun find(f: Frame) = find(f.w, f.h, listOf(f.v))

    fun find(w: Int, h: Int, planes: List<FloatArray>): Quad? {
        if (w < 40 || h < 40) return null
        val gx = FloatArray(w * h); val gy = FloatArray(w * h); val mag = FloatArray(w * h)
        val soft = arrayOfNulls<FloatArray>(planes.size)
        rows(planes.size) { soft[it] = blur(w, h, planes[it]) }
        rows(h) { y -> if (y in 1 until h - 1) for (p in soft) {
            p!!
            for (x in 1 until w - 1) {
                val i = y * w + x
                val dx = (p[i - w + 1] + 2 * p[i + 1] + p[i + w + 1] - p[i - w - 1] - 2 * p[i - 1] - p[i + w - 1]) / 8
                val dy = (p[i + w - 1] + 2 * p[i + w] + p[i + w + 1] - p[i - w - 1] - 2 * p[i - w] - p[i - w + 1]) / 8
                val m = hypot(dx, dy)
                if (m > mag[i]) { mag[i] = m; gx[i] = dx; gy[i] = dy }
            }
        } }
        // Keep only ridge pixels, above a floor that adapts to how busy the picture is.
        val floor = max(1.6f, percentile(mag, 0.80f) * 0.9f)
        val edge = BooleanArray(w * h)
        for (y in 2 until h - 2) for (x in 2 until w - 2) {
            val i = y * w + x
            val m = mag[i]
            if (m < floor) continue
            val ux = gx[i] / m; val uy = gy[i] / m
            val o = (uy.roundToInt()) * w + ux.roundToInt()
            edge[i] = m >= mag[i + o] && m > mag[i - o]
        }

        val lines = hough(w, h, edge, gx, gy, mag)
        // sin large: the line's normal points up/down, so the line runs across the picture.
        val across = lines.filter { abs(it.sin) >= 0.64 }.take(11) + listOf(Line(0.0, 1.0, 0.0, true), Line(0.0, 1.0, h - 1.0, true))
        val down = lines.filter { abs(it.cos) >= 0.64 }.take(11) + listOf(Line(1.0, 0.0, 0.0, true), Line(1.0, 0.0, w - 1.0, true))

        // Every pair of lines across the picture is tried by itself, then the best of the best is taken, first come first.
        val pairs = across.indices.flatMap { a -> (a + 1 until across.size).map { b -> across[a] to across[b] } }
        val found = arrayOfNulls<List<Line>>(pairs.size); val scores = FloatArray(pairs.size)
        rows(pairs.size) { n ->
            val (top, foot) = pairs[n]
            var best: List<Line>? = null
            var bestScore = 0f
            val sup = FloatArray(4)
            for (c in down.indices) for (d in c + 1 until down.size) {
            var frames = 0
            if (top.frame) frames++; if (foot.frame) frames++; if (down[c].frame) frames++; if (down[d].frame) frames++
            if (frames > 1) continue
            val o = order(w, h, top, foot, down[c], down[d]) ?: continue
            val q = corners(o) ?: continue
            if (!sane(q, w, h)) continue
            val area = q.area() / (w * h)
            if (area < 0.10f) continue
            var total = 0f; var low = 1f
            for (i in 0 until 4) {
                sup[i] = if (o[i].frame) 0.35f else support(w, h, edge, gx, gy, mag, q.list[i], q.list[(i + 1) % 4])
                total += sup[i]; if (!o[i].frame) low = minOf(low, sup[i])
            }
            if (low < 0.30f || total / 4 < 0.52f) continue
            var score = (total / 4 * 0.7f + low * 0.3f) * (0.45f + 0.55f * sqrt(area))
            if (score <= bestScore) continue
            // At a true corner both sides stop. If a side carries on, this is a line printed inside the page.
            val c = q.list
            for (i in 0 until 4) if (!o[i].frame) {
                val s = c[i]; val e = c[(i + 1) % 4]
                if (runsOn(w, h, edge, gx, gy, mag, s, e)) score *= 0.85f
                if (runsOn(w, h, edge, gx, gy, mag, e, s)) score *= 0.85f
            }
            if (score > bestScore) { bestScore = score; best = o }
            }
            found[n] = best; scores[n] = bestScore
        }
        var top = -1
        for (n in pairs.indices) if (found[n] != null && (top < 0 || scores[n] > scores[top])) top = n
        val o = found.getOrNull(top) ?: return null
        val first = corners(o)!!.list
        val fine = o.mapIndexed { i, l -> if (l.frame) l else refine(w, h, gx, gy, mag, first[i], first[(i + 1) % 4]) ?: l }
        val q = corners(fine)?.takeIf { sane(it, w, h) } ?: corners(o)!!
        if (onPaper(w, h, planes, edge, mag, q)) return null
        fun n(p: Pt) = Pt(((p.x + 0.5f) / w).coerceIn(0f, 1f), ((p.y + 0.5f) / h).coerceIn(0f, 1f))
        return Quad(n(q.tl), n(q.tr), n(q.br), n(q.bl)).takeIf { it.convex() }
    }

    /**
     * Is this frame only a picture or table printed on a page that fills the photo? Then what lies outside it is
     * as bright as what lies inside, and is itself covered in print. A table top is darker, or plain.
     */
    private fun onPaper(w: Int, h: Int, planes: List<FloatArray>, edge: BooleanArray, mag: FloatArray, q: Quad): Boolean {
        val c = q.list; val gap = max(w, h) * 0.025f
        val inside = IntArray(256); val outside = IntArray(256); var marks = 0
        for (y in 2 until h - 2) for (x in 2 until w - 2) {
            var d = Float.MAX_VALUE
            for (i in 0 until 4) {
                val a = c[i]; val b = c[(i + 1) % 4]
                d = minOf(d, ((b.x - a.x) * (y - a.y) - (b.y - a.y) * (x - a.x)) / hypot(b.x - a.x, b.y - a.y))
            }
            if (d in -gap..gap) continue
            val i = y * w + x
            var l = 0f; for (p in planes) l += p[i]
            val v = (l / planes.size).toInt().coerceIn(0, 255)
            if (d > 0) inside[v]++ else { outside[v]++; if (edge[i] && mag[i] > 7f) marks++ }
        }
        fun paper(hist: IntArray): Int { var left = hist.sum() * 0.15f; for (i in 255 downTo 0) { left -= hist[i]; if (left <= 0) return i }; return 0 }
        val n = outside.sum()
        return n > w * h * 0.03f && marks > n * 0.015f && paper(outside) >= paper(inside) * 0.93f
    }

    private fun blur(w: Int, h: Int, src: FloatArray): FloatArray {
        val t = FloatArray(w * h); val out = FloatArray(w * h)
        for (y in 0 until h) for (x in 0 until w) {
            fun g(d: Int) = src[y * w + (x + d).coerceIn(0, w - 1)]
            t[y * w + x] = (g(-2) + 4 * g(-1) + 6 * g(0) + 4 * g(1) + g(2)) / 16
        }
        for (y in 0 until h) for (x in 0 until w) {
            fun g(d: Int) = t[(y + d).coerceIn(0, h - 1) * w + x]
            out[y * w + x] = (g(-2) + 4 * g(-1) + 6 * g(0) + 4 * g(1) + g(2)) / 16
        }
        return out
    }

    private fun percentile(v: FloatArray, p: Float): Float {
        val hist = IntArray(512)
        for (x in v) hist[(x * 4).toInt().coerceIn(0, 511)]++
        var left = (v.size * p).toInt()
        for (i in hist.indices) { left -= hist[i]; if (left <= 0) return i / 4f }
        return 128f
    }

    private val COS = DoubleArray(180) { cos(it * PI / 180) }
    private val SIN = DoubleArray(180) { sin(it * PI / 180) }

    private fun hough(w: Int, h: Int, edge: BooleanArray, gx: FloatArray, gy: FloatArray, mag: FloatArray): List<Line> {
        val half = hypot(w.toDouble(), h.toDouble()).toInt() + 2
        val nr = 2 * half + 1
        val acc = FloatArray(180 * nr)
        for (y in 0 until h) for (x in 0 until w) {
            val i = y * w + x
            if (!edge[i]) continue
            val t0 = (atan2(gy[i], gx[i]) * 180 / PI).roundToInt()
            val vote = 1f + minOf(mag[i], 24f) / 12f
            for (d in -4..4) {
                val t = ((t0 + d) % 180 + 180) % 180
                acc[t * nr + (x * COS[t] + y * SIN[t]).roundToInt() + half] += vote
            }
        }
        val out = ArrayList<Line>()
        var nAcross = 0; var nDown = 0
        val need = minOf(w, h) * 0.14f
        val gap = max(5, maxOf(w, h) / 60)
        repeat(60) {
            if (nAcross >= 11 && nDown >= 11) return out
            var bi = 0
            for (i in acc.indices) if (acc[i] > acc[bi]) bi = i
            if (acc[bi] < need) return out
            val t = bi / nr; val r = bi % nr - half
            // Skip further lines in a direction that already has plenty, so rows of text cannot crowd out the page sides.
            val isAcross = SIN[t] >= 0.707
            if (if (isAcross) nAcross < 11 else nDown < 11) {
                out += Line(COS[t], SIN[t], r.toDouble())
                if (isAcross) nAcross++ else nDown++
            }
            for (dt in -6..6) {
                var tt = t + dt; var rr = r
                if (tt < 0) { tt += 180; rr = -r } else if (tt >= 180) { tt -= 180; rr = -r }
                for (dr in -gap..gap) {
                    val k = rr + dr + half
                    if (k in 0 until nr) acc[tt * nr + k] = 0f
                }
            }
        }
        return out
    }

    /** Puts four lines in the order top, right, bottom, left. */
    private fun order(w: Int, h: Int, a: Line, b: Line, c: Line, d: Line): List<Line>? {
        fun yAt(l: Line) = (l.rho - l.cos * w / 2) / l.sin
        fun xAt(l: Line) = (l.rho - l.sin * h / 2) / l.cos
        if (abs(yAt(a) - yAt(b)) < h * 0.12 || abs(xAt(c) - xAt(d)) < w * 0.12) return null
        val (top, bottom) = if (yAt(a) < yAt(b)) a to b else b to a
        val (left, right) = if (xAt(c) < xAt(d)) c to d else d to c
        return listOf(top, right, bottom, left)
    }

    private fun cross(a: Line, b: Line): Pt? {
        val det = a.cos * b.sin - a.sin * b.cos
        if (abs(det) < 0.5) return null
        return Pt(((a.rho * b.sin - b.rho * a.sin) / det).toFloat(), ((a.cos * b.rho - b.cos * a.rho) / det).toFloat())
    }

    private fun corners(o: List<Line>): Quad? {
        return Quad(cross(o[3], o[0]) ?: return null, cross(o[0], o[1]) ?: return null, cross(o[1], o[2]) ?: return null, cross(o[2], o[3]) ?: return null)
    }

    private fun sane(q: Quad, w: Int, h: Int): Boolean =
        q.list.all { it.x > -0.04f * w && it.x < 1.04f * w && it.y > -0.04f * h && it.y < 1.04f * h } && q.convex()

    /** Share of a side that has an edge under it, all changing brightness in the same direction. */
    private fun support(w: Int, h: Int, edge: BooleanArray, gx: FloatArray, gy: FloatArray, mag: FloatArray, a: Pt, b: Pt): Float {
        val len = hypot(b.x - a.x, b.y - a.y)
        if (len < 10) return 0f
        val nx = -(b.y - a.y) / len; val ny = (b.x - a.x) / len
        var up = 0; var dn = 0
        val n = 36
        for (k in 0 until n) {
            val t = (k + 0.5f) / n
            val cx = a.x + (b.x - a.x) * t; val cy = a.y + (b.y - a.y) * t
            for (o in OFFSETS) {
                val x = (cx + nx * o).roundToInt(); val y = (cy + ny * o).roundToInt()
                if (x < 0 || y < 0 || x >= w || y >= h) continue
                val i = y * w + x
                if (!edge[i]) continue
                val along = (gx[i] * nx + gy[i] * ny) / mag[i]
                if (along > 0.88f) { up++; break }
                if (along < -0.88f) { dn++; break }
            }
        }
        return max(up, dn) / n.toFloat()
    }

    /** Does the edge from a to b continue past b? */
    private fun runsOn(w: Int, h: Int, edge: BooleanArray, gx: FloatArray, gy: FloatArray, mag: FloatArray, a: Pt, b: Pt): Boolean {
        val len = hypot(b.x - a.x, b.y - a.y); val ux = (b.x - a.x) / len; val uy = (b.y - a.y) / len
        fun at(d: Float) = Pt(b.x + ux * d, b.y + uy * d)
        val end = at(18f)
        if (end.x < 0 || end.y < 0 || end.x >= w || end.y >= h) return false
        return support(w, h, edge, gx, gy, mag, at(4f), end) > 0.7f
    }

    private val OFFSETS = floatArrayOf(0f, 1f, -1f, 2f, -2f)

    /** Refits a side to the strongest edge points near it, for better than one-pixel accuracy. */
    private fun refine(w: Int, h: Int, gx: FloatArray, gy: FloatArray, mag: FloatArray, a: Pt, b: Pt): Line? {
        val len = hypot(b.x - a.x, b.y - a.y)
        val nx = -(b.y - a.y) / len; val ny = (b.x - a.x) / len
        val pts = ArrayList<Pt>()
        val n = len.toInt()
        for (k in 0 until n) {
            val t = 0.04f + 0.92f * k / n
            val cx = a.x + (b.x - a.x) * t; val cy = a.y + (b.y - a.y) * t
            var sw = 0f; var so = 0f
            for (o in -4..4) {
                val x = (cx + nx * o).roundToInt(); val y = (cy + ny * o).roundToInt()
                if (x < 0 || y < 0 || x >= w || y >= h) continue
                val i = y * w + x
                val along = abs(gx[i] * nx + gy[i] * ny)
                if (along > 1.2f && along > 0.85f * mag[i]) { val q = along * along; sw += q; so += q * ((x - cx) * nx + (y - cy) * ny) }
            }
            if (sw > 0) pts += Pt(cx + nx * so / sw, cy + ny * so / sw)
        }
        var use: List<Pt> = pts
        var line: Line? = null
        repeat(3) {
            if (use.size < 12) return line
            val mx = use.sumOf { it.x.toDouble() } / use.size; val my = use.sumOf { it.y.toDouble() } / use.size
            var xx = 0.0; var yy = 0.0; var xy = 0.0
            for (p in use) { val dx = p.x - mx; val dy = p.y - my; xx += dx * dx; yy += dy * dy; xy += dx * dy }
            val dir = 0.5 * atan2(2 * xy, xx - yy)
            val l = Line(-sin(dir), cos(dir), -sin(dir) * mx + cos(dir) * my)
            line = l
            use = pts.filter { abs(it.x * l.cos + it.y * l.sin - l.rho) < 1.2 }
        }
        return line
    }
}
