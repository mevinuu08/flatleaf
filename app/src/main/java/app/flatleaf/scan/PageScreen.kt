package app.flatleaf.scan

import androidx.compose.foundation.verticalScroll
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.*
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.Stroke as Line
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChanged
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

private enum class Mode { VIEW, LOOK, ERASE, MARK, SIGN }

@Composable
fun PageScreen(nav: Nav, d: Doc, start: String) {
    var mode by remember { mutableStateOf(Mode.VIEW) }
    var zoomed by remember { mutableStateOf(false) }
    val pager = rememberPagerState(d.pages.indexOfFirst { it.id == start }.coerceAtLeast(0)) { d.pages.size }
    BackHandler(mode != Mode.VIEW) { mode = Mode.VIEW }
    val i = pager.currentPage.coerceIn(d.pages.indices); val p = d.pages[i]
    Column(Modifier.fillMaxSize()) {
        when (mode) {
            Mode.LOOK -> LookEditor(d, p) { mode = Mode.VIEW }
            Mode.ERASE -> EraseEditor(d, p) { mode = Mode.VIEW }
            Mode.MARK -> MarkEditor(d, p) { mode = Mode.VIEW }
            Mode.SIGN -> SignEditor(d, p) { mode = Mode.VIEW }
            Mode.VIEW -> {
                Bar(if (d.pages.size == 1) d.title else "${i + 1} of ${d.pages.size}", nav::back) {
                    IconBtn(Icons.Text, "Show the words") { nav.go("text:${d.id}:${p.id}") }
                    IconBtn(Icons.Trash, "Delete page") { if (d.pages.size == 1) nav.home(); Store.deletePages(d.id, listOf(p.id)) }
                }
                HorizontalPager(pager, Modifier.weight(1f).fillMaxWidth(), userScrollEnabled = !zoomed, key = { d.pages.getOrNull(it)?.id ?: it }) { k ->
                    d.pages.getOrNull(k)?.let { Zoom(d, it, k == pager.currentPage, Modifier.fillMaxSize()) { z -> if (k == pager.currentPage) zoomed = z } }
                }
                // Offered only when there is something to take back.
                Row(Modifier.fillMaxWidth(), Arrangement.Center) {
                    if (p.erase.isNotEmpty()) TextButton({ Store.edit(d.id, p.id, true) { q -> q.copy(erase = q.erase.filter { it.group != q.erase.last().group }) } }, enabled = p.ready) { Icon(Icons.Undo, null, Modifier.size(20.dp)); Spacer(Modifier.width(6.dp)); Text("Undo erase") }
                    if (p.ink.isNotEmpty()) TextButton({ Store.edit(d.id, p.id, p.ink.any { it.group == p.ink.last().group && it.box }) { q -> q.copy(ink = q.ink.filter { it.group != q.ink.last().group }) } }, enabled = p.ready) { Icon(Icons.Undo, null, Modifier.size(20.dp)); Spacer(Modifier.width(6.dp)); Text(if (p.ink.last().group < 0) "Undo mark" else "Remove signature") }
                }
                Dock {
                    val m = Modifier.weight(1f)
                    Tool(Icons.Crop, "Crop", m) { nav.go("crop:${d.id}:${p.id}") }
                    Tool(Icons.Filter, "Look", m) { mode = Mode.LOOK }
                    Tool(Icons.Turn, "Turn", m) { Store.turn(d.id, p.id) }
                    Tool(Icons.Erase, "Erase", m) { mode = Mode.ERASE }
                    Tool(Icons.Mark, "Mark", m) { mode = Mode.MARK }
                    Tool(Icons.Sign, "Sign", m) { mode = Mode.SIGN }
                }
            }
        }
    }
}

@Composable
private fun Zoom(d: Doc, p: Page, here: Boolean, modifier: Modifier, zoomed: (Boolean) -> Unit) {
    var scale by remember { mutableFloatStateOf(1f) }
    var off by remember { mutableStateOf(Offset.Zero) }
    val tell by rememberUpdatedState(zoomed)
    fun set(s: Float, o: Offset) { scale = s; off = o; tell(s > 1f) }
    LaunchedEffect(here) { if (!here) { scale = 1f; off = Offset.Zero } else tell(scale > 1f) }
    val pic = picture(if (p.rev > 0) Store.outFile(d.id, p) else null, 2200)
    Box(modifier.clipToBounds().pointerInput(Unit) {
        // One finger on a page at its normal size is left to the pager, which turns to the next page.
        awaitEachGesture {
            awaitFirstDown(false)
            while (true) {
                val e = awaitPointerEvent(); if (e.changes.none { it.pressed }) break
                if (scale <= 1f && e.changes.count { it.pressed } < 2) continue
                val z = e.calculateZoom(); val pan = e.calculatePan(); val c = e.calculateCentroid()
                if (c == Offset.Unspecified || (z == 1f && pan == Offset.Zero)) continue
                val s = (scale * z).coerceIn(1f, 6f); val mid = Offset(size.width / 2f, size.height / 2f)
                val o = (off + mid - c) * (s / scale) + c - mid + pan
                val mx = size.width * (s - 1) / 2; val my = size.height * (s - 1) / 2
                set(s, Offset(o.x.coerceIn(-mx, mx), o.y.coerceIn(-my, my)))
                e.changes.forEach { if (it.positionChanged()) it.consume() }
            }
        }
    }.pointerInput(Unit) { detectTapGestures(onDoubleTap = { if (scale > 1f) set(1f, Offset.Zero) else set(2.5f, Offset.Zero) }) }, contentAlignment = Alignment.Center) {
        if (pic != null) BoxWithConstraints(Modifier.fillMaxSize().padding(horizontal = 22.dp, vertical = 10.dp), Alignment.Center) {
            val k = min(constraints.maxWidth / pic.width.toFloat(), constraints.maxHeight / pic.height.toFloat())
            val den = androidx.compose.ui.platform.LocalDensity.current
            Image(pic, "Scanned page", with(den) { Modifier.size((pic.width * k).toDp(), (pic.height * k).toDp()) }.graphicsLayer { scaleX = scale; scaleY = scale; translationX = off.x; translationY = off.y; shadowElevation = 4.dp.toPx(); shape = RectangleShape }, contentScale = ContentScale.FillBounds)
        }
        if (!p.ready && !p.failed) CircularProgressIndicator()
        if (p.failed) Text("This page could not be cleaned up. Try cropping it again.", Modifier.padding(32.dp))
    }
}

@Composable
private fun EditBar(title: String, cancel: () -> Unit, can: Boolean, undo: (() -> Unit)? = null, apply: () -> Unit) =
    Row(Modifier.fillMaxWidth().statusBarsPadding().padding(6.dp, 6.dp, 14.dp, 6.dp), verticalAlignment = Alignment.CenterVertically) {
        IconBtn(Icons.Close, "Leave without changes", onClick = cancel)
        Text(title, Modifier.weight(1f).padding(start = 4.dp), style = MaterialTheme.typography.titleLarge)
        if (undo != null) IconBtn(Icons.Undo, "Undo", enabled = can, onClick = undo)
        Spacer(Modifier.width(6.dp)); Small("Done", strong = can, enabled = can, onClick = apply)
    }

/** The picture with its controls below, or beside it when the screen is wide and low. */
@Composable
private fun ColumnScope.Split(picture: @Composable (Modifier) -> Unit, controls: @Composable ColumnScope.() -> Unit) {
    val c = androidx.compose.ui.platform.LocalConfiguration.current
    if (c.screenWidthDp > c.screenHeightDp && c.screenHeightDp < 600) Row(Modifier.weight(1f)) {
        picture(Modifier.weight(1f).fillMaxHeight())
        Column(Modifier.width(340.dp).fillMaxHeight().background(MaterialTheme.colorScheme.surfaceContainer).verticalScroll(rememberScrollState()).navigationBarsPadding().padding(vertical = 12.dp), content = controls)
    } else {
        picture(Modifier.weight(1f).fillMaxWidth())
        Column(Modifier.fillMaxWidth().clip(Hill).background(MaterialTheme.colorScheme.surfaceContainer).navigationBarsPadding().padding(top = 26.dp, bottom = 12.dp), content = controls)
    }
}

/** Shows a picture as large as fits and passes on the size it is drawn at. */
@Composable
private fun Fit(pic: ImageBitmap?, modifier: Modifier, over: @Composable BoxScope.(Float, Float) -> Unit) {
    BoxWithConstraints(modifier.padding(14.dp), contentAlignment = Alignment.Center) {
        if (pic == null) { CircularProgressIndicator(); return@BoxWithConstraints }
        val k = min(constraints.maxWidth / pic.width.toFloat(), constraints.maxHeight / pic.height.toFloat())
        val w = pic.width * k; val h = pic.height * k
        val den = androidx.compose.ui.platform.LocalDensity.current
        Box(with(den) { Modifier.size(w.toDp(), h.toDp()) }) { Image(pic, null, Modifier.fillMaxSize(), contentScale = ContentScale.FillBounds); over(w, h) }
    }
}

@Composable
private fun ColumnScope.LookEditor(d: Doc, p: Page, close: () -> Unit) {
    var f by remember { mutableStateOf(p.filter) }
    var br by remember { mutableFloatStateOf(p.bright) }
    var co by remember { mutableFloatStateOf(p.contrast) }
    var all by remember { mutableStateOf(false) }
    var base by remember { mutableStateOf<Img?>(null) }
    var pic by remember { mutableStateOf<ImageBitmap?>(null) }
    var minis by remember { mutableStateOf<Map<Filter, ImageBitmap>>(emptyMap()) }
    LaunchedEffect(Unit) {
        val b = Store.preview(d.id, p, 1000); base = b
        minis = withContext(Dispatchers.Default) { val s = Geometry.shrink(b, 260); Filter.entries.associateWith { Store.bitmap(Filters.apply(s, it)).asImageBitmap() } }
    }
    LaunchedEffect(Unit) {
        // The look is worked out once; moving a slider only changes its brightness and contrast.
        var made: Pair<Filter, Img>? = null
        snapshotFlow { listOf(base, f, br, co) }.collectLatest { val b = base ?: return@collectLatest; val look = f; val x = br; val y = co
            val l = made?.takeIf { it.first == look }?.second ?: withContext(Dispatchers.Default) { Filters.look(b, look) }.also { made = look to it }
            pic = withContext(Dispatchers.Default) { Store.bitmap(Filters.adjust(l, x, y)).also { android.graphics.Canvas(it).ink(p.ink, it.width, it.height) }.asImageBitmap() } }
    }
    EditBar("Look", close, all || f != p.filter || br != p.bright || co != p.contrast) {
        (if (all) d.pages.map { it.id } else listOf(p.id)).forEach { id -> Store.edit(d.id, id, false) { it.copy(filter = f, bright = br, contrast = co) } }; close()
    }
    Split({ Fit(pic, it) { _, _ -> } }) {
        Row(Modifier.horizontalScroll(rememberScrollState()).padding(start = 16.dp, end = 16.dp, top = 8.dp), Arrangement.spacedBy(10.dp)) {
            Filter.entries.forEach { o ->
                Column(Modifier.width(76.dp).clickable { f = o }.semantics { selected = f == o }, horizontalAlignment = Alignment.CenterHorizontally) {
                    Box(Modifier.graphicsLayer { if (f == o) { translationY = -5.dp.toPx(); rotationZ = -2f } }.size(64.dp, 82.dp).shadow(if (f == o) 5.dp else 1.dp, Cut).background(MaterialTheme.colorScheme.surfaceVariant)) {
                        minis[o]?.let { Image(it, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop, alignment = Alignment.TopCenter) }
                    }
                    Text(o.label, Modifier.padding(top = 5.dp), style = MaterialTheme.typography.labelSmall, fontWeight = if (f == o) androidx.compose.ui.text.font.FontWeight.ExtraBold else null, color = if (f == o) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurface, maxLines = 2, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
                }
            }
        }
        for ((name, v, set) in listOf<Triple<String, Float, (Float) -> Unit>>(Triple("Brightness", br) { br = it }, Triple("Contrast", co) { co = it }))
            Row(Modifier.padding(horizontal = 20.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(name, Modifier.width(92.dp), style = MaterialTheme.typography.labelMedium)
                Knob(v, name, Modifier.weight(1f), -1f..1f) { set(if (it in -0.05f..0.05f) 0f else it) }
            }
        if (d.pages.size > 1) Tick("Same for all ${d.pages.size} pages", null, all, pad = 20.dp) { all = it }
    }
}

@Composable
private fun ColumnScope.EraseEditor(d: Doc, p: Page, close: () -> Unit) {
    var size by remember { mutableFloatStateOf(0.045f) }
    val done = remember { mutableStateListOf<Stroke>() }
    val now = remember { mutableStateListOf<Pt>() }
    val group = remember { (p.erase.maxOfOrNull { it.group } ?: 0) + 1 }
    var base by remember { mutableStateOf<Img?>(null) }
    var pic by remember { mutableStateOf<ImageBitmap?>(null) }
    var shown by remember { mutableIntStateOf(0) }
    LaunchedEffect(Unit) { base = Store.preview(d.id, p, 1400) }
    // Always redraws from the newest strokes; an older, slower redraw is dropped.
    LaunchedEffect(Unit) {
        snapshotFlow { base to done.toList() }.collectLatest { (b, l) -> if (b == null) return@collectLatest
            pic = withContext(Dispatchers.Default) { Store.bitmap(Filters.apply(Filters.erase(b, l), p.filter, p.bright, p.contrast)).also { android.graphics.Canvas(it).ink(p.ink, it.width, it.height) }.asImageBitmap() }; shown = l.size }
    }
    EditBar("Erase", close, done.isNotEmpty(), { done.removeAt(done.lastIndex) }) {
        val l = done.toList(); Store.edit(d.id, p.id, true) { it.copy(erase = it.erase + l) }; close()
    }
    Split({ m -> Fit(pic, m) { w, h ->
        Canvas(Modifier.fillMaxSize().semantics { contentDescription = "Brush over what you want to remove" }.pointerInput(w, h) {
            awaitEachGesture {
                val a = awaitFirstDown(); a.consume(); now.clear(); now += Pt(a.position.x / w, a.position.y / h)
                while (true) { val e = awaitPointerEvent().changes.first(); if (!e.pressed) break; if (e.positionChanged()) { now += Pt(e.position.x / w, e.position.y / h); e.consume() } }
                val s = Stroke(now.toList(), size, group = group)
                done += s; now.clear()
            }
        }) {
            // The stroke being drawn, and any whose result is not on screen yet.
            for (s in done.drop(shown) + Stroke(now.toList(), size)) if (s.pts.isNotEmpty()) {
                val path = Path().apply { s.pts.forEachIndexed { i, q -> if (i == 0) moveTo(q.x * w, q.y * h) else lineTo(q.x * w, q.y * h) }; if (s.pts.size == 1) lineTo(s.pts[0].x * w + 0.1f, s.pts[0].y * h) }
                drawPath(path, Color(0x99B0405F), style = Line(s.width * min(w, h), cap = StrokeCap.Round, join = StrokeJoin.Round))
            }
        }
    } }) { Column(Modifier.padding(horizontal = 20.dp)) {
        Text("Rub over a stain, a hole or handwriting. Clean paper takes its place.", style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Row(verticalAlignment = Alignment.CenterVertically) { Text("Brush size", Modifier.width(92.dp), style = MaterialTheme.typography.labelMedium); Knob(size, "Brush size", Modifier.weight(1f), 0.01f..0.14f) { size = it } }
    } }
}

private enum class Pen(val label: String, val note: String, val colors: List<Pair<Int, String>>) {
    HIGHLIGHT("Highlight", "Draw along a line of print. It straightens itself.", listOf(0x80FFE14D.toInt() to "Yellow", 0x80B4EB82.toInt() to "Green", 0x80FFB3CC.toInt() to "Pink")),
    PEN("Pen", "Write or draw with your finger.", Inks),
    HIDE("Black out", "Drag a box over what nobody should see. What you send won't have it, but the photo kept in the app does.", emptyList()),
}

@Composable
private fun ColumnScope.MarkEditor(d: Doc, p: Page, close: () -> Unit) {
    var pen by remember { mutableStateOf(Pen.HIGHLIGHT) }
    var tint by remember { mutableIntStateOf(0) }
    var thick by remember { mutableFloatStateOf(1f) }
    val done = remember { mutableStateListOf<Stroke>() }
    var now by remember { mutableStateOf<Stroke?>(null) }
    val group = remember { min(0, p.ink.minOfOrNull { it.group } ?: 0) - 1 }
    val pic = picture(if (p.rev > 0) Store.outFile(d.id, p) else null, 1400)
    EditBar("Mark", close, done.isNotEmpty() && p.ready, { done.removeAt(done.lastIndex) }) {
        // What is under a box must also go from the words that can be searched, so the page is read again.
        val l = done.toList(); Store.edit(d.id, p.id, l.any { it.box }) { it.copy(ink = it.ink + l) }; close()
    }
    Split({ m -> Fit(pic, m) { w, h ->
        Canvas(Modifier.fillMaxSize().semantics { contentDescription = "Draw on the page" }.pointerInput(w, h) {
            awaitEachGesture {
                val a = awaitFirstDown(); a.consume()
                fun at(o: Offset) = Pt((o.x / w).coerceIn(0f, 1f), (o.y / h).coerceIn(0f, 1f))
                val wide = when (pen) { Pen.HIGHLIGHT -> .032f * thick; Pen.PEN -> .006f * thick; Pen.HIDE -> 0f }
                val color = pen.colors.getOrNull(tint)?.first ?: 0xFF14171A.toInt()
                var s = Stroke(listOf(at(a.position)), wide, color, group); now = s
                while (true) { val e = awaitPointerEvent().changes.first(); if (!e.pressed) break; if (e.positionChanged()) { s = s.copy(pts = if (s.box) listOf(s.pts[0], at(e.position)) else s.pts + at(e.position)); now = s; e.consume() } }
                now = null
                if (s.box) { val b = s.pts.last(); if (kotlin.math.abs(b.x - s.pts[0].x) * w < 6 || kotlin.math.abs(b.y - s.pts[0].y) * h < 6) return@awaitEachGesture }
                done += if (pen == Pen.HIGHLIGHT) s.level(h / min(w, h)) else s
            }
        }) { drawIntoCanvas { it.nativeCanvas.ink(done + listOfNotNull(now), w.toInt(), h.toInt()) } }
    } }) { Column(Modifier.padding(horizontal = 20.dp)) {
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) { Pen.entries.forEach { o -> Choice(o.label, pen == o) { pen = o; tint = 0 } } }
        Text(pen.note, Modifier.padding(top = 10.dp), minLines = 2, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        // The same height for every pen, so that the page stays put while switching.
        if (pen == Pen.HIDE) Spacer(Modifier.height(44.dp)) else Row(verticalAlignment = Alignment.CenterVertically) {
            Knob(thick, "Thickness", Modifier.weight(1f), .4f..2.6f) { thick = it }
            pen.colors.forEachIndexed { i, (c, n) -> Dab(c, "$n ${if (pen == Pen.PEN) "ink" else "highlighter"}", tint == i) { tint = i } }
        }
    } }
}

/** A highlighter stroke that hardly rises or falls is laid straight along the line of print. `tall` is the page's height in units of its shorter side. */
fun Stroke.level(tall: Float): Stroke {
    val y0 = pts.minOf { it.y }; val y1 = pts.maxOf { it.y }
    if (pts.size < 2 || (y1 - y0) * tall > width * 1.2f) return this
    val y = (y0 + y1) / 2
    return copy(pts = listOf(Pt(pts.minOf { it.x }, y), Pt(pts.maxOf { it.x }, y)))
}

/** A colour to pick. */
@Composable
private fun Dab(c: Int, name: String, on: Boolean, pick: () -> Unit) =
    Box(Modifier.padding(start = 4.dp).size(44.dp).clip(Pebble).clickable(onClick = pick).semantics { contentDescription = name; selected = on }, Alignment.Center) { Box(Modifier.size(if (on) 32.dp else 22.dp).clip(Pebble).background(Color(c or (255 shl 24))).border(2.dp, MaterialTheme.colorScheme.surfaceVariant, Pebble)) }

private val Inks = listOf(0xFF14171A.toInt() to "Black", 0xFF1B3A9C.toInt() to "Blue", 0xFFB3261E.toInt() to "Red")

@Composable
private fun ColumnScope.SignEditor(d: Doc, p: Page, close: () -> Unit) {
    var drawing by remember { mutableStateOf(Store.signatures.isEmpty()) }
    var sig by remember { mutableStateOf(Store.signatures.lastOrNull()) }
    var color by remember { mutableIntStateOf(Inks[0].first) }
    var at by remember { mutableStateOf(Offset(0.66f, 0.82f)) }
    var wide by remember { mutableFloatStateOf(0.34f) }
    if (drawing) { SignPad({ if (sig == null) close() else drawing = false }) { s -> Store.keepSignatures((Store.signatures + listOf(s)).takeLast(5)); sig = s; drawing = false }; return }
    val pic = picture(if (p.rev > 0) Store.outFile(d.id, p) else null, 1400)
    // Signature points are stored in units of its own width, so only position and width are needed to place it.
    fun placed(w: Float, h: Float): List<Stroke> = sig.orEmpty().map { s ->
        Stroke(s.pts.map { Pt(at.x + (it.x - 0.5f) * wide, at.y + it.y * wide * w / h) }, s.width * wide * w / min(w, h), color, max(0, p.ink.maxOfOrNull { it.group } ?: 0) + 1)
    }
    EditBar("Sign", close, pic != null && sig != null) { val s = placed(pic!!.width.toFloat(), pic.height.toFloat()); Store.edit(d.id, p.id, false) { it.copy(ink = it.ink + s) }; close() }
    Split({ m -> Fit(pic, m) { w, h ->
        Canvas(Modifier.fillMaxSize().pointerInput(w, h) {
            detectTransformGestures { _, pan, z, _ -> wide = (wide * z).coerceIn(0.08f, 0.95f); at = Offset((at.x + pan.x / w).coerceIn(0f, 1f), (at.y + pan.y / h).coerceIn(0f, 1f)) }
        }) {
            val l = placed(w, h)
            drawIntoCanvas { it.nativeCanvas.ink(l, w.toInt(), h.toInt()) }
            val tall = sig.orEmpty().flatMap { it.pts }.maxOfOrNull { kotlin.math.abs(it.y) } ?: 0f
            val pad = 10.dp.toPx()
            drawRoundRect(Color(0xFF3B6A2F), Offset((at.x - wide / 2) * w - pad, at.y * h - tall * wide * w - pad), Size(wide * w + 2 * pad, 2 * tall * wide * w + 2 * pad), androidx.compose.ui.geometry.CornerRadius(8.dp.toPx()), style = Line(1.5.dp.toPx(), pathEffect = PathEffect.dashPathEffect(floatArrayOf(14f, 10f))))
        }
    } }) { Column(Modifier.padding(horizontal = 20.dp)) {
        Row(Modifier.horizontalScroll(rememberScrollState()), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
            Store.signatures.forEachIndexed { i, s ->
                Canvas(Modifier.size(92.dp, 48.dp).clip(Pebble).background(Color.White).border(if (s == sig) 3.dp else 1.dp, if (s == sig) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outlineVariant, Pebble).clickable { sig = s }.semantics { contentDescription = "Signature ${i + 1}"; selected = s == sig }) {
                    val k = min(size.width * 0.8f, size.height * 0.4f / max(0.05f, s.flatMap { it.pts }.maxOf { kotlin.math.abs(it.y) }))
                    drawIntoCanvas { c -> c.nativeCanvas.ink(s.map { st -> Stroke(st.pts.map { Pt(0.5f + (it.x - 0.5f) * k / size.width, 0.5f + it.y * k / size.height) }, st.width * k / size.height, color) }, size.width.toInt(), size.height.toInt()) }
                }
            }
            Small("Write a new one") { drawing = true }
        }
        Row(verticalAlignment = Alignment.CenterVertically) {
            Knob(wide, "Signature size", Modifier.weight(1f), 0.08f..0.95f) { wide = it }
            Inks.forEach { (c, n) -> Dab(c, "$n ink", color == c) { color = c } }
        }
        Text("Drag it into place. Pinch or slide to change its size.", style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
    } }
}

@Composable
private fun ColumnScope.SignPad(cancel: () -> Unit, done: (List<Stroke>) -> Unit) {
    val lines = remember { mutableStateListOf<List<Offset>>() }
    var now by remember { mutableStateOf<List<Offset>>(emptyList()) }
    EditBar("Sign with your finger", cancel, lines.isNotEmpty(), { lines.removeAt(lines.lastIndex) }) {
        val all = lines.flatten(); val x0 = all.minOf { it.x }; val y0 = all.minOf { it.y }; val y1 = all.maxOf { it.y }
        val w = max(all.maxOf { it.x } - x0, (y1 - y0) * 0.5f).coerceAtLeast(20f)
        done(lines.map { l -> Stroke(l.map { Pt((it.x - x0) / w, (it.y - (y0 + y1) / 2) / w) }, 0.016f) })
    }
    Box(Modifier.weight(1f).fillMaxWidth().navigationBarsPadding().padding(16.dp)) {
        Canvas(Modifier.fillMaxWidth().fillMaxHeight(0.62f).align(Alignment.Center).shadow(3.dp, Cut).background(Color.White).semantics { contentDescription = "Signature area" }.pointerInput(Unit) {
            awaitEachGesture {
                val a = awaitFirstDown(); a.consume(); now = listOf(a.position)
                while (true) { val e = awaitPointerEvent().changes.first(); if (!e.pressed) break; if (e.positionChanged()) { now = now + e.position; e.consume() } }
                lines += now; now = emptyList()
            }
        }) {
            drawPath(Path().apply { moveTo(size.width * .08f, size.height * .7f); quadraticTo(size.width * .5f, size.height * .72f, size.width * .92f, size.height * .695f) }, Color(0xFFB9C6A6), style = Line(1.6.dp.toPx(), cap = StrokeCap.Round))
            for (l in lines + listOf(now)) if (l.isNotEmpty()) drawPath(Path().apply { l.forEachIndexed { i, o -> if (i == 0) moveTo(o.x, o.y) else lineTo(o.x, o.y) }; lineTo(l.last().x + 0.1f, l.last().y) }, Color(0xFF14171A), style = Line(4.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round))
        }
    }
}

@Composable
fun CropScreen(nav: Nav, d: Doc, p: Page) {
    val scope = rememberCoroutineScope()
    val pic = picture(Store.srcFile(d.id, p.id), 1600)
    var q by remember { mutableStateOf(p.quad) }
    var held by remember { mutableIntStateOf(-1) }
    var warn by remember { mutableStateOf(false) }
    fun apply() { Store.edit(d.id, p.id, true) { it.copy(quad = q, erase = emptyList(), ink = emptyList()) }; nav.back() }
    Column(Modifier.fillMaxSize()) {
        EditBar("Crop", nav::back, q != p.quad || p.failed) { if (p.erase.isNotEmpty() || p.ink.isNotEmpty()) warn = true else apply() }
        Fit(pic, Modifier.weight(1f).fillMaxWidth()) { w, h ->
            Canvas(Modifier.fillMaxSize().semantics { contentDescription = "Drag the corners onto the page corners" }.pointerInput(w, h) {
                // Handles 0-3 are corners; 4-7 are the middles of the sides and move both of their corners.
                awaitEachGesture {
                    val a = awaitFirstDown(); val c = q.list
                    val spots = c + c.indices.map { Pt((c[it].x + c[(it + 1) % 4].x) / 2, (c[it].y + c[(it + 1) % 4].y) / 2) }
                    fun far(i: Int) = hypot(spots[i].x * w - a.position.x, spots[i].y * h - a.position.y) * (if (i < 4) 0.8f else 1f)
                    val k = spots.indices.minBy { far(it) }
                    if (far(k) > 44.dp.toPx()) return@awaitEachGesture
                    a.consume(); held = k
                    var last = a.position
                    while (true) {
                        val e = awaitPointerEvent().changes.first(); if (!e.pressed) break
                        val dx = (e.position.x - last.x) / w; val dy = (e.position.y - last.y) / h; last = e.position; e.consume()
                        fun mv(o: Pt) = Pt((o.x + dx).coerceIn(0f, 1f), (o.y + dy).coerceIn(0f, 1f))
                        var n = q
                        for (i in if (k < 4) listOf(k) else listOf(k - 4, (k - 3) % 4)) n = n.with(i, mv(n.list[i]))
                        if (n.convex() && n.area() > 0.004f) q = n
                    }
                    held = -1
                }
            }) {
                val c = q.list.map { Offset(it.x * w, it.y * h) }
                val page = Path().apply { c.forEachIndexed { i, o -> if (i == 0) moveTo(o.x, o.y) else lineTo(o.x, o.y) }; close() }
                clipPath(page, ClipOp.Difference) { drawRect(Color.Black.copy(alpha = 0.5f)) }
                drawPath(page, Sprout, style = Line(2.5.dp.toPx()))
                c.indices.forEach { i ->
                    val m = (c[i] + c[(i + 1) % 4]) / 2f
                    drawCircle(Soil, 7.dp.toPx(), m); drawCircle(Sprout, 5.dp.toPx(), m)
                    drawCircle(Soil, 12.dp.toPx(), c[i]); drawCircle(Sprout, 9.5.dp.toPx(), c[i])
                }
                if (held in 0..3 && pic != null) {
                    // Magnifier in the opposite top corner, so a finger never covers the spot being placed.
                    val r = 58.dp.toPx(); val at = q.list[held]
                    val mid = Offset(if (at.x < 0.5f) w - r - 6.dp.toPx() else r + 6.dp.toPx(), r + 6.dp.toPx())
                    val see = pic.width * 0.07f; val k = r / see
                    clipPath(Path().apply { addOval(androidx.compose.ui.geometry.Rect(mid, r)) }) {
                        drawRect(Color.Black, Offset(mid.x - r, mid.y - r), Size(2 * r, 2 * r))
                        drawImage(pic, IntOffset.Zero, IntSize(pic.width, pic.height), IntOffset((mid.x - at.x * pic.width * k).roundToInt(), (mid.y - at.y * pic.height * k).roundToInt()), IntSize((pic.width * k).roundToInt(), (pic.height * k).roundToInt()))
                        for (j in listOf((held + 1) % 4, (held + 3) % 4)) { val o = q.list[j]; drawLine(Sprout, mid, Offset(mid.x + (o.x - at.x) * pic.width * k, mid.y + (o.y - at.y) * pic.height * k), 2.dp.toPx()) }
                    }
                    drawCircle(Sprout, r, mid, style = Line(3.dp.toPx()))
                }
            }
        }
        Dock {
            Tool(Icons.Find, "Find the page", Modifier.weight(1f), enabled = pic != null) {
                scope.launch { val f = withContext(Dispatchers.Default) { EdgeFinder.find(Store.img(pic!!.asAndroidBitmap())) }; if (f == null) Store.message = "Couldn't make out the page. Drag the corners onto it." else q = f.trimmed() }
            }
            Tool(Icons.Photos, "Whole photo", Modifier.weight(1f)) { q = Quad.FULL }
        }
    }
    if (warn) Ask("Change the crop?", "What you erased, marked, blacked out or signed on this page will be undone, because it would no longer line up.", "Change crop", { warn = false }, ::apply)
}
