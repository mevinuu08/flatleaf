package app.flatleaf.scan

import android.content.ClipData
import android.content.ClipboardManager
import android.os.Build
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectDragGesturesAfterLongPress
import androidx.compose.foundation.gestures.scrollBy
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.grid.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.LocalViewConfiguration
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.zIndex
import kotlinx.coroutines.launch
import java.io.File

/** Lets a page be picked up, carried over the others and put down. */
private class Carry(val grid: LazyGridState) {
    var order by mutableStateOf<List<String>>(emptyList())
    var id by mutableStateOf<String?>(null)
    private var from = Offset.Zero
    var by by mutableStateOf(Offset.Zero)
    var moved = false
    private fun slot(k: String) = grid.layoutInfo.visibleItemsInfo.find { it.key == k }
    fun lift(k: String, ids: List<String>) { moved = false; val s = slot(k) ?: return; order = ids; from = Offset(s.offset.x.toFloat(), s.offset.y.toFloat()); by = Offset.Zero; id = k }
    /** How far the carried page is from the slot it holds now. */
    fun shift(): Offset { val s = id?.let(::slot) ?: return Offset.Zero; return from + by - Offset(s.offset.x.toFloat(), s.offset.y.toFloat()) }
    fun over() {
        val k = id ?: return; val s = slot(k) ?: return
        val at = from + by + Offset(s.size.width / 2f, s.size.height / 2f)
        val t = grid.layoutInfo.visibleItemsInfo.find { it.key != k && it.key in order && at.x >= it.offset.x && at.x < it.offset.x + it.size.width && at.y >= it.offset.y && at.y < it.offset.y + it.size.height }
            // Past the last page means: put it last.
            ?: grid.layoutInfo.visibleItemsInfo.find { it.key == order.last() }?.takeIf { it.key != k && (at.y > it.offset.y + it.size.height || at.y > it.offset.y && at.x > it.offset.x + it.size.width) } ?: return
        val a = order.indexOf(k); val b = order.indexOf(t.key)
        // The grid follows its first item; without this it would scroll away with a page moved from the top.
        if (minOf(s.index, t.index) <= grid.firstVisibleItemIndex) grid.requestScrollToItem(grid.firstVisibleItemIndex, grid.firstVisibleItemScrollOffset)
        order = order.toMutableList().apply { add(b, removeAt(a)) }
    }
    /** Pixels to scroll this frame, when a page is held near the top or bottom. */
    fun pull(edge: Float): Float {
        val s = id?.let(::slot) ?: return 0f; if (!moved) return 0f
        val y = from.y + by.y + s.size.height / 2f; val v = grid.layoutInfo
        return if (y < v.viewportStartOffset + edge) -edge / 10 else if (y > v.viewportEndOffset - v.afterContentPadding - edge) edge / 10 else 0f
    }
}

@Composable
fun DocScreen(nav: Nav, d: Doc) {
    var picked by remember { mutableStateOf(emptySet<String>()) }
    var adding by remember { mutableStateOf(false) }
    var renaming by remember { mutableStateOf(false) }
    var sharing by rememberSaveable { mutableStateOf(false) }
    picked = picked.filter { id -> d.pages.any { it.id == id } }.toSet()
    BackHandler(adding) { adding = false }
    BackHandler(picked.isNotEmpty()) { picked = emptySet() }
    val bring = rememberImporter(d.id) {}
    val grid = rememberLazyGridState()
    val carry = remember { Carry(grid) }
    val buzz = LocalHapticFeedback.current
    val slop = LocalViewConfiguration.current.touchSlop
    val now by rememberUpdatedState(d)
    val c = MaterialTheme.colorScheme
    val edge = with(androidx.compose.ui.platform.LocalDensity.current) { 90.dp.toPx() }
    LaunchedEffect(carry.id) { while (carry.id != null) { withFrameNanos { }; val v = carry.pull(edge); if (v != 0f) { grid.scrollBy(v); carry.over() } } }
    val pages = if (carry.id == null) d.pages else carry.order.mapNotNull { id -> d.pages.find { it.id == id } }.let { l -> l + d.pages.filter { it !in l } }

    Box(Modifier.fillMaxSize()) {
        Column(Modifier.fillMaxSize()) {
            Row(Modifier.fillMaxWidth().statusBarsPadding().padding(6.dp), verticalAlignment = Alignment.CenterVertically) {
                if (picked.isEmpty()) {
                    IconBtn(Icons.Back, "Back", onClick = nav::back); Spacer(Modifier.weight(1f))
                    IconBtn(Icons.Text, "Show the words") { nav.go("text:${d.id}") }
                    IconBtn(Icons.Trash, "Delete scan") { nav.back(); Store.delete(listOf(d.id)) }
                } else {
                    IconBtn(Icons.Close, "Stop selecting") { picked = emptySet() }
                    Text("${picked.size} picked", Modifier.weight(1f).padding(start = 4.dp), style = MaterialTheme.typography.titleLarge)
                }
            }
            LazyVerticalGrid(GridCells.Adaptive(132.dp), Modifier.weight(1f).fillMaxWidth(), grid, contentPadding = PaddingValues(22.dp, 0.dp, 22.dp, 150.dp), horizontalArrangement = Arrangement.spacedBy(24.dp), verticalArrangement = Arrangement.spacedBy(20.dp)) {
                item("title", span = { GridItemSpan(maxLineSpan) }) {
                    Column {
                        Row(Modifier.clip(Pebble).clickable(onClickLabel = "Rename") { renaming = true }.padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                            Text(d.title, Modifier.weight(1f, false).semantics { heading() }, style = MaterialTheme.typography.headlineSmall, maxLines = 3, overflow = TextOverflow.Ellipsis)
                            Icon(Icons.Pen, null, Modifier.padding(horizontal = 10.dp).size(20.dp), tint = c.onSurfaceVariant)
                        }
                        if (d.pages.size > 1 && !Store.knowsDrag) Text("Hold a page to pick it. Keep holding and drag to move it.", style = MaterialTheme.typography.bodySmall, color = c.onSurfaceVariant)
                    }
                }
                itemsIndexed(pages, key = { _, p -> p.id }) { i, p ->
                    val on = p.id in picked; val held = carry.id == p.id
                    fun flip() { picked = if (p.id in picked) picked - p.id else picked + p.id; adding = false }
                    val latest by rememberUpdatedState(::flip)
                    Column(
                        (if (held) Modifier.zIndex(1f).graphicsLayer { val o = carry.shift(); translationX = o.x; translationY = o.y; scaleX = 1.06f; scaleY = 1.06f; rotationZ = -2f } else Modifier.animateItem())
                            .clickable { if (picked.isEmpty()) nav.go("page:${d.id}:${p.id}") else flip() }
                            .pointerInput(p.id) {
                                detectDragGesturesAfterLongPress(
                                    onDragStart = { buzz.performHapticFeedback(HapticFeedbackType.LongPress); carry.lift(p.id, now.pages.map { it.id }) },
                                    onDragCancel = { carry.id = null },
                                    onDragEnd = { if (carry.moved) { Store.reorder(now.id, carry.order); Store.learnedDrag() } else latest(); carry.id = null },
                                ) { e, by -> e.consume(); carry.by += by; if (carry.by.getDistance() > slop) carry.moved = true; if (carry.moved) carry.over() }
                            }
                            .semantics(true) {
                                contentDescription = "Page ${i + 1}"; selected = on
                                customActions = listOf(CustomAccessibilityAction(if (on) "Stop selecting" else "Select") { flip(); true }, CustomAccessibilityAction("Move earlier") { Store.move(d.id, p.id, -1); true }, CustomAccessibilityAction("Move later") { Store.move(d.id, p.id, 1); true })
                            },
                        horizontalAlignment = Alignment.CenterHorizontally,
                    ) {
                        Box(Modifier.fillMaxWidth().aspectRatio(.76f)) {
                            Leaf(d.id, p, Modifier.fillMaxSize().padding(4.dp), align = Alignment.BottomCenter)
                            if (on) Ticked(Modifier.align(Alignment.BottomEnd))
                        }
                        Text("${i + 1}", Modifier.padding(top = 6.dp), style = MaterialTheme.typography.labelMedium, color = c.onSurfaceVariant)
                    }
                }
                if (Store.importing > 0) item("importing") { Column(Modifier.fillMaxWidth().aspectRatio(.76f), Arrangement.Center, Alignment.CenterHorizontally) { CircularProgressIndicator(); Spacer(Modifier.height(12.dp)); Text("Bringing pages in…", style = MaterialTheme.typography.labelMedium) } }
            }
        }
        Box(Modifier.align(Alignment.BottomCenter)) {
            if (picked.isNotEmpty()) Dock {
                Tool(Icons.Send, "Send", Modifier.weight(1f)) { sharing = true }
                if (picked.size == 2) Tool(Icons.Sheet, "One sheet", Modifier.weight(1f)) { Store.sheet(d.id, picked.toList()); picked = emptySet() }
                if (picked.size < d.pages.size) Tool(Icons.Split, "New scan", Modifier.weight(1f)) { Store.copyOut(d.id, picked); picked = emptySet() }
                Tool(Icons.Trash, "Delete", Modifier.weight(1f)) { val l = picked; picked = emptySet(); if (l.size == d.pages.size) nav.back(); Store.deletePages(d.id, l) }
            } else if (adding) BringIn(bring, { nav.go("camera:${d.id}") }) { adding = false }
            else Dock {
                Press("Add pages", Modifier.weight(1f), Icons.Plus, quiet = true) { adding = true }
                Press("Send or save", Modifier.weight(1.2f), Icons.Send, enabled = d.pages.isNotEmpty()) { sharing = true }
            }
        }
    }
    if (renaming) Rename(d) { renaming = false }
    if (sharing) ShareSheet(d, if (picked.isEmpty()) d.pages else d.pages.filter { it.id in picked }) { sharing = false }
}

@Composable
private fun Rename(d: Doc, close: () -> Unit) {
    var t by remember { mutableStateOf(d.title) }
    val idea = remember { d.pages.firstOrNull()?.let { suggestTitle(Store.words(d.id, it), it.w.toFloat() / it.h) }?.takeIf { it != d.title } }
    AlertDialog(close, title = { Text("Name this scan", style = MaterialTheme.typography.titleLarge) }, text = {
        Column { OutlinedTextField(t, { t = it }, singleLine = true, label = { Text("Name") }); if (idea != null) { Spacer(Modifier.height(8.dp)); Text("From the page:", style = MaterialTheme.typography.bodySmall); Spacer(Modifier.height(4.dp)); Small(idea) { t = idea } } }
    }, confirmButton = { TextButton({ Store.rename(d.id, t); close() }, enabled = t.isNotBlank()) { Text("Save name") } }, dismissButton = { TextButton(close) { Text("Cancel") } })
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ShareSheet(d: Doc, pages: List<Page>, close: () -> Unit) {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    val f = if (Store.format == Format.LONG && pages.size < 2) Format.IMAGES else Store.format
    var paper by rememberSaveable { mutableStateOf(Paper.AUTO) }
    var small by rememberSaveable { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    var locked by remember { mutableStateOf(false) }
    // Never written down anywhere, so it is gone when this window closes.
    var password by remember { mutableStateOf("") }
    // Remembered as a path, because Android may close the app while the save window is open.
    var ready by rememberSaveable { mutableStateOf<String?>(null) }
    val usable = pages.filter { it.ready }
    fun saved(r: Result<Any>) { busy = false; Store.message = if (r.isSuccess) "Saved." else "That file could not be saved."; if (r.isSuccess) close() }
    val pick = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument(f.mime)) { to ->
        val file = ready
        if (to == null || file == null) busy = false else Store.scope.launch {
            saved(runCatching { Export.write(ctx, File(file), to) }.onFailure {
                // Do not leave an empty file behind.
                runCatching { android.provider.DocumentsContract.deleteDocument(ctx.contentResolver, to) }
            })
        }
    }
    fun run(f: Format, key: String? = null, then: suspend (List<File>) -> Unit) {
        busy = true
        scope.launch { runCatching { then(Export.make(ctx, d, usable, f, paper, small, key)) }.onFailure { if (it is kotlinx.coroutines.CancellationException) throw it; android.util.Log.e("Flatleaf", "export", it); busy = false; Store.message = "The file could not be made. The phone may be short of space or memory."; close() } }
    }
    val soft = MaterialTheme.colorScheme.onSurfaceVariant
    ModalBottomSheet(close, sheetState = rememberModalBottomSheetState(true), shape = Hill, containerColor = MaterialTheme.colorScheme.surfaceContainer, dragHandle = { Spacer(Modifier.height(30.dp)) }) {
        val view = androidx.compose.ui.platform.LocalView.current
        LaunchedEffect(view) { if (Build.VERSION.SDK_INT >= 29) (view.parent as? androidx.compose.ui.window.DialogWindowProvider)?.window?.isNavigationBarContrastEnforced = false }
        Column(Modifier.verticalScroll(rememberScrollState()).padding(22.dp, 0.dp, 22.dp, 18.dp)) {
            Text(if (pages.size == d.pages.size) "Send or save as" else "Send or save ${count(pages.size, "page")} as", style = MaterialTheme.typography.headlineSmall); Spacer(Modifier.height(14.dp))
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) { Format.entries.filter { it != Format.LONG || pages.size > 1 }.forEach { o -> Choice(o.label, f == o) { Store.chooseFormat(o) } } }
            Text(f.note, Modifier.padding(top = 10.dp), style = MaterialTheme.typography.bodyLarge, color = soft)
            Spacer(Modifier.height(14.dp))
            if (f == Format.PDF) {
                Text("Page size", style = MaterialTheme.typography.titleMedium); Spacer(Modifier.height(8.dp))
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) { Paper.entries.forEach { p -> Choice(p.label, paper == p) { paper = p } } }
                Spacer(Modifier.height(6.dp))
            }
            if (f == Format.PDF) {
                Tick("Lock it with a password", "Nobody can open the file without it, so keep it somewhere safe.", locked) { locked = it }
                if (locked) OutlinedTextField(password, { password = it }, Modifier.fillMaxWidth().padding(bottom = 6.dp), singleLine = true, label = { Text("Password") },
                    supportingText = if (password.isEmpty() || Locked.fits(password)) null else ({ Text("Use only plain letters, numbers and signs. iPhones can't open a PDF whose password has others, such as é or ම.") }),
                    keyboardOptions = androidx.compose.foundation.text.KeyboardOptions(autoCorrectEnabled = false, keyboardType = androidx.compose.ui.text.input.KeyboardType.Password))
            }
            if (f != Format.TEXT) Tick("Make it smaller", "Easier to email, with a little less detail.", small) { small = it }
            val waiting = if (pages.any { !it.ready && !it.failed }) "Some pages are still being cleaned up…" else if ((f == Format.TEXT || f == Format.PDF) && pages.any { it.ready && it.text == null && !it.unread }) "Still reading the words…" else null
            if (waiting != null) Text(waiting, Modifier.padding(vertical = 8.dp), color = soft)
            Spacer(Modifier.height(10.dp))
            val key = password.takeIf { f == Format.PDF && locked }
            val can = !busy && (key == null || Locked.fits(key)) && usable.isNotEmpty() && pages.none { !it.ready && !it.failed }
            val gallery = f == Format.IMAGES || f == Format.LONG
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                // Before Android 10 several pictures cannot be saved without an extra permission, so only sending is offered.
                if (!gallery || Build.VERSION.SDK_INT >= 29 || usable.size == 1 || f == Format.LONG) Press("Save", Modifier.weight(1f), Icons.Save, quiet = true, enabled = can) { run(f, key) { files ->
                    if (gallery && Build.VERSION.SDK_INT >= 29) { Export.gallery(ctx, files); busy = false; Store.message = "Saved to Pictures, in the Flatleaf folder."; close() }
                    else { ready = files[0].path; pick.launch(files[0].name) }
                } }
                Press("Send", Modifier.weight(1.2f), Icons.Send, enabled = can || busy, busy = busy) { run(f, key) { Export.share(ctx, it, f); busy = false; close() } }
            }
            if (f != Format.TEXT) TextButton({ run(Format.PDF) { Export.print(ctx, it[0], usable.size); busy = false; close() } }, Modifier.align(Alignment.CenterHorizontally).padding(top = 6.dp).heightIn(min = 48.dp), enabled = !busy && usable.isNotEmpty() && pages.none { !it.ready && !it.failed }) {
                Icon(Icons.Print, null, Modifier.size(22.dp)); Spacer(Modifier.width(8.dp)); Text("Print")
            }
        }
    }
}

@Composable
fun TextScreen(nav: Nav, d: Doc, page: String?) {
    val ctx = LocalContext.current
    val pages = d.pages.filter { page == null || it.id == page }
    val all = Export.text(pages)
    Column(Modifier.fillMaxSize()) {
        Bar("The words", nav::back) {
            IconBtn(Icons.Copy, "Copy all text", enabled = all.isNotEmpty()) { 
                // The clipboard refuses very long text.
                runCatching { ctx.getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText("Scan text", all)) }
                    .onSuccess { if (Build.VERSION.SDK_INT < 33) Store.message = "Copied." }.onFailure { Store.message = "Too much text to copy. Save it as a text file instead." }
            }
        }
        Column(Modifier.verticalScroll(rememberScrollState()).navigationBarsPadding().padding(20.dp, 4.dp, 20.dp, 32.dp)) {
            if (pages.any { it.text == null && !it.unread }) Text("Still reading…", Modifier.padding(bottom = 12.dp), style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
            else if (pages.any { it.unread }) Text("The text could not be read. Flatleaf will try again the next time it starts.", Modifier.padding(bottom = 12.dp), style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
            else if (all.isEmpty()) Text("No words found here. Flatleaf reads Latin-alphabet languages, and does best with sharp photos in even light.", color = MaterialTheme.colorScheme.onSurfaceVariant)
            SelectionContainer { Column { pages.forEach { p -> if (!p.text.isNullOrBlank()) {
                if (pages.size > 1) Text("Page ${d.pages.indexOf(p) + 1}", Modifier.padding(top = 12.dp, bottom = 4.dp), style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                Text(p.text, style = MaterialTheme.typography.bodyLarge)
            } } } }
        }
    }
}
