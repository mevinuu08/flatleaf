package app.flatleaf.scan

import android.util.LruCache
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.GenericShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.PathNode
import androidx.compose.ui.graphics.vector.PathParser
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.*
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import kotlin.math.hypot
import kotlin.math.min

/** Drawn over photos: the page outline and crop handles. */
val Sprout = Color(0xFFC4E59B)
val Soil = Color(0xFF26261A)

private val light = lightColorScheme(
    primary = Color(0xFF3B6A2F), onPrimary = Color(0xFFFBFDF5), secondaryContainer = Color(0xFFC6D8AF), onSecondaryContainer = Color(0xFF24401B),
    tertiary = Color(0xFF9A2C4C), onTertiary = Color(0xFFFFF7F6),
    background = Color(0xFFDCE6CD), onBackground = Soil, surface = Color(0xFFDCE6CD), onSurface = Soil,
    onSurfaceVariant = Color(0xFF515B43), surfaceVariant = Color(0xFFCBD8B9), outline = Color(0xFF7C876B), outlineVariant = Color(0xFFBAC8A7),
    surfaceContainer = Color(0xFFF1F5E8), surfaceContainerLow = Color(0xFFF1F5E8), surfaceContainerHigh = Color(0xFFF1F5E8), surfaceContainerHighest = Color(0xFFDFE8D1), surfaceContainerLowest = Color.White,
)
private val dark = darkColorScheme(
    primary = Color(0xFFA9CE8B), onPrimary = Color(0xFF16290F), secondaryContainer = Color(0xFF3A4A2E), onSecondaryContainer = Color(0xFFDCEBC9),
    tertiary = Color(0xFFE58FA6), onTertiary = Color(0xFF45091D),
    background = Color(0xFF1B1D14), onBackground = Color(0xFFE8EADB), surface = Color(0xFF1B1D14), onSurface = Color(0xFFE8EADB),
    onSurfaceVariant = Color(0xFFB4BAA0), surfaceVariant = Color(0xFF33372A), outline = Color(0xFF8A917A), outlineVariant = Color(0xFF454A39),
    surfaceContainer = Color(0xFF282B1F), surfaceContainerLow = Color(0xFF282B1F), surfaceContainerHigh = Color(0xFF2E3225), surfaceContainerHighest = Color(0xFF3A3F2F), surfaceContainerLowest = Color(0xFF14160F),
)

private val face = FontFamily(Font(R.font.alegreya_regular, FontWeight.Normal), Font(R.font.alegreya_medium, FontWeight.Medium), Font(R.font.alegreya_bold, FontWeight.Bold), Font(R.font.alegreya_extrabold, FontWeight.ExtraBold))

@Composable
fun FlatleafTheme(content: @Composable () -> Unit) {
    fun s(size: Int, line: Int, w: FontWeight = FontWeight.Normal) = TextStyle(fontFamily = face, fontSize = size.sp, lineHeight = line.sp, fontWeight = w)
    val t = Typography(
        headlineLarge = s(38, 42, FontWeight.ExtraBold), headlineSmall = s(27, 31, FontWeight.ExtraBold), titleLarge = s(23, 27, FontWeight.Bold), titleMedium = s(18, 22, FontWeight.Bold), titleSmall = s(16, 20, FontWeight.Bold),
        bodyLarge = s(18, 25), bodyMedium = s(17, 23), bodySmall = s(15, 20), labelLarge = s(18, 22, FontWeight.Bold), labelMedium = s(15, 19, FontWeight.Medium), labelSmall = s(14, 17, FontWeight.Medium),
    )
    MaterialTheme(if (isSystemInDarkTheme()) dark else light, typography = t) {
        CompositionLocalProvider(LocalContentColor provides MaterialTheme.colorScheme.onSurface, content = content)
    }
}

/** A river pebble: rounded, but no two corners alike. Used for everything that can be pressed. */
val Pebble = GenericShape { s, _ ->
    val w = s.width; val h = s.height; val r = min(w, h) / 2
    val a = min(r, w / 2); val b = w - min(r * 1.12f, w / 2)
    moveTo(a, h * .02f)
    quadraticTo((a + b) / 2, -h * .012f, b, h * .015f)
    cubicTo(w - r * .38f, h * .03f, w, h * .19f, w, h * .46f)
    cubicTo(w, h * .8f, w - r * .5f, h * .985f, b - (b - a) * .02f, h * .985f)
    quadraticTo((a + b) / 2, h * 1.012f, a + (b - a) * .03f, h * .98f)
    cubicTo(r * .42f, h * .955f, 0f, h * .83f, 0f, h * .55f)
    cubicTo(0f, h * .23f, r * .44f, h * .035f, a, h * .02f)
    close()
}

/** The panel at the foot of a screen. Its top edge rises and falls like a low hill. */
val Hill = object : Shape {
    override fun createOutline(size: Size, layoutDirection: LayoutDirection, density: Density): Outline {
        val k = min(size.height, 18f * density.density); val w = size.width
        return Outline.Generic(Path().apply {
            moveTo(0f, k * .8f); cubicTo(w * .2f, k * .25f, w * .4f, 0f, w * .6f, k * .08f); cubicTo(w * .78f, k * .16f, w * .9f, k * .55f, w, k * .5f)
            lineTo(w, size.height); lineTo(0f, size.height); close()
        })
    }
}

/** A sheet of paper, cut by hand: its edges bow by a hair. */
val Cut = GenericShape { s, _ ->
    val w = s.width; val h = s.height; val d = min(w, h) * .007f
    moveTo(0f, d); quadraticTo(w * .4f, -d * .6f, w, d * .4f); quadraticTo(w - d * 1.3f, h * .55f, w - d * .2f, h)
    quadraticTo(w * .6f, h - d * 1.3f, d * .3f, h - d * .3f); quadraticTo(d * 1.3f, h * .4f, 0f, d); close()
}

/** Line icons on a 24-unit grid. Straight lines are bent a touch as they are loaded, so they look drawn by hand. */
object Icons {
    private fun bend(l: List<PathNode>): List<PathNode> {
        var x = 0f; var y = 0f; var sx = 0f; var sy = 0f; var side = 1f
        fun line(tx: Float, ty: Float): PathNode {
            val dx = tx - x; val dy = ty - y; val len = hypot(dx, dy); val fx = x; val fy = y
            x = tx; y = ty
            if (len < 3f) return PathNode.LineTo(tx, ty)
            side = -side
            val o = min(len * .055f, .62f) * side
            return PathNode.QuadTo(fx + dx * .45f - dy / len * o * 2, fy + dy * .45f + dx / len * o * 2, tx, ty)
        }
        return l.flatMap { n ->
            when (n) {
                is PathNode.MoveTo -> { x = n.x; y = n.y; sx = x; sy = y; listOf(n) }
                is PathNode.LineTo -> listOf(line(n.x, n.y))
                is PathNode.HorizontalTo -> listOf(line(n.x, y))
                is PathNode.VerticalTo -> listOf(line(x, n.y))
                is PathNode.CurveTo -> { x = n.x3; y = n.y3; listOf(n) }
                is PathNode.QuadTo -> { x = n.x2; y = n.y2; listOf(n) }
                is PathNode.ArcTo -> { x = n.arcStartX; y = n.arcStartY; listOf(n) }
                is PathNode.Close -> listOf(line(sx, sy), n)
                else -> listOf(n)
            }
        }
    }
    private fun of(d: String) = ImageVector.Builder(defaultWidth = 26.dp, defaultHeight = 26.dp, viewportWidth = 24f, viewportHeight = 24f)
        .addPath(bend(PathParser().parsePathString(d).toNodes()), stroke = SolidColor(Color.Black), strokeLineWidth = 1.9f, strokeLineCap = StrokeCap.Round, strokeLineJoin = StrokeJoin.Round).build()
    val Back = of("M19.5,12 H5 M10.5,6 L4.8,12 L10.8,18")
    val Close = of("M6,6 L18,18 M18,6 L6,18")
    val Plus = of("M12,5 V19 M5,12 H19")
    val Camera = of("M3.8,8.2 H7.6 L9.2,5.4 H14.8 L16.4,8.2 H20.2 V18.8 H3.8 Z M15.6,13.2 A3.6,3.6 0 1 1 8.4,13.2 A3.6,3.6 0 1 1 15.6,13.2")
    val Photos = of("M3.8,5.5 H20.2 V18.5 H3.8 Z M4,16 L9,11 L13.2,15.4 L16,12.8 L20,16.4 M16.3,8.8 V8.9")
    val File = of("M6,3.8 H14 L18.5,8.4 V20.2 H6 Z M13.8,4 V8.8 H18.2")
    val Import = of("M4,14.5 V19.5 H20 V14.5 M12,4 V14.5 M7.5,10.3 L12,15 L16.5,10.3")
    val Send = of("M3.8,11.2 L20.4,4 L14.6,20 L11.2,13.2 Z M11.2,13.2 L20,4.4")
    val Search = of("M16.5,10.5 A6,6 0 1 1 4.5,10.5 A6,6 0 1 1 16.5,10.5 M15,15 L20,20")
    val More = of("M6,12 V12.1 M12,12 V12.1 M18,12 V12.1")
    val Trash = of("M4.5,7 H19.5 M9.2,6.8 V4.2 H14.8 V6.8 M6.3,7.2 L7.4,20 H16.6 L17.7,7.2 M10.3,11 V16 M13.7,11 V16")
    val Crop = of("M7,3 V17 H21 M3,7 H17 V21")
    val Filter = of("M12,3.6 C15.4,8 18.4,11 18.4,14.6 A6.4,6.4 0 0 1 5.6,14.6 C5.6,11 8.6,8 12,3.6 M9,15 C9.2,16.6 10.2,17.6 11.8,17.8")
    val Turn = of("M19,12.2 A7,7 0 1 1 16.4,6.6 M17.2,2.8 V7 H13")
    val Erase = of("M9,19 L4,14 L13.5,4.5 L20,11 L12,19 Z M8.7,9.3 L15.2,15.8 M12,19 H20")
    val Sign = of("M3,17 C6,17 9,5 11,5 C13.5,5 8,16 10.5,16 C12.5,16 13,11 14.5,11 C16,11 14.5,16 16.5,16 C18,16 19,15 21,14 M4,20.5 H20")
    val Text = of("M4,6 H20 M4,10.7 H17.5 M4,15.4 H20 M4,20 H12")
    val Settings = of("M4,7 H12 M18,7 H20 M4,17 H6 M12,17 H20 M17.5,7 A2.5,2.5 0 1 1 12.5,7 A2.5,2.5 0 1 1 17.5,7 M11.5,17 A2.5,2.5 0 1 1 6.5,17 A2.5,2.5 0 1 1 11.5,17")
    val Light = of("M13,3 L6,13.5 H11.5 L10.5,21 L18,10 H12.3 Z")
    val Copy = of("M9,9 H19 V20 H9 Z M6,15 H5 V4 H15 V6")
    val Undo = of("M8,5 L4,9 L8,13 M4,9 H14.5 A5,5 0 0 1 14.5,19 H8")
    val Save = of("M12,3.5 V14 M7.8,10 L12,14.4 L16.2,10 M5,19.5 H19")
    val Find = of("M4,9 V4 H9 M15,4 H20 V9 M20,15 V20 H15 M9,20 H4 V15")
    val Check = of("M5,12.5 L10,17.5 L19,7")
    val Pen = of("M4.5,19.5 L5.6,15 L16,4.6 L19.6,8.2 L9.2,18.4 Z")
    val Lock = of("M6,11 H18 V20 H6 Z M8.5,11 V8 A3.5,3.5 0 0 1 15.5,8 V11")
    val Sheet = of("M5,3.8 H19 V20.2 H5 Z M8,7.2 H16 V10.6 H8 Z M8,13.4 H16 V16.8 H8 Z")
    val Mark = of("M8.5,14.5 L16.5,4 L20.5,7 L12.8,17.6 L8,18.8 Z M3.5,20.5 H20.5")
    val Print = of("M7,9 V3.8 H17 V9 M7,17 H4 V9 H20 V17 H17 M7,14 H17 V20.2 H7 Z")
    val Split = of("M4,4 H12 V14 H4 Z M15,12 H20 V20 H12 V17 M15,4.5 H19.5 V9 M19.3,4.7 L15.5,8.5")
    val Merge = of("M4,5 H11 V14 H4 Z M13,10 H20 V19 H13 Z M14,5.5 H17.5 V8 M10,18.5 H6.5 V16")
}

@Composable
fun IconBtn(icon: ImageVector, label: String, tint: Color = LocalContentColor.current, enabled: Boolean = true, onClick: () -> Unit) =
    IconButton(onClick, enabled = enabled) { Icon(icon, label, tint = if (enabled) tint else tint.copy(alpha = 0.35f)) }

/** The one main action of a screen, or a quieter second choice beside it. */
@Composable
fun Press(label: String, modifier: Modifier = Modifier, icon: ImageVector? = null, quiet: Boolean = false, enabled: Boolean = true, busy: Boolean = false, color: Color = MaterialTheme.colorScheme.primary, on: Color = MaterialTheme.colorScheme.onPrimary, onClick: () -> Unit) {
    val c = MaterialTheme.colorScheme
    val back = if (quiet) c.secondaryContainer else color; val fore = if (quiet) c.onSecondaryContainer else on
    Row(modifier.alpha(if (enabled) 1f else .45f).clip(Pebble).background(back).clickable(enabled && !busy, role = Role.Button, onClick = onClick).heightIn(min = 56.dp).padding(horizontal = 14.dp, vertical = 10.dp), Arrangement.Center, Alignment.CenterVertically) {
        if (busy) CircularProgressIndicator(Modifier.size(24.dp), fore, 2.5.dp)
        else { if (icon != null) { Icon(icon, null, tint = fore); Spacer(Modifier.width(9.dp)) }; Text(label, color = fore, style = MaterialTheme.typography.labelLarge, textAlign = TextAlign.Center) }
    }
}

/** A toolbar button with its name under the icon. */
@Composable
fun Tool(icon: ImageVector, label: String, modifier: Modifier = Modifier, enabled: Boolean = true, onClick: () -> Unit) {
    Column(modifier.alpha(if (enabled) 1f else .35f).clip(Pebble).clickable(enabled = enabled, role = Role.Button, onClick = onClick).heightIn(min = 60.dp).padding(horizontal = 4.dp, vertical = 7.dp), Arrangement.Center, Alignment.CenterHorizontally) {
        Icon(icon, null); Spacer(Modifier.height(2.dp)); Text(label, style = MaterialTheme.typography.labelMedium, maxLines = 1)
    }
}

/** Keeps taps on empty parts of a panel from reaching whatever lies behind it. */
fun Modifier.solid() = pointerInput(Unit) { detectTapGestures { } }

/** The panel holding a screen's actions, within reach of a thumb. */
/** A phone on its side: little height to spare. */
@Composable
fun low() = androidx.compose.ui.platform.LocalConfiguration.current.screenHeightDp < 480

@Composable
fun Dock(content: @Composable RowScope.() -> Unit) =
    Row(Modifier.fillMaxWidth().clip(Hill).solid().background(MaterialTheme.colorScheme.surfaceContainer).navigationBarsPadding().padding(start = 14.dp, end = 14.dp, top = if (low()) 14.dp else 24.dp, bottom = if (low()) 6.dp else 10.dp), Arrangement.spacedBy(8.dp), Alignment.CenterVertically, content)

@Composable
fun Choice(label: String, on: Boolean, modifier: Modifier = Modifier, pick: () -> Unit) {
    val c = MaterialTheme.colorScheme
    Box(modifier.clip(Pebble).background(if (on) c.primary else c.secondaryContainer).selectable(on, role = Role.RadioButton, onClick = pick).heightIn(min = 48.dp).padding(horizontal = 16.dp, vertical = 9.dp), Alignment.Center) { Text(label, color = if (on) c.onPrimary else c.onSecondaryContainer, style = MaterialTheme.typography.titleSmall) }
}

/** A small button, the same size as a Choice. */
@Composable
fun Small(label: String, strong: Boolean = false, enabled: Boolean = true, onClick: () -> Unit) {
    val c = MaterialTheme.colorScheme
    Box(Modifier.alpha(if (enabled) 1f else .5f).clip(Pebble).background(if (strong) c.primary else c.secondaryContainer).clickable(enabled, role = Role.Button, onClick = onClick).heightIn(min = 48.dp).padding(horizontal = 18.dp, vertical = 9.dp), Alignment.Center) { Text(label, color = if (strong) c.onPrimary else c.onSecondaryContainer, style = MaterialTheme.typography.titleSmall) }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun Knob(v: Float, label: String, modifier: Modifier = Modifier, range: ClosedFloatingPointRange<Float> = 0f..1f, set: (Float) -> Unit) {
    val c = MaterialTheme.colorScheme
    Slider(v, set, modifier.height(44.dp).semantics { contentDescription = label }, valueRange = range,
        thumb = { Box(Modifier.size(26.dp).clip(Pebble).background(c.primary)) },
        track = {
            Canvas(Modifier.fillMaxWidth().height(10.dp)) {
                val at = (v - range.start) / (range.endInclusive - range.start) * size.width; val y = size.height / 2
                val from = if (range.start < 0) size.width / 2 else 0f
                drawPath(Path().apply { moveTo(0f, y); quadraticTo(size.width * .4f, y + 2.dp.toPx(), size.width, y - 1.dp.toPx()) }, c.outlineVariant, style = androidx.compose.ui.graphics.drawscope.Stroke(5.dp.toPx(), cap = StrokeCap.Round))
                drawLine(c.primary, Offset(from, y), Offset(at, y), 5.dp.toPx(), StrokeCap.Round)
                if (range.start < 0) drawCircle(c.outline, 4.dp.toPx(), Offset(from, y))
            }
        })
}

@Composable
fun Tick(label: String, note: String?, on: Boolean, enabled: Boolean = true, pad: Dp = 0.dp, set: (Boolean) -> Unit) =
    Row(Modifier.fillMaxWidth().toggleable(on, enabled, Role.Switch, onValueChange = set).padding(horizontal = pad, vertical = 11.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) { Text(label, style = MaterialTheme.typography.titleMedium); if (note != null) Text(note, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant) }
        Spacer(Modifier.width(16.dp)); Switch(on, null, enabled = enabled)
    }

private val cache = object : LruCache<String, ImageBitmap>(48 * 1024 * 1024) { override fun sizeOf(k: String, v: ImageBitmap) = v.width * v.height * 4 }

@Composable
fun picture(f: File?, side: Int): ImageBitmap? {
    val key = f?.let { "${it.path}@$side" }
    var last by remember { mutableStateOf(key?.let { cache.get(it) }) }
    LaunchedEffect(key) {
        if (key == null) return@LaunchedEffect
        last = cache.get(key) ?: withContext(Dispatchers.IO) { runCatching { Store.decode(f, side)?.asImageBitmap() }.getOrNull() }?.also { cache.put(key, it) } ?: last
    }
    return last
}

/** The page's own shape, kept within reason so a till receipt still fits on a shelf. */
fun Page?.shape() = if (this == null || rev == 0) .72f else (w.toFloat() / h).coerceIn(.45f, 1.7f)

/** A page as a sheet of paper lying on the desk, as large as fits. `under` more sheets peek out from behind it. */
@Composable
fun Leaf(doc: String, p: Page?, modifier: Modifier = Modifier, under: Int = 0, align: Alignment = Alignment.BottomStart) {
    BoxWithConstraints(modifier, contentAlignment = align) {
        val r = p.shape(); val w = min(maxWidth.value, maxHeight.value * r)
        Box(Modifier.size(w.dp, (w / r).dp)) {
            // The tilt comes from the scan's id, so each stack keeps its own look.
            val seed = doc.hashCode()
            for (i in min(under, 2) downTo 1) Box(Modifier.fillMaxSize().rotate((1.6f + (seed shr (i * 4) and 7) * .22f) * (if ((seed shr i) and 1 == 0) 1 else -1) * (if (i == 2) -1 else 1)).shadow(2.dp, Cut).background(if (i == 2) Color(0xFFE9EBDF) else Color(0xFFF6F7F0)))
            Box(Modifier.fillMaxSize().shadow(3.dp, Cut).background(Color.White), Alignment.Center) {
                val pic = picture(if (p != null && p.rev > 0) Store.thumbFile(doc, p) else null, 520)
                if (pic != null) Image(pic, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop, alignment = Alignment.TopCenter)
                if (p?.failed == true) Text("Could not process", Modifier.padding(8.dp), color = Soil, style = MaterialTheme.typography.labelSmall, textAlign = TextAlign.Center)
                else if (p != null && !p.ready) CircularProgressIndicator(Modifier.size(28.dp), Color(0xFF3B6A2F), 2.5.dp)
            }
        }
    }
}

fun count(n: Int, one: String) = if (n == 1) "1 $one" else "$n ${one}s"

@Composable
fun Ask(title: String, body: String, yes: String, no: () -> Unit, go: () -> Unit) = AlertDialog(
    onDismissRequest = no, title = { Text(title, style = MaterialTheme.typography.titleLarge) }, text = { Text(body, style = MaterialTheme.typography.bodyLarge) },
    confirmButton = { TextButton({ no(); go() }) { Text(yes) } }, dismissButton = { TextButton(no) { Text("Cancel") } })
