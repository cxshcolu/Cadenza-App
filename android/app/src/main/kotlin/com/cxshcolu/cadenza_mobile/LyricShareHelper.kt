package com.cxshcolu.cadenza_mobile

import android.app.Activity
import android.content.ClipData
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.*
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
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
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.net.HttpURLConnection
import java.net.URI
import java.net.URL
import java.nio.ByteBuffer
import java.util.concurrent.Executors
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

class LyricShareHelper(
    private val activity: Activity,
    private val channel: MethodChannel
) {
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

    private fun getInstalledAppIcon(pkg: String): ByteArray? {
        return try {
            val pm = activity.packageManager
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                pm.getPackageInfo(pkg, PackageManager.PackageInfoFlags.of(0))
            } else {
                @Suppress("DEPRECATION")
                pm.getPackageInfo(pkg, 0)
            }
            val drawable = pm.getApplicationIcon(pkg)
            val size = 96
            val bmp = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(bmp)
            drawable.setBounds(0, 0, size, size)
            drawable.draw(canvas)
            val out = ByteArrayOutputStream()
            bmp.compress(Bitmap.CompressFormat.PNG, 92, out)
            bmp.recycle()
            out.toByteArray()
        } catch (_: Throwable) {
            null
        }
    }

    private fun getInstalledApps(): Map<String, ByteArray> {
        val candidates = listOf(
            "instagram" to listOf("com.instagram.android"),
            "facebook" to listOf("com.facebook.katana"),
            "discord" to listOf("com.discord"),
            "whatsapp" to listOf("com.whatsapp"),
            "tiktok" to listOf("com.zhiliaoapp.musically", "com.ss.android.ugc.trill"),
            "messenger" to listOf("com.facebook.orca"),
            "telegram" to listOf("org.telegram.messenger", "org.telegram.messenger.web")
        )
        val result = LinkedHashMap<String, ByteArray>()
        for ((key, pkgs) in candidates) {
            for (pkg in pkgs) {
                val bytes = getInstalledAppIcon(pkg)
                if (bytes != null && bytes.isNotEmpty()) {
                    result[key] = bytes
                    break
                }
            }
        }
        return result
    }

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
                    // Use Instagram's direct Story Share handler via ACTION_SEND (works without a Meta App ID,
                    // avoiding Instagram's "Something went wrong" rejection on ADD_TO_STORY!)
                    activity.grantUriPermission("com.instagram.android", uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    val storyIntent = Intent(Intent.ACTION_SEND).apply {
                        type = mime
                        setClassName(
                            "com.instagram.android",
                            "com.instagram.share.handleractivity.StoryShareHandlerActivity"
                        )
                        putExtra(Intent.EXTRA_STREAM, uri)
                        clipData = ClipData.newRawUri("", uri)
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    try {
                        activity.startActivity(storyIntent)
                        true
                    } catch (_: Throwable) {
                        shareViaPackage(uri, mime, "com.instagram.android")
                    }
                }
                "instagram" -> shareViaPackage(uri, mime, "com.instagram.android")
                "facebook_story" -> {
                    val intent = Intent("com.facebook.stories.ADD_TO_STORY").apply {
                        setDataAndType(uri, mime)
                        clipData = ClipData.newRawUri("", uri)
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
                "messenger" -> shareViaPackage(uri, mime, "com.facebook.orca")
                "telegram" -> {
                    if (getInstalledAppIcon("org.telegram.messenger") != null) {
                        shareViaPackage(uri, mime, "org.telegram.messenger")
                    } else {
                        shareViaPackage(uri, mime, "org.telegram.messenger.web")
                    }
                }
                "tiktok" -> {
                    if (getInstalledAppIcon("com.zhiliaoapp.musically") != null) {
                        shareViaPackage(uri, mime, "com.zhiliaoapp.musically")
                    } else {
                        shareViaPackage(uri, mime, "com.ss.android.ugc.trill")
                    }
                }
                else -> {
                    val intent = Intent(Intent.ACTION_SEND).apply {
                        type = mime
                        putExtra(Intent.EXTRA_STREAM, uri)
                        clipData = ClipData.newRawUri("", uri)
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
            clipData = ClipData.newRawUri("", uri)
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
                clipData = ClipData.newRawUri("", uri)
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

    private fun notifyProgress(progress: Double, stage: String) {
        activity.runOnUiThread {
            try {
                channel.invokeMethod("exportProgress", mapOf("progress" to progress, "stage" to stage))
            } catch (_: Throwable) {}
        }
    }

    private fun blurBitmap(src: Bitmap, smallSize: Int = 56, passes: Int = 3): Bitmap {
        val small = Bitmap.createScaledBitmap(src, smallSize, smallSize, true)
        val w = small.width
        val h = small.height
        val pix = IntArray(w * h)
        val tmp = IntArray(w * h)
        small.getPixels(pix, 0, w, 0, 0, w, h)
        val r = 4
        val div = r * 2 + 1
        repeat(passes) {
            // Horizontal pass
            for (y in 0 until h) {
                val row = y * w
                for (x in 0 until w) {
                    var sr = 0; var sg = 0; var sb = 0
                    for (k in -r..r) {
                        val c = pix[row + (x + k).coerceIn(0, w - 1)]
                        sr += (c shr 16) and 0xFF
                        sg += (c shr 8) and 0xFF
                        sb += c and 0xFF
                    }
                    tmp[row + x] = (0xFF shl 24) or ((sr / div) shl 16) or ((sg / div) shl 8) or (sb / div)
                }
            }
            // Vertical pass
            for (x in 0 until w) {
                for (y in 0 until h) {
                    var sr = 0; var sg = 0; var sb = 0
                    for (k in -r..r) {
                        val c = tmp[(y + k).coerceIn(0, h - 1) * w + x]
                        sr += (c shr 16) and 0xFF
                        sg += (c shr 8) and 0xFF
                        sb += c and 0xFF
                    }
                    pix[y * w + x] = (0xFF shl 24) or ((sr / div) shl 16) or ((sg / div) shl 8) or (sb / div)
                }
            }
        }
        val out = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        out.setPixels(pix, 0, w, 0, 0, w, h)
        if (small != src) small.recycle()
        return out
    }

    private fun loadAnimatedCoverFrames(rawUrl: String?): Pair<List<Bitmap>, Long> {
        if (rawUrl.isNullOrBlank()) return Pair(emptyList(), 0L)
        return try {
            var mediaUrl = rawUrl
            if (mediaUrl.contains(".m3u8")) {
                val conn = (URL(mediaUrl).openConnection() as HttpURLConnection).apply {
                    connectTimeout = 6000
                    readTimeout = 6000
                    setRequestProperty("Origin", "https://music.apple.com")
                    setRequestProperty("Referer", "https://music.apple.com/")
                    setRequestProperty("User-Agent", "Mozilla/5.0")
                }
                val body = conn.inputStream.bufferedReader().readText()
                conn.disconnect()
                val base = URI(mediaUrl)
                val seg = body.lines().map { it.trim() }
                    .firstOrNull { it.isNotEmpty() && !it.startsWith("#") }
                if (seg != null) {
                    mediaUrl = base.resolve(seg).toString()
                }
            }
            val cacheDir = File(activity.cacheDir, "share_exports").apply { mkdirs() }
            val clipFile = File(cacheDir, "anim_cover_${mediaUrl.hashCode().toUInt()}.mp4")
            if (!clipFile.exists() || clipFile.length() < 10_000L) {
                val conn = (URL(mediaUrl).openConnection() as HttpURLConnection).apply {
                    connectTimeout = 8000
                    readTimeout = 10_000
                    setRequestProperty("Origin", "https://music.apple.com")
                    setRequestProperty("Referer", "https://music.apple.com/")
                    setRequestProperty("User-Agent", "Mozilla/5.0")
                }
                conn.inputStream.use { inp ->
                    FileOutputStream(clipFile).use { out -> inp.copyTo(out) }
                }
                conn.disconnect()
            }
            val retriever = MediaMetadataRetriever()
            retriever.setDataSource(clipFile.absolutePath)
            val durMs = (retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 4000L)
                .coerceIn(1000L, 12_000L)
            val sampleFps = 12
            val count = ((durMs * sampleFps) / 1000L).toInt().coerceIn(8, 72)
            val frames = ArrayList<Bitmap>(count)
            for (i in 0 until count) {
                val tUs = (i.toLong() * durMs * 1000L) / count.toLong()
                val f = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
                    retriever.getScaledFrameAtTime(tUs, MediaMetadataRetriever.OPTION_CLOSEST, 540, 540)
                } else {
                    retriever.getFrameAtTime(tUs, MediaMetadataRetriever.OPTION_CLOSEST)
                }
                if (f != null) frames.add(f)
            }
            retriever.release()
            Pair(frames, durMs)
        } catch (_: Throwable) {
            Pair(emptyList(), 0L)
        }
    }

    private data class EncodedAudioPacket(val data: ByteArray, val ptsUs: Long, val flags: Int)

    /// Decodes ANY audio format (FLAC, Opus/WebM, Vorbis, MP3, AAC) for the slice [startUs..endUs]
    /// and encodes it to clean AAC-LC (audio/mp4a-latm) so MP4 muxing & Instagram Stories ALWAYS have audio!
    private fun transcodeAudioSliceToAac(
        ex: MediaExtractor,
        srcFormat: MediaFormat,
        startUs: Long,
        endUs: Long
    ): Pair<MediaFormat, List<EncodedAudioPacket>>? {
        val srcMime = srcFormat.getString(MediaFormat.KEY_MIME) ?: return null
        var decoder: MediaCodec? = null
        var encoder: MediaCodec? = null
        try {
            var sampleRate = if (srcFormat.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
                srcFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            } else 44100
            var channels = if (srcFormat.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                srcFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
            } else 2

            decoder = MediaCodec.createDecoderByType(srcMime)
            decoder.configure(srcFormat, null, null, 0)
            decoder.start()

            val encFormat = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, sampleRate, channels).apply {
                setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
                setInteger(MediaFormat.KEY_BIT_RATE, 192_000)
                setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 256 * 1024)
            }
            encoder = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)
            encoder.configure(encFormat, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            encoder.start()

            ex.seekTo(max(0L, startUs - 500_000L), MediaExtractor.SEEK_TO_PREVIOUS_SYNC)

            val decInfo = MediaCodec.BufferInfo()
            val encInfo = MediaCodec.BufferInfo()
            var decInputDone = false
            var decOutputDone = false
            var encInputDone = false
            var encOutputDone = false
            var outFormat: MediaFormat? = null
            val packets = ArrayList<EncodedAudioPacket>(512)
            var lastPtsUs = -1L
            var totalPcmSamplesEncoded = 0L

            fun feedPcmToEncoder(pcm: ByteArray, offset: Int, len: Int, eos: Boolean) {
                var pos = offset
                val end = offset + len
                while (pos < end || (eos && !encInputDone)) {
                    val inIdx = encoder!!.dequeueInputBuffer(10_000)
                    if (inIdx >= 0) {
                        val inBuf = encoder!!.getInputBuffer(inIdx) ?: break
                        inBuf.clear()
                        val chunk = min(inBuf.remaining(), end - pos)
                        if (chunk > 0) {
                            inBuf.put(pcm, pos, chunk)
                            val ptsUs = (totalPcmSamplesEncoded * 1_000_000L) / sampleRate.toLong()
                            totalPcmSamplesEncoded += (chunk / (2 * channels)).toLong()
                            val flags = if (eos && pos + chunk >= end) MediaCodec.BUFFER_FLAG_END_OF_STREAM else 0
                            encoder!!.queueInputBuffer(inIdx, 0, chunk, ptsUs, flags)
                            if (flags != 0) encInputDone = true
                            pos += chunk
                        } else if (eos && !encInputDone) {
                            val ptsUs = (totalPcmSamplesEncoded * 1_000_000L) / sampleRate.toLong()
                            encoder!!.queueInputBuffer(inIdx, 0, 0, ptsUs, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            encInputDone = true
                        }
                    }
                    // Drain any ready AAC packets
                    while (true) {
                        val outIdx = encoder!!.dequeueOutputBuffer(encInfo, 0)
                        if (outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                            outFormat = encoder!!.outputFormat
                        } else if (outIdx >= 0) {
                            val outBuf = encoder!!.getOutputBuffer(outIdx)
                            if (outBuf != null && encInfo.size > 0 && (encInfo.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) == 0) {
                                val bytes = ByteArray(encInfo.size)
                                outBuf.position(encInfo.offset)
                                outBuf.limit(encInfo.offset + encInfo.size)
                                outBuf.get(bytes)
                                var pts = encInfo.presentationTimeUs
                                if (pts <= lastPtsUs) pts = lastPtsUs + 1L
                                lastPtsUs = pts
                                packets.add(EncodedAudioPacket(bytes, pts, encInfo.flags))
                            }
                            encoder!!.releaseOutputBuffer(outIdx, false)
                            if ((encInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                                encOutputDone = true
                                break
                            }
                        } else {
                            break
                        }
                    }
                }
            }

            while (!decOutputDone) {
                if (!decInputDone) {
                    val inIdx = decoder.dequeueInputBuffer(10_000)
                    if (inIdx >= 0) {
                        val inBuf = decoder.getInputBuffer(inIdx)
                        if (inBuf != null) {
                            val sz = ex.readSampleData(inBuf, 0)
                            val sampleUs = ex.sampleTime
                            if (sz < 0 || sampleUs < 0L || sampleUs > endUs + 250_000L) {
                                decoder.queueInputBuffer(inIdx, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                                decInputDone = true
                            } else {
                                decoder.queueInputBuffer(inIdx, 0, sz, sampleUs, 0)
                                ex.advance()
                            }
                        }
                    }
                }
                val outIdx = decoder.dequeueOutputBuffer(decInfo, 10_000)
                if (outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    val nf = decoder.outputFormat
                    if (nf.containsKey(MediaFormat.KEY_SAMPLE_RATE)) sampleRate = nf.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                    if (nf.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) channels = max(1, nf.getInteger(MediaFormat.KEY_CHANNEL_COUNT))
                } else if (outIdx >= 0) {
                    val outBuf = decoder.getOutputBuffer(outIdx)
                    val ptsUs = decInfo.presentationTimeUs
                    if (outBuf != null && decInfo.size > 0 && ptsUs >= startUs && ptsUs <= endUs) {
                        val pcm = ByteArray(decInfo.size)
                        outBuf.position(decInfo.offset)
                        outBuf.limit(decInfo.offset + decInfo.size)
                        outBuf.get(pcm)
                        feedPcmToEncoder(pcm, 0, pcm.size, false)
                    }
                    decoder.releaseOutputBuffer(outIdx, false)
                    if ((decInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0 || ptsUs > endUs) {
                        decOutputDone = true
                    }
                }
            }

            // Signal EOS to AAC encoder and drain remaining packets
            feedPcmToEncoder(ByteArray(0), 0, 0, true)
            var drainTries = 0
            while (!encOutputDone && drainTries < 200) {
                drainTries++
                val outIdx = encoder.dequeueOutputBuffer(encInfo, 10_000)
                if (outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    outFormat = encoder.outputFormat
                } else if (outIdx >= 0) {
                    val outBuf = encoder.getOutputBuffer(outIdx)
                    if (outBuf != null && encInfo.size > 0 && (encInfo.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) == 0) {
                        val bytes = ByteArray(encInfo.size)
                        outBuf.position(encInfo.offset)
                        outBuf.limit(encInfo.offset + encInfo.size)
                        outBuf.get(bytes)
                        var pts = encInfo.presentationTimeUs
                        if (pts <= lastPtsUs) pts = lastPtsUs + 1L
                        lastPtsUs = pts
                        packets.add(EncodedAudioPacket(bytes, pts, encInfo.flags))
                    }
                    encoder.releaseOutputBuffer(outIdx, false)
                    if ((encInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                        encOutputDone = true
                    }
                } else if (outIdx == MediaCodec.INFO_TRY_AGAIN_LATER) {
                    break
                }
            }
            val fmt = outFormat ?: return null
            if (packets.isEmpty()) return null
            return Pair(fmt, packets)
        } catch (_: Throwable) {
            return null
        } finally {
            try { decoder?.stop() } catch (_: Throwable) {}
            try { decoder?.release() } catch (_: Throwable) {}
            try { encoder?.stop() } catch (_: Throwable) {}
            try { encoder?.release() } catch (_: Throwable) {}
        }
    }

    private fun exportKaraokeVideo(args: Map<*, *>): String {
        notifyProgress(0.02, "Preparing artwork & audio…")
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
        val animatedCoverUrl = args["animatedCoverUrl"] as? String
        val audioSource = args["audioSource"] as? String
        val startMs = (args["startMs"] as? Number)?.toLong() ?: 0L
        val endMs = max(startMs + 2000L, (args["endMs"] as? Number)?.toLong() ?: (startMs + 6000L))
        val audioStartMs = (args["audioStartMs"] as? Number)?.toLong() ?: startMs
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
        val rawBgBmp = when {
            bgMode == "custom_image" && customBgPath != null && File(customBgPath).exists() ->
                BitmapFactory.decodeFile(customBgPath)
            coverBmp != null -> coverBmp
            else -> null
        }
        val isFlowBg = bgMode == "flowing"
        val bgBmp = if (rawBgBmp != null && isFlowBg) blurBitmap(rawBgBmp, 56, 3) else rawBgBmp
        val (animFrames, animDurMs) = if (bgMode == "animated_cover") {
            notifyProgress(0.05, "Loading moving cover…")
            loadAnimatedCoverFrames(animatedCoverUrl)
        } else {
            Pair(emptyList(), 0L)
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

        // Probe audio source (supports AAC direct mux AND transcodes FLAC/Opus/WebM/Vorbis/MP3 to clean AAC-LC!)
        var audioExtractor: MediaExtractor? = null
        var audioSrcTrack = -1
        var audioFormat: MediaFormat? = null
        var transcodedAudioPackets: List<EncodedAudioPacket>? = null
        var tempAudioFile: File? = null
        if (!audioSource.isNullOrBlank()) {
            try {
                var localAudioPath: String? = null
                if (audioSource.startsWith("http://") || audioSource.startsWith("https://")) {
                    notifyProgress(0.04, "Caching audio for exact sync…")
                    val cachedTmp = File(exportDir, "audio_src_${audioSource.hashCode().toUInt()}.aud")
                    if (!cachedTmp.exists() || cachedTmp.length() < 8000L) {
                        val conn = (URL(audioSource).openConnection() as HttpURLConnection).apply {
                            connectTimeout = 8000
                            readTimeout = 20000
                            setRequestProperty("User-Agent", "Cadenza")
                        }
                        conn.inputStream.use { inp ->
                            FileOutputStream(cachedTmp).use { out -> inp.copyTo(out) }
                        }
                        conn.disconnect()
                    }
                    if (cachedTmp.exists() && cachedTmp.length() > 8000L) {
                        localAudioPath = cachedTmp.absolutePath
                        tempAudioFile = cachedTmp
                    }
                } else if (File(audioSource).exists()) {
                    localAudioPath = audioSource
                }
                if (localAudioPath != null) {
                    val ex = MediaExtractor()
                    ex.setDataSource(localAudioPath)
                    var srcMime = ""
                    for (i in 0 until ex.trackCount) {
                        val fmt = ex.getTrackFormat(i)
                        val m = fmt.getString(MediaFormat.KEY_MIME) ?: ""
                        if (m.startsWith("audio/")) {
                            audioSrcTrack = i
                            audioFormat = fmt
                            srcMime = m
                            break
                        }
                    }
                    if (audioSrcTrack >= 0 && audioFormat != null) {
                        ex.selectTrack(audioSrcTrack)
                        if (srcMime.startsWith("audio/mp4a")) {
                            audioExtractor = ex
                        } else {
                            notifyProgress(0.05, "Encoding audio track…")
                            val startUs = audioStartMs * 1000L
                            val endUs = (audioStartMs + durationMs) * 1000L
                            val res = transcodeAudioSliceToAac(ex, audioFormat!!, startUs, endUs)
                            ex.release()
                            if (res != null) {
                                audioFormat = res.first
                                transcodedAudioPackets = res.second
                            } else {
                                audioFormat = null
                            }
                        }
                    } else {
                        ex.release()
                    }
                }
            } catch (_: Throwable) {
                try { audioExtractor?.release() } catch (_: Throwable) {}
                audioExtractor = null
                audioFormat = null
                transcodedAudioPackets = null
            }
        }

        var videoTrack = -1
        var audioTrack = -1
        var muxerStarted = false
        var writtenVideoFrames = 0L
        val bufferInfo = MediaCodec.BufferInfo()
        val totalFrames = max(1, ((durationMs * fps) / 1000L).toInt())

        fun drainEncoder(endOfStream: Boolean) {
            if (endOfStream) encoder.signalEndOfInputStream()
            val timeoutUs = if (endOfStream) 10_000L else 0L
            while (true) {
                val outIdx = encoder.dequeueOutputBuffer(bufferInfo, timeoutUs)
                if (outIdx == MediaCodec.INFO_TRY_AGAIN_LATER) {
                    if (!endOfStream) break
                } else if (outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    if (!muxerStarted) {
                        videoTrack = muxer.addTrack(encoder.outputFormat)
                        val af = audioFormat
                        if (af != null) {
                            try {
                                audioTrack = muxer.addTrack(af)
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
                            // Normalize PTS strictly to frame index so MP4 duration matches clip exactly!
                            bufferInfo.presentationTimeUs = (writtenVideoFrames * 1_000_000L) / fps.toLong()
                            writtenVideoFrames++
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
                if (fi % 4 == 0) {
                    val pct = 0.06 + (fi.toDouble() / totalFrames.toDouble()) * 0.82
                    notifyProgress(pct, "Rendering karaoke frames…")
                }
                val tSec = fi.toFloat() / fps.toFloat()
                val songMs = startMs + ((fi.toLong() * 1000L) / fps.toLong())
                val canvas = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                    inputSurface.lockHardwareCanvas()
                } else {
                    inputSurface.lockCanvas(null)
                }
                try {
                    val frameBgBmp = if (bgMode == "animated_cover" && animFrames.isNotEmpty() && animDurMs > 0L) {
                        val loopMs = (fi.toLong() * 1000L / fps.toLong()) % animDurMs
                        val fIdx = ((loopMs * animFrames.size) / animDurMs).toInt().coerceIn(0, animFrames.size - 1)
                        animFrames[fIdx]
                    } else {
                        bgBmp
                    }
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
                        bgBmp = frameBgBmp,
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
            notifyProgress(0.92, "Syncing audio track…")

            // Mux synced audio slice [audioStartMs..audioStartMs+durationMs] with exact millisecond alignment to video t=0
            if (muxerStarted && audioTrack >= 0 && transcodedAudioPackets != null) {
                val aInfo = MediaCodec.BufferInfo()
                for (pkt in transcodedAudioPackets!!) {
                    val buf = ByteBuffer.wrap(pkt.data)
                    aInfo.offset = 0
                    aInfo.size = pkt.data.size
                    aInfo.presentationTimeUs = pkt.ptsUs
                    aInfo.flags = pkt.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM.inv()
                    muxer.writeSampleData(audioTrack, buf, aInfo)
                }
            } else if (muxerStarted && audioTrack >= 0 && audioExtractor != null) {
                val ex = audioExtractor
                val startUs = audioStartMs * 1000L
                val endUs = (audioStartMs + durationMs) * 1000L
                ex.seekTo(startUs, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
                while (true) {
                    val st = ex.sampleTime
                    if (st < 0L || st >= startUs) break
                    if (!ex.advance()) break
                }
                val buf = ByteBuffer.allocate(256 * 1024)
                val aInfo = MediaCodec.BufferInfo()
                var lastPtsUs = -1L
                while (true) {
                    buf.clear()
                    val sz = ex.readSampleData(buf, 0)
                    if (sz < 0) break
                    val sampleUs = ex.sampleTime
                    if (sampleUs < 0L || sampleUs >= endUs) break
                    if (sampleUs >= startUs) {
                        var ptsUs = sampleUs - startUs
                        if (ptsUs <= lastPtsUs) ptsUs = lastPtsUs + 1L
                        lastPtsUs = ptsUs
                        aInfo.offset = 0
                        aInfo.size = sz
                        aInfo.presentationTimeUs = ptsUs
                        aInfo.flags = ex.sampleFlags
                        muxer.writeSampleData(audioTrack, buf, aInfo)
                    }
                    if (!ex.advance()) break
                }
            }
            notifyProgress(1.0, "Ready!")
        } finally {
            try { encoder.stop() } catch (_: Throwable) {}
            try { encoder.release() } catch (_: Throwable) {}
            try { inputSurface.release() } catch (_: Throwable) {}
            try { if (muxerStarted) muxer.stop() } catch (_: Throwable) {}
            try { muxer.release() } catch (_: Throwable) {}
            try { audioExtractor?.release() } catch (_: Throwable) {}
            try { tempAudioFile?.delete() } catch (_: Throwable) {}
            coverBmp?.recycle()
            for (f in animFrames) f.recycle()
            if (rawBgBmp != null && rawBgBmp != coverBmp) rawBgBmp.recycle()
            if (bgBmp != null && bgBmp != coverBmp && bgBmp != rawBgBmp) bgBmp.recycle()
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
            // Flowing warped cover art (blurred & swirling) vs Moving Cover / Custom Photo (sharp center-crop)
            val isFlow = bgMode == "flowing"
            val zoom = if (isFlow) 1.56f + 0.08f * sin(tSec * 1.1f) else 1.02f
            val dx = if (isFlow) sin(tSec * 0.9f) * 58f * sc else 0f
            val dy = if (isFlow) cos(tSec * 0.72f) * 58f * sc else 0f
            val rotDeg = if (isFlow) sin(tSec * 0.55f) * 9.0f else 0f
            val scale = max(w / bgBmp.width, h / bgBmp.height) * zoom
            val dw = bgBmp.width * scale
            val dh = bgBmp.height * scale
            val left = (w - dw) * 0.5f + dx
            val top = (h - dh) * 0.5f + dy
            val bmpPaint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
            canvas.save()
            if (isFlow) canvas.rotate(rotDeg, w * 0.5f, h * 0.5f)
            canvas.drawBitmap(bgBmp, null, RectF(left, top, left + dw, top + dh), bmpPaint)
            canvas.restore()
            if (isFlow) {
                // Soft drifting ambient accent wash for Flowing Cover
                val acx = w * 0.5f + cos(tSec * 0.85f) * w * 0.24f
                val acy = h * 0.45f + sin(tSec * 0.7f) * h * 0.18f
                paint.shader = RadialGradient(
                    acx, acy, w * 0.92f,
                    intArrayOf(
                        Color.argb(72, Color.red(accentArgb), Color.green(accentArgb), Color.blue(accentArgb)),
                        Color.argb(110, 8, 10, 16)
                    ),
                    floatArrayOf(0f, 1f),
                    Shader.TileMode.CLAMP
                )
                canvas.drawRect(0f, 0f, w, h, paint)
                paint.shader = null
            }
        }

        // Brightness / legibility dim veil (exact match to Flutter preview)
        val dimAlpha = ((1f - brightness * 0.85f) * 255f).toInt().coerceIn(25, 210)
        canvas.drawColor(Color.argb(dimAlpha, 7, 9, 14))

        // 2. Measure lyrics first so Liquid Card hugs its content & centers vertically (1:1 with Flutter preview!)
        val cardLeft = if (style == "liquid_card") 38f * sc else 0f
        val cardRight = if (style == "liquid_card") w - 38f * sc else w
        val padX = if (style == "liquid_card") cardLeft + 40f * sc else 48f * sc
        val artSz = 88f * sc

        val maxTextW = (cardRight - padX * 2f).toInt().coerceAtLeast(200)
        val lineFontSize = (if (lines.size <= 2) 52f else if (lines.size == 3) 46f else if (lines.size == 4) 42f else 36f) * sc
        val subFontSize = 22f * sc
        val lineGap = (if (lines.size <= 3) 32f else if (lines.size == 4) 26f else 21f) * sc
        val boldTypeface = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            Typeface.create(Typeface.SANS_SERIF, 800, false)
        } else {
            Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD)
        }
        val measurePaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            textSize = lineFontSize
            typeface = boldTypeface
            letterSpacing = -0.02f
        }
        val subMeasurePaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            textSize = subFontSize
        }
        var totalTextH = 0f
        for (idx in lines.indices) {
            val line = lines[idx]
            val lay = StaticLayout.Builder.obtain(line.text, 0, line.text.length, measurePaint, maxTextW)
                .setAlignment(Layout.Alignment.ALIGN_NORMAL)
                .setLineSpacing(4f * sc, 1.16f)
                .build()
            totalTextH += lay.height.toFloat()
            if (line.sub != null) {
                val sl = StaticLayout.Builder.obtain(line.sub, 0, line.sub.length, subMeasurePaint, maxTextW).build()
                totalTextH += sl.height + 6f * sc
            }
            if (idx + 1 < lines.size) totalTextH += lineGap
        }

        val cardTop: Float
        val cardBottom: Float
        if (style == "liquid_card") {
            val padV = 44f * sc
            val hdrGap = 36f * sc
            val ftrGap = 40f * sc
            val ftrH = 36f * sc
            val wantedH = (padV * 2f + artSz + hdrGap + totalTextH + ftrGap + ftrH).coerceIn(300f * sc, h - 88f * sc)
            cardTop = (h - wantedH) * 0.5f
            cardBottom = cardTop + wantedH
        } else {
            cardTop = 0f
            cardBottom = h
        }

        if (style == "liquid_card") {
            val rect = RectF(cardLeft, cardTop, cardRight, cardBottom)
            val cardAlpha = if (liquidGlass) 142 else 224
            paint.color = Color.argb(cardAlpha, 16, 20, 31)
            canvas.drawRoundRect(rect, 44f * sc, 44f * sc, paint)
            paint.style = Paint.Style.STROKE
            paint.strokeWidth = 2.0f * sc
            paint.color = Color.argb(if (liquidGlass) 58 else 26, 255, 255, 255)
            canvas.drawRoundRect(rect, 44f * sc, 44f * sc, paint)
            paint.style = Paint.Style.FILL
        }

        // 3. Header: Album cover + Title & Artist
        val headerY = cardTop + 44f * sc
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

        // 4. Karaoke Lyrics Block — centered cleanly inside card (1:1 with preview!)
        val areaTop = headerY + artSz + 36f * sc
        val areaBottom = cardBottom - 88f * sc
        val availH = max(0f, areaBottom - areaTop)
        var curY = areaTop + max(0f, (availH - totalTextH) * 0.5f)
        val evenGap = lineGap

        canvas.save()
        canvas.clipRect(cardLeft, areaTop - 10f * sc, cardRight, areaBottom + 10f * sc)

        for (line in lines) {
            val isActive = songMs >= line.startMs && songMs <= line.endMs
            val isPast = songMs > line.endMs

            val lp = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                textSize = lineFontSize
                typeface = boldTypeface
                letterSpacing = -0.02f
                color = when {
                    isActive -> Color.WHITE
                    isPast -> Color.argb(215, 248, 250, 252)
                    else -> Color.argb(95, 235, 240, 252)
                }
            }

            if (isActive) {
                // Desktop Cadenza wavy per-letter rise + held-note swell + feathered left-to-right fill!
                val layoutFull = StaticLayout.Builder.obtain(line.text, 0, line.text.length, lp, maxTextW)
                    .setAlignment(Layout.Alignment.ALIGN_NORMAL)
                    .setLineSpacing(4f * sc, 1.16f)
                    .build()
                drawWavyKaraokeLine(
                    canvas = canvas,
                    layout = layoutFull,
                    line = line,
                    lp = lp,
                    padX = padX,
                    curY = curY,
                    songMs = songMs,
                    sc = sc
                )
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
                curY += subLayout.height + 6f * sc
            }
            curY += evenGap - 10f * sc
        }
        canvas.restore()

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

    private fun smoothstep(t: Float): Float {
        val c = t.coerceIn(0f, 1f)
        return c * c * (3f - 2f * c)
    }

    private fun noteEnvelope(startSec: Float, endSec: Float, nowSec: Float, attack: Float, release: Float): Float {
        if (endSec <= startSec || nowSec < startSec || nowSec > endSec) return 0f
        val p = (nowSec - startSec) / (endSec - startSec)
        val a = if (attack > 0f) p / attack else 1f
        val r = if (release > 0f) (1f - p) / release else 1f
        return smoothstep(min(a, r).coerceIn(0f, 1f))
    }

    private data class MappedWord(
        val startChar: Int,
        val endChar: Int,
        val letters: Int,
        val startSec: Float,
        val endSec: Float,
        val hold: Float,
        val glideSpace: Boolean
    )

    private fun buildEffectiveWords(line: LineItem): List<MappedWord> {
        val rawWords: List<WordItem> = if (line.words.isNotEmpty()) {
            line.words
        } else {
            val parts = line.text.trim().split(Regex("\\s+")).filter { it.isNotEmpty() }
            if (parts.isEmpty()) emptyList() else {
                val weights = parts.map { it.length.coerceIn(1, 40).toFloat() }
                val totalW = weights.sum().coerceAtLeast(1f)
                val span = (line.endMs - line.startMs).coerceIn(450L, 9000L).toFloat()
                var cur = line.startMs.toFloat()
                parts.mapIndexed { idx, w ->
                    val dur = span * (weights[idx] / totalW)
                    val s = cur.toLong()
                    cur += dur
                    val e = cur.toLong()
                    WordItem(w, s, e)
                }
            }
        }
        val out = ArrayList<MappedWord>(rawWords.size)
        var cursor = 0
        for (i in rawWords.indices) {
            val w = rawWords[i]
            val clean = w.text.trim()
            if (clean.isEmpty()) continue
            val found = line.text.indexOf(clean, cursor)
            val sIdx = if (found >= 0) found else cursor.coerceIn(0, line.text.length)
            val eIdx = (sIdx + clean.length).coerceIn(sIdx, line.text.length)
            cursor = eIdx
            val sSec = w.startMs / 1000f
            val eSec = max(sSec + 0.06f, w.endMs / 1000f)
            val nextStart = if (i + 1 < rawWords.size) rawWords[i + 1].startMs / 1000f else eSec + 1f
            val secPerChar = (eSec - sSec) / max(1, clean.length).toFloat()
            val hold = smoothstep((secPerChar - 0.10f) / (0.34f - 0.10f))
            out.add(
                MappedWord(
                    startChar = sIdx,
                    endChar = eIdx,
                    letters = max(1, eIdx - sIdx),
                    startSec = sSec,
                    endSec = eSec,
                    hold = hold,
                    glideSpace = (nextStart - eSec) <= 0.03f
                )
            )
        }
        return out
    }

    private fun drawWavyKaraokeLine(
        canvas: Canvas,
        layout: StaticLayout,
        line: LineItem,
        lp: TextPaint,
        padX: Float,
        curY: Float,
        songMs: Long,
        sc: Float
    ) {
        val words = buildEffectiveWords(line)
        val nowSec = songMs / 1000f
        val fontSize = lp.textSize
        val soft = 0.60f
        val dropEm = 0.094f
        val heldZoom = 0.075f
        val heldLiftEm = 0.08f
        val unsungColor = Color.argb(108, 255, 255, 255)

        canvas.save()
        canvas.translate(padX, curY)

        for (w in words) {
            val rawP = ((nowSec - w.startSec) / max(0.01f, w.endSec - w.startSec)).coerceIn(0f, 1f)
            val p = if (w.glideSpace && w.letters > 0) {
                ((rawP * (w.letters + 0.40f)) / w.letters).coerceIn(0f, 1f)
            } else {
                rawP
            }
            val head = -soft + p * (w.letters + 2f * soft)
            val wordRise = (p / 0.85f).coerceIn(0f, 1f)
            val swellEnv = if (w.hold > 0f) w.hold * noteEnvelope(w.startSec, w.endSec, nowSec, 0.20f, 0.12f) else 0f
            val glowEnv = if (w.hold > 0f) w.hold * noteEnvelope(w.startSec, w.endSec, nowSec, 0.35f, 0.30f) else 0f

            var meanSwell = 0f
            if (swellEnv > 0.002f) {
                for (c in 0 until w.letters) {
                    meanSwell += swellEnv * smoothstep(((head - c + 0.35f) / 1.40f).coerceIn(0f, 1f))
                }
                meanSwell /= w.letters.toFloat()
            }

            // Compute laid horizontal center of the word
            val startRow = layout.getLineForOffset(w.startChar.coerceIn(0, max(0, line.text.length - 1)))
            val wordLeft = layout.getPrimaryHorizontal(w.startChar.coerceIn(0, line.text.length))
            val wordRight = if (w.endChar <= layout.getLineEnd(startRow)) {
                layout.getPrimaryHorizontal(w.endChar.coerceIn(0, line.text.length))
            } else {
                wordLeft + lp.measureText(line.text, w.startChar, w.endChar)
            }
            val wordCenterX = (wordLeft + wordRight) * 0.5f

            for (c in 0 until w.letters) {
                val charIdx = w.startChar + c
                if (charIdx >= line.text.length) break
                val ch = line.text.substring(charIdx, charIdx + 1)
                val rowIdx = layout.getLineForOffset(charIdx)
                val gx = layout.getPrimaryHorizontal(charIdx)
                val gw = lp.measureText(ch).coerceAtLeast(1f)
                val baseY = layout.getLineBaseline(rowIdx).toFloat()
                val topY = layout.getLineTop(rowIdx).toFloat()

                val lit = ((head + soft - c) / (2f * soft)).coerceIn(0f, 1f)
                val litEnd = ((head + soft - (c + 1f)) / (2f * soft)).coerceIn(0f, 1f)
                val letterRise = ((head - c + 0.50f) / 2.50f).coerceIn(0f, 1f)
                val rise = smoothstep(wordRise * 0.45f + letterRise * 0.55f)
                val rawSwell = swellEnv * smoothstep(((head - c + 0.35f) / 1.40f).coerceIn(0f, 1f))
                val swell = if (rawSwell < 0.002f) 0f else rawSwell

                val scale = 1f + heldZoom * swell
                val gCenterX = gx + gw * 0.5f
                val dx = (gCenterX - wordCenterX) * heldZoom * meanSwell
                val dy = dropEm * fontSize * (1f - rise) - heldLiftEm * fontSize * swell

                val glowAlpha = ((lit * (if (litEnd < 0.99f) 0.44f else 0.16f) + glowEnv * 0.42f) * 255f)
                    .toInt().coerceIn(0, 200)

                val cp = TextPaint(lp)
                if (lit <= 0.001f) {
                    cp.color = unsungColor
                } else if (lit >= 0.999f && litEnd >= 0.999f) {
                    cp.color = Color.WHITE
                    if (glowAlpha > 14) {
                        cp.setShadowLayer((8f + glowEnv * 12f) * sc, 0f, 0f, Color.argb(glowAlpha, 255, 255, 255))
                    }
                } else {
                    val stopA = (head - soft - c).coerceIn(0f, 1f)
                    val stopB = (head + soft - c).coerceIn(stopA, 1f)
                    cp.shader = LinearGradient(
                        0f, topY, gw, topY,
                        intArrayOf(Color.WHITE, Color.WHITE, unsungColor, unsungColor),
                        floatArrayOf(0f, stopA, stopB, 1f),
                        Shader.TileMode.CLAMP
                    )
                    if (glowAlpha > 14) {
                        cp.setShadowLayer((11f + glowEnv * 10f) * sc, 0f, 0f, Color.argb(glowAlpha, 255, 255, 255))
                    }
                }

                canvas.save()
                val pivotX = gx + gw * 0.5f + dx
                val pivotY = baseY - fontSize * 0.32f + dy
                canvas.translate(pivotX, pivotY)
                if (kotlin.math.abs(scale - 1f) > 0.001f) {
                    canvas.scale(scale, scale)
                }
                canvas.drawText(ch, -gw * 0.5f, fontSize * 0.32f, cp)
                canvas.restore()
            }
        }
        canvas.restore()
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
