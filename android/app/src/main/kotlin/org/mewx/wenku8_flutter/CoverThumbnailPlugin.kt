package org.mewx.wenku8_flutter

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Shader
import android.graphics.Typeface
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.text.BreakIterator
import java.util.Locale
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import kotlin.math.max
import kotlin.math.min

/**
 * Encodes compact WebP cover thumbnails and renders vertical Songti hardcover
 * faces for coverless books on native background threads, keeping Flutter's UI
 * and raster threads completely free of font shaping and GPU readback work.
 */
class CoverThumbnailPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private var channel: MethodChannel? = null
    private var executor: ExecutorService? = null
    private var typoExecutor: ExecutorService? = null
    private var appContext: Context? = null
    private var bundledSerifAssetPath: String? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    @Volatile
    private var cachedSerifTypeface: Typeface? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        appContext = binding.applicationContext
        bundledSerifAssetPath = binding.flutterAssets.getAssetFilePathByName(
            "assets/fonts/SourceHanSerifCN-Regular.otf",
        )
        executor = Executors.newSingleThreadExecutor { runnable ->
            Thread(runnable, "wenku-cover-thumb").apply {
                priority = Thread.MIN_PRIORITY
                isDaemon = true
            }
        }
        var typoId = 0
        typoExecutor = Executors.newFixedThreadPool(2) { runnable ->
            Thread(runnable, "wenku-typo-cover-${++typoId}").apply {
                priority = (Thread.NORM_PRIORITY - 1).coerceAtLeast(Thread.MIN_PRIORITY)
                isDaemon = true
            }
        }
        channel = MethodChannel(binding.binaryMessenger, "org.mewx.wenku8/cover_thumbnail").also {
            it.setMethodCallHandler(this)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
        executor?.shutdownNow()
        executor = null
        typoExecutor?.shutdownNow()
        typoExecutor = null
        appContext = null
        bundledSerifAssetPath = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "encodeThumbnail" -> handleEncodeThumbnail(call, result)
            "renderTypographicCover" -> handleRenderTypographicCover(call, result)
            else -> result.notImplemented()
        }
    }

    private fun handleEncodeThumbnail(call: MethodCall, result: MethodChannel.Result) {
        val sourcePath = call.argument<String>("sourcePath")
        val sourceBytes = call.argument<ByteArray>("sourceBytes")
        val targetPath = call.argument<String>("targetPath")
        val maxWidth = (call.argument<Int>("maxWidth") ?: 384).coerceIn(120, 768)
        val quality = (call.argument<Int>("quality") ?: 82).coerceIn(50, 95)
        val worker = executor
        if (targetPath.isNullOrEmpty() || (sourcePath.isNullOrEmpty() && sourceBytes == null) || worker == null) {
            result.success(false)
            return
        }
        worker.execute {
            val ok = try {
                encodeToFile(sourcePath, sourceBytes, File(targetPath), maxWidth, quality)
            } catch (_: Throwable) {
                false
            }
            mainHandler.post {
                try {
                    result.success(ok)
                } catch (_: Throwable) {
                }
            }
        }
    }

    private fun handleRenderTypographicCover(call: MethodCall, result: MethodChannel.Result) {
        val title = call.argument<String>("title") ?: ""
        val author = call.argument<String>("author") ?: ""
        val targetPath = call.argument<String>("targetPath")
        val width = (call.argument<Int>("width") ?: 420).coerceIn(180, 720)
        val height = (call.argument<Int>("height") ?: 574).coerceIn(246, 984)
        val quality = (call.argument<Int>("quality") ?: 88).coerceIn(60, 95)
        val localeTag = call.argument<String>("locale") ?: "zh-CN"
        val worker = typoExecutor
        if (targetPath.isNullOrEmpty() || worker == null) {
            result.success(false)
            return
        }
        worker.execute {
            val ok = try {
                renderTypographicToFile(
                    title = title,
                    author = author,
                    targetFile = File(targetPath),
                    width = width,
                    height = height,
                    quality = quality,
                    localeTag = localeTag,
                )
            } catch (_: Throwable) {
                false
            }
            mainHandler.post {
                try {
                    result.success(ok)
                } catch (_: Throwable) {
                }
            }
        }
    }

    private fun encodeToFile(
        sourcePath: String?,
        sourceBytes: ByteArray?,
        targetFile: File,
        maxWidth: Int,
        quality: Int,
    ): Boolean {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        if (!sourcePath.isNullOrEmpty()) {
            BitmapFactory.decodeFile(sourcePath, bounds)
        } else if (sourceBytes != null) {
            BitmapFactory.decodeByteArray(sourceBytes, 0, sourceBytes.size, bounds)
        }
        val srcW = bounds.outWidth
        val srcH = bounds.outHeight
        if (srcW <= 0 || srcH <= 0) return false

        // Cap decoded bitmap pixels (~12 MiB ARGB_8888) so narrow ultra-tall
        // covers cannot trigger multi-dozen-MB allocations, while leaving
        // normal-aspect book covers untouched.
        val maxDecodePixels = 3_000_000L
        var sampleSize = 1
        while (sampleSize < 16384) {
            val nextSample = sampleSize * 2
            val byWidth = (srcW / nextSample) >= maxWidth
            val sampledW = (srcW / sampleSize).toLong().coerceAtLeast(1L)
            val sampledH = (srcH / sampleSize).toLong().coerceAtLeast(1L)
            val byPixels = sampledW * sampledH > maxDecodePixels &&
                (srcW / nextSample) >= 1 &&
                (srcH / nextSample) >= 1
            if (!byWidth && !byPixels) break
            sampleSize = nextSample
        }
        val decodeOptions = BitmapFactory.Options().apply {
            inSampleSize = sampleSize
            inPreferredConfig = Bitmap.Config.ARGB_8888
        }
        val decoded = if (!sourcePath.isNullOrEmpty()) {
            BitmapFactory.decodeFile(sourcePath, decodeOptions)
        } else {
            BitmapFactory.decodeByteArray(sourceBytes!!, 0, sourceBytes.size, decodeOptions)
        } ?: return false

        var scaled: Bitmap? = null
        try {
            val outputBitmap = if (decoded.width > maxWidth) {
                val targetHeight = ((decoded.height.toDouble() * maxWidth) / decoded.width)
                    .toInt()
                    .coerceAtLeast(1)
                scaled = Bitmap.createScaledBitmap(decoded, maxWidth, targetHeight, true)
                scaled
            } else {
                decoded
            }
            targetFile.parentFile?.mkdirs()
            val stage = File(targetFile.parentFile, "${targetFile.name}.tmp")
            val format = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                Bitmap.CompressFormat.WEBP_LOSSY
            } else {
                @Suppress("DEPRECATION")
                Bitmap.CompressFormat.WEBP
            }
            var compressed = false
            FileOutputStream(stage).use { out ->
                compressed = outputBitmap.compress(format, quality, out)
            }
            if (!compressed || stage.length() <= 0L) {
                stage.delete()
                return false
            }
            if (targetFile.exists()) targetFile.delete()
            if (!stage.renameTo(targetFile)) {
                stage.delete()
                return false
            }
            return true
        } finally {
            if (scaled != null && scaled !== decoded) {
                scaled.recycle()
            }
            decoded.recycle()
        }
    }

    private fun getSerifTypeface(): Typeface {
        cachedSerifTypeface?.let { return it }
        synchronized(this) {
            cachedSerifTypeface?.let { return it }
            val loaded = loadSerifTypeface()
            cachedSerifTypeface = loaded
            return loaded
        }
    }

    private fun loadSerifTypeface(): Typeface {
        val ctx = appContext
        val assetPath = bundledSerifAssetPath
        if (ctx != null && !assetPath.isNullOrEmpty()) {
            try {
                return Typeface.createFromAsset(ctx.assets, assetPath)
            } catch (_: Throwable) {
            }
        }
        val systemSerifCjk = File("/system/fonts/NotoSerifCJK-Regular.ttc")
        if (systemSerifCjk.exists()) {
            try {
                return Typeface.createFromFile(systemSerifCjk)
            } catch (_: Throwable) {
            }
        }
        return try {
            Typeface.create(Typeface.SERIF, Typeface.NORMAL)
        } catch (_: Throwable) {
            Typeface.DEFAULT
        }
    }

    private data class VerticalPiece(
        val glyphs: List<String>,
        val rotatedText: String?,
        val rotated: Boolean,
        val padTop: Float,
        val padBottom: Float,
        val width: Float,
        val height: Float,
        val step: Float,
    )

    private data class VerticalColumn(
        val pieces: List<VerticalPiece>,
        val width: Float,
        val height: Float,
        val paint: Paint,
        val topOffset: Float,
        val gapAfter: Float,
    )

    private fun renderTypographicToFile(
        title: String,
        author: String,
        targetFile: File,
        width: Int,
        height: Int,
        quality: Int,
        localeTag: String,
    ): Boolean {
        if (targetFile.exists() && targetFile.length() > 0L) {
            return true
        }
        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        try {
            val canvas = Canvas(bitmap)
            val logicalW = 120f
            val logicalH = 164f
            canvas.scale(width / logicalW, height / logicalH)

            // Dark charcoal hardcover gradient matching _HardcoverTypographicFace.
            val bgPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                shader = LinearGradient(
                    0f,
                    0f,
                    logicalW,
                    logicalH,
                    intArrayOf(0xFF303238.toInt(), 0xFF23252A.toInt(), 0xFF1B1D22.toInt()),
                    floatArrayOf(0f, 0.52f, 1f),
                    Shader.TileMode.CLAMP,
                )
            }
            canvas.drawRect(0f, 0f, logicalW, logicalH, bgPaint)

            val locale = Locale.forLanguageTag(localeTag)
            val titleRuns = splitVerticalRuns(title, locale)
            val subtitleRuns = if (author.trim().isNotEmpty()) {
                splitVerticalRuns(author, locale)
            } else {
                emptyList()
            }

            val maxPerColumn = 7
            val singleWithClosing = titleRuns.size == maxPerColumn + 1 &&
                ORPHAN_CLOSE.contains(titleRuns.last())
            val effectiveFirstLimit = if (singleWithClosing) maxPerColumn + 1 else maxPerColumn
            val allowTwoColumns = titleRuns.size > effectiveFirstLimit
            val firstEnd = min(titleRuns.size, effectiveFirstLimit)
            val secondEnd = if (allowTwoColumns) {
                min(titleRuns.size, effectiveFirstLimit + maxPerColumn)
            } else {
                firstEnd
            }
            val overflowed = if (allowTwoColumns) {
                titleRuns.size > effectiveFirstLimit + maxPerColumn
            } else {
                titleRuns.size > effectiveFirstLimit
            }

            val titleSize = (logicalW * 0.110f).coerceIn(7.5f, 21.0f)
            val subtitleSize = (logicalW * 0.050f).coerceIn(5.0f, 9.5f)
            val titlePaint = makeTextPaint(titleSize, 0xFFF0F2F6.toInt(), locale)
            val subtitlePaint = makeTextPaint(subtitleSize, 0x75FFFFFF, locale)

            val colGap = (logicalW * 0.040f).coerceIn(2.5f, 7.0f)
            val subGap = (logicalW * 0.055f).coerceIn(3.5f, 9.0f)

            val columns = ArrayList<VerticalColumn>(3)
            if (subtitleRuns.isNotEmpty()) {
                columns.add(
                    layoutColumn(
                        runs = subtitleRuns,
                        start = 0,
                        end = min(subtitleRuns.size, 8),
                        paint = subtitlePaint,
                        lineHeight = 1.22f,
                        ellipsize = subtitleRuns.size > 8,
                        topOffset = titleSize * 0.14f,
                        gapAfter = subGap,
                    ),
                )
            }
            if (secondEnd > firstEnd) {
                columns.add(
                    layoutColumn(
                        runs = titleRuns,
                        start = firstEnd,
                        end = secondEnd,
                        paint = titlePaint,
                        lineHeight = 1.12f,
                        ellipsize = overflowed,
                        topOffset = 0f,
                        gapAfter = colGap,
                    ),
                )
            }
            if (firstEnd > 0) {
                columns.add(
                    layoutColumn(
                        runs = titleRuns,
                        start = 0,
                        end = firstEnd,
                        paint = titlePaint,
                        lineHeight = 1.12f,
                        ellipsize = !allowTwoColumns && overflowed,
                        topOffset = 0f,
                        gapAfter = 0f,
                    ),
                )
            }

            if (columns.isNotEmpty()) {
                var rowW = 0f
                var rowH = 0f
                for (i in columns.indices) {
                    val col = columns[i]
                    rowW += col.width
                    if (i + 1 < columns.size) rowW += col.gapAfter
                    val h = col.topOffset + col.height
                    if (h > rowH) rowH = h
                }

                val padLeft = logicalW * 0.16f
                val padTop = logicalH * 0.11f
                val padRight = logicalW * 0.135f
                val padBottom = logicalH * 0.12f
                val availW = max(1f, logicalW - padLeft - padRight)
                val availH = max(1f, logicalH - padTop - padBottom)
                val fitScale = if (rowW > 0f && rowH > 0f) {
                    min(1f, min(availW / rowW, availH / rowH))
                } else {
                    1f
                }

                canvas.save()
                canvas.translate(logicalW - padRight - rowW * fitScale, padTop)
                if (fitScale != 1f) canvas.scale(fitScale, fitScale)
                var x = 0f
                for (i in columns.indices) {
                    val col = columns[i]
                    paintColumn(canvas, col, x, col.topOffset)
                    x += col.width
                    if (i + 1 < columns.size) x += col.gapAfter
                }
                canvas.restore()
            }

            targetFile.parentFile?.mkdirs()
            val stage = File(
                targetFile.parentFile,
                "${targetFile.name}.${Thread.currentThread().id}.tmp",
            )
            val format = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                Bitmap.CompressFormat.WEBP_LOSSY
            } else {
                @Suppress("DEPRECATION")
                Bitmap.CompressFormat.WEBP
            }
            var compressed = false
            FileOutputStream(stage).use { out ->
                compressed = bitmap.compress(format, quality, out)
            }
            if (!compressed || stage.length() <= 0L) {
                stage.delete()
                return false
            }
            if (targetFile.exists()) {
                stage.delete()
                return targetFile.length() > 0L
            }
            if (!stage.renameTo(targetFile)) {
                stage.delete()
                return targetFile.exists() && targetFile.length() > 0L
            }
            return true
        } finally {
            bitmap.recycle()
        }
    }

    private fun makeTextPaint(textSize: Float, color: Int, locale: Locale): Paint {
        return Paint(Paint.ANTI_ALIAS_FLAG or Paint.SUBPIXEL_TEXT_FLAG or Paint.LINEAR_TEXT_FLAG).apply {
            this.typeface = getSerifTypeface()
            this.textSize = textSize
            this.color = color
            this.textLocale = locale
        }
    }

    private fun layoutColumn(
        runs: List<String>,
        start: Int,
        end: Int,
        paint: Paint,
        lineHeight: Float,
        ellipsize: Boolean,
        topOffset: Float,
        gapAfter: Float,
    ): VerticalColumn {
        val pieces = ArrayList<VerticalPiece>()
        val upright = ArrayList<String>()
        val fontSize = paint.textSize
        val fm = paint.fontMetrics
        val glyphBoxH = fm.descent - fm.ascent
        val step = max(fontSize * lineHeight, glyphBoxH * 0.96f)

        fun flushUpright() {
            if (upright.isEmpty()) return
            var maxW = 0f
            for (g in upright) {
                val w = paint.measureText(g)
                if (w > maxW) maxW = w
            }
            pieces.add(
                VerticalPiece(
                    glyphs = ArrayList(upright),
                    rotatedText = null,
                    rotated = false,
                    padTop = 0f,
                    padBottom = 0f,
                    width = maxW,
                    height = step * upright.size,
                    step = step,
                ),
            )
            upright.clear()
        }

        for (i in start until end) {
            val run = runs[i]
            if (isLatinRun(run)) {
                flushUpright()
                val text = if (run.length > 8) "${run.substring(0, 7)}…" else run
                val rotW = paint.measureText(text)
                val rotH = max(fontSize * 1.05f, glyphBoxH)
                val pad = fontSize * 0.08f
                pieces.add(
                    VerticalPiece(
                        glyphs = emptyList(),
                        rotatedText = text,
                        rotated = true,
                        padTop = pad,
                        padBottom = pad,
                        width = rotH,
                        height = rotW,
                        step = rotH,
                    ),
                )
            } else {
                upright.add(run)
            }
        }
        flushUpright()

        if (ellipsize) {
            val ell = "…"
            val rotW = paint.measureText(ell)
            val rotH = max(fontSize, glyphBoxH)
            pieces.add(
                VerticalPiece(
                    glyphs = emptyList(),
                    rotatedText = ell,
                    rotated = true,
                    padTop = fontSize * 0.12f,
                    padBottom = 0f,
                    width = rotH,
                    height = rotW,
                    step = rotH,
                ),
            )
        }

        var colW = 0f
        var colH = 0f
        for (p in pieces) {
            if (p.width > colW) colW = p.width
            colH += p.padTop + p.height + p.padBottom
        }
        return VerticalColumn(
            pieces = pieces,
            width = colW,
            height = colH,
            paint = paint,
            topOffset = topOffset,
            gapAfter = gapAfter,
        )
    }

    private fun paintColumn(canvas: Canvas, col: VerticalColumn, left: Float, top: Float) {
        val paint = col.paint
        val fm = paint.fontMetrics
        val glyphBoxH = fm.descent - fm.ascent
        var y = top
        for (p in col.pieces) {
            y += p.padTop
            val cx = left + (col.width - p.width) * 0.5f
            if (p.rotated && p.rotatedText != null) {
                canvas.save()
                canvas.translate(cx + p.width, y)
                canvas.rotate(90f)
                val baseline = (p.width - glyphBoxH) * 0.5f - fm.ascent
                canvas.drawText(p.rotatedText, 0f, baseline, paint)
                canvas.restore()
            } else {
                var gy = y
                for (glyph in p.glyphs) {
                    val gw = paint.measureText(glyph)
                    val gx = left + (col.width - gw) * 0.5f
                    val baseline = gy + (p.step - glyphBoxH) * 0.5f - fm.ascent
                    canvas.drawText(glyph, gx, baseline, paint)
                    gy += p.step
                }
            }
            y += p.height + p.padBottom
        }
    }

    private fun splitVerticalRuns(text: String, locale: Locale): List<String> {
        val trimmed = text.trim()
        if (trimmed.isEmpty()) return emptyList()
        val runs = ArrayList<String>()
        val latin = StringBuilder()
        fun flush() {
            if (latin.isEmpty()) return
            val s = latin.toString().trim()
            if (s.isNotEmpty()) runs.add(s)
            latin.setLength(0)
        }

        val iterator = BreakIterator.getCharacterInstance(locale)
        iterator.setText(trimmed)
        var start = iterator.first()
        var end = iterator.next()
        while (end != BreakIterator.DONE) {
            val glyph = trimmed.substring(start, end)
            if (glyph == "\n" || glyph == "\r") {
                flush()
            } else if (isLatinGlyph(glyph)) {
                latin.append(glyph)
            } else if (glyph.trim().isEmpty()) {
                flush()
            } else {
                flush()
                runs.add(verticalGlyph(glyph))
            }
            start = end
            end = iterator.next()
        }
        flush()
        return runs
    }

    companion object {
        private val ORPHAN_CLOSE = setOf("︶", "︼", "︾", "﹀", "﹂", "﹄", "。", "！", "？")

        private fun verticalGlyph(glyph: String): String = when (glyph) {
            "（", "(" -> "︵"
            "）", ")" -> "︶"
            "【", "[" -> "︻"
            "】", "]" -> "︼"
            "《" -> "︽"
            "》" -> "︾"
            "〈" -> "︿"
            "〉" -> "﹀"
            "「" -> "﹁"
            "」" -> "﹂"
            "『" -> "﹃"
            "』" -> "﹄"
            "—", "－", "–" -> "︱"
            else -> glyph
        }

        private fun isAsciiLatinCode(code: Int): Boolean =
            (code in 0x30..0x39) ||
                (code in 0x41..0x5A) ||
                (code in 0x61..0x7A) ||
                code == 0x2E ||
                code == 0x2D ||
                code == 0x5F ||
                code == 0x2B ||
                code == 0x2F ||
                code == 0x23 ||
                code == 0x26 ||
                code == 0x3A

        private fun isLatinGlyph(glyph: String): Boolean {
            if (glyph.isEmpty()) return false
            for (i in 0 until glyph.length) {
                if (!isAsciiLatinCode(glyph[i].code)) return false
            }
            return true
        }

        private fun isLatinRun(run: String): Boolean {
            if (run.isEmpty()) return false
            for (i in 0 until run.length) {
                val c = run[i].code
                if (c < 0x20 || c > 0x7E) return false
            }
            return true
        }
    }
}
