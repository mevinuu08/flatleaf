package app.flatleaf.scan

import android.app.KeyguardManager
import android.text.format.DateUtils
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.grid.*
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.Stroke as Line
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp

class Importer(val photos: () -> Unit, val files: () -> Unit)

/** The two ways to bring pages in. `into` adds to an existing scan. */
@Composable
fun rememberImporter(into: String?, done: (String) -> Unit): Importer {
    val photos = rememberLauncherForActivityResult(ActivityResultContracts.PickMultipleVisualMedia(50)) { if (it.isNotEmpty()) done(Store.import(it, into)) }
    val files = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { if (it.isNotEmpty()) done(Store.import(it, into)) }
    return Importer({ photos.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)) }, { files.launch(arrayOf("application/pdf", "image/*")) })
}

@Composable
fun HomeScreen(nav: Nav) {
    var query by rememberSaveable { mutableStateOf("") }
    var picked by remember { mutableStateOf(emptySet<String>()) }
    var importing by remember { mutableStateOf(false) }
    val bring = rememberImporter(null) { nav.go("doc:$it") }
    picked = picked.filter { Store.doc(it) != null }.toSet()
    BackHandler(importing) { importing = false }
    BackHandler(picked.isNotEmpty()) { picked = emptySet() }
    val q = query.trim()
    val all = Store.docs.toList()
    val shown = remember(q, all) { all.filter { d -> q.isEmpty() || d.title.contains(q, true) || d.pages.any { it.text?.contains(q, true) == true } }.sortedByDescending { it.modified } }
    val c = MaterialTheme.colorScheme
    val low = low()

    Box(Modifier.fillMaxSize()) {
        Column(Modifier.fillMaxSize().statusBarsPadding()) {
            Row(Modifier.fillMaxWidth().padding(start = if (picked.isEmpty()) 22.dp else 8.dp, end = 10.dp, top = if (low) 4.dp else 14.dp), verticalAlignment = Alignment.CenterVertically) {
                if (picked.isEmpty()) {
                    Text("Flatleaf", (if (low) Modifier else Modifier.weight(1f)).semantics { heading() }, style = MaterialTheme.typography.headlineLarge)
                    if (low) { if (Store.docs.isEmpty()) Spacer(Modifier.weight(1f)) else SearchLine(query, Modifier.padding(horizontal = 26.dp).weight(1f)) { query = it } }
                    IconBtn(Icons.Settings, "Settings") { nav.go("settings") }
                } else {
                    IconBtn(Icons.Close, "Stop selecting") { picked = emptySet() }
                    Text("${picked.size} picked", Modifier.weight(1f).padding(start = 4.dp), style = MaterialTheme.typography.headlineLarge)
                }
            }
            if (!low && Store.docs.isNotEmpty()) SearchLine(query, Modifier.padding(horizontal = 22.dp, vertical = 4.dp).fillMaxWidth()) { query = it }
            Box(Modifier.weight(1f).fillMaxWidth().imePadding()) {
                if (Store.docs.isEmpty()) Empty(Modifier.align(Alignment.Center).padding(bottom = if (low) 76.dp else 90.dp))
                else if (shown.isEmpty()) Text("None of your scans say “$q”.", Modifier.align(Alignment.TopCenter).padding(32.dp), textAlign = TextAlign.Center, style = MaterialTheme.typography.bodyLarge, color = c.onSurfaceVariant)
                else LazyVerticalGrid(GridCells.Adaptive(132.dp), Modifier.fillMaxSize(), contentPadding = PaddingValues(22.dp, 14.dp, 22.dp, 150.dp), horizontalArrangement = Arrangement.spacedBy(26.dp), verticalArrangement = Arrangement.spacedBy(24.dp)) {
                    items(shown, key = { it.id }) { d ->
                        val on = d.id in picked
                        fun flip() { picked = if (on) picked - d.id else picked + d.id; importing = false }
                        Column(Modifier.animateItem().combinedClickable(onLongClick = { flip() }, onLongClickLabel = "Select") { if (picked.isEmpty()) nav.go("doc:${d.id}") else flip() }.semantics(true) { selected = on }) {
                            Box(Modifier.fillMaxWidth().height(if (low) 124.dp else 182.dp)) {
                                Leaf(d.id, d.pages.firstOrNull(), Modifier.fillMaxSize().padding(top = 8.dp, start = 4.dp, end = 4.dp), under = d.pages.size - 1)
                                if (on) Ticked(Modifier.align(Alignment.BottomEnd))
                            }
                            Spacer(Modifier.height(11.dp))
                            Text(d.title, style = MaterialTheme.typography.titleMedium, maxLines = 2, overflow = TextOverflow.Ellipsis)
                            Text("${count(d.pages.size, "page")}, ${ago(d.modified)}", style = MaterialTheme.typography.bodySmall, color = c.onSurfaceVariant)
                            if (q.isNotEmpty()) remember(d, q) { hit(d, q) }?.let { (a, b, e) ->
                                Text(buildAnnotatedString { append(a); withStyle(SpanStyle(fontWeight = FontWeight.Bold, color = c.onSurface, background = c.secondaryContainer)) { append(b) }; append(e) }, style = MaterialTheme.typography.bodySmall, maxLines = 3, color = c.onSurfaceVariant)
                            }
                        }
                    }
                }
            }
        }
        Box(Modifier.align(Alignment.BottomCenter)) {
            if (picked.isNotEmpty()) Dock {
                Tool(Icons.Merge, "Combine", Modifier.weight(1f), enabled = picked.size > 1) { val o = Store.docs.filter { it.id in picked }.sortedBy { it.created }.map { it.id }; picked = emptySet(); Store.merge(o) }
                Tool(Icons.Trash, "Delete", Modifier.weight(1f)) { val l = picked; picked = emptySet(); Store.delete(l) }
            } else if (importing) BringIn(bring) { importing = false }
            else Dock {
                Press("Import", Modifier.weight(1f), Icons.Import, quiet = true) { importing = true }
                Press("Scan", Modifier.weight(1.35f), Icons.Camera) { nav.go("camera") }
            }
        }
    }
}

@Composable
private fun SearchLine(query: String, modifier: Modifier, set: (String) -> Unit) {
    val c = MaterialTheme.colorScheme
    Row(
        modifier.height(52.dp).drawBehind {
            // A line to write on.
            val y = size.height - 6.dp.toPx()
            drawPath(Path().apply { moveTo(0f, y); cubicTo(size.width * .3f, y + 3.dp.toPx(), size.width * .65f, y - 2.5.dp.toPx(), size.width, y + 1.dp.toPx()) }, c.outline, style = Line(1.6.dp.toPx(), cap = StrokeCap.Round))
        },
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(Icons.Search, null, tint = c.onSurfaceVariant); Spacer(Modifier.width(10.dp))
        Box(Modifier.weight(1f)) {
            if (query.isEmpty()) Text("Find a word or a title", color = c.onSurfaceVariant, style = MaterialTheme.typography.bodyLarge)
            BasicTextField(query, set, Modifier.fillMaxWidth().semantics { contentDescription = "Find a word or a title" }, singleLine = true, textStyle = MaterialTheme.typography.bodyLarge.copy(color = c.onSurface), cursorBrush = SolidColor(c.primary))
        }
        if (query.isNotEmpty()) IconBtn(Icons.Close, "Clear search") { set("") }
    }
}

/** Takes the place of the usual buttons, so the next tap is right where the last one was. */
@Composable
fun BringIn(from: Importer, camera: (() -> Unit)? = null, close: () -> Unit) = Dock {
    IconBtn(Icons.Close, "Never mind", onClick = close)
    if (camera != null) Tool(Icons.Camera, "Camera", Modifier.weight(1f)) { close(); camera() }
    Tool(Icons.Photos, "Photos", Modifier.weight(1f)) { close(); from.photos() }
    Tool(Icons.File, "PDF or files", Modifier.weight(1f)) { close(); from.files() }
}

@Composable
fun Ticked(modifier: Modifier) = Box(modifier.size(36.dp).clip(Pebble).background(MaterialTheme.colorScheme.primary), Alignment.Center) { Icon(Icons.Check, null, tint = MaterialTheme.colorScheme.onPrimary) }

@Composable
private fun Empty(modifier: Modifier) = Column(modifier.padding(horizontal = 40.dp).widthIn(max = 420.dp), horizontalAlignment = Alignment.CenterHorizontally) {
    val ink = Color(0xFF3B6A2F)
    if (!low()) Canvas(Modifier.size(132.dp, 172.dp).rotate(-4f).shadow(4.dp, Cut).background(Color.White)) {
        // The lines of writing are the veins of a leaf, as on the app's icon.
        val w = size.width; val h = size.height; val pen = Line(5.dp.toPx(), cap = StrokeCap.Round)
        drawPath(Path().apply { moveTo(w * .52f, h * .14f); quadraticTo(w * .47f, h * .5f, w * .51f, h * .87f) }, ink, style = pen)
        for (y in listOf(.36f, .57f, .78f)) {
            val r = if (y == .57f) .32f else .26f
            drawPath(Path().apply { moveTo(w * .5f, h * y); quadraticTo(w * (.5f - r * .6f), h * (y - .04f), w * (.5f - r), h * (y - .13f)) }, ink, style = pen)
            drawPath(Path().apply { moveTo(w * .5f, h * y); quadraticTo(w * (.5f + r * .65f), h * (y - .045f), w * (.51f + r), h * (y - .13f)) }, ink, style = pen)
        }
    }
    if (!low()) Spacer(Modifier.height(30.dp))
    Text("Your first page goes here", style = MaterialTheme.typography.headlineSmall, textAlign = TextAlign.Center); Spacer(Modifier.height(8.dp))
    Text("Lay it on a table in good light and tap Scan. It stays on this phone.", style = MaterialTheme.typography.bodyLarge, textAlign = TextAlign.Center, color = MaterialTheme.colorScheme.onSurfaceVariant)
}

private fun ago(t: Long): CharSequence {
    val now = System.currentTimeMillis()
    return if (now - t < 60_000) "just now" else DateUtils.getRelativeTimeSpanString(t, now, DateUtils.MINUTE_IN_MILLIS)
}

/** The words around the first match, split so the match can be shown in bold. */
private fun hit(d: Doc, q: String): Triple<String, String, String>? {
    val t = d.pages.firstNotNullOfOrNull { p -> p.text?.takeIf { it.contains(q, true) } }?.replace('\n', ' ') ?: return null
    val i = t.indexOf(q, ignoreCase = true); if (i < 0) return null
    val a = maxOf(0, i - 28); val e = minOf(t.length, i + q.length + 60)
    return Triple((if (a > 0) "…" else "") + t.substring(a, i), t.substring(i, i + q.length), t.substring(i + q.length, e))
}

@Composable
fun Bar(title: String, back: () -> Unit, actions: @Composable RowScope.() -> Unit = {}) =
    Row(Modifier.fillMaxWidth().statusBarsPadding().padding(6.dp), verticalAlignment = Alignment.CenterVertically) {
        IconBtn(Icons.Back, "Back", onClick = back)
        Text(title, Modifier.weight(1f).padding(horizontal = 4.dp), style = MaterialTheme.typography.titleLarge, maxLines = 1, overflow = TextOverflow.Ellipsis)
        actions()
    }

@Composable
fun SettingsScreen(nav: Nav) {
    val save = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/zip")) { if (it != null) Store.backUp(it) }
    val open = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { if (it != null) Store.bringBack(it) }
    val secure = LocalContext.current.getSystemService(KeyguardManager::class.java).isDeviceSecure
    val soft = MaterialTheme.colorScheme.onSurfaceVariant
    Column(Modifier.fillMaxSize()) {
        Bar("Settings", nav::back)
        LazyColumn(contentPadding = PaddingValues(bottom = 48.dp)) {
            item {
                Text("How new scans should look", Modifier.padding(22.dp, 12.dp, 22.dp, 10.dp), style = MaterialTheme.typography.titleMedium)
                FlowRow(Modifier.padding(horizontal = 20.dp), Arrangement.spacedBy(8.dp), Arrangement.spacedBy(8.dp)) { Filter.entries.forEach { f -> Choice(f.label, Store.filter == f) { Store.chooseFilter(f) } } }
                Spacer(Modifier.height(18.dp))
                Tick("Name scans for me", "Uses the biggest line near the top of the first page.", Store.nameFromHeading, pad = 22.dp, set = Store::chooseHeading)
                Tick("Take the photo for me", "The camera shoots once a page is found and held still.", Store.auto, pad = 22.dp, set = Store::chooseAuto)
                Tick("Lock Flatleaf", if (secure) "Asks for your fingerprint, face or PIN, and hides your pages in the recent apps view." else "Set up a screen lock on this phone first.", Store.lock && secure, secure, 22.dp, Store::chooseLock)
                if (Store.signatures.isNotEmpty()) TextButton({ Store.keepSignatures(emptyList()) }, Modifier.padding(horizontal = 10.dp)) { Text("Forget ${count(Store.signatures.size, "saved signature")}") }
                Text("Where your scans are", Modifier.padding(22.dp, 26.dp, 22.dp, 6.dp), style = MaterialTheme.typography.titleMedium)
                Text("Only on this phone. Flatleaf has no internet access, so it can't upload them. Removing the app removes its scans, so keep a copy of what you can't lose.", Modifier.padding(horizontal = 22.dp), style = MaterialTheme.typography.bodyLarge, color = soft)
                FlowRow(Modifier.padding(20.dp, 14.dp, 20.dp, 0.dp), Arrangement.spacedBy(8.dp), Arrangement.spacedBy(8.dp)) {
                    val free = Store.copying == null
                    Small("Back up all scans", enabled = free && Store.docs.any { it.pages.isNotEmpty() }) { save.launch("Flatleaf backup " + java.text.SimpleDateFormat("yyyy-MM-dd", java.util.Locale.ROOT).format(java.util.Date()) + ".zip") }
                    Small("Bring back a backup", enabled = free) { open.launch(arrayOf("application/zip", "application/octet-stream", "application/x-zip-compressed")) }
                }
                Text(Store.copying ?: "One file with every scan, for this app on any phone, Android or iPhone. It isn't locked: anyone who has the file can see your pages.", Modifier.padding(22.dp, 10.dp, 22.dp, 0.dp), style = MaterialTheme.typography.bodySmall, color = soft)
                Text("What it can read", Modifier.padding(22.dp, 20.dp, 22.dp, 6.dp), style = MaterialTheme.typography.titleMedium)
                Text("Languages written in the Latin alphabet, such as English, French or Turkish.", Modifier.padding(horizontal = 22.dp), style = MaterialTheme.typography.bodyLarge, color = soft)
            }
        }
    }
}
