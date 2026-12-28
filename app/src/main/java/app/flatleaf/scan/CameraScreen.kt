package app.flatleaf.scan

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.spring
import androidx.compose.foundation.selection.toggleable
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.platform.LocalConfiguration
import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.SystemClock
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.camera.core.AspectRatio
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageCapture
import androidx.camera.core.ImageCaptureException
import androidx.camera.core.ImageProxy
import androidx.camera.core.resolutionselector.AspectRatioStrategy
import androidx.camera.core.resolutionselector.ResolutionSelector
import androidx.camera.view.CameraController
import androidx.camera.view.LifecycleCameraController
import androidx.camera.view.PreviewView
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke as Line
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import androidx.core.view.WindowCompat
import androidx.lifecycle.compose.LocalLifecycleOwner
import kotlinx.coroutines.launch
import java.io.File
import java.util.concurrent.Executors

private fun luma(p: ImageProxy, turn: Int) = p.planes[0].let { l ->
    EdgeFinder.frame(l.buffer, l.rowStride, l.pixelStride, p.cropRect.left, p.cropRect.top, p.cropRect.width(), p.cropRect.height(), turn)
}

@Composable
fun CameraScreen(nav: Nav, into: String?) {
    val ctx = LocalContext.current
    var allowed by remember { mutableStateOf(ContextCompat.checkSelfPermission(ctx, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) }
    var refused by rememberSaveable { mutableStateOf(false) }
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { allowed = it; refused = !it }
    LaunchedEffect(Unit) { if (!allowed && !refused) ask.launch(Manifest.permission.CAMERA) }
    val view = LocalView.current
    val config = LocalConfiguration.current
    val night = isSystemInDarkTheme()
    DisposableEffect(config) {
        val bars = WindowCompat.getInsetsController((ctx as android.app.Activity).window, view)
        bars.isAppearanceLightStatusBars = false; bars.isAppearanceLightNavigationBars = false
        onDispose { bars.isAppearanceLightStatusBars = !night; bars.isAppearanceLightNavigationBars = !night }
    }
    CompositionLocalProvider(LocalContentColor provides Color.White) {
        Column(Modifier.fillMaxSize().background(Color(0xFF15160F)).systemBarsPadding()) {
            if (allowed) Shooter(nav, into)
            else Notice(nav, "To scan a page, Flatleaf needs to use the camera. Without it you can still import photos.", "Allow camera") {
                if (refused) ctx.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", ctx.packageName, null))) else ask.launch(Manifest.permission.CAMERA)
            }
        }
    }
}

@Composable
private fun ColumnScope.Notice(nav: Nav, text: String, button: String?, go: () -> Unit) {
    Row(Modifier.padding(4.dp)) { IconBtn(Icons.Close, "Close camera", onClick = nav::back) }
    Column(Modifier.weight(1f).fillMaxWidth().padding(36.dp), Arrangement.Center, Alignment.CenterHorizontally) {
        Text(text, textAlign = TextAlign.Center, style = MaterialTheme.typography.bodyLarge)
        if (button != null) { Spacer(Modifier.height(20.dp)); Press(button, color = Sprout, on = Soil, onClick = go) }
    }
}

@Composable
private fun ColumnScope.Shooter(nav: Nav, into: String?) {
    val ctx = LocalContext.current
    val life = LocalLifecycleOwner.current
    val view = LocalView.current
    val config = LocalConfiguration.current
    val wide = config.screenWidthDp > config.screenHeightDp
    var doc by rememberSaveable { mutableStateOf(into) }
    var quad by remember { mutableStateOf<Quad?>(null) }
    var torch by remember { mutableStateOf(false) }
    var shooting by remember { mutableStateOf(false) }
    var broken by remember { mutableStateOf(false) }
    var live by remember { mutableStateOf(false) }
    var slow by remember { mutableStateOf(false) }
    LaunchedEffect(live) { slow = false; if (!live) { kotlinx.coroutines.delay(8000); slow = true } }
    val before = rememberSaveable { into?.let { Store.doc(it)?.pages?.size } ?: 0 }
    val pages = doc?.let { Store.doc(it) }?.pages.orEmpty().drop(before)
    val control = remember {
        LifecycleCameraController(ctx).apply {
            val fit = ResolutionSelector.Builder().setAspectRatioStrategy(AspectRatioStrategy(AspectRatio.RATIO_4_3, AspectRatioStrategy.FALLBACK_RULE_AUTO)).build()
            previewResolutionSelector = fit; imageCaptureResolutionSelector = fit; imageAnalysisResolutionSelector = fit
            imageCaptureMode = ImageCapture.CAPTURE_MODE_MAXIMIZE_QUALITY
            setEnabledUseCases(CameraController.IMAGE_CAPTURE or CameraController.IMAGE_ANALYSIS)
        }
    }

    fun shoot() {
        if (shooting || !live) return
        shooting = true
        val f = File.createTempFile("shot", ".jpg", ctx.cacheDir)
        fun fail() { f.delete(); shooting = false; Store.message = "The photo could not be taken. Try again." }
        runCatching {
            control.takePicture(ImageCapture.OutputFileOptions.Builder(f).build(), ContextCompat.getMainExecutor(ctx), object : ImageCapture.OnImageSavedCallback {
                override fun onImageSaved(r: ImageCapture.OutputFileResults) {
                    val id = doc?.takeIf { Store.doc(it) != null } ?: Store.newDoc().also { doc = it }
                    // Not tied to this screen: the photo is kept even if the camera is closed straight away.
                    Store.scope.launch { try { Store.addPhoto(id, f) } finally { shooting = false } }
                }
                override fun onError(e: ImageCaptureException) = fail()
            })
        }.onFailure { fail() }
    }
    val fire by rememberUpdatedState(::shoot)
    val auto by rememberUpdatedState(Store.auto && !shooting)

    DisposableEffect(Unit) {
        val pool = Executors.newSingleThreadExecutor()
        val main = ContextCompat.getMainExecutor(ctx)
        var steady: Quad? = null; var since = 0L; var shot: Quad? = null; var misses = 0
        control.setImageAnalysisAnalyzer(pool) { p ->
            // Turn the frame the way the screen is turned, as the preview is. The frame's own rotation follows how the phone is
            // held instead, which differs when auto-rotate is off, and would put the outline in the wrong place.
            val q = p.use { runCatching { EdgeFinder.find(luma(it, it.imageInfo.let { i -> control.cameraInfo?.getSensorRotationDegrees(view.display?.rotation ?: android.view.Surface.ROTATION_0) ?: i.rotationDegrees })) }.getOrNull() }
            main.execute {
                live = true
                // Ride out a missed frame or two so the outline does not flicker.
                if (q == null) { if (++misses > 3) { quad = null; steady = null; shot = null }; return@execute }
                misses = 0; quad = q
                val now = SystemClock.elapsedRealtime()
                val s = steady
                if (s == null || s.distance(q) > 0.025f) { steady = q; since = now }
                // After an automatic photo, wait for a different page before taking another.
                val fresh = shot.let { it == null || it.distance(q) > 0.07f }
                if (auto && fresh && now - since > 1100 && q.area() > 0.15f) { shot = q; since = now; fire() }
            }
        }
        val ready = control.initializationFuture
        var closed = false
        ready.addListener({ if (closed) return@addListener // left before the camera was ready: do not switch it on
            broken = runCatching { ready.get(); !control.hasCamera(CameraSelector.DEFAULT_BACK_CAMERA) }.getOrDefault(true); if (!broken) runCatching { control.bindToLifecycle(life) }.onFailure { broken = true } }, main)
        onDispose { closed = true; control.clearImageAnalysisAnalyzer(); control.unbind(); pool.shutdown() }
    }
    fun finish() { val d = doc; if (d != null && Store.doc(d) != null && into == null) nav.swap("doc:$d") else nav.back() }

    if (broken) { Notice(nav, "This phone's back camera could not be started. You can still import photos.", null) {}; return }
    val top = @Composable {
    Row(Modifier.fillMaxWidth().padding(4.dp), verticalAlignment = Alignment.CenterVertically) {
        IconBtn(Icons.Close, "Close camera", onClick = ::finish)
        Spacer(Modifier.weight(1f))
        Row(Modifier.clip(Pebble).background(if (Store.auto) Sprout else Color(0xFF34362A)).toggleable(Store.auto, role = Role.Switch, onValueChange = Store::chooseAuto).heightIn(min = 44.dp).padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) { Text(if (Store.auto) "Auto photo: on" else "Auto photo: off", color = if (Store.auto) Soil else Color.White, style = MaterialTheme.typography.labelMedium) }
        IconBtn(Icons.Light, if (torch) "Turn light off" else "Turn light on", if (torch) Sprout else Color.White) { torch = !torch; control.enableTorch(torch) }
    }
    }
    val preview = @Composable { m: Modifier ->
    Box(m, contentAlignment = Alignment.Center) {
        Box(Modifier.aspectRatio(if (wide) 4f / 3 else 3f / 4)) {
            AndroidView({ PreviewView(it).apply { scaleType = PreviewView.ScaleType.FIT_CENTER; implementationMode = PreviewView.ImplementationMode.COMPATIBLE; controller = control } }, Modifier.fillMaxSize())
            val dim by animateFloatAsState(if (shooting) 0.55f else 0f, label = "shutter")
            Canvas(Modifier.fillMaxSize()) {
                quad?.let { q ->
                    val path = Path().apply { q.list.forEachIndexed { i, p -> if (i == 0) moveTo(p.x * size.width, p.y * size.height) else lineTo(p.x * size.width, p.y * size.height) }; close() }
                    drawPath(path, Sprout.copy(alpha = 0.16f)); drawPath(path, Sprout, style = Line(3.dp.toPx(), join = StrokeJoin.Round))
                }
                if (dim > 0) drawRect(Color.Black.copy(alpha = dim))
            }
        }
    }
    }
    val controls = @Composable {
    Text(if (slow) "The camera isn't answering. Another app may be using it." else if (!live) "Waking the camera…" else if (shooting) "Got it…" else if (quad != null) (if (Store.auto) "Hold still" else "There it is. Take the photo") else "Point at a page. A darker table helps", Modifier.fillMaxWidth().padding(top = 10.dp), textAlign = TextAlign.Center, style = MaterialTheme.typography.titleMedium)
    Row(Modifier.fillMaxWidth().padding(24.dp, 16.dp), Arrangement.SpaceBetween, Alignment.CenterVertically) {
        Box(Modifier.size(92.dp, 80.dp)) {
            val last = pages.lastOrNull()
            if (last != null) {
                // Each new page drops onto the pile.
                val drop = remember { Animatable(1f) }
                LaunchedEffect(pages.size) { drop.snapTo(1.5f); drop.animateTo(1f, spring(.55f, 380f)) }
                Leaf(doc!!, last, Modifier.size(62.dp, 80.dp).graphicsLayer { scaleX = drop.value; scaleY = drop.value; rotationZ = (drop.value - 1f) * -30f }.clickable(onClickLabel = "Open scan", onClick = ::finish).semantics { contentDescription = count(pages.size, "page") + " so far" }, under = pages.size - 1)
                Text("${pages.size}", Modifier.align(Alignment.BottomEnd).clip(Pebble).background(Sprout).padding(horizontal = 11.dp, vertical = 2.dp).clearAndSetSemantics { }, color = Soil, style = MaterialTheme.typography.titleMedium)
            }
        }
        val press by animateFloatAsState(if (shooting) .88f else 1f, label = "press")
        Box(Modifier.size(84.dp).graphicsLayer { scaleX = press; scaleY = press }.border(3.5.dp, Color(0xFFF1F5E8), Pebble).padding(9.dp).clip(Pebble).background(if (shooting || !live) Color(0xFF6B6E60) else Color(0xFFF1F5E8)).clickable(enabled = live && !shooting, role = Role.Button) { shoot() }.semantics { contentDescription = "Take photo" })
        Box(Modifier.width(92.dp), Alignment.CenterEnd) { if (pages.isNotEmpty()) Press("Done", color = Sprout, on = Soil, onClick = ::finish) }
    }
    }
    if (wide) Row(Modifier.weight(1f)) {
        preview(Modifier.weight(1f).fillMaxHeight())
        Column(Modifier.width(300.dp).fillMaxHeight(), Arrangement.SpaceBetween) { top(); Column { controls() } }
    } else { top(); preview(Modifier.weight(1f).fillMaxWidth()); controls() }
}
