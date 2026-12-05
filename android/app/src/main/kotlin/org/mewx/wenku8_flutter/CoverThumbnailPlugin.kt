package org.mewx.wenku8_flutter

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * Encodes compact WebP cover thumbnails on a low-priority background thread so
 * cold cover loads decode ~15-30 KB thumbnails instead of multi-MB originals.
 */
class CoverThumbnailPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private var channel: MethodChannel? = null
    private var executor: ExecutorService? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        executor = Executors.newSingleThreadExecutor { runnable ->
            Thread(runnable, "wenku-cover-thumb").apply {
                priority = Thread.MIN_PRIORITY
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
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "encodeThumbnail") {
            result.notImplemented()
            return
        }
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
}
