package com.cxshcolu.cadenza_mobile

import android.app.Dialog
import android.content.Intent
import android.graphics.Color
import android.graphics.drawable.ColorDrawable
import android.graphics.drawable.GradientDrawable
import android.media.MediaCodec
import android.media.MediaCodecList
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.audiofx.DynamicsProcessing
import android.media.audiofx.EnvironmentalReverb
import android.media.audiofx.Virtualizer
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.Surface
import android.view.SurfaceView
import android.view.View
import android.view.ViewGroup
import android.view.Window
import android.view.WindowManager
import android.view.animation.DecelerateInterpolator
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import android.widget.TextView
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.nio.ByteOrder
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.ln
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sqrt

class MainActivity : AudioServiceActivity() {
    private var discordChannel: MethodChannel? = null
    private var oauthChannel: MethodChannel? = null
    private var widgetChannel: MethodChannel? = null
    private var pendingWidgetAction: String? = null
    private var lyricShareHelper: LyricShareHelper? = null
    private var pendingOAuthUri: String? = null
    private var envReverb: EnvironmentalReverb? = null
    private var virtualizer: Virtualizer? = null
    private var dynamics: DynamicsProcessing? = null
    private val spectrumExecutor = Executors.newSingleThreadExecutor()
    private val spectrumCache = ConcurrentHashMap<String, MutableList<FloatArray>>()
    private val analyzingSongs = ConcurrentHashMap.newKeySet<String>()
    private var fxSessionId: Int = -1
    private var panLeftDb: Float = 0f
    private var panRightDb: Float = 0f
    private var preampDb: Float = 0f
    private var limiterEnabled: Boolean = false
    private var limiterCeilingDb: Float = 0f
    private var eightDActive: Boolean = false

    private external fun nativeDiscordInit()
    private external fun nativeDiscordAuthorize(appId: Long)
    private external fun nativeDiscordRestore(appId: Long, access: String, refresh: String)
    private external fun nativeDiscordDisconnect(appId: Long)
    private external fun nativeDiscordPresence(
        clear: Boolean,
        title: String,
        artist: String,
        album: String,
        cover: String,
        smallImage: String,
        smallText: String,
        startMs: Long,
        endMs: Long,
        kind: Int
    )
    private external fun nativeDiscordStatus(): Int

    override fun onCreate(savedInstanceState: Bundle?) {
        try {
            System.loadLibrary("discord_partner_sdk")
            val cls = Class.forName("com.discord.socialsdk.DiscordSocialSdkInit")
            val m = cls.getMethod("setEngineActivity", android.app.Activity::class.java)
            m.invoke(null, this)
        } catch (_: Throwable) {}

        try {
            System.loadLibrary("cadenza_discord")
        } catch (_: Throwable) {}

        super.onCreate(savedInstanceState)
        enableHighRefreshRate()
        handleOAuthIntent(intent)
    }

    private var highRefreshEnabled: Boolean = true

    override fun onResume() {
        super.onResume()
        enableHighRefreshRate(highRefreshEnabled)
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) {
            enableHighRefreshRate(highRefreshEnabled)
        }
    }

    private fun applySurfaceFrameRate(view: View?, rate: Float) {
        if (view == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return
        if (view is SurfaceView) {
            try {
                val s = view.holder.surface
                if (s != null && s.isValid) {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                        s.setFrameRate(rate, Surface.FRAME_RATE_COMPATIBILITY_FIXED_SOURCE, Surface.CHANGE_FRAME_RATE_ALWAYS)
                    } else {
                        s.setFrameRate(rate, Surface.FRAME_RATE_COMPATIBILITY_FIXED_SOURCE)
                    }
                }
            } catch (_: Throwable) {}
        } else if (view is ViewGroup) {
            for (i in 0 until view.childCount) {
                applySurfaceFrameRate(view.getChildAt(i), rate)
            }
        }
    }

    private fun enableHighRefreshRate(highHz: Boolean = true) {
        highRefreshEnabled = highHz
        try {
            val currentDisplay = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                display
            } else {
                @Suppress("DEPRECATION")
                windowManager.defaultDisplay
            } ?: return
            val active = currentDisplay.mode
            val sameRes = currentDisplay.supportedModes
                .filter { it.physicalWidth == active.physicalWidth && it.physicalHeight == active.physicalHeight }
            val picked = if (highHz) {
                sameRes.maxByOrNull { it.refreshRate }
            } else {
                sameRes.minByOrNull { kotlin.math.abs(it.refreshRate - 60f) }
            }
            if (picked != null) {
                val lp = window.attributes
                lp.preferredDisplayModeId = picked.modeId
                lp.preferredRefreshRate = picked.refreshRate
                window.attributes = lp
                applySurfaceFrameRate(window.decorView, picked.refreshRate)
            }
        } catch (_: Throwable) {}
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleOAuthIntent(intent)
    }

    private fun handleOAuthIntent(intent: Intent?) {
        val wAction = intent?.getStringExtra("cadenza_widget_action")
        if (!wAction.isNullOrEmpty()) {
            intent.removeExtra("cadenza_widget_action")
            if (widgetChannel != null) {
                runOnUiThread { widgetChannel?.invokeMethod("widgetAction", wAction) }
            } else {
                pendingWidgetAction = wAction
            }
        }
        val data = intent?.data ?: return
        if (data.scheme == "cadenza" && data.host == "callback") {
            val uriStr = data.toString()
            if (oauthChannel != null) {
                runOnUiThread { oauthChannel?.invokeMethod("callback", uriStr) }
            } else {
                pendingOAuthUri = uriStr
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val ch = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.cxshcolu.cadenza/discord_social"
        )
        discordChannel = ch
        try {
            nativeDiscordInit()
        } catch (_: Throwable) {}

        ch.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "authorize" -> {
                        val appId = (call.argument<Number>("appId")?.toLong()) ?: 1584181067437580381L
                        nativeDiscordAuthorize(appId)
                        result.success(true)
                    }
                    "restore" -> {
                        val appId = (call.argument<Number>("appId")?.toLong()) ?: 1584181067437580381L
                        val access = call.argument<String>("access") ?: ""
                        val refresh = call.argument<String>("refresh") ?: ""
                        nativeDiscordRestore(appId, access, refresh)
                        result.success(true)
                    }
                    "disconnect" -> {
                        val appId = (call.argument<Number>("appId")?.toLong()) ?: 1584181067437580381L
                        nativeDiscordDisconnect(appId)
                        result.success(true)
                    }
                    "updatePresence" -> {
                        nativeDiscordPresence(
                            false,
                            call.argument<String>("title") ?: "",
                            call.argument<String>("artist") ?: "",
                            call.argument<String>("album") ?: "",
                            call.argument<String>("cover") ?: "",
                            call.argument<String>("smallImage") ?: "",
                            call.argument<String>("smallText") ?: "",
                            call.argument<Number>("startMs")?.toLong() ?: 0L,
                            call.argument<Number>("endMs")?.toLong() ?: 0L,
                            call.argument<Number>("activityType")?.toInt() ?: 2
                        )
                        result.success(true)
                    }
                    "clearPresence" -> {
                        nativeDiscordPresence(true, "", "", "", "", "", "", 0L, 0L, 2)
                        result.success(true)
                    }
                    "getStatus" -> result.success(nativeDiscordStatus())
                    else -> result.notImplemented()
                }
            } catch (e: Throwable) {
                result.error("DISCORD_ERR", e.message, null)
            }
        }

        // OAuth deep link channel for Google (Gmail) & Discord OAuth callbacks (cadenza://callback)
        val oauthCh = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.cxshcolu.cadenza/oauth"
        )
        oauthChannel = oauthCh
        oauthCh.setMethodCallHandler { call, result ->
            if (call.method == "getInitialUri") {
                val u = pendingOAuthUri
                pendingOAuthUri = null
                result.success(u)
            } else {
                result.notImplemented()
            }
        }
        pendingOAuthUri?.let { uri ->
            pendingOAuthUri = null
            runOnUiThread { oauthCh.invokeMethod("callback", uri) }
        }

        val shareCh = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.cxshcolu.cadenza/lyric_share"
        )
        val shareHelper = LyricShareHelper(this, shareCh)
        lyricShareHelper = shareHelper
        shareCh.setMethodCallHandler { call, result ->
            shareHelper.handle(call, result)
        }

        // Native Android AudioFX channel:
        // - DynamicsProcessing (API 28+) for TRUE stereo L/R 8D panning + Peak Limiter + Preamp (never hijacks hardware volume!)
        // - EnvironmentalReverb (insert-safe) for Reverb presets
        // - Virtualizer for subtle spatial width
        // - Visualizer for real-time 18-band FFT spectrum & RMS meters
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.cxshcolu.cadenza/audio_fx"
        ).setMethodCallHandler { call, result ->
            try {
                val sessionId = call.argument<Int>("sessionId") ?: 0
                if (sessionId > 0 && sessionId != fxSessionId) {
                    releaseAudioFx()
                    fxSessionId = sessionId
                }
                when (call.method) {
                    "setReverb" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        val presetName = call.argument<String>("preset") ?: "Hall"
                        val mix = (call.argument<Number>("mix")?.toDouble() ?: 0.5).coerceIn(0.0, 1.0)
                        if (fxSessionId > 0) {
                            if (!enabled) {
                                try { envReverb?.enabled = false } catch (_: Throwable) {}
                                try { envReverb?.release() } catch (_: Throwable) {}
                                envReverb = null
                            } else {
                                if (envReverb == null) {
                                    envReverb = EnvironmentalReverb(0, fxSessionId)
                                }
                                val (decayMs, roomMb, reverbMb, density) = when (presetName) {
                                    "Room", "Small Room" -> Quad(650, -900, -500, 700)
                                    "Studio", "Medium Room" -> Quad(950, -700, -350, 800)
                                    "Bathroom" -> Quad(1100, -500, -150, 950)
                                    "Plate" -> Quad(1800, -600, -100, 900)
                                    "Hall", "Concert Hall" -> Quad(2400, -450, 0, 850)
                                    "Cathedral" -> Quad(3800, -350, 150, 950)
                                    "Stadium" -> Quad(3200, -400, 100, 750)
                                    "Dreamy" -> Quad(4400, -300, 200, 1000)
                                    else -> Quad(2000, -500, -100, 850)
                                }
                                val mixOffset = ((mix - 0.5) * 900.0).toInt()
                                envReverb?.decayTime = decayMs
                                envReverb?.roomLevel = (roomMb + mixOffset).coerceIn(-2500, 0).toShort()
                                envReverb?.reverbLevel = (reverbMb + mixOffset).coerceIn(-2500, 400).toShort()
                                envReverb?.density = density.toShort()
                                envReverb?.diffusion = 850.toShort()
                                envReverb?.enabled = true
                            }
                        }
                        result.success(true)
                    }
                    "setSpatial" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        val strength = (call.argument<Int>("strength") ?: 500).coerceIn(0, 1000).toShort()
                        eightDActive = enabled
                        if (!enabled) {
                            panLeftDb = 0f
                            panRightDb = 0f
                            syncDynamicsProcessing()
                        }
                        if (fxSessionId > 0) {
                            if (!enabled) {
                                try { virtualizer?.enabled = false } catch (_: Throwable) {}
                                try { virtualizer?.release() } catch (_: Throwable) {}
                                virtualizer = null
                            } else {
                                if (virtualizer == null) {
                                    virtualizer = Virtualizer(0, fxSessionId)
                                }
                                if (virtualizer?.strengthSupported == true) {
                                    virtualizer?.setStrength(strength)
                                }
                                virtualizer?.enabled = true
                            }
                        }
                        result.success(true)
                    }
                    "setStereoPan" -> {
                        panLeftDb = (call.argument<Number>("leftDb")?.toFloat() ?: 0f).coerceIn(-14f, 0f)
                        panRightDb = (call.argument<Number>("rightDb")?.toFloat() ?: 0f).coerceIn(-14f, 0f)
                        eightDActive = (panLeftDb != 0f || panRightDb != 0f)
                        syncDynamicsProcessing()
                        result.success(true)
                    }
                    "setLimiter" -> {
                        limiterEnabled = call.argument<Boolean>("enabled") ?: false
                        limiterCeilingDb = (call.argument<Number>("ceilingDb")?.toFloat() ?: 0f).coerceIn(-12f, 0f)
                        preampDb = (call.argument<Number>("preampDb")?.toFloat() ?: 0f).coerceIn(-12f, 12f)
                        syncDynamicsProcessing()
                        result.success(true)
                    }
                    "analyzeSongAudio" -> {
                        val songId = call.argument<String>("songId") ?: ""
                        val path = call.argument<String>("path") ?: ""
                        if (songId.isNotEmpty() && path.isNotEmpty()) {
                            scheduleSongAnalysis(songId, path)
                        }
                        result.success(true)
                    }
                    "getSongSpectrum" -> {
                        val songId = call.argument<String>("songId") ?: ""
                        val posMs = call.argument<Number>("positionMs")?.toInt() ?: 0
                        result.success(lookupSongSpectrum(songId, posMs))
                    }
                    "supportsCodec" -> {
                        val mime = call.argument<String>("mime") ?: "audio/flac"
                        val supported = try {
                            MediaCodecList(MediaCodecList.ALL_CODECS).codecInfos.any { info ->
                                !info.isEncoder && info.supportedTypes.any { it.equals(mime, ignoreCase = true) }
                            }
                        } catch (_: Throwable) {
                            true
                        }
                        result.success(supported)
                    }
                    "verifyLossless" -> {
                        val url = call.argument<String>("url") ?: "https://monochrome.st/challenge"
                        showLosslessVerifyDialog(url, result)
                    }
                    "setHighRefreshRate" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: true
                        runOnUiThread { enableHighRefreshRate(enabled) }
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            } catch (_: Throwable) {
                result.success(false)
            }
        }

        val wCh = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.cxshcolu.cadenza/widget"
        )
        widgetChannel = wCh
        CadenzaWidgetBridge.onAction = { action ->
            runOnUiThread { wCh.invokeMethod("widgetAction", action) }
        }
        wCh.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "updateWidget" -> {
                        CadenzaWidgetBridge.updateState(
                            context = applicationContext,
                            title = call.argument<String>("title") ?: "",
                            artist = call.argument<String>("artist") ?: "",
                            playing = call.argument<Boolean>("playing") ?: false,
                            codec = call.argument<String>("codec") ?: "",
                            coverUrl = call.argument<String>("coverUrl") ?: "",
                            accentArgb = (call.argument<Number>("accentArgb")?.toInt()) ?: 0xFFF5A623.toInt()
                        )
                        result.success(true)
                    }
                    "takePendingAction" -> {
                        val a = pendingWidgetAction
                        pendingWidgetAction = null
                        result.success(a)
                    }
                    else -> result.notImplemented()
                }
            } catch (_: Throwable) {
                result.success(false)
            }
        }
    }

    private data class Quad(val a: Int, val b: Int, val c: Int, val d: Int)

    private fun ensureDynamicsProcessing(): DynamicsProcessing? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P || fxSessionId <= 0) return null
        if (dynamics == null) {
            try {
                val cfg = DynamicsProcessing.Config.Builder(
                    DynamicsProcessing.VARIANT_FAVOR_FREQUENCY_RESOLUTION,
                    2,     // stereo L/R channels
                    false, // preEq
                    0,
                    false, // mbc
                    0,
                    false, // postEq
                    0,
                    true   // limiter
                ).build()
                dynamics = DynamicsProcessing(0, fxSessionId, cfg)
            } catch (_: Throwable) {
                return null
            }
        }
        return dynamics
    }

    private fun syncDynamicsProcessing() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P || fxSessionId <= 0) return
        val needsDp = eightDActive || limiterEnabled || kotlin.math.abs(preampDb) > 0.05f
        if (!needsDp) {
            try { dynamics?.enabled = false } catch (_: Throwable) {}
            try { dynamics?.release() } catch (_: Throwable) {}
            dynamics = null
            return
        }
        val dp = ensureDynamicsProcessing() ?: return
        try {
            dp.setInputGainbyChannel(0, (panLeftDb + preampDb).coerceIn(-16f, 10f))
            dp.setInputGainbyChannel(1, (panRightDb + preampDb).coerceIn(-16f, 10f))
            if (limiterEnabled) {
                val lim = DynamicsProcessing.Limiter(
                    true,
                    true,
                    0,
                    2.0f,
                    80.0f,
                    4.0f,
                    limiterCeilingDb.coerceIn(-12f, -0.5f),
                    0.0f
                )
                dp.setLimiterAllChannelsTo(lim)
            }
            dp.enabled = true
        } catch (_: Throwable) {
            try { dynamics?.release() } catch (_: Throwable) {}
            dynamics = null
        }
    }

    private fun scheduleSongAnalysis(songId: String, path: String) {
        if (spectrumCache.containsKey(songId) || !analyzingSongs.add(songId)) return
        // Keep cache bounded to 4 recent songs
        if (spectrumCache.size >= 4) {
            val firstKey = spectrumCache.keys.firstOrNull()
            if (firstKey != null) spectrumCache.remove(firstKey)
        }
        val frames = java.util.Collections.synchronizedList(ArrayList<FloatArray>(2400))
        spectrumCache[songId] = frames
        spectrumExecutor.execute {
            decodeSongSpectrum(path, frames)
            analyzingSongs.remove(songId)
        }
    }

    private fun decodeSongSpectrum(path: String, outFrames: MutableList<FloatArray>) {
        var extractor: MediaExtractor? = null
        var codec: MediaCodec? = null
        try {
            extractor = MediaExtractor()
            extractor.setDataSource(path)
            var trackIndex = -1
            var format: MediaFormat? = null
            for (i in 0 until extractor.trackCount) {
                val f = extractor.getTrackFormat(i)
                val mime = f.getString(MediaFormat.KEY_MIME) ?: continue
                if (mime.startsWith("audio/")) {
                    trackIndex = i
                    format = f
                    break
                }
            }
            if (trackIndex < 0 || format == null) return
            extractor.selectTrack(trackIndex)
            val mime = format.getString(MediaFormat.KEY_MIME) ?: return
            var sampleRate = if (format.containsKey(MediaFormat.KEY_SAMPLE_RATE)) format.getInteger(MediaFormat.KEY_SAMPLE_RATE) else 44100
            var channels = if (format.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) format.getInteger(MediaFormat.KEY_CHANNEL_COUNT) else 2

            codec = MediaCodec.createDecoderByType(mime)
            codec.configure(format, null, null, 0)
            codec.start()

            // 18 log-spaced target frequencies (Hz) from sub-bass to treble
            val freqs = doubleArrayOf(
                55.0, 82.0, 120.0, 175.0, 250.0, 350.0,
                490.0, 680.0, 940.0, 1300.0, 1800.0, 2500.0,
                3400.0, 4600.0, 6200.0, 8200.0, 10800.0, 14000.0
            )
            // 80ms frame bucket -> 12.5 fps smooth real-song spectrum
            val bucketMs = 80
            var bucketSamples = max(256, (sampleRate * bucketMs) / 1000)
            val winSize = 256
            val monoRing = DoubleArray(winSize)
            var ringPos = 0
            var sampleCountInBucket = 0
            var sumSqL = 0.0
            var sumSqR = 0.0
            var countLR = 0

            val info = MediaCodec.BufferInfo()
            var sawInputEOS = false
            var sawOutputEOS = false

            while (!sawOutputEOS) {
                if (!sawInputEOS) {
                    val inIdx = codec.dequeueInputBuffer(8000)
                    if (inIdx >= 0) {
                        val inBuf = codec.getInputBuffer(inIdx)
                        if (inBuf != null) {
                            val sz = extractor.readSampleData(inBuf, 0)
                            if (sz < 0) {
                                codec.queueInputBuffer(inIdx, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                                sawInputEOS = true
                            } else {
                                codec.queueInputBuffer(inIdx, 0, sz, extractor.sampleTime, 0)
                                extractor.advance()
                            }
                        }
                    }
                }

                val outIdx = codec.dequeueOutputBuffer(info, 8000)
                if (outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    val nf = codec.outputFormat
                    if (nf.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
                        sampleRate = nf.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                        bucketSamples = max(256, (sampleRate * bucketMs) / 1000)
                    }
                    if (nf.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                        channels = max(1, nf.getInteger(MediaFormat.KEY_CHANNEL_COUNT))
                    }
                } else if (outIdx >= 0) {
                    val outBuf = codec.getOutputBuffer(outIdx)
                    if (outBuf != null && info.size > 0) {
                        outBuf.position(info.offset)
                        outBuf.limit(info.offset + info.size)
                        val shortBuf = outBuf.order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
                        val totalShorts = shortBuf.remaining()
                        var i = 0
                        while (i + channels <= totalShorts) {
                            val l = shortBuf.get(i) / 32768.0
                            val r = if (channels >= 2) shortBuf.get(i + 1) / 32768.0 else l
                            val m = 0.5 * (l + r)
                            sumSqL += l * l
                            sumSqR += r * r
                            countLR++
                            monoRing[ringPos] = m
                            ringPos = (ringPos + 1) % winSize
                            sampleCountInBucket++
                            if (sampleCountInBucket >= bucketSamples) {
                                // Compute 18-band Goertzel spectrum + stereo L/R RMS
                                val frame = FloatArray(20) // [0..17] bands, [18] rmsL, [19] rmsR
                                val rmsL = if (countLR > 0) sqrt(sumSqL / countLR) else 0.0
                                val rmsR = if (countLR > 0) sqrt(sumSqR / countLR) else 0.0
                                for (b in 0 until 18) {
                                    val w = 2.0 * PI * freqs[b] / sampleRate.toDouble()
                                    val coeff = 2.0 * cos(w)
                                    var q0 = 0.0
                                    var q1 = 0.0
                                    var q2 = 0.0
                                    for (n in 0 until winSize) {
                                        val s = monoRing[(ringPos + n) % winSize]
                                        q0 = coeff * q1 - q2 + s
                                        q2 = q1
                                        q1 = q0
                                    }
                                    val power = max(0.0, q1 * q1 + q2 * q2 - q1 * q2 * coeff)
                                    val mag = sqrt(power) / (winSize * 0.22)
                                    // Gentle high-frequency tilt so treble stays lively like a studio RTA
                                    val tilt = 1.0 + (b / 17.0) * 0.85
                                    frame[b] = (ln(1.0 + mag * 4.5 * tilt) / ln(1.0 + 4.5)).toFloat().coerceIn(0f, 1f)
                                }
                                frame[18] = (rmsL * 1.65).toFloat().coerceIn(0f, 1f)
                                frame[19] = (rmsR * 1.65).toFloat().coerceIn(0f, 1f)
                                outFrames.add(frame)
                                sampleCountInBucket = 0
                                sumSqL = 0.0
                                sumSqR = 0.0
                                countLR = 0
                            }
                            i += channels
                        }
                    }
                    codec.releaseOutputBuffer(outIdx, false)
                    if ((info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                        sawOutputEOS = true
                    }
                }
            }
        } catch (_: Throwable) {
        } finally {
            try { codec?.stop() } catch (_: Throwable) {}
            try { codec?.release() } catch (_: Throwable) {}
            try { extractor?.release() } catch (_: Throwable) {}
        }
    }

    private fun lookupSongSpectrum(songId: String, posMs: Int): Map<String, Any> {
        val frames = spectrumCache[songId] ?: return mapOf("live" to false)
        val idx = (posMs / 80).coerceAtLeast(0)
        val frame: FloatArray = synchronized(frames) {
            if (frames.isEmpty()) return mapOf("live" to false)
            frames[idx.coerceIn(0, frames.size - 1)]
        }
        val bands = List(18) { frame[it].toDouble() }
        val rmsL = frame[18].toDouble()
        val rmsR = frame[19].toDouble()
        return mapOf(
            "live" to true,
            "bands" to bands,
            "rmsL" to rmsL,
            "rmsR" to rmsR,
            "rms" to (0.5 * (rmsL + rmsR))
        )
    }

    private fun releaseAudioFx() {
        try { envReverb?.release() } catch (_: Throwable) {}
        try { virtualizer?.release() } catch (_: Throwable) {}
        try { dynamics?.release() } catch (_: Throwable) {}
        envReverb = null
        virtualizer = null
        dynamics = null
    }

    private fun showLosslessVerifyDialog(url: String, result: MethodChannel.Result) {
        runOnUiThread {
            var replied = false
            val handler = Handler(Looper.getMainLooper())
            val d = resources.displayMetrics.density

            val card = FrameLayout(this).apply {
                val bg = GradientDrawable().apply {
                    setColor(Color.parseColor("#161924"))
                    cornerRadius = 18f * d
                    setStroke((1f * d).toInt().coerceAtLeast(1), Color.parseColor("#38FFFFFF"))
                }
                background = bg
                clipToOutline = true
                elevation = 14f * d
                val pad = (6 * d).toInt()
                setPadding(pad, pad, pad, pad)
                translationY = -160f * d
                alpha = 0f
            }

            val webView = WebView(this).apply {
                layoutParams = FrameLayout.LayoutParams(
                    (310 * d).toInt(),
                    (74 * d).toInt()
                )
                setBackgroundColor(Color.parseColor("#161924"))
                isVerticalScrollBarEnabled = false
                isHorizontalScrollBarEnabled = false
                settings.javaScriptEnabled = true
                settings.domStorageEnabled = true
                webViewClient = WebViewClient()
                loadUrl(url)
            }
            card.addView(webView)

            val dialog = Dialog(this).apply {
                requestWindowFeature(Window.FEATURE_NO_TITLE)
                setContentView(card)
                setCanceledOnTouchOutside(true)
                window?.apply {
                    setBackgroundDrawable(ColorDrawable(Color.TRANSPARENT))
                    clearFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND)
                    addFlags(WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL)
                    val lp = attributes
                    lp.gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
                    lp.y = (36 * d).toInt()
                    lp.width = WindowManager.LayoutParams.WRAP_CONTENT
                    lp.height = WindowManager.LayoutParams.WRAP_CONTENT
                    attributes = lp
                }
            }

            val closeBtn = TextView(this).apply {
                text = "✕"
                textSize = 11f
                setTextColor(Color.parseColor("#AAFFFFFF"))
                gravity = Gravity.CENTER
                val sz = (22 * d).toInt()
                layoutParams = FrameLayout.LayoutParams(sz, sz, Gravity.TOP or Gravity.END)
                setOnClickListener { dialog.dismiss() }
            }
            card.addView(closeBtn)

            val poller = object : Runnable {
                override fun run() {
                    if (replied || !dialog.isShowing) return
                    webView.evaluateJavascript(
                        "(function(){var e=document.querySelector('[name=\"cf-turnstile-response\"]');return e?e.value:'';})()"
                    ) { raw ->
                        val token = raw?.trim()?.removePrefix("\"")?.removeSuffix("\"") ?: ""
                        if (!replied && token.length > 10) {
                            replied = true
                            handler.removeCallbacks(this)
                            card.animate()
                                .translationY(-160f * d)
                                .alpha(0f)
                                .setDuration(200)
                                .withEndAction {
                                    try { dialog.dismiss() } catch (_: Throwable) {}
                                    try { webView.destroy() } catch (_: Throwable) {}
                                    result.success(token)
                                }
                                .start()
                        } else if (!replied && dialog.isShowing) {
                            handler.postDelayed(this, 350)
                        }
                    }
                }
            }

            dialog.setOnDismissListener {
                handler.removeCallbacks(poller)
                try { webView.destroy() } catch (_: Throwable) {}
                if (!replied) {
                    replied = true
                    result.success(null)
                }
            }
            dialog.show()
            card.animate()
                .translationY(0f)
                .alpha(1f)
                .setDuration(300)
                .setInterpolator(DecelerateInterpolator(2f))
                .start()
            handler.postDelayed(poller, 600)
        }
    }

    override fun onDestroy() {
        releaseAudioFx()
        super.onDestroy()
    }

    @Suppress("unused")
    fun onDiscordEvent(kind: String, a: String, b: String) {
        runOnUiThread {
            if (kind == "authorized" || kind == "tokens" || kind == "error") {
                try {
                    val bringFront = Intent(this, MainActivity::class.java).apply {
                        addFlags(
                            Intent.FLAG_ACTIVITY_NEW_TASK or
                                Intent.FLAG_ACTIVITY_REORDER_TO_FRONT or
                                Intent.FLAG_ACTIVITY_SINGLE_TOP or
                                Intent.FLAG_ACTIVITY_CLEAR_TOP
                        )
                    }
                    startActivity(bringFront)
                } catch (_: Throwable) {}
            }
            if (kind == "authorized") return@runOnUiThread
            discordChannel?.invokeMethod(
                "event",
                mapOf("kind" to kind, "a" to a, "b" to b)
            )
        }
    }
}
