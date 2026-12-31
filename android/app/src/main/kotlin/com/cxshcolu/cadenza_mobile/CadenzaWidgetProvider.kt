package com.cxshcolu.cadenza_mobile

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.BitmapFactory
import android.media.AudioManager
import android.os.SystemClock
import android.view.KeyEvent
import android.widget.RemoteViews
import com.ryanheise.audioservice.MediaButtonReceiver
import java.io.File

/**
 * Native 4x1 Cadenza Home Screen Widget showing album art / Cadenza mark,
 * current track title & artist, and Previous / Play-Pause / Next controls
 * wired to MediaButtonReceiver and app launch PendingIntents.
 */
class CadenzaWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        for (appWidgetId in appWidgetIds) {
            updateWidget(context, appWidgetManager, appWidgetId)
        }
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        when (intent.action) {
            ACTION_PREV -> dispatchMediaKey(context, KeyEvent.KEYCODE_MEDIA_PREVIOUS)
            ACTION_PLAY_PAUSE -> dispatchMediaKey(context, KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE)
            ACTION_NEXT -> dispatchMediaKey(context, KeyEvent.KEYCODE_MEDIA_NEXT)
        }
    }

    companion object {
        private const val PREFS_NAME = "cadenza_widget_prefs"
        const val ACTION_PREV = "com.cxshcolu.cadenza_mobile.CADENZA_WIDGET_PREV"
        const val ACTION_PLAY_PAUSE = "com.cxshcolu.cadenza_mobile.CADENZA_WIDGET_PLAY_PAUSE"
        const val ACTION_NEXT = "com.cxshcolu.cadenza_mobile.CADENZA_WIDGET_NEXT"

        fun updateAllWidgets(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(
                ComponentName(context, CadenzaWidgetProvider::class.java)
            )
            for (id in ids) {
                updateWidget(context, manager, id)
            }
        }

        private fun updateWidget(
            context: Context,
            appWidgetManager: AppWidgetManager,
            appWidgetId: Int
        ) {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val title = prefs.getString("title", null)?.takeIf { it.isNotBlank() } ?: "Cadenza"
            val artist = prefs.getString("artist", null)?.takeIf { it.isNotBlank() }
                ?: "Tap to open player"
            val isPlaying = prefs.getBoolean("playing", false)
            val coverPath = prefs.getString("cover_path", null)

            val views = RemoteViews(context.packageName, R.layout.cadenza_widget)
            views.setTextViewText(R.id.cadenza_widget_title, title)
            views.setTextViewText(R.id.cadenza_widget_artist, artist)
            views.setImageViewResource(
                R.id.cadenza_widget_play_pause,
                if (isPlaying) R.drawable.ic_widget_pause else R.drawable.ic_widget_play
            )

            var appliedCover = false
            if (!coverPath.isNullOrBlank()) {
                try {
                    val f = File(coverPath)
                    if (f.exists()) {
                        val bmp = BitmapFactory.decodeFile(f.absolutePath)
                        if (bmp != null) {
                            views.setImageViewBitmap(R.id.cadenza_widget_art, bmp)
                            appliedCover = true
                        }
                    }
                } catch (_: Throwable) {
                }
            }
            if (!appliedCover) {
                views.setImageViewResource(R.id.cadenza_widget_art, R.mipmap.ic_launcher)
            }

            // Launch Cadenza app when tapping widget container, album art, or track text
            val launchIntent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            }
            val launchPi = PendingIntent.getActivity(
                context,
                1001,
                launchIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            views.setOnClickPendingIntent(R.id.cadenza_widget_root, launchPi)
            views.setOnClickPendingIntent(R.id.cadenza_widget_art, launchPi)

            // Wire Previous / Play-Pause / Next directly to MediaButtonReceiver
            views.setOnClickPendingIntent(
                R.id.cadenza_widget_prev,
                mediaButtonPendingIntent(context, KeyEvent.KEYCODE_MEDIA_PREVIOUS, 2001)
            )
            views.setOnClickPendingIntent(
                R.id.cadenza_widget_play_pause,
                mediaButtonPendingIntent(context, KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE, 2002)
            )
            views.setOnClickPendingIntent(
                R.id.cadenza_widget_next,
                mediaButtonPendingIntent(context, KeyEvent.KEYCODE_MEDIA_NEXT, 2003)
            )

            appWidgetManager.updateAppWidget(appWidgetId, views)
        }

        private fun mediaButtonPendingIntent(
            context: Context,
            keyCode: Int,
            requestCode: Int
        ): PendingIntent {
            val intent = Intent(Intent.ACTION_MEDIA_BUTTON).apply {
                component = ComponentName(context, MediaButtonReceiver::class.java)
                putExtra(Intent.EXTRA_KEY_EVENT, KeyEvent(KeyEvent.ACTION_DOWN, keyCode))
            }
            return PendingIntent.getBroadcast(
                context,
                requestCode,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
        }

        private fun dispatchMediaKey(context: Context, keyCode: Int) {
            try {
                val am = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
                val now = SystemClock.uptimeMillis()
                am?.dispatchMediaKeyEvent(KeyEvent(now, now, KeyEvent.ACTION_DOWN, keyCode, 0))
                am?.dispatchMediaKeyEvent(KeyEvent(now, now, KeyEvent.ACTION_UP, keyCode, 0))
            } catch (_: Throwable) {
            }
        }
    }
}
