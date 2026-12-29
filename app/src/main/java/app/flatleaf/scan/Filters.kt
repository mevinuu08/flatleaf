package app.flatleaf.scan

import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

enum class Filter(val label: String) {
    ORIGINAL("Original"), CLEAN("Clean"), SHADOW("No shadows"), GRAY("Gray"), BW("Black & white"), INK("Save ink")
}

/**
 * A drawn line. Points are fractions of the page; width is a fraction of the page's shorter side. A see-through colour is a
 * highlighter, which leaves print dark. Without a width it is a filled box between its first and last point. Lines made
 * together share a `group`: above zero for signatures and erasing, below zero for marks.
 */
data class Stroke(val pts: List<Pt>, val width: Float, val color: Int = 0, val group: Int = 0) {
    val box get() = width == 0f
    fun turned() = copy(pts = pts.map { Pt(1 - it.y, it.x) })
}

object Filters {
    fun apply(src: Img, f: Filter, bright: Float = 0f, contrast: Float = 0f) = adjust(look(src, f), bright, contrast)

    fun look(src: Img, f: Filter): Img = if (f == Filter.ORIGINAL) src else paper(src, f)

    fun adjust(base: Img, bright: Float, contrast: Float): Img {
        if (bright == 0f && contrast == 0f) return base
        val k = if (contrast >= 0) 1 + contrast * 1.2f else 1 + contrast * 0.6f
        val lut = IntArray(256) { ((it - 128) * k + 128 + bright * 80).roundToInt().coerceIn(0, 255) }
        val out = Img(base.w, base.h)
        rows(base.h) { y ->
            for (i in y * base.w until (y + 1) * base.w) {
                val p = base.px[i]
                out.px[i] = (255 shl 24) or (lut[p shr 16 and 255] shl 16) or (lut[p shr 8 and 255] shl 8) or lut[p and 255]
            }
        }
        return out
    }

    /** The colour the bare paper has in each part of the page: a small map, later stretched over the picture. */
    internal class Light(val gw: Int, val gh: Int, val ch: Array<FloatArray>, val white: FloatArray)

    internal fun light(s: Img): Light {
        val cell = max(8, max(s.w, s.h) / 72)
        val gw = max(2, (s.w + cell - 1) / cell); val gh = max(2, (s.h + cell - 1) / cell)
        val ch = Array(3) { FloatArray(gw * gh) }
        val step = max(1, cell / 12)
        rows(gh) { gy ->
            val hist = Array(3) { IntArray(64) }
            for (gx in 0 until gw) {
                hist.forEach { it.fill(0) }
                var n = 0
                val y0 = min(gy * cell, s.h - 1); val x0 = min(gx * cell, s.w - 1)
                for (y in y0 until min(s.h, y0 + cell) step step) for (x in x0 until min(s.w, x0 + cell) step step) {
                    val p = s.px[y * s.w + x]
                    hist[0][p shr 18 and 63]++; hist[1][p shr 10 and 63]++; hist[2][p shr 2 and 63]++; n++
                }
                for (c in 0..2) {
                    var left = max(1, n / 6); var b = 63
                    while (b > 0) { left -= hist[c][b]; if (left <= 0) break; b-- }
                    ch[c][gy * gw + gx] = b * 4 + 2f
                }
            }
        }
        ignorePictures(ch, gw, gh)
        val white = FloatArray(3)
        for (c in 0..2) {
            // Close over print and handwriting, then smooth, so only the lighting is left.
            var g = spread(ch[c], gw, gh, 3, true)
            g = spread(g, gw, gh, 3, false)
            repeat(2) { g = box(g, gw, gh, 2) }
            white[c] = g.sortedArray()[(g.size * 9) / 10]
            // A very dark area is more likely a picture than a shadow: do not bleach it completely.
            for (i in g.indices) g[i] = max(g[i], white[c] * 0.34f)
            ch[c] = g
        }
        return Light(gw, gh, ch, white)
    }

    /** Strongly coloured or near-black cells are pictures, not lighting: give them the light of the paper around them. */
    private fun ignorePictures(ch: Array<FloatArray>, w: Int, h: Int) {
        val lum = FloatArray(w * h) { 0.299f * ch[0][it] + 0.587f * ch[1][it] + 0.114f * ch[2][it] }
        val top = lum.sortedArray()[(lum.size * 9) / 10]
        fun tint(i: Int): Float { val hi = maxOf(ch[0][i], ch[1][i], ch[2][i]); return (hi - minOf(ch[0][i], ch[1][i], ch[2][i])) / hi }
        val usual = FloatArray(lum.size) { tint(it) }.sortedArray()[lum.size / 2]
        var ok = BooleanArray(lum.size) { tint(it) < usual + 0.28f && lum[it] > top * 0.2f }
        // A page that is mostly picture has no paper to learn from.
        if (ok.count { it } < lum.size / 3) return
        while (ok.any { !it }) {
            val next = ok.copyOf()
            for (y in 0 until h) for (x in 0 until w) {
                val i = y * w + x
                if (ok[i]) continue
                var n = 0; val sum = FloatArray(3)
                for (dy in -1..1) for (dx in -1..1) {
                    val xx = x + dx; val yy = y + dy
                    if (xx < 0 || yy < 0 || xx >= w || yy >= h || !ok[yy * w + xx]) continue
                    n++; for (c in 0..2) sum[c] += ch[c][yy * w + xx]
                }
                if (n > 0) { for (c in 0..2) ch[c][i] = sum[c] / n; next[i] = true }
            }
            ok = next
        }
    }

    private fun spread(v: FloatArray, w: Int, h: Int, r: Int, up: Boolean): FloatArray {
        fun pick(a: Float, b: Float) = if (up) max(a, b) else min(a, b)
        val t = FloatArray(v.size); val out = FloatArray(v.size)
        for (y in 0 until h) for (x in 0 until w) {
            var m = v[y * w + x]
            for (d in -r..r) m = pick(m, v[y * w + (x + d).coerceIn(0, w - 1)])
            t[y * w + x] = m
        }
        for (y in 0 until h) for (x in 0 until w) {
            var m = t[y * w + x]
            for (d in -r..r) m = pick(m, t[(y + d).coerceIn(0, h - 1) * w + x])
            out[y * w + x] = m
        }
        return out
    }

    private fun box(v: FloatArray, w: Int, h: Int, r: Int): FloatArray {
        val t = FloatArray(v.size); val out = FloatArray(v.size); val n = 2 * r + 1
        for (y in 0 until h) for (x in 0 until w) { var s = 0f; for (d in -r..r) s += v[y * w + (x + d).coerceIn(0, w - 1)]; t[y * w + x] = s / n }
        for (y in 0 until h) for (x in 0 until w) { var s = 0f; for (d in -r..r) s += t[(y + d).coerceIn(0, h - 1) * w + x]; out[y * w + x] = s / n }
        return out
    }

    private fun smooth(a: Float, b: Float, x: Float): Float { val t = ((x - a) / (b - a)).coerceIn(0f, 1f); return t * t * (3 - 2 * t) }

    private fun paper(s: Img, f: Filter): Img {
        val l = light(s)
        val out = Img(s.w, s.h)
        val lumWhite = 0.299f * l.white[0] + 0.587f * l.white[1] + 0.114f * l.white[2]
        // How bright a pixel is compared with the paper around it (0..1.2) -> output level.
        val clean = FloatArray(1201) { 255 * ((it / 1000f - 0.10f) / 0.80f).coerceIn(0f, 1f).let { t -> t * (0.75f + 0.25f * t) } }
        val gray = FloatArray(1201) { 255 * ((it / 1000f - 0.06f) / 0.86f).coerceIn(0f, 1f) }
        val bw = FloatArray(1201) { 255 * smooth(0.62f, 0.80f, it / 1000f) }
        // Where each column falls on the light map is the same in every row.
        val at = IntArray(s.w); val part = FloatArray(s.w)
        for (x in 0 until s.w) { val fx = ((x + 0.5f) / s.w * l.gw - 0.5f).coerceIn(0f, l.gw - 1f); at[x] = min(fx.toInt(), l.gw - 2); part[x] = fx - at[x] }
        rows(s.h) { y ->
            val fy = ((y + 0.5f) / s.h * l.gh - 0.5f).coerceIn(0f, l.gh - 1f)
            val y0 = min(fy.toInt(), l.gh - 2); val ty = fy - y0
            fun across(g: FloatArray) = FloatArray(l.gw) { g[y0 * l.gw + it] * (1 - ty) + g[(y0 + 1) * l.gw + it] * ty }
            val lr = across(l.ch[0]); val lg = across(l.ch[1]); val lb = across(l.ch[2])
            for (x in 0 until s.w) {
                val x0 = at[x]; val tx = part[x]
                val p = s.px[y * s.w + x]
                val r = (p shr 16 and 255).toFloat(); val g = (p shr 8 and 255).toFloat(); val b = (p and 255).toFloat()
                val br = lr[x0] + (lr[x0 + 1] - lr[x0]) * tx; val bgr = lg[x0] + (lg[x0 + 1] - lg[x0]) * tx; val bb = lb[x0] + (lb[x0 + 1] - lb[x0]) * tx
                var or: Float; var og: Float; var ob: Float
                when (f) {
                    Filter.SHADOW -> {
                        val k = lumWhite / (0.299f * br + 0.587f * bgr + 0.114f * bb)
                        or = r * k; og = g * k; ob = b * k
                    }
                    Filter.CLEAN, Filter.INK -> {
                        or = clean[idx(r / br)]; og = clean[idx(g / bgr)]; ob = clean[idx(b / bb)]
                        val m = 0.299f * or + 0.587f * og + 0.114f * ob
                        or = m + (or - m) * 1.3f; og = m + (og - m) * 1.3f; ob = m + (ob - m) * 1.3f
                        if (f == Filter.INK) { or = 255 - (255 - or) * 0.55f; og = 255 - (255 - og) * 0.55f; ob = 255 - (255 - ob) * 0.55f }
                    }
                    else -> {
                        val t = idx(0.299f * r / br + 0.587f * g / bgr + 0.114f * b / bb)
                        or = if (f == Filter.BW) bw[t] else gray[t]; og = or; ob = or
                    }
                }
                out.px[y * s.w + x] = (255 shl 24) or (c8(or) shl 16) or (c8(og) shl 8) or c8(ob)
            }
        }
        return out
    }

    private fun idx(t: Float) = (t * 1000).toInt().coerceIn(0, 1200)
    private fun c8(v: Float) = (v + 0.5f).toInt().coerceIn(0, 255)

    /**
     * Fills brushed areas from what surrounds them. Works coarse to fine: known pixels are averaged down until every
     * hole has a colour, then stretched back up. Bright pixels count for more, so holes fill with paper, not print.
     */
    fun erase(s: Img, strokes: List<Stroke>): Img {
        if (strokes.isEmpty()) return s
        val hole = BooleanArray(s.w * s.h)
        val short = min(s.w, s.h)
        for (st in strokes) {
            val r = max(1f, st.width * short / 2)
            val p = st.pts.map { Pt(it.x * s.w, it.y * s.h) }
            for (i in p.indices) {
                val a = p[max(0, i - 1)]; val b = p[i]
                for (y in max(0, (min(a.y, b.y) - r).toInt())..min(s.h - 1, (max(a.y, b.y) + r).toInt()))
                    for (x in max(0, (min(a.x, b.x) - r).toInt())..min(s.w - 1, (max(a.x, b.x) + r).toInt())) {
                        val dx = b.x - a.x; val dy = b.y - a.y; val l2 = dx * dx + dy * dy
                        val t = if (l2 == 0f) 0f else (((x - a.x) * dx + (y - a.y) * dy) / l2).coerceIn(0f, 1f)
                        val ex = x - a.x - t * dx; val ey = y - a.y - t * dy
                        if (ex * ex + ey * ey <= r * r) hole[y * s.w + x] = true
                    }
            }
        }
        class Level(val w: Int, val h: Int) { val v = FloatArray(w * h * 4) }
        val levels = ArrayList<Level>()
        // First level is already half size, which keeps memory use low.
        var cur = Level((s.w + 1) / 2, (s.h + 1) / 2)
        // Each row written to is fed by two rows only, so rows can be filled side by side.
        rows(cur.h) { half -> for (y in half * 2..min(s.h - 1, half * 2 + 1)) for (x in 0 until s.w) {
            val i = y * s.w + x
            if (hole[i]) continue
            val p = s.px[i]
            val r = (p shr 16 and 255).toFloat(); val g = (p shr 8 and 255).toFloat(); val b = (p and 255).toFloat()
            val lum = (r + g + b) / 765f
            val k = 0.002f + lum * lum * lum * lum * lum * lum
            val o = (y / 2 * cur.w + x / 2) * 4
            cur.v[o] += r * k; cur.v[o + 1] += g * k; cur.v[o + 2] += b * k; cur.v[o + 3] += k
        } }
        levels += cur
        while (cur.w > 1 || cur.h > 1) {
            val n = Level((cur.w + 1) / 2, (cur.h + 1) / 2)
            val from = cur
            rows(n.h) { half -> for (y in half * 2..min(from.h - 1, half * 2 + 1)) for (x in 0 until from.w) {
                val a = (y * from.w + x) * 4; val o = (y / 2 * n.w + x / 2) * 4
                for (c in 0..3) n.v[o + c] += from.v[a + c]
            } }
            levels += n; cur = n
        }
        fun colour(l: Level, fx: Float, fy: Float, out: FloatArray) {
            val x0 = fx.toInt().coerceIn(0, l.w - 1); val y0 = fy.toInt().coerceIn(0, l.h - 1)
            val x1 = min(x0 + 1, l.w - 1); val y1 = min(y0 + 1, l.h - 1)
            val tx = (fx - x0).coerceIn(0f, 1f); val ty = (fy - y0).coerceIn(0f, 1f)
            for (c in 0..2) {
                fun g(x: Int, y: Int) = l.v[(y * l.w + x) * 4 + c]
                out[c] = (g(x0, y0) * (1 - tx) + g(x1, y0) * tx) * (1 - ty) + (g(x0, y1) * (1 - tx) + g(x1, y1) * tx) * ty
            }
        }
        for (k in levels.indices.reversed()) {
            val l = levels[k]
            rows(l.h) { y -> val tmp = FloatArray(3); for (x in 0 until l.w) {
                val o = (y * l.w + x) * 4
                val wgt = l.v[o + 3]
                if (k == levels.lastIndex) { for (c in 0..2) l.v[o + c] = if (wgt > 0) l.v[o + c] / wgt else 255f; continue }
                colour(levels[k + 1], (x + 0.5f) / 2 - 0.5f, (y + 0.5f) / 2 - 0.5f, tmp)
                // The more trusted bright pixels here, the less is taken from the coarser level.
                val trust = min(1f, wgt / 1.2f)
                for (c in 0..2) l.v[o + c] = if (wgt > 0) l.v[o + c] / wgt * trust + tmp[c] * (1 - trust) else tmp[c]
            } }
        }
        val out = Img(s.w, s.h, s.px.copyOf())
        rows(s.h) { y -> val tmp = FloatArray(3); for (x in 0 until s.w) if (hole[y * s.w + x]) {
            colour(levels[0], (x + 0.5f) / 2 - 0.5f, (y + 0.5f) / 2 - 0.5f, tmp)
            out.px[y * s.w + x] = (255 shl 24) or (c8(tmp[0]) shl 16) or (c8(tmp[1]) shl 8) or c8(tmp[2])
        } }
        return out
    }
}
