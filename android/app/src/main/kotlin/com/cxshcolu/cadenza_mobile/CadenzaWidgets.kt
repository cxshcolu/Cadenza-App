package com.cxshcolu.cadenza_mobile

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Shader
import android.view.View
import android.widget.RemoteViews
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors

object CadenzaWidgetBridge {
    const val ACTION_PLAY_PAUSE = "com.cxshcolu.cadenza_mobile.WIDGET_PLAY_PAUSE"
    const val ACTION_NEXT = "com.cxshcolu.cadenza_mobile.WIDGET_NEXT"
    const val ACTION_PREV = "com.cxshcolu.cadenza_mobile.WIDGET_PREV"

    private const val PREFS = "cadenza_widget_prefs"
    private val io = Executors.newSingleThreadExecutor()

    @Volatile
    var onAction: ((String) -> Unit)? = null

    fun updateState(
        context: Context,
        title: String,
        artist: String,
        playing: Boolean,
        codec: String,
        coverUrl: String,
        accentArgb: Int
    ) {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val prevCover = prefs.getString("coverUrl", "") ?: ""
        prefs.edit()
            .putString("title", title)
            .putString("artist", artist)
            .putBoolean("playing", playing)
            .putString("codec", codec)
            .putString("coverUrl", coverUrl)
            .putInt("accent", accentArgb)
            .apply()

        pushAllWidgets(context)

        if (coverUrl.isNotEmpty() && coverUrl != prevCover) {
            io.execute {
                val ok = cacheCover(context, coverUrl)
                if (ok) pushAllWidgets(context)
            }
        }
    }

    private fun cacheCover(context: Context, coverUrl: String): Boolean {
        return try {
            val raw: Bitmap? = if (coverUrl.startsWith("http://") || coverUrl.startsWith("https://")) {
                val conn = URL(coverUrl).openConnection() as HttpURLConnection
                conn.connectTimeout = 5000
                conn.readTimeout = 5000
                conn.inputStream.use { BitmapFactory.decodeStream(it) }
            } else {
                val f = File(coverUrl)
                if (f.exists()) BitmapFactory.decodeFile(f.absolutePath) else null
            }
            if (raw == null) return false
            val scaled = Bitmap.createScaledBitmap(raw, 192, 192, true)
            if (scaled != raw) raw.recycle()
            val rounded = roundBitmap(scaled, 28f)
            scaled.recycle()
            val out = File(context.cacheDir, "cadenza_widget_cover.png")
            out.outputStream().use { rounded.compress(Bitmap.CompressFormat.PNG, 92, it) }
            rounded.recycle()
            true
        } catch (_: Throwable) {
            false
        }
    }

    private fun roundBitmap(src: Bitmap, radius: Float): Bitmap {
        val out = Bitmap.createBitmap(src.width, src.height, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(out)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            shader = BitmapShader(src, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP)
        }
        canvas.drawRoundRect(RectF(0f, 0f, src.width.toFloat(), src.height.toFloat()), radius, radius, paint)
        return out
    }

    fun pushAllWidgets(context: Context) {
        val mgr = AppWidgetManager.getInstance(context)
        val nowIds = mgr.getAppWidgetIds(ComponentName(context, CadenzaNowPlayingWidget::class.java))
        if (nowIds.isNotEmpty()) {
            val rv = buildViews(context, compact = false)
            for (id in nowIds) mgr.updateAppWidget(id, rv)
        }
        val compactIds = mgr.getAppWidgetIds(ComponentName(context, CadenzaCompactWidget::class.java))
        if (compactIds.isNotEmpty()) {
            val rv = buildViews(context, compact = true)
            for (id in compactIds) mgr.updateAppWidget(id, rv)
        }
    }

    fun buildViews(context: Context, compact: Boolean): RemoteViews {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val title = prefs.getString("title", "Nothing playing")?.ifBlank { "Nothing playing" } ?: "Nothing playing"
        val artist = prefs.getString("artist", if (compact) "Cadenza" else "Tap to open Cadenza")
            ?.ifBlank { "Cadenza" } ?: "Cadenza"
        val playing = prefs.getBoolean("playing", false)
        val codec = prefs.getString("codec", "") ?: ""

        val layoutId = if (compact) R.layout.cadenza_widget_compact else R.layout.cadenza_widget_now_playing
        val rv = RemoteViews(context.packageName, layoutId)
        rv.setTextViewText(R.id.widget_title, title)
        rv.setTextViewText(R.id.widget_artist, artist)
        rv.setImageViewResource(
            R.id.widget_play_pause,
            if (playing) R.drawable.ic_widget_pause else R.drawable.ic_widget_play
        )

        if (!compact) {
            if (codec.isNotBlank()) {
                rv.setViewVisibility(R.id.widget_codec, View.VISIBLE)
                rv.setTextViewText(R.id.widget_codec, codec)
            } else {
                rv.setViewVisibility(R.id.widget_codec, View.GONE)
            }
        }

        val coverFile = File(context.cacheDir, "cadenza_widget_cover.png")
        if (coverFile.exists()) {
            val bmp = BitmapFactory.decodeFile(coverFile.absolutePath)
            if (bmp != null) {
                rv.setImageViewBitmap(R.id.widget_cover, bmp)
            }
        } else {
            rv.setImageViewResource(R.id.widget_cover, R.mipmap.ic_launcher)
        }

        // Explicitly target ONLY com.cxshcolu.cadenza_mobile (never another music player)
        val openIntent = Intent(context, MainActivity::class.java).apply {
            `package` = context.packageName
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        val openPi = PendingIntent.getActivity(
            context,
            100,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        rv.setOnClickPendingIntent(R.id.widget_root, openPi)

        val targetClass = if (compact) CadenzaCompactWidget::class.java else CadenzaNowPlayingWidget::class.java
        rv.setOnClickPendingIntent(R.id.widget_play_pause, actionIntent(context, targetClass, ACTION_PLAY_PAUSE, 101))
        rv.setOnClickPendingIntent(R.id.widget_next, actionIntent(context, targetClass, ACTION_NEXT, 102))
        if (!compact) {
            rv.setOnClickPendingIntent(R.id.widget_prev, actionIntent(context, targetClass, ACTION_PREV, 103))
        }
        return rv
    }

    private fun actionIntent(context: Context, cls: Class<*>, action: String, reqCode: Int): PendingIntent {
        val intent = Intent(context, cls).apply {
            this.action = action
            `package` = context.packageName
        }
        return PendingIntent.getBroadcast(
            context,
            reqCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
    }

    fun dispatchWidgetAction(context: Context, action: String) {
        val mapped = when (action) {
            ACTION_PLAY_PAUSE -> "play_pause"
            ACTION_NEXT -> "next"
            ACTION_PREV -> "prev"
            else -> return
        }
        val cb = onAction
        if (cb != null) {
            cb.invoke(mapped)
        } else {
            val launch = Intent(context, MainActivity::class.java).apply {
                `package` = context.packageName
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
                putExtra("cadenza_widget_action", mapped)
            }
            context.startActivity(launch)
        }
    }
}

class CadenzaNowPlayingWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, appWidgetManager: AppWidgetManager, appWidgetIds: IntArray) {
        val rv = CadenzaWidgetBridge.buildViews(context, compact = false)
        for (id in appWidgetIds) appWidgetManager.updateAppWidget(id, rv)
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        when (intent.action) {
            CadenzaWidgetBridge.ACTION_PLAY_PAUSE,
            CadenzaWidgetBridge.ACTION_NEXT,
            CadenzaWidgetBridge.ACTION_PREV -> CadenzaWidgetBridge.dispatchWidgetAction(context, intent.action!!)
        }
    }
}

class CadenzaCompactWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, appWidgetManager: AppWidgetManager, appWidgetIds: IntArray) {
        val rv = CadenzaWidgetBridge.buildViews(context, compact = true)
        for (id in appWidgetIds) appWidgetManager.updateAppWidget(id, rv)
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        when (intent.action) {
            CadenzaWidgetBridge.ACTION_PLAY_PAUSE,
            CadenzaWidgetBridge.ACTION_NEXT,
            CadenzaWidgetBridge.ACTION_PREV -> CadenzaWidgetBridge.dispatchWidgetAction(context, intent.action!!)
        }
    }
}
