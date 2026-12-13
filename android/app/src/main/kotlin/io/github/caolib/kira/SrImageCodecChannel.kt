package io.github.caolib.kira

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.Process
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.channels.FileChannel
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger

/**
 * Off-UI-thread native image codec bridge for super-resolution.
 *
 * Uses dedicated decode and encode thread pools so next-page decoding and
 * previous-page JPEG/WebP encoding overlap with GPU inference without starving
 * either side or spiking JVM heap / mmap address space.
 */
internal object SrImageCodecChannel {
    private const val CHANNEL_NAME = "io.github.caolib.kira/sr_image_codec"
    private const val MIN_SR_DIMENSION = 16
    private val mainHandler = Handler(Looper.getMainLooper())
    private val decodeThreadIdx = AtomicInteger(1)
    private val encodeThreadIdx = AtomicInteger(1)

    private fun backgroundThread(name: String, runnable: Runnable): Thread =
        Thread({
            try {
                Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND)
            } catch (_: Throwable) {
            }
            runnable.run()
        }, name).apply {
            isDaemon = true
            priority = Thread.MIN_PRIORITY + 1
        }

    private val decodePool: ExecutorService = Executors.newFixedThreadPool(2) { runnable ->
        backgroundThread("kira-sr-decode-${decodeThreadIdx.getAndIncrement()}", runnable)
    }

    private val encodePool: ExecutorService = Executors.newFixedThreadPool(
        Runtime.getRuntime().availableProcessors().coerceIn(2, 3),
    ) { runnable ->
        backgroundThread("kira-sr-encode-${encodeThreadIdx.getAndIncrement()}", runnable)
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
                    decodePool.execute {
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

                "encodeRawFile", "encodeRawFileToWebp" -> {
                    val rawInPath = call.argument<String>("rawInPath")
                    val outputPath = call.argument<String>("outputPath")
                    val width = call.argument<Int>("width") ?: 0
                    val height = call.argument<Int>("height") ?: 0
                    val format = call.argument<String>("format")
                        ?: if (call.method == "encodeRawFileToWebp") "webp" else "jpeg"
                    val quality = call.argument<Int>("quality")
                        ?: if (format == "jpeg") 92 else 90
                    val deleteRawAfter = call.argument<Boolean>("deleteRawAfter") ?: true
                    val knownOpaque = call.argument<Boolean>("knownOpaque")
                    if (rawInPath.isNullOrEmpty() || outputPath.isNullOrEmpty() || width <= 0 || height <= 0) {
                        result.error("bad_request", "Invalid encode arguments", null)
                        return@setMethodCallHandler
                    }
                    encodePool.execute {
                        val response = try {
                            encodeRawFile(
                                rawInPath = rawInPath,
                                outputPath = outputPath,
                                width = width,
                                height = height,
                                requestedFormat = format,
                                quality = quality,
                                deleteRawAfter = deleteRawAfter,
                                knownOpaque = knownOpaque,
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

        // Guard against tiny divider/banner strips that can shrink to 0 inside UNet downsampling.
        if (origW < MIN_SR_DIMENSION || origH < MIN_SR_DIMENSION) {
            return mapOf(
                "status" to "too_small",
                "width" to origW,
                "height" to origH,
            )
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
            inPremultiplied = false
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
            val tightRowBytes = width * 4
            val byteCount = tightRowBytes * height
            val buffer: ByteBuffer
            if (rgbaBitmap.rowBytes == tightRowBytes) {
                // Allocate direct off-heap buffer to avoid JVM heap spikes on large comic pages.
                buffer = ByteBuffer.allocateDirect(byteCount)
                rgbaBitmap.copyPixelsToBuffer(buffer)
                buffer.flip()
            } else {
                // Handle OEM-padded row strides safely by stripping padding per row.
                val padded = ByteBuffer.allocateDirect(rgbaBitmap.byteCount)
                rgbaBitmap.copyPixelsToBuffer(padded)
                padded.flip()
                buffer = ByteBuffer.allocateDirect(byteCount)
                val rowStride = rgbaBitmap.rowBytes
                val rowTmp = ByteArray(tightRowBytes)
                for (y in 0 until height) {
                    padded.position(y * rowStride)
                    padded.get(rowTmp, 0, tightRowBytes)
                    buffer.put(rowTmp)
                }
                buffer.flip()
            }
            // Free native Bitmap memory immediately before disk I/O to reduce peak RSS.
            if (!rgbaBitmap.isRecycled) {
                rgbaBitmap.recycle()
            }

            val outFile = File(rawOutPath)
            outFile.parentFile?.mkdirs()
            val tmpFile = File("$rawOutPath.${System.nanoTime()}.tmp")
            try {
                FileOutputStream(tmpFile).use { fos ->
                    val channel = fos.channel
                    while (buffer.hasRemaining()) {
                        channel.write(buffer)
                    }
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

    private fun encodeRawFile(
        rawInPath: String,
        outputPath: String,
        width: Int,
        height: Int,
        requestedFormat: String,
        quality: Int,
        deleteRawAfter: Boolean,
        knownOpaque: Boolean? = null,
    ): Map<String, Any?> {
        val rawFile = File(rawInPath)
        val expectedBytes = width.toLong() * height.toLong() * 4L
        if (!rawFile.exists() || rawFile.length() != expectedBytes) {
            return mapOf("status" to "error", "error" to "Raw RGBA file missing or size mismatch")
        }

        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        var actualFormat = requestedFormat.lowercase()
        val wantJpeg = actualFormat == "jpeg" || actualFormat == "jpg"
        var hasTransparency = false
        var targetFile = File(outputPath)
        targetFile.parentFile?.mkdirs()
        var tmpFile = File("$outputPath.${System.nanoTime()}.tmp")
        try {
            // Android Bitmap.Config.ARGB_8888 stores pixels in RGBA_8888 byte order.
            // For opaque images (99%+ of manga pages), straight RGBA == premultiplied RGBA,
            // so mapping read-only + copyPixelsFromBuffer avoids swizzle loops and IntArrays.
            // For translucent images (any alpha != 255), stream 256-row strips through
            // Bitmap.setPixels so Android natively premultiplies straight RGBA into Skia.
            RandomAccessFile(rawFile, "r").use { raf ->
                val mapped = raf.channel.map(
                    FileChannel.MapMode.READ_ONLY,
                    0L,
                    expectedBytes,
                )
                val totalBytes = expectedBytes.toInt()
                if (knownOpaque == true) {
                    hasTransparency = false
                } else {
                    var idx = 3
                    while (idx < totalBytes) {
                        if (mapped.get(idx) != (-1).toByte()) {
                            hasTransparency = true
                            break
                        }
                        idx += 4
                    }
                    mapped.rewind()
                }
                if (!hasTransparency) {
                    bitmap.setHasAlpha(false)
                    bitmap.copyPixelsFromBuffer(mapped)
                } else {
                    val stripRows = minOf(256, height)
                    val rowBytes = width * 4
                    val stripBytes = ByteArray(stripRows * rowBytes)
                    val stripPixels = IntArray(stripRows * width)
                    var y = 0
                    while (y < height) {
                        val rowsToRead = minOf(stripRows, height - y)
                        val bytesToRead = rowsToRead * rowBytes
                        mapped.get(stripBytes, 0, bytesToRead)
                        val pixelCount = rowsToRead * width
                        var bi = 0
                        for (pi in 0 until pixelCount) {
                            val r = stripBytes[bi].toInt() and 0xFF
                            val g = stripBytes[bi + 1].toInt() and 0xFF
                            val b = stripBytes[bi + 2].toInt() and 0xFF
                            val a = stripBytes[bi + 3].toInt() and 0xFF
                            bi += 4
                            stripPixels[pi] = (a shl 24) or (r shl 16) or (g shl 8) or b
                        }
                        bitmap.setPixels(stripPixels, 0, width, 0, y, width, rowsToRead)
                        y += rowsToRead
                    }
                }
            }

            // If JPEG was requested but image has alpha transparency, switch to WebP cleanly.
            val useJpeg = wantJpeg && !hasTransparency
            val compressFormat: Bitmap.CompressFormat
            val clampedQuality: Int
            if (useJpeg) {
                actualFormat = "jpeg"
                compressFormat = Bitmap.CompressFormat.JPEG
                clampedQuality = quality.coerceIn(80, 100)
                if (outputPath.endsWith(".webp", ignoreCase = true)) {
                    val jpgPath = outputPath.substring(0, outputPath.length - 5) + ".jpg"
                    targetFile = File(jpgPath)
                    tmpFile = File("$jpgPath.${System.nanoTime()}.tmp")
                }
            } else {
                actualFormat = "webp"
                compressFormat = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    Bitmap.CompressFormat.WEBP_LOSSY
                } else {
                    @Suppress("DEPRECATION")
                    Bitmap.CompressFormat.WEBP
                }
                clampedQuality = quality.coerceIn(75, 100)
                if (outputPath.endsWith(".jpg", ignoreCase = true) ||
                    outputPath.endsWith(".jpeg", ignoreCase = true)
                ) {
                    val base = outputPath.substringBeforeLast('.')
                    val webpPath = "$base.webp"
                    targetFile = File(webpPath)
                    tmpFile = File("$webpPath.${System.nanoTime()}.tmp")
                }
            }

            FileOutputStream(tmpFile).use { fos ->
                if (!bitmap.compress(compressFormat, clampedQuality, fos)) {
                    throw IllegalStateException("Bitmap.compress($actualFormat) returned false")
                }
                fos.flush()
            }
            moveAtomically(tmpFile, targetFile)
            return mapOf(
                "status" to "ok",
                "bytes" to targetFile.length().toInt(),
                "format" to actualFormat,
                "outputPath" to targetFile.absolutePath,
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
