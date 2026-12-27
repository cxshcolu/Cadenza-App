package com.cxshcolu.cadenza_mobile

import android.app.Activity
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.*
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import androidx.core.content.FileProvider
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.nio.ByteBuffer
import java.util.concurrent.Executors
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

class LyricShareHelper(private val activity: Activity) {
    private val executor = Executors.newSingleThreadExecutor()

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getInstalledApps" -> {
                result.success(getInstalledApps())
            }
            "shareFile" -> {
                val path = call.argument<String>("path") ?: return result.error("ARG", "Missing path", null)
                val mime = call.argument<String>("mime") ?: "image/png"
                val target = call.argument<String>("target") ?: "system"
                val ok = shareFile(path, mime, target)
                result.success(ok)
            }
            "saveToGallery" -> {
                val path = call.argument<String>("path") ?: return result.error("ARG", "Missing path", null)
                val mime = call.argument<String>("mime") ?: "image/png"
                val name = call.argument<String>("filename") ?: "cadenza_lyrics"
                executor.execute {
                    val saved = saveToGallery(path, mime, name)
                    activity.runOnUiThread { result.success(saved) }
                }
            }
            "exportKaraokeVideo" -> {
                val args = call.arguments as? Map<*, *>
                    ?: return result.error("ARG", "Invalid arguments", null)
                executor.execute {
                    try {
                        val outPath = exportKaraokeVideo(args)
                        activity.runOnUiThread { result.success(outPath) }
                    } catch (e: Throwable) {
                        activity.runOnUiThread {
                            result.error("EXPORT", e.message ?: "Karaoke video export failed", null)
                        }
                    }
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun isPkgInstalled(pkg: String): Boolean {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                activity.packageManager.getPackageInfo(pkg, PackageManager.PackageInfoFlags.of(0))
            } else {
                @Suppress("DEPRECATION")
                activity.packageManager.getPackageInfo(pkg, 0)
            }
            true
        } catch (_: Throwable) {
            false
        }
    }

    private fun getInstalledApps(): Map<String, Boolean> = mapOf(
        "instagram" to isPkgInstalled("com.instagram.android"),
        "facebook" to isPkgInstalled("com.facebook.katana"),
        "discord" to isPkgInstalled("com.discord"),
        "whatsapp" to isPkgInstalled("com.whatsapp"),
        "tiktok" to (isPkgInstalled("com.zhiliaoapp.musically") || isPkgInstalled("com.ss.android.ugc.trill"))
    )

    private fun uriForFile(file: File): Uri {
        val authority = "${activity.packageName}.fileprovider"
        return FileProvider.getUriForFile(activity, authority, file)
    }

    private fun shareFile(path: String, mime: String, target: String): Boolean {
        val file = File(path)
        if (!file.exists()) return false
        val uri = uriForFile(file)
        return try {
            when (target) {
                "instagram_story" -> {
                    val intent = Intent("com.instagram.share.ADD_TO_STORY").apply {
                        setDataAndType(uri, mime)
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        putExtra("source_application", activity.packageName)
                    }
                    activity.grantUriPermission("com.instagram.android", uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    if (intent.resolveActivity(activity.packageManager) != null) {
                        activity.startActivity(intent)
                        true
                    } else {
                        shareViaPackage(uri, mime, "com.instagram.android")
                    }
                }
                "instagram" -> shareViaPackage(uri, mime, "com.instagram.android")
                "facebook_story" -> {
                    val intent = Intent("com.facebook.stories.ADD_TO_STORY").apply {
                        setDataAndType(uri, mime)
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        putExtra("com.facebook.platform.extra.APPLICATION_ID", activity.packageName)
                    }
                    activity.grantUriPermission("com.facebook.katana", uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    if (intent.resolveActivity(activity.packageManager) != null) {
                        activity.startActivity(intent)
                        true
                    } else {
                        shareViaPackage(uri, mime, "com.facebook.katana")
                    }
                }
                "facebook" -> shareViaPackage(uri, mime, "com.facebook.katana")
                "discord" -> shareViaPackage(uri, mime, "com.discord")
                "whatsapp" -> shareViaPackage(uri, mime, "com.whatsapp")
                else -> {
                    val intent = Intent(Intent.ACTION_SEND).apply {
                        type = mime
                        putExtra(Intent.EXTRA_STREAM, uri)
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    }
                    activity.startActivity(Intent.createChooser(intent, "Share Cadenza Lyrics"))
                    true
                }
            }
        } catch (_: Throwable) {
            false
        }
    }

    private fun shareViaPackage(uri: Uri, mime: String, pkg: String): Boolean {
        val intent = Intent(Intent.ACTION_SEND).apply {
            type = mime
            setPackage(pkg)
            putExtra(Intent.EXTRA_STREAM, uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        activity.grantUriPermission(pkg, uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
        return try {
            activity.startActivity(intent)
            true
        } catch (_: Throwable) {
            val fallback = Intent(Intent.ACTION_SEND).apply {
                type = mime
                putExtra(Intent.EXTRA_STREAM, uri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            activity.startActivity(Intent.createChooser(fallback, "Share Cadenza Lyrics"))
            true
        }
    }

    private fun saveToGallery(path: String, mime: String, filename: String): Boolean {
        val src = File(path)
        if (!src.exists()) return false
        return try {
            val isVideo = mime.startsWith("video/")
            val resolver = activity.contentResolver
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, filename)
                put(MediaStore.MediaColumns.MIME_TYPE, mime)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    val dir = if (isVideo) Environment.DIRECTORY_MOVIES else Environment.DIRECTORY_PICTURES
                    put(MediaStore.MediaColumns.RELATIVE_PATH, "$dir/Cadenza")
                    put(MediaStore.MediaColumns.IS_PENDING, 1)
                }
            }
            val collection = if (isVideo) {
                MediaStore.Video.Media.EXTERNAL_CONTENT_URI
            } else {
                MediaStore.Images.Media.EXTERNAL_CONTENT_URI
            }
            val uri = resolver.insert(collection, values) ?: return false
            resolver.openOutputStream(uri)?.use { out ->
                FileInputStream(src).use { input -> input.copyTo(out) }
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                values.clear()
                values.put(MediaStore.MediaColumns.IS_PENDING, 0)
                resolver.update(uri, values, null, null)
            }
            true
        } catch (_: Throwable) {
            false
        }
    }

    private data class WordItem(val text: String, val startMs: Long, val endMs: Long)
    private data class LineItem(
        val text: String,
        val sub: String?,
        val startMs: Long,
        val endMs: Long,
        val words: List<WordItem>
    )

    private fun exportKaraokeVideo(args: Map<*, *>): String {
        val width = (args["width"] as? Number)?.toInt() ?: 720
        val height = (args["height"] as? Number)?.toInt() ?: 1280
        val fps = 30
        val title = (args["title"] as? String) ?: ""
        val artist = (args["artist"] as? String) ?: ""
        val style = (args["style"] as? String) ?: "cinematic"
        val bgMode = (args["bgMode"] as? String) ?: "flowing"
        val brightness = ((args["brightness"] as? Number)?.toFloat() ?: 0.72f).coerceIn(0.25f, 1.0f)
        val liquidGlass = (args["liquidGlass"] as? Boolean) ?: true
        val accentArgb = (args["accentColor"] as? Number)?.toInt() ?: 0xFFF5A623.toInt()
        val solidArgb = (args["solidColor"] as? Number)?.toInt() ?: 0xFF151926.toInt()
        val coverPath = args["coverPath"] as? String
        val customBgPath = args["customBgPath"] as? String
        val audioSource = args["audioSource"] as? String
        val startMs = (args["startMs"] as? Number)?.toLong() ?: 0L
        val endMs = max(startMs + 2000L, (args["endMs"] as? Number)?.toLong() ?: (startMs + 6000L))
        val durationMs = (endMs - startMs).coerceIn(2000L, 45_000L)

        @Suppress("UNCHECKED_CAST")
        val rawLines = (args["lines"] as? List<Map<*, *>>) ?: emptyList()
        val lines = rawLines.map { m ->
            @Suppress("UNCHECKED_CAST")
            val wList = (m["words"] as? List<Map<*, *>>)?.map { wm ->
                WordItem(
                    text = (wm["text"] as? String) ?: "",
                    startMs = (wm["startMs"] as? Number)?.toLong() ?: 0L,
                    endMs = (wm["endMs"] as? Number)?.toLong() ?: 0L
                )
            } ?: emptyList()
            LineItem(
                text = (m["text"] as? String) ?: "",
                sub = (m["sub"] as? String)?.takeIf { it.isNotBlank() },
                startMs = (m["startMs"] as? Number)?.toLong() ?: startMs,
                endMs = (m["endMs"] as? Number)?.toLong() ?: endMs,
                words = wList
            )
        }

        val coverBmp = coverPath?.let { p -> if (File(p).exists()) BitmapFactory.decodeFile(p) else null }
        val bgBmp = when {
            bgMode == "custom_image" && customBgPath != null && File(customBgPath).exists() ->
                BitmapFactory.decodeFile(customBgPath)
            coverBmp != null -> coverBmp
            else -> null
        }

        val exportDir = File(activity.cacheDir, "share_exports").apply { mkdirs() }
        val outFile = File(exportDir, "cadenza_lyrics_${System.currentTimeMillis()}.mp4")
        if (outFile.exists()) outFile.delete()

        val videoFormat = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, width, height).apply {
            setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface)
            setInteger(MediaFormat.KEY_BIT_RATE, if (width >= 1080) 6_000_000 else 3_500_000)
            setInteger(MediaFormat.KEY_FRAME_RATE, fps)
            setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 1)
        }

        val encoder = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
        encoder.configure(videoFormat, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
        val inputSurface = encoder.createInputSurface()
        encoder.start()

        val muxer = MediaMuxer(outFile.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)

        // Probe optional audio source for direct muxing (AAC/M4A/MP4 audio tracks)
        var audioExtractor: MediaExtractor? = null
        var audioSrcTrack = -1
        var audioFormat: MediaFormat? = null
        if (!audioSource.isNullOrBlank()) {
            try {
                val ex = MediaExtractor()
                if (audioSource.startsWith("http://") || audioSource.startsWith("https://")) {
                    ex.setDataSource(audioSource, mapOf("User-Agent" to "Cadenza"))
                } else if (File(audioSource).exists()) {
                    ex.setDataSource(audioSource)
                }
                for (i in 0 until ex.trackCount) {
                    val fmt = ex.getTrackFormat(i)
                    val m = fmt.getString(MediaFormat.KEY_MIME) ?: ""
                    if (m.startsWith("audio/mp4a") || m == "audio/mpeg") {
                        audioSrcTrack = i
                        audioFormat = fmt
                        break
                    }
                }
                if (audioSrcTrack >= 0) {
                    ex.selectTrack(audioSrcTrack)
                    audioExtractor = ex
                } else {
                    ex.release()
                }
            } catch (_: Throwable) {
                try { audioExtractor?.release() } catch (_: Throwable) {}
                audioExtractor = null
                audioFormat = null
            }
        }

        var videoTrack = -1
        var audioTrack = -1
        var muxerStarted = false
        val bufferInfo = MediaCodec.BufferInfo()
        val totalFrames = max(1, ((durationMs * fps) / 1000L).toInt())

        fun drainEncoder(endOfStream: Boolean) {
            if (endOfStream) encoder.signalEndOfInputStream()
            while (true) {
                val outIdx = encoder.dequeueOutputBuffer(bufferInfo, 10_000L)
                if (outIdx == MediaCodec.INFO_TRY_AGAIN_LATER) {
                    if (!endOfStream) break
                } else if (outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    if (!muxerStarted) {
                        videoTrack = muxer.addTrack(encoder.outputFormat)
                        if (audioFormat != null) {
                            try {
                                audioTrack = muxer.addTrack(audioFormat!!)
                            } catch (_: Throwable) {
                                audioTrack = -1
                            }
                        }
                        muxer.start()
                        muxerStarted = true
                    }
                } else if (outIdx >= 0) {
                    val encoded = encoder.getOutputBuffer(outIdx)
                    if (encoded != null && bufferInfo.size > 0 && muxerStarted) {
                        if ((bufferInfo.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) == 0) {
                            encoded.position(bufferInfo.offset)
                            encoded.limit(bufferInfo.offset + bufferInfo.size)
                            muxer.writeSampleData(videoTrack, encoded, bufferInfo)
                        }
                    }
                    encoder.releaseOutputBuffer(outIdx, false)
                    if ((bufferInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) break
                }
            }
        }

        try {
            for (fi in 0 until totalFrames) {
                val tSec = fi.toFloat() / fps.toFloat()
                val songMs = startMs + ((fi.toLong() * 1000L) / fps.toLong())
                val canvas = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                    inputSurface.lockHardwareCanvas()
                } else {
                    inputSurface.lockCanvas(null)
                }
                try {
                    drawKaraokeFrame(
                        canvas = canvas,
                        w = width.toFloat(),
                        h = height.toFloat(),
                        tSec = tSec,
                        songMs = songMs,
                        title = title,
                        artist = artist,
                        lines = lines,
                        coverBmp = coverBmp,
                        bgBmp = bgBmp,
                        style = style,
                        bgMode = bgMode,
                        brightness = brightness,
                        liquidGlass = liquidGlass,
                        accentArgb = accentArgb,
                        solidArgb = solidArgb
                    )
                } finally {
                    inputSurface.unlockCanvasAndPost(canvas)
                }
                drainEncoder(false)
            }
            drainEncoder(true)

            // Mux synced audio slice [startMs..endMs]
            if (muxerStarted && audioTrack >= 0 && audioExtractor != null) {
                val ex = audioExtractor!!
                val startUs = startMs * 1000L
                val endUs = (startMs + durationMs) * 1000L
                ex.seekTo(startUs, MediaExtractor.SEEK_TO_CLOSEST_SYNC)
                val buf = ByteBuffer.allocate(256 * 1024)
                val aInfo = MediaCodec.BufferInfo()
                var baseUs = -1L
                while (true) {
                    buf.clear()
                    val sz = ex.readSampleData(buf, 0)
                    if (sz < 0) break
                    val sampleUs = ex.sampleTime
                    if (sampleUs > endUs) break
                    if (sampleUs >= startUs - 50_000L) {
                        if (baseUs < 0L) baseUs = sampleUs
                        aInfo.offset = 0
                        aInfo.size = sz
                        aInfo.presentationTimeUs = max(0L, sampleUs - baseUs)
                        aInfo.flags = ex.sampleFlags
                        muxer.writeSampleData(audioTrack, buf, aInfo)
                    }
                    ex.advance()
                }
            }
        } finally {
            try { encoder.stop() } catch (_: Throwable) {}
            try { encoder.release() } catch (_: Throwable) {}
            try { inputSurface.release() } catch (_: Throwable) {}
            try { if (muxerStarted) muxer.stop() } catch (_: Throwable) {}
            try { muxer.release() } catch (_: Throwable) {}
            try { audioExtractor?.release() } catch (_: Throwable) {}
            coverBmp?.recycle()
            if (bgBmp != null && bgBmp != coverBmp) bgBmp.recycle()
        }

        return outFile.absolutePath
    }

    private fun drawKaraokeFrame(
        canvas: Canvas,
        w: Float,
        h: Float,
        tSec: Float,
        songMs: Long,
        title: String,
        artist: String,
        lines: List<LineItem>,
        coverBmp: Bitmap?,
        bgBmp: Bitmap?,
        style: String,
        bgMode: String,
        brightness: Float,
        liquidGlass: Boolean,
        accentArgb: Int,
        solidArgb: Int
    ) {
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        val sc = w / 720f

        // 1. Background
        canvas.drawColor(0xFF090B10.toInt())
        if (bgMode == "solid") {
            canvas.drawColor(solidArgb)
        } else if (bgMode == "studio") {
            // Studio Slate + drifting user-accent aurora + micro dot-grid
            val cx = w * 0.5f + sin(tSec * 0.8f) * (w * 0.16f)
            val cy = h * 0.42f + cos(tSec * 0.6f) * (h * 0.08f)
            paint.shader = RadialGradient(
                cx, cy, w * 0.82f,
                intArrayOf(
                    Color.argb(120, Color.red(accentArgb), Color.green(accentArgb), Color.blue(accentArgb)),
                    0x00090B10
                ),
                floatArrayOf(0f, 1f),
                Shader.TileMode.CLAMP
            )
            canvas.drawRect(0f, 0f, w, h, paint)
            paint.shader = null
            paint.color = Color.argb(26, 255, 255, 255)
            val step = 28f * sc
            var gy = step
            while (gy < h) {
                var gx = step
                while (gx < w) {
                    canvas.drawCircle(gx, gy, 1.3f * sc, paint)
                    gx += step
                }
                gy += step
            }
        } else if (bgBmp != null) {
            // Flowing warped cover art or custom image
            val zoom = if (bgMode == "flowing") 1.32f + 0.06f * sin(tSec * 0.9f) else 1.08f
            val dx = if (bgMode == "flowing") sin(tSec * 0.7f) * 34f * sc else 0f
            val dy = if (bgMode == "flowing") cos(tSec * 0.55f) * 34f * sc else 0f
            val scale = max(w / bgBmp.width, h / bgBmp.height) * zoom
            val dw = bgBmp.width * scale
            val dh = bgBmp.height * scale
            val left = (w - dw) * 0.5f + dx
            val top = (h - dh) * 0.5f + dy
            val bmpPaint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
            canvas.drawBitmap(bgBmp, null, RectF(left, top, left + dw, top + dh), bmpPaint)
            // Soft ambient accent wash
            paint.shader = RadialGradient(
                w * 0.5f, h * 0.45f, w * 0.9f,
                intArrayOf(
                    Color.argb(55, Color.red(accentArgb), Color.green(accentArgb), Color.blue(accentArgb)),
                    Color.argb(145, 8, 10, 16)
                ),
                floatArrayOf(0f, 1f),
                Shader.TileMode.CLAMP
            )
            canvas.drawRect(0f, 0f, w, h, paint)
            paint.shader = null
        }

        // Brightness / legibility dim veil
        val dimAlpha = ((1f - brightness * 0.85f) * 235f).toInt().coerceIn(30, 215)
        canvas.drawColor(Color.argb(dimAlpha, 7, 9, 14))

        // 2. Layout Container (Liquid Card vs Cinematic Full vs Studio)
        val padX = if (style == "liquid_card") 56f * sc else 52f * sc
        val cardLeft = if (style == "liquid_card") 34f * sc else 0f
        val cardRight = if (style == "liquid_card") w - 34f * sc else w
        val cardTop = if (style == "liquid_card") h * 0.14f else h * 0.12f
        val cardBottom = if (style == "liquid_card") h * 0.86f else h * 0.88f

        if (style == "liquid_card") {
            val rect = RectF(cardLeft, cardTop, cardRight, cardBottom)
            val cardAlpha = if (liquidGlass) 142 else 226
            paint.color = Color.argb(cardAlpha, 16, 20, 30)
            canvas.drawRoundRect(rect, 34f * sc, 34f * sc, paint)
            paint.style = Paint.Style.STROKE
            paint.strokeWidth = 1.8f * sc
            paint.color = Color.argb(if (liquidGlass) 62 else 36, 255, 255, 255)
            canvas.drawRoundRect(rect, 34f * sc, 34f * sc, paint)
            paint.style = Paint.Style.FILL
        }

        // 3. Header: Album cover + Title & Artist
        val headerY = cardTop + 42f * sc
        val artSz = 78f * sc
        if (coverBmp != null) {
            val artRect = RectF(padX, headerY, padX + artSz, headerY + artSz)
            canvas.save()
            val clipPath = Path().apply { addRoundRect(artRect, 16f * sc, 16f * sc, Path.Direction.CW) }
            canvas.clipPath(clipPath)
            canvas.drawBitmap(coverBmp, null, artRect, Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG))
            canvas.restore()
        }
        val titlePaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.WHITE
            textSize = 28f * sc
            typeface = Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD)
        }
        val artistPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.argb(185, 240, 244, 252)
            textSize = 21f * sc
            typeface = Typeface.create(Typeface.SANS_SERIF, Typeface.NORMAL)
        }
        val tx = padX + artSz + 18f * sc
        canvas.drawText(ellipsize(title, titlePaint, cardRight - tx - 26f * sc), tx, headerY + 34f * sc, titlePaint)
        canvas.drawText(ellipsize(artist, artistPaint, cardRight - tx - 26f * sc), tx, headerY + 64f * sc, artistPaint)

        // 4. Karaoke Lyrics Block (word-by-word or line-by-line synced to songMs!)
        val maxTextW = (cardRight - padX * 2f).toInt().coerceAtLeast(200)
        val lineFontSize = (if (lines.size <= 3) 40f else if (lines.size <= 4) 35f else 30f) * sc
        val subFontSize = 19f * sc
        var curY = headerY + artSz + 58f * sc

        for (line in lines) {
            val isActive = songMs >= line.startMs && songMs <= line.endMs
            val isPast = songMs > line.endMs

            val lp = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                textSize = lineFontSize
                typeface = Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD)
                color = when {
                    isActive -> Color.WHITE
                    isPast -> Color.argb(195, 248, 250, 252)
                    else -> Color.argb(95, 235, 240, 252)
                }
            }

            if (isActive) {
                // Smooth left-to-right karaoke fill-up sweep matching SmoothKaraokeLine in the music player
                val frac: Float = if (line.words.isNotEmpty()) {
                    var litChars = 0f
                    var totalChars = 0f
                    for (w in line.words) {
                        val len = max(1, w.text.length).toFloat()
                        totalChars += len
                        if (songMs >= w.endMs) {
                            litChars += len
                        } else if (songMs > w.startMs) {
                            val wp = (songMs - w.startMs).toFloat() / max(1L, w.endMs - w.startMs).toFloat()
                            litChars += len * wp.coerceIn(0f, 1f)
                        }
                    }
                    (litChars / max(1f, totalChars)).coerceIn(0f, 1f)
                } else {
                    ((songMs - line.startMs).toFloat() / max(1L, line.endMs - line.startMs).toFloat()).coerceIn(0f, 1f)
                }

                val layoutFull = StaticLayout.Builder.obtain(line.text, 0, line.text.length, lp, maxTextW)
                    .setAlignment(Layout.Alignment.ALIGN_NORMAL)
                    .setLineSpacing(4f * sc, 1.12f)
                    .build()

                val lineCount = layoutFull.lineCount.coerceAtLeast(1)
                val lineProg = frac * lineCount

                canvas.save()
                canvas.translate(padX, curY)
                // Draw each visual wrapped line with a smooth left-to-right feathered LinearGradient fill!
                for (rowIdx in 0 until lineCount) {
                    val rStart = layoutFull.getLineStart(rowIdx)
                    val rEnd = layoutFull.getLineEnd(rowIdx)
                    val rText = line.text.substring(rStart, rEnd).trimEnd('\n')
                    val rTop = layoutFull.getLineTop(rowIdx).toFloat()
                    val rBase = layoutFull.getLineBaseline(rowIdx).toFloat()
                    val rW = layoutFull.getLineWidth(rowIdx).coerceAtLeast(1f)
                    val rowFill = (lineProg - rowIdx).coerceIn(0f, 1f)

                    val rowPaint = TextPaint(lp).apply {
                        if (rowFill <= 0.001f) {
                            color = Color.argb(95, 240, 244, 252)
                        } else if (rowFill >= 0.999f) {
                            color = Color.WHITE
                            setShadowLayer(12f * sc, 0f, 0f, accentArgb)
                        } else {
                            val edge = rowFill
                            val feather = 0.08f
                            shader = LinearGradient(
                                0f, rTop, rW, rTop,
                                intArrayOf(Color.WHITE, Color.WHITE, Color.argb(95, 240, 244, 252)),
                                floatArrayOf(0f, (edge - feather).coerceIn(0f, 1f), (edge + feather).coerceIn(0f, 1f)),
                                Shader.TileMode.CLAMP
                            )
                            setShadowLayer(10f * sc, 0f, 0f, accentArgb)
                        }
                    }
                    canvas.drawText(rText, 0f, rBase, rowPaint)
                }
                canvas.restore()
                curY += layoutFull.height + 10f * sc
            } else {
                val layout = StaticLayout.Builder.obtain(line.text, 0, line.text.length, lp, maxTextW)
                    .setAlignment(Layout.Alignment.ALIGN_NORMAL)
                    .setLineSpacing(4f * sc, 1.12f)
                    .build()
                canvas.save()
                canvas.translate(padX, curY)
                layout.draw(canvas)
                canvas.restore()
                curY += layout.height + 10f * sc
            }

            if (line.sub != null) {
                val sp = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                    textSize = subFontSize
                    color = Color.argb(if (isActive) 205 else 115, 225, 232, 245)
                }
                val subLayout = StaticLayout.Builder.obtain(line.sub, 0, line.sub.length, sp, maxTextW).build()
                canvas.save()
                canvas.translate(padX, curY - 4f * sc)
                subLayout.draw(canvas)
                canvas.restore()
                curY += subLayout.height + 8f * sc
            }
            curY += 12f * sc
        }

        // 5. Footer: Authentic Cadenza open 270° resonance arc + 3 waveform bars + "Cadenza"
        val footY = cardBottom - 54f * sc
        drawCadenzaMark(canvas, padX + 16f * sc, footY, 15f * sc, accentArgb)
        val brandPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.argb(220, 248, 250, 252)
            textSize = 22f * sc
            typeface = Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD)
        }
        canvas.drawText("Cadenza", padX + 42f * sc, footY + 7f * sc, brandPaint)
    }

    private fun drawCadenzaMark(canvas: Canvas, cx: Float, cy: Float, r: Float, accentArgb: Int) {
        val arcPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = r * 0.24f
            strokeCap = Paint.Cap.ROUND
            color = accentArgb
        }
        canvas.drawArc(RectF(cx - r, cy - r, cx + r, cy + r), 0f, 270f, false, arcPaint)
        val barPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = r * 0.22f
            strokeCap = Paint.Cap.ROUND
            color = Color.WHITE
        }
        val bars = arrayOf(
            floatArrayOf(-0.36f, 0.28f),
            floatArrayOf(0f, 0.54f),
            floatArrayOf(0.36f, 0.18f)
        )
        for (b in bars) {
            val bx = cx + b[0] * r
            val bh = b[1] * r
            canvas.drawLine(bx, cy - bh, bx, cy + bh, barPaint)
        }
    }

    private fun ellipsize(text: String, paint: TextPaint, maxW: Float): String {
        if (paint.measureText(text) <= maxW) return text
        var end = text.length
        while (end > 1 && paint.measureText(text.substring(0, end) + "…") > maxW) {
            end--
        }
        return text.substring(0, end).trimEnd() + "…"
    }
}
