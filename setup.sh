mkdir -p app/src/main/java/com/example/pixelstudio .github/workflows

cat << 'EOF' > settings.gradle.kts
pluginManagement {
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}
dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        google()
        mavenCentral()
    }
}
rootProject.name = "PixelStudioAI"
include(":app")
EOF

cat << 'EOF' > build.gradle.kts
plugins {
    id("com.android.application") version "8.5.2" apply false
    id("org.jetbrains.kotlin.android") version "1.9.24" apply false
}
EOF

cat << 'EOF' > app/build.gradle.kts
plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

android {
    namespace = "com.example.pixelstudio"
    compileSdk = 34

    defaultConfig {
        applicationId = "com.example.pixelstudio"
        minSdk = 24
        targetSdk = 34
        versionCode = 1
        versionName = "1.0"
    }
    buildFeatures { compose = true }
    composeOptions { kotlinCompilerExtensionVersion = "1.5.14" }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17" }
}

dependencies {
    val composeBom = platform("androidx.compose:compose-bom:2024.06.00")
    implementation(composeBom)
    implementation("androidx.activity:activity-compose:1.9.0")
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.material3:material3")
    implementation("com.google.android.gms:play-services-mlkit-subject-segmentation:16.0.0-beta1")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-play-services:1.8.1")
}
EOF

cat << 'EOF' > app/src/main/AndroidManifest.xml
<?xml version="1.0" encoding="utf-8"?>
<manifest xmlns:android="http://schemas.android.com/apk/res/android">
    <uses-permission android:name="android.permission.INTERNET" />
    <uses-permission android:name="android.permission.WRITE_EXTERNAL_STORAGE" android:maxSdkVersion="28" />
    <application
        android:allowBackup="true"
        android:label="PixelStudio AI"
        android:supportsRtl="true"
        android:theme="@android:style/Theme.Material.Light.NoActionBar">
        <meta-data
            android:name="com.google.mlkit.vision.DEPENDENCIES"
            android:value="subject_segment" />
        <activity android:name=".MainActivity" android:exported="true">
            <intent-filter>
                <action android:name="android.intent.action.MAIN" />
                <category android:name="android.intent.category.LAUNCHER" />
            </intent-filter>
        </activity>
    </application>
</manifest>
EOF

cat << 'EOF' > app/src/main/java/com/example/pixelstudio/MainActivity.kt
package com.example.pixelstudio

import android.content.ContentValues
import android.content.Context
import android.graphics.*
import android.graphics.Canvas as AndroidCanvas
import android.graphics.Color as AndroidColor
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.MediaStore
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.segmentation.subject.SubjectSegmentation
import com.google.mlkit.vision.segmentation.subject.SubjectSegmenterOptions
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.tasks.await
import kotlinx.coroutines.withContext
import kotlin.math.min
import kotlin.math.roundToInt

enum class BgPreset(val label: String, val c1: Int?, val c2: Int?) {
    TRANSPARENT("โปร่งใส", null, null),
    WHITE("ขาวคลีน", AndroidColor.WHITE, AndroidColor.WHITE),
    STUDIO("สตูดิโอ", 0xFFF5F5F7.toInt(), 0xFFD2D6DC.toInt()),
    PEACH("พีช", 0xFFFFECD2.toInt(), 0xFFFCB69F.toInt()),
    GOLD("ครีมทอง", 0xFFFFFBF0.toInt(), 0xFFE6D5B8.toInt()),
    DARK("ดำพรีเมียม", 0xFF232526.toInt(), 0xFF111214.toInt())
}

enum class AspectPreset(val label: String, val w: Float, val h: Float) {
    SQUARE("1:1 สินค้า", 1f, 1f),
    PORTRAIT("4:5 โพสต์", 4f, 5f),
    STORY("9:16 สตอรี่", 9f, 16f)
}

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent { MaterialTheme(colorScheme = darkColorScheme()) { PixelStudioScreen() } }
    }
}

@Composable
fun PixelStudioScreen() {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var subjectBitmap by remember { mutableStateOf<Bitmap?>(null) }
    var busy by remember { mutableStateOf(false) }
    var status by remember { mutableStateOf("") }
    var bg by remember { mutableStateOf(BgPreset.WHITE) }
    var aspect by remember { mutableStateOf(AspectPreset.SQUARE) }
    var shadow by remember { mutableFloatStateOf(24f) }
    var scale by remember { mutableFloatStateOf(0.82f) }
    var offset by remember { mutableStateOf(Offset.Zero) }
    var brushMode by remember { mutableStateOf(false) }
    var brushSize by remember { mutableFloatStateOf(40f) }
    var previewPos by remember { mutableStateOf<Offset?>(null) }
    var tick by remember { mutableIntStateOf(0) }

    val segmenter = remember {
        SubjectSegmentation.getClient(SubjectSegmenterOptions.Builder().enableForegroundBitmap().build())
    }

    val singlePicker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri != null) scope.launch {
            busy = true; status = "AI กำลังลบพื้นหลัง..."
            loadBitmap(context, uri)?.let {
                subjectBitmap = cutSubject(segmenter, it)
                scale = 0.82f; offset = Offset.Zero; tick++
            }
            busy = false
        }
    }

    val batchPicker = rememberLauncherForActivityResult(ActivityResultContracts.PickMultipleVisualMedia(20)) { uris ->
        if (uris.isNotEmpty()) scope.launch {
            busy = true
            val sem = Semaphore(2)
            var saved = 0
            uris.forEachIndexed { i, u ->
                status = "กำลังประมวลผลกลุ่ม ${i + 1}/${uris.size}..."
                sem.withPermit {
                    loadBitmap(context, u)?.let { raw ->
                        val cut = cutSubject(segmenter, raw)
                        val out = renderOutput(cut, aspect, bg, shadow, 0.82f, Offset.Zero)
                        if (savePng(context, out, "PixelStudio_Batch_${System.currentTimeMillis()}_$i")) saved++
                    }
                }
            }
            busy = false
            Toast.makeText(context, "บันทึกสำเร็จ $saved รูป", Toast.LENGTH_LONG).show()
        }
    }

    Scaffold(
        containerColor = Color(0xFF0F1115),
        topBar = {
            Row(
                Modifier.fillMaxWidth().padding(14.dp),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text("PixelStudio AI", color = Color.White, fontSize = 19.sp, fontWeight = FontWeight.Bold)
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedButton(onClick = {
                        batchPicker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
                    }) { Text("ทำหลายรูป") }
                    Button(
                        enabled = subjectBitmap != null && !busy,
                        onClick = {
                            val bmp = subjectBitmap ?: return@Button
                            scope.launch {
                                busy = true; status = "กำลังบันทึกภาพ HD..."
                                val out = renderOutput(bmp, aspect, bg, shadow, scale, offset)
                                val ok = savePng(context, out, "PixelStudio_${System.currentTimeMillis()}")
                                busy = false
                                Toast.makeText(context, if (ok) "บันทึก PNG แล้ว" else "เกิดข้อผิดพลาด", Toast.LENGTH_SHORT).show()
                            }
                        }
                    ) { Text("บันทึก HD") }
                }
            }
        }
    ) { pad ->
        Column(Modifier.fillMaxSize().padding(pad).padding(horizontal = 14.dp)) {
            Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
                if (subjectBitmap == null && !busy) {
                    Column(
                        horizontalAlignment = Alignment.CenterHorizontally,
                        modifier = Modifier.clip(RoundedCornerShape(24.dp)).background(Color(0xFF1B1F27))
                            .clickable { singlePicker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)) }
                            .padding(32.dp)
                    ) {
                        Text("+ เลือกรูปเพื่อไดคัท AI", color = Color.White, fontSize = 18.sp, fontWeight = FontWeight.SemiBold)
                        Spacer(Modifier.height(6.dp))
                        Text("ลบพื้นหลัง ใส่เงาสตูดิโอ และทำหลายรูปพร้อมกัน", color = Color.Gray, fontSize = 13.sp)
                    }
                } else if (subjectBitmap != null) {
                    val bmp = subjectBitmap!!
                    val rev = tick
                    Canvas(
                        modifier = Modifier.aspectRatio(aspect.w / aspect.h).fillMaxSize()
                            .clip(RoundedCornerShape(16.dp)).border(1.dp, Color(0xFF2D3340), RoundedCornerShape(16.dp))
                            .pointerInput(brushMode, brushSize, scale, offset) {
                                if (brushMode) {
                                    detectDragGestures(
                                        onDragStart = { previewPos = it },
                                        onDragEnd = { previewPos = null },
                                        onDragCancel = { previewPos = null },
                                        onDrag = { ch, _ ->
                                            ch.consume(); previewPos = ch.position
                                            erasePixels(bmp, ch.position, size.width.toFloat(), size.height.toFloat(), scale, offset, brushSize)
                                            tick++
                                        }
                                    )
                                } else {
                                    detectTransformGestures { _, pan, zoom, _ ->
                                        scale = (scale * zoom).coerceIn(0.25f, 3f)
                                        offset = Offset(offset.x + pan.x / size.width.coerceAtLeast(1), offset.y + pan.y / size.height.coerceAtLeast(1))
                                    }
                                }
                            }
                    ) {
                        if (rev >= 0) {
                            if (bg == BgPreset.TRANSPARENT) {
                                val t = 24f
                                for (r in 0..(size.height / t).toInt()) for (c in 0..(size.width / t).toInt()) {
                                    drawRect(if ((r + c) % 2 == 0) Color(0xFFE2E5EC) else Color(0xFFC5CAD6), Offset(c * t, r * t), Size(t, t))
                                }
                            } else {
                                drawRect(Brush.verticalGradient(listOf(Color(bg.c1!!), Color(bg.c2!!))))
                            }
                            val fit = min(size.width / bmp.width, size.height / bmp.height) * scale
                            val dw = (bmp.width * fit).roundToInt().coerceAtLeast(1)
                            val dh = (bmp.height * fit).roundToInt().coerceAtLeast(1)
                            val lx = ((size.width - dw) / 2f + offset.x * size.width).roundToInt()
                            val ty = ((size.height - dh) / 2f + offset.y * size.height).roundToInt()
                            if (shadow > 1f) {
                                drawOval(Color.Black.copy(alpha = (shadow / 80f).coerceIn(0f, 0.45f)), Offset(lx + dw * 0.1f, ty + dh * 0.88f), Size(dw * 0.8f, dh * 0.12f))
                            }
                            drawImage(bmp.asImageBitmap(), dstOffset = IntOffset(lx, ty), dstSize = IntSize(dw, dh))
                            previewPos?.let { drawCircle(Color.White, brushSize, it, style = Stroke(3f)) }
                        }
                    }
                }
                if (busy) {
                    Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.65f)), contentAlignment = Alignment.Center) {
                        Column(horizontalAlignment = Alignment.CenterHorizontally) {
                            CircularProgressIndicator(); Spacer(Modifier.height(10.dp)); Text(status, color = Color.White)
                        }
                    }
                }
            }
            Spacer(Modifier.height(10.dp))
            Column(
                Modifier.fillMaxWidth().clip(RoundedCornerShape(topStart = 20.dp, topEnd = 20.dp)).background(Color(0xFF181B22)).padding(14.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    ChipBtn("ย้าย/ซูม", !brushMode) { brushMode = false }
                    ChipBtn("ยางลบเก็บขอบ", brushMode) { brushMode = true }
                    ChipBtn("เปลี่ยนรูป", false) { singlePicker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)) }
                }
                if (brushMode) {
                    Text("ขนาดหัวแปรง: ${brushSize.roundToInt()} px", color = Color.LightGray, fontSize = 12.sp)
                    Slider(brushSize, { brushSize = it; previewPos = Offset(180f, 180f) }, valueRange = 12f..120f, onValueChangeFinished = { previewPos = null })
                } else {
                    Text("เงาสตูดิโอ: ${shadow.roundToInt()}%", color = Color.LightGray, fontSize = 12.sp)
                    Slider(shadow, { shadow = it }, valueRange = 0f..60f)
                }
                Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    BgPreset.entries.forEach { p -> ChipBtn(p.label, bg == p) { bg = p } }
                }
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    AspectPreset.entries.forEach { a -> ChipBtn(a.label, aspect == a) { aspect = a } }
                }
            }
        }
    }
}

@Composable
private fun ChipBtn(text: String, active: Boolean, onClick: () -> Unit) {
    Box(
        Modifier.clip(CircleShape).background(if (active) MaterialTheme.colorScheme.primary else Color(0xFF262B36))
            .clickable { onClick() }.padding(horizontal = 12.dp, vertical = 6.dp)
    ) { Text(text, color = Color.White, fontSize = 12.sp) }
}

private suspend fun loadBitmap(ctx: Context, uri: Uri): Bitmap? = withContext(Dispatchers.IO) {
    val b = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    ctx.contentResolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, b) }
    var s = 1; while (b.outWidth / s > 2048 || b.outHeight / s > 2048) s *= 2
    val o = BitmapFactory.Options().apply { inSampleSize = s; inPreferredConfig = Bitmap.Config.ARGB_8888 }
    ctx.contentResolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, o) }?.copy(Bitmap.Config.ARGB_8888, true)
}

private suspend fun cutSubject(seg: com.google.mlkit.vision.segmentation.subject.SubjectSegmenter, bmp: Bitmap): Bitmap =
    withContext(Dispatchers.Default) {
        try { seg.process(InputImage.fromBitmap(bmp, 0)).await().foregroundBitmap?.copy(Bitmap.Config.ARGB_8888, true) ?: bmp }
        catch (_: Exception) { bmp }
    }

private fun erasePixels(bmp: Bitmap, pos: Offset, cw: Float, ch: Float, scale: Float, off: Offset, r: Float) {
    val fit = min(cw / bmp.width, ch / bmp.height) * scale
    if (fit <= 0f) return
    val lx = (cw - bmp.width * fit) / 2f + off.x * cw
    val ty = (ch - bmp.height * fit) / 2f + off.y * ch
    AndroidCanvas(bmp).drawCircle((pos.x - lx) / fit, (pos.y - ty) / fit, r / fit, Paint(Paint.ANTI_ALIAS_FLAG).apply {
        xfermode = PorterDuffXfermode(PorterDuff.Mode.CLEAR)
    })
}

private suspend fun renderOutput(sub: Bitmap, asp: AspectPreset, bg: BgPreset, sh: Float, sc: Float, off: Offset): Bitmap =
    withContext(Dispatchers.Default) {
        val w = 1600; val h = (w * (asp.h / asp.w)).roundToInt()
        val out = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        val c = AndroidCanvas(out)
        if (bg != BgPreset.TRANSPARENT) {
            c.drawRect(0f, 0f, w.toFloat(), h.toFloat(), Paint().apply {
                shader = LinearGradient(0f, 0f, 0f, h.toFloat(), bg.c1!!, bg.c2!!, Shader.TileMode.CLAMP)
            })
        }
        val fit = min(w.toFloat() / sub.width, h.toFloat() / sub.height) * sc
        val lx = (w - sub.width * fit) / 2f + off.x * w
        val ty = (h - sub.height * fit) / 2f + off.y * h
        if (sh > 1f) {
            val a = sub.extractAlpha()
            c.drawBitmap(a, Matrix().apply { postScale(fit, fit * 0.25f); postTranslate(lx, ty + sub.height * fit * 0.78f) },
                Paint(Paint.ANTI_ALIAS_FLAG).apply { color = AndroidColor.argb(95, 0, 0, 0); maskFilter = BlurMaskFilter(sh * 1.4f, BlurMaskFilter.Blur.NORMAL) })
            a.recycle()
        }
        c.drawBitmap(sub, Matrix().apply { postScale(fit, fit); postTranslate(lx, ty) }, Paint(Paint.FILTER_BITMAP_FLAG))
        out
    }

private suspend fun savePng(ctx: Context, bmp: Bitmap, name: String): Boolean = withContext(Dispatchers.IO) {
    try {
        val v = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, "$name.png")
            put(MediaStore.Images.Media.MIME_TYPE, "image/png")
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) put(MediaStore.Images.Media.RELATIVE_PATH, Environment.DIRECTORY_PICTURES + "/PixelStudioAI")
        }
        val uri = ctx.contentResolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, v) ?: return@withContext false
        ctx.contentResolver.openOutputStream(uri)?.use { bmp.compress(Bitmap.CompressFormat.PNG, 100, it) }
        true
    } catch (_: Exception) { false }
}
EOF

cat << 'EOF' > .github/workflows/build-apk.yml
name: Build Android APK
on:
  push:
    branches: [ "main", "master" ]
  workflow_dispatch:
jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-java@v4
        with:
          distribution: 'temurin'
          java-version: '17'
      - uses: gradle/actions/setup-gradle@v4
        with:
          gradle-version: '8.7'
      - run: gradle assembleDebug
      - uses: actions/upload-artifact@v4
        with:
          name: PixelStudioAI-APK
          path: app/build/outputs/apk/debug/app-debug.apk
EOF

git add .
git commit -m "Generate PixelStudio AI APK project"
git push
