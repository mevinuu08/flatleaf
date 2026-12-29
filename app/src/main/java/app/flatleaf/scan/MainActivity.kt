package app.flatleaf.scan

import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.filterNotNull
import androidx.compose.animation.*
import androidx.compose.foundation.background
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.runtime.saveable.SaveableStateHolder
import android.app.KeyguardManager
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.os.SystemClock
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.core.content.IntentCompat

/** The open screens, as strings like "page:<doc>:<page>", so Android can restore them. */
class Nav(val stack: androidx.compose.runtime.snapshots.SnapshotStateList<String>) {
    fun go(s: String) { if (stack.last() != s) stack.add(s) }
    fun back() { if (stack.size > 1) stack.removeAt(stack.lastIndex) }
    fun swap(s: String) { back(); go(s) }
    fun home() { while (stack.size > 1) stack.removeAt(stack.lastIndex) }
}

/** Sent by the "Scan" shortcut, shown when the app's icon is held. */
const val SCAN = "app.flatleaf.scan.SCAN"

class MainActivity : ComponentActivity() {
    private var open by mutableStateOf(false)
    private var left = 0L
    private var shared by mutableStateOf<List<Uri>>(emptyList())
    private var shoot by mutableStateOf(false)

    override fun onCreate(b: Bundle?) {
        super.onCreate(b)
        enableEdgeToEdge(); plainBars()
        if (b == null) take(intent)
        setContent {
            FlatleafTheme {
                val guard = getSystemService(KeyguardManager::class.java)
                val locked = Store.lock && !open && guard.isDeviceSecure
                LaunchedEffect(Store.lock, Store.loaded) {
                    // Switching the lock on takes effect the next time the app is opened, not on the spot.
                    if (Store.loaded && !Store.lock) open = true
                    if (Store.lock) window.addFlags(WindowManager.LayoutParams.FLAG_SECURE) else window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                }
                // Kept outside the lock, so unlocking returns to the same screen.
                val nav = Nav(rememberSaveable(saver = listSaver({ it.toList() }, { mutableStateListOf(*it.toTypedArray()) })) { mutableStateListOf("home") })
                val kept = rememberSaveableStateHolder()
                Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
                    if (!Store.loaded) Unit
                    else if (locked) LockScreen(guard) { open = true }
                    else {
                        LaunchedEffect(shared) { if (shared.isNotEmpty()) { val u = shared; shared = emptyList(); nav.home(); nav.go("doc:" + Store.import(u)) } }
                        LaunchedEffect(shoot) { if (shoot) { shoot = false; nav.home(); nav.go("camera") } }
                        Screens(nav, kept)
                    }
                }
            }
        }
    }

    override fun onConfigurationChanged(c: android.content.res.Configuration) { super.onConfigurationChanged(c); enableEdgeToEdge(); plainBars() }
    /** Lets the panel at the foot run on behind the navigation buttons, instead of under a white strip. */
    private fun plainBars() { if (android.os.Build.VERSION.SDK_INT >= 29) window.isNavigationBarContrastEnforced = false }
    override fun onNewIntent(i: Intent) { super.onNewIntent(i); take(i) }
    private fun take(i: Intent) {
        if (i.action == SCAN) shoot = true
        shared = when (i.action) {
            Intent.ACTION_SEND -> listOfNotNull(IntentCompat.getParcelableExtra(i, Intent.EXTRA_STREAM, Uri::class.java))
            Intent.ACTION_SEND_MULTIPLE -> IntentCompat.getParcelableArrayListExtra(i, Intent.EXTRA_STREAM, Uri::class.java).orEmpty()
            else -> return
        }.filter { it.scheme == "content" }
    }

    // Ask again only after a minute away, so sharing a file or picking a photo does not lock the app.
    override fun onStop() { super.onStop(); left = SystemClock.elapsedRealtime() }
    override fun onStart() { super.onStart(); if (Store.lock && left > 0 && SystemClock.elapsedRealtime() - left > 60_000) open = false }
}

@Composable
private fun LockScreen(guard: KeyguardManager, done: () -> Unit) {
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) { if (it.resultCode == android.app.Activity.RESULT_OK) done() }
    @Suppress("DEPRECATION")
    fun go() { guard.createConfirmDeviceCredentialIntent("Unlock Flatleaf", null)?.let { ask.launch(it) } }
    LaunchedEffect(Unit) { go() }
    Column(Modifier.fillMaxSize(), Arrangement.Center, Alignment.CenterHorizontally) {
        Icon(Icons.Lock, null, Modifier.size(40.dp)); Spacer(Modifier.height(12.dp))
        Text("Flatleaf is locked", style = MaterialTheme.typography.titleLarge); Spacer(Modifier.height(20.dp))
        Press("Unlock", onClick = ::go)
    }
}

@Composable
private fun Screens(nav: Nav, kept: SaveableStateHolder) {
    BackHandler(nav.stack.size > 1) { nav.back() }
    // Forget the state of screens that were closed, so opening one again starts fresh.
    val seen = remember { mutableSetOf<String>() }
    LaunchedEffect(nav.stack.toList()) { seen += nav.stack; (seen - nav.stack.toSet()).forEach { kept.removeState(it); seen -= it } }
    Box(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal))) {
        val at = nav.stack.last().split(":")
        // A document or page can vanish (deleted, merged, failed import): step back to somewhere that exists.
        val d = at.getOrNull(1)?.let { Store.doc(it) }
        val p = at.getOrNull(2)?.let { id -> d?.pages?.find { it.id == id } }
        // The page view can turn to a neighbour when its page is deleted, so it only needs the scan.
        val gone = (at.size > 1 && at[1].isNotEmpty() && d == null) || (at.size > 2 && p == null && at[0] != "page") || (at[0] == "page" && d?.pages.isNullOrEmpty())
        LaunchedEffect(gone, nav.stack.size) { if (gone) nav.back() }
        if (!gone) kept.SaveableStateProvider(nav.stack.last()) {
            when (at[0]) {
                "home" -> HomeScreen(nav)
                "camera" -> CameraScreen(nav, d?.id)
                "doc" -> DocScreen(nav, d!!)
                "page" -> PageScreen(nav, d!!, at[2])
                "crop" -> CropScreen(nav, d!!, p!!)
                "text" -> TextScreen(nav, d!!, at.getOrNull(2))
                "settings" -> SettingsScreen(nav)
            }
        }
        Notes(Modifier.align(Alignment.BottomCenter).navigationBarsPadding().padding(start = 22.dp, end = 22.dp, bottom = 112.dp))
    }
}

/** A slip of dark paper that says what just happened and, after a deletion, offers it back. */
@Composable
private fun Notes(modifier: Modifier) {
    val undo = Store.undo
    var said by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(Unit) { snapshotFlow { Store.message }.filterNotNull().collectLatest { said = it; Store.message = null } }
    LaunchedEffect(said) { if (said != null) { kotlinx.coroutines.delay(4500); said = null } }
    Column(modifier, Arrangement.spacedBy(8.dp), Alignment.CenterHorizontally) {
        Note(said) { Spacer(Modifier.width(14.dp)) }
        Note(undo?.text) { TextButton(Store::takeBack) { Text("Undo", color = Sprout) } }
    }
}

@Composable
private fun Note(text: String?, after: @Composable () -> Unit) =
    AnimatedContent(text, transitionSpec = { (fadeIn() + slideInVertically { it / 2 }) togetherWith fadeOut() }, label = "note") { t ->
        if (t != null) Row(Modifier.shadow(6.dp, Pebble).solid().background(Color(0xFF2C2C1E)).padding(start = 24.dp, end = 10.dp).heightIn(min = 54.dp).semantics { liveRegion = LiveRegionMode.Polite }, verticalAlignment = Alignment.CenterVertically) {
            Text(t, Modifier.weight(1f, false).padding(vertical = 12.dp), color = Color(0xFFF1F5E8), style = MaterialTheme.typography.bodyLarge)
            after()
        }
    }
