package io.github.caolib.kira

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.nio.ByteBuffer
import java.nio.channels.FileChannel
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * Off-UI-thread native image codec bridge for super-resolution.
 *
 * Decodes source manga images directly from disk into temporary raw RGBA8888
 * files and encodes upscaled raw RGBA8888 output directly into lossy WebP
 * files using Android's native BitmapFactory / Bitmap.compress. This keeps
 * large pixel buffers completely out of Flutter's UI Isolate and avoids GPU
 * readback / main-thread PNG encoding stalls.
 */
internal object SrImageCodecChannel {
    private const val CHANNEL_NAME = "io.github.caolib.kira/sr_image_codec"
    private val mainHandler = Handler(Looper.getMainLooper())
    private val worker: ExecutorService = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "kira-sr-image-codec").apply {
            isDaemon = true
            priority = Thread.NORM_PRIORITY - 1
        }
    }

    fun configure(engine: FlutterEngine) {
        MethodChannel(
            engine.dartExecutor.binaryMessenger,
            CHANNEL_NAME,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "decodeToRawFile" -> {
                    val inputPath = call.argument<String>("inputPath")
                    val rawOutPath = call.argument<String>("rawOutPath")
                    val scale = call.argument<Int>("scale") ?: 2
                    val onlyLowRes = call.argument<Boolean>("onlyLowRes") ?: true
                    val lowResThreshold = call.argument<Int>("lowResThreshold") ?: 1200
                    val maxInputPixels = call.argument<Int>("maxInputPixels") ?: 3500000
                    val maxOutputPixels = call.argument<Int>("maxOutputPixels") ?: (12 * 1024 * 1024)
                    val maxDimension = call.argument<Int>("maxDimension") ?: 16384
                    if (inputPath.isNullOrEmpty() || rawOutPath.isNullOrEmpty()) {
                        result.error("bad_request", "Missing inputPath or rawOutPath", null)
                        return@setMethodCallHandler
                    }
                    worker.execute {
                        val response = try {
                            decodeToRawFile(
                                inputPath = inputPath,
                                rawOutPath = rawOutPath,
                                scale = scale,
                                onlyLowRes = onlyLowRes,
                                lowResThreshold = lowResThreshold,
                                maxInputPixels = maxInputPixels,
                                maxOutputPixels = maxOutputPixels,
                                maxDimension = maxDimension,
                            )
                        } catch (t: Throwable) {
                            mapOf(
                                "status" to "error",
                                "error" to "${t.javaClass.simpleName}: ${t.message}",
                            )
                        }
                        mainHandler.post { result.success(response) }
                    }
                }

                "encodeRawFileToWebp" -> {
                    val rawInPath = call.argument<String>("rawInPath")
                    val outputPath = call.argument<String>("outputPath")
                    val width = call.argument<Int>("width") ?: 0
                    val height = call.argument<Int>("height") ?: 0
                    val quality = call.argument<Int>("quality") ?: 91
                    val deleteRawAfter = call.argument<Boolean>("deleteRawAfter") ?: true
                    if (rawInPath.isNullOrEmpty() || outputPath.isNullOrEmpty() || width <= 0 || height <= 0) {
                        result.error("bad_request", "Invalid encode arguments", null)
                        return@setMethodCallHandler
                    }
                    worker.execute {
                        val response = try {
                            encodeRawFileToWebp(
                                rawInPath = rawInPath,
                                outputPath = outputPath,
                                width = width,
                                height = height,
                                quality = quality,
                                deleteRawAfter = deleteRawAfter,
                            )
                        } catch (t: Throwable) {
                            mapOf(
                                "status" to "error",
                                "error" to "${t.javaClass.simpleName}: ${t.message}",
                            )
                        }
                        mainHandler.post { result.success(response) }
                    }
                }

                else -> result.notImplemented()
            }
        }
    }

    private fun decodeToRawFile(
        inputPath: String,
        rawOutPath: String,
        scale: Int,
        onlyLowRes: Boolean,
        lowResThreshold: Int,
        maxInputPixels: Int,
        maxOutputPixels: Int,
        maxDimension: Int,
    ): Map<String, Any?> {
        val srcFile = File(inputPath)
        if (!srcFile.exists() || srcFile.length() <= 0L) {
            return mapOf("status" to "error", "error" to "Source image file missing")
        }

        val boundsOpts = BitmapFactory.Options().apply {
            inJustDecodeBounds = true
        }
        BitmapFactory.decodeFile(inputPath, boundsOpts)
        val origW = boundsOpts.outWidth
        val origH = boundsOpts.outHeight
        if (origW <= 0 || origH <= 0) {
            return mapOf("status" to "error", "error" to "Failed to decode image bounds")
        }

        if (onlyLowRes && scale > 1 && minOf(origW, origH) >= lowResThreshold) {
            return mapOf(
                "status" to "skipped_high_res",
                "width" to origW,
                "height" to origH,
            )
        }

        val safeScale = scale.coerceIn(1, 4).toLong()
        val outW = origW.toLong() * safeScale
        val outH = origH.toLong() * safeScale
        val inPixels = origW.toLong() * origH.toLong()
        val outPixels = outW * outH
        if (origW > maxDimension ||
            origH > maxDimension ||
            outW > maxDimension ||
            outH > maxDimension ||
            inPixels > maxInputPixels.toLong() ||
            outPixels > maxOutputPixels.toLong()
        ) {
            return mapOf(
                "status" to "too_large",
                "width" to origW,
                "height" to origH,
            )
        }

        val decodeOpts = BitmapFactory.Options().apply {
            inPreferredConfig = Bitmap.Config.ARGB_8888
            inScaled = false
            inMutable = false
        }
        val decoded = BitmapFactory.decodeFile(inputPath, decodeOpts)
            ?: return mapOf("status" to "error", "error" to "BitmapFactory returned null")

        var rgbaBitmap = decoded
        try {
            if (decoded.config != Bitmap.Config.ARGB_8888) {
                rgbaBitmap = decoded.copy(Bitmap.Config.ARGB_8888, false)
                    ?: return mapOf("status" to "error", "error" to "Failed to convert bitmap to ARGB_8888")
                decoded.recycle()
            }

            val width = rgbaBitmap.width
            val height = rgbaBitmap.height
            val byteCount = width * height * 4
            val buffer = ByteBuffer.allocate(byteCount)
            rgbaBitmap.copyPixelsToBuffer(buffer)

            val outFile = File(rawOutPath)
            outFile.parentFile?.mkdirs()
            val tmpFile = File("$rawOutPath.${System.nanoTime()}.tmp")
            try {
                FileOutputStream(tmpFile).use { fos ->
                    fos.write(buffer.array(), 0, byteCount)
                }
                moveAtomically(tmpFile, outFile)
            } catch (t: Throwable) {
                tmpFile.delete()
                throw t
            }
            return mapOf(
                "status" to "ok",
                "width" to width,
                "height" to height,
            )
        } finally {
            if (!rgbaBitmap.isRecycled) {
                rgbaBitmap.recycle()
            }
        }
    }

    private fun encodeRawFileToWebp(
        rawInPath: String,
        outputPath: String,
        width: Int,
        height: Int,
        quality: Int,
        deleteRawAfter: Boolean,
    ): Map<String, Any?> {
        val rawFile = File(rawInPath)
        val expectedBytes = width.toLong() * height.toLong() * 4L
        if (!rawFile.exists() || rawFile.length() != expectedBytes) {
            return mapOf("status" to "error", "error" to "Raw RGBA file missing or size mismatch")
        }

        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        val targetFile = File(outputPath)
        targetFile.parentFile?.mkdirs()
        val tmpFile = File("$outputPath.${System.nanoTime()}.tmp")
        try {
            FileInputStream(rawFile).use { fis ->
                val channel = fis.channel
                val mapped = channel.map(FileChannel.MapMode.READ_ONLY, 0L, expectedBytes)
                bitmap.copyPixelsFromBuffer(mapped)
            }

            val format = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                Bitmap.CompressFormat.WEBP_LOSSY
            } else {
                @Suppress("DEPRECATION")
                Bitmap.CompressFormat.WEBP
            }
            val clampedQuality = quality.coerceIn(75, 100)
            FileOutputStream(tmpFile).use { fos ->
                if (!bitmap.compress(format, clampedQuality, fos)) {
                    throw IllegalStateException("Bitmap.compress(WEBP) returned false")
                }
                fos.flush()
            }
            moveAtomically(tmpFile, targetFile)
            return mapOf(
                "status" to "ok",
                "bytes" to targetFile.length().toInt(),
            )
        } catch (t: Throwable) {
            tmpFile.delete()
            throw t
        } finally {
            if (!bitmap.isRecycled) {
                bitmap.recycle()
            }
            if (deleteRawAfter) {
                rawFile.delete()
            }
        }
    }

    private fun moveAtomically(src: File, dst: File) {
        if (src.renameTo(dst)) return
        if (dst.exists()) {
            dst.delete()
            if (src.renameTo(dst)) return
        }
        src.copyTo(dst, overwrite = true)
        src.delete()
    }
}
